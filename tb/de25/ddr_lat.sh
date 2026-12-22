#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The latency bench (tb/de25/ddr_lat_tb.sv): what the boards' ddrlat test would read, port by port and option by
# option (docs/DE25-DDR-LATENCY.md); the -few rows let only 5 of the controller's cycles follow the AXI clock. From the root; rows run side by side, a table at the end.
#   DDRLAT_V=path/to/ddrlat.sv tb/de25/ddr_lat.sh [row ...]
# env: DDRLAT_V (MemTest's rtl/ddrlat.sv; without it the bench is skipped), DE25_TB_JOBS (16), DE25_TB_OUT, DE25_TB_IMAGE
set -u
O=${DE25_TB_OUT:-tb/out/de25}/ddr_lat; mkdir -p "$O"
if [ -z "${DE25_TB_INNER:-}" ]; then
	[ -f "${DDRLAT_V:-}" ] || { echo "SKIP tb/de25/ddr_lat.sh: DDRLAT_V names no ddrlat.sv"; exit 0; }
	cp "$DDRLAT_V" "$O/ddrlat.sv"
	iverilog -V 2>/dev/null | grep -q 'version 1[2-9]' || exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 \
		-e DE25_TB_JOBS -e DE25_TB_OUT -v "$PWD:/w" -w /w "${DE25_TB_IMAGE:-r513-vl:local}" sh tb/de25/ddr_lat.sh "$@"
fi
# name, then ddr_lat_tb's parameters. LB: the fabric EMIF, 1066 MHz; LA: the HPS's port, 1333 MHz and more fixed time
rows() {
	LB="CYC=11 FIX=14.0"; LA="CYC=12 FIX=67.0 TCK=0.75 RL=28 BCYC=8 BFIX=175.0"
	cat <<EOF
b-now $LB LL=0 KP=10.003
b-ll100 $LB LL=1 KP=10.003
b-ll133 $LB LL=1 KP=7.503
b-ll200 $LB LL=1 KP=5.003
b-ll200-ap $LB LL=1 KP=5.003 AP=1
b-ll267 $LB LL=1 KP=3.753
b-ll267-ap $LB LL=1 KP=3.753 AP=1
b-1333 $LB LL=1 KP=5.003 TCK=0.75 RL=28
b-1333-267-ap $LB LL=1 KP=3.753 AP=1 TCK=0.75 RL=28
b-ax200 $LB LL=0 KP=5.003
b-ll200-few CYC=5 FIX=74.0 LL=1 KP=5.003
b-to1 $LB LL=1 KP=5.003 TOC=1
a-now $LA LL=0 KP=10.003
a-ll100 $LA LL=1 KP=10.003
a-ll200 $LA LL=1 KP=5.003
b-now-67 $LB LL=0 KP=10.003 CP=14.77
b-ll200-67 $LB LL=1 KP=5.003 CP=14.77
b-now-114 $LB LL=0 KP=10.003 CP=8.74
b-ll200-114 $LB LL=1 KP=5.003 CP=8.74
a-now-90 $LA LL=0 KP=10.003 CP=11.11
a-ll100-90 $LA LL=1 KP=10.003 CP=11.11
a-ll200-few CYC=5 FIX=137.0 TCK=0.75 RL=28 BCYC=4 BFIX=215.0 LL=1 KP=5.003
EOF
}
if [ "${1:-}" = -one ]; then
	n=$2; shift 2; p=; for x in "$@"; do p="$p -Pddr_lat_tb.$x"; done
	: > "$O/$n.log"
	iverilog -g2012 -DMISTER_LW $p -s ddr_lat_tb -o "$O/$n.vvp" tb/de25/ddr_lat_tb.sv "$O/ddrlat.sv" sys/de25/ddr_ll.sv \
		sys/de25/ddr_axi4.sv sys/lw_cdc.sv > "$O/$n.err" 2>&1 && vvp -n "$O/$n.vvp" > "$O/$n.log" 2>&1
	exit 0
fi
want=" $* "
rows | while read -r n p; do case $want in "  "|*" $n "*) echo "$n $p";; esac; done > "$O/rows"
xargs -P "${DE25_TB_JOBS:-16}" -L 1 sh tb/de25/ddr_lat.sh -one < "$O/rows"
printf '%-14s %s\n' row "1w-ns 4w-first 4w-last 16w 32w 255w | wr-seq wr-rnd | raw-cyc mix-cyc mix-rd4-cyc"
bad=0
while read -r n _; do
	printf '%-14s %s\n' "$n" "$(sed -n 's/^ROW //p' "$O/$n.log")"
	grep -qx PASS "$O/$n.log" || { echo "FAIL $n ($O/$n.err, $O/$n.log)"; bad=1; }
done < "$O/rows"
[ $bad -eq 0 ] && echo "PASS tb/de25/ddr_lat.sh" || { echo "FAIL tb/de25/ddr_lat.sh"; exit 1; }
