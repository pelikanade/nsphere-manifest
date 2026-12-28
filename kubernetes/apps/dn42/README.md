# Asai peering on suzume

The router is a single Pod with its own Linux network namespace. Only the
Pod can use its dn42 routes. There is no Service, host port, host network,
service account token, forwarding path or cluster DNS change. Recreate
updates keep one WireGuard identity. The only additional capability is
`NET_ADMIN`. Cilium limits egress to CoreDNS and public IPv4 UDP 53001.
Inside the Pod, nftables also restricts UDP to the resolved endpoint,
drops forwarding, and limits tunnel input to BGP and ICMPv6.

## Identity and policy

- [AS4242420833](https://explorer.dn42.dev/api/registry/aut-num/AS4242420833)
  has one [assigned IPv6 allocation](https://explorer.dn42.dev/api/registry/inet6num/fdec:a476:db6e::_48).
  Its [route6 object](https://explorer.dn42.dev/api/registry/route6/fdec:a476:db6e::_48)
  permits only `fdec:a476:db6e::/48` with maximum length 48. The router
  uses `fdec:a476:db6e::1/128`. Leave `fdec:a476:db6e:53::1` reserved for
  `ns1.noa.dn42`. The BGP router ID is a local identifier only.
- Use `fd42:2790::e833:1/128` on dummy0 and a host route to the peer
  `fd42:2790::e833:0/128` on wg0. Neither is an advertised prefix.
  Resolve `sh01.dn42.asai.network` every minute over IPv4 and initiate
  outbound UDP 53001 with a 25-second keepalive. MTU 1280 fits the Pod's
  1450-byte path. The host and Cilium remain IPv4-only.
- ESO mounts the password field of `dn42 Asai WireGuard` from the
  `Neko Sphere Kubernetes` vault. Derive the public key in the repository
  root with the isolated SecretSpec profile. Coordinate any rotation with
  the peer, wait for ESO to refresh, then recreate the Pod to load the key.

```sh
secretspec run -P dn42 --reason "Derive Asai WireGuard public key" -- sh -c 'wg pubkey < "$WG_PRIVATE_KEY_FILE"'
```

## Image

Before a first install, after a node rebuild or if the local image was
garbage-collected, load the pinned image into K3s. It contains tools only.
Run from the repository root. Check that the resulting tag matches
`router/router.yaml` before pushing an image update.

```sh
image=$(nix build --no-link --print-out-paths .#dn42-router)
nix eval --raw .#packages.x86_64-linux.dn42-router.imageTag
ssh root@10.0.0.21 'k3s ctr images import -' < "$image"
```

## Activation and checks

The BGP template is inactive, the ROA table is empty and export is off.
Confirm the sh01 ASN, IPv6 unicast and dummy host-route transport with
the operator before instantiating a neighbor. Verify each remote route6
and origin in the registry. Add exact ROAs to `approved`, extend WireGuard
AllowedIPs only with those remote prefixes and check import with export
still off. Use the [dn42 BIRD guidance](https://dn42.dev/howto/Bird2)
and verify the source, first AS, next hop and kernel routes. The filter
accepts only directly originated, approved IPv6 routes, with limits of
16 imports and 4096 received. Recheck the local registry objects before
setting `ANNOUNCE` to true. Only the static owned /48 may leave.

Run cluster checks inside a `secretspec run -P suzume` shell. Readiness
checks local DNS resolution and BIRD. Check actual connectivity separately.

```sh
flux get kustomizations
kubectl -n dn42 get externalsecret,pods
kubectl -n dn42 exec deploy/router -- wg show wg0 public-key
kubectl -n dn42 exec deploy/router -- wg show wg0 latest-handshakes
kubectl -n dn42 exec deploy/router -- wg show wg0 transfer
kubectl -n dn42 exec deploy/router -- ping -6 -c 3 -W 2 fd42:2790::e833:0
kubectl -n dn42 exec deploy/router -- ip -6 route
kubectl -n dn42 exec deploy/router -- birdc -s /run/bird.ctl show protocols
```

After activation, verify a recent handshake and increasing counters in both
directions. Check `show protocols all asai`, `show route protocol asai`
and `show route export asai` through the same BIRD socket. Expect Established,
only approved imports and exactly one local /48 export. Check the peer's
view as well.

## Acceptance on 2026-12-28

Two temporary Pods limited to each other's UDP port established WireGuard
and IPv6 eBGP with disposable keys and a simulated remote AS. Full 1280-byte
echo packets succeeded both ways. Of seven test routes only the approved
origin and prefix reached the kernel. The default, public, interconnect,
own, unknown and overlong routes were rejected. The closed export filter
sent zero routes. With export enabled only in the lab, the simulated peer
received exactly the local /48. The test namespace was removed.

Flux applied `6a567ae`, ESO synced and the live router kept its public key
across a controlled container restart. Cilium forwarded outbound WireGuard
packets. The host saw the translated UDP flow as unanswered, with no
handshake, inbound bytes or echo reply. There was no live BGP session or
route exchange. SSH, host routes, systemd units, node readiness, Cilium,
Flux, all three tunnel proxies, Grafana and Misskey passed their checks.

## Rollback

For an immediate stop, suspend reconciliation and scale down the router
inside the suzume SecretSpec shell.

```sh
flux suspend kustomization dn42
kubectl -n dn42 scale deploy/router --replicas=0
```

Restore a known-good module and image in Git, then resume reconciliation.
To remove the installation, revert the module introduction on main and let
Flux prune its dedicated namespace. Keep the vault item for recovery.
Verify the Pod is gone, node routes are unchanged and Flux is healthy.
