#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25_uart behind the real LW firewall (docs/DE25-UART.md), one ok/FAIL line a run. From the repository root.
#   tb/de25/uart.sh [T] [F]   T the bench tb/de25/uart_tb.sv, all its tests, plain and with the synchronisers' delay
#                             model (LW_TB_CDC); F each fault below must turn the test it names red   (default: T)
# env: UART_SEEDS (default 1 2 3), DE25_TB_JOBS (8), DE25_TB_OUT (tb/out/de25),
#      DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none (r513-vl:local)
set -u
O=${DE25_TB_OUT:-tb/out/de25}/uart
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	mkdir -p "$O"
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e UART_SEEDS -e DE25_TB_JOBS -e DE25_TB_OUT \
		-v "$PWD:/w" -w /w "${DE25_TB_IMAGE:-r513-vl:local}" sh tb/de25/uart.sh "$@"
fi
mkdir -p "$O"; J=${DE25_TB_JOBS:-8}; rm -f "$O"/*.log "$O"/*.vvp; U=sys/de25/de25_uart.sv; bad=0
build() {   # OUT UART [DEFINE...]
	o=$1 u=$2; shift 2
	iverilog -g2012 -Wimplicit -DMISTER_DE25=1 -DMISTER_LW=1 "$@" -I sys/de25 -s uart_tb -o "$O/$o.vvp" \
		tb/de25/uart_tb.sv "$u" sys/de25/hps_lw_bridge_a5.sv sys/lw_cdc.sv > "$O/$o.err" 2>&1 &&
		! grep -q 'implicit definition' "$O/$o.err"
}
runs() {    # "build test seed" lines
	xargs -P "$J" -n 3 sh -c 'vvp -n "$0/$1.vvp" +test=$2 +seed=$3 +lw_seed=$3 > "$0/$1.$2.$3.log" 2>&1' "$O"
}
for a in ${*:-T}; do case $a in
T)
	build plain "$U" && build cdc "$U" -DLW_TB_CDC || { cat "$O"/plain.err "$O"/cdc.err 2>/dev/null; echo "FAIL compile"; exit 1; }
	for b in plain cdc; do for s in ${UART_SEEDS:-1 2 3}; do echo "$b 0 $s"; done; done | runs
	for b in plain cdc; do for s in ${UART_SEEDS:-1 2 3}; do
		f=$O/$b.0.$s.log
		if grep -qx 'PASS uart_tb' "$f" && ! grep -q '^FAIL' "$f"; then echo "ok   $b seed $s: $(grep -c '^ok' "$f") tests"
		else echo "FAIL $f: $(grep -m1 '^FAIL' "$f")"; bad=$((bad + 1)); fi
	done; done;;
F)
	: > "$O/mut.lst"
	while IFS='|' read -r name test sedscr; do
		case $name in ''|'#'*) continue;; esac
		sed -e "$sedscr" "$U" > "$O/m_$name.sv"
		if cmp -s "$U" "$O/m_$name.sv"; then echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; fi
		build "m_$name" "$O/m_$name.sv" || { echo "FAIL F $name: does not compile"; bad=$((bad + 1)); continue; }
		echo "$name $test" >> "$O/mut.lst"
	done < tb/de25/uart_faults.txt
	build clean "$U" || { echo "FAIL compile"; exit 1; }
	{ awk '{ print $2 }' "$O/mut.lst" | sort -u | sed 's/.*/clean & 1/'; sed 's/^/m_/; s/$/ 1/' "$O/mut.lst"; } | runs
	while read -r n t; do
		if ! grep -qx 'PASS uart_tb' "$O/clean.$t.1.log"; then echo "FAIL F $n: test $t is red without the fault"; bad=$((bad + 1))
		elif grep -q '^FAIL' "$O/m_$n.$t.1.log"; then echo "ok   F $n: red ($(grep -m1 '^FAIL' "$O/m_$n.$t.1.log"))"
		else echo "FAIL F $n: stays green"; bad=$((bad + 1)); fi
	done < "$O/mut.lst"
	[ -s "$O/mut.lst" ] || { echo "FAIL F: no fault was run"; bad=$((bad + 1)); };;
*) echo "tb/de25/uart.sh: no arm $a" >&2; exit 2;;
esac; done
[ $bad -eq 0 ] && echo "PASS tb/de25/uart.sh (${*:-T})" || { echo "FAIL tb/de25/uart.sh: $bad"; exit 1; }
