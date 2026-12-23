#!/bin/sh
# Run as root. Only kernel module loading can outlive this network namespace.
set -eu
exec unshare -n sh -eu <<'NETNS'
ip link set lo up
ip tuntap add dev xrtest mode tun
ip link set xrtest up
for family in 4 6; do
    ip -"$family" rule add pref 100 fwmark 0x1234 lookup 100
    ip -"$family" route add local default dev lo table 100
done
ip -4 route get 192.0.2.1 mark 0x1234 | grep 'local .*dev lo'
ip -6 route get 2001:db8::1 mark 0x1234 | grep 'local .*dev lo'
nft -f - <<'NFT'
table inet xrtest {
    chain pre {
        type filter hook prerouting priority mangle; policy accept;
        fib daddr type local return
        meta l4proto tcp socket transparent 1 accept
        meta l4proto { tcp, udp } tproxy to :12345 meta mark set 0x1234 accept
    }
    chain out {
        type filter hook output priority mangle; policy accept;
        ct mark set meta mark
        tcp dport 443 queue num 100 bypass
    }
    chain dns_redirect {
        type nat hook prerouting priority dstnat; policy accept;
        udp dport 53 redirect to :1053
    }
}
NFT
ip link add xrshaper type ifb
ip link set xrshaper up
tc qdisc add dev xrshaper root cake bandwidth 100mbit
tc qdisc add dev xrtest clsact
tc filter add dev xrtest ingress matchall action mirred egress redirect dev xrshaper
tc qdisc show dev xrshaper | grep cake
echo 'PASS: dual-stack routing, TUN, nftables interception, queue and ingress shaping'
NETNS
