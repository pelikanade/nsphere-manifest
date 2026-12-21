# suzume

Run commands from the repository root in `devenv shell`. The NixOS host
provides K3s without Flannel, kube-proxy, the built-in network policy
controller or Traefik. Keep SSH access available during CNI changes.

## Bootstrap

On a new cluster, establish the Gateway API before creating the Cilium
GatewayClass. The bootstrap root also includes these CRDs for later updates.
Kustomize uses Helm to render the pinned Cilium chart. The chart cache
under `bootstrap/cilium/charts/` is local. Hubble generates its keys in
the cluster and renews its certificates with a CronJob.

```sh
set -o pipefail
secretspec run -P suzume --reason "Install Gateway API" -- \
  kubectl apply --server-side -k kubernetes/bootstrap/gateway-api
secretspec run -P suzume --reason "Wait for GatewayClass CRD" -- \
  kubectl wait --for=condition=Established crd/gatewayclasses.gateway.networking.k8s.io

kustomize build --enable-helm kubernetes/bootstrap |
  secretspec run -P suzume --reason "Apply suzume bootstrap" -- \
    kubectl apply --server-side -f -
secretspec run -P suzume --reason "Check Cilium" -- \
  kubectl -n kube-system rollout status daemonset/cilium
secretspec run -P suzume --reason "Check Flux" -- flux check
```

For Cilium-only updates, render `kubernetes/bootstrap/cilium` with
`--enable-helm` and review `kubectl diff --server-side -f -` through
SecretSpec before applying it. Keep `kubeVersion` aligned with K3s.
Do not run Helm upgrade or uninstall against this CNI. To revert an
update, render and apply the previous Git version and review any
resources added since then. Server-side apply does not prune them.

The old Cilium release records for revisions 1 and 2 are retained in
`kube-system` with `owner=helm-archive`. They contain sensitive data.
Helm no longer lists them. Restoring Helm management would require
reviewing configuration drift, restoring ownership metadata and
reconciling the separate Hubble certificate jobs.

## Enable Git reconciliation

Once the module files are on GitHub's `main` branch, register the full
source and then the discovery source. Both read the same public repository.

```sh
secretspec run -P suzume --reason "Register module sources" -- \
  kubectl apply --server-side -f kubernetes/bootstrap/fluxcd/repository.yaml \
    -f kubernetes/bootstrap/fluxcd/discovery.yaml
secretspec run -P suzume --reason "Check module sync" -- flux get all
```

The `nsphere-modules` source selects only `system/*/fluxcd.yaml` and
`apps/*/fluxcd.yaml` under `kubernetes/`. Each file declares one or more
Flux Kustomizations pointing to directories in the `nsphere-manifest`
source. Group manifests by role within each module. For example,
`system/cert-manager/controller/` installs cert-manager before Flux applies
`system/cert-manager/issuers/`. The Gateway lives in `system/cilium/gateways/`.
The Cilium installation stays in `bootstrap/cilium/`.

The `kustomize-build` hook discovers Kustomize files recursively under
app and system modules and validates each rendered directory. Add a
`kustomization.yaml` to each new resource directory and register its
path in the module's `fluxcd.yaml` for deployment. Removing a module entry
can delete its resources through pruning. Bootstrap changes need a
separate manual apply.

The HTTP Gateway accepts routes from `default` only. It has no HTTPS listener.

## Bootstrap External Secrets

Flux installs cert-manager first. External Secrets Operator (ESO) uses a
local self-signed Issuer for its webhook so it can start before DNS-01 is
configured. ESO watches only the `cert-manager` namespace. Its namespaced
`onepassword` SecretStore uses the 1Password SDK directly.

1. Create the `Neko Sphere Kubernetes` vault. Store a Cloudflare API token
   in the `credential` field of `Cloudflare cert-manager`. Grant it
   `Zone - DNS - Edit` and `Zone - Zone - Read` for `nvirellia.im` only.
2. Create a 1Password service account with read access only to that vault.
   Save its token in the `credential` field of `ESO Service Account` in the
   separate `Neko Sphere` vault. Keep this vault, including the admin
   kubeconfig and OpenTofu token, inaccessible to the service account.
3. After Flux creates the `cert-manager` namespace, run the following
   pipeline to install or rotate the service account token. Repeat it
   after rebuilding the cluster. Until this Secret exists, the store
   cannot authenticate and Flux retries the stores module.

```sh
set -o pipefail
secretspec run -P external-secrets --reason "Load ESO service account" -- \
  sh -c 'kubectl -n cert-manager create secret generic onepassword-service-account \
    --from-file=token="$ESO_SERVICE_ACCOUNT_TOKEN_FILE" --dry-run=client -o yaml' |
  secretspec run -P suzume --reason "Install ESO service account" -- \
    kubectl apply --server-side -f -
```

## Cloudflare DNS-01

Once the store is ready, Flux applies the `cloudflare-dns01` ExternalSecret
and the `letsencrypt-prod` ClusterIssuer. ESO syncs the Cloudflare token
to the `api-token` key of Secret `cert-manager/cloudflare-dns01` every hour.
Rotate it by updating the 1Password item. Confirm a successful sync with
a new `status.refreshTime` before revoking the old token.

Check readiness after Flux has applied the modules. These commands do
not display Secret values.

```sh
secretspec run -P suzume --reason "Check 1Password access" -- \
  kubectl -n cert-manager wait --for=condition=Ready secretstore/onepassword --timeout=2m
secretspec run -P suzume --reason "Check DNS token sync" -- \
  kubectl -n cert-manager get externalsecret cloudflare-dns01 \
    -o 'custom-columns=STATUS:.status.conditions[*].reason,REFRESHED:.status.refreshTime'
secretspec run -P suzume --reason "Check ACME registration" -- \
  kubectl wait --for=condition=Ready clusterissuer/letsencrypt-prod --timeout=2m
```

The ExternalSecret should report `SecretSynced`. Issuer readiness confirms
ACME registration. The first certificate request tests Cloudflare access.
Certificates in any namespace can reference `issuerRef.kind: ClusterIssuer`
and `issuerRef.name: letsencrypt-prod` for Let's Encrypt production
certificates covering `nvirellia.im` and its subdomains, including wildcards.
