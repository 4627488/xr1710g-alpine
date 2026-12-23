#!/bin/sh
# Filter an XR1710G hostapd radio file on stdin. No country, channel or key changes.
set -eu
case ${1:-} in
    0) color=19 ;;
    1) color=32 ;;
    2) color=45 ;;
    *) echo "usage: $0 radio-index < source.conf > output.conf" >&2; exit 2 ;;
esac
awk -v color="$color" '
    function finish() {
        if (!mld || !sae || !pmf) return
        if (!neighbor) print "rrm_neighbor_report=1"
        if (!beacon) print "rrm_beacon_report=1"
        if (!transition) print "bss_transition=1"
        if (!mbo) print "mbo=1"
    }
    /^bss=/ {
        finish()
        mld=sae=pmf=neighbor=beacon=transition=mbo=0
        secondary=1
    }
    /^ieee80211ax=1$/ { ax=1 }
    /^he_bss_color=/ { colored=1 }
    /^interface=/ && !secondary && ax && !colored { print "he_bss_color=" color }
    /^mld_ap=1$/ { mld=1 }
    /^wpa_key_mgmt=.*SAE/ { sae=1 }
    /^ieee80211w=2$/ { pmf=1 }
    /^rrm_neighbor_report=/ { neighbor=1 }
    /^rrm_beacon_report=/ { beacon=1 }
    /^bss_transition=/ { transition=1 }
    /^mbo=/ { mbo=1 }
    { print }
    END { finish() }
'
