#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The fabric-side LPDDR4's shell path and the DDRAM/DDRAM2 splitter (docs/DE25.md, "A second DDR port").
#   S     tb/de25/lp4b_tb.sv: de25_lp4b on a stand-in EMIF with de25_h2f_ram and de25_vbuf_route, three masters and
#         one model; variants LP4B_TB_VARS (default 0 to 10), then the run whose calibration never comes
#   D     tb/de25/ddram_split_tb.sv: de25_ddram_split, seeds LP4B_TB_SEEDS (default 1 2 3)
#   F     each mutant below, built into a scratch copy of the one file it changes, must not stay green
#   G     the parameter guards, compile only: each bad row fails naming its guard, each legal neighbour compiles
#   L     S again with MISTER_DE25_DDRAM2_LL: ddr_ll as the core's port, joined to ddr_axi4's two
# usage: tb/de25/lp4b.sh [S|L|D|F|G ...]   (default: S D)
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/lp4b
ARMS=${*:-S D}
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/lp4b.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	# an output directory outside the repository is mounted as itself (as tb/de25/run.sh does)
	mkdir -p "$O"; OA=$(cd "${DE25_TB_OUT:-tb/out/de25}" && pwd)
	case $OA in "$PWD"|"$PWD"/*) V="";; *) V="-v $OA:$OA";; esac
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-e LP4B_TB_VARS="${LP4B_TB_VARS:-}" -e LP4B_TB_SEEDS="${LP4B_TB_SEEDS:-}" $V -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/lp4b.sh $ARMS
fi
mkdir -p "$O"

# shell OUT LP4B-FILE [iverilog options]: the shell bench with one de25_lp4b.sv
shell() {
	out=$1 f=$2; shift 2
	iverilog -g2012 -DDE25_TB_RS0 -DMISTER_LW "$@" -s lp4b_tb -o "$O/$out.vvp" tb/de25/lp4b_tb.sv \
		tb/de25/lp4b_emif_stub.sv "$f" sys/de25/de25_vbuf_route.sv sys/de25/de25_h2f_ram.sv sys/de25/ddr_axi4.sv \
		sys/de25/ddr_ll.sv sys/de25/de25_axi_join.sv sys/de25/de25_rst_sync.sv sys/lw_cdc.sv > "$O/$out.err" 2>&1
}
# split OUT SPLIT-FILE
split() {
	iverilog -g2012 -s ddram_split_tb -o "$O/$1.vvp" tb/de25/ddram_split_tb.sv "$2" > "$O/$1.err" 2>&1
}
# green LOG: the verdict line is PASS (the last line but for vvp's own "$finish called" notice) and nothing failed
green() { [ "$(grep -v '\$finish called' "$1" | tail -n 1)" = PASS ] && ! grep -q '^FAIL\|VIOLATION\|MISMATCH\|^TIMEOUT' "$1"; }

bad=0
for arm in $ARMS; do
	case $arm in
	S)
		shell s sys/de25/de25_lp4b.sv || { echo "FAIL S: compile ($O/s.err)"; cat "$O/s.err"; exit 1; }
		for v in ${LP4B_TB_VARS:-0 1 2 3 4 5 6 7 8 9 10}; do
			vvp -n "$O/s.vvp" +var="$v" > "$O/s.$v.log" 2>&1 < /dev/null || true
			if green "$O/s.$v.log"; then echo "ok   S variant $v"; else echo "FAIL S variant $v ($O/s.$v.log)"; bad=$((bad + 1)); fi
		done
		shell sf sys/de25/de25_lp4b.sv -Plp4b_tb.TMO=18 -Plp4b_tb.CAL=2000000 || { echo "FAIL S: compile ($O/sf.err)"; exit 1; }
		vvp -n "$O/sf.vvp" > "$O/sf.log" 2>&1 < /dev/null || true
		if green "$O/sf.log" && grep -q '^F never calibrated: fail 1 ready 0' "$O/sf.log"; then echo "ok   S never calibrated"
		else echo "FAIL S never calibrated ($O/sf.log)"; bad=$((bad + 1)); fi
		;;
	L)
		shell l sys/de25/de25_lp4b.sv -DMISTER_DE25_DDRAM2_LL -DMISTER_DE25_DDRAM2_AP -DMISTER_DE25_DDRAM2_CPU -DMISTER_DE25_DDRAM2_FB ||
			{ echo "FAIL L: compile ($O/l.err)"; cat "$O/l.err"; exit 1; }
		for v in ${LP4B_TB_VARS:-0 1 2 3 4 5 6 7 8 9 10}; do
			vvp -n "$O/l.vvp" +var="$v" > "$O/l.$v.log" 2>&1 < /dev/null || true
			if green "$O/l.$v.log"; then echo "ok   L variant $v"; else echo "FAIL L variant $v ($O/l.$v.log)"; bad=$((bad + 1)); fi
		done
		;;
	D)
		split d sys/de25/de25_ddram_split.sv || { echo "FAIL D: compile ($O/d.err)"; cat "$O/d.err"; exit 1; }
		for s in ${LP4B_TB_SEEDS:-1 2 3}; do
			vvp -n "$O/d.vvp" +seed="$s" > "$O/d.$s.log" 2>&1 < /dev/null || true
			if green "$O/d.$s.log"; then echo "ok   D seed $s: $(grep -m1 '^ops' "$O/d.$s.log")"
			else echo "FAIL D seed $s ($O/d.$s.log)"; bad=$((bad + 1)); fi
		done
		;;
	F)
		# name|bench|file|sed script: reads let through while the other side owes words; a write burst that follows
		# its beats' addresses; a warm reboot that resets the memory's master without the drain
		n=0
		while IFS='|' read -r name bench file sedscr; do
			case $name in ''|'#'*) continue;; esac
			n=$((n + 1))
			m=$O/mut_$name.sv
			sed -e "$sedscr" "$file" > "$m"
			if cmp -s "$file" "$m"; then echo "FAIL F $name: the mutation does not change $file"; bad=$((bad + 1)); continue; fi
			if ! $bench "mut_$name" "$m" < /dev/null; then echo "ok   F $name: does not compile"; continue; fi
			vvp -n "$O/mut_$name.vvp" > "$O/mut_$name.log" 2>&1 < /dev/null || true
			if green "$O/mut_$name.log"; then echo "FAIL F $name: stays green"; bad=$((bad + 1))
			else echo "ok   F $name: red ($(grep -m1 '^FAIL\|VIOLATION\|MISMATCH\|^TIMEOUT\|^read ' "$O/mut_$name.log" || echo no verdict))"; fi
		done <<'EOF'
no-hold|split|sys/de25/de25_ddram_split.sv|s/^wire        hold  = .*/wire        hold  = 1'b0;/
burst-follows-address|split|sys/de25/de25_ddram_split.sv|s/^wire        side  = .*/wire        side  = ~in_a;/
no-drain|shell|sys/de25/de25_lp4b.sv|s/bs <= B_DRAIN; run_b <= 1'b0;/bs <= B_HOLD; rst_b <= 1'b1; run_b <= 1'b0;/
EOF
		echo "F: $n mutants"
		;;
	G)
		# name|module|parameters|want: one instance in a wrapper; want is ok, or the guard a bad row must name
		n=0
		while IFS='|' read -r name mod par want; do
			case $name in ''|'#'*) continue;; esac
			n=$((n + 1))
			printf '`timescale 1ns/1ps\nmodule g_top;\n%s #(%s) u ();\nendmodule\n' "$mod" "$par" > "$O/g_$name.sv"
			if iverilog -g2012 -DDE25_TB_RS0 -DMISTER_LW -s g_top -o "$O/g_$name.vvp" "$O/g_$name.sv" \
				tb/de25/lp4b_emif_stub.sv sys/de25/de25_lp4b.sv sys/de25/ddr_axi4.sv sys/de25/de25_rst_sync.sv \
				sys/lw_cdc.sv > "$O/g_$name.err" 2>&1; then got=ok; else got=bad; fi
			if [ "$want" = ok ]; then guard=; else guard=$want; want=bad; fi
			if [ "$got" != "$want" ]; then echo "FAIL G $name: $got, expected $want ($O/g_$name.err)"; bad=$((bad + 1))
			elif [ -n "$guard" ] && ! grep -q "$guard" "$O/g_$name.err"; then
				echo "FAIL G $name: fails, but not on $guard ($O/g_$name.err)"; bad=$((bad + 1))
			else echo "ok   G $name: $got"; fi
		done <<'EOF'
lp4b-tmo30|de25_lp4b|.TMO(30)|de25_lp4b_bad_parameters
lp4b-tmo29|de25_lp4b|.TMO(29)|ok
lp4b-tmo15|de25_lp4b|.TMO(15)|de25_lp4b_bad_parameters
lp4b-tmo16|de25_lp4b|.TMO(16)|ok
lp4b-rty7|de25_lp4b|.RTY(7)|de25_lp4b_bad_parameters
lp4b-rty27|de25_lp4b|.RTY(27)|de25_lp4b_bad_parameters
lp4b-rty26|de25_lp4b|.RTY(26)|ok
lp4b-drn4|de25_lp4b|.DRN(4)|de25_lp4b_bad_parameters
lp4b-drn5|de25_lp4b|.DRN(5)|ok
lp4b-drn31|de25_lp4b|.DRN(31)|de25_lp4b_bad_parameters
lp4b-drn30|de25_lp4b|.DRN(30)|ok
axi4-ofs-wraps|ddr_axi4|.DDR_LO(32'h0), .DDR_HI(32'h8000_0000), .DDR_OFS(32'hC000_0000)|ddr_axi4_bad_geometry
axi4-ofs-ends-at-4g|ddr_axi4|.DDR_LO(32'h0), .DDR_HI(32'h4000_0000), .DDR_OFS(32'hC000_0000)|ok
EOF
		echo "G: $n rows"
		;;
	*) echo "tb/de25/lp4b.sh: no arm $arm" >&2; exit 2;;
	esac
done
[ $bad -eq 0 ] && echo "PASS tb/de25/lp4b.sh ($ARMS)" || { echo "FAIL tb/de25/lp4b.sh: $bad"; exit 1; }
