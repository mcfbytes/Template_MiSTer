#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Planted faults for ddr_axi4 (tb/de25/run_ddr.sh) and de25_ddram_split (ddram_split_tb.sv). Each row's arms first pass on sys/de25; then each mutant, one file
# changed in a scratch copy, must compile and turn an arm red with a reason in its log. A row whose arms fail on
# sys/de25 is not judged. One ok/FAIL line a row. From the repository root.
#   tb/de25/ddr_faults.sh [NAME ...]     (default: every row)
# env: DDR_TB_SEEDS (1 2), DDR_TB_NB (1500), DDR_TB_JOBS (8), DE25_TB_OUT (tb/out/de25), DE25_TB_IMAGE, an image with
#      Icarus Verilog >= 12 when the host has none (r513-vl:local). ddr_ll's own faults are tb/de25/ddr_ll.sh F.
set -u
O=${DE25_TB_OUT:-tb/out/de25}/ddr_faults
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	mkdir -p "$O"
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DDR_TB_SEEDS -e DDR_TB_NB -e DDR_TB_JOBS \
		-e DE25_TB_OUT -v "$PWD:/w" -w /w "${DE25_TB_IMAGE:-r513-vl:local}" sh tb/de25/ddr_faults.sh "$@"
fi
rm -rf "$O"; mkdir -p "$O"
export DDR_TB_INNER=1 DDR_TB_SEEDS="${DDR_TB_SEEDS:-1 2}" DDR_TB_NB="${DDR_TB_NB:-1500}"

# axi NAME FILE ARMS: ddr_axi4's bench on FILE, its verdict lines in NAME.log. 0 green, 1 red with an ERROR line, 2 no verdict
axi() {
	# shellcheck disable=SC2086
	DDR_TB_RTL=$2 DDR_TB_OUT=$O/$1 sh tb/de25/run_ddr.sh $3 > "$O/$1.log" 2>&1 || return 2
	if grep -q ': FAIL' "$O/$1.log"; then grep -q '^ERROR ' "$O/$1"/*.log && return 1; return 2; fi
	grep -q ': PASS' "$O/$1.log" || return 2
}

# split NAME FILE: the splitter's bench on FILE, the seeds one after another
split() {
	iverilog -g2012 -s ddram_split_tb -o "$O/$1.vvp" tb/de25/ddram_split_tb.sv "$2" > "$O/$1.log" 2>&1 || return 2
	for s in $DDR_TB_SEEDS; do
		vvp -n "$O/$1.vvp" +seed="$s" > "$O/$1.log" 2>&1 < /dev/null || return 2
		[ "$(grep -v '\$finish called' "$O/$1.log" | tail -n 1)" = PASS ] && continue
		grep -q '^FAIL\|^TIMEOUT' "$O/$1.log" && return 1
		return 2
	done
}

# name|bench|arms|file|sed script
cat > "$O/rows" <<'EOF'
axi-busy-in-read|axi|B|sys/de25/ddr_axi4.sv|s/^assign c_waitrequest = c_rst | ~c_open | /&rq_v | /
axi-hz-never|axi|H4|sys/de25/ddr_axi4.sv|s/^\t\t\t\thz\[p\] = 1'b1;/\t\t\t\thz[p] = 1'b0;/
axi-hz-any-page|axi|H4|sys/de25/ddr_axi4.sv|s/ \&\& wq_a\[e \* 27 + 7 +: 20\] == sp_a\[p \* 27 + 7 +: 20\]//
axi-hz-short-end|axi|H4|sys/de25/ddr_axi4.sv|s/{1'b0, sp_a\[gwi\]\[6:0\]} + sp_n\[gwi\];/{1'b0, sp_a[gwi][6:0]} + 8'd1;/
axi-zero-not-for-rresp|axi|ER|sys/de25/ddr_axi4.sv|s/{r_zero | r_bad, /{r_zero, /
axi-zero-not-for-window|axi|D1 R1|sys/de25/ddr_axi4.sv|s/{r_zero | r_bad, /{r_bad, /
axi-zero-not-read|axi|D1 ER|sys/de25/ddr_axi4.sv|s/<= rq\[262\] ? {CW{1'b0}} : rq/<= rq/
axi-lane-keeps-strobes|axi|G|sys/de25/ddr_axi4.sv|s/beat \& (~wmid | ln == GL)/beat \& (ln == GL)/
axi-first-beat-always|axi|G|sys/de25/ddr_axi4.sv|s/beat \& (~wmid | ln == GL)/beat/
axi-empty-beat-writes|axi|D1 S|sys/de25/ddr_axi4.sv|s/(ln == GL \&\& !s_beat) ?/(ln == GL) ?/
split-reset-clears|split|-|sys/de25/de25_ddram_split.sv|s/^wire        gone  = .*/wire        gone  = rst;/
split-burst-stays-open|split|-|sys/de25/de25_ddram_split.sv|s/^wire        fill  = .*/wire        fill  = 1'b0;/
split-burst-ends-late|split|-|sys/de25/de25_ddram_split.sv|s/^wire        wbeat = fill ? ~(m_we \& busy)/& \& ~|still[2:0]/
split-never-clears|split|-|sys/de25/de25_ddram_split.sv|s/^wire        gone  = .*/wire        gone  = 1'b0;/
EOF

n=0 bad=0 seen=" " good=" "
while IFS='|' read -r name bench arms file sedscr; do
	[ $# -eq 0 ] || case " $* " in *" $name "*) ;; *) continue;; esac
	n=$((n + 1))
	k=${bench}_$(echo "$arms" | tr ' ' '_')
	case $seen in *" $k "*) ;; *)
		seen="$seen$k "
		if $bench "sys_$k" "$file" "$arms" < /dev/null; then good="$good$k "
		else
			echo "FAIL $bench $arms on $file as it is ($O/sys_$k.log)"; bad=$((bad + 1))
		fi;;
	esac
	case $good in *" $k "*) ;; *) echo "FAIL $name: not judged, its arms fail on $file as it is"; bad=$((bad + 1)); continue;; esac
	sed -e "$sedscr" "$file" > "$O/$name.sv"
	if cmp -s "$file" "$O/$name.sv"; then echo "FAIL $name: changes nothing"; bad=$((bad + 1)); continue; fi
	rc=0; $bench "m_$name" "$O/$name.sv" "$arms" < /dev/null || rc=$?
	case $rc in
		1) echo "ok   $name: red ($(cat "$O/m_$name.log" "$O/m_$name"/*.log 2>/dev/null | grep -m1 'ERROR\|^FAIL\|^TIMEOUT\|^read '))";;
		0) echo "FAIL $name: stays green"; bad=$((bad + 1));;
		*) echo "FAIL $name: does not compile, or no verdict and no reason ($O/m_$name.log)"; bad=$((bad + 1));;
	esac
done < "$O/rows"
[ $bad -eq 0 ] && [ $n -gt 0 ] && echo "PASS tb/de25/ddr_faults.sh: $n faults" || { echo "FAIL tb/de25/ddr_faults.sh: $bad of $n"; exit 1; }
