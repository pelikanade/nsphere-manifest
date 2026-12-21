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
`apps/*/fluxcd.yaml` under `kubernetes/`. Each file declares a Flux
Kustomization pointing to its own `resources/` directory in the
`nsphere-manifest` source. Add a module by following that layout. Removing
its entry can delete its resources through pruning. Bootstrap changes
need a separate manual apply.

The HTTP Gateway accepts routes from `default` only. No public issuer,
DNS records or HTTPS listener are provisioned here.
