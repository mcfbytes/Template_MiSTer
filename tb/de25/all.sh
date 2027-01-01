#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Every DE25 bench, one after another, with one PASS/FAIL line per script and one overall; each script's own output
# is in $DE25_TB_OUT/all/<name>.log. A script that is missing, exits non-zero, or (run_ddr.sh, which has no exit
# status of its own) prints a FAIL verdict or no PASS one, is a FAIL; exit 2 (a tool or input is missing) shows as
# DID NOT RUN and fails the whole.
#   quick  every script below the function one(), one line each
#   full   quick, then the scripts of the last part: the long benches (run_ddr.sh; pclk.sh vadj vadj_SLOW, about 45
#          minutes each; ascal_ddr.sh and ascal_mark.sh, which need GHDL; ddr_hz.sh, which needs yosys and yosys-abc;
#          pclk_diag.sh and iir_tap.sh, yosys) and the planted faults. ascal_ddr.sh ends red for its arm fb-256, a known limit
#          (tb/de25/OWED-ddr.md)
# usage: tb/de25/all.sh [quick|full]   (default quick)
# env:   each script's own (DE25_TB_IMAGE, DE25_TB_OUT, ...); DE25_TB_OUT also names this runner's log directory
set -u
cd "$(dirname "$0")/../.." || exit 2
MODE=${1:-quick}
case $MODE in quick|full) ;; *) echo "usage: tb/de25/all.sh [quick|full]" >&2; exit 2;; esac
L=${DE25_TB_OUT:-tb/out/de25}/all
mkdir -p "$L"
n=0 bad=0 R=""
one() {   # label script [args]: the script's verdict line
	lb=$1 sc=$2; shift 2
	n=$((n + 1))
	if [ ! -f "$sc" ]; then
		v="FAIL $lb: $sc is missing"
	else
		echo "== $lb: sh $sc $*"
		rc=0; sh "$sc" "$@" > "$L/$lb.log" 2>&1 || rc=$?
		if [ $rc -eq 0 ] && [ "$sc" = tb/de25/run_ddr.sh ]; then
			{ grep -q ': FAIL' "$L/$lb.log" || ! grep -q ': PASS' "$L/$lb.log"; } && rc=1
		fi
		case $rc in
			0) v="PASS $lb";;
			2) v="FAIL $lb: DID NOT RUN (exit 2, $L/$lb.log)";;
			*) v="FAIL $lb (exit $rc, $L/$lb.log)";;
		esac
		[ $rc -eq 0 ] || grep -E '^FAIL|: FAIL|FAILED' "$L/$lb.log" | head -5 | sed 's/^/  /'
	fi
	echo "$v"
	case $v in FAIL*) bad=$((bad + 1));; esac
	R="$R$v
"
}

one top tb/de25/top.sh
one top_S tb/de25/top.sh S
one top_SF tb/de25/top.sh SF
one run tb/de25/run.sh
one save_dirty tb/de25/save_dirty.sh
one osd_status tb/de25/osd_status.sh
one uart tb/de25/uart.sh T
one disk tb/de25/disk.sh run
one rates tb/de25/rates.sh T N O V W D E F
one stream tb/de25/stream.sh T F
one sdram2 tb/de25/sdram2.sh
one shared tb/de25/shared.sh
one sdstat tb/de25/sdstat.sh
one lp4b tb/de25/lp4b.sh S L D G
one ddr_ll tb/de25/ddr_ll.sh T
one pll_guard tb/de25/pll_guard.sh T F
one pclk tb/de25/pclk.sh pll_seq pclk_A pclk_TOGGLE pclk_ABSENT pclk_OFF pclk_HOLD
one si5332 tb/de25/si5332.sh
one hdmi tb/de25/hdmi.sh
one same16754 tb/de25/same16754.sh
one f2h_ocram tb/de25/f2h_ocram.sh
one ocram_faults_list tb/de25/ocram_faults.sh --list-only
one adc tb/de25/adc.sh run
one manifest tb/de25/manifest.sh
one powerup tb/de25/powerup.sh
one tools tb/de25/tools.sh
one de10_same tb/de25/de10_same.sh
one de10_same_faults tb/de25/de10_same_faults.sh
one parity tb/de25/parity.sh
one static tb/de25/static.sh
one vidcalc tb/de25/vidcalc.sh
if [ "$MODE" = full ]; then
	one run_ddr tb/de25/run_ddr.sh
	one pclk_vadj tb/de25/pclk.sh vadj vadj_SLOW
	one ascal_ddr tb/de25/ascal_ddr.sh
	one ascal_mark tb/de25/ascal_mark.sh
	one ddr_hz tb/de25/ddr_hz.sh
	one pclk_diag tb/de25/pclk_diag.sh
	one iir_tap tb/de25/iir_tap.sh
	one top_F tb/de25/top.sh F
	one run_F tb/de25/run.sh F
	one uart_F tb/de25/uart.sh F
	one disk_F tb/de25/disk.sh F
	one shared_F tb/de25/shared.sh F
	one lp4b_F tb/de25/lp4b.sh F
	one ddr_ll_F tb/de25/ddr_ll.sh F
	one ddr_faults tb/de25/ddr_faults.sh
	one f2h_ocram_F tb/de25/f2h_ocram.sh F
	one ocram_faults tb/de25/ocram_faults.sh
	one adc_F tb/de25/adc.sh F
	one tools_F tb/de25/tools.sh F
fi

echo "== tb/de25/all.sh $MODE"
printf '%s' "$R"
if [ $bad -eq 0 ]; then echo "PASS tb/de25/all.sh $MODE: $n scripts"; exit 0; fi
echo "FAIL tb/de25/all.sh $MODE: $bad of $n scripts"; exit 1
