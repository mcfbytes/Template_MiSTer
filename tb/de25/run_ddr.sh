#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# ddr_axi4 bench (tb/de25/ddr_axi4_tb.sv), one PASS/FAIL line per arm and seed. Run from the repository root.
#   tb/de25/run_ddr.sh [ARMS]     ARMS: A D1 D4 D8 R1 R4 E N X F W T (default: all but T), e.g. "D1 R4"
#   DDR_TB_OUT   output directory (default build/ddr_tb)
#   DDR_TB_SEEDS seeds (default 1 2 3); DDR_TB_NB bursts per client and phase (default 3500); DDR_TB_JOBS (8)
#   DDR_TB_RTL   the RTL file to test (default sys/de25/ddr_axi4.sv; the fault runs point it at a copy)
# Arms: A the address map by value (directed bursts at and past each end of the window, each port width); D1 run high, RD_OUT = WR_OUT = 1, MAXB 16; D4 the same with 4 in flight each, MAXB 32 (= the FIFO depth);
# D8 one run at clk 50 MHz; W warm reset inside a W and an R burst; R1/R4 run storms; E SLVERR pages; N the slave stops answering; X every register
# starts X (DDR_TB_XSTART); F deposited states then reset; T throughput figures at RD_OUT/WR_OUT 1 and 4.
# Icarus 12 or later; without it here, the run moves into the r513-vl:local container.
set -u
if [ -z "${DDR_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DDR_TB_OUT -e DDR_TB_SEEDS -e DDR_TB_NB -e DDR_TB_JOBS \
		-e DDR_TB_RTL -e DDR_TB_INNER=1 -v "$PWD:/w" -w /w r513-vl:local sh tb/de25/run_ddr.sh "$@"
fi
O=${DDR_TB_OUT:-build/ddr_tb}
SEEDS=${DDR_TB_SEEDS:-1 2 3}
NB=${DDR_TB_NB:-3500}
JOBS=${DDR_TB_JOBS:-8}
RTL=${DDR_TB_RTL:-sys/de25/ddr_axi4.sv}
ARMS=${*:-A D1 D4 D8 R1 R4 E N X F W}
mkdir -p "$O"
FILES="sys/lw_cdc.sv $RTL tb/de25/ddr_axi4_tb.sv"
D="-DMISTER_LW -DLW_TB_CDC"

built=" "
build() {   # name, defines; once a run
	case "$built" in *" $1 "*) return 0 ;; esac
	built="$built$1 "
	iverilog -g2012 $D $2 -s ddr_axi4_tb -o "$O/$1.vvp" $FILES > "$O/$1.err" 2>&1 || { echo "DDR build $1: FAIL"; cat "$O/$1.err"; return 1; }
}

fail=0
run() {   # vvp, arm letter, label, seed, extra plusargs
	vvp -n "$O/$1.vvp" +arm=$2 +lw_seed=$4 +nb=$NB $5 > "$O/$3.$4.log" 2>&1
	l=$(grep -E '^DDR arm' "$O/$3.$4.log" | tail -1)
	[ -n "$l" ] || l="DDR arm $2 seed $4: FAIL (no verdict)"
	echo "$3: $l"
}

n=0
for a in $ARMS; do
	case $a in
		D1|R1|E|N|F|A|W) v=o1; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		D4|R4) v=o4; build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1 ;;
		D8) v=o1; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		X) v=ox; build ox "-DTB_RD_OUT=2 -DTB_WR_OUT=2 -DTB_MAXB=16 -DDDR_TB_XSTART" || exit 1 ;;
		T) build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" && build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1
		   run o1 T T1 1 "" ; run o4 T T4 1 "" ; continue ;;
		*) echo "unknown arm $a"; exit 2 ;;
	esac
	l=$(echo "$a" | cut -c1)
	x=""
	[ "$a" = D8 ] && x="+clkp=20000"
	for s in $SEEDS; do
		run $v $l $a $s "$x" &
		n=$((n + 1))
		[ $((n % JOBS)) -eq 0 ] && wait
	done
done
wait
