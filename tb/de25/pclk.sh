#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Route A's pixel clock: the pll_pix sequencer and the vsync_adjust=2 loop (tb/de25/pclk/), in Icarus Verilog.
# vadj takes about 40 minutes and pclk_A/TOGGLE about 10 each; run several at once, one bench per call.
# usage: tb/de25/pclk.sh [bench...]    env: DE25_TB_IMAGE (default de25-tb-iv:local) without iverilog
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/pclk
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -v "$PWD:/w" -w /w \
		"${DE25_TB_IMAGE:-de25-tb-iv:local}" sh tb/de25/pclk.sh "$@"
fi
mkdir -p "$O"
fail=0
for b in ${*:-pll_seq vadj vadj_SLOW pclk_A pclk_TOGGLE pclk_ABSENT pclk_OFF pclk_HOLD}; do
	tb=${b%%_*}_tb; sc=${b#*_}; [ "$sc" = "$b" ] && sc=NONE
	case $tb in
		vadj_tb) src="tb/de25/pclk/vadj_tb.sv sys/de25/de25_vadj.sv";;
		pll_tb) tb=pll_seq_tb; src="tb/de25/pclk/pll_seq_tb.sv tb/de25/pclk/iopll_avl_model.sv sys/de25/de25_pll_seq.sv";;
		pclk_tb) src="tb/de25/pclk/pclk_tb.sv tb/de25/pclk/iopll_avl_model.sv tb/de25/si5332/si5332_model.sv
			tb/de25/si5332/i2c_slave_model.sv sys/de25/de25_pclk.sv sys/de25/de25_pll_seq.sv sys/de25/de25_vadj.sv
			sys/de25/de25_i2c_host.sv sys/de25/de25_i2c_guard.sv sys/de25/de25_i2c_tguard.sv sys/de25/de25_fcount.sv";;
	esac
	if [ "$tb" = pclk_tb ]; then
		sed -n 's/^[0-9A-F][0-9A-F]: //p' tb/de25/si5332/board-dump-100k.txt | tr ' ' '\n' | grep -v '^$' > "$O/board.memh"
	fi
	if ! iverilog -g2012 -Wimplicit -DMISTER_DE25=1 -DMISTER_LW=1 -DSC_$sc=1 -DBOARD_MEMH="\"$O/board.memh\"" -I sys/de25 -o "$O/$b.vvp" -s $tb \
		$src sys/lw_cdc.sv > "$O/$b.err" 2>&1; then
		echo "FAIL $b: compile ($O/$b.err)"; tail -10 "$O/$b.err"; fail=1; continue
	fi
	if grep -q 'implicit definition' "$O/$b.err"; then grep 'implicit' "$O/$b.err"; echo "FAIL $b: an implicit net"; fail=1; continue; fi
	vvp -n "$O/$b.vvp" > "$O/$b.log" 2>&1 || true
	if grep -q "^PASS $tb" "$O/$b.log" && ! grep -q 'FAIL' "$O/$b.log"; then
		echo "PASS $b: $(grep '^PASS' "$O/$b.log")"
	else
		grep 'FAIL' "$O/$b.log" | head -20; echo "FAIL $b ($O/$b.log)"; fail=1
	fi
done
exit $fail
