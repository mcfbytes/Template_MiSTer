#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25 probes' benches (docs/DE25-PROBES.md), one PASS/FAIL line per case. Run from the repository root.
#   tb/probe/run.sh [ARMS]    ARMS: R U S F T (default: all)
#   R  probe/mkrev.sh --check: the revisions and de25/core_mhz.<rev> are what the script writes from Template_DE25.qsf
#   U  de25_clksel4 over four phases (no cut pulse, the output the selected input; the IP's generated Verilog when
#      ipgen has written de25/ip/de25_clksel4/, else tb/probe/de25_clksel4_tb.sv; the line says which) and
#      probe_io's control word and publication (a wrong key, one go per seq, an argument store inside SETTLE)
#   S  sdram_tester against two sdram_model chips: clean (BL8 CL3, then LFSR twice), CL2 BL1, BL4, capture a cycle
#      early and late; then the model's faults, each of which must read as errors: a stuck DQ bit, an aliased column
#      bit, a chip slower than the tester's tRCD
#   F  f2s_engine on ram1 of the real sys/de25/ddr_axi4.sv (the shell's parameters) against an AXI slave: read
#      latency at burst 1 and 8, write and read throughput, read-after-write, random addresses over the 16 MiB, the
#      window clamp, a vbuf client raising the latency; and a slave that corrupts reads, which must read as mismatches
#   T  each probe inside de25_top (without the video macro) against hps_subsys_bfm, driven over the LW bridge as the
#      host tool does: PROBE 1 with two sdram_model chips on the pins (RUN, a capture fault, SELECT, SWEEP with its
#      window edge, no cut SDRAM_CLK pulse), PROBE 2
#      against the shell's DDRAM stand-in, then PROBE 2 as built (video, OCRAM, DIAG) through ddr_axi4 to the bench's
#      F2SDRAM slave with every probe address checked at the port (needs tb/de25/top.sh's generated video files)
# Icarus 12 or later; without it here, the run moves into $PROBE_TB_IMAGE (default de25-tb-iv:local).
set -u
ulimit -c 0 2>/dev/null
cd "$(dirname "$0")/../.."
if [ -z "${PROBE_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	probe/mkrev.sh --check > /dev/null || { echo "FAIL R: probe/mkrev.sh --check"; probe/mkrev.sh --check; exit 1; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e PROBE_TB_INNER=1 -v "$PWD:/w" -w /w "${PROBE_TB_IMAGE:-de25-tb-iv:local}" \
		sh tb/probe/run.sh "$@"
fi
O=tb/out/probe
mkdir -p "$O"
ARMS=${*:-R U S F T}
# the clock control IP's model: its own generated Verilog (de25/ip is gitignored, ipgen writes it), else the stand-in
CSEL=$(find de25/ip/de25_clksel4 -path '*synth*' -name '*.v' 2>/dev/null | sort | tr '\n' ' ')
if [ -n "$CSEL" ]; then CSEL="$CSEL tb/probe/global_stub.v"; CSEL_IS="the IP's generated Verilog"
else CSEL=tb/probe/de25_clksel4_tb.sv; CSEL_IS="the stand-in tb/probe/de25_clksel4_tb.sv"; fi
fails=0
verdict() {   # log, pattern of the PASS line
	if grep -q "$2: PASS" "$1"; then grep "$2: PASS" "$1"
	else echo "$(grep -h "$2" "$1" | tail -1) ${1}"; grep 'check failed\|^FAIL' "$1" | head -5; fails=$((fails + 1)); fi
}
build() {   # out, files...
	o=$1; shift
	iverilog -g2012 -Wimplicit -o "$o" "$@" > "$o.err" 2>&1 && ! grep -q 'implicit definition' "$o.err" ||
		{ echo "FAIL build $o"; tail -20 "$o.err"; fails=$((fails + 1)); return 1; }
}
for arm in $ARMS; do case $arm in
R)
	if command -v python3 > /dev/null; then
		if probe/mkrev.sh --check; then echo "PROBE R: PASS"; else echo "PROBE R: FAIL"; fails=$((fails + 1)); fi
	else echo "PROBE R: checked outside the image (no python3 here)"; fi;;
U)
	build "$O/u.vvp" -DMISTER_LW -DLW_TB_CDC sys/lw_cdc.sv $CSEL probe/common/probe_io.sv \
		tb/probe/units_tb.sv || continue
	echo "PROBE UNIT clksel: de25_clksel4 is $CSEL_IS"
	for c in clksel io; do vvp -n "$O/u.vvp" +case=$c > "$O/u_$c.log" 2>&1; verdict "$O/u_$c.log" "PROBE UNIT $c"; done;;
S)
	F="tb/probe/timescale.vh probe/sdram/sdram_tester.sv tb/probe/sdram_model.sv tb/probe/sdram_tb.sv"
	build "$O/s.vvp" $F || continue
	for c in clean cl2bl1 bl4 capture; do vvp -n "$O/s.vvp" +case=$c > "$O/s_$c.log" 2>&1; verdict "$O/s_$c.log" "PROBE SD $c"; done
	build "$O/s_stuck.vvp" -DSTUCK_MASK=32 $F && { vvp -n "$O/s_stuck.vvp" +case=stuck > "$O/s_stuck.log" 2>&1; verdict "$O/s_stuck.log" "PROBE SD stuck"; }
	build "$O/s_alias.vvp" -DALIAS_COL=3 $F && { vvp -n "$O/s_alias.vvp" +case=alias > "$O/s_alias.log" 2>&1; verdict "$O/s_alias.log" "PROBE SD alias"; }
	build "$O/s_trcd.vvp" -DTRCD_NS=25.0 $F && { vvp -n "$O/s_trcd.vvp" +case=trcd > "$O/s_trcd.log" 2>&1; verdict "$O/s_trcd.log" "PROBE SD trcd"; };;
F)
	build "$O/f.vvp" -DMISTER_LW -DLW_TB_CDC sys/lw_cdc.sv sys/de25/ddr_axi4.sv probe/f2s/f2s_engine.sv tb/probe/f2s_tb.sv || continue
	for c in rdlat1 rdlat8 wrtp rdtp raw random vbuf; do vvp -n "$O/f.vvp" +case=$c > "$O/f_$c.log" 2>&1; verdict "$O/f_$c.log" "PROBE F2S $c"; done
	vvp -n "$O/f.vvp" +case=raw_bad +corrupt > "$O/f_raw_bad.log" 2>&1; verdict "$O/f_raw_bad.log" "PROBE F2S raw_bad";;
T)
	# the shell's stand-ins less their de25_pll_core (top_probe_tb.sv has the probes' one)
	awk '/^module de25_pll_core/ { skip = 1 } !skip { print } skip && /^endmodule/ { skip = 0 }' tb/de25/de25_stubs.sv > "$O/stubs.sv"
	[ "$(grep -c '^module de25_pll_core' "$O/stubs.sv")" = 0 ] && [ "$(grep -c '^module de25_pll_core' tb/de25/de25_stubs.sv)" = 1 ] ||
		{ echo "FAIL T: the stand-ins' de25_pll_core"; fails=$((fails + 1)); continue; }
	printf '`define BUILD_DATE "000000"' > "$O/build_id.v"
	SH="tb/de25/hps_subsys_bfm.sv $O/stubs.sv de25/de25_top.sv sys/de25/sys_top_de25.sv sys/de25/de25_rst_sync.sv
	 sys/de25/de25_fb_regs.sv sys/de25/hps_lw_bridge_a5.sv sys/de25/axi4_answer_all.sv sys/de25/lw_gp.sv sys/lw_cdc.sv
	 sys/lw_sys_window.sv sys/lw_pad.sv sys/lw_evt.sv sys/lw_sector.sv sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv
	 sys/hps_io.sv sys/de25/de25_sdram_clk.sv probe/common/probe_io.sv probe/common/probe_hex.sv"
	TXPS=$(sed -n 's/^PIX_TX_PS=\([0-9][0-9]*\)$/\1/p' de25/ip/make-ip.sh)
	D="-DMISTER_DE25=1 -DMISTER_LW=1 -DMISTER_LW_PAD=1 -DMISTER_LW_EVT=1 -DDE25_PIX_TX_PS=$TXPS"
	build "$O/t_sdram.vvp" $D -DPROBE_SDRAM -DPROBE_SIM -DPROBE_SDRAM_MHZ=50 -DPROBE_SDRAM_TAG=5000 \
		-I . -I "$O" -I sys/de25 -I sys -s top_probe_tb $SH probe/sdram/sdram_tester.sv $CSEL \
		probe/sdram/probe_sdram_pll.sv probe/sdram/probe_sdram.sv tb/probe/sdram_model.sv tb/probe/top_probe_tb.sv &&
		{ vvp -n "$O/t_sdram.vvp" > "$O/t_sdram.log" 2>&1; verdict "$O/t_sdram.log" "PROBE TOP sdram"; }
	build "$O/t_f2s.vvp" $D -DPROBE_F2S -I . -I "$O" -I sys/de25 -I sys -s top_probe_tb $SH probe/f2s/f2s_engine.sv \
		probe/f2s/probe_f2s_pll.sv probe/f2s/probe_f2s.sv tb/probe/top_probe_tb.sv &&
		{ vvp -n "$O/t_f2s.vvp" > "$O/t_f2s.log" 2>&1; verdict "$O/t_f2s.log" "PROBE TOP f2s"; }
	# PROBE 2 as its revision builds it (the video macro, the OCRAM floor and DIAG): the real ram1 path through
	# ddr_axi4 to hps_subsys_bfm's F2SDRAM slave, every probe address checked at the port. It needs tb/de25/top.sh's
	# generated video files (GHDL's ascal netlist); without them it is DID NOT RUN, not a failure.
	G=tb/out/de25
	if [ -f "$G/ascal_nl.v" ] && [ -f "$G/ascal_wrap.sv" ] && [ -f "$G/osd_tb.v" ] && [ -f "$G/ddr_svc_tb.sv" ]; then
		V="sys/de25/de25_fb_scan.sv sys/de25/de25_hdmi_out.sv sys/de25/ddr_axi4.sv sys/scanlines.v sys/shadowmask.sv
		 $G/osd_tb.v sys/math.sv $G/ddr_svc_tb.sv tb/de25/audio_out_stub.sv $G/ascal_wrap.sv $G/ascal_nl.v
		 sys/de25/de25_f2h_ocram.sv sys/hps_ocram_master.sv sys/ocram_axi.sv sys/ocram_arb.sv sys/ocram_evt_wr.sv
		 sys/hps_ocram_rx.sv sys/ocram_xing.sv sys/ocram_ring_rd.sv sys/ocram_bind.sv sys/ocram_mnt_wr.sv
		 sys/ocram_osd_wr.sv sys/ocram_blk_req.sv"
		build "$O/t_f2sv.vvp" $D -DMISTER_DE25_VIDEO=1 -DMISTER_OCRAM=1 -DMISTER_OCRAM_DIAG=1 -DPROBE_F2S -I . -I "$O" \
			-I sys/de25 -I sys -s top_probe_tb $SH $V probe/f2s/f2s_engine.sv probe/f2s/probe_f2s_pll.sv \
			probe/f2s/probe_f2s.sv tb/probe/top_probe_tb.sv &&
			{ vvp -n "$O/t_f2sv.vvp" > "$O/t_f2sv.log" 2>&1; verdict "$O/t_f2sv.log" "PROBE TOP f2s"; }
	else echo "PROBE TOP f2s (video): DID NOT RUN (no $G/ascal_nl.v and its siblings: run tb/de25/top.sh first)"; fi;;
*) echo "tb/probe/run.sh: unknown arm $arm" >&2; exit 2;;
esac; done
[ "$fails" = 0 ] && echo "tb/probe/run.sh: PASS ($ARMS)" || { echo "tb/probe/run.sh: FAIL ($fails)"; exit 1; }
