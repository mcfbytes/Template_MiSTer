#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Warning 16754's sites in shared files (sys/osd.v highres and cnt; sys/audio_out.sv div, add, cnt, dly1, dly2;
# sys/mt32pi.sv i2s_buf, i2s_cnt, i2s_clk, i2s_next, cnt, bcnt): the
# DE25 build declares them at module or named-block scope under MISTER_DE25. tb/de25/same16754_tb.sv runs each file
# with MISTER_DE25 and without it (the DE10's text: Rule A's stock stream is tb/offstate.sh's, the LW/OCRAM stream
# tb/de25/de10_same.sh's, base text but for its allowlist, neither file listed) under the same stimulus; every output on every clock must match, under the DE25 build's macros and, for osd.v, with the LW
# OSD tier's too. Icarus applies an initial value once, at time 0, wherever it is declared, so this shows the moved
# declarations keep their widths, values and bindings; it cannot show what Quartus Prime Pro does with either form.
# usage: tb/de25/same16754.sh [ROOT]   (ROOT: the tree to test, default this one; logs in $DE25_TB_OUT/same16754,
#                                       or ROOT/out/same16754 for another tree)
# env:   DE25_TB_OUT (default tb/out/de25, relative or absolute); DE25_TB_IMAGE as tb/de25/top.sh, when the host has
#        no iverilog. Exit 1: a check failed; 3: a build does not compile (tb/de25/top.sh F: not a kill)
set -eu
cd "$(dirname "$0")/../.."
R=${1:-.}
O=${DE25_TB_OUT:-tb/out/de25}
mkdir -p "$O"
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/same16754.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
	# under the repository the directory is already in the /w mount: name it there; elsewhere mount it as itself
	OA=$(cd "$O" && pwd)
	case $OA in "$PWD") V=""; OI=/w;; "$PWD"/*) V=""; OI=/w/${OA#"$PWD"/};; *) V="-v $OA:$OA"; OI=$OA;; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" $V -e DE25_TB_INNER=1 -e DE25_TB_OUT="$OI" -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/same16754.sh "$R"
fi
if [ "$R" = . ]; then o=$(cd "$O" && pwd)/same16754; else o=$(cd "$R" && pwd)/out/same16754; fi
mkdir -p "$o"
# Each file as tb/de25/top.sh builds osd.v: every register declared without a value starts at 0 (the device's power-up
# 0, which Icarus would hold at X); audio_out.sv without its aud_mix_top (the bench's stands in). The same edit in
# both builds, and none at the 16754 sites, which carry their value already.
for f in osd.v audio_out.sv i2s.v spdif.v sigma_delta_dac.v iir_filter.v mt32pi.sv; do
	python3 -I - "$R/sys/$f" "$o/${f%.*}.v" <<'PYEOF'
import re, sys
src, dst = sys.argv[1:3]
def z(m):
    names = [n.strip() for n in m.group(3).split(',')]
    if any('=' in n or '[' in n for n in names): return m.group(0)
    return m.group(1) + m.group(2) + ', '.join(n + ' = 0' for n in names) + ';'
s = open(src).read()
s = re.sub(r'^(\s*(?:\(\*[^*]*\*\)\s*)?reg\s+(?:signed\s+)?)((?:\[[^\]]+\]\s*)?)([\w\s,]+);', z, s, flags=re.M)
if src.endswith('audio_out.sv'):
    # aud_mix_top (the mixer after the filter, not a 16754 site) is the bench's stand-in: Icarus cannot elaborate the
    # real one's packed-array localparams. Everything of audio_out's own, and its filter, DACs, I2S and S/PDIF, is real
    i, j = s.find('\nmodule aud_mix_top'), -1
    if i >= 0: j = s.find('\nendmodule', i)
    if i < 0 or j < 0: sys.exit('same16754.sh: no aud_mix_top in ' + src)
    s = s[:i] + s[j + len('\nendmodule'):]
open(dst, 'w').write(s)
PYEOF
done
BASE="-DMISTER_LW=1 -DMISTER_LW_PAD=1 -DMISTER_LW_EVT=1 -DMISTER_DE25_VIDEO=1"
fail=0 cfail=0
one() {   # name dut-define extra-defines files: the two builds, run side by side, their traces compared
	n=$1 d=$2 x=$3; shift 3
	for b in de10 de25; do
		m=; [ $b = de25 ] && m=-DMISTER_DE25=1
		# shellcheck disable=SC2086
		if ! iverilog -g2012 -Wimplicit $BASE $x $m -D$d -o "$o/$n.$b.vvp" -s same16754_tb "$R/tb/de25/same16754_tb.sv" "$@" \
				> "$o/$n.$b.err" 2>&1; then
			echo "FAIL same16754 $n: $b does not compile ($o/$n.$b.err)"; tail -5 "$o/$n.$b.err"; fail=1 cfail=1; return
		fi
	done
	for b in de10 de25; do vvp -n "$o/$n.$b.vvp" +trace="$o/$n.$b.trace" > "$o/$n.$b.log" 2>&1 & done
	wait
	for b in de10 de25; do
		if grep -q '^FAIL' "$o/$n.$b.log" || ! grep -q '^same16754_tb' "$o/$n.$b.log"; then
			echo "FAIL same16754 $n: $b run ($o/$n.$b.log)"; grep '^FAIL' "$o/$n.$b.log" | head -3; fail=1; return
		fi
	done
	if cmp -s "$o/$n.de10.trace" "$o/$n.de25.trace"; then
		echo "PASS same16754 $n: every clock's outputs identical with and without MISTER_DE25 ($(wc -l < "$o/$n.de25.trace") hash checkpoints); $(sed -n 's/^same16754_tb //p' "$o/$n.de25.log")"
	else
		echo "FAIL same16754 $n: the output hashes differ (first checkpoint line: clock, DE10 hash, DE25 hash):"
		diff "$o/$n.de10.trace" "$o/$n.de25.trace" | grep '^[<>]' | head -2 | sed 's/^/  /'
		fail=1
	fi
}
# Icarus's own warning for the construct ("Static variable initialization requires explicit lifetime"), on the files
# themselves: none in the DE25 build's text, and in the DE10's the 13 declarations (the control), counted by file
# (sys/osd.v 2, sys/audio_out.sv 5, sys/mt32pi.sv 6) so a merge that moves upstream's lines keeps the check
for b in de10 de25; do
	m=; [ $b = de25 ] && m=-DMISTER_DE25=1
	# shellcheck disable=SC2086
	# parse only (an absent root stops it before elaboration, where Icarus aborts on aud_mix_top's localparams)
	iverilog -g2012 $BASE $m -s same16754_parse_only -o /dev/null "$R/sys/osd.v" "$R/sys/audio_out.sv" "$R/sys/mt32pi.sv" \
		> "$o/lifetime.$b.err" 2>&1 || true
	grep 'Static variable initialization' "$o/lifetime.$b.err" | sed "s|^$R/||; s|^\./||" | cut -d: -f1,2 > "$o/lifetime.$b.txt" || true
done
want="sys/audio_out.sv 5, sys/mt32pi.sv 6, sys/osd.v 2"
got10=$(cut -d: -f1 "$o/lifetime.de10.txt" | sort | uniq -c | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $2, $1 }')
if [ -s "$o/lifetime.de25.txt" ]; then
	echo "FAIL same16754 lifetime: Icarus warns of an always-local initial value in the DE25 build: $(tr '\n' ' ' < "$o/lifetime.de25.txt")"; fail=1
elif [ "$got10" != "$want" ]; then
	echo "FAIL same16754 lifetime: the DE10 build's warnings by file are not the 13 sites' ($want): $got10"; fail=1
else
	echo "PASS same16754 lifetime: Icarus warns of no always-local initial value in osd.v, audio_out.sv or mt32pi.sv as the DE25 build reads them; the DE10's text gives the 13: $got10 ($(tr '\n' ' ' < "$o/lifetime.de10.txt" | sed 's/ $//'))"
fi
one osd DUT_OSD "" "$o/osd.v"
one osd_lw DUT_OSD "-DMISTER_LW_OSD=1 -DLW_OSD_TB=1" "$o/osd.v"
one audio DUT_AUD "" "$o/audio_out.v" "$o/i2s.v" "$o/spdif.v" "$o/sigma_delta_dac.v" "$o/iir_filter.v"
one mt32 DUT_MT32 "" "$o/mt32pi.v"
[ $fail -eq 0 ] && echo "PASS tb/de25/same16754.sh" || { echo "FAIL tb/de25/same16754.sh"; [ $cfail -eq 0 ] || exit 3; exit 1; }
