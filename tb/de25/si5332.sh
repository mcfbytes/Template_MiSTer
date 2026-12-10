#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The Si5332 trim master (sys/de25/de25_i2c_host.sv) against tb/de25/si5332/si5332_model.sv loaded with the board's dump.
# usage: tb/de25/si5332.sh [scenario...]    env: DE25_TB_IMAGE (default de25-tb-iv:local) without iverilog
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/si5332
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -v "$PWD:/w" -w /w \
		"${DE25_TB_IMAGE:-de25-tb-iv:local}" sh tb/de25/si5332.sh "$@"
fi
mkdir -p "$O"
# the dump's hex rows as one byte per line, 0x00-0xC1
sed -n 's/^[0-9A-F][0-9A-F]: //p' tb/de25/si5332/board-dump-100k.txt | tr ' ' '\n' | grep -v '^$' > "$O/board.memh"
[ "$(wc -l < "$O/board.memh")" -eq 194 ] || { echo "FAIL: the dump gave $(wc -l < "$O/board.memh") bytes, not 194"; exit 1; }
SCS=${*:-TRIM SC_WIN SC_STEP SC_KEY SC_PLAN_BAD SC_RESTORE SC_RESTORE_A SC_RB_BAD FW_GOAL FW_ABSENT FW_OFF FW_RESTORE}
fail=0
for sc in $SCS; do
	case $sc in FW_*) tb=si5332_fw_tb;; *) tb=i2c_trim_tb;; esac
	if ! iverilog -g2012 -Wimplicit -DMISTER_LW=1 -DMISTER_DE25=1 -D"$sc"=1 -DBOARD_MEMH="\"$O/board.memh\"" \
		-o "$O/$sc.vvp" -s $tb \
		tb/de25/si5332/$tb.sv tb/de25/si5332/si5332_model.sv tb/de25/si5332/i2c_slave_model.sv sys/de25/de25_i2c_host.sv \
		sys/de25/de25_i2c_guard.sv sys/de25/de25_i2c_tguard.sv sys/de25/de25_fcount.sv sys/lw_cdc.sv > "$O/$sc.err" 2>&1; then
		echo "FAIL $sc: compile ($O/$sc.err)"; tail -10 "$O/$sc.err"; fail=1; continue
	fi
	if grep -q 'implicit definition' "$O/$sc.err"; then echo "FAIL $sc: an implicit net"; fail=1; continue; fi
	vvp -n "$O/$sc.vvp" > "$O/$sc.log" 2>&1 || true
	if grep -q "^PASS $tb" "$O/$sc.log" && ! grep -q 'FAIL' "$O/$sc.log"; then
		echo "PASS $sc: $(grep '^PASS' "$O/$sc.log")"
	else
		grep 'FAIL' "$O/$sc.log" | head -20; echo "FAIL $sc ($O/$sc.log)"; fail=1
	fi
done
exit $fail
