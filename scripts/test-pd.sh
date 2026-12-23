#!/bin/sh
# Exercise the actual BusyBox hook without touching the host's links or state.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed "s|^state=/run/xr-pd$|state=$tmp/state|" configs/xr-pd-event > "$tmp/event"
grep -Fqx "state=$tmp/state" "$tmp/event"
cat > "$tmp/ip" <<'EOF'
#!/bin/sh
echo "$*" >> "$calls"
EOF
chmod +x "$tmp/ip"
export calls="$tmp/calls" PATH="$tmp:$PATH" interface=ppp0 ipv6prefix_lease=3600
export ipv6prefix=2001:0db8:0000:abc0:0000:0000:0000:0000/60
sh "$tmp/event" bound
grep -qx '2001:0db8:0000:abc0::1/64' "$tmp/state/br-lan"
grep -qx '2001:0db8:0000:abc1::1/64' "$tmp/state/br-iot"
sh "$tmp/event" renew
! grep -q 'addr del' "$calls" || exit 1
ipv6prefix=2001:0db8:0000:1234:0000:0000:0000:0000/64 sh "$tmp/event" renew
test ! -e "$tmp/state/br-iot"
test "$(grep -c 'addr del' "$calls")" = 2
if ipv6prefix=invalid/60 sh "$tmp/event" bound; then exit 1; fi
grep -qx '2001:0db8:0000:1234::1/64' "$tmp/state/br-lan"
sh "$tmp/event" deconfig
test ! -e "$tmp/state/br-lan"
echo 'PASS: bind, renewal, renumber, /64 fallback, invalid input and loss'
