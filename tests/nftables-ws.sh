#!/usr/bin/env bash
# Usage: bash tests/nftables-ws.sh RULESET PUBLISHED_PORT LAB_IPV4_CIDR
# Requires Linux user namespaces, iproute2, nftables, curl and python3. No sudo.
set -euo pipefail
rules=$(realpath "${1:?pass the generated workstation nftables rules}")
port=${2:?pass the published TCP port}
lab=${3:?pass the allowed IPv4 subnet in CIDR notation}
[[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || { printf 'Invalid port: %s\n' "$port" >&2; exit 1; }
export PATH="$(readlink -f /run/current-system/sw)/bin:$PATH"
exec unshare --user --map-root-user --mount --propagation private --net --pid \
  --fork --kill-child --mount-proc bash -seu -o pipefail -- "$rules" "$port" "$lab" <<'TEST'
port=$2
read -r host client prefix < <(python3 -I -c '
import ipaddress, sys
network = ipaddress.IPv4Network(sys.argv[1])
hosts = network.hosts()
print(next(hosts), next(hosts), network.prefixlen)
' "$3")
mount -t tmpfs tmpfs /run
mkdir -p /run/nftables /run/web
touch /run/nftables/deletions.nft
printf 'ok\n' > /run/web/ready
ip link set lo up
sysctl -qw net.ipv4.ip_forward=1
for n in client app; do
  ip netns add "$n"
  ip -n "$n" link set lo up
  ip link add "$n" type veth peer name eth0 netns "$n"
  ip link set "$n" up
  ip -n "$n" link set eth0 up
done
ip addr add "$host/$prefix" dev client
ip addr add 192.0.2.1/24 dev client
ip -6 addr add fd00::1/64 dev client nodad
ip -n client addr add "$client/$prefix" dev eth0
ip -n client addr add 192.0.2.2/24 dev eth0
ip -n client -6 addr add fd00::2/64 dev eth0 nodad
ip addr add 172.19.0.1/24 dev app
ip -n app addr add 172.19.0.2/24 dev eth0
ip -n app route add default via 172.19.0.1

serve() { python3 -m http.server "$1" --bind "$2" --directory /run/web; }
ip netns exec app python3 -m http.server 8080 --bind 172.19.0.2 --directory /run/web >/dev/null 2>&1 &
serve "$port" fd00::1 >/dev/null 2>&1 &
serve 12345 172.19.0.1 >/dev/null 2>&1 &
# Model Docker's IPv4 DNAT and an IPv6 host-side proxy listener separately.
nft 'add table ip mock_docker'
nft 'add chain ip mock_docker publish { type nat hook prerouting priority dstnat; policy accept; }'
nft "add rule ip mock_docker publish ip daddr $host tcp dport $port dnat to 172.19.0.2:8080"

fetch() {
  ip netns exec "$1" curl -g --noproxy '*' -fsS --connect-timeout 1 --max-time 2 \
    --interface "$2" "http://$3/ready"
}
allowed() { [[ $(fetch "$@") == ok ]]; }
blocked() { local rc=0; fetch "$@" >/dev/null 2>&1 || rc=$?; [[ $rc == 28 ]]; }
check() { "$@" || { printf 'FAIL: %s\n' "$*" >&2; exit 1; }; printf 'PASS: %s\n' "$*"; }

# Establish a positive control for *each* path before checking for drops.
for i in {1..30}; do allowed client "$client" "$host:$port" 2>/dev/null && break; sleep .1; done
check allowed client "$client" "$host:$port"
check allowed client 192.0.2.2 "$host:$port"
check allowed client fd00::2 "[fd00::1]:$port"
check allowed app 172.19.0.2 172.19.0.1:12345
nft -f "$1"
check allowed client "$client" "$host:$port"
check blocked client 192.0.2.2 "$host:$port"
check blocked client fd00::2 "[fd00::1]:$port"
check allowed app 172.19.0.2 172.19.0.1:12345
TEST
