#!/usr/bin/env bash
# Syncs ONLY the minimal non-upstream XR1710G DTS, kernel patches, and firmware
# from 4627488/openwrt (xr1710g branch) into aports/ so linux-xr1710g stays on
# mainline Linux 7.x without carrying 180+ already-upstreamed backports.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$ROOT_DIR/.sync-tmp"
OPENWRT_REPO="${OPENWRT_REPO:-https://github.com/4627488/openwrt.git}"
OPENWRT_BRANCH="${OPENWRT_BRANCH:-xr1710g}"

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "[1/4] Sparse-cloning 4627488/openwrt ($OPENWRT_BRANCH)..."
git clone --depth 1 --filter=blob:none --sparse -b "$OPENWRT_BRANCH" "$OPENWRT_REPO" "$WORK_DIR/openwrt"
(
	cd "$WORK_DIR/openwrt"
	git sparse-checkout set \
		target/linux/airoha/dts \
		target/linux/airoha/patches-6.18 \
		.github/xr1710g
)

echo "[2/4] Syncing XR1710G Device Tree sources..."
DTS_DST="$ROOT_DIR/aports/linux-xr1710g/dts"
rm -rf "$DTS_DST"
mkdir -p "$DTS_DST"
cp -a "$WORK_DIR/openwrt/target/linux/airoha/dts/"an7581* "$DTS_DST/" 2>/dev/null || true
cp -a "$WORK_DIR/openwrt/target/linux/airoha/dts/"en7581* "$DTS_DST/" 2>/dev/null || true

echo "[3/4] Syncing non-upstream AN7581 / XR1710G kernel patches..."
PATCH_DST="$ROOT_DIR/aports/linux-xr1710g/patches"
rm -rf "$PATCH_DST"
mkdir -p "$PATCH_DST"

# Sync ONLY AN7581/EN7581 v7.4+ / non-upstream dt-bindings & driver patches (skip unrelated AN7583/AN7589/EN751221)
for f in "$WORK_DIR/openwrt/target/linux/airoha/patches-6.18/"*.patch; do
	[ -f "$f" ] || continue
	base="$(basename "$f")"
	case "$base" in
		*7583*|*7589*|*751221*|*en7523-add-support-for-AN758*)
			continue
			;;
	esac
	if grep -qE 'dt-bindings/|scu-ssr|en7523-clk|en7581-reset' "$f" 2>/dev/null; then
		cp -a "$f" "$PATCH_DST/"
		continue
	fi
	case "$base" in
		*v7.4*|*v7.5*|310-*|402-09-*|915-*|920-*|924-*)
			cp -a "$f" "$PATCH_DST/"
			;;
	esac
done

# XR1710G fork hardware patches (RTL826x link speed, dual-HIF, NPU memory, DFS, EHT320)
for f in \
	950-xr1710g-link.patch \
	npu-memory.patch \
	999-z1-xr1710g-hif.patch \
	999-z2-mt7996-dfs.patch \
	eht320.patch
do
	[ -f "$WORK_DIR/openwrt/.github/xr1710g/$f" ] && cp -a "$WORK_DIR/openwrt/.github/xr1710g/$f" "$PATCH_DST/"
done

echo "[4/4] Syncing XR1710G firmware blobs from upstream linux-firmware..."
FW_DST="$ROOT_DIR/aports/xr1710g-firmware/firmware"
rm -rf "$FW_DST"
mkdir -p "$FW_DST"/{airoha,mediatek/mt7996,rtl_nic}
git clone --depth 1 --filter=blob:none --sparse https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git "$WORK_DIR/fw"
(
	cd "$WORK_DIR/fw"
	git sparse-checkout set airoha mediatek/mt7996 rtl_nic
)
cp -a "$WORK_DIR/fw/airoha/"* "$FW_DST/airoha/" 2>/dev/null || true
cp -a "$WORK_DIR/fw/mediatek/mt7996/"* "$FW_DST/mediatek/mt7996/" 2>/dev/null || true
cp -a "$WORK_DIR/fw/rtl_nic/"rtl826* "$FW_DST/rtl_nic/" 2>/dev/null || true

echo "Sync complete:"
ls -1 "$PATCH_DST"
