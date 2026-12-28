#!/bin/sh
# Run in an empty network namespace. See README.md for dependencies.
set -eu
umask 077
ulimit -c 0
export LC_ALL=C
if [ "$(ip -o link show | wc -l)" != 1 ] || ! ip link show lo >/dev/null; then
    echo "An isolated loopback-only network namespace is required" >&2
    exit 1
fi
cd "$(dirname "$0")/router"
work=$(mktemp -d /dev/shm/asai.XXXXXXXX)
cleanup() {
    for pid in $pids; do kill "$pid" 2>/dev/null || :; done
    wait
    rm -rf "$work"
}
pids=
trap cleanup EXIT
trap 'exit 1' INT TERM

# Create both WireGuard sockets in the isolated loopback underlay, then
# move the remote interface into its own network namespace.
ip link set lo up
# Allow port 179 in the lab without granting BIRD NET_BIND_SERVICE.
echo 179 > /proc/sys/net/ipv4/ip_unprivileged_port_start
unshare -n sh -ec "ip link set lo up; touch '$work/ready'; exec sleep 120" &
peer=$!
pids=$peer
other() { nsenter -t "$peer" -n "$@"; }
while [ ! -f "$work/ready" ]; do kill -0 "$peer"; sleep 0.1; done
other sh -c 'echo 179 > /proc/sys/net/ipv4/ip_unprivileged_port_start'
wg genkey > "$work/a"
wg genkey > "$work/b"
ip link add wg0 type wireguard
ip link add wg1 type wireguard
ip link set wg1 netns "$peer"
wg set wg0 private-key "$work/a" listen-port 53001 peer "$(wg pubkey < "$work/b")" \
    allowed-ips fd42:2790::e833:0/128,fddd:3e7b:1f01::/48 endpoint 127.0.0.1:53002
other wg set wg1 private-key "$work/b" listen-port 53002 peer "$(wg pubkey < "$work/a")" \
    allowed-ips fd42:2790::e833:1/128,fdec:a476:db6e::/48 endpoint 127.0.0.1:53001
ip link set wg0 up
other ip link set wg1 up
ip link add dummy0 type dummy
ip link set dummy0 up
ip -6 addr add fdec:a476:db6e::1/128 dev dummy0 nodad
ip -6 addr add fd42:2790::e833:1 peer fd42:2790::e833:0/128 dev wg0 nodad
other ip -6 addr add fd42:2790::e833:0 peer fd42:2790::e833:1/128 dev wg1 nodad
nft -f filter.nft
ip -6 route get fd42:2790::e833:0 | awk '/dev wg0/ && /src fd42:2790::e833:1 / {ok=1} END {exit !ok}'

random_key() {
    od -An -N24 -tx1 /dev/urandom | tr -d ' \n'
}
render() {
    awk -f md5.awk "$1" > "$work/$2.conf"
}
random_key > "$work/key"
for invalid in missing empty short newline unsafe; do
    case $invalid in
        missing) ;;
        empty) : > "$work/invalid" ;;
        short) head -c 47 "$work/key" > "$work/invalid" ;;
        newline) (cat "$work/key"; echo) > "$work/invalid" ;;
        unsafe) (head -c 47 "$work/key"; printf '"') > "$work/invalid" ;;
    esac
    if render "$work/invalid" asai-md5 2>/dev/null || [ -s "$work/asai-md5.conf" ]; then
        echo "Credential check failed for $invalid" >&2
        exit 1
    fi
done
render "$work/key" asai-md5
test "$(stat -c %a "$work/asai-md5.conf")" = 600
random_key > "$work/other"
render "$work/other" wrong
echo "Invalid credentials rejected"

# Add competing exports, including a more specific route from owned.
awk -v dir="$work" '
    {
        sub("/run/asai-md5.conf", dir "/asai-md5.conf")
        sub("ANNOUNCE = true", "ANNOUNCE = false")
        print
    }
    /protocol bgp asai/ { print "    passive on;" }
    /protocol static owned/ { owned = 1 }
    owned && /ipv6;/ {
        print "    route ::/0 blackhole;"
        print "    route fdec:a476:db6e:1::/64 blackhole;"
        print "    route fd00:1234:5678::/48 blackhole;"
        owned = 0
    }
' bird.conf > "$work/local.conf"

ctl() {
    birdc -s "$work/$1.ctl" "$2"
}
start() {
    name=$1
    if [ "$name" = remote ]; then set -- nsenter -t "$peer" -n; else set --; fi
    "$@" setpriv --bounding-set=-all,+net_admin bird -f -c "$work/$name.conf" \
        -s "$work/$name.ctl" -P "$work/$name.pid" >/dev/null 2>&1 &
    last=$!
    pids="$pids $last"
    for _ in $(seq 1 50); do
        if ctl "$name" 'show status' >/dev/null 2>&1; then return; fi
        kill -0 "$last"
        sleep 0.1
    done
    exit 1
}
remote() {
    printf '%s\n' 'router id 192.0.2.12;
protocol device {}
protocol static samples {
    ipv6;
    route fddd:3e7b:1f01::/48 blackhole;
    route fddd:3e7b:1f01:1::/64 blackhole;
    route fd42:2790::e833:0/128 blackhole;
    route fd00:1234:5679::/48 blackhole;
    route fdec:a476:db6e::/48 blackhole;
    route 2001:db8::/48 blackhole;
    route ::/0 blackhole;
}
protocol bgp lab {
    local fd42:2790::e833:0 as 4242422790;
    neighbor fd42:2790::e833:1 as 4242420833;
    strict bind on;
    direct;
    connect delay time 1;
    connect retry time 2;
    ipv6 {
        import all;
        export filter {
            if proto != "samples" then reject;
            if false then bgp_path.prepend(64512);
            accept;
        };
    };' > "$work/remote.conf"
    if [ "$1" != unsigned ]; then
        printf '    authentication md5;\n    include "%s/%s.conf";\n' "$work" "$1" >> "$work/remote.conf"
    fi
    echo '}' >> "$work/remote.conf"
    start remote
}
counter() {
    awk -v field="$1" '
        /^TcpExt:/ && !n { for (i=2; i<=NF; i++) if ($i==field) n=i; next }
        /^TcpExt:/ && n { print $n; exit }
    ' /proc/net/netstat
}
reject() {
    before=$(counter "$2")
    remote "$1"
    for _ in $(seq 1 50); do
        if [ "$(counter "$2")" -gt "$before" ]; then break; fi
        sleep 0.2
    done
    test "$(counter "$2")" -gt "$before"
    ctl local 'show protocols asai' | awk '$1=="asai" && !/Established/ {ok=1} END {exit !ok}' || return 1
    kill "$last"
    wait "$last" || :
    echo "$1 rejected ($2 increased)"
}
established() {
    ctl local 'show protocols asai' | awk '/Established/ {ok=1} END {exit !ok}' || return 1
    ctl remote 'show protocols lab' | awk '/Established/ {ok=1} END {exit !ok}'
}
expect_routes() {
    for _ in $(seq 1 50); do
        routes=$(ctl remote 'show route protocol lab')
        prefixes=$(printf '%s\n' "$routes" | awk '/^[[:xdigit:]:]+\/[0-9]+ / {print $1}')
        if [ "$prefixes" = "$1" ]; then
            established
            return
        fi
        sleep 0.2
    done
    echo "Unexpected route set on the lab peer" >&2
    exit 1
}
start local
reject wrong TCPMD5Failure
reject unsigned TCPMD5NotFound
remote asai-md5
for _ in $(seq 1 50); do
    if established; then break; fi
    sleep 0.2
done
established
ss -H -lnt 'sport = :179' | awk 'NR==1 && $4=="[fd42:2790::e833:1]:179" {ok=1} END {exit !(ok && NR==1)}'
for _ in $(seq 1 50); do
    if ip -6 route get fddd:3e7b:1f01::1 >/dev/null 2>&1; then break; fi
    sleep 0.2
done
ctl local 'show route protocol asai all'
ctl local 'show route filtered protocol asai count'
ctl local 'show route export table asai.ipv6 all'
ip -6 route
ctl local 'show route protocol asai count' | awk '/^1 of / {ok=1} END {exit !ok}'
ctl local 'show route filtered protocol asai count' | awk '/^6 of / {ok=1} END {exit !ok}'
ip -6 route get fddd:3e7b:1f01::1 | awk '/dev wg0/ && /src fdec:a476:db6e::1 / {ok=1} END {exit !ok}'
ctl local 'show route export asai count' | awk '/^0 of / {ok=1} END {exit !ok}'
expect_routes ""
echo "Matching credentials established IPv6 BGP with exports closed"

# Reconfigure only this lab instance and check the receiver's routing table.
awk '{sub("ANNOUNCE = false", "ANNOUNCE = true"); print}' "$work/local.conf" > "$work/open.conf"
ctl local "configure \"$work/open.conf\""
expect_routes fdec:a476:db6e::/48
echo "Only the locally originated /48 reached the lab peer"
ctl local 'show route export table asai.ipv6 all'

awk '{sub("protocol static owned", "protocol static other"); print}' "$work/open.conf" > "$work/other.conf"
ctl local "configure \"$work/other.conf\""
expect_routes ""
ctl local 'show route protocol other count' | awk '/^4 of / {ok=1} END {exit !ok}'
echo "The same /48 from a different protocol was withdrawn"

# An extra AS makes even the exact approved prefix ineligible.
awk '{sub("if false then", "if true then"); print}' "$work/remote.conf" > "$work/transit.conf"
ctl remote "configure \"$work/transit.conf\""
for _ in $(seq 1 50); do
    if ! ip -6 route get fddd:3e7b:1f01::1 >/dev/null 2>&1; then break; fi
    sleep 0.2
done
established
ctl local 'show route filtered protocol asai count' | awk '/^7 of / {ok=1} END {exit !ok}'
if ip -6 route get fddd:3e7b:1f01::1 >/dev/null 2>&1; then exit 1; fi
echo "Transit path rejected and kernel route withdrawn"
