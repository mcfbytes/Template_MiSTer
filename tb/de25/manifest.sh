#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The manifest's schema (DESIGN.md 2.9, schema 1) and its fixture, de25/manifest.example.json.
#   1  the fixture has exactly schema 1's keys and types (de25/tools/manifest.py --check)
#   2  manifest.py, run on the baseline's own build outputs as build.sh runs it (the hash from the assembler report,
#      the pfg log and pfg -i, parsed from the image and cross-checked by de25/tools/hps_io_hash.py), reproduces the
#      fixture byte for byte
#   3  negatives: the fixture with a key added (scanout), with one removed (refclk_hz), with build_generation for
#      base_generation, and with a hash source outside {asm, pfg, info}, each fails the check
#   4  de25/tools/hps_io_hash.py on a made-up image laid out as a core image is (the u32 at 0x408, the IO section's
#      magic, type and hash at +0x374) parses the hash; with the first section's magic or type wrong, the IO
#      section's magic or type wrong, the reported value different, the hash moved one byte, or a second copy of it
#      before the IO section, it fails
# usage: tb/de25/manifest.sh [--regen]   (--regen writes the fixture from step 2's output)
# env:   DE25_BASELINE_OUT  the output_files directory of a compile of Altera's baseline at 8d88fc5 with Quartus Pro
#                           26.3.0 b114 (read only; no default); without it steps 2 and --regen are skipped
#        DE25_FA_DIR        the directory holding de25_map.vh (default sys/de25), as tb/de25/top.sh
#        DE25_TB_OUT        scratch (default tb/out/de25)
set -eu
[ "${1:-}" = --regen ] && REGEN=1
cd "$(dirname "$0")/../.."
BO=${DE25_BASELINE_OUT:-}
FA=${DE25_FA_DIR:-sys/de25}
O=${DE25_TB_OUT:-tb/out/de25}
FIX=de25/manifest.example.json
mkdir -p "$O"
fail=0
python3 -I de25/tools/manifest.py --check "$FIX" || fail=1

if [ -n "$BO" ] && [ -f "$BO/baseline_a55.core.rbf" ] && [ -f "$FA/de25_map.vh" ]; then
	h=$(sed -n 's/.*HPS IO hash is \([0-9A-Fa-f]\{64\}\).*/\1/p' "$BO/pfg.log" | sort -u)
	src=
	grep -qs "HPS IO hash *; *$h" "$BO/baseline_a55.asm.rpt" && src=asm
	grep -qs "HPS IO hash is $h" "$BO/pfg.log" && src=${src:+$src,}pfg
	grep -qs "^HPS IO hash: *$h" "$BO/baseline_a55.core.rbf.info" && src=${src:+$src,}info
	parsed=$(python3 -I de25/tools/hps_io_hash.py "$BO/baseline_a55.core.rbf" "$h") || { fail=1; parsed="$h none 0"; }
	# shellcheck disable=SC2086
	set -- $parsed
	ver=$(grep -m1 -o 'Version [0-9.]* Build [0-9]*' "$BO/baseline_a55.asm.rpt")
	python3 -I de25/tools/manifest.py baseline_a55 "$BO/baseline_a55.core.rbf" "$O/manifest.gen.json" "$ver" \
		8d88fc5aaa426942f63684d2a7cbc8acab82bb73 "$1" "$FA/de25_map.vh" "$2" "$3" "$src" 50 >/dev/null
	if [ "${REGEN:-0}" = 1 ]; then cp "$O/manifest.gen.json" "$FIX"; echo "wrote $FIX"; fi
	if cmp -s "$O/manifest.gen.json" "$FIX"; then
		echo "ok   manifest.py on the baseline's outputs reproduces $FIX (hash at $2, count $3, sources $src)"
	else
		echo "FAIL manifest.py on the baseline's outputs differs from $FIX:"; diff "$FIX" "$O/manifest.gen.json" || true
		fail=1
	fi
else
	echo "-- skipped: no baseline outputs at $BO or no $FA/de25_map.vh (step 2)"
fi

neg() {   # name python-expression-on-m
	python3 -I -c 'import json, sys
m = json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(m, open(sys.argv[3], "w"))' "$FIX" "$2" "$O/manifest.neg.json"
	if python3 -I de25/tools/manifest.py --check "$O/manifest.neg.json" >/dev/null; then
		echo "FAIL negative passed the check: $1"; fail=1
	else
		echo "ok   negative fails the check: $1"
	fi
}
neg "a key added (scanout)" "m['scanout'] = 'by_core'"
neg "a key removed (refclk_hz)" "del m['refclk_hz']"
neg "build_generation for base_generation" "m['build_generation'] = m.pop('base_generation')"
neg "a hash source outside asm, pfg, info" "m['base_generation']['hps_io_hash_source'] = ['Template_DE25.asm.rpt']"
neg "window as a list" "m['lw_map']['window'] = [262144, 524288]"

img() {   # img NAME python-statements-on-bytearray-d: a 64 KiB image, the IO section at 0x2000, the hash at +0x374
	python3 -I -c 'import struct, sys
d = bytearray(65536); h = bytes(range(0x40, 0x60))
struct.pack_into("<I", d, 0x400, 0x97566593); d[0x40C:0x410] = b"CMF\0"; struct.pack_into("<I", d, 0x408, 0x2000)
struct.pack_into("<I", d, 0x2000, 0x97566593); d[0x200C:0x2010] = b"IO\0\0"
d[0x2374:0x2394] = h
exec(sys.argv[2]); open(sys.argv[1], "wb").write(d)' "$O/hash.$1.rbf" "$2"
}
HH=404142434445464748494A4B4C4D4E4F505152535455565758595A5B5C5D5E5F
img good pass
got=$(python3 -I de25/tools/hps_io_hash.py "$O/hash.good.rbf" "$HH") || got=failed
if [ "$got" = "$HH 0x2374 1" ]; then echo "ok   hps_io_hash.py parses a made-up image: $got"; else
	echo "FAIL hps_io_hash.py on a made-up image: $got"; fail=1; fi
hneg() {   # name statements [hash]
	img neg "$2"
	if python3 -I de25/tools/hps_io_hash.py "$O/hash.neg.rbf" "${3:-$HH}" >/dev/null 2>&1; then
		echo "FAIL negative passed hps_io_hash.py: $1"; fail=1
	else
		echo "ok   negative fails hps_io_hash.py: $1"
	fi
}
hneg "the first section's magic zeroed" "d[0x400:0x404] = bytes(4)"
hneg "the first section's type not CMF" "d[0x40C:0x410] = b'IO\\0\\0'"
hneg "the IO section's magic wrong" "d[0x2000] ^= 1"
hneg "the section's type CMF" "d[0x200C:0x2010] = b'CMF\\0'"
hneg "the reported value differs" pass "$(echo "$HH" | sed 's/^40/41/')"
hneg "the hash moved one byte" "d[0x2375:0x2395] = d[0x2374:0x2394]"
hneg "a second copy before the IO section" "d[0x1000:0x1020] = d[0x2374:0x2394]"
hneg "the u32 at 0x408 past the end" "struct.pack_into('<I', d, 0x408, 0xFFFF0000)"
rm -f "$O"/hash.*.rbf

[ $fail -eq 0 ] && echo "PASS tb/de25/manifest.sh" || { echo "FAIL tb/de25/manifest.sh"; exit 1; }
