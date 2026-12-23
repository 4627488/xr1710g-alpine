#!/bin/sh
# Read-only checks. Run as root while a LAN client is transferring data.
set -eu
warn=0
check() {
    label=$1
    shift
    if "$@"; then
        printf 'ok    %s\n' "$label"
    else
        printf 'check %s\n' "$label"
        warn=1
    fi
}

printf 'Kernel %s, Alpine %s\n' "$(uname -r)" "$(cat /etc/alpine-release)"
for port in lan2 lan3 lan4 wan; do
    check "$port present" test -d "/sys/class/net/$port"
    if [ "$(cat "/sys/class/net/$port/carrier" 2>/dev/null || :)" = 1 ]; then
        printf '      %s %s Mb/s\n' "$port" "$(cat "/sys/class/net/$port/speed")"
    elif [ "$port" = lan2 ] && command -v ethtool >/dev/null 2>&1; then
        # An external PHY may finish negotiation while the SoC PCS is down.
        speed=$(ethtool lan2 2>/dev/null | awk '/Speed:/ {print $2}')
        case "$speed" in
            [1-9]*Mb/s)
                printf 'check lan2 PHY reports %s without carrier. Recheck after negotiation and inspect PCS logs.\n' "$speed"
                warn=1
                ;;
        esac
    fi
done
for port in 3 4; do
    for color in amber green; do
        check "LAN$port $color LED" grep -qx 1 /sys/class/leds/*:"$color":lan-"$port"/offloaded
    done
done
check 'EIP93 registered' grep -q '^driver.*eip93' /proc/crypto
policy=/sys/devices/system/cpu/cpufreq/policy0
check 'CPU frequency policy' test -d "$policy"
if [ -d "$policy" ]; then
    check 'Shared CPU policy' grep -qx '0 1 2 3' "$policy/related_cpus"
    check 'CPU clock in OPP table' awk '
        NR == FNR { for (i = 1; i <= NF; i++) rates[$i] = 1; next }
        $1 in rates { ok = 1 }
        END { exit !ok }
    ' "$policy/scaling_available_frequencies" "$policy/cpuinfo_cur_freq"
    printf '      %s kHz (%s)\n' "$(cat "$policy/cpuinfo_cur_freq")" "$(cat "$policy/scaling_governor")"
fi
check 'CPU cooling device' grep -qx 'cpufreq-cpu0' /sys/class/thermal/cooling_device*/type
check 'TCP BBR' grep -qx bbr /proc/sys/net/ipv4/tcp_congestion_control
check 'Default FQ' grep -qx fq /proc/sys/net/core/default_qdisc
check 'SYN cookies' grep -qx 1 /proc/sys/net/ipv4/tcp_syncookies
check 'IPv4 forwarding' grep -qx 1 /proc/sys/net/ipv4/ip_forward
check 'PPPoE interface' test -d /sys/class/net/ppp0
check 'MT7996 module' test -d /sys/module/mt7996e
if dmesg | grep -Eq 'mt7996_mac_tx_free|L1 SER recovery start|chip full reset failed|failed getting NPU fw version'; then
    echo 'check MT7996 recovery or TX completion errors'
    warn=1
fi
if [ -e /proc/sys/net/ipv6/conf/ppp0/accept_ra ] && ip -6 route show default dev ppp0 | grep -q ^default; then
    check 'Prefix delegation service' rc-service xr-pd status
    check 'LAN delegated prefix' test -s /run/xr-pd/br-lan
fi
check 'Ethernet NPU bound' test -L /sys/bus/platform/devices/1e900000.npu/driver
dmesg | grep -E 'NPU (fw )?version:|pcs_config failed|cpufreq-dt:|Invalid calculated CRC32|WARNING:|chip full reset failed' || :
check 'nftables flowtable' nft list flowtable inet fw4 ft
if [ -r /sys/kernel/debug/ppe/bind ]; then
    printf 'PPE bound entries %s\n' "$(wc -l < /sys/kernel/debug/ppe/bind)"
fi
if [ -r /proc/net/nf_conntrack ]; then
    awk '/\[HW_OFFLOAD\]/{hw++} /\[OFFLOAD\]/{sw++} END{print "Hardware flows",hw+0,"software flows",sw+0}' /proc/net/nf_conntrack
fi
df -h /media/ubi
exit "$warn"
