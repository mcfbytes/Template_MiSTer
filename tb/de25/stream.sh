#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25_stream, the audio ring in HPS DDR (docs/DE25-STREAM.md), one ok/FAIL line a run. From the repository root.
#   tb/de25/stream.sh [T] [F]   T the bench tb/de25/stream_tb.sv, plain and with the synchronisers' delay model
#                               (LW_TB_CDC); F each fault of stream_faults.txt must turn it red   (default: T)
# In the shell: top.sh's run s50.
# env: STREAM_SEEDS (default 1 2 3), DE25_TB_JOBS (8), DE25_TB_OUT (tb/out/de25),
#      DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none (r513-vl:local)
set -u
O=${DE25_TB_OUT:-tb/out/de25}/stream
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	mkdir -p "$O"
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e STREAM_SEEDS -e DE25_TB_JOBS -e DE25_TB_OUT \
		-v "$PWD:/w" -w /w "${DE25_TB_IMAGE:-r513-vl:local}" sh tb/de25/stream.sh "$@"
fi
mkdir -p "$O"; J=${DE25_TB_JOBS:-8}; rm -f "${O:?}"/*.log "${O:?}"/*.vvp; U=sys/de25/de25_stream.sv; bad=0
build() {   # OUT STREAM [DEFINE...]
	o=$1 u=$2; shift 2
	iverilog -g2012 -Wimplicit -DMISTER_DE25=1 -DMISTER_LW=1 "$@" -s stream_tb -o "$O/$o.vvp" \
		tb/de25/stream_tb.sv "$u" sys/lw_cdc.sv > "$O/$o.err" 2>&1 && ! grep -q 'implicit definition' "$O/$o.err"
}
runs() {    # "build seed" lines
	xargs -P "$J" -n 2 sh -c 'vvp -n "$0/$1.vvp" +seed=$2 +lw_seed=$2 > "$0/$1.$2.log" 2>&1' "$O"
}
green() { grep -qx 'PASS stream_tb' "$1" && ! grep -q '^FAIL' "$1"; }
for a in ${*:-T}; do case $a in
T)
	build plain "$U" && build cdc "$U" -DLW_TB_CDC || { cat "$O"/plain.err "$O"/cdc.err 2>/dev/null; echo "FAIL compile"; exit 1; }
	for b in plain cdc; do for s in ${STREAM_SEEDS:-1 2 3}; do echo "$b $s"; done; done | runs
	for b in plain cdc; do for s in ${STREAM_SEEDS:-1 2 3}; do
		f=$O/$b.$s.log
		if green "$f"; then echo "ok   $b seed $s: $(grep -c '^ok' "$f") tests"
		else echo "FAIL $f: $(grep -m1 '^FAIL' "$f")"; bad=$((bad + 1)); fi
	done; done;;
F)
	: > "$O/mut.lst"
	while IFS='|' read -r name sedscr; do
		case $name in ''|'#'*) continue;; esac
		sed -e "$sedscr" "$U" > "$O/m_$name.sv"
		if cmp -s "$U" "$O/m_$name.sv"; then echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; fi
		build "m_$name" "$O/m_$name.sv" || { echo "FAIL F $name: does not compile"; bad=$((bad + 1)); continue; }
		echo "$name" >> "$O/mut.lst"
	done < tb/de25/stream_faults.txt
	build clean "$U" || { echo "FAIL compile"; exit 1; }
	{ echo 'clean 1'; sed 's/^/m_/; s/$/ 1/' "$O/mut.lst"; } | runs
	green "$O/clean.1.log" || { echo "FAIL F: the bench is red without a fault"; bad=$((bad + 1)); }
	while read -r n; do
		if grep -q '^FAIL' "$O/m_$n.1.log"; then echo "ok   F $n: red ($(grep -m1 '^FAIL' "$O/m_$n.1.log"))"
		else echo "FAIL F $n: stays green"; bad=$((bad + 1)); fi
	done < "$O/mut.lst"
	[ -s "$O/mut.lst" ] || { echo "FAIL F: no fault was run"; bad=$((bad + 1)); };;
*) echo "tb/de25/stream.sh: no arm $a" >&2; exit 2;;
esac; done
[ $bad -eq 0 ] && echo "PASS tb/de25/stream.sh (${*:-T})" || { echo "FAIL tb/de25/stream.sh: $bad"; exit 1; }
