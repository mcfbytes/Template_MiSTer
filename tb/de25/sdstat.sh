#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# UIO_SET_SDSTAT with more than seven block slots (sys/hps_io.sv, docs/DE25.md, site U), on tb/de25/sdstat_tb.sv: the
# DE25's text, then planted faults, the first of them the DE10's line, which mounts slot 0 beside slot 7 and for slot 8.
# usage: tb/de25/sdstat.sh   env: DE25_TB_OUT (tb/out/de25), DE25_TB_IMAGE (an image with Icarus Verilog >= 12)
set -eu
cd "$(dirname "$0")/../.."
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/sdstat.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/sdstat.sh
fi
O=${DE25_TB_OUT:-tb/out/de25}/sdstat; mkdir -p "$O"
bad=0
go() {   # NAME HPS_IO: 0 pass, 1 the bench's FAIL, 3 no verdict
	iverilog -g2012 -DMISTER_DE25=1 -DMISTER_LW=1 -DMISTER_LW_PAD=1 -I sys -s sdstat_tb -o "$O/$1.vvp" tb/de25/sdstat_tb.sv "$2" \
		> "$O/$1.err" 2>&1 || { grep -v sorry "$O/$1.err" | head -5; return 3; }
	vvp -n "$O/$1.vvp" > "$O/$1.log" 2>&1 || return 3
	if grep -q '^PASS sdstat_tb' "$O/$1.log" && ! grep -q '^FAIL' "$O/$1.log"; then return 0; fi
	grep -q '^FAIL' "$O/$1.log" && return 1
	return 3
}
H=sys/hps_io.sv
rc=0; go base $H || rc=$?
if [ $rc = 0 ]; then echo "ok   $(grep '^PASS' "$O/base.log")"; else echo "FAIL base (exit $rc)"; head -5 "$O/base.log" 2>/dev/null; bad=1; fi
fault() {   # NAME SED
	sed "$2" $H > "$O/$1.sv"
	if cmp -s $H "$O/$1.sv"; then echo "FAIL $1 changes nothing"; bad=1; return; fi
	rc=0; go "$1" "$O/$1.sv" || rc=$?
	if [ $rc = 1 ]; then echo "ok   F $1: red ($(grep -m1 '^FAIL' "$O/$1.log"))"; else echo "FAIL F $1: exit $rc, not red"; bad=1; fi
}
fault de10_text      's/if (VD >= 7) begin/if (0) begin/'
fault slot7_in_8bit  "s/else if (io_din\[7\]) img_mounted <= 8'h80;//"
fault slot8_is_0     "s/img_mounted <= (VD >= 8) ? 9'h100 : 1'b1;/img_mounted <= 1'b1;/"
fault wide_shift     "s/img_mounted <= {io_din\[15:8\], 7'd0};/img_mounted <= {io_din[15:8], 8'd0};/"
[ $bad = 0 ] && echo "PASS tb/de25/sdstat.sh" || { echo "FAIL tb/de25/sdstat.sh"; exit 1; }
