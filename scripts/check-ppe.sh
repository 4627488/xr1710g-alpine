#!/bin/sh
# Sample counters on the router while a LAN client downloads a large direct file.
# Optional arguments select the original source address and TCP source port.
set -eu
ct=/proc/net/nf_conntrack
bind=/sys/kernel/debug/ppe/bind
[ -r "$ct" ] && [ -r "$bind" ] || {
    echo "Require conntrack procfs and Airoha PPE debugfs" >&2
    exit 2
}
case $# in 0|2) ;; *) echo "usage: $0 [client-ip tcp-source-port]" >&2; exit 2 ;; esac
printf 'sample selected_hw_flows global_ppe_entries\n'
i=0
seen=0
while [ "$i" -lt 30 ]; do
    count=$(awk -v addr="${1:-}" -v port="${2:-}" '
        /\[HW_OFFLOAD\]/ {
            if (addr == "") { n++; next }
            if ($3 != "tcp") next
            for (j=1; j<=NF; j++) {
                if ($j ~ /^src=/) {
                    if ($j == "src=" addr && $(j+2) == "sport=" port) n++
                    break
                }
            }
        }
        END {print n+0}
    ' "$ct")
    entries=$(wc -l < "$bind")
    i=$((i+1))
    printf '%s %s %s\n' "$i" "$count" "$entries"
    if [ "$count" -gt 0 ] && [ "$entries" -gt 0 ]; then
        seen=$((seen+1))
    fi
    sleep 0.2
done
echo "Concurrent samples: $seen/30"
[ "$seen" -gt 0 ]
