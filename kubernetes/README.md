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
configured. Its `onepassword` ClusterSecretStore uses the 1Password SDK
directly and serves `ExternalSecret` resources in any namespace from the
dedicated runtime vault.

1. Create the `Neko Sphere Kubernetes` vault and two 1Password service
   accounts scoped only to it: a read-write account stored in the
   `credential` field of `OpenTofu Service Account`, and a read-only
   account stored in the `credential` field of `ESO Service Account`. Save
   both tokens and the `OpenTofu State Encryption` passphrase (at least 16
   characters) in the separate `Neko Sphere` vault so cluster workloads
   cannot read admin or OpenTofu credentials.
2. Ensure `Cloudflare OpenTofu` in `Neko Sphere` has
   `Account - Account API Tokens - Edit` and `Zone - Zone - Read`. Run
   OpenTofu in `terraform/cloudflare` through SecretSpec to create the
   `nvirellia.im` DNS-01 token (`Zone - DNS - Edit` and `Zone - Zone - Read`)
   and write it to the `password` field of `Cloudflare cert-manager` in
   `Neko Sphere Kubernetes`. Do not create that item manually beforehand or
   1Password will hold duplicate titles.
3. After Flux creates the `external-secrets` namespace, run the following
   pipeline to install or rotate the service account token. Repeat it
   after rebuilding the cluster. Until this Secret exists, the store
   cannot authenticate and Flux retries the stores module.

```sh
set -o pipefail
secretspec run -P external-secrets --reason "Load ESO service account" -- \
  sh -c 'kubectl -n external-secrets create secret generic onepassword-service-account \
    --from-file=token="$ESO_SERVICE_ACCOUNT_TOKEN_FILE" --dry-run=client -o yaml' |
  secretspec run -P suzume --reason "Install ESO service account" -- \
    kubectl apply --server-side -f -
```

## Cloudflare DNS-01

Once the store is ready, Flux applies the `cloudflare-dns01` ExternalSecret
and the `letsencrypt-prod` ClusterIssuer. ESO syncs `Cloudflare cert-manager/password`
to the `api-token` key of Secret `cert-manager/cloudflare-dns01` every hour.
Rotate the token with `tofu apply -replace=cloudflare_account_token.cert_manager`
through SecretSpec in `terraform/cloudflare`; OpenTofu creates the replacement
token, updates 1Password and revokes the old token during apply, so annotate the
ExternalSecret or wait for the next refresh before requesting certificates.

Check readiness after Flux has applied the modules. These commands do
not display Secret values.

```sh
secretspec run -P suzume --reason "Check 1Password access" -- \
  kubectl wait --for=condition=Ready clustersecretstore/onepassword --timeout=2m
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
