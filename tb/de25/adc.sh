#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# sys/ltc2308.sv against models of its chips (tb/de25/adc_tb.sv, adc_models.sv; docs/DE25-ADC.md).
#   run   the DE25's body on the TLA2518 at the clocks and rates the cores use (arms A..H, N without a reset port,
#         T the tape comparator), and the DE10's body on the LTC2308 under the same checks (arms ending in 10)
#   F     each mutant of tb/de25/adc_faults.txt must turn its arm red; one that does not compile, or that does not
#         change the file, is a failure of its own
#   pins  no simulator: each ADC_BUS bit on its pin of the chip (manual table 3-17), the bus passed on whole by
#         de25_top and sys_top_de25, and four planted faults of its own. run and F start with it
# usage: tb/de25/adc.sh [run|F] [ARM...], tb/de25/adc.sh pins
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/adc
MODE=${1:-run}; [ $# -eq 0 ] || shift
pins() {   # PINS TOP SYS: one line for each fault found
	for p in 3:CH6:SCK 2:CH19:SDO 1:CR8:SDI 0:CE19:CS_n; do
		bit=${p%%:*} pin=${p#*:}; pin=${pin%:*}
		got=$(sed -n "s/^[[:space:]]*set_location_assignment[[:space:]]*PIN_\([A-Z0-9]*\)[[:space:]]*-to[[:space:]]*\"*ADC_BUS\[$bit\].*/\1/p" "$1")
		[ "$got" = "$pin" ] || echo "ADC_BUS[$bit] is on '$got', the chip's ${p##*:} on $pin"
	done
	for f in "$2" "$3"; do
		n=$(sed 's@//.*@@' "$f" | grep -c '\.ADC_BUS *( *ADC_BUS *)' || true)
		[ "$n" = 1 ] || echo "$f: .ADC_BUS(ADC_BUS) $n times, not once"
	done
}
pins_all() {
	d=$(mktemp -d) t=de25/de25_top.sv s=sys/de25/sys_top_de25.sv q=de25/de25_pins.tcl bad=0
	pins $q $t $s > "$d/0"
	if [ -s "$d/0" ]; then sed 's/^/FAIL adc pins: /' "$d/0"; bad=1; fi
	sed 's/CH19 -to ADC_BUS\[2\]/CR8 -to ADC_BUS[2]/;s/CR8 -to ADC_BUS\[1\]/CH19 -to ADC_BUS[1]/' $q > "$d/swap"
	sed '/-to ADC_BUS\[0\]/d' $q > "$d/lost"
	r='s/\.ADC_BUS(ADC_BUS)/.ADC_BUS({ADC_BUS[3],ADC_BUS[1],ADC_BUS[2],ADC_BUS[0]})/'
	sed "$r" $t > "$d/top"; sed "$r" $s > "$d/sys"
	red() {  # NAME FILE PINS TOP SYS
		if cmp -s "$2" "$d/$1"; then echo "FAIL adc pins, fault $1: changes nothing"; bad=1
		elif [ "$(pins "$3" "$4" "$5")" = "$(cat "$d/0")" ]; then echo "FAIL adc pins, fault $1: stays green"; bad=1; fi
	}
	red swap $q "$d/swap" $t $s; red lost $q "$d/lost" $t $s; red top $t $q "$d/top" $s; red sys $s $q $t "$d/sys"
	rm -rf "$d"
	[ $bad -eq 0 ] && echo "ok   adc pins: 4 pins, 2 connections, 4 faults red"
}
if [ "$MODE" = pins ]; then pins_all; exit; fi
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/adc.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/adc.sh "$MODE" "$@"
fi
mkdir -p "$O"

# registers declared without a value start at 0, as the device's do (tb/de25/same16754.sh does the same)
zero() {   # SRC DST
	python3 -I - "$1" "$2" <<'PYEOF'
import re, sys
def z(m):
    names = [n.strip() for n in m.group(3).split(',')]
    if any('=' in n or '[' in n for n in names): return m.group(0)
    return m.group(1) + (m.group(2) or '') + ', '.join(n + ' = 0' for n in names) + ';'
s = open(sys.argv[1]).read()
open(sys.argv[2], 'w').write(re.sub(r'^([ \t]*reg[ \t]+)(\[[^\]]+\][ \t]*)?([\w \t,]+);', z, s, flags=re.M))
PYEOF
}
arm() {    # ARM: its macros and parameters, in $D and $P
	D=-DMISTER_DE25=1 P=
	case $1 in *10) D=;; esac
	case ${1%10} in
	A) P="NUM=1 RATE=48000 CLK=50000000 RESETS=4";;     # most cores
	B) P="NUM=8 RATE=500000 CLK=80000000";;             # the module's stated limits
	C) P="NUM=1 RATE=48000 CLK=14318182";;              # Atari7800, the slowest clock
	D) P="NUM=2 RATE=120000 CLK=42954545";;             # SVI328's clock and rate, on two channels
	E) P="NUM=1 RATE=48000 CLK=28636363";;              # Apple-IIgs
	H) P="NUM=1 RATE=500000 CLK=50000000";;
	N) P="NUM=1 RATE=48000 CLK=50000000"; D="$D -DADC_TB_NORST";;
	T) P="NUM=1 RATE=48000 CLK=50000000"; D="$D -DADC_TB_TAPE";;
	*) echo "tb/de25/adc.sh: no arm $1" >&2; exit 2;;
	esac
}
build() {  # OUT ARM RTL
	arm "$2"
	set -- "$1" "$3" $(for p in $P; do echo "-Padc_tb.$p"; done)
	out=$1 rtl=$2; shift 2
	# shellcheck disable=SC2086
	iverilog -g2012 -Wimplicit $D "$@" -s adc_tb -o "$O/$out.vvp" tb/de25/adc_tb.sv tb/de25/adc_models.sv "$rtl" > "$O/$out.err" 2>&1
}

if [ "$MODE" = F ]; then
	pins_all || exit 1
	n=0 bad=0
	while IFS='|' read -r name a sedscr; do
		case $name in ''|'#'*) continue;; esac
		n=$((n + 1))
		sed -e "$sedscr" sys/ltc2308.sv > "$O/mut_$name.sv"
		if cmp -s sys/ltc2308.sv "$O/mut_$name.sv"; then echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; fi
		zero "$O/mut_$name.sv" "$O/mut_$name.v"
		if ! build "mut_$name" "$a" "$O/mut_$name.v" < /dev/null; then
			echo "FAIL F $name: does not compile ($O/mut_$name.err)"; bad=$((bad + 1)); continue
		fi
		vvp -n "$O/mut_$name.vvp" > "$O/mut_$name.log" 2>&1 < /dev/null || true
		if grep -q '^PASSED' "$O/mut_$name.log" || ! grep -q '^FAIL' "$O/mut_$name.log"; then
			echo "FAIL F $name: arm $a stays green ($O/mut_$name.log)"; bad=$((bad + 1))
		else echo "ok   F $name: arm $a red ($(grep -m1 '^FAIL' "$O/mut_$name.log"))"; fi
	done < tb/de25/adc_faults.txt
	[ $bad -eq 0 ] && echo "PASS tb/de25/adc.sh F: $n mutants, every one red" || { echo "FAIL tb/de25/adc.sh F: $bad of $n"; exit 1; }
	exit 0
fi
[ "$MODE" = run ] || { echo "usage: tb/de25/adc.sh [run|F] [ARM...], tb/de25/adc.sh pins" >&2; exit 2; }

fail=0; pins_all || fail=1
bad=$fail
zero sys/ltc2308.sv "$O/ltc2308.v"
for a in ${*:-A B C D E H N T A10 C10 D10 T10}; do
	if ! build "$a" "$a" "$O/ltc2308.v"; then echo "FAIL adc $a: compile ($O/$a.err)"; tail -5 "$O/$a.err"; bad=1; continue; fi
	if grep -q 'implicit definition' "$O/$a.err"; then echo "FAIL adc $a: an implicit net ($O/$a.err)"; bad=1; fi
	vvp -n "$O/$a.vvp" > "$O/$a.log" 2>&1 || true
	if grep -q '^PASSED' "$O/$a.log" && ! grep -q '^FAIL' "$O/$a.log"; then echo "ok   adc $a: $(grep '^PASSED' "$O/$a.log")"
	else echo "FAIL adc $a ($O/$a.log): $(grep -m1 '^FAIL' "$O/$a.log" || echo no verdict)"; bad=1; fi
done
[ $bad -eq 0 ] && echo "PASS tb/de25/adc.sh" || { echo "FAIL tb/de25/adc.sh"; exit 1; }
