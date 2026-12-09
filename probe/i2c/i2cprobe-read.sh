#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Prints the DE25 I2C probe's results (probe/i2c/README.md). Root on the board, with the probe core loaded.
# usage: i2cprobe-read.sh [--raw] [--rescan | --rescan-noptr]
set -eu
B=$((0x20012100))   # LW bridge 0x2000_0000 + scan-out page 0x1_2000 + 0x100
rd() { v=$(devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32); echo $((v)); }
wr() { devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32 "$2"; }
raw=0 rescan=
for a in "$@"; do
	case $a in
		--raw) raw=1;;
		--rescan) rescan=0xA5000001;;
		--rescan-noptr) rescan=0xA5000101;;
		*) echo "usage: $0 [--raw] [--rescan | --rescan-noptr]" >&2; exit 2;;
	esac
done
m=$(rd 0)
[ "$m" -eq $((0x49324350)) ] || { printf 'no I2C probe answers: word 0 reads 0x%08X, not 0x49324350\n' "$m"; exit 1; }
if [ -n "$rescan" ]; then
	n0=$(( ($(rd 1) >> 8) & 0xFF ))
	wr 2 "$rescan"
	i=0; while [ $(( ($(rd 1) >> 8) & 0xFF )) -eq "$n0" ] && [ $i -lt 30 ]; do sleep 1; i=$((i + 1)); done
else
	i=0; while [ $(( $(rd 1) & 1 )) -eq 0 ] && [ $i -lt 30 ]; do sleep 1; i=$((i + 1)); done
fi
s=$(rd 1)
printf 'STATUS 0x%08X: scans %d, done %d, busy %d, identity reads %s, I2C %d Hz at a 50 MHz V16\n' "$s" \
	$(( (s >> 8) & 0xFF )) $(( s & 1 )) $(( (s >> 1) & 1 )) "$( [ $(( (s >> 2) & 1 )) -eq 1 ] && echo on || echo off)" "$(rd 3)"
[ $(( s & 1 )) -eq 1 ] || echo "WARNING: no scan has completed (is the fabric released? the HDMI walker idle?)"

known() {
	case $1 in
		57) echo "ADV7513 main map";; 63) echo "ADV7513 EDID map";; 56) echo "ADV7513 packet map";;
		60) echo "ADV7513 CEC map";; 46) echo "AMC6821 fan controller";; 80) echo "DDC EDID";; 48) echo "DDC segment";;
		58) echo "DDC HDCP";; 106|107) echo "Si5332 default address";; *) echo "UNEXPLAINED";;
	esac
}
rname() {
	case $1 in
		0) echo "0x00";; 1) echo "0x05 VDD_XTAL_OK/VDDO_OK";; 2) echo "0x06 USYS_CTRL";; 3) echo "0x07 USYS_STAT";;
		4) echo "0x08 UDRV_OE_ENA";; 5) echo "0x0D DEVICE_PN_BASE";; 6) echo "0x0E DEVICE_REV";; 7) echo "0x0F DEVICE_GRADE";;
		8) echo "0x10 FACTORY_OPN_ID1:0";; 9) echo "0x11 FACTORY_OPN_ID2:3";; 10) echo "0x12 OPN_REVISION:ID4";;
		11) echo "0x17 DESIGN_ID0";; 12) echo "0x18 DESIGN_ID1";; 13) echo "0x19 DESIGN_ID2";; 14) echo "0x21 I2C_ADDR";;
		*) echo "0x23 I2C_SDA/SCL_PUP_ENA";;
	esac
}
for bus in 0 1; do
	if [ $bus -eq 0 ]; then base=8 name=CAM_I2C; else base=32 name=HDMI_I2C; fi
	st=$(rd $base)
	printf '\n%s: status 0x%08X\n' "$name" "$st"
	f=
	[ $(( st & 1 )) -eq 1 ] && f="$f scanned"
	[ $(( (st >> 1) & 1 )) -eq 1 ] && f="$f ABORTED"
	[ $(( (st >> 2) & 1 )) -eq 1 ] && f="$f SCL-low-at-idle"
	[ $(( (st >> 3) & 1 )) -eq 1 ] && f="$f SDA-low-at-idle"
	[ $(( (st >> 4) & 1 )) -eq 1 ] && f="$f nine-clock-recovery"
	[ $(( (st >> 5) & 1 )) -eq 1 ] && f="$f stretch-timeout"
	[ $(( (st >> 6) & 1 )) -eq 1 ] && f="$f SDA-mismatch"
	[ $(( (st >> 7) & 1 )) -eq 1 ] && f="$f no-grant-from-HDMI-walker"
	[ $(( (st >> 25) & 1 )) -eq 1 ] && f="$f more-than-8-responders"
	[ $(( (st >> 26) & 1 )) -eq 1 ] && f="$f more-than-2-identity-targets"
	[ $(( (st >> 27) & 1 )) -eq 1 ] && f="$f identity-reads-skipped"
	echo "  flags:${f:- none}"
	printf '  responders %d, pointer writes %d (used: %s)\n' $(( (st >> 8) & 0xFF )) $(( (st >> 16) & 0xFF )) \
		"$( [ $(( (st >> 24) & 1 )) -eq 1 ] && echo yes || echo no)"
	k=0
	while [ $k -lt 4 ]; do
		w=$(rd $((base + 1 + k))); j=0
		while [ $j -lt 32 ]; do
			if [ $(( (w >> j) & 1 )) -eq 1 ]; then ad=$((32 * k + j)); printf '  ACK 0x%02X  %s\n' $ad "$(known $ad)"; fi
			j=$((j + 1))
		done
		k=$((k + 1))
	done
	k=0
	while [ $k -lt 4 ]; do
		w=$(rd $((base + 5 + k)))
		for h in $(( w & 0xFFFF )) $(( (w >> 16) & 0xFFFF )); do
			[ $(( h >> 15 )) -eq 1 ] && printf '  0x%02X: address+read, first byte 0x%02X\n' $(( (h >> 8) & 0x7F )) $(( h & 0xFF ))
		done
		k=$((k + 1))
	done
	for d in 0 1; do
		h=$(rd $((base + 9 + 5 * d)))
		[ $(( (h >> 7) & 1 )) -eq 1 ] || continue
		printf '  identity read of 0x%02X: pointer write used %s, address+write NACKed %s\n' $(( h & 0x7F )) \
			"$( [ $(( (h >> 8) & 1 )) -eq 1 ] && echo yes || echo no)" "$( [ $(( (h >> 9) & 1 )) -eq 1 ] && echo yes || echo no)"
		r=0
		while [ $r -lt 16 ]; do
			w=$(rd $((base + 10 + 5 * d + r / 4)))
			if [ $(( (h >> (16 + r)) & 1 )) -eq 1 ]; then
				printf '    %-26s 0x%02X\n' "$(rname $r)" $(( (w >> (8 * (r % 4))) & 0xFF ))
			else
				printf '    %-26s --\n' "$(rname $r)"
			fi
			r=$((r + 1))
		done
	done
done
if [ $raw -eq 1 ]; then
	echo; w=0
	while [ $w -lt 64 ]; do printf 'word %2d (0x%08X): 0x%08X\n' $w $((B + 4 * w)) "$(rd $w)"; w=$((w + 1)); done
fi
