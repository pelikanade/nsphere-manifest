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

## Cloudflare DNS-01

Flux waits for cert-manager before installing the `letsencrypt-prod`
ClusterIssuer. It uses Let's Encrypt production for `nvirellia.im` and
its subdomains, including wildcards. Certificates in any namespace can
reference it with `issuerRef.kind: ClusterIssuer` and
`issuerRef.name: letsencrypt-prod`.

Create a dedicated Cloudflare API token scoped to the `nvirellia.im` zone
with `Zone - DNS - Edit` and `Zone - Zone - Read`. Store it in the
`credential` field of `Cloudflare cert-manager` in the `Neko Sphere`
1Password vault. Once the `cert-manager` namespace exists, run this
pipeline to install or rotate the token before requesting certificates.

```sh
set -o pipefail
secretspec run -P cert-manager --reason "Load Cloudflare DNS-01 token" -- \
  sh -c 'kubectl -n cert-manager create secret generic cloudflare-dns01 \
    --from-file=api-token="$CLOUDFLARE_DNS01_TOKEN_FILE" --dry-run=client -o yaml' |
  secretspec run -P suzume --reason "Install Cloudflare DNS-01 token" -- \
    kubectl apply --server-side -f -
secretspec run -P suzume --reason "Check ACME registration" -- \
  kubectl wait --for=condition=Ready clusterissuer/letsencrypt-prod --timeout=2m
```

Issuer readiness confirms ACME registration. The first certificate request
tests Cloudflare access by creating and removing a challenge TXT record.
