#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The OCRAM mailbox's fpga2hps path on the DE25 (tb/de25/f2h_ocram_tb.sv): sys/ocram_axi.sv with MISTER_DE25 through
# sys/de25/de25_f2h_ocram.sv onto an ACE5-Lite model of the Agilex 5 OCRAM. Its checks are in the bench's header.
#   run   seeds F2H_TB_SEEDS (default 1 2 3), each must print PASSED
#   F     each mutant below, built into a scratch copy of the one file it changes, must turn seed 1 red
# usage: tb/de25/f2h_ocram.sh [F]
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/f2h
ARM=${1:-run}
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/f2h_ocram.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-e F2H_TB_SEEDS="${F2H_TB_SEEDS:-}" -v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/f2h_ocram.sh "$ARM"
fi
mkdir -p "$O"
DEFS="-DMISTER_OCRAM -DMISTER_DE25"

build() {   # out-name axi-file adapter-file
	iverilog -g2012 -Wimplicit $DEFS -s f2h_ocram_tb -o "$O/$1.vvp" tb/de25/f2h_ocram_tb.sv "$2" "$3" > "$O/$1.err" 2>&1
}

if [ "$ARM" = F ]; then
	# name|file|sed script: a wrong lane for the strobe or the read, a stuck address bit, the base back at 0xFFFF,
	# a secure AxPROT, a burst, an attribute
	bad=0 n=0
	while IFS='|' read -r name file sedscr; do
		case $name in ''|'#'*) continue;; esac
		n=$((n + 1))
		m=$O/mut_$name.sv
		sed -e "$sedscr" "$file" > "$m"
		if cmp -s "$file" "$m"; then echo "FAIL F $name: the mutation does not change $file"; bad=$((bad + 1)); continue; fi
		axi=sys/ocram_axi.sv ad=sys/de25/de25_f2h_ocram.sv
		[ "$file" = "$axi" ] && axi=$m || ad=$m
		if ! build "mut_$name" "$axi" "$ad" < /dev/null; then echo "ok   F $name: does not compile"; continue; fi
		vvp -n "$O/mut_$name.vvp" +seed=1 > "$O/mut_$name.log" 2>&1 < /dev/null || true
		if grep -q '^PASSED' "$O/mut_$name.log"; then echo "FAIL F $name: stays green"; bad=$((bad + 1))
		else echo "ok   F $name: red ($(grep -m1 '^FAIL' "$O/mut_$name.log" || echo no verdict))"; fi
	done <<'EOF'
strobe-lane|sys/de25/de25_f2h_ocram.sv|s/{awaddr\[4:2\], 2'b00}/{1'b0, awaddr[3:2], 2'b00}/
read-lane|sys/de25/de25_f2h_ocram.sv|s/f2h_rdata\[{araddr\[4:2\], 5'd0} +: 32\]/f2h_rdata[{araddr[3:2], 5'd0} +: 32]/
wdata-lane0|sys/de25/de25_f2h_ocram.sv|s/{8{wdata}}/{224'd0, wdata}/
addr-bit|sys/de25/de25_f2h_ocram.sv|s/assign f2h_awaddr        = {6'd0, awaddr};/assign f2h_awaddr        = {6'd0, awaddr[31:6], 1'b0, awaddr[4:0]};/
base-ffff|sys/ocram_axi.sv|s/`define LW_OCRAM_AXI_HI 16'h0000/`define LW_OCRAM_AXI_HI 16'hFFFF/
secure|sys/ocram_axi.sv|s/assign arprot  = {1'b0, 1'b1, 1'b0};/assign arprot  = {1'b0, ns, 1'b0};/
burst|sys/de25/de25_f2h_ocram.sv|s/assign f2h_arlen         = 8'd0;/assign f2h_arlen         = 8'd1;/
domain|sys/de25/de25_f2h_ocram.sv|s/assign f2h_ardomain      = DOMAIN;/assign f2h_ardomain      = 2'b01;/
EOF
	[ $bad -eq 0 ] && echo "PASS tb/de25/f2h_ocram.sh F: $n mutants, every one red" || { echo "FAIL tb/de25/f2h_ocram.sh F: $bad of $n"; exit 1; }
	exit 0
fi

build f2h sys/ocram_axi.sv sys/de25/de25_f2h_ocram.sv || { echo "FAIL f2h_ocram: compile ($O/f2h.err)"; cat "$O/f2h.err"; exit 1; }
if grep -q 'implicit definition' "$O/f2h.err"; then echo "FAIL f2h_ocram: an implicit net"; cat "$O/f2h.err"; exit 1; fi
fail=0
for s in ${F2H_TB_SEEDS:-1 2 3}; do
	vvp -n "$O/f2h.vvp" +seed="$s" > "$O/f2h.$s.log" 2>&1 || true
	if grep -q '^PASSED' "$O/f2h.$s.log" && ! grep -q '^FAIL' "$O/f2h.$s.log"; then
		echo "PASS f2h_ocram seed $s: $(grep '^f2h_ocram_tb:' "$O/f2h.$s.log"); $(grep '^PASSED' "$O/f2h.$s.log")"
	else
		echo "FAIL f2h_ocram seed $s ($O/f2h.$s.log)"; grep -E '^FAIL|^   ' "$O/f2h.$s.log" | head -20; fail=1
	fi
done
[ $fail -eq 0 ] && echo "PASS tb/de25/f2h_ocram.sh" || { echo "FAIL tb/de25/f2h_ocram.sh"; exit 1; }
