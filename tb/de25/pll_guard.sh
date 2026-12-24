#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25_pll_guard (pll_ddr's start) in Icarus Verilog: tb/de25/pll_guard_tb.sv's cases against pll_guard_model.sv.
#   0 locks by itself  1 locks late  2 the first recalibration helps, de25_pll_seq busy first  3 the third helps
#   4 never locks  5 the port answers late  6 the port never answers, the rst pin helps  7 lock lost after the master
#   ran  8 recalibrated before the release  9 never, long  10 no port and no lock  11 lock lost before the master ran
#   13 the lock leaves when the request bit is cleared (BOARD, 2026-12-24)  14 it comes only then
#   w  without RECAL (cores without the fabric memory): never locks, nothing touched
#   F  each mutant below must fail the case it names
# usage: tb/de25/pll_guard.sh [T] [F]   (default T)   env: DE25_TB_IMAGE, DE25_TB_OUT, as tb/de25/lp4b.sh
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/pll_guard
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/pll_guard.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	mkdir -p "$O"; OA=$(cd "${DE25_TB_OUT:-tb/out/de25}" && pwd)
	case $OA in "$PWD"|"$PWD"/*) V="";; *) V="-v $OA:$OA";; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" $V \
		-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/pll_guard.sh "$@"
fi
mkdir -p "$O"
bld() {   # OUT GUARD-FILE [options]
	o=$1 g=$2; shift 2
	iverilog -g2012 -Wimplicit -DMISTER_LW "$@" -s pll_guard_tb -o "$O/$o.vvp" tb/de25/pll_guard_tb.sv tb/de25/pll_guard_model.sv "$g" \
		sys/de25/de25_rst_sync.sv sys/lw_cdc.sv > "$O/$o.err" 2>&1 && ! grep -q 'implicit definition' "$O/$o.err"
}
green() { grep -q '^PASS pll_guard_tb' "$1" && ! grep -q FAIL "$1"; }
bad=0
for arm in ${*:-T}; do
	case $arm in
	T)
		bld t sys/de25/de25_pll_guard.sv && bld w sys/de25/de25_pll_guard.sv -DNO_RECAL ||
			{ echo "FAIL pll_guard: compile"; cat "$O"/t.err "$O"/w.err; exit 1; }
		for c in 0 1 2 3 4 5 6 7 8 9 10 11 13 14; do
			vvp -n "$O/t.vvp" +c=$c > "$O/t.$c.log" 2>&1 < /dev/null || true
			if green "$O/t.$c.log"; then echo "ok   $(grep '^PASS' "$O/t.$c.log")"
			else echo "FAIL case $c"; grep FAIL "$O/t.$c.log" | head -5; bad=$((bad + 1)); fi
		done
		vvp -n "$O/w.vvp" +c=12 > "$O/w.log" 2>&1 < /dev/null || true
		if green "$O/w.log"; then echo "ok   w $(grep '^PASS' "$O/w.log")"; else echo "FAIL w"; grep FAIL "$O/w.log" | head; bad=$((bad + 1)); fi
		;;
	F)
		while IFS='|' read -r name c sedscr; do
			case $name in ''|'#'*) continue;; esac
			sed -e "$sedscr" sys/de25/de25_pll_guard.sv > "$O/m_$name.sv"
			if cmp -s sys/de25/de25_pll_guard.sv "$O/m_$name.sv"; then echo "FAIL F $name: no change"; bad=$((bad + 1)); continue; fi
			if ! bld "m_$name" "$O/m_$name.sv" < /dev/null; then echo "FAIL F $name: does not compile"; bad=$((bad + 1)); continue; fi
			vvp -n "$O/m_$name.vvp" +c="$c" > "$O/m_$name.log" 2>&1 < /dev/null || true
			if green "$O/m_$name.log"; then echo "FAIL F $name: case $c stays green"; bad=$((bad + 1))
			else echo "ok   F $name: case $c red ($(grep -m1 FAIL "$O/m_$name.log"))"; fi
		done <<'LIST'
no_settle|13|s/else if (cnt\[LOCK_LG\]) begin/else if (1'b1) begin/
no_own|2|s/else if (!own_s) begin/else begin/
ran_ignored|7|s/cnt\[LOCK_LG\] && !ran_s/cnt[LOCK_LG]/; s/if (ran_s || lock_s)/if (lock_s)/
no_recal_mask|4|s/st <= G_DEAD; hold_lwx <= 1'b0; dead <= 1'b1;/st <= G_DEAD; hold_lwx <= 1'b0; dead <= 1'b1; recal <= 1'b0;/
no_reset|2|s/cap | 32'h0000_0004/cap/
no_permit|2|s/r48 | 32'h0000_4000/r48/
all_ones_taken|5|s/else if (&cap) again <= 1'b0;/else if (1'b0) again <= 1'b0;/
no_pin|6|s/pin <= 1'b1; pll_rst <= 1'b1;/pin <= 1'b1;/
tries_unbounded|4|s/tries == 2'd3/1'b0/
permit_left|2|s/r48 & ~32'h0000_4000/r48 | 32'h0000_4000/
LIST
		;;
	*) echo "tb/de25/pll_guard.sh: no arm $arm" >&2; exit 2;;
	esac
done
[ $bad -eq 0 ] && echo "PASS tb/de25/pll_guard.sh ${*:-T}" || { echo "FAIL tb/de25/pll_guard.sh: $bad"; exit 1; }
