#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Changes tb/de25/de10_same.sh must fail on: each is planted in a copy of the tree and must add a failure that names
# its file (an off_ one: under "no macro"), beside those the tree itself gives. Run it after de10_same.sh, whose base tree it reads. "off" is the text
# a stock DE10 build reads; "hidden" puts the change behind a macro nobody declared.
# usage: tb/de25/de10_same_faults.sh [BASE]; env as de10_same.sh
set -eu
cd "$(dirname "$0")/../.."
BASE=${1:-fcdd6ff}
O=${DE25_TB_OUT:-tb/out/de25}
[ -f "$O/base-$BASE/.files" ] || { echo "de10_same_faults.sh: run tb/de25/de10_same.sh first" >&2; exit 2; }
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "de10_same_faults.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="$O" -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/de10_same_faults.sh "$BASE"
fi
W="$O/same_faults"; rm -rf "$W"; mkdir -p "$W"
run() { # NAME FILE TEXT LINE: TEXT goes in before the first line matching LINE (at the end with none)
	t="$W/$1"; mkdir -p "$t/out"
	tar -cf - --exclude=tb/out --exclude=.git --exclude=output_files . | tar -xf - -C "$t"
	cp -R "$O/base-$BASE" "$t/out/"
	if [ -n "$2" ]; then
		awk -v x="$3" -v l="$4" '!d && l != "" && $0 ~ l { print x; d = 1 } { print } END { if (!d) print x }' "$2" > "$t/$2"
		grep -qxF "$2" "$t/out/base-$BASE/.files" || echo "$2" >> "$t/out/base-$BASE/.files"
	fi
	(cd "$t" && DE25_TB_INNER=1 DE25_TB_OUT=out sh tb/de25/de10_same.sh "$BASE") > "$W/$1.log" 2>&1 || :
	rm -rf "$t"
	grep '^FAIL [^ ]*/' "$W/$1.log" | cut -c1-90 | sort > "$W/$1.fails" || :
	grep -q '^[A-Z]*: de10_same ' "$W/$1.log" || { echo "FAIL fault $1: de10_same gave no result"; exit 1; }
}
run none '' '' ''
n=0; bad=0
fault() {
	run "$@"
	n=$((n + 1))
	case $1 in off_*) set="$2 \[no macro\]";; *) set=$2;; esac
	new=$(comm -13 "$W/none.fails" "$W/$1.fails" | grep "^FAIL $set" | head -1)
	if [ -n "$new" ]; then echo "ok fault $1: caught ($new)"
	else echo "FAIL fault $1: not caught"; bad=$((bad + 1)); fi
}
fault off_top sys/sys_top.v 'wire planted;' '^wire clk_sys'
fault off_unchanged_file sys/math.sv 'module planted; endmodule' ''
fault off_allowlisted_file sys/hps_ocram_master.sv 'module planted; endmodule' ''
fault off_new_file sys/lw_words.sv 'module planted; endmodule' ''
fault ocram_arb sys/ocram_arb.sv 'wire planted;' '^reg  c_last'
fault lw_window sys/lw_sys_window.sv 'wire planted;' '^localparam .31:0. LANE_CAPS'
fault hidden sys/sys_top.v '`ifdef MISTER_PLANTED
wire planted;
`endif' '^wire clk_sys'
if [ $bad = 0 ]; then echo "PASSED: de10_same_faults, $n planted changes caught"
else echo "FAILED: de10_same_faults, $bad of $n not caught"; exit 1; fi
