#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# ddr_ll and de25_axi_join (docs/DE25-DDR-LATENCY.md), one ok/FAIL line a run. From the repository root.
#   tb/de25/ddr_ll.sh [T] [F]     T traffic (tb/de25/ddr_ll_tb.sv, its arms D R Q O X B W at five clock pairs, alone and
#                                 joined); F each mutant below must turn red with a reason, on arms sys/de25 passes (default: T)
# env: DDR_LL_SEEDS (default 1 2 3), DDR_LL_N commands a run (6000), DE25_TB_JOBS (16), DE25_TB_OUT (tb/out/de25),
#      to split a long run: DDR_LL_BUILDS (a b c d e) and DDR_LL_ARMS (D R Q O X B W) for T, DDR_LL_FAULTS names for F,
#      DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none (r513-vl:local)
set -u
O=${DE25_TB_OUT:-tb/out/de25}/ddr_ll
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	mkdir -p "$O"
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DDR_LL_SEEDS -e DDR_LL_N -e DDR_LL_BUILDS \
		-e DDR_LL_ARMS -e DDR_LL_FAULTS -e DE25_TB_JOBS \
		-e DE25_TB_OUT -v "$PWD:/w" -w /w "${DE25_TB_IMAGE:-r513-vl:local}" sh tb/de25/ddr_ll.sh "$@"
fi
mkdir -p "$O"; J=${DE25_TB_JOBS:-16}; N=${DDR_LL_N:-6000}; rm -f "$O"/*.log
build() {   # OUT DDR_LL JOIN-MODULE JOIN CP KP [MAXB]
	iverilog -g2012 -DMISTER_LW -DLW_TB_CDC -Pddr_ll_tb.JOIN="$4" -Pddr_ll_tb.CP="$5" -Pddr_ll_tb.KP="$6" -Pddr_ll_tb.MAXB="${7:-16}" \
		-s ddr_ll_tb -o "$O/$1.vvp" tb/de25/ddr_ll_tb.sv "$2" "$3" sys/de25/ddr_axi4.sv sys/lw_cdc.sv > "$O/$1.err" 2>&1
}
runs() {    # "build arm seed" lines
	xargs -P "$J" -n 3 sh -c 'vvp -n "$0/$2.vvp" +arm=$3 +seed=$4 +lw_seed=$4 +n=$1 > "$0/$2.$3.$4.log" 2>&1' "$O" "$N"
}
L=sys/de25/ddr_ll.sv; X=sys/de25/de25_axi_join.sv; bad=0
for a in ${*:-T}; do case $a in
T)
	# the N64's 125 MHz and the PSX's 67.7 on 200, then joined on 100 MHz; last a client faster than clk
	build a $L $X 0 8.0 5.0 && build b $L $X 0 14.77 5.0 && build c $L $X 1 8.0 10.0 && build d $L $X 1 11.1 10.0 &&
	build e $L $X 0 6.25 10.0 || { cat "$O"/?.err; echo "FAIL compile"; exit 1; }
	for m in 1 2 4 8; do      # the guard: ddr_ll takes MAXB 16 only
		if build "g$m" $L $X 0 8.0 5.0 $m || ! grep -q ddr_ll_bad_parameters "$O/g$m.err"; then echo "FAIL MAXB $m is not refused"; bad=$((bad + 1))
		else echo "ok   MAXB $m is refused"; fi
	done
	for b in ${DDR_LL_BUILDS:-a b c d e}; do for r in ${DDR_LL_ARMS:-D R Q O X B W}; do for s in ${DDR_LL_SEEDS:-1 2 3}; do echo "$b $r $s"; done; done; done | runs
	for f in "$O"/[a-e].*.log; do
		if grep -qx PASS "$f"; then echo "ok   $(basename "$f" .log): $(grep '^arm' "$f")"
		else echo "FAIL $f: $(grep -m1 'ERROR\|TIMEOUT' "$f")"; bad=$((bad + 1)); fi
	done;;
F)
	# as-is, the unmodified files, must pass the mutants' arms, or no red counts
	build m_as-is $L $X 1 8.0 10.0 || { cat "$O/m_as-is.err"; echo "FAIL compile"; exit 1; }
	echo "as-is D X B W" > "$O/mut.lst"      # name|arms|file under sys/de25|sed script
	while IFS='|' read -r name arms file sedscr; do
		case $name in ''|'#'*) continue;; esac
		case " ${DDR_LL_FAULTS:-$name} " in *" $name "*) ;; *) continue;; esac
		sed -e "$sedscr" "sys/de25/$file" > "$O/m_$name.sv"
		if cmp -s "sys/de25/$file" "$O/m_$name.sv"; then echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; fi
		l=$L x=$X; case $file in ddr_ll.sv) l=$O/m_$name.sv;; *) x=$O/m_$name.sv;; esac
		build "m_$name" "$l" "$x" 1 8.0 10.0 || { echo "FAIL F $name: does not compile"; bad=$((bad + 1)); continue; }
		echo "$name $arms" >> "$O/mut.lst"
	done <<'EOF'
no-hazard|D X|ddr_ll.sv|s/^\t\t\trp_h <= hz;/\t\t\trp_h <= 1'b0;/
no-table|D X|ddr_ll.sv|s/if (t_v\[hi\] \&\&/if (1'b0 \&\&/
no-open-line|D X|ddr_ll.sv|s/if (acc_v \&\& (r_one/if (1'b0 \&\& (r_one/
no-war|D X|ddr_ll.sv|s/^wire        aw_ok = .*/wire        aw_ok = awq_v;/
no-flush-wait|D X|ddr_ll.sv|s/(~rp_h | (~acc_v \& ~pr_v))/1'b1/
no-room|D X|ddr_ll.sv|s/^\t\troom <= .*/\t\troom <= 1'b1;/
no-4k|D X|ddr_ll.sv|s/^wire    \[6:0\] n1   = .*/wire    [6:0] n1   = s_n;/
early-b|D X|ddr_ll.sv|s/ar_d  = bcnt - /ar_d  = bcnt + 5'd1 - /
pair-any|D X|ddr_ll.sv|s/ \& acc_l == {pr_l\[26:1\], 1'b1};/;/
no-orphan|D X|ddr_ll.sv|s/ (~k_open | (~wq_v \& rf_empty_k));/ (~wq_v \& (rf_empty_k | ~k_open));/
busy-in-read|B|ddr_ll.sv|s/^assign      c_waitrequest = .*/assign      c_waitrequest = c_rst | ~c_open | wblk | (in_b ? rd_try : rblk);/
no-read-hold|W|ddr_ll.sv|s/ \& ~ar_hold \& / \& /
hold-on-answers|W|ddr_ll.sv|s/aw_e  = ar_i - /aw_e  = rcnt - /
join-w-order|D X|de25_axi_join.sv|s/^wire       wo_s    = .*/wire       wo_s    = aw_last;/
join-no-hold|D X|de25_axi_join.sv|s/^wire ar_s = ar_hold ? ar_h : /wire ar_s = /
EOF
	for name in ${DDR_LL_FAULTS:-}; do   # a name with no fault behind it must not pass
		grep -q "^$name " "$O/mut.lst" || { echo "FAIL F: no fault $name was built"; bad=$((bad + 1)); }
	done
	while read -r n arms; do for r in $arms; do for s in 1 2 3; do echo "m_$n $r $s"; done; done; done < "$O/mut.lst" | runs
	for n in $(cut -d' ' -f1 "$O/mut.lst"); do
		if [ "$n" = as-is ]; then
			r=$(grep -Lx PASS "$O"/m_as-is.*.log | wc -l)
			[ "$r" -eq 0 ] || { echo "FAIL F: $r runs fail on sys/de25 as it is, no fault is judged"; bad=$((bad + 1)); break; }
			continue
		fi
		r=$(grep -l 'ERROR\|TIMEOUT' "$O"/m_"$n".*.log | wc -l)
		if [ "$r" -gt 0 ]; then echo "ok   F $n: red in $r of $(ls "$O"/m_"$n".*.log | wc -l) ($(cat "$O"/m_"$n".*.log | grep -m1 'ERROR\|TIMEOUT'))"
		else echo "FAIL F $n: stays green"; bad=$((bad + 1)); fi
	done;;
*) echo "tb/de25/ddr_ll.sh: no arm $a" >&2; exit 2;;
esac; done
[ $bad -eq 0 ] && echo "PASS tb/de25/ddr_ll.sh (${*:-T})" || { echo "FAIL tb/de25/ddr_ll.sh: $bad"; exit 1; }
