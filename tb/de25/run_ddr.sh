#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# ddr_axi4 bench (tb/de25/ddr_axi4_tb.sv), one PASS/FAIL line per arm and seed. Run from the repository root.
#   tb/de25/run_ddr.sh [ARMS]     ARMS: A B G H1 H4 D1 D4 D8 R1 R4 L1 L4 E EW ER J N X Y Z F W K O Q S OS KS OF KF T (default: all but T)
#   DDR_TB_OUT   output directory (default tb/out/ddr_tb; one outside the repository is mounted into the container as itself)
#   DDR_TB_SEEDS seeds (default 1 2 3); DDR_TB_NB bursts per client and phase (default 3500); DDR_TB_JOBS (8)
#   DDR_TB_RTL   the RTL file to test (default sys/de25/ddr_axi4.sv; the fault runs point it at a copy)
# Arms: A the address map by value (directed bursts at and past each end of the window, each port width);
# B a client that takes read words only while waitrequest is low; G strobe holes over used write FIFO entries;
# D1 run high, RD_OUT = WR_OUT = 1, MAXB 16; D4 the same with 4 in flight each, MAXB 32 (= the FIFO depth);
# D8 one run at clk 50 MHz; W warm reset inside a W and an R burst; R1/R4 run storms; L1/L4 storms against a slave exactly L late (8, 16),
# asserting the closed-form idle bound; E/EW/ER SLVERR pages on both, writes only, reads only; J a stray B, a stray R, an early RLAST,
# RID 1, BID 1, each from rerr 0; N the slave stops answering; X every register starts X (DDR_TB_XSTART); Y/Z the same, with clk (Y)
# or ram2's clock (Z) silent from the start until the other side has left reset; F deposited states then reset;
# H1/H4 the order rule: directed read-after-write and write-after-read pairs at, across and beside a write's ends,
# then reuse-biased traffic; K a warm reboot with a client clock stopped, started later; O one side of an open cross-clock port reset alone; Q ram1's clock never runs; S the real clients (ddr_svc on ram2, a ddram-pattern
# client on ram1) with reset requests on their pending reads and inside its long write bursts; OS/KS and OF/KF arms O and K, first seed only,
# at the clock-ratio extremes: clk 200 MHz with 2.5 and 1 MHz clients (NB 150), and clk 25 MHz with 160 and 143 MHz clients (NB 600);
# T throughput figures at RD_OUT/WR_OUT 1 and 4, alone and contended.
# Icarus 12 or later; without it here, the run moves into the r513-vl:local container.
set -u
ulimit -c 0 2>/dev/null
O=${DDR_TB_OUT:-tb/out/ddr_tb}
if [ -z "${DDR_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	# under the repository the directory is already in the /w mount: name it there; elsewhere mount it as itself
	mkdir -p "$O"; OA=$(cd "$O" && pwd)
	case $OA in "$PWD") V=""; OI=/w;; "$PWD"/*) V=""; OI=/w/${OA#"$PWD"/};; *) V="-v $OA:$OA"; OI=$OA;; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" $V -e DDR_TB_OUT="$OI" -e DDR_TB_SEEDS -e DDR_TB_NB -e DDR_TB_JOBS \
		-e DDR_TB_RTL -e DDR_TB_INNER=1 -v "$PWD:/w" -w /w r513-vl:local sh tb/de25/run_ddr.sh "$@"
fi
SEEDS=${DDR_TB_SEEDS:-1 2 3}
NB=${DDR_TB_NB:-3500}
JOBS=${DDR_TB_JOBS:-8}
RTL=${DDR_TB_RTL:-sys/de25/ddr_axi4.sv}
ARMS=${*:-A B G H1 H4 D1 D4 D8 R1 R4 L1 L4 E EW ER J N X Y Z F W K O Q S OS KS OF KF}
mkdir -p "$O"
# sys/ddr_svc.sv (arm S's ram2 client) assigns its output ram_bcnt in an always block, which Quartus takes and Icarus
# does not: the bench builds a copy with that one port declared reg, and nothing else changed.
sed 's/^\(\toutput\)  \[7:0\] ram_bcnt,/\1 reg [7:0] ram_bcnt,/' sys/ddr_svc.sv > "$O/ddr_svc_tb.sv"
[ "$(diff sys/ddr_svc.sv "$O/ddr_svc_tb.sv" | grep -c '^[<>]')" = 2 ] || { echo "DDR build: the ddr_svc copy is not the one-line change"; exit 1; }
FILES="sys/lw_cdc.sv $O/ddr_svc_tb.sv $RTL tb/de25/ddr_axi4_tb.sv"
D="-DMISTER_LW -DLW_TB_CDC"

built=" "
build() {   # name, defines; once a run
	case "$built" in *" $1 "*) return 0 ;; esac
	built="$built$1 "
	iverilog -g2012 $D $2 -s ddr_axi4_tb -o "$O/$1.vvp" $FILES > "$O/$1.err" 2>&1 || { echo "DDR build $1: FAIL"; cat "$O/$1.err"; return 1; }
}

fail=0
run() {   # vvp, arm letter, label, seed, extra plusargs
	vvp -n "$O/$1.vvp" +arm=$2 +lw_seed=$4 $5 +nb=$NB > "$O/$3.$4.log" 2>&1   # an +nb in $5 comes first, so it wins
	l=$(grep -E '^DDR arm' "$O/$3.$4.log" | tail -1)
	[ -n "$l" ] || l="DDR arm $2 seed $4: FAIL (no verdict)"
	echo "$3: $l"
}

n=0
for a in $ARMS; do
	x=""
	case $a in
		D1|R1|E|EW|ER|J|N|F|A|B|G|W|K|O|Q|S) v=o1; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		H1) v=o1; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		H4) v=o4; build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1 ;;
		D4|R4) v=o4; build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1 ;;
		D8) v=o1; x="+clkp=20000"; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		L1) v=o1; x="+lat=8"; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		L4) v=o4; x="+lat=16"; build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1 ;;
		OS|KS) v=o1; x="+clkp=5000 +p1ps=400000 +p2ps=1000000 +nb=150"; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		OF|KF) v=o1; x="+clkp=40000 +p1ps=6250 +p2ps=7000 +nb=600"; build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" || exit 1 ;;
		X|Y|Z) v=ox; build ox "-DTB_RD_OUT=2 -DTB_WR_OUT=2 -DTB_MAXB=16 -DDDR_TB_XSTART" || exit 1 ;;
		T) build o1 "-DTB_RD_OUT=1 -DTB_WR_OUT=1 -DTB_MAXB=16" && build o4 "-DTB_RD_OUT=4 -DTB_WR_OUT=4 -DTB_MAXB=32" || exit 1
		   run o1 T T1 1 "" & run o4 T T4 1 "" & continue ;;
		*) echo "unknown arm $a"; exit 2 ;;
	esac
	case $a in
		E|EW|ER) l=$a ;;
		*) l=$(echo "$a" | cut -c1) ;;
	esac
	ss=$SEEDS
	case $a in OS|KS|OF|KF) ss=${SEEDS%% *} ;; esac
	for s in $ss; do
		run $v $l $a $s "$x" &
		n=$((n + 1))
		[ $((n % JOBS)) -eq 0 ] && wait
	done
done
wait
