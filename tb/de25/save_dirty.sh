#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# SAVE_STAT, "the core's save memory has changed" (sys/de25/de25_save_dirty.sv), on tb/de25/save_dirty_tb.sv.
#   tb/de25/save_dirty.sh [P] [U] [M] [E] [F]      (default: all)
#   P  a prepared core: clk_sys 1.8 to 133 MHz on a 50 and 100 MHz bridge clock, the crossing cells' delay models, 3 seeds
#   U  a core that leaves save_idle open: never known, never "unchanged"
#   M  the save memory on a clock of its own, through de25_save_wr
#   E  elaboration: verilator -Wall silent on the file's modules (hps_io's use of them: tb/de25/top.sh)
#   F  planted faults: each must turn its run red
# env: SD_HS, the clk_sys half periods of P, U and M, ps; DE25_TB_OUT (tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12 and verilator when the host lacks them
set -u
cd "$(dirname "$0")/../.." || exit 2
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/save_dirty.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm --cpus 1 --memory 6g -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT -e SD_HS -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/save_dirty.sh "$@"
fi
O=${DE25_TB_OUT:-tb/out/de25}/save_dirty
rm -rf "$O"; mkdir -p "$O"
bad=0
no() { echo "FAIL $*"; bad=$((bad + 1)); }
# hps_io's port list uses names declared below it, which Icarus 13 and later refuse unless told
printf 'module probe; endmodule\n' > "$O/probe.v"; RELAX=
iverilog -g2012 -gno-strict-declaration -Wno-declaration-after-use -t null "$O/probe.v" >/dev/null 2>&1 &&
	RELAX="-gno-strict-declaration -Wno-declaration-after-use"
build() {   # OUT FLAGS SAVE_DIRTY.SV HPS_IO.SV
	# shellcheck disable=SC2086
	iverilog -g2012 $RELAX -DMISTER_DE25 -DMISTER_LW -DLW_TB_CDC $2 -I sys -I sys/de25 -s save_dirty_tb -o "$O/$1.vvp" \
		tb/de25/save_dirty_tb.sv "$3" "$4" sys/de25/lw_gp.sv sys/lw_cdc.sv > "$O/$1.err" 2>&1
}
go() {      # BUILD LOG PLUSARGS...: 0 when it printed PASS and no FAIL
	gb=$1 gl=$2; shift 2
	vvp -n "$O/$gb.vvp" "$@" > "$O/$gl.log" 2>&1
	grep -q '^PASS' "$O/$gl.log" && ! grep -q '^FAIL' "$O/$gl.log"
}
D=sys/de25/de25_save_dirty.sv H=sys/hps_io.sv
sweep() {   # ARM FLAGS HM...
	a=$1; build "$a" "$2" $D $H || { no "$a: compile: $(grep -m1 -i error "$O/$a.err")"; return; }
	shift 2
	for hs in ${SD_HS:-277777 23280 10000 7813 5000 3750}; do for hb in 10000 5000; do for hm in "$@"; do for s in 1 2 3; do
		ops=1500; [ $hs = 277777 ] && ops=150
		l="$a.$hs.$hb.$hm.$s"
		if go "$a" "$l" "+hs=$hs" "+hb=$hb" "+hm=$hm" "+lw_seed=$s" +ops=$ops; then echo "ok   $l: $(grep '^save_dirty_tb' "$O/$l.log")"
		else no "$l: $(grep -m1 '^FAIL' "$O/$l.log")"; fi
	done; done; done; done
}
arm_P() { sweep P "" 5000; }
arm_U() { sweep U -DSD_UNPREP 5000; }
arm_M() { sweep M -DSD_MEM2 100003 3750; }
arm_E() {
	command -v verilator >/dev/null || { echo "tb/de25/save_dirty.sh: arm E: no verilator" >&2; exit 2; }
	for t in de25_save_dirty de25_save_wr; do
		if verilator --lint-only --quiet-stats -Wall -Wno-DECLFILENAME -Wno-PROCASSINIT -DMISTER_LW -Isys -Isys/de25 --top-module $t sys/lw_cdc.sv $D > "$O/E_$t.log" 2>&1 &&
			[ ! -s "$O/E_$t.log" ]; then echo "ok   E $t"; else no "E $t: $(head -3 "$O/E_$t.log")"; fi
	done
}
arm_F() {
	while IFS='|' read -r n fl f s; do
		sed -e "$s" "$f" > "$O/F_$n.sv"
		if cmp -s "$f" "$O/F_$n.sv"; then no "F $n: the fault did not change $f"; continue; fi
		d=$D h=$H; if [ "$f" = "$D" ]; then d=$O/F_$n.sv; else h=$O/F_$n.sv; fi
		build "F_$n" "$fl" "$d" "$h" || { no "F $n: compile: $(grep -m1 -i error "$O/F_$n.err")"; continue; }
		red=
		for p in "10000 10000" "23280 5000" "3750 10000"; do
			go "F_$n" "F_$n" "+hs=${p% *}" "+hb=${p#* }" +hm=2500 +lw_seed=1 || { red=$(grep -m1 '^FAIL' "$O/F_$n.log"); break; }
		done
		if [ -n "$red" ]; then echo "ok   F $n: red ($red)"; else no "F $n: stays green"; fi
	done <<EOT
missed_write_in_crossing||$D|s/^\t\telse         pend <= 1'b1;/\t\telse if (~req_lwx \& ~ack_s) pend <= 1'b1;/
two_phase||$D|s/^wire go = pend & ~req_lwx & ~ack_s;/wire go = pend \& ~req_lwx;/
write_in_fetch_dropped||$D|s/^\tif (rst | ev) changed <= 1'b1;/\tif (rst | (ev \& ~|hold)) changed <= 1'b1;/;s/^reg changed .*/&\nreg [6:0] hold = 0; always @(posedge clk) hold <= clr ? 7'd127 : hold - {6'd0, |hold};/
clear_acts_late||$D|s/^\telse if (clr) changed/\telse if (late[30]) changed/;s/^reg changed .*/&\nreg [30:0] late = 0; always @(posedge clk) late <= {late[29:0], clr};/
reset_reads_clean||$D|s/^\tif (rst | ev) changed <= 1'b1;/\tif (rst) changed <= 1'b0; else if (ev) changed <= 1'b1;/;s/^\t\tpend    <= 1'b1;/\t\tpend    <= 1'b0;/
stuck_changed||$D|s/^\telse if (clr) changed/\telse if (clr \& rst) changed/
stuck_clean||$D|s/^assign stat = .*/assign stat = {known, ~known};/
clear_ignores_bit||$D|s/^\telse if (clr) changed <= 1'b0;/\telse changed <= 1'b0;/
core_reset_hides_writes||$H|s/^assign HPS_BUS\[383\] = save_idle/assign HPS_BUS[383] = (save_idle | status[0])/
mount_not_seen||$H|s/^assign HPS_BUS\[383\] = save_idle.*/assign HPS_BUS[383] = save_idle;/
known_after_reboot||$D|s/^\tif (rst_sys)    seen_lwx <= 1'b0;/\tif (1'b0) seen_lwx <= 1'b0;/
open_input_reads_idle|-DSD_UNPREP|$H|s/^assign HPS_BUS\[383\] = save_idle/assign HPS_BUS[383] = (save_idle !== 1'b0)/
unknown_reads_unchanged|-DSD_UNPREP|$D|s/^assign stat = .*/assign stat = {known, changed};/;s/^\telse if (clr) changed/\telse if (clr | ~known) changed/
other_clock_sampled|-DSD_MEM2|$D|s/^assign save_idle = ~ev;/reg q = 0; always @(posedge clk_sys) q <= wr; assign save_idle = ~q;/
EOT
}
for a in ${*:-P U M E F}; do
	case $a in P|U|M|E|F) "arm_$a";; *) echo "tb/de25/save_dirty.sh: no arm $a" >&2; exit 2;; esac
done
if [ $bad -eq 0 ]; then echo "PASS tb/de25/save_dirty.sh (${*:-P U M E F})"; else echo "FAIL tb/de25/save_dirty.sh: $bad"; exit 1; fi
