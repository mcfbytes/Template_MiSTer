#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# emu's OSD_STATUS (sys/de25/de25_osd_status.sv) on tb/de25/osd_status_tb.sv: equal to sys/osd.v's own bit of the analog osd on
# every clock, the HD menu's case, the select sys_top_de25.sv gives it, and planted faults.
# usage: tb/de25/osd_status.sh   env: DE25_TB_OUT (tb/out/de25), DE25_TB_IMAGE (an image with Icarus Verilog >= 12)
cd "$(dirname "$0")/../.." || exit 2
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/osd_status.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/osd_status.sh
fi
O=${DE25_TB_OUT:-tb/out/de25}/osd_status; mkdir -p "$O"
bad=0; D=sys/de25/de25_osd_status.sv T=sys/de25/sys_top_de25.sv
go() {   # NAME FILE: 0 pass, 1 the bench's FAIL, 3 no verdict
	iverilog -g2012 -DMISTER_DE25=1 -I sys -s osd_status_tb -o "$O/$1.vvp" tb/de25/osd_status_tb.sv "$2" sys/osd.v > "$O/$1.err" 2>&1 \
		|| { grep -v sorry "$O/$1.err" | head -5; return 3; }
	vvp -n "$O/$1.vvp" > "$O/$1.log" 2>&1 || return 3
	if grep -q '^PASS osd_status_tb' "$O/$1.log" && ! grep -q '^FAIL' "$O/$1.log"; then return 0; fi
	grep -q '^FAIL' "$O/$1.log" && return 1
	return 3
}
rc=0; go base $D || rc=$?
if [ $rc = 0 ]; then echo "ok   $(grep '^PASS' "$O/base.log")"; else echo "FAIL base (exit $rc)"; head -5 "$O/base.log" 2>/dev/null; bad=1; fi
wired() {   # FILE: the analog select drives the module, and nothing else drives osd_status
	tr -d ' \t\n' < "$1" | grep -q 'de25_osd_statusosd_state(.clk_sys(clk_sys),.io_osd(io_osd_vga),.io_strobe(io_strobe),.io_din(io_din),.osd_status(osd_status));' &&
		[ "$(grep -cE '^[^/]*(\.osd_status\(osd_status\)|assign +osd_status)' "$1")" = 1 ]
}
if wired $T; then echo "ok   $T: the analog select, one driver"; else echo "FAIL $T: osd_status is not de25_osd_status's on io_osd_vga"; bad=1; fi
fault() {   # NAME SED
	sed "$2" $D > "$O/$1.sv"
	if cmp -s $D "$O/$1.sv"; then echo "FAIL $1 changes nothing"; bad=1; return; fi
	rc=0; go "$1" "$O/$1.sv" || rc=$?
	if [ $rc = 1 ]; then echo "ok   F $1: red ($(grep -m1 '^FAIL' "$O/$1.log"))"; else echo "FAIL F $1: exit $rc, not red"; bad=1; fi
}
fault message    's/ & ~io_din\[3\]//'
fault info_box   's/ & ~io_din\[2\]//'
fault any_word   's/ & ~has_cmd//'
fault stuck_cmd  's/if (~io_osd) has_cmd <= 0;/if (0) has_cmd <= 0;/'
fault any_cmd    "s/if (io_din\[7:4\] == 4'd4) //"
sed 's/\.io_osd(io_osd_vga)/.io_osd(io_osd_hdmi)/' $T > "$O/top_hdmi.sv"
if ! cmp -s $T "$O/top_hdmi.sv" && ! wired "$O/top_hdmi.sv"; then echo "ok   F top_hdmi: red"; else echo "FAIL F top_hdmi: not red"; bad=1; fi
[ $bad = 0 ] && echo "PASS tb/de25/osd_status.sh" || { echo "FAIL tb/de25/osd_status.sh"; exit 1; }
