#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25_rates (docs/DE25-RATES.md) in Icarus Verilog: tb/de25/rates/rates_tb.sv against models of the IP.
#   N  four clocks, four rows and home (Atari800's plan): 0 home  1 the compiled row at power-up  2 another row at
#      power-up  3 every pair, the port's other users busy  4 want changed at any moment  5 a try without lock  6 no
#      lock  7 a read-back fault  8 the compiled row not found  9 a dead port  10 parked late, or never  11 a code of
#      no row  12 the running PLL loses its lock  13 the old lock lasts into the reset  14 another user in the cycles
#      around the request  15 the page  16 a port that answers late  17 a port silent until the calibration has
#      ended  18 a port that dies after the PLL's reset
#   O  three clocks
#   V  one video clock, four rows, CLK_50M as the parking clock (X68000's plan)
#   W  two fixed rates, no port    D  as N with LOCK_DROP 1 and the bench's CTL: 20 locked and hold  21 a phase sweep
#   E  as D with LOCK_DROP 2
#   T  the tool: the three tables are what de25/tools/pll-rates.py gives, and it refuses wrong rows (no simulator)
#   F  each line of tb/de25/rates/faults.txt must turn its case red
# usage: tb/de25/rates.sh [N] [O] [V] [W] [D] [E] [T] [F]   (default all but F)   env: DE25_TB_IMAGE, DE25_TB_OUT, as tb/de25/lp4b.sh;
#        RATES_CASES="8 12" and RATES_FAULTS="no_park no_drop" run only those; RATES_DEFS=-DLW_TB_CDC adds late synchronisers (the PASS line names all three)
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/rates
if [ "$*" != T ] && [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/rates.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	case " ${*:-T} " in *" T "*) sh tb/de25/rates.sh T;; esac      # the image may have no python3
	arms=$(for a in ${*:-N O V W D E}; do [ "$a" = T ] || echo "$a"; done)
	mkdir -p "$O"; OA=$(cd "${DE25_TB_OUT:-tb/out/de25}" && pwd)
	case $OA in "$PWD"|"$PWD"/*) V="";; *) V="-v $OA:$OA";; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" $V \
		-e RATES_CASES="${RATES_CASES:-}" -e RATES_FAULTS="${RATES_FAULTS:-}" -e RATES_DEFS="${RATES_DEFS:-}" \
		-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/rates.sh $arms
fi
mkdir -p "$O"
bad=0
bld() {   # OUT ARM DIR: DIR holds the three files under test
	case $2 in V) d="-DV -Itb/de25/rates/v1";; W) d="-DW -Itb/de25/rates/n3";; O) d="-Itb/de25/rates/n3";;
		D) d="-DD -Itb/de25/rates/n4";; E) d="-DD -DE -Itb/de25/rates/n4";; *) d="-Itb/de25/rates/n4";; esac
	d="$d ${RATES_DEFS:-}"
	# shellcheck disable=SC2086
	iverilog -g2012 -Wimplicit -DMISTER_LW $d -s rates_tb -o "$O/$1.vvp" tb/de25/rates/rates_tb.sv \
		tb/de25/rates/rates_models.sv "$3/de25_rates.sv" "$3/de25_rate_seq.sv" "$3/de25_rate_shell.sv" sys/lw_cdc.sv \
		> "$O/$1.err" 2>&1 && ! grep -q 'implicit definition' "$O/$1.err"
}
green() { grep -q '^PASS rates_tb' "$1" && ! grep -q FAIL "$1"; }
cases() {   # ARM CASE...
	arm=$1; shift
	if ! bld "$arm" "$arm" sys/de25; then echo "FAIL $arm: compile"; head -20 "$O/$arm.err"; bad=$((bad + 1)); return; fi
	for c in ${RATES_CASES:-"$@"}; do
		vvp -n "$O/$arm.vvp" +c="$c" > "$O/$arm.$c.log" 2>&1 < /dev/null || true
		if green "$O/$arm.$c.log"; then echo "ok   $arm $(grep '^PASS' "$O/$arm.$c.log")"
		else echo "FAIL $arm case $c"; grep FAIL "$O/$arm.$c.log" | head -5; bad=$((bad + 1)); fi
	done
}
tool() {   # NAME ok|refuse ROWS-FILE: pll-rates.py in a project of that one file
	rm -rf "$O/t"; mkdir -p "$O/t/de25/rtl"; cp "$3" "$O/t/de25/rate_rows"; tl=$PWD/de25/tools/pll-rates.py
	if (cd "$O/t" && python3 -I "$tl") > "$O/tool_$1.log" 2>&1; then r=ok; else r=refuse; fi
	if [ $r = "$2" ]; then echo "ok   T $1: $r"; else echo "FAIL T $1: $r, expected $2"; bad=$((bad + 1)); fi
}
for arm in ${*:-T N O V W D E}; do
	case $arm in
	N) cases N 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18;;
	O) cases O 2 3 7;;
	V) cases V 1 2 3 4 5 6 7 8 9 11 12 13 15 16 17;;
	W) cases W 0 1 2;;
	D) cases D 3 4 6 12 20 21;;
	E) cases E 3 4 6 12 20;;
	T)
		for d in n4 n3 v1; do
			tool $d ok tb/de25/rates/$d/rate_rows
			cmp "$O/t/de25/rtl/rates_table.vh" tb/de25/rates/$d/rates_table.vh || { echo "FAIL T $d: the table differs"; bad=$((bad + 1)); }
		done
		for l in "vco|- a 10 11 1 55" "faster|- a 200 128 2 16" "m|- a 7 3 1 20" "n|- a 10 64 6 53" "c|- a 1 64 1 511" \
			"outputs|- a 10 64 1 320 640" "name|- high 10 64 1 320" "timed|T a 10 64 1 320" "phase|- a 10 64 1 320@90000ps" \
			"syntax|- a 10 64 1" "home|home core"; do
			{ cat tb/de25/rates/v1/rate_rows; echo "${l#*|}"; } > "$O/rows"
			tool "${l%%|*}" refuse "$O/rows"
		done
		sed 's/227 4 25 100 25/227 4 25 125 25/' tb/de25/rates/n3/rate_rows > "$O/rows"; tool ratio refuse "$O/rows"
		;;
	F)
		while IFS='|' read -r name a c file scr; do
			case $name in ''|'#'*) continue;; esac
			case " ${RATES_FAULTS:-$name} " in *" $name "*) ;; *) continue;; esac
			rm -rf "$O/m"; mkdir -p "$O/m"; cp sys/de25/de25_rates.sv sys/de25/de25_rate_seq.sv sys/de25/de25_rate_shell.sv "$O/m"
			sed -e "$scr" "sys/de25/$file" > "$O/m/$file"
			if cmp -s "sys/de25/$file" "$O/m/$file"; then echo "FAIL F $name: no change"; bad=$((bad + 1)); continue; fi
			if ! bld "m_$name" "$a" "$O/m" < /dev/null; then echo "FAIL F $name: does not compile"; bad=$((bad + 1)); continue; fi
			vvp -n "$O/m_$name.vvp" +c="$c" > "$O/m_$name.log" 2>&1 < /dev/null || true
			if green "$O/m_$name.log"; then echo "FAIL F $name: $a case $c stays green"; bad=$((bad + 1))
			elif ! grep -q FAIL "$O/m_$name.log"; then echo "FAIL F $name: $a case $c gives no verdict"; bad=$((bad + 1))
			else echo "ok   F $name: $a case $c red ($(grep -m1 FAIL "$O/m_$name.log"))"; fi
		done < tb/de25/rates/faults.txt
		;;
	*) echo "tb/de25/rates.sh: no arm $arm" >&2; exit 2;;
	esac
done
[ $bad -eq 0 ] && echo "PASS tb/de25/rates.sh ${*:-T N O V W D E}${RATES_CASES:+, only cases $RATES_CASES}${RATES_FAULTS:+, only faults $RATES_FAULTS}${RATES_DEFS:+, $RATES_DEFS}" || { echo "FAIL tb/de25/rates.sh: $bad"; exit 1; }
