#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# ddr_axi4's read hazard (ddr_axi4_hz) equals the text it replaced: a SAT proof with yosys, no simulator. The module is
# cut out of sys/de25/ddr_axi4.sv, so the proof is of the built text. From the repository root.
#   tb/de25/ddr_hz.sh [P] [F]     P the proof for WR_OUT 1 to 4, and that it is not empty; F each planted fault below
#                                 must give a counterexample      (default: P F)
# env: DE25_TB_OUT (tb/out/de25); yosys on PATH (0.40 or later)
set -u
O=${DE25_TB_OUT:-tb/out/de25}/ddr_hz
command -v yosys > /dev/null || { echo "tb/de25/ddr_hz.sh: needs yosys on PATH" >&2; exit 2; }
rm -rf "$O"; mkdir -p "$O"
sed -n '/^module ddr_axi4_hz$/,/^endmodule/p' sys/de25/ddr_axi4.sv > "$O/hz.v"
[ "$(grep -c '^endmodule' "$O/hz.v")" = 1 ] || { echo "FAIL: no ddr_axi4_hz in sys/de25/ddr_axi4.sv"; exit 1; }

# sat NAME HZ-FILE WR_OUT 'sat options': yosys's log in NAME.log
sat() {
	yosys -Q -T -p "read_verilog -sv $2 tb/de25/ddr_hz_miter.sv; hierarchy -top ddr_hz_miter -chparam WR_OUT $3; proc; flatten; opt; sat -set ok 1 $4 -timeout 1800 -show-ports" \
		> "$O/$1.log" 2>&1
}
bad=0
for a in ${*:-P F}; do case $a in
P)
	for w in 1 2 3 4; do
		sat "p$w" "$O/hz.v" $w "-prove same 1"
		if grep -q 'SAT proof finished - no model found: SUCCESS' "$O/p$w.log"; then echo "ok   P WR_OUT $w: the same for every input"
		else echo "FAIL P WR_OUT $w ($O/p$w.log)"; bad=$((bad + 1)); fi
		sat "v$w" "$O/hz.v" $w "-set mixed 1"
		if grep -q 'SAT solving finished - model found' "$O/v$w.log"; then echo "ok   P WR_OUT $w: a state with one port waiting exists"
		else echo "FAIL P WR_OUT $w: the proof is empty ($O/v$w.log)"; bad=$((bad + 1)); fi
	done;;
F)
	while IFS='|' read -r name sedscr; do
		sed -e "$sedscr" "$O/hz.v" > "$O/$name.v"
		if cmp -s "$O/hz.v" "$O/$name.v"; then echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; fi
		sat "f_$name" "$O/$name.v" 4 "-prove same 1" < /dev/null
		if grep -q 'SAT proof finished - model found: FAIL' "$O/f_$name.log"; then echo "ok   F $name: a counterexample"
		else echo "FAIL F $name: none ($O/f_$name.log)"; bad=$((bad + 1)); fi
	done <<'EOF'
any-page|s/ \&\& wq_a\[e \* 27 + 7 +: 20\] == sp_a\[p \* 27 + 7 +: 20\]//
any-port|s/ \&\& wq_c\[e \* 2 +: 2\] == p\[1:0\]//
end-inclusive|s/ < wq_e\[/ <= wq_e[/
one-place-more|s/{1'b0, age} < used/{1'b0, age} <= used/
split-one-beat|s/ + sp_n\[p \* 8 +: 8\];/ + 8'd1;/
EOF
	;;
*) echo "tb/de25/ddr_hz.sh: no arm $a" >&2; exit 2;;
esac; done
[ $bad -eq 0 ] && echo "PASS tb/de25/ddr_hz.sh (${*:-P F})" || { echo "FAIL tb/de25/ddr_hz.sh: $bad"; exit 1; }
