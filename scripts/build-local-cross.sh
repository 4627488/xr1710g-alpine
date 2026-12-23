#!/usr/bin/env bash
# Fast local x86_64 -> aarch64 cross-build on Arch Linux (uses all CPU cores + ccache).
# Compiles mainline Linux 7.3.10 + XR1710G DTB + modules in ~2-3 minutes, then bootstraps
# Alpine edge aarch64 rootfs via Docker and outputs U-Boot FIT (.itb) images.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build-local"
KVER="${KVER:-7.3.10}"
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$BUILD_DIR" "$ROOT_DIR/.cache/distfiles" "$ROOT_DIR/.cache/ccache"

echo "[1/5] Syncing XR1710G DTS, non-upstream patches & firmware..."
"$ROOT_DIR/scripts/sync-upstream.sh"

TARBALL="$ROOT_DIR/.cache/distfiles/linux-${KVER}.tar.xz"
if [[ ! -f "$TARBALL" ]]; then
	echo "[2/5] Downloading linux-${KVER}.tar.xz..."
	curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v${KVER%%.*}.x/linux-${KVER}.tar.xz" -o "$TARBALL"
fi

inputs=$(cd "$ROOT_DIR/aports/linux-xr1710g" && sha256sum openwrt-patches.list *.patch patches/*.patch dts/*.dts* | sha256sum | cut -c1-16)
mkdir -p "$BUILD_DIR/$inputs"
KSRC="$BUILD_DIR/$inputs/linux-${KVER}"
if [[ ! -e "$KSRC/.xr-ready" ]]; then
	echo "[3/5] Extracting & patching linux-${KVER}..."
	tar -xf "$TARBALL" -C "$BUILD_DIR/$inputs"
	(
		cd "$KSRC"
		while IFS= read -r name; do
			patch -p1 --batch -N < "$ROOT_DIR/aports/linux-xr1710g/patches/$name" || exit 1
		done < "$ROOT_DIR/aports/linux-xr1710g/openwrt-patches.list"
		mkdir -p arch/arm64/boot/dts/airoha
		cp -a "$ROOT_DIR/aports/linux-xr1710g/dts/"*.dts* arch/arm64/boot/dts/airoha/
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-phylink-7.3.patch"
		patch -p1 --batch < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-7.3.patch"
		patch -p1 --batch < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-link-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-env-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-dma-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-usb-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-eip93-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-pcs-calibration-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-cpufreq-bindings-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-cpufreq-7.3.patch"
		patch -p1 --batch -F0 < "$ROOT_DIR/aports/linux-xr1710g/xr1710g-cpufreq-dts-7.3.patch"
		grep -q 'an7581-gemtek_xr1710g-ubi.dtb' arch/arm64/boot/dts/airoha/Makefile 2>/dev/null || \
			echo 'dtb-$(CONFIG_ARCH_AIROHA) += an7581-gemtek_xr1710g-ubi.dtb' >> arch/arm64/boot/dts/airoha/Makefile
		touch .xr-ready
	)
fi

echo "[4/5] Cross-compiling linux-${KVER} on ${JOBS} threads (ccache + aarch64-linux-gnu-gcc)..."
export CCACHE_DIR="$ROOT_DIR/.cache/ccache"
export CCACHE_MAXSIZE="2G"
(
	cd "$KSRC"
	make ARCH=arm64 CROSS_COMPILE="ccache aarch64-linux-gnu-" defconfig
	scripts/kconfig/merge_config.sh -m .config "$ROOT_DIR/aports/linux-xr1710g/config-xr1710g.aarch64"
	make ARCH=arm64 CROSS_COMPILE="ccache aarch64-linux-gnu-" olddefconfig
	# Check the resolved kernel config after Kconfig dependency resolution.
	grep -qx "# CONFIG_MT7996_NPU is not set" .config || { echo "Use native MT7996 DMA on XR1710G" >&2; exit 1; }
	grep -qx "CONFIG_MT7996E=m" .config || exit 1
	grep -qx "# CONFIG_NET_AIROHA_FLOW_STATS is not set" .config || { echo "Incompatible PPE statistics command" >&2; exit 1; }
	for sym in AIROHA_CPU_PM_DOMAIN AIROHA_SCU ARM_AIROHA_SOC_CPUFREQ CPUFREQ_DT CPU_FREQ_DEFAULT_GOV_SCHEDUTIL CPU_FREQ_THERMAL AIROHA_THERMAL FWNODE_PCS NET_VENDOR_AIROHA NET_AIROHA NET_AIROHA_NPU MDIO_AIROHA PHY_AIROHA_PCIE PHY_AIROHA_AN7581_USB CRYPTO_DEV_EIP93 MEDIATEK_GE_SOC_PHY LEDS_TRIGGER_NETDEV NVMEM_LAYOUT_U_BOOT_ENV PCS_AIROHA_AN7581 NET_DSA NET_DSA_MT7530 NET_DSA_MT7530_MMIO NET_DSA_TAG_MTK REALTEK_PHY I2C_MT7621 SENSORS_NCT7802 MTD_UBI_NVMEM BLK_DEV_INITRD RD_GZIP; do
		grep -qx "CONFIG_$sym=y" .config || { echo "XR1710G requires built-in CONFIG_$sym" >&2; exit 1; }
	done
	# Check the resolved features, including implicit Kconfig dependencies.
	grep -qx 'CONFIG_DEFAULT_TCP_CONG="bbr"' .config || exit 1
	grep -qx 'CONFIG_DEFAULT_NET_SCH="fq"' .config || exit 1
	for sym in SYN_COOKIES TCP_CONG_BBR TCP_CONG_CUBIC NET_SCH_FQ TUN NET_NS IP_MULTIPLE_TABLES IPV6_MULTIPLE_TABLES NF_CONNTRACK_MARK; do
		grep -qx "CONFIG_$sym=y" .config || { echo "Missing built-in CONFIG_$sym" >&2; exit 1; }
	done
	for sym in NFT_REDIR NFT_TPROXY NFT_SOCKET NFT_FIB_INET NFT_QUEUE NETFILTER_NETLINK_QUEUE \
		NF_TPROXY_IPV4 NF_TPROXY_IPV6 NF_SOCKET_IPV4 NF_SOCKET_IPV6 NFT_FLOW_OFFLOAD \
		IFB NET_SCH_INGRESS NET_SCH_HTB NET_SCH_CAKE NET_CLS_MATCHALL NET_CLS_FW \
		NET_ACT_MIRRED NET_ACT_SKBEDIT; do
		grep -Eq "^CONFIG_$sym=[ym]$" .config || { echo "Missing CONFIG_$sym" >&2; exit 1; }
	done
	make ARCH=arm64 CROSS_COMPILE="ccache aarch64-linux-gnu-" -j"$JOBS" \
		Image modules airoha/an7581-gemtek_xr1710g-ubi.dtb

	rm -rf "$BUILD_DIR/kout"
	mkdir -p "$BUILD_DIR/kout/boot/dtbs-xr1710g/airoha"
	cp arch/arm64/boot/Image "$BUILD_DIR/kout/boot/vmlinuz-xr1710g"
	cp arch/arm64/boot/dts/airoha/an7581-gemtek_xr1710g-ubi.dtb "$BUILD_DIR/kout/boot/dtbs-xr1710g/airoha/"
	make ARCH=arm64 CROSS_COMPILE="aarch64-linux-gnu-" \
		INSTALL_MOD_PATH="$BUILD_DIR/kout" INSTALL_MOD_STRIP=1 modules_install >/dev/null
)

echo "[5/5] Kernel & DTB built! Summary:"
ls -lh "$BUILD_DIR/kout/boot/vmlinuz-xr1710g" "$BUILD_DIR/kout/boot/dtbs-xr1710g/airoha/an7581-gemtek_xr1710g-ubi.dtb"
du -sh "$BUILD_DIR/kout/lib/modules"
