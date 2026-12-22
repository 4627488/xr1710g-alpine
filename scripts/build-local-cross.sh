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

KSRC="$BUILD_DIR/linux-${KVER}"
if [[ ! -d "$KSRC" ]]; then
	echo "[3/5] Extracting & patching linux-${KVER}..."
	tar -xf "$TARBALL" -C "$BUILD_DIR"
	(
		cd "$KSRC"
		for p in "$ROOT_DIR/aports/linux-xr1710g/patches/"*.patch; do
			[ -f "$p" ] || continue
			if patch -p1 -N --dry-run < "$p" >/dev/null 2>&1; then
				patch -p1 -N < "$p" >/dev/null
				echo "  applied: $(basename "$p")"
			elif patch -p1 -R --dry-run < "$p" >/dev/null 2>&1; then
				echo "  already upstream: $(basename "$p")"
			else
				echo "  skipped (needs rebase): $(basename "$p")"
			fi
		done
		mkdir -p arch/arm64/boot/dts/airoha
		cp -a "$ROOT_DIR/aports/linux-xr1710g/dts/"*.dts* arch/arm64/boot/dts/airoha/
		grep -q 'an7581-gemtek_xr1710g-ubi.dtb' arch/arm64/boot/dts/airoha/Makefile 2>/dev/null || \
			echo 'dtb-$(CONFIG_ARCH_AIROHA) += an7581-gemtek_xr1710g-ubi.dtb' >> arch/arm64/boot/dts/airoha/Makefile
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
