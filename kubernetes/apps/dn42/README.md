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
- Set `fd42:2790::e833:1` with peer `fd42:2790::e833:0/128` on wg0.
  Linux installs a connected peer route that BIRD recognizes for direct
  eBGP. A standalone host route with the local address on dummy0 did not
  provide this adjacency. Keep only the service /128 on dummy0. Neither
  interconnect address is advertised.
  Resolve `sh01.dn42.asai.network` every minute over IPv4 and initiate
  outbound UDP 53001 with a 25-second keepalive. MTU 1280 fits the Pod's
  1450-byte path. The host and Cilium remain IPv4-only.
- ESO reads two independent `password` fields in the
  `Neko Sphere Kubernetes` vault. `dn42 Asai WireGuard` supplies the
  tunnel identity and `dn42 Asai BGP TCP MD5` supplies the shared BGP
  password. Only exchange the latter privately with the verified peer.
  Derive the WireGuard public key with the isolated SecretSpec profile.

```sh
secretspec run -P dn42 --reason "Derive Asai WireGuard public key" -- sh -c 'wg pubkey < "$WG_PRIVATE_KEY_FILE"'
```

Both Secret files are required and mounted read-only with mode 0400.
Use exactly 48 random ASCII letters and digits without a newline for TCP
MD5. Before setting up the tunnel, the entrypoint rejects malformed input
and writes a mode 0600 password directive to memory-backed
`/run/asai-md5.conf`. The Asai session requires this include and
[TCP MD5 authentication](https://bird.nic.cz/doc/bird-2.20.1.html#bgp).
Never dump the Secret, include or socket authentication state. Coordinate
rotations with the peer, wait for ESO to refresh and recreate the Pod.
The running BIRD process does not reload the projected key automatically.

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

The sh01 neighbor runs direct IPv6 unicast eBGP with strict binding to
`[fd42:2790::e833:1]:179`. [AS4242422790](https://explorer.dn42.dev/api/registry/aut-num/AS4242422790)
has one [route6](https://explorer.dn42.dev/api/registry/route6/fddd:3e7b:1f01::_48).
Only `fddd:3e7b:1f01::/48` with a single AS4242422790 in the path can
pass the local ROA check and reach the Pod kernel. WireGuard AllowedIPs
cover this prefix and the peer /128. Limits are 4096 received, 16 imported
and one exported. No other peer, address family or forwarding is enabled.

Start with `ANNOUNCE = false`. Require an established session, the expected
AS and IPv6 channel, a valid imported /48 via wg0 and zero exports. Recheck
both registry objects before enabling export in a separate change. The
outbound filter admits only the static owned /48 when enabled.

Run cluster checks inside a `secretspec run -P suzume` shell. Readiness
checks local DNS resolution and BIRD. Check actual connectivity separately.

```sh
flux get kustomizations
kubectl -n dn42 get externalsecret,pods
kubectl -n dn42 exec deploy/router -- wg show wg0 latest-handshakes | cut -f2
kubectl -n dn42 exec deploy/router -- wg show wg0 transfer | cut -f2-
kubectl -n dn42 exec deploy/router -- ping -6 -c 3 -W 2 fd42:2790::e833:0
kubectl -n dn42 exec deploy/router -- ip -6 route
kubectl -n dn42 exec deploy/router -- birdc -s /run/bird.ctl show protocols
```

After activation, verify a recent handshake and increasing counters in both
directions. Check `show protocols all asai`, `show route protocol asai all`,
`show route filtered protocol asai count` and
`show route export table asai.ipv6 all` through the same BIRD socket.
The export table should be empty while closed and contain only the local
/48 when open. Check the peer's view separately.

## Isolated TCP MD5 check

Run from the repository root on Linux with unprivileged user namespaces.
The script requires an empty network namespace and kernel WireGuard.
It connects two isolated namespaces over a loopback underlay, runs BIRD
with only NET_ADMIN, and generates disposable credentials in tmpfs.
It needs no vault, live tunnel or cluster access.

```sh
nix shell .#nixosConfigurations.suzume.pkgs.{bird2,iproute2,gawk,coreutils,util-linux,wireguard-tools,nftables} \
  -c unshare -Urn sh kubernetes/apps/dn42/test-md5.sh
```

Wrong and unsigned attempts incremented
`TCPMD5Failure` and `TCPMD5NotFound`, respectively. Matching credentials
established IPv6 eBGP. The receiver saw no exports with the gate closed.
Opening it in the lab sent only the owned /48, despite a default,
a more specific route and an unrelated /48. Moving the exact prefix
to another protocol withdrew it. Of seven incoming samples only the exact
approved /48 reached the kernel. An extra AS in its path withdrew it.

## Initial WireGuard acceptance on 2026-12-28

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

## Direct eBGP commissioning on 2026-12-28

Flux revision `498930a` established the MD5-protected session with
AS4242422790 on sh01. The IPv6 channel received one update, imported
`fddd:3e7b:1f01::/48` with AS path `4242422790` and exported nothing.
The Pod kernel selected `fdec:a476:db6e::1` as source for the imported
route. TCP port 179 listened only on the local interconnect address.
The peer answered all three IPv6 probes after the session settled.

The second stage enables only `fdec:a476:db6e::/48` from `owned`.
The router is recreated on configuration changes. Recheck the handshake,
session, imported route and export table after each rollout.

## Rollback

First revert the announcement change to restore the export policy from
`498930a` (`ANNOUNCE = false`) and verify zero exports. To disable the
neighbor, restore the dn42 module from `d7f8e84` and push a signed revert
on main. Flux recreates the router with the interconnect address back on
dummy0, a host route on wg0 and only the peer /128 in AllowedIPs. Verify
that BGP is absent, the remote /48 is gone and the tunnel still works.
This keeps the same image and both credentials.

To undo just the MD5 rollout, revert the router change first and let Flux
restore the previous Pod with both keys still available. Then revert the
ESO addition in `6e19b6d`. Keep both 1Password items. Check the WireGuard
identity, endpoint and counters, inactive BGP and unchanged host routes.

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
