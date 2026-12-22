#!/usr/bin/env bash
# Builds all 4 standard Alpine .apk packages in dependency order using abuild,
# producing a signed local Alpine aarch64 APK repository in ./repo/xr1710g/aarch64/.
#
# Run inside an Alpine Linux aarch64 environment (native ARM64 container or CI).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export REPODEST="$ROOT_DIR/repo"
export SRCDEST="${SRCDEST:-$ROOT_DIR/.cache/distfiles}"
export CCACHE_DIR="${CCACHE_DIR:-$ROOT_DIR/.cache/ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-1G}"
mkdir -p "$REPODEST" "$SRCDEST" "$CCACHE_DIR"

# Enable ccache in abuild if installed
if command -v ccache >/dev/null 2>&1; then
	export USE_CCACHE=1
	export PATH="/usr/lib/ccache/bin:$PATH"
	ccache -z || true
fi

# Generate ephemeral signing key and install its pubkey into /etc/apk/keys/
if [[ ! -d "$HOME/.abuild" ]] || ! ls "$HOME/.abuild/"*.pub >/dev/null 2>&1; then
	abuild-keygen -a -i -n
fi
cp -a "$HOME/.abuild/"*.pub "$REPODEST/" 2>/dev/null || true
sudo cp -a "$HOME/.abuild/"*.pub /etc/apk/keys/ 2>/dev/null || true

# Build in strict dependency order
for pkg in xr1710g-firmware linux-xr1710g hostapd-mlo xr1710g-base; do
	echo "=========================================="
	echo "Building APK package: $pkg"
	echo "=========================================="
	(
		cd "$ROOT_DIR/aports/$pkg"
		abuild checksum
		if [[ "$pkg" == "xr1710g-base" ]]; then
			abuild -d -r
		else
			abuild -r
		fi
	)
done

echo "Built APK repository:"
ls -lh "$REPODEST"/aports/aarch64/ 2>/dev/null || find "$REPODEST" -name '*.apk' -o -name 'APKINDEX.tar.gz'
