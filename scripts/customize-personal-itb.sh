#!/usr/bin/env bash
# Inject private router configs (SSH authorized_keys, hostapd-phy0.{0,1,2}.conf,
# optional PPPoE credentials) locally into a downloaded xr1710g-alpine-initramfs.itb
# without ever committing secrets to Git.
#
# Usage:
#   sudo ./scripts/customize-personal-itb.sh \
#     --itb ./xr1710g-alpine-initramfs.itb \
#     --hostapd-dir /path/to/backup/configs/hostapd \
#     --ssh-key ~/.ssh/id_ed25519.pub \
#     [--pppoe-user USER --pppoe-pass PASS --pppoe-service SVC] \
#     [--out ./xr1710g-alpine-personal-initramfs.itb]

set -euo pipefail

ITB=""
HOSTAPD_DIR=""
SSH_KEY=""
PPPOE_USER=""
PPPOE_PASS=""
PPPOE_SVC=""
OUT="xr1710g-alpine-personal-initramfs.itb"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--itb)           ITB="$2"; shift 2 ;;
		--hostapd-dir)   HOSTAPD_DIR="$2"; shift 2 ;;
		--ssh-key)       SSH_KEY="$2"; shift 2 ;;
		--pppoe-user)    PPPOE_USER="$2"; shift 2 ;;
		--pppoe-pass)    PPPOE_PASS="$2"; shift 2 ;;
		--pppoe-service) PPPOE_SVC="$2"; shift 2 ;;
		--out)           OUT="$2"; shift 2 ;;
		*) echo "Unknown argument: $1" >&2; exit 1 ;;
	esac
done

[[ -f "$ITB" ]] || { echo "Missing --itb <xr1710g-alpine-initramfs.itb>" >&2; exit 1; }
[[ $EUID -eq 0 ]] || { echo "Run with sudo so cpio preserves root ownership & device nodes." >&2; exit 1; }

for cmd in dumpimage mkimage cpio gzip; do
	command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required tool: $cmd" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/rootfs"

echo "[1/4] Extracting kernel, DTB, and initramfs from $ITB..."
dumpimage -T flat_dt -p 0 -o "$WORK/kernel.gz" "$ITB"
dumpimage -T flat_dt -p 1 -o "$WORK/xr1710g.dtb" "$ITB"
dumpimage -T flat_dt -p 2 -o "$WORK/rootfs.cpio.gz" "$ITB"

echo "[2/4] Unpacking Alpine initramfs..."
(cd "$WORK/rootfs" && gzip -dc "$WORK/rootfs.cpio.gz" | cpio -idmu 2>/dev/null)

echo "[3/4] Injecting private configs..."
if [[ -n "$SSH_KEY" && -f "$SSH_KEY" ]]; then
	mkdir -p "$WORK/rootfs/root/.ssh" "$WORK/rootfs/etc/dropbear"
	chmod 700 "$WORK/rootfs/root/.ssh"
	cat "$SSH_KEY" > "$WORK/rootfs/root/.ssh/authorized_keys"
	chmod 600 "$WORK/rootfs/root/.ssh/authorized_keys"
	echo "  + Installed SSH public key: $SSH_KEY"
fi

if [[ -n "$HOSTAPD_DIR" && -d "$HOSTAPD_DIR" ]]; then
	mkdir -p "$WORK/rootfs/etc/hostapd"
	for idx in 0 1 2; do
		if [[ -f "$HOSTAPD_DIR/hostapd-phy0.${idx}.conf" ]]; then
			cp -a "$HOSTAPD_DIR/hostapd-phy0.${idx}.conf" "$WORK/rootfs/etc/hostapd/phy0.${idx}.conf"
			echo "  + Installed /etc/hostapd/phy0.${idx}.conf"
		fi
	done
fi

if [[ -n "$PPPOE_USER" && -n "$PPPOE_PASS" ]]; then
	mkdir -p "$WORK/rootfs/etc/ppp/peers"
	cat > "$WORK/rootfs/etc/ppp/peers/isp" <<EOF
plugin rp-pppoe.so wan
user "${PPPOE_USER}"
${PPPOE_SVC:+rp_pppoe_service "${PPPOE_SVC}"}
noauth
defaultroute
replacedefaultroute
usepeerdns
persist
maxfail 0
holdoff 5
mtu 1492
mru 1492
EOF
	printf '"%s" * "%s" *\n' "$PPPOE_USER" "$PPPOE_PASS" > "$WORK/rootfs/etc/ppp/chap-secrets"
	printf '"%s" * "%s" *\n' "$PPPOE_USER" "$PPPOE_PASS" > "$WORK/rootfs/etc/ppp/pap-secrets"
	chmod 600 "$WORK/rootfs/etc/ppp/chap-secrets" "$WORK/rootfs/etc/ppp/pap-secrets"
	cat >> "$WORK/rootfs/etc/network/interfaces" <<'EOF'

auto ppp0
iface ppp0 inet ppp
	provider isp
EOF
	# Ensure dnsmasq has standalone upstream DNS before any local proxy is installed
	cat >> "$WORK/rootfs/etc/dnsmasq.conf" <<'EOF'
server=223.5.5.5
server=119.29.29.29
EOF
	echo "  + Configured PPPoE (ppp0 on wan) + fallback upstream DNS"
fi

echo "[4/4] Repacking personalized FIT image -> $OUT"
(cd "$WORK/rootfs" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "$WORK/personal.cpio.gz")

cat > "$WORK/personal.its" <<EOF
/dts-v1/;
/ {
	description = "Alpine Linux (aarch64) Personalized Initramfs FIT for Gemtek XR1710G";
	#address-cells = <1>;
	images {
		kernel-1 {
			description = "Mainline Linux (linux-xr1710g)";
			data = /incbin/("$WORK/kernel.gz");
			type = "kernel"; arch = "arm64"; os = "linux"; compression = "gzip";
			load = <0x80080000>; entry = <0x80080000>;
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		fdt-1 {
			description = "Gemtek XR1710G (UBI) DTB";
			data = /incbin/("$WORK/xr1710g.dtb");
			type = "flat_dt"; arch = "arm64"; compression = "none";
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		ramdisk-1 {
			description = "Alpine Linux aarch64 Personalized Initramfs";
			data = /incbin/("$WORK/personal.cpio.gz");
			type = "ramdisk"; arch = "arm64"; os = "linux"; compression = "none";
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
	};
	configurations {
		default = "config-1";
		config-1 { kernel = "kernel-1"; fdt = "fdt-1"; ramdisk = "ramdisk-1"; };
	};
};
EOF

mkimage -f "$WORK/personal.its" "$OUT"
ls -lh "$OUT"
