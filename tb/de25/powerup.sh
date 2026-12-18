#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/powerup.py's stop on de25/rtl/pll.sv's por (the one register of ours resting on its power-up value):
# fed synthetic report lines, it must fail on each form that names por (by hierarchy, or by name beside pll.sv) and
# pass on the near misses (another register's por, por in another file, a name that only contains "por"); a report
# named that does not exist, or none named, must stop it, and a missing one must leave no DST (written, not yet run).
# usage: tb/de25/powerup.sh   (python3 on the host; scratch under DE25_TB_OUT, default tb/out/de25)
set -u
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/powerup
mkdir -p "$O"
fails=0 n=0
one() {   # want(0 pass, 1 stop) what line
	want=$1 what=$2
	printf '%s\n' "$3" > "$O/rep.txt"
	python3 -I de25/tools/powerup.py "$O/out.txt" "$O/rep.txt" > "$O/log.txt" 2>&1
	rc=$?
	got=0; [ $rc -ne 0 ] && got=1
	n=$((n + 1))
	if [ $got -eq "$want" ]; then echo "ok   $what (rc $rc)"
	else echo "FAIL $what: rc $rc, wanted $([ "$want" -eq 1 ] && echo a stop || echo a pass)"; fails=$((fails + 1)); fi
}
one 1 "by hierarchy" \
	'Warning (16754): Power-up level of register "sys_top|emu|pll|por[2]" is not implemented'
one 1 "by hierarchy, the whole bus" \
	'Warning (16754): Initial value of register sys_top|emu|pll|por is ignored'
one 1 "by name beside its file" \
	'Warning (16754): Initial value for register "por" at pll.sv(38) is ignored and treated as don'"'"'t care'
one 1 "by name, a bit, beside its file" \
	'Critical Warning (16754): pll.sv(38): power-up value of por[3] not implemented'
one 0 "another register named por, in another file" \
	'Warning (16754): Initial value for register "por" at other.sv(12) is ignored'
one 0 "a name containing por beside pll.sv" \
	'Warning (16754): Initial value for register "por_cnt" at pll.sv(40) is ignored'
one 0 "another block's por by hierarchy" \
	'Warning (16754): Power-up level of register "sys_top|osd|por[1]" is not implemented'
one 0 "an unrelated power-up message" \
	'Warning (16754): Power-up level of register "sys_top|fb_scan|idle" is not implemented'
# a report named that does not exist: a stop, and the DST an earlier run left is removed, none written
miss() {   # what [report...]: powerup.py with an old DST in place
	what=$1; shift
	printf 'old\n' > "$O/out.txt"
	python3 -I de25/tools/powerup.py "$O/out.txt" "$@" > "$O/log.txt" 2>&1
	rc=$?
	n=$((n + 1))
	if [ $rc -ne 0 ] && [ ! -e "$O/out.txt" ]; then echo "ok   $what (rc $rc, no DST)"
	else echo "FAIL $what: rc $rc, DST $([ -e "$O/out.txt" ] && echo left || echo gone), wanted a stop and no DST"
		fails=$((fails + 1)); fi
}
printf '%s\n' 'Info (12345): an unrelated message' > "$O/rep.txt"
rm -f "$O/none.rpt"
miss "the one report named is missing" "$O/none.rpt"
miss "the second report named is missing" "$O/rep.txt" "$O/none.rpt"
# no report named: a stop (usage)
printf 'old\n' > "$O/out.txt"
python3 -I de25/tools/powerup.py "$O/out.txt" > "$O/log.txt" 2>&1; rc=$?
n=$((n + 1))
if [ $rc -ne 0 ]; then echo "ok   no report named (rc $rc)"; else echo "FAIL no report named: rc 0"; fails=$((fails + 1)); fi
if [ $fails -eq 0 ]; then echo "PASS tb/de25/powerup.sh: $n cases"; else echo "FAIL tb/de25/powerup.sh: $fails of $n"; exit 1; fi
