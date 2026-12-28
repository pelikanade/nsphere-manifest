#!/bin/sh
# Run in an empty network namespace, with BIRD 2, iproute2, gawk and coreutils.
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

# The two BIRD listeners bind distinct IPv6 addresses in the same namespace.
# No WireGuard interface, underlay or real credentials are involved.
ip link set lo up
ip link add wg0 type dummy
ip link set wg0 up
ip -6 addr add fd42:2790::e833:0/128 dev lo nodad
ip -6 addr add fd42:2790::e833:1/128 dev lo nodad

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
    { sub("/run/asai-md5.conf", dir "/asai-md5.conf"); print }
    /protocol static owned/ { owned = 1 }
    owned && /ipv6;/ {
        print "    route ::/0 blackhole;"
        print "    route fdec:a476:db6e:1::/64 blackhole;"
        print "    route fd00:1234:5678::/48 blackhole;"
        owned = 0
    }
' bird.conf > "$work/local.conf"
printf '%s\n' 'protocol bgp asai from asai_peer {
    neighbor PEER_IP as 64512;
    passive on;
}' >> "$work/local.conf"

ctl() {
    birdc -s "$work/$1.ctl" "$2"
}
start() {
    bird -f -c "$work/$1.conf" -s "$work/$1.ctl" -P "$work/$1.pid" >/dev/null 2>&1 &
    last=$!
    pids="$pids $last"
    for _ in $(seq 1 50); do
        if ctl "$1" 'show status' >/dev/null 2>&1; then return; fi
        kill -0 "$last"
        sleep 0.1
    done
    exit 1
}
remote() {
    printf '%s\n' 'router id 192.0.2.12;
protocol device {}
protocol static link6 {
    ipv6;
    route fd42:2790::e833:1/128 via "wg0";
}
protocol bgp lab {
    local fd42:2790::e833:0 as 64512;
    neighbor fd42:2790::e833:1 as 4242420833;
    strict bind on;
    multihop 2;
    connect delay time 1;
    connect retry time 2;
    ipv6 { import all; export none; };' > "$work/remote.conf"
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
ctl local 'show route export asai count' | awk '/^0 of / {ok=1} END {exit !ok}'
expect_routes ""
echo "Matching credentials established IPv6 BGP with exports closed"

# Reconfigure only this lab instance and check the receiver's routing table.
awk '{sub("ANNOUNCE = false", "ANNOUNCE = true"); print}' "$work/local.conf" > "$work/open.conf"
ctl local "configure \"$work/open.conf\""
expect_routes fdec:a476:db6e::/48
echo "Only the locally originated /48 reached the lab peer"

awk '{sub("protocol static owned", "protocol static other"); print}' "$work/open.conf" > "$work/other.conf"
ctl local "configure \"$work/other.conf\""
expect_routes ""
ctl local 'show route protocol other count' | awk '/^4 of / {ok=1} END {exit !ok}'
echo "The same /48 from a different protocol was withdrawn"
