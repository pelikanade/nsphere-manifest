#!/bin/sh
set -eu
umask 077
ulimit -c 0

# /run is memory-backed. Never reuse an old include after a failed render.
LC_ALL=C awk -f /config/md5.awk /identity/bgp-md5 > /run/asai-md5.conf || {
    echo "Missing or invalid Asai TCP MD5 credential" >&2
    exit 1
}

peer='pWXSDXDMtr8T7Brzv3ceA5OwcpO/WUhHRtt95lwbtX0='
host=sh01.dn42.asai.network.
remote=fd42:2790::e833:0
local_ip=fd42:2790::e833:1

# A container restart can reuse the old network namespace.
nft -f /config/filter.nft
for device in wg0 dummy0; do
    if ip link show "$device" >/dev/null 2>&1; then
        ip link delete "$device"
    fi
done

ip link add dummy0 type dummy
ip link set dummy0 up
ip -6 address add fdec:a476:db6e::1/128 dev dummy0 nodad
ip link add wg0 type wireguard
wg set wg0 private-key /identity/private-key listen-port 53001 2>/dev/null
# BIRD installs the remote /48 only while the approved route is present.
wg set wg0 peer "$peer" allowed-ips "$remote/128,fddd:3e7b:1f01::/48" persistent-keepalive 25
ip link set wg0 mtu 1280 up
# A host route alone does not tell BIRD that this neighbor is on-link.
ip -6 address add "$local_ip" peer "$remote/128" dev wg0 nodad

# Only use the IPv4 underlay. Keep the last endpoint on transient DNS errors.
refresh() {
    address=$(timeout 10 getent ahostsv4 "$host" | awk '$2 == "DGRAM" { print $1; exit }')
    if [ -z "$address" ]; then
        echo "No IPv4 endpoint for $host" >&2
        return
    fi
    if [ "$address" != "$previous" ]; then
        printf 'flush set inet dn42 endpoint\nadd element inet dn42 endpoint { %s }\n' "$address" | nft -f -
        wg set wg0 peer "$peer" endpoint "$address:53001"
        previous=$address
    fi
}

previous=
refresh
(
    while :; do
        date +%s > /run/refresh
        sleep 60
        refresh
    done
) &
exec bird -f -c /config/bird.conf -s /run/bird.ctl -P /run/bird.pid
