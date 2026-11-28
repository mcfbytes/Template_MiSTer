// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  top_tb.sv -- the DE25-Nano top level against a bench HPS (tb/de25/top.sh)
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`timescale 1ns/1ps
`default_nettype none

// de25_top with the Template's emu, against hps_subsys_bfm.sv (an AXI4 master on the LW bridge) and the IP stand-ins
// of de25_stubs.sv. With DE25_TB_XSTART the shell's own registers start at X: after each domain's reset every one
// of them must have left X (the reset, not the initial value, sets them). Then the bench host does what a host
// does, in the two-stage order of CORRECTIONS-r2 C9 and C10:
//   1  probe: SHELL_MAGIC, SHELL_GEN and PAIR_MAGIC; GPI in the ID view (GPO[31] = 0) reads the core magic
//   2  measure: TICKS read twice a known time apart counts one per bridge cycle (the bench's V16 frequency)
//   3  before the release: clk_sys, CLK_50M and the window's clock have had no edge; a window read is 0xDEADBEEF
//      and a window store is dropped; FABRIC_CTRL and SHELL_STAT.released read 0
//   4  RELEASE: a store of 1 to FABRIC_CTRL, then SHELL_STAT.released; a store of 0 leaves it set
//   5  GPO = {1, 0, ...}: the I/O view, and the reset latch's release (GPO[31:30] 00 -> 10); STATUS bit 1
//   6  GPI bits 25 (the firewall is present), 24 (its write machine idle), 19:18 (io_ver 1), 31 (0)
//   7  the stock four-phase handshake (data, strobe up, ack up, strobe down, ack down, reply) on the UIO select:
//      command 0x14, then one word per byte, the whole CONF_STR, compared with the Template's; PAIR_STAT shows no
//      overflow (the acked discipline never fills the queue)
//   8  the LW host enable: ENABLE quiet (the store of step 3 was dropped), the key stored, ENABLE.en and GPI bit 22
//   9  the directory: MAGIC, VERSION, LAYOUT, COUNT = 2, WIN_BASE, WIN_SIZE; entry 0 PAD, entry 1 EVT
//  10  the core leaves reset INIT_HOLD window cycles after the release
//  11  a warm reboot (h2f_reset pulsed): the shell answers after it; FABRIC_CTRL and SHELL_STAT.released read 0; the
//      stage-2 clocks keep toggling; every stage-2 reset and the core's reset are asserted; a window read is
//      0xDEADBEEF; a second RELEASE brings the link back (steps 5 and 7 again: CONF_STR readable)
// Every LW access must be answered within the BFM's bound (no access waits on the core's clock).
// Parameters: BR_HALF_PS (the bridge clock CLOCK1_50: 10000 = 50 MHz, 5000 = 100 MHz).

module top_tb;

parameter integer BR_HALF_PS = 10000;
localparam [20:0] INIT_HOLD = 21'd2000;

reg CLOCK1_50 = 1'b0;
always #(BR_HALF_PS / 1000.0) CLOCK1_50 = ~CLOCK1_50;

// stage 2's clocks: edges counted from time 0 (an edge out of X counts)
integer e_sys = 0, e_50 = 0, e_lw = 0;
always @(posedge dut.sys_top.clk_sys) e_sys = e_sys + 1;
always @(posedge dut.clk50)           e_50  = e_50 + 1;
always @(posedge dut.clk_lw)          e_lw  = e_lw + 1;

reg  [1:0] KEY = 2'b11;
reg  [3:0] SW  = 4'd0;
wire [7:0] LED;

de25_top #(.INIT_HOLD(INIT_HOLD)) dut
(
	.CLOCK1_50(CLOCK1_50),
	.KEY(KEY),
	.SW(SW),
	.LED(LED)
);

// The Template leaves hps_io's ioctl_wait and EXT_BUS (hps_ext's) unconnected; synthesis ties an undriven input
// or net low (tb/top_tb.sv forces ioctl_wait the same way).
initial begin
	force dut.sys_top.emu.hps_io.ioctl_wait = 1'b0;
	force dut.sys_top.emu.hps_io.EXT_BUS[32] = 1'b0;
end

localparam [28:0] FB = 29'h1_2000, CAPS = 29'h1_0008;
localparam [28:0] SH = 29'h1_0000, STAT = 29'h1_000C, FCTRL = 29'h1_0014, TICKS = 29'h1_0018, GPO = 29'h1_0100, GPI = 29'h1_0104, STATUS = 29'h1_0108, PSTAT = 29'h1_0114,
                  PMAGIC = 29'h1_011C, WIN = 29'h4_0000;
localparam [31:0] IOVIEW = 32'h8000_0000, UIO = 32'h0010_0000, STROBE = 32'h0002_0000;

integer fails = 0;
task automatic expect32(input string what, input [31:0] got, input [31:0] want);
	if (got !== want) begin $display("FAIL %s: 0x%08h, expected 0x%08h", what, got, want); fails = fails + 1; end
	else $display("  ok %s = 0x%08h", what, got);
endtask
task automatic expect1(input string what, input got, input want);
	if (got !== want) begin $display("FAIL %s: %b, expected %b", what, got, want); fails = fails + 1; end
	else $display("  ok %s = %b", what, got);
endtask

task automatic rd(input [28:0] a, output [31:0] d); dut.hps.lw_read(a, d); endtask
task automatic wr(input [28:0] a, input [31:0] d);  dut.hps.lw_write(a, d, 4'hF); endtask

// one word of the stock four-phase handshake, as Main's fpga_spi does it
task automatic spi_w(input [31:0] base, input [15:0] din, output [15:0] reply);
	reg [31:0] g;
	integer n;
	begin
		wr(GPO, base | din);
		wr(GPO, base | din | STROBE);
		n = 0; g = 0;
		while (!g[17]) begin
			rd(GPI, g); n = n + 1;
			if (n > 1000) begin $display("FAIL handshake: no ack after strobe up (word 0x%04h)", din); $finish(1); end
		end
		wr(GPO, base | din);
		n = 0;
		while (g[17]) begin
			rd(GPI, g); n = n + 1;
			if (n > 1000) begin $display("FAIL handshake: ack stuck after strobe down (word 0x%04h)", din); $finish(1); end
		end
		reply = g[15:0];
	end
endtask

// xcheck.vh (generated by tb/de25/top.sh): xcheck_run checks each clock domain's registers for X just after that
// domain's reset ends, before the core's outputs (X until the core runs) can reach them; it sets xdone when every
// domain that clocks has been checked, counting the failures in xbad and the registers checked in xn.
integer xbad = 0, xn = 0;
reg xdone = 1'b0;
`include "xcheck.vh"
initial xcheck_run;

reg [31:0] d, t0, t1;
reg [15:0] r;
reg [8*4096-1:0] cs;
integer strlen, k, bad, cyc, n0, n1, n2;
realtime rt0, rt1;

// steps 5 and 7: the I/O view, then CONF_STR read whole over the handshake
task automatic io_view_and_conf_str(input string pass);
	begin
		wr(GPO, IOVIEW);
		rd(GPO, d);     expect32({pass, "GPO reads back"}, d, IOVIEW);
		rd(STATUS, d);  expect1({pass, "STATUS bit 1 (~GPI[31])"}, d[1], 1'b1);
		strlen = dut.sys_top.emu.hps_io.STRLEN;
		cs = dut.sys_top.emu.hps_io.CONF_STR;
		spi_w(IOVIEW | UIO, 16'h0014, r);
		bad = 0;
		for (k = 1; k <= strlen + 1; k = k + 1) begin
			spi_w(IOVIEW | UIO, 16'h0000, r);
			if (r[7:0] !== (k <= strlen ? cs[(strlen - k) * 8 +: 8] : 8'h00)) begin
				if (bad < 5) $display("FAIL %sCONF_STR byte %0d: 0x%02h, expected 0x%02h", pass, k, r[7:0],
				                      k <= strlen ? cs[(strlen - k) * 8 +: 8] : 8'h00);
				bad = bad + 1;
			end
		end
		wr(GPO, IOVIEW);
		if (bad) fails = fails + 1;
		else $display("  ok %sCONF_STR read whole over the handshake: %0d bytes, then 0", pass, strlen);
		rd(PSTAT, d);
		expect1({pass, "PAIR_STAT overflow"}, d[0], 1'b0);
		expect32({pass, "PAIR_STAT overflow count"}, {16'd0, d[31:16]}, 32'd0);
	end
endtask

task automatic release_fabric(input string pass);
	begin
		wr(FCTRL, 32'd1);
		n0 = 0; d = 0;
		while (!d[2]) begin
			rd(STAT, d); n0 = n0 + 1;
			if (n0 > 100) begin $display("FAIL %sSHELL_STAT.released never set", pass); $finish(1); end
		end
		$display("  ok %sSHELL_STAT.released after the RELEASE store (%0d reads)", pass, n0);
		// the first access after SHELL_STAT.released reads 1 is served by the window (its domain is out of reset)
		rd(WIN + 'h00, d); expect32({pass, "the window answers the first access after STAT.released"}, d, 32'h5244574C);
		rd(FCTRL, d);    expect32({pass, "FABRIC_CTRL reads back RELEASE"}, d, 32'd1);
		wr(FCTRL, 32'd0);
		rd(FCTRL, d);    expect32({pass, "FABRIC_CTRL after a store of 0 (sticky)"}, d, 32'd1);
	end
endtask

// No reset rests on a power-up value while its clock is stopped: from 1 ps (when ninit_done and h2f_reset are
// first driven high) until ninit_done falls, rst_shell and every stage-2 reset are asserted and both gates shut.
integer pre_checks = 0, pre_bad = 0;
initial begin
	#0.002;
	while (dut.ninit_done !== 1'b0) begin
		pre_checks = pre_checks + 1;
		if (dut.rst_br !== 1'b1 || {dut.sys_top.rst_lw, dut.sys_top.rst_50, dut.sys_top.rst_sys, dut.sys_top.rst_vid,
		    dut.sys_top.rst_ram} !== 5'h1F || dut.gate_fab.ena !== 1'b0 || dut.gate_br.ena !== 1'b0) begin
			if (pre_bad < 3) $display("FAIL before ninit_done falls (%0t ps): rst_shell %b, stage-2 resets %b, gate enables %b %b",
			    $time, dut.rst_br, {dut.sys_top.rst_lw, dut.sys_top.rst_50, dut.sys_top.rst_sys, dut.sys_top.rst_vid,
			    dut.sys_top.rst_ram}, dut.gate_br.ena, dut.gate_fab.ena);
			pre_bad = pre_bad + 1;
		end
		#7.3;
	end
end

// hps_io's clk_100 slot (HPS_BUS[43]) is tied low: it never rises (the counts it would clock read 0 below)
integer clk100_edges = 0;
always @(posedge dut.sys_top.emu.hps_io.HPS_BUS[43]) clk100_edges = clk100_edges + 1;

// GPI[24] is the firewall's write-machine idle, cycle for cycle (and it must be seen busy at least once)
integer gpi24_bad = 0, gpi24_busy = 0;
always @(posedge dut.clk_br) if (dut.rst_br === 1'b0) begin
	if (dut.sys_top.gp_in_lw[24] !== dut.sys_top.lw_idle_w) gpi24_bad = gpi24_bad + 1;
	if (dut.sys_top.lw_idle_w === 1'b0) gpi24_busy = gpi24_busy + 1;
end

// the f2h_irq map, the DE10's: bit 0 the HDMI vsync, bit 1 video_sync, bits 8..10 the LW lines
task irq_map;   // static: a procedural force may not name an automatic variable
	begin
		force dut.sys_top.hdmi_tx_vs = 1'b0;
		force dut.sys_top.video_sync = 1'b0;
		force dut.sys_top.lw_lines = 3'd0;
		#1; irq_is("every source low", 64'd0);
		force dut.sys_top.hdmi_tx_vs = 1'b1; #1; irq_is("the HDMI vsync", 64'd1);
		force dut.sys_top.hdmi_tx_vs = 1'b0;
		force dut.sys_top.video_sync = 1'b1; #1; irq_is("video_sync", 64'd2);
		force dut.sys_top.video_sync = 1'b0;
		force dut.sys_top.lw_lines = 3'd1; #1; irq_is("LW line 0", 64'h100);
		force dut.sys_top.lw_lines = 3'd2; #1; irq_is("LW line 1", 64'h200);
		force dut.sys_top.lw_lines = 3'd4; #1; irq_is("LW line 2", 64'h400);
		release dut.sys_top.hdmi_tx_vs;
		release dut.sys_top.video_sync;
		release dut.sys_top.lw_lines;
	end
endtask
task automatic irq_is(input string what, input [63:0] want);
	if (dut.f2h_irq !== want) begin
		$display("FAIL f2h_irq with %s: 0x%016h, expected 0x%016h", what, dut.f2h_irq, want); fails = fails + 1;
	end
	else $display("  ok f2h_irq with %s = 0x%016h", what, want);
endtask

// the H2F bridge: the answer-all stub reads 0xDEADBEEF across 128 bits and takes stores, OKAY, IDs echoed
task automatic h2f_check(input string when);
	reg [127:0] q;
	begin
		dut.hps.h2f_read(38'h0, q);              expect32({when, "H2F read at 0, word 0"}, q[31:0], 32'hDEADBEEF);
		expect32({when, "H2F read at 0, word 3"}, q[127:96], 32'hDEADBEEF);
		dut.hps.h2f_write(38'h10, {4{32'h1234_5678}});
		dut.hps.h2f_read(38'h3F_FFFF_FFF0, q);   expect32({when, "H2F read at the top"}, q[63:32], 32'hDEADBEEF);
		$display("  ok %sH2F: reads, a store, OKAY and IDs echoed in fixed cycles", when);
	end
endtask

`ifdef MISTER_DE25_VIDEO
// the scan-out block (DESIGN.md 2.6), after the release: its sixteen words and their rules
task automatic fb_words(input string pass);
	integer k;
	begin
		rd(FB + 'h00, d); expect32({pass, "FB MAGIC"}, d, 32'hDE25FB5A);
		rd(FB + 'h04, d); expect32({pass, "FB VERSION"}, d, 32'd3);
		rd(FB + 'h08, d); expect32({pass, "FB CTRL at reset (and a store before the release dropped)"}, d, 32'd0);
		rd(FB + 'h0C, d); expect32({pass, "FB BASE_LO at reset"}, d, 32'hA000_1000);
		rd(FB + 'h10, d); expect32({pass, "FB BASE_HI at reset"}, d, 32'd0);
		rd(FB + 'h14, d); expect32({pass, "FB WIDTH at reset"}, d, 32'd640);
		rd(FB + 'h18, d); expect32({pass, "FB HEIGHT at reset"}, d, 32'd480);
		rd(FB + 'h1C, d); expect32({pass, "FB STRIDE at reset"}, d, 32'd2560);
		rd(FB + 'h24, d); expect1({pass, "FB STATUS idle while CTRL is 0"}, d[2], 1'b1);
		bad = 0;
		for (k = 8; k < 16; k = k + 1) if (k != 9) begin
			wr(FB + k * 4, 32'hFFFF_FFFF);
			rd(FB + k * 4, d); if (d !== 32'd0) bad = bad + 1;
		end
		if (bad) begin $display("FAIL %sFB words 8, 10-15 do not read 0", pass); fails = fails + 1; end
		else $display("  ok %sFB words 8 and 10-15 read 0 after a store", pass);
		wr(FB + 'h0C, 32'hB123_45FF);
		rd(FB + 'h0C, d); expect32({pass, "FB BASE_LO keeps bits 31:8"}, d, 32'hB123_4500);
		wr(FB + 'h1C, 32'h0000_1FFF);
		rd(FB + 'h1C, d); expect32({pass, "FB STRIDE keeps bits 15:8"}, d, 32'h0000_1F00);
		wr(FB + 'h08, 32'd1);
		rd(FB + 'h08, d); expect32({pass, "FB CTRL set"}, d, 32'd1);
		rd(FB + 'h24, d); expect1({pass, "FB STATUS not idle while CTRL is 1"}, d[2], 1'b0);
		expect1({pass, "fb_show follows CTRL"}, dut.sys_top.fbr_show, 1'b1);
		expect32({pass, "fb_base"}, dut.sys_top.fbr_base[31:0], 32'hB123_4500);
		wr(FB + 'h0C, 32'hA000_1000);
		wr(FB + 'h1C, 32'd2560);
		wr(FB + 'h08, 32'd0);
	end
endtask
`endif

initial begin
	dut.rst_release.release_ns = 3000.0;
	#1000 dut.hps.hrst = 1'b0;           // the HPS leaves reset first (HPS-first boot)
	wait (dut.ninit_done === 1'b0);
	$display("top_tb: ninit_done fell at %0t ps, bridge clock %0d MHz", $time, 500000 / BR_HALF_PS);
	repeat (40) @(posedge CLOCK1_50);

	// 1
	rd(SH + 0, d);  expect32("SHELL_MAGIC", d, 32'h41355348);
	rd(SH + 4, d);  expect32("SHELL_GEN", d, 32'h0001_0001);
	rd(PMAGIC, d);  expect32("PAIR_MAGIC", d, 32'h5CA623A4);
	rd(GPI, d);     expect32("GPI in the ID view", d, 32'h5CA623A4);

	// 2: the host's clock is the bench's time; 2000 ns apart, the count must be the bridge cycles in it
	rd(TICKS, t0); rt0 = $realtime;
	#2000;
	rd(TICKS, t1); rt1 = $realtime;
	n0 = (rt1 - rt0) * 500.0 / BR_HALF_PS;   // bridge cycles between the two reads, the bench's own count
	if ((t1 - t0) < n0 - 1 || (t1 - t0) > n0 + 1) begin
		$display("FAIL TICKS: %0d in %0.1f ns, expected %0d", t1 - t0, rt1 - rt0, n0); fails = fails + 1;
	end
	else $display("  ok TICKS: %0d in %0.1f ns = %0.1f MHz measured", t1 - t0, rt1 - rt0, (t1 - t0) * 1000.0 / (rt1 - rt0));

	// 3
	expect32("clk_sys edges before the release", e_sys, 0);
	expect32("CLK_50M edges before the release", e_50, 0);
	expect32("window clock edges before the release", e_lw, 0);
	rd(WIN + 'h00, d);  expect32("a window read before the release", d, 32'hDEADBEEF);
	rd(WIN + 'h18, d);  expect32("ENABLE before the release", d, 32'hDEADBEEF);
	wr(WIN + 'h18, 32'h4C57_0001);   // dropped: step 8 finds ENABLE quiet
	rd(FCTRL, d);       expect32("FABRIC_CTRL before the release", d, 32'd0);
	rd(STAT, d);        expect1("SHELL_STAT.released before the release", d[2], 1'b0);
	if (pre_checks > 100 && !pre_bad)
		$display("  ok before ninit_done fell (%0d samples): rst_shell, every stage-2 reset asserted, both gates shut",
		         pre_checks);
	else begin $display("FAIL the pre-release reset checks (%0d samples, %0d bad)", pre_checks, pre_bad); fails = fails + 1; end
	rd(FB + 'h00, d);   expect32("the scan-out page before the release", d, 32'hDEADBEEF);
	wr(FB + 'h08, 32'd1);            // a store to CTRL before the release: dropped
	rd(CAPS, d);
`ifdef MISTER_DE25_VIDEO
	expect1("SHELL_CAPS bit 2 (the scan-out block is built)", d[2], 1'b1);
`else
	expect1("SHELL_CAPS bit 2 (no scan-out block)", d[2], 1'b0);
`endif
	h2f_check("before the release: ");

	// 4
	release_fabric("");

`ifdef MISTER_DE25_VIDEO
	fb_words("");
`else
	rd(FB + 'h00, d);   expect32("the scan-out page after the release, not built", d, 32'hDEADBEEF);
`endif

	// 0: no shell register is left at X by its domain's reset (xcheck.vh checks each domain as its reset ends)
	wait (xdone === 1'b1);
	if (xbad) fails = fails + xbad; else $display("  ok every shell register (%0d) left X at its reset", xn);

	// 5, 7
	io_view_and_conf_str("");

	// 6
	rd(GPI, d);
	expect1("GPI[31]", d[31], 1'b0);
	expect1("GPI[25] firewall present", d[25], 1'b1);
	expect1("GPI[24] write machine idle", d[24], 1'b1);
	expect32("GPI[19:18] io_ver", {30'd0, d[19:18]}, 32'd1);

	// 8
	rd(WIN + 'h18, d); expect1("ENABLE quiet before the key", d[30], 1'b1);
	wr(WIN + 'h18, 32'h4C57_0001);
	rd(WIN + 'h18, d); expect1("ENABLE.en after the key", d[31], 1'b1);
	rd(GPI, d);        expect1("GPI[22] host enable held", d[22], 1'b1);

	// 9
	rd(WIN + 'h00, d); expect32("LWDR MAGIC", d, 32'h5244574C);
	rd(WIN + 'h04, d); expect32("LWDR VERSION", d, 32'h0002_0000);
	rd(WIN + 'h08, d); expect32("LWDR LAYOUT", d, 32'h0080_0040);
	rd(WIN + 'h0C, d); expect32("LWDR COUNT", d, 32'd2);
	rd(WIN + 'h10, d); expect32("LWDR WIN_BASE", d, 32'h0004_0000);
	rd(WIN + 'h14, d); expect32("LWDR WIN_SIZE", d, 32'h0008_0000);
	rd(WIN + 'h40, d); expect32("entry 0 KIND (PAD)", {16'd0, d[15:0]}, 32'd1);
	rd(WIN + 'h44, d); expect32("entry 0 VERSION", d, 32'h0001_0001);
	rd(WIN + 'h48, d); expect32("entry 0 OFFSET", d, 32'h0004_0000);
	rd(WIN + 'hC0, d); expect32("entry 1 KIND (EVT)", {16'd0, d[15:0]}, 32'd4);
	rd(WIN + 'hC4, d); expect32("entry 1 VERSION", d, 32'h0002_0000);
	rd(WIN + 'hC8, d); expect32("entry 1 OFFSET", d, 32'h0000_3000);
	rd(WIN + 'hD4, d); expect32("entry 1 LINE", {24'd0, d[7:0]}, 32'd2);

	// 10
	cyc = 0;
	while (dut.sys_top.reset !== 1'b0 && cyc < INIT_HOLD + 1000) begin @(posedge CLOCK1_50); cyc = cyc + 1; end
	expect1("the core's RESET released", dut.sys_top.reset, 1'b0);
	irq_map;
	h2f_check("after the release: ");
	dut.hps.warm_handshake(cyc);
	$display("  ok the warm-reset handshake acknowledged in %0d bridge cycles", cyc);

	// 11: a warm reboot of the HPS, the fabric image kept
	$display("top_tb: warm reboot (h2f_reset pulsed) at %0t ps", $time);
	dut.hps.hrst = 1'b1;
	repeat (20) @(posedge CLOCK1_50);
	expect1("rst_shell asserted with h2f_reset", dut.rst_br, 1'b1);
	n0 = e_sys; n1 = e_50; n2 = e_lw;
	repeat (20) @(posedge CLOCK1_50);
	if (e_sys > n0 && e_50 > n1 && e_lw > n2) $display("  ok stage 2's clocks keep toggling through the warm reboot");
	else begin $display("FAIL stage 2's clocks stopped at the warm reboot"); fails = fails + 1; end
	expect32("stage-2 resets asserted (rst_lw rst_50 rst_sys rst_vid rst_ram)",
	         {27'd0, dut.sys_top.rst_lw, dut.sys_top.rst_50, dut.sys_top.rst_sys, dut.sys_top.rst_vid,
	          dut.sys_top.rst_ram}, 32'h1F);
	expect1("the core's RESET asserted", dut.sys_top.reset, 1'b1);
	dut.hps.hrst = 1'b0;
	repeat (10) @(posedge CLOCK1_50);
	rd(SH + 0, d);      expect32("after the reboot: SHELL_MAGIC", d, 32'h41355348);
	rd(PMAGIC, d);      expect32("after the reboot: PAIR_MAGIC", d, 32'h5CA623A4);
	rd(FCTRL, d);       expect32("after the reboot: FABRIC_CTRL", d, 32'd0);
	rd(STAT, d);        expect1("after the reboot: SHELL_STAT.released", d[2], 1'b0);
	rd(WIN + 'h00, d);  expect32("after the reboot: a window read", d, 32'hDEADBEEF);
	expect1("after the reboot: rst_lw still asserted", dut.sys_top.rst_lw, 1'b1);
	n0 = e_lw;
	repeat (4) @(posedge CLOCK1_50);
	if (e_lw > n0) $display("  ok after the reboot: the window clock still toggles");
	else begin $display("FAIL after the reboot: the window clock stopped"); fails = fails + 1; end
	release_fabric("second ");
	io_view_and_conf_str("second ");
	cyc = 0;
	while (dut.sys_top.reset !== 1'b0 && cyc < INIT_HOLD + 1000) begin @(posedge CLOCK1_50); cyc = cyc + 1; end
	expect1("second: the core's RESET released", dut.sys_top.reset, 1'b0);
	rd(WIN + 'h00, d); expect32("second: LWDR MAGIC", d, 32'h5244574C);
`ifdef MISTER_DE25_VIDEO
	wr(FB + 'h08, 32'd1);
`endif

	// GPI[24]
	if (gpi24_bad || !gpi24_busy) begin
		$display("FAIL GPI[24] is not the firewall's idle_w (%0d mismatching cycles, %0d busy)", gpi24_bad, gpi24_busy);
		fails = fails + 1;
	end
	else $display("  ok GPI[24] is the firewall's idle_w in every cycle (busy in %0d)", gpi24_busy);

	// hps_io's clk_100 slot is tied low: the video-timing counts the host reads stay 0
	expect32("hps_io vid_htime (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_htime, 32'd0);
	expect32("hps_io vid_vtime (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_vtime, 32'd0);
	expect32("hps_io vid_pix (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_pix, 32'd0);
	expect32("hps_io clk_100 (HPS_BUS[43]) edges", clk100_edges, 32'd0);
	// (vid_vtime_hdmi, the fourth count, has no initial value in hps_io: with no clock it holds its power-up value)

`ifdef MISTER_DE25_VIDEO
	// a warm reboot returns the scan-out block to its reset state (CTRL 0)
	dut.hps.hrst = 1'b1;
	repeat (20) @(posedge CLOCK1_50);
	dut.hps.hrst = 1'b0;
	repeat (10) @(posedge CLOCK1_50);
	rd(FB + 'h00, d);   expect32("after a second reboot: the scan-out page", d, 32'hDEADBEEF);
	release_fabric("third ");
	rd(FB + 'h08, d);   expect32("after a warm reboot: FB CTRL back to 0", d, 32'd0);
`endif

	$display("top_tb: %0d LW reads, %0d LW writes, worst response %0d bridge cycles", dut.hps.n_rd, dut.hps.n_wr,
	         dut.hps.lat_max);
	if (fails) begin $display("FAIL top_tb: %0d checks failed", fails); $finish(1); end
	$display("PASS top_tb (bridge clock %0d MHz%s)", 500000 / BR_HALF_PS,
`ifdef DE25_TB_RS0
	         ", reset cells started at 0"
`elsif DE25_TB_XSTART
	         ", shell registers started at X"
`else
	         ""
`endif
	        );
`ifdef MISTER_DE25_VIDEO
	$display("top_tb: with the scan-out block (MISTER_DE25_VIDEO)");
`endif
	$finish(0);
end

initial begin
	#20_000_000;
	$display("FAIL top_tb: timeout at %0t", $time);
	$finish(1);
end

endmodule

`default_nettype wire
