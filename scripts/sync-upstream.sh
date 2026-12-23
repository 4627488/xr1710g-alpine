#!/usr/bin/env bash
# DTS and the tested 6.18 patch set are taken from upstream OpenWrt.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d "$ROOT_DIR/.sync-tmp.XXXXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
OPENWRT_REPO="${OPENWRT_REPO:-https://github.com/openwrt/openwrt.git}"
OPENWRT_REV="${OPENWRT_REV:-dad8b7a1014e362f79dc80c8f76438d6b224a28b}"

echo "[1/5] Fetching OpenWrt $OPENWRT_REV"
git init -q "$WORK_DIR/openwrt"
(
	cd "$WORK_DIR/openwrt"
	git remote add origin "$OPENWRT_REPO"
	git sparse-checkout init --cone
	git sparse-checkout set target/linux/airoha/dts target/linux/airoha/patches-6.18 package/firmware/rtl826x-firmware
	git fetch --depth 1 --filter=blob:none origin "$OPENWRT_REV"
	git checkout -q --detach FETCH_HEAD
)
echo "[2/5] Syncing XR1710G Device Tree sources..."
DTS_DST="$ROOT_DIR/aports/linux-xr1710g/dts"
rm -rf "$DTS_DST"
mkdir -p "$DTS_DST"
cp -a "$WORK_DIR/openwrt/target/linux/airoha/dts/"an7581* "$DTS_DST/" 2>/dev/null || true
cp -a "$WORK_DIR/openwrt/target/linux/airoha/dts/"en7581* "$DTS_DST/" 2>/dev/null || true

echo "[3/5] Syncing non-upstream AN7581 / XR1710G kernel patches..."
PATCH_DST="$ROOT_DIR/aports/linux-xr1710g/patches"
rm -rf "$PATCH_DST"
mkdir -p "$PATCH_DST"

while IFS= read -r name; do
	cp "$WORK_DIR/openwrt/target/linux/airoha/patches-6.18/$name" "$PATCH_DST/"
done < "$ROOT_DIR/aports/linux-xr1710g/openwrt-patches.list"

echo "[4/5] Syncing XR1710G firmware blobs from upstream linux-firmware..."
FW_DST="$ROOT_DIR/aports/xr1710g-firmware/firmware"
rm -rf "$FW_DST"
mkdir -p "$FW_DST"/{airoha,mediatek/mt7996,rtl_nic}
git clone --depth 1 --filter=blob:none --sparse https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git "$WORK_DIR/fw"
(
	cd "$WORK_DIR/fw"
	git sparse-checkout set airoha mediatek/mt7996 rtl_nic
)
cp -a "$WORK_DIR/fw/airoha/"* "$FW_DST/airoha/"
cp -a "$WORK_DIR/fw/mediatek/mt7996/"* "$FW_DST/mediatek/mt7996/"
cp -a "$WORK_DIR/fw/rtl_nic/"rtl826* "$FW_DST/rtl_nic/" 2>/dev/null || true

echo "[5/5] Building RTL8261BE PHY firmware from the OpenWrt recipe"
(
	recipe="$WORK_DIR/openwrt/package/firmware/rtl826x-firmware"
	cd "$WORK_DIR"
	git init -q realtek
	cd realtek
	git fetch -q --depth 1 https://github.com/balika011/realtek_phy_firmware 0cd4abe2b0bf197f75c27088f86a74c7ddb103b4
	git checkout -q --detach FETCH_HEAD
	cp "$recipe"/src/*.c .
	for patch_file in "$recipe"/patches/*.patch; do patch -p1 --batch < "$patch_file"; done
	"${HOSTCC:-cc}" rtl8261n_rtl8264b.c phy_patch.c -o phy_patch
	./phy_patch
	sha256sum -c <<'SUMS'
ae1963b2a84a17eaa2fb9052591bdb5152838feda045d7313f45a8608b918533  rtl8261n.bin
7a0bcf605739d6f780e0799bbea0c73acf56c9a4cbba015da5d27589bf4352ca  rtl8264b.bin
SUMS
	cp rtl8261n.bin rtl8264b.bin "$FW_DST/"
)
echo "Sync complete:"
ls -1 "$PATCH_DST"
