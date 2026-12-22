#!/bin/sh
# apk trigger: whenever linux-xr1710g updates /boot, regenerate /boot/xr1710g-fit.itb
# so U-Boot can boot the new mainline kernel automatically!

KERNEL="/boot/vmlinuz-xr1710g"
DTB="/boot/dtbs-xr1710g/airoha/an7581-gemtek_xr1710g-ubi.dtb"
INITRD="/boot/initramfs-xr1710g"
OUT="/boot/xr1710g-fit.itb"

[ -f "$KERNEL" ] && [ -f "$DTB" ] || exit 0
command -v mkimage >/dev/null 2>&1 || exit 0

ITS="/tmp/xr1710g-fit-$$.its"
gzip -9 -c "$KERNEL" > "/tmp/vmlinuz-$$.gz"

cat > "$ITS" <<EOF
/dts-v1/;
/ {
	description = "Alpine Linux (linux-xr1710g) FIT for Gemtek XR1710G";
	#address-cells = <1>;
	images {
		kernel-1 {
			description = "Mainline Linux (xr1710g)";
			data = /incbin/("/tmp/vmlinuz-$$.gz");
			type = "kernel";
			arch = "arm64";
			os = "linux";
			compression = "gzip";
			load = <0x80080000>;
			entry = <0x80080000>;
			hash-1 { algo = "sha1"; };
		};
		fdt-1 {
			description = "Gemtek XR1710G (UBI) DTB";
			data = /incbin/("$DTB");
			type = "flat_dt";
			arch = "arm64";
			compression = "none";
			hash-1 { algo = "sha1"; };
		};
EOF

if [ -f "$INITRD" ]; then
	cat >> "$ITS" <<EOF
		ramdisk-1 {
			description = "Alpine initramfs";
			data = /incbin/("$INITRD");
			type = "ramdisk";
			arch = "arm64";
			os = "linux";
			compression = "none";
			hash-1 { algo = "sha1"; };
		};
	};
	configurations {
		default = "config-1";
		config-1 {
			kernel = "kernel-1";
			fdt = "fdt-1";
			ramdisk = "ramdisk-1";
		};
	};
};
EOF
else
	cat >> "$ITS" <<EOF
	};
	configurations {
		default = "config-1";
		config-1 {
			kernel = "kernel-1";
			fdt = "fdt-1";
		};
	};
};
EOF
fi

mkimage -f "$ITS" "$OUT" >/dev/null 2>&1 || echo "xr1710g-base: mkimage failed (non-fatal)" >&2
rm -f "$ITS" "/tmp/vmlinuz-$$.gz"
exit 0
