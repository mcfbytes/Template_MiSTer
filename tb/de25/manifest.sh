#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The manifest's schema (DESIGN.md 2.9, schema 1) and its fixture, de25/manifest.example.json.
#   1  the fixture has exactly schema 1's keys and types (de25/tools/manifest.py --check)
#   2  manifest.py, run on the baseline's own build outputs as build.sh runs it (the hash from the assembler report,
#      the pfg log and pfg -i, its offset found in the image), reproduces the fixture byte for byte
#   3  negatives: the fixture with a key added (scanout), with one removed (refclk_hz), with build_generation for
#      base_generation, and with a hash source outside {asm, pfg, info}, each fails the check
# usage: tb/de25/manifest.sh [--regen]   (--regen writes the fixture from step 2's output)
# env:   DE25_BASELINE_OUT  the baseline's output_files (default /mnt/source/de25-baseline-26.3/terasic-de25-nano-
#                           devkit/baseline-a55/output_files; read only); without it steps 2 and --regen are skipped
#        DE25_FA_DIR        the directory holding de25_map.vh (default sys/de25), as tb/de25/top.sh
#        DE25_TB_OUT        scratch (default tb/out/de25)
set -eu
[ "${1:-}" = --regen ] && REGEN=1
cd "$(dirname "$0")/../.."
BO=${DE25_BASELINE_OUT:-/mnt/source/de25-baseline-26.3/terasic-de25-nano-devkit/baseline-a55/output_files}
FA=${DE25_FA_DIR:-sys/de25}
O=${DE25_TB_OUT:-tb/out/de25}
FIX=de25/manifest.example.json
mkdir -p "$O"
fail=0
python3 -I de25/tools/manifest.py --check "$FIX" || fail=1

if [ -f "$BO/baseline_a55.core.rbf" ] && [ -f "$FA/de25_map.vh" ]; then
	h=$(sed -n 's/.*HPS IO hash is \([0-9A-Fa-f]\{64\}\).*/\1/p' "$BO/pfg.log" | sort -u)
	src=
	grep -qs "HPS IO hash *; *$h" "$BO/baseline_a55.asm.rpt" && src=asm
	grep -qs "HPS IO hash is $h" "$BO/pfg.log" && src=${src:+$src,}pfg
	grep -qs "^HPS IO hash: *$h" "$BO/baseline_a55.core.rbf.info" && src=${src:+$src,}info
	offs=$(python3 -I -c 'import sys
d, h = open(sys.argv[1], "rb").read(), bytes.fromhex(sys.argv[2])
o, i = [], d.find(h)
while i >= 0: o.append(i); i = d.find(h, i + 1)
print(" ".join("0x%X" % x for x in o))' "$BO/baseline_a55.core.rbf" "$h")
	# shellcheck disable=SC2086
	set -- $offs
	ver=$(grep -m1 -o 'Version [0-9.]* Build [0-9]*' "$BO/baseline_a55.asm.rpt")
	python3 -I de25/tools/manifest.py baseline_a55 "$BO/baseline_a55.core.rbf" "$O/manifest.gen.json" "$ver" \
		8d88fc5aaa426942f63684d2a7cbc8acab82bb73 "$h" "$FA/de25_map.vh" "$1" "$#" "$src" 50 >/dev/null
	if [ "${REGEN:-0}" = 1 ]; then cp "$O/manifest.gen.json" "$FIX"; echo "wrote $FIX"; fi
	if cmp -s "$O/manifest.gen.json" "$FIX"; then
		echo "ok   manifest.py on the baseline's outputs reproduces $FIX (hash at $1, count $#, sources $src)"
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

[ $fail -eq 0 ] && echo "PASS tb/de25/manifest.sh" || { echo "FAIL tb/de25/manifest.sh"; exit 1; }
