#!/usr/bin/env bash
# Bootstraps a 100% pure Alpine Linux aarch64 rootfs from official Alpine edge +
# our custom xr1710g APK repository using `apk --root ... --initdb add xr1710g-base`,
# then packages U-Boot FIT images:
#   - build/xr1710g-alpine-initramfs.itb  (SAFE TFTP RAM-boot image)
#   - build/xr1710g-alpine-sysupgrade.itb (SquashFS FIT image)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
ROOTFS="$BUILD_DIR/rootfs"
LOCAL_REPO="$ROOT_DIR/repo/aports"
ALPINE_MIRROR="${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}"

if [[ ! -d "$LOCAL_REPO/aarch64" ]]; then
	echo "Local APK repo not found at $LOCAL_REPO/aarch64. Run scripts/build-apks.sh first." >&2
	exit 1
fi

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS/etc/apk/keys" "$BUILD_DIR"

# Trust Alpine official keys + our local abuild signing key
cp -a /etc/apk/keys/* "$ROOTFS/etc/apk/keys/" 2>/dev/null || true
cp -a "$ROOT_DIR/repo/"*.pub "$ROOTFS/etc/apk/keys/" 2>/dev/null || true
cp -a "$HOME/.abuild/"*.pub "$ROOTFS/etc/apk/keys/" 2>/dev/null || true

cat > "$ROOTFS/etc/apk/repositories" <<EOF
${LOCAL_REPO}
${ALPINE_MIRROR}/edge/main
${ALPINE_MIRROR}/edge/community
EOF

echo "[1/4] Bootstrapping native Alpine rootfs via apk add xr1710g-base..."
apk --root "$ROOTFS" --arch aarch64 --initdb add --no-cache xr1710g-base

echo "[2/4] Installing default router configs & enabling OpenRC services..."
cp -a "$ROOT_DIR/configs/interfaces" "$ROOTFS/etc/network/interfaces"
cp -a "$ROOT_DIR/configs/dnsmasq.conf" "$ROOTFS/etc/dnsmasq.conf"
cp -a "$ROOT_DIR/configs/fstab" "$ROOTFS/etc/fstab"
cp -a "$ROOTFS/usr/share/xr1710g/nftables.nft" "$ROOTFS/etc/nftables.nft"
printf '%s\n' 'enable_forwarding="yes"' >> "$ROOTFS/etc/conf.d/nftables"
echo "xr1710g-alpine" > "$ROOTFS/etc/hostname"
ln -sf /sbin/init "$ROOTFS/init"
install -Dm755 "$ROOT_DIR/configs/xr1710g-ports" "$ROOTFS/etc/init.d/xr1710g-ports"
mkdir -p "$ROOTFS/lib/firmware"
for fw in airoha mediatek rtl_nic; do
	test -d "$ROOTFS/usr/lib/firmware/$fw"
	ln -sfn "../../usr/lib/firmware/$fw" "$ROOTFS/lib/firmware/$fw"
done
sed -i "1s|.*|https://4627488.github.io/xr1710g-alpine/aports|" "$ROOTFS/etc/apk/repositories"
sed -i 's/^DROPBEAR_OPTS=.*/DROPBEAR_OPTS="-s -p 192.168.1.1:22"/' "$ROOTFS/etc/conf.d/dropbear"

install -Dm755 "$ROOT_DIR/configs/xr-pd" "$ROOTFS/etc/init.d/xr-pd"
install -Dm755 "$ROOT_DIR/configs/xr-pd-event" "$ROOTFS/etc/ppp/xr-pd-event"
install -Dm755 "$ROOT_DIR/configs/ppp-ipv6-down" "$ROOTFS/etc/ppp/ipv6-down"
install -Dm755 "$ROOT_DIR/configs/ppp-ipv6-up" "$ROOTFS/etc/ppp/ipv6-up"
install -Dm755 "$ROOT_DIR/configs/xr-wan" "$ROOTFS/etc/init.d/xr-wan"
install -Dm755 "$ROOT_DIR/configs/xr-storage" "$ROOTFS/etc/xr-storage"
printf '%s\n' nf_conntrack nf_flow_table_inet nft_flow_offload pppoe mt7996e >> "$ROOTFS/etc/modules"
printf '%s\n' 'nameserver 127.0.0.1' > "$ROOTFS/etc/resolv.conf"
for fw in rtl8261n.bin rtl8264b.bin; do test -s "$ROOTFS/lib/firmware/$fw"; done
# Enable standard Alpine + XR1710G OpenRC services
for svc in devfs procfs sysfs dmesg mdev hwdrivers; do
	ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/sysinit/$svc"
done
for svc in fsck root localmount modules sysctl hostname bootmisc syslog klogd xr1710g-ports networking xr1710g-fan; do
	ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/boot/$svc"
done
for svc in dropbear nftables xr1710g-npu-offload dnsmasq chronyd; do
	ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/default/$svc"
done
for svc in mount-ro killprocs; do
	ln -sf "/etc/init.d/$svc" "$ROOTFS/etc/runlevels/shutdown/$svc"
done

echo "[3/4] Packing initramfs (cpio.gz) & SquashFS..."
KERNEL="$ROOTFS/boot/vmlinuz-xr1710g"
DTB="$ROOTFS/boot/dtbs-xr1710g/airoha/an7581-gemtek_xr1710g-ubi.dtb"
cp "$DTB" "$BUILD_DIR/ramboot.dtb"
fdtput -t s "$BUILD_DIR/ramboot.dtb" /chosen bootargs 'console=ttyS0,115200 earlycon panic=20 rdinit=/sbin/init'
gzip -9 -c "$KERNEL" > "$BUILD_DIR/vmlinuz-xr1710g.gz"

(cd "$ROOTFS" && find . -path ./boot -prune -o -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "$BUILD_DIR/rootfs.cpio.gz")
mksquashfs "$ROOTFS" "$BUILD_DIR/rootfs.squashfs" -comp xz -b 256k -noappend -no-xattrs >/dev/null

echo "[4/4] Building U-Boot FIT (.itb) images..."
cat > "$BUILD_DIR/initramfs.its" <<EOF
/dts-v1/;
/ {
	description = "Alpine Linux (aarch64) Initramfs FIT for Gemtek XR1710G";
	#address-cells = <1>;
	images {
		kernel-1 {
			description = "Mainline Linux (linux-xr1710g)";
			data = /incbin/("$BUILD_DIR/vmlinuz-xr1710g.gz");
			type = "kernel"; arch = "arm64"; os = "linux"; compression = "gzip";
			load = <0x80200000>; entry = <0x80200000>;
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		fdt-1 {
			description = "Gemtek XR1710G (UBI) DTB";
			data = /incbin/("$BUILD_DIR/ramboot.dtb");
			type = "flat_dt"; arch = "arm64"; compression = "none";
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		ramdisk-1 {
			description = "Alpine Linux aarch64 Initramfs";
			data = /incbin/("$BUILD_DIR/rootfs.cpio.gz");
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
mkimage -f "$BUILD_DIR/initramfs.its" "$BUILD_DIR/xr1710g-alpine-initramfs.itb"

cat > "$BUILD_DIR/sysupgrade.its" <<EOF
/dts-v1/;
/ {
	description = "Alpine Linux (aarch64) Persistent FIT for Gemtek XR1710G";
	#address-cells = <1>;
	images {
		kernel-1 {
			description = "Mainline Linux (linux-xr1710g)";
			data = /incbin/("$BUILD_DIR/vmlinuz-xr1710g.gz");
			type = "kernel"; arch = "arm64"; os = "linux"; compression = "gzip";
			load = <0x80200000>; entry = <0x80200000>;
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		fdt-1 {
			description = "Gemtek XR1710G (UBI) DTB";
			data = /incbin/("$DTB");
			type = "flat_dt"; arch = "arm64"; compression = "none";
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
		rootfs-1 {
			description = "Alpine Linux aarch64 SquashFS";
			data = /incbin/("$BUILD_DIR/rootfs.squashfs");
			type = "filesystem"; arch = "arm64"; compression = "none";
			hash-1 { algo = "crc32"; }; hash-2 { algo = "sha1"; };
		};
	};
	configurations {
		default = "config-1";
		config-1 { kernel = "kernel-1"; fdt = "fdt-1"; loadables = "rootfs-1"; };
	};
};
EOF
mkimage -E -B 0x1000 -f "$BUILD_DIR/sysupgrade.its" "$BUILD_DIR/xr1710g-alpine-sysupgrade.itb"

ls -lh "$BUILD_DIR"/*.itb
