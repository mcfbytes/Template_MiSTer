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
//   2  measure: TICKS read twice a known time apart counts one per bridge cycle (the bench's BF23 frequency)
//   3  before the release: clk_sys, CLK_50M and the window's clock have had no edge; a window read is 0xDEADBEEF
//      and a window store is dropped; FABRIC_CTRL and SHELL_STAT.released read 0; GPI's runtime view already shows
//      bits 25 and 24 (the firewall is in the bitstream), 22 and 31 clear; the directory reads 0xDEADBEEF and a pad
//      store is answered and dropped
//   4  RELEASE: a store of 1 to FABRIC_CTRL, then SHELL_STAT.released; a store of 0 leaves it set. A mount and a
//      download sent as soon as released reads 1 reach the core with its RESET low (after every release)
//   5  GPO = {1, 0, ...}: the I/O view, and the reset latch's release (GPO[31:30] 00 -> 10); STATUS bit 1
//   6  GPI bits 25 (the firewall is present), 24 (its write machine idle), 19:18 (io_ver 1), 31 (0)
//   7  the stock four-phase handshake (data, strobe up, ack up, strobe down, ack down, reply) on the UIO select:
//      command 0x14, then one word per byte, the whole CONF_STR, compared with the Template's; PAIR_STAT shows no
//      overflow (the acked discipline never fills the queue)
//   8  the LW host enable: ENABLE quiet (the store of step 3 was dropped), OPEN 0, a pad store dropped (nothing at
//      the core, ENABLE.stale), the key stored, OPEN polled for the PAD entry, ENABLE.en and GPI bit 22
//   9  the directory: MAGIC, VERSION, LAYOUT, COUNT = 2, WIN_BASE, WIN_SIZE; entry 0 PAD, entry 1 EVT
//  10  the core is out of reset; the PAD block: a digital store reaches
//      joystick_0 on clk_sys, a second replaces it, a stick store reaches joystick_l_analog_0, and a pad store
//      between a pair word and its strobe: both complete, PAIR_STAT.ovf 0
//  11  a warm reboot (h2f_reset pulsed): the shell answers after it; FABRIC_CTRL and SHELL_STAT.released read 0; the
//      stage-2 clocks keep toggling; every stage-2 reset and the core's reset are asserted; a window read is
//      0xDEADBEEF; a second RELEASE brings the link back (steps 5 and 7 again: CONF_STR readable); the enable is
//      gone (a pad store changes nothing) until the host enables again
//  12  (MISTER_OCRAM) GPI[26]; a mailbox hello through de25_f2h_ocram to the BFM's OCRAM model, RUN dropped and the
//      stop proof read; the f2h_irq map's bits 11 and 12. RUN's rising store made before the first release (while
//      the master's clock has no edge) arms it after the release. A warm reboot with a transaction in flight (the
//      OCRAM model stalled): the port stays in reset until the master has dropped it, so nothing it started before
//      the reboot is taken after; the master does not restart with RUN left high; a hello after the second release
// Every LW access must be answered within the BFM's bound (no access waits on the core's clock).
// Parameters: BR_HALF_PS (the bridge clock CLOCK2_50, BF23: 10000 = 50 MHz, 5000 = 100 MHz).
`ifndef DE25_TB_BURST
`define DE25_TB_BURST 256   // ascal's N_BURST in this build (hps_subsys_bfm.sv too)
`endif

module top_tb;

parameter integer BR_HALF_PS = 10000;
localparam [20:0] INIT_HOLD = 21'd2000;

reg CLOCK2_50 = 1'b0;
always #(BR_HALF_PS / 1000.0) CLOCK2_50 = ~CLOCK2_50;
reg CLOCK1_50 = 1'b0;   // V16: pll_pix's reference alone (route A), the same frequency
always #(BR_HALF_PS / 1000.0) CLOCK1_50 = ~CLOCK1_50;
wire cam_scl, cam_sda;   // CAM_I2C: no Si5332 on the bench's bus (the absent-chip path)
pullup(cam_scl);
pullup(cam_sda);

// stage 2's clocks: edges counted from time 0 (an edge out of X counts)
integer e_sys = 0, e_50 = 0, e_lw = 0;
always @(posedge dut.sys_top.clk_sys) e_sys = e_sys + 1;
always @(posedge dut.clk50)           e_50  = e_50 + 1;
always @(posedge dut.clk_lw)          e_lw  = e_lw + 1;
`ifdef MISTER_DE25_VIDEO
integer e_ddr = 0, e_hdmi = 0, e_aud = 0, e_ddrf = 0;   // our PLLs' clocks (clk_ddr: pll_ddr's gated copy)
always @(posedge dut.sys_top.clk_ddr)   e_ddr  = e_ddr + 1;
always @(posedge dut.sys_top.clk_ddr_f) e_ddrf = e_ddrf + 1;   // pll_ddr's free output: the F2SDRAM port's clock
// pll_ddr's reference (clk_br): no edge before user mode; its reset falls once (never at a warm reboot), after at
// least 2 reference edges while held
integer e_ddrref = 0, ddrref_pre = 0, ddrref_held = 0, pllddr_rel_n = 0, pllddr_rel_bad = 0;
always @(posedge dut.sys_top.pll_ddr.refclk) begin
	e_ddrref = e_ddrref + 1;
	if (dut.ninit_done !== 1'b0) ddrref_pre = ddrref_pre + 1;
	if (dut.sys_top.pll_ddr.rst === 1'b1) ddrref_held = ddrref_held + 1;
end
always @(posedge dut.sys_top.pll_ddr.rst) ddrref_held = 0;
always @(negedge dut.sys_top.pll_ddr.rst) begin
	pllddr_rel_n = pllddr_rel_n + 1;
	if (ddrref_held < 2) begin
		$display("FAIL pll_ddr left reset after %0d reference edges at %0t ps", ddrref_held, $time);
		pllddr_rel_bad = pllddr_rel_bad + 1;
	end
end
integer e_avl = 0;   // the shared text's own clock port on pll_ddr: ascal's Avalon side (hps_io's: clk100_edges)
always @(posedge dut.sys_top.ascal.avl_clk) e_avl = e_avl + 1;
`ifdef DDR_TB_XSTART
// ddr_axi4 started at X: no register X once every one of its resets has ended (rst_ddr, ram1's, ram2's), sampled at
// each clk_ddr_f edge from then on: ddr_axi4's own registers (its tb_x's list less the ports), the vbuf and ram1 ports.
// The ram2 port's flag is read only once both cross-clock ports have opened: until a side publishes, its FIFOs'
// published Gray registers hold their value through the reset by design (power-up after configuration, X here) and
// the far side does not trust them. The bench's copy of the own list is checked against tb_x at every sample. A run
// whose ram1 clock never starts (DDRAM_CLK tied low) cannot read it.
integer axi_x_n = 0, axi_x_bad = 0, axi_x2_n = 0, axi_x_list = 0;
wire axi_own_x = (^{
		dut.sys_top.ddr_axi4.run_r, dut.sys_top.ddr_axi4.idle, dut.sys_top.ddr_axi4.oob, dut.sys_top.ddr_axi4.rerr,
		  dut.sys_top.ddr_axi4.m_awvalid, dut.sys_top.ddr_axi4.m_awaddr, dut.sys_top.ddr_axi4.m_awlen,
		  dut.sys_top.ddr_axi4.m_arvalid, dut.sys_top.ddr_axi4.m_araddr, dut.sys_top.ddr_axi4.m_arlen,
		  dut.sys_top.ddr_axi4.wq_c, dut.sys_top.ddr_axi4.wq_n, dut.sys_top.ddr_axi4.wq_wp,
		  dut.sys_top.ddr_axi4.wq_wr, dut.sys_top.ddr_axi4.wq_bp, dut.sys_top.ddr_axi4.wbeat,
		  dut.sys_top.ddr_axi4.wq_a, dut.sys_top.ddr_axi4.wq_e, dut.sys_top.ddr_axi4.wage0,
		  dut.sys_top.ddr_axi4.wage1, dut.sys_top.ddr_axi4.rq_c, dut.sys_top.ddr_axi4.rq_n,
		  dut.sys_top.ddr_axi4.rq_wp, dut.sys_top.ddr_axi4.rq_rp, dut.sys_top.ddr_axi4.rbeat,
		  dut.sys_top.ddr_axi4.rcnt0, dut.sys_top.ddr_axi4.rcnt1, dut.sys_top.ddr_axi4.rcnt2,
		  dut.sys_top.ddr_axi4.rage0, dut.sys_top.ddr_axi4.rage1}) === 1'bx;
`ifdef MISTER_DE25_DDRAM_LL
wire ram1_x = dut.sys_top.ddr_ll.tb_x;      // the core's port is ddr_ll; ddr_axi4's ram1 has no clock
`else
wire ram1_x = dut.sys_top.ddr_axi4.p_ram1.tb_x;
`endif
wire axi_x1 = axi_own_x || dut.sys_top.ddr_axi4.p_vbuf.tb_x !== 1'b0 || ram1_x !== 1'b0;
wire axi_x2 = dut.sys_top.ddr_axi4.p_ram2.tb_x !== 1'b0;
`ifdef MISTER_DE25_DDRAM_LL
wire axi_tb_x = axi_x1 || axi_x2;           // ddr_axi4's own summary reads its unclocked ram1: not compared
`else
wire axi_tb_x = dut.sys_top.ddr_axi4.tb_x;
`endif
always @(posedge dut.sys_top.clk_ddr_f)
	if (dut.sys_top.rst_ddr === 1'b0 && dut.sys_top.rst_ram === 1'b0 && dut.sys_top.rst_aud === 1'b0) begin
		axi_x_n = axi_x_n + 1;
		if (axi_tb_x !== (axi_x1 || axi_x2)) begin
			if (axi_x_list == 0)
				$display("FAIL the bench's list of ddr_axi4's own registers is not its tb_x's at %0t ps (tb_x %b)", $time,
				         dut.sys_top.ddr_axi4.tb_x);
			axi_x_list = axi_x_list + 1;
		end
		if (dut.sys_top.ddr_port_open === 2'b11) axi_x2_n = axi_x2_n + 1;
		if (axi_x1 || (dut.sys_top.ddr_port_open === 2'b11 && axi_x2)) begin
			if (axi_x_bad == 0)
				$display("FAIL ddr_axi4 holds an X register after its resets at %0t ps (own %b, vbuf %b, ram1 %b, %s %b)",
				         $time, axi_own_x, dut.sys_top.ddr_axi4.p_vbuf.tb_x, ram1_x,
				         dut.sys_top.ddr_port_open === 2'b11 ? "ram2" : "ram2 (not read: a port closed)",
				         dut.sys_top.ddr_axi4.p_ram2.tb_x);
			axi_x_bad = axi_x_bad + 1;
		end
	end
`endif
// pll_audio's reference (clk50, gated): no edge before the release; pll_pix's (V16, ungated on route A) runs, its
// reset held; each IOPLL's reset falls only after its reference has run (at least 2 edges while held), and pll_pix's,
// whose reference always runs, only through its synchroniser: a reference period or more after pll_rst fell
integer e_pixref = 0, e_audref = 0, pixref_held = 0, audref_held = 0, pllref_rel_n = 0, pllref_rel_bad = 0;
realtime t_pllrst = 0;
always @(negedge dut.sys_top.pll_rst) t_pllrst = $realtime;
always @(posedge dut.sys_top.pll_pix.refclk) begin
	e_pixref = e_pixref + 1;
	if (dut.sys_top.pll_pix.rst === 1'b1) pixref_held = pixref_held + 1;
end
always @(posedge dut.sys_top.pll_audio.refclk) begin
	e_audref = e_audref + 1;
	if (dut.sys_top.pll_audio.rst === 1'b1) audref_held = audref_held + 1;
end
always @(posedge dut.sys_top.pll_pix.rst) pixref_held = 0;
always @(posedge dut.sys_top.pll_audio.rst) audref_held = 0;
always @(negedge dut.sys_top.pll_pix.rst) begin
	pllref_rel_n = pllref_rel_n + 1;
	if (pixref_held < 2) begin
		$display("FAIL pll_pix left reset after %0d reference edges at %0t ps", pixref_held, $time);
		pllref_rel_bad = pllref_rel_bad + 1;
	end
	#0.001 if ($realtime - t_pllrst < BR_HALF_PS / 500.0) begin   // 1 ps on: both may fall in one time step
		$display("FAIL pll_pix left reset with pll_rst, not by its reference, at %0t ps", $time);
		pllref_rel_bad = pllref_rel_bad + 1;
	end
end
always @(negedge dut.sys_top.pll_audio.rst) begin
	pllref_rel_n = pllref_rel_n + 1;
	if (audref_held < 2) begin
		$display("FAIL pll_audio left reset after %0d reference edges at %0t ps", audref_held, $time);
		pllref_rel_bad = pllref_rel_bad + 1;
	end
end
always @(posedge dut.sys_top.clk_hdmi)  e_hdmi = e_hdmi + 1;
always @(posedge dut.sys_top.clk_audio) e_aud  = e_aud + 1;
`endif

reg  [1:0] KEY = 2'b11;
reg  [3:0] SW  = 4'd0;
wire [7:0] LED;

wire        hdmi_scl, hdmi_sda, hdmi_tx_clk;
pullup(hdmi_scl);
pullup(hdmi_sda);
`ifdef MISTER_DE25_VIDEO
`ifndef DE25_TB_RAMCLK
// v50: an ADV7513 on the I2C pins (tb/de25/adv7513_model.sv): it ACKs, records each register write and serves the
// readback's three registers (v100 has no chip: the walk and the readback NACK)
`define DE25_TB_ADV
wire adv_int_n;
pullup(adv_int_n);
adv7513_model #(.I2C_HZ(2_000_000)) adv(.scl(hdmi_scl), .sda(hdmi_sda), .int_n(adv_int_n));   // hdmi_out's rate below
initial begin adv.regs[8'h42] = 8'h60; adv.regs[8'h3E] = 8'h40; adv.regs[8'h9E] = 8'h10; end
// hdmi_out's reset (rst_aud) cuts a walk at the warm reboots: the model's timing monitor skips the cut
always @* adv.tmon_off = dut.sys_top.rst_aud !== 1'b0;
`endif
`endif

de25_top #(.INIT_HOLD(INIT_HOLD)) dut
(
	.CLOCK2_50(CLOCK2_50),
	.CLOCK1_50(CLOCK1_50),
	.CAM_I2C_SCL(cam_scl),
	.CAM_I2C_SDA(cam_sda),
	.KEY(KEY),
	.SW(SW),
	.LED(LED),
	.HDMI_TX_CLK(hdmi_tx_clk),
	.HDMI_TX_D(),
	.HDMI_TX_DE(),
	.HDMI_TX_HS(),
	.HDMI_TX_VS(),
`ifdef DE25_TB_ADV
	.HDMI_TX_INT(adv_int_n),
`else
	.HDMI_TX_INT(1'b1),
`endif
	.HDMI_I2C_SCL(hdmi_scl),
	.HDMI_I2C_SDA(hdmi_sda),
	.HDMI_MCLK(),
	.HDMI_SCLK(),
	.HDMI_LRCLK(),
	.HDMI_I2S()
);

// The Template leaves hps_io's ioctl_wait and EXT_BUS (hps_ext's) unconnected; synthesis ties an undriven input
// or net low (tb/top_tb.sv forces ioctl_wait the same way).
initial begin
	force dut.sys_top.emu.hps_io.ioctl_wait = 1'b0;
	force dut.sys_top.emu.hps_io.EXT_BUS[32] = 1'b0;
end

localparam [31:0] TOPB = 32'hC000_0000 - 9 * 256 - `DE25_TB_BURST;   // the highest BASE of a 16x8 frame at stride 256
localparam [28:0] FB = 29'h1_2000, CAPS = 29'h1_0008, SAVE = 29'h1_0024;
localparam [28:0] SH = 29'h1_0000, STAT = 29'h1_000C, FCTRL = 29'h1_0014, TICKS = 29'h1_0018, GPO = 29'h1_0100, GPI = 29'h1_0104, STATUS = 29'h1_0108, PSTAT = 29'h1_0114,
                  PMAGIC = 29'h1_011C, WIN = 29'h4_0000;
localparam [31:0] IOVIEW = 32'h8000_0000, UIO = 32'h0010_0000, FIO = 32'h0004_0000, STROBE = 32'h0002_0000;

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
integer fld, f1n;
reg [8*32-1:0] f1;
integer strlen, k, bad, cyc, n0, n1, n2;
realtime rt0, rt1;

`ifdef MISTER_DE25_VIDEO
// ---- the video path (MISTER_DE25_VIDEO): ascal, the scan-out block, ddr_axi4, de25_hdmi_out ----
localparam [28:0] DDRC = 29'h1_0010;
// The Template's mycore has no reset on its video counters and ce_pix (a toggle): on the device they power up 0,
// in Icarus at X forever. They are deposited 0 once (not forced) so the core's picture is defined for ascal.
initial begin
	#0.5;
	dut.sys_top.emu.mycore.ce_pix = 1'b0; dut.sys_top.emu.mycore.hc = 0; dut.sys_top.emu.mycore.vc = 0;
	dut.sys_top.emu.mycore.vvc = 0; dut.sys_top.emu.mycore.HBlank = 0; dut.sys_top.emu.mycore.VBlank = 0;
	dut.sys_top.emu.mycore.HSync = 0; dut.sys_top.emu.mycore.VSync = 0;
end
// Its lfsr is a ring of lcells (no value in a simulator): the random term is held at 0, so the picture is the cos
// table's (rtl/cos.sv's stand-in, a constant), lit. And its frame (638 x 262 at clk_sys / 2, about 6.7 ms) is
// longer than the bench: the counters skip from column 32 to 528 and from line 16 to 238 (mid-cycle, then counting
// on), a 33 x 18 visible frame with the core's own blanking and syncs, about 0.25 ms, so ascal writes whole input
// frames to its scratch and the core's picture reaches the pins.
initial force dut.sys_top.emu.mycore.rnd_reg = 64'd0;
always @(negedge dut.sys_top.clk_sys) begin
	if (dut.sys_top.emu.mycore.hc == 10'd32) dut.sys_top.emu.mycore.hc = 10'd528;
	if (dut.sys_top.emu.mycore.vc == 10'd16 && dut.sys_top.emu.mycore.hc == 10'd0) dut.sys_top.emu.mycore.vc = 10'd238;
end
// ascal's reads outside its scratch (core [0x1E00_0000, 0x1F80_0000)), on vbuf: the framebuffer reads, any source's
integer n_vfb = 0;
always @(posedge dut.sys_top.clk_ddr)
	if (dut.sys_top.vbuf_read === 1'b1 && dut.sys_top.vbuf_waitrequest === 1'b0 &&
	    ({dut.sys_top.vbuf_address, 4'd0} < 32'h1E00_0000 || {dut.sys_top.vbuf_address, 4'd0} >= 32'h1F80_0000))
		n_vfb = n_vfb + 1;
// the block's read classification (fb_scan.fb_rd) against the bench's own: owned, taken, outside the three
// buffers [0x1E00_0000, 0x1F80_0000); and, while owned, the scratch reads per buffer
integer cls_bad = 0, cls_b0 = 0, cls_b1 = 0, cls_b2 = 0;
always @(posedge dut.sys_top.clk_ddr) begin : cls
	reg [31:0] a;
	reg        tk, rv;
	a  = {dut.sys_top.vbuf_address, 4'd0};
	tk = dut.sys_top.fb_scan.own_s === 1'b1 && dut.sys_top.vbuf_read === 1'b1 && dut.sys_top.vbuf_waitrequest === 1'b0;
	rv = tk && (a < 32'h1E00_0000 || a >= 32'h1F80_0000);
	if (dut.sys_top.rst_ddr === 1'b0 && dut.sys_top.fb_scan.fb_rd !== rv) cls_bad = cls_bad + 1;
	if (tk && a >= 32'h1E00_0000 && a < 32'h1E80_0000) cls_b0 = cls_b0 + 1;
	if (tk && a >= 32'h1E80_0000 && a < 32'h1F00_0000) cls_b1 = cls_b1 + 1;
	if (tk && a >= 32'h1F00_0000 && a < 32'h1F80_0000) cls_b2 = cls_b2 + 1;
end
// a taken frame boundary while the previous word still crosses to clk_sys (it would keep that word)
integer x_act_busy = 0;
always @(posedge dut.sys_top.clk_lw)
	if (dut.sys_top.fb_scan.go === 1'b1 && dut.sys_top.fb_scan.x_act.s_busy === 1'b1) x_act_busy = x_act_busy + 1;
// the F2SDRAM port's reset is the port's own cell (ninit_done | h2f_reset | ~locked, not the release) at every edge
// of its clock; the port's clock is pll_ddr's free output; before the release, with the port out of reset, every
// master VALID is low and ddr_axi4 is held in reset with RUN 0
integer f2s_rst_n = 0, f2s_rst_bad = 0, pre_port_n = 0, pre_port_bad = 0;
always @(posedge dut.sys_top.clk_ddr_f) begin
	f2s_rst_n = f2s_rst_n + 1;
	if (dut.hps.f2sdram_clk_clk !== dut.sys_top.clk_ddr_f || dut.hps.f2sdram_rst_reset !== dut.sys_top.rst_port) begin
		if (f2s_rst_bad == 0) $display("FAIL the F2SDRAM port: clock %b, reset %b with the port cell's %b at %0t ps",
		                               dut.hps.f2sdram_clk_clk, dut.hps.f2sdram_rst_reset, dut.sys_top.rst_port, $time);
		f2s_rst_bad = f2s_rst_bad + 1;
	end
	if (dut.sys_top.fabric_release !== 1'b1 && dut.ninit_done === 1'b0 && dut.hps.hrst === 1'b0 &&
	    dut.hps.f2sdram_rst_reset === 1'b0) begin
		pre_port_n = pre_port_n + 1;
		if (dut.f2s_arvalid !== 1'b0 || dut.f2s_awvalid !== 1'b0 || dut.f2s_wvalid !== 1'b0 ||
		    dut.sys_top.rst_ddr !== 1'b1 || dut.sys_top.ddr_run_d !== 1'b0 || dut.sys_top.fb_scan.rst_ddr !== 1'b1 ||
		    dut.sys_top.dstat_lwx !== 3'd0) begin
			if (pre_port_bad == 0)
				$display("FAIL before the release (%0t ps): VALIDs %b%b%b, rst_ddr %b, RUN %b, fb_scan rst_ddr %b, dstat %b",
				         $time, dut.f2s_arvalid, dut.f2s_awvalid, dut.f2s_wvalid, dut.sys_top.rst_ddr,
				         dut.sys_top.ddr_run_d, dut.sys_top.fb_scan.rst_ddr, dut.sys_top.dstat_lwx);
			pre_port_bad = pre_port_bad + 1;
		end
	end
end
// each video domain leaves reset only with its PLL locked
// ddr_axi4 leaves reset only with its vbuf client's reset request up (reset_req established on clk_lw)
integer rrv_rel_n = 0, rrv_rel_bad = 0;
always @(negedge dut.sys_top.rst_ddr) begin
	#0.001 rrv_rel_n = rrv_rel_n + 1;
	if (dut.sys_top.rr_vbuf !== 1'b1 || dut.sys_top.rst_lw !== 1'b0) begin
		$display("FAIL ddr_axi4 left reset with vbuf_reset_req %b, rst_lw %b at %0t ps", dut.sys_top.rr_vbuf,
		         dut.sys_top.rst_lw, $time);
		rrv_rel_bad = rrv_rel_bad + 1;
	end
end
integer lock_bad = 0;
always @(posedge dut.sys_top.clk_ddr_f) if ((dut.sys_top.rst_ddr === 1'b0 || dut.sys_top.rst_port === 1'b0) &&
                                            dut.sys_top.ddr_locked !== 1'b1) lock_bad = lock_bad + 1;
always @(posedge dut.sys_top.clk_hdmi)  if (dut.sys_top.rst_hdmi === 1'b0 && dut.sys_top.pix_locked !== 1'b1) lock_bad = lock_bad + 1;
always @(posedge dut.sys_top.clk_audio) if (dut.sys_top.rst_aud === 1'b0 && dut.sys_top.aud_locked !== 1'b1) lock_bad = lock_bad + 1;
`ifdef DE25_TB_RAMCLK
// the v100 arm: DDRAM_CLK runs (clk_sys), as a core with DDRAM would drive it, so ddr_axi4's ram1 port opens
initial force dut.sys_top.ram_clk = dut.sys_top.clk_sys;
`endif
// the I2C walk fast enough to finish in the bench (no ADV7513 here: the pulled-up SDA reads as a NACK)
defparam dut.sys_top.hdmi_out.WAIT_CY = 64;
defparam dut.sys_top.hdmi_out.I2C_HZ  = 2_000_000;

// the HDMI pins, on the pixel clock: per frame, the DE pixels by colour
integer hd_px = 0, hd_c0 = 0, hd_c1 = 0, hd_sw = 0, hd_zero = 0, hd_other = 0;
always @(posedge dut.sys_top.clk_hdmi) if (dut.HDMI_TX_DE === 1'b1) begin
	hd_px = hd_px + 1;
	case (dut.HDMI_TX_D)
		24'h336699: hd_c0 = hd_c0 + 1;
		24'h112233: hd_c1 = hd_c1 + 1;
		24'h996633, 24'h332211: hd_sw = hd_sw + 1;
		24'h000000: hd_zero = hd_zero + 1;
		default: hd_other = hd_other + 1;
	endcase
end
// the pins carry de25_hdmi_out's input two pixel clocks later (its two registers), from the third clock after reset
reg [26:0] hd_h1 = 27'd0, hd_h2 = 27'd0;
reg        hd_de1 = 1'b0, hd_de2 = 1'b0;
integer hd_lat_n = 0, hd_lat_bad = 0, hd_run = 0;
always @(posedge dut.sys_top.clk_hdmi) begin
	if (dut.sys_top.rst_hdmi !== 1'b0) hd_run = 0;
	else begin
		if (hd_run >= 2) begin
			hd_lat_n = hd_lat_n + 1;
			if ({dut.HDMI_TX_D, dut.HDMI_TX_HS, dut.HDMI_TX_VS} !== hd_h2 || dut.HDMI_TX_DE !== hd_de2) hd_lat_bad = hd_lat_bad + 1;
		end
		hd_run = hd_run + 1;
	end
	hd_h2 = hd_h1; hd_de2 = hd_de1;
	hd_h1 = {dut.sys_top.hdmi_out.d, dut.sys_top.hdmi_out.hs, dut.sys_top.hdmi_out.vs}; hd_de1 = dut.sys_top.hdmi_out.de;
end
// HDMI_TX_CLK is the PLL's second output: each rising edge DE25_PIX_TX_PS (make-ip.sh's PIX_TX_PS) after the pixel
// clock's last one, within 2 ps; clk_hdmi itself (0) or its inversion (half a period) is not
integer hd_txclk_bad = 0, hd_txclk_n = 0;
realtime hd_pclk_t = 0, hd_txclk_d = 0;
always @(posedge dut.sys_top.clk_hdmi) if (dut.sys_top.pix_locked === 1'b1) hd_pclk_t = $realtime;
always @(negedge dut.sys_top.pix_locked) hd_pclk_t = 0;
always @(posedge hdmi_tx_clk) if (dut.sys_top.pix_locked === 1'b1 && hd_pclk_t > 0) begin
	hd_txclk_d = $realtime - hd_pclk_t;
	hd_txclk_n = hd_txclk_n + 1;
	if (hd_txclk_d < `DE25_PIX_TX_PS * 0.001 - 0.002 || hd_txclk_d > `DE25_PIX_TX_PS * 0.001 + 0.002) begin
		if (hd_txclk_bad == 0) $display("  HDMI_TX_CLK rose %0.3f ns after the pixel clock at %0t", hd_txclk_d, $time);
		hd_txclk_bad = hd_txclk_bad + 1;
	end
end
task automatic hd_clear; begin hd_px = 0; hd_c0 = 0; hd_c1 = 0; hd_sw = 0; hd_zero = 0; hd_other = 0; end endtask

// wait for n frame boundaries of the scan-out block (STATUS 31:16)
task automatic frames(input integer n);
	reg [31:0] s0, s1;
	integer w;
	begin
		rd(FB + 'h24, s0);
		w = 0; s1 = s0;
		while (((s1[31:16] - s0[31:16]) & 16'hFFFF) < n && w <= 2000) begin
			#2000; rd(FB + 'h24, s1); w = w + 1;
			if (w > 2000) begin $display("FAIL video: no frame boundary (STATUS 0x%08h)", s1); fails = fails + 1; end
		end
	end
endtask

task automatic cmd(input [15:0] c, input integer n, input [16*10-1:0] w);
	integer k;
	begin
		spi_w(IOVIEW | UIO, c, r);
		for (k = 0; k < n; k = k + 1) spi_w(IOVIEW | UIO, w[16*(n-1-k) +: 16], r);
		wr(GPO, IOVIEW);
	end
endtask

// a setting the block must refuse (CTRL 1): not accepted, every DE pixel black, no read of ascal's outside its scratch
task automatic refused(input string what, input [31:0] base_lo, input [31:0] base_hi, input [31:0] wdt,
                       input [31:0] hgt, input [31:0] strd);
	integer v0;
	begin
		wr(FB + 'h0C, base_lo); wr(FB + 'h10, base_hi); wr(FB + 'h14, wdt); wr(FB + 'h18, hgt); wr(FB + 'h1C, strd);
		frames(2); hd_clear; v0 = n_vfb; frames(2);
		rd(FB + 'h24, d);
		if (!d[3] && hd_px > 0 && hd_zero == hd_px && n_vfb == v0)
			$display("  ok refused, black, no framebuffer read: %s (%0d DE pixels)", what, hd_px);
		else begin
			$display("FAIL %s: accepted %b, %0d of %0d DE pixels black, %0d framebuffer reads", what, d[3], hd_zero, hd_px,
			         n_vfb - v0);
			fails = fails + 1;
		end
	end
endtask

`ifdef DE25_TB_RAMCLK
// one ram1 (DDRAM) read of one word at core address 0, below ddr_axi4's window: answered with zeros, oob counts it
task automatic ram1_read_outside;
	integer k;
	begin
		@(negedge dut.sys_top.ram_clk);
		force dut.sys_top.ram_address = 29'd0; force dut.sys_top.ram_burstcount = 8'd1; force dut.sys_top.ram_read = 1'b1;
		k = 0;   // mid-cycle, waitrequest low: the next rising edge takes the read
		while (dut.sys_top.ram_waitrequest !== 1'b0 && k < 2000) begin @(negedge dut.sys_top.ram_clk); k = k + 1; end
		@(posedge dut.sys_top.ram_clk); #0.1;
		force dut.sys_top.ram_read = 1'b0;
		k = 0;
		while (dut.sys_top.ram_readdatavalid !== 1'b1 && k < 2000) begin @(posedge dut.sys_top.ram_clk); k = k + 1; end
		release dut.sys_top.ram_address; release dut.sys_top.ram_burstcount; release dut.sys_top.ram_read;
	end
endtask
`endif

// de25_stream through the shell (docs/DE25-STREAM.md): the capability bit, the header, the newest records with the
// core's sample in them, and a WIDX that moves
task automatic stream_path(input [31:0] fb_base, input [11:0] fb_w, input [11:0] fb_h, input [13:0] fb_st);
	reg [255:0] h, l;
	reg  [31:0] w0;
	integer     t, k;
	begin
		rd(CAPS, d);
`ifdef MISTER_DE25_STREAM
		expect1("SHELL_CAPS bit 12 (the audio ring)", d[12], 1'b1);
		force dut.sys_top.audio_l = 16'h1234; force dut.sys_top.audio_r = 16'hFEDC;
		k = dut.hps.n_str_hdr; t = 0;
		while (dut.hps.n_str_hdr < k + 3 && t < 400) begin #1000; t = t + 1; end
		h = dut.hps.str_hdr; w0 = h[95:64]; l = dut.hps.str_ring[w0[13:2] - 12'd1];
		if (t >= 400) begin $display("FAIL the stream's header is not rewritten"); fails = fails + 1; end
		expect32("the stream's header: magic", h[31:0], 32'h5335_3244);
		expect32("the stream's header: version 1, 2^14 records of 2^3 bytes", h[63:32], 32'h0003_0E01);
		expect32("the stream's header: 48000 Hz", h[127:96], 32'd48000);
		expect32("the stream's header: the framebuffer's address, fb_on", h[159:128] & ~32'd2, {fb_base[31:8], 8'h01});
		expect32("the stream's header: its height and width", h[191:160], {4'd0, fb_h, 4'd0, fb_w});
		expect32("the stream's header: its stride", h[223:192], {18'd0, fb_st});
		for (k = 0; k < 4; k = k + 1) begin
			expect32("a newest record's number", l[k*64 + 32 +: 32], w0 - 32'd4 + k);
			expect32("a newest record's sample", l[k*64 +: 32], 32'hFEDC_1234);
		end
		release dut.sys_top.audio_l; release dut.sys_top.audio_r;
		t = 0;
		while (dut.hps.str_hdr[95:64] == w0 && t < 200) begin #1000; t = t + 1; end
		expect32("WIDX moves on by one batch", dut.hps.str_hdr[95:64], w0 + 32'd4);
		expect32("every write of the stream one whole line in its place", dut.hps.n_str_bad, 32'd0);
`else
		expect1("SHELL_CAPS bit 12 (no audio ring)", d[12], 1'b0);
`endif
	end
endtask

task automatic video_path;
	integer a0, f0, w, v0, o0;
	begin
		$display("top_tb: the video path");
		rd(CAPS, d);         expect32("SHELL_CAPS with the video macro (pair, DDR, HDMI, audio, HDMI_CTL, PCLK, SI5332, SAVE)",
		                                       d & ~32'h0000_1600, 32'h99F);   // 9, 10 and 12: rate_page, uart_page, stream_path
		expect1("rst_f2s released after the release", dut.rst_f2s, 1'b0);
		// a small mode on pll_pix's clock (0x20, words 0-7): 64x32 active in 88x40, 23.7 us a frame
		cmd(16'h0020, 8, {32'd0, 16'd64, 16'd8, 16'd8, 16'd8, 16'd32, 16'd2, 16'd2, 16'd4});
		// the config word (Main's first command, which starts ascal's output) with hdmi_audio_96k (bit 6) set: the
		// fixed ADV7513 table is 48 kHz, so audio_out stays at 48 kHz
		cmd(16'h0001, 1, {144'd0, 16'h0040});
		expect1("hdmi_audio_96k set: audio_out's sample_rate stays 48 kHz (0)", dut.sys_top.audio_out.sample_rate, 1'b0);
		cmd(16'h001E, 8, {32'd0, 128'd0});      // the core's status, 0, as Main sends it (the core's aspect ratio follows)
		wr(DDRC, 32'd1);
		// DDR_STAT: ram2 (ddr_svc on clk_audio) open; ram1 open only where DDRAM_CLK runs (DE25_TB_RAMCLK: v100), the
		// Template ties it to 0; no rerr, no oob
		frames(2);
		rd(SH + 'h1C, d);
		expect32("DDR_STAT after release: oob count", {16'd0, d[15:0]}, 32'd0);
		expect1("DDR_STAT after release: rerr", d[16], 1'b0);
`ifdef DE25_TB_RAMCLK
		expect1("DDR_STAT after release: ram1 open (DDRAM_CLK running)", d[17], 1'b1);
`else
		expect1("DDR_STAT after release: ram1 closed (the Template ties DDRAM_CLK to 0)", d[17], 1'b0);
`endif
		expect1("DDR_STAT after release: ram2 open", d[18], 1'b1);
		// the PLLs: locked, never lost, given up or recalibrated; the master has run (pll_audio's and pll_pix's lock too)
		expect32("DDR_STAT: bits 31:19", {19'd0, d[31:19]}, 32'h0000_00E1);
		// CTRL 0: the core's picture (the small frame) through ascal's scratch reaches the pins
		w = 0; hd_clear;
		while (!(hd_other > 0 && dut.hps.n_aw_scr > 0) && w < 120) begin hd_clear; frames(1); w = w + 1; end
		if (hd_other > 0 && dut.hps.n_aw_scr > 0)
			$display("  ok with CTRL 0 the core's picture reaches the pins (%0d of %0d DE pixels lit, %0d scratch writes)",
			         hd_other, hd_px, dut.hps.n_aw_scr);
		else begin $display("FAIL the core's picture: %0d of %0d DE pixels lit, %0d scratch writes", hd_other, hd_px,
		                    dut.hps.n_aw_scr); fails = fails + 1; end
		// the scratch bound: with the block's ownership forced on and CTRL 0, ascal reads its scratch, all three
		// buffers in turn, and the block takes none of those reads for its own
		force dut.sys_top.fb_scan.own_s = 1'b1;
		w = 0;
		while (!(cls_b0 > 0 && cls_b1 > 0 && cls_b2 > 0) && w < 200) begin frames(1); w = w + 1; end
		release dut.sys_top.fb_scan.own_s;
		if (cls_b0 > 0 && cls_b1 > 0 && cls_b2 > 0 && cls_bad == 0)
			$display("  ok owned, ascal's reads of its three buffers (%0d, %0d, %0d) are not the block's", cls_b0, cls_b1,
			         cls_b2);
		else begin
			$display("FAIL the scratch bound: buffer reads %0d %0d %0d, %0d misclassified cycles", cls_b0, cls_b1, cls_b2,
			         cls_bad);
			fails = fails + 1;
		end
		// a 16x8 framebuffer at BASE's reset value, stride 256
		wr(FB + 'h14, 32'd16); wr(FB + 'h18, 32'd8); wr(FB + 'h1C, 32'd256);
		dut.hps.fb_lo = 40'h00_A000_1000; dut.hps.fb_stride = 256; dut.hps.fb_h = 8;
		frames(2);
		rd(FB + 'h24, d);    expect1("FB STATUS idle before CTRL (ascal reads its scratch only)", d[2], 1'b1);
		expect32("no framebuffer read before CTRL", n_vfb, 32'd0);
		wr(FB + 'h08, 32'd1);
		rd(FB + 'h24, d);    expect1("FB STATUS still idle until the frame boundary", d[2], 1'b1);
		frames(1);
		rd(FB + 'h24, d);
		expect1("FB STATUS accepted after the boundary", d[3], 1'b1);
		expect1("FB STATUS not idle after the boundary", d[2], 1'b0);
		expect32("FB STATUS scale", {29'd0, d[6:4]}, 32'd0);
		frames(4);
		cmd40("0x40, the scan-out block's framebuffer", 1'b1);
		hd_clear; frames(2);
		if (dut.hps.n_ar_fb > 0 && dut.hps.ar_fb_min == 40'h00_A000_1000)
			$display("  ok the framebuffer stream reaches F2SDRAM at the CPU address BASE names (%0d reads, first 0x%010h)",
			         dut.hps.n_ar_fb, dut.hps.ar_fb_min);
		else begin $display("FAIL framebuffer reads %0d, lowest 0x%010h (BASE 0x00A0001000)", dut.hps.n_ar_fb, dut.hps.ar_fb_min); fails = fails + 1; end
		if (hd_c0 > 0 && hd_c1 > 0 && hd_sw == 0 && hd_other == 0)
			$display("  ok the HDMI pins show the framebuffer (XRGB8888, R in 23:16): %0d + %0d of %0d DE pixels, none swapped",
			         hd_c0, hd_c1, hd_px);
		else begin
			$display("FAIL HDMI pixels: %0d DE, %0d c0, %0d c1, %0d R/B-swapped, %0d black, %0d other", hd_px, hd_c0, hd_c1,
			         hd_sw, hd_zero, hd_other);
			fails = fails + 1;
		end
		// CTRL 0: idle only once the block's framebuffer reads have stopped, and none after. First the reads are kept
		// going (the block's word on clk_sys held, so ascal keeps reading the frame at BASE): idle stays 0
		force dut.sys_top.fb_scan.sys_en = 1'b1; force dut.sys_top.fb_scan.own_lwx = 1'b1;
		wr(FB + 'h08, 32'd0);
		a0 = n_vfb;
		frames(6);
		rd(FB + 'h24, d);
		if (!d[2] && !d[3] && n_vfb > a0)
			$display("  ok FB STATUS not idle while the framebuffer is still read (%0d reads in 6 frames after CTRL 0)",
			         n_vfb - a0);
		else begin
			$display("FAIL FB STATUS while ascal still reads the framebuffer after CTRL 0: idle %b accepted %b, %0d reads",
			         d[2], d[3], n_vfb - a0);
			fails = fails + 1;
		end
		release dut.sys_top.fb_scan.sys_en; release dut.sys_top.fb_scan.own_lwx;
		w = 0; d = 0;
		while (!d[2] && w < 40) begin frames(1); rd(FB + 'h24, d); w = w + 1; end
		a0 = n_vfb;
		frames(3);
		if (d[2] && n_vfb == a0)
			$display("  ok FB STATUS idle %0d frames after CTRL 0, and no framebuffer read after it", w);
		else begin $display("FAIL idle %b after %0d frames; framebuffer reads %0d then %0d", d[2], w, a0, n_vfb); fails = fails + 1; end
		// 0x2F (SetFbuf) is accepted and ignored: LFB_EN set, no framebuffer
		cmd(16'h002F, 10, {16'h8016, 16'h1000, 16'hA000, 16'd16, 16'd8, 16'd0, 16'd63, 16'd0, 16'd31, 16'd256});
		frames(3);
		expect32("0x2F ignored: no framebuffer read", n_vfb, a0);
		expect1("0x2F ignored: ascal's FB_EN", dut.sys_top.FB_EN, 1'b0);
		// a core's own MISTER_FB framebuffer (emu's fb_en and FB words, forced: the Template has none) read while the
		// block hands over: CTRL 1 then 0 with fb_en set; the core's reads go on and idle still rises
		force dut.sys_top.fb_en = 1'b1; force dut.sys_top.fb_fmt = 5'b10110; force dut.sys_top.fb_base = 32'h2000_2000;
		force dut.sys_top.fb_width = 12'd16; force dut.sys_top.fb_height = 12'd8; force dut.sys_top.fb_stride = 14'd256;
		dut.hps.fb_alt = 40'h00_A000_2000;
		wr(FB + 'h08, 32'd1); frames(3);
		rd(FB + 'h24, d);    expect1("with a core framebuffer too: the block's setting accepted", d[3], 1'b1);
		wr(FB + 'h08, 32'd0);
		w = 0; d = 0;
		while (!d[2] && w < 40) begin frames(1); rd(FB + 'h24, d); w = w + 1; end
		a0 = n_vfb; frames(3);
		if (d[2] && n_vfb > a0)
			$display("  ok FB STATUS idle %0d frames after CTRL 0 while the core's own framebuffer is read (%0d reads)",
			         w, n_vfb - a0);
		else begin
			$display("FAIL idle %b after %0d frames with the core's framebuffer read (%0d reads)", d[2], w, n_vfb - a0);
			fails = fails + 1;
		end
		// 0x40 with the core's framebuffer in FB_* (scan_en 0): words 2-7 non-zero, so a reply of 0 fails
		expect32("FB_* from emu's fb_* (FB_EN, FB_FMT, FB_WIDTH, FB_HEIGHT)",
		         {dut.sys_top.FB_EN, dut.sys_top.FB_FMT, dut.sys_top.FB_WIDTH, dut.sys_top.FB_HEIGHT},
		         {1'b1, 6'b010110, 12'd16, 12'd8});
		expect32("FB_BASE from emu's fb_base", dut.sys_top.FB_BASE, 32'h2000_2000);
		cmd40("0x40, the core's own framebuffer", 1'b0);
		release dut.sys_top.fb_en; release dut.sys_top.fb_fmt; release dut.sys_top.fb_base;
		release dut.sys_top.fb_width; release dut.sys_top.fb_height; release dut.sys_top.fb_stride;
		frames(3); dut.hps.fb_alt = 40'd0;
		// settings the block refuses, CTRL 1: each black, not accepted, no framebuffer read (the region is BASE ..
		// BASE + (HEIGHT + 1) x STRIDE + the line's fetch, DE25_TB_BURST: inside [0x9F80_0000, 0xC000_0000); this mode's
		// window, 32 lines for 8, is over three times the frame's height, so ascal reads line HEIGHT + 1)
		wr(FB + 'h08, 32'd1);
		refused("STRIDE below WIDTH x 4",              32'hA000_1000, 32'd0, 32'd16,   32'd8,    32'd0);
		refused("BASE_HI 1",                          32'hA000_1000, 32'd1, 32'd16,   32'd8,    32'd256);
		refused("BASE 0x7FFF_FF00 (below HPS DDR)",   32'h7FFF_FF00, 32'd0, 32'd16,   32'd8,    32'd256);
		refused("BASE 0x9000_0000 (below the scratch's end)", 32'h9000_0000, 32'd0, 32'd16, 32'd8, 32'd256);
		refused("BASE 0x9E10_0000 (inside ascal's scratch)", 32'h9E10_0000, 32'd0, 32'd16, 32'd8, 32'd256);
		refused("BASE 0xC000_0000 (above HPS DDR)",   32'hC000_0000, 32'd0, 32'd16,   32'd8,    32'd256);
		refused("a frame straddling 0xC000_0000",      32'hBFFF_FF00, 32'd0, 32'd16,   32'd8,    32'd256);
		refused("one step past the top",              TOPB + 32'd256, 32'd0, 32'd16,   32'd8,    32'd256);
		refused("WIDTH 1921",                         32'hA000_1000, 32'd0, 32'd1921, 32'd8,    32'd7936);
		refused("HEIGHT 1081",                        32'hA000_1000, 32'd0, 32'd16,   32'd1081, 32'd256);
		// a frame ending exactly at the top (BASE + 9 x 256 + DE25_TB_BURST = 0xC000_0000): accepted, read, oob unmoved
		rd(SH + 'h1C, d); o0 = d[15:0];
		dut.hps.fb_alt = {8'd0, TOPB};
		wr(FB + 'h0C, TOPB); wr(FB + 'h14, 32'd16); wr(FB + 'h18, 32'd8); wr(FB + 'h1C, 32'd256);
		frames(2); v0 = n_vfb; frames(4);
		rd(FB + 'h24, d); f0 = d[3];
		rd(SH + 'h1C, d);
		if (f0 && n_vfb > v0 && d[15:0] == o0)
			$display("  ok a frame ending exactly at 0xC000_0000: accepted, read (%0d), oob unmoved", n_vfb - v0);
		else begin
			$display("FAIL the frame ending at the top: accepted %b, %0d reads, oob %0d then %0d", f0, n_vfb - v0, o0, d[15:0]);
			fails = fails + 1;
		end
		wr(FB + 'h0C, 32'hA000_1000); frames(3); dut.hps.fb_alt = 40'd0;
		stream_path(32'hA000_1000, 12'd16, 12'd8, 14'd256);
		// RUN 0 with the stream on: SHELL_STAT.ddr_idle, then nothing reaches F2SDRAM
		a0 = dut.hps.n_ar_fb; frames(2);
		if (dut.hps.n_ar_fb > a0) $display("  ok the stream is back (%0d reads)", dut.hps.n_ar_fb - a0);
		else begin $display("FAIL the stream did not come back"); fails = fails + 1; end
		rd(STAT, d);         expect1("SHELL_STAT.ddr_idle while RUN", d[1], 1'b0);
		wr(DDRC, 32'd0);
		w = 0; d = 0;
		while (!d[1] && w < 200) begin rd(STAT, d); w = w + 1; end
		expect1("SHELL_STAT.ddr_idle after RUN 0", d[1], 1'b1);
		a0 = dut.hps.n_ar; f0 = dut.hps.n_aw;
		frames(3);
		if (dut.hps.n_ar == a0 && dut.hps.n_aw == f0) $display("  ok RUN 0: no AR and no AW after idle (%0d reads)", w);
		else begin $display("FAIL RUN 0: %0d AR and %0d AW after idle", dut.hps.n_ar - a0, dut.hps.n_aw - f0); fails = fails + 1; end
		wr(DDRC, 32'd1);
		frames(2);
		if (dut.hps.n_ar > a0) $display("  ok RUN 1 again: the stream resumes");
		else begin $display("FAIL RUN 1 again: no read"); fails = fails + 1; end
		// the scratch rule: every write in ascal's scratch (and some, the core's picture), every read in it or in the
		// framebuffer (+ one line)
		if (dut.hps.n_aw_bad == 0 && dut.hps.n_ar_bad == 0 && dut.hps.n_aw_scr > 0 && dut.hps.n_ar_scr > 0)
			$display("  ok every F2SDRAM write in the scratch region (%0d) and every read in it or the framebuffer (%0d + %0d)",
			         dut.hps.n_aw_scr, dut.hps.n_ar_scr, dut.hps.n_ar_fb);
		else begin
			$display("FAIL the scratch rule: %0d writes and %0d reads outside, %0d writes and %0d reads in the scratch",
			         dut.hps.n_aw_bad, dut.hps.n_ar_bad, dut.hps.n_aw_scr, dut.hps.n_ar_scr);
			fails = fails + 1;
		end
		expect32("every taken boundary found the word's crossing free (x_act busy)", x_act_busy, 32'd0);
		expect32("every vbuf cycle classified as the bench classifies it (fb_rd)", cls_bad, 32'd0);
		if (f2s_rst_n > 1000 && f2s_rst_bad == 0)
			$display("  ok the F2SDRAM port: pll_ddr's free clock and its own reset cell at every edge (%0d)", f2s_rst_n);
		else begin $display("FAIL the F2SDRAM port's clock or reset differs at %0d of %0d clk_ddr_f edges", f2s_rst_bad,
		                    f2s_rst_n); fails = fails + 1; end
`ifdef DE25_TB_RAMCLK
		// an out-of-window DDRAM read: oob counts it in DDR_STAT, and STATUS bit 1 (read error) sets, W1C clears it
		wr(FB + 'h24, 32'd2);
		rd(SH + 'h1C, d); o0 = d[15:0];
		ram1_read_outside;
		frames(2);
		rd(SH + 'h1C, d);
		if (d[15:0] == o0 + 1 && !d[16]) $display("  ok DDR_STAT counts an out-of-window DDRAM read (oob %0d), no rerr", d[15:0]);
		else begin $display("FAIL DDR_STAT after an out-of-window DDRAM read: 0x%08h (oob was %0d)", d, o0); fails = fails + 1; end
		rd(FB + 'h24, d);    expect1("an out-of-window read: STATUS read error (bit 1)", d[1], 1'b1);
		wr(FB + 'h24, 32'd2);
		rd(FB + 'h24, d);    expect1("STATUS bit 1 after its W1C", d[1], 1'b0);
`endif
		// one read burst answered SLVERR: ddr_axi4's rerr, in STATUS bit 1 and DDR_STAT bit 16
		wr(FB + 'h24, 32'd2);
		dut.hps.slverr_arm = 1'b1;
		w = 0; while (dut.hps.n_slverr == 0 && w < 100) begin frames(1); w = w + 1; end
		frames(2);
		rd(FB + 'h24, d);    expect1("a SLVERR read: STATUS read error (bit 1)", d[1], 1'b1);
		rd(SH + 'h1C, d);    expect1("a SLVERR read: DDR_STAT rerr (bit 16)", d[16], 1'b1);
		// the transmitter's table walk, with no ADV7513 on the bench: done, and NACKed (64 entries at 2 MHz with
		// Standard-mode START and STOP steps: 64 x 512 clk_audio cycles, 1.33 ms)
		w = 0; d = 0;
		while (!d[7] && w < 1000) begin #2000; rd(FB + 'h24, d); w = w + 1; end
		expect1("FB STATUS 7: the ADV7513 table walked", d[7], 1'b1);
`ifdef DE25_TB_ADV
		expect1("FB STATUS 8: not NACKed (the bench's ADV7513 ACKs)", d[8], 1'b0);
		if (adv.nw == 54 && adv.perr == 0 && adv.wlog[0] == 16'h98_03 && adv.wlog[38] == 16'hBA_60 && adv.wlog[53] == 16'hAF_06)
			$display("  ok the ADV7513 took the whole table once: %0d register writes, 0x98=03 first, 0xBA=60, 0xAF=06 last",
			         adv.nw);
		else begin
			$display("FAIL the ADV7513 writes: %0d (%0d protocol errors), first %04h, 38th %04h, last %04h", adv.nw, adv.perr,
			         adv.wlog[0], adv.wlog[38], adv.wlog[53]);
			fails = fails + 1;
		end
		// HDMI_ST (word 10) once the readback after the walk has crossed: WALKS 1, VALID, the three registers
		w = 0; d = 0;
		while ((d[31:28] != 4'd1 || d[27]) && w < 400) begin #2000; rd(FB + 'h28, d); w = w + 1; end
		expect32("FB HDMI_ST after the walk: WALKS 1, VALID, 0x9E/0x3E/0x42 = 10/40/60", d, 32'h1110_4060);
		rd(FB + 'h20, d);    expect32("FB HDMI_CTL: 0xBA's value 0x60 from reset", d, 32'h0000_0060);
`else
		expect1("FB STATUS 8: NACKed (no ADV7513 on the bench)", d[8], 1'b1);
		w = 0; d = 0;
		while ((d[31:28] != 4'd1 || d[27]) && w < 400) begin #2000; rd(FB + 'h28, d); w = w + 1; end
		expect32("FB HDMI_ST with no chip: WALKS 1, WALK_NACK, READ_NACK, not VALID, bytes 0", d, 32'h1600_0000);
`endif
		// hps_io's clk_100 slot is clk_ddr
		if (clk100_edges > 0) $display("  ok hps_io's clk_100 slot (HPS_BUS[43]) is clk_ddr (%0d edges)", clk100_edges);
		else begin $display("FAIL hps_io's clk_100 slot does not run"); fails = fails + 1; end
		expect1("pll_pix locked (LED)", dut.sys_top.led_locked, 1'b1);
		if (hd_lat_n > 1000 && hd_lat_bad == 0)
			$display("  ok the HDMI pins are de25_hdmi_out's input two pixel clocks later (%0d clocks)", hd_lat_n);
		else begin $display("FAIL HDMI pixel latency: %0d of %0d clocks differ from the input two clocks earlier",
		                    hd_lat_bad, hd_lat_n); fails = fails + 1; end
		if (hd_txclk_n > 1000 && hd_txclk_bad == 0)
			$display("  ok HDMI_TX_CLK rises %0d ps after each pixel-clock rising edge (%0d edges)", `DE25_PIX_TX_PS, hd_txclk_n);
		else begin $display("FAIL HDMI_TX_CLK: %0d of %0d rising edges not %0d ps after the pixel clock's", hd_txclk_bad,
		                    hd_txclk_n, `DE25_PIX_TX_PS); fails = fails + 1; end
	end
endtask
`endif

// SAVE_STAT (docs/DE25.md): the Template leaves hps_io's save_idle open, so nothing is known; then the bench drives it
task save_stat;   // static: a procedural force
	begin
		rd(SAVE, d);        expect32("SAVE_STAT with save_idle open: not known, changed", d, 32'd1);
		wr(SAVE, 32'd1);    #1000000;
		rd(SAVE, d);        expect32("SAVE_STAT with save_idle open, after a clear", d, 32'd1);
		force dut.sys_top.emu.hps_io.save_idle = 1'b1;   #1000000;
		rd(SAVE, d);        expect32("SAVE_STAT of a core that reports: known, changed", d, 32'd3);
		wr(SAVE, 32'd0);    #1000000;
		rd(SAVE, d);        expect32("SAVE_STAT after a store of 0", d, 32'd3);
		wr(SAVE, 32'd1);    #1000000;
		rd(SAVE, d);        expect32("SAVE_STAT after a store of 1: unchanged", d, 32'd2);
		force dut.sys_top.reset_req = 1'b1;   #1000000;   release dut.sys_top.reset_req;   dut.sys_top.reset_req = 1'b0;   #1000000;
		rd(SAVE, d);        expect32("SAVE_STAT through a core reset: unchanged", d, 32'd2);
		@(negedge dut.sys_top.clk_sys) force dut.sys_top.emu.hps_io.save_idle = 1'b0;
		@(negedge dut.sys_top.clk_sys) force dut.sys_top.emu.hps_io.save_idle = 1'b1;
		#1000000;
		rd(SAVE, d);        expect32("SAVE_STAT after one write of one clk_sys cycle", d, 32'd3);
		release dut.sys_top.emu.hps_io.save_idle;
	end
endtask

// steps 5 and 7: the I/O view, then CONF_STR read whole over the handshake
// ---- the PAD block (docs/LW_BRIDGE.md; sys/lw_pad.sv): a store at PAD + (opcode << 10) + (index << 2) ----
localparam [28:0] PAD = 29'h8_0000, OPEN = 29'h4_002C;   // the directory's entry 0 OFFSET 0x40000, window-relative
function automatic [28:0] pad_a(input [7:0] op, input [7:0] idx); pad_a = PAD + {op, 10'd0} + {idx, 2'd0}; endfunction
// hps_io's LW write arm, on clk_sys: each store that reaches the core
integer n_padwe = 0, n_padwe_pre = 0;
always @(posedge dut.sys_top.clk_sys) if (dut.sys_top.emu.hps_io.lw_we === 1'b1) n_padwe = n_padwe + 1;
// the host enable as the host takes it: the key, then OPEN polled until the PAD entry's bit (0) is set
task automatic host_enable(input string pass);
	integer w;
	begin
		wr(WIN + 'h18, 32'h4C57_0001);
		w = 0; d = 0;
		while (!d[0] && w < 100) begin rd(OPEN, d); w = w + 1; end
		expect1({pass, "OPEN bit 0 (PAD) after the key"}, d[0], 1'b1);
		rd(WIN + 'h18, d); expect1({pass, "ENABLE.en after the key"}, d[31], 1'b1);
		rd(GPI, d);        expect1({pass, "GPI[22] host enable held"}, d[22], 1'b1);
	end
endtask
// a digital pad store that must reach joystick_0 on clk_sys, by one LW write arm pulse
task automatic pad_lands(input string what, input [7:0] op, input [7:0] idx, input [31:0] v);
	integer w, p0;
	reg ok;
	begin
		p0 = n_padwe;
		wr(pad_a(op, idx), v);
		w = 0; ok = 0;
		while (!ok && w < 2000) begin
			@(posedge dut.sys_top.clk_sys); w = w + 1;
			ok = (op == 8'h02) ? dut.sys_top.emu.hps_io.joystick_0 === v :
			                     dut.sys_top.emu.hps_io.joystick_l_analog_0 === v[15:0];
		end
		repeat (50) @(posedge dut.sys_top.clk_sys);
		if (ok && n_padwe == p0 + 1) $display("  ok %s: 0x%08h at the core in %0d clk_sys cycles, one store", what, v, w);
		else begin
			$display("FAIL %s: joystick_0 0x%08h, analog_l_0 0x%04h, %0d stores at hps_io (want 0x%08h, 1)", what,
			         dut.sys_top.emu.hps_io.joystick_0, dut.sys_top.emu.hps_io.joystick_l_analog_0, n_padwe - p0, v);
			fails = fails + 1;
		end
	end
endtask
// a pad store that must change nothing at the core
task automatic pad_dropped(input string what, input [31:0] v);
	integer p0;
	reg [31:0] j0;
	begin
		p0 = n_padwe; j0 = dut.sys_top.emu.hps_io.joystick_0;
		wr(pad_a(8'h02, 8'd0), v);
		repeat (300) @(posedge CLOCK2_50);
		if (n_padwe == p0 && dut.sys_top.emu.hps_io.joystick_0 === j0)
			$display("  ok %s: answered, nothing reached the core", what);
		else begin
			$display("FAIL %s: %0d stores at hps_io, joystick_0 0x%08h (was 0x%08h)", what, n_padwe - p0,
			         dut.sys_top.emu.hps_io.joystick_0, j0);
			fails = fails + 1;
		end
	end
endtask
// 0x46 (analog triggers) and 0x45 (force feedback: the Template's FFB is 0, so it answers 0) over the pair, as Main
// sends them; the time is this bench's bus, not a board's
task automatic joy_cmds;
	realtime t0, t1;
	begin
		t0 = $realtime;
		spi_w(IOVIEW | UIO, 16'h0046, r); spi_w(IOVIEW | UIO, 16'h0002, r); spi_w(IOVIEW | UIO, 16'hA15E, r);
		wr(GPO, IOVIEW);
		t1 = $realtime;
		repeat (50) @(posedge dut.sys_top.clk_sys);
		expect32("0x46 player 2 over the pair: {rt, lt} at hps_io", {16'd0, dut.sys_top.emu.hps_io.joystick_rt_analog_2,
		         dut.sys_top.emu.hps_io.joystick_lt_analog_2}, 32'h0000_A15E);
		$display("  note 0x46: three words in %0t", t1 - t0);
		spi_w(IOVIEW | UIO, 16'h0045, r);
		wr(GPO, IOVIEW);
		expect32("0x45 over the pair, FFB=0: the header", {16'd0, r}, 32'd0);
	end
endtask

// the pads after the enable: two digital values, a stick, and a pad store between a pair word and its strobe
task automatic pad_path;
	reg [31:0] g;
	integer n;
	begin
		$display("top_tb: the PAD block");
		// joystick_0 values clear of bits 4 and 5 (the Template's "Colour" and "Read block" buttons)
		pad_lands("a digital pad store (0x02, index 0)", 8'h02, 8'd0, 32'h0000_00C3);
		pad_lands("a second value replaces it", 8'h02, 8'd0, 32'h0000_0A0C);
		pad_lands("a left-stick store (0x1A, index 0) at joystick_l_analog_0", 8'h1A, 8'd0, 32'h0000_7F81);
		// a pair word (CONF_STR's command 0x14) and a pad store in flight together
		n0 = n_padwe;
		wr(GPO, IOVIEW | UIO | 16'h0014);
		wr(pad_a(8'h02, 8'd0), 32'h0000_C003);
		wr(GPO, IOVIEW | UIO | 16'h0014 | STROBE);
		n = 0; g = 0;
		while (!g[17] && n <= 1000) begin rd(GPI, g); n = n + 1; end
		wr(GPO, IOVIEW | UIO | 16'h0014);
		while (g[17] && n <= 2000) begin rd(GPI, g); n = n + 1; end
		spi_w(IOVIEW | UIO, 16'h0000, r);
		wr(GPO, IOVIEW);
		cs = dut.sys_top.emu.hps_io.CONF_STR; strlen = dut.sys_top.emu.hps_io.STRLEN;
		repeat (50) @(posedge dut.sys_top.clk_sys);
		if (n <= 2000 && r[7:0] === cs[(strlen - 1) * 8 +: 8] && dut.sys_top.emu.hps_io.joystick_0 === 32'h0000_C003 &&
		    n_padwe == n0 + 1)
			$display("  ok a pad store between a pair word and its strobe: both complete (CONF_STR byte 1 0x%02h)", r[7:0]);
		else begin
			$display("FAIL the pair word and the pad store together: %0d reads, byte 0x%02h, joystick_0 0x%08h, %0d stores",
			         n, r[7:0], dut.sys_top.emu.hps_io.joystick_0, n_padwe - n0);
			fails = fails + 1;
		end
		joy_cmds;
		rd(PSTAT, d);
		expect1("with the pad traffic: PAIR_STAT overflow", d[0], 1'b0);
		expect32("with the pad traffic: PAIR_STAT overflow count", {16'd0, d[31:16]}, 32'd0);
	end
endtask

// the boot firmware's bridge enable (hps_subsys_bfm's load_handshake): no timeout, the flush within its bound
task automatic fw_handshake(input string pass);
	integer to, fc;
	begin
		dut.hps.load_handshake(to, fc);
		if (to == 0)
			$display("  ok %sthe firmware's handshake (fpgahsreq/ack, the F2SDRAM flush, the deassert) completes, flush in %0d cycles",
			         pass, fc);
		else begin $display("FAIL %sthe firmware's handshake: %0d timeouts", pass, to); fails = fails + 1; end
	end
endtask

task automatic io_view_and_conf_str(input string pass);
	begin
		wr(GPO, IOVIEW);
		rd(GPO, d);     expect32({pass, "GPO reads back"}, d, IOVIEW);
		rd(STATUS, d);  expect1({pass, "STATUS bit 1 (~GPI[31])"}, d[1], 1'b1);
		strlen = dut.sys_top.emu.hps_io.STRLEN;
		cs = dut.sys_top.emu.hps_io.CONF_STR;
		spi_w(IOVIEW | UIO, 16'h0014, r);
		bad = 0; fld = 0; f1 = 0; f1n = 0;
		for (k = 1; k <= strlen + 1; k = k + 1) begin
			spi_w(IOVIEW | UIO, 16'h0000, r);
			if (r[7:0] == ";") fld = fld + 1;
			else if (fld == 1 && f1n < 32) begin f1 = {f1[8*31-1:0], r[7:0]}; f1n = f1n + 1; end
			if (r[7:0] !== (k <= strlen ? cs[(strlen - k) * 8 +: 8] : 8'h00)) begin
				if (bad < 5) $display("FAIL %sCONF_STR byte %0d: 0x%02h, expected 0x%02h", pass, k, r[7:0],
				                      k <= strlen ? cs[(strlen - k) * 8 +: 8] : 8'h00);
				bad = bad + 1;
			end
		end
		wr(GPO, IOVIEW);
		if (bad) fails = fails + 1;
		else $display("  ok %sCONF_STR read whole over the handshake: %0d bytes, then 0", pass, strlen);
		// the host's discovery token: field 1 (comma-separated) carries AXI:40000:80000:LW
		if (f1n == 19 && f1[8*19-1:0] == "AXI:40000:80000:LW,")
			$display("  ok %sCONF_STR field 1, as read: \"%0s\" (the LW window's token)", pass, f1[8*19-1:0]);
		else begin
			$display("FAIL %sCONF_STR field 1 as read (%0d bytes): \"%0s\", not AXI:40000:80000:LW,", pass, f1n, f1);
			fails = fails + 1;
		end
		rd(PSTAT, d);
		expect1({pass, "PAIR_STAT overflow"}, d[0], 1'b0);
		expect32({pass, "PAIR_STAT overflow count"}, {16'd0, d[31:16]}, 32'd0);
	end
endtask

// a host that sends a mount and a download at once: clk_sys cycles of either at the core, and those under RESET
integer mnt_n = 0, mnt_rst = 0, dl_n = 0, dl_rst = 0;
always @(posedge dut.sys_top.clk_sys) begin
	if (|dut.sys_top.emu.hps_io.img_mounted === 1'b1) begin
		mnt_n = mnt_n + 1; if (dut.sys_top.reset !== 1'b0) mnt_rst = mnt_rst + 1;
	end
	if (dut.sys_top.emu.hps_io.ioctl_download === 1'b1) begin
		dl_n = dl_n + 1; if (dut.sys_top.reset !== 1'b0) dl_rst = dl_rst + 1;
	end
end
task automatic send_at_once(input string pass);
	reg [31:0] g, b;
	reg [15:0] r;
	begin
		mnt_n = 0; mnt_rst = 0; dl_n = 0; dl_rst = 0;
		rd(GPO, g); b = g | IOVIEW;
		wr(GPO, b);
		spi_w(b | UIO, 16'h001C, r); spi_w(b | UIO, 16'h0001, r); wr(GPO, b);
		expect1({pass, "a mount sent at once reaches hps_io"}, mnt_n > 0, 1'b1);
		expect32({pass, "its clk_sys cycles under the core's RESET"}, mnt_rst, 32'd0);
`ifndef MISTER_OCRAM_FIO   // with the download player the serial command is not the lane in use
		spi_w(b | FIO, 16'h0053, r); spi_w(b | FIO, 16'h0001, r); wr(GPO, b); repeat (20) @(posedge CLOCK2_50);
		spi_w(b | FIO, 16'h0053, r); spi_w(b | FIO, 16'h0000, r); wr(GPO, b);
		expect1({pass, "a download sent at once reaches hps_io"}, dl_n > 0, 1'b1);
		expect32({pass, "its clk_sys cycles under the core's RESET"}, dl_rst, 32'd0);
`endif
		wr(GPO, g);
	end
endtask

task automatic release_fabric(input string pass);
	begin
		wr(FCTRL, 32'd1);
		n0 = 0; d = 0;
		while (!d[2]) begin
			rd(STAT, d); n0 = n0 + 1;
			if (n0 > 2000) begin $display("FAIL %sSHELL_STAT.released never set", pass); $finish(1); end
		end
		$display("  ok %sSHELL_STAT.released after the RELEASE store (%0d reads)", pass, n0);
		// the first access after SHELL_STAT.released reads 1 is served by the window (its domain is out of reset)
		rd(WIN + 'h00, d); expect32({pass, "the window answers the first access after STAT.released"}, d, 32'h5244574C);
		send_at_once(pass);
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
`ifdef MISTER_DE25_VIDEO
		// pll_ddr's free clock: its two resets (the port's, ddr_axi4's) asserted and gate_ddr shut, whatever woke
		if ({dut.sys_top.rst_port, dut.sys_top.rst_ddr} !== 2'b11 || dut.sys_top.gate_ddr.ena !== 1'b0) begin
			if (pre_bad < 3) $display("FAIL before ninit_done falls (%0t ps): rst_port %b, rst_ddr %b, gate_ddr %b",
			    $time, dut.sys_top.rst_port, dut.sys_top.rst_ddr, dut.sys_top.gate_ddr.ena);
			pre_bad = pre_bad + 1;
		end
`endif
		#7.3;
	end
end

// hps_io's clk_100 slot (HPS_BUS[43]): tied low without the video macro (the counts read 0 below), clk_ddr with it
integer clk100_edges = 0;
always @(posedge dut.sys_top.emu.hps_io.HPS_BUS[43]) clk100_edges = clk100_edges + 1;

// GPI[24] is the firewall's write-machine idle, cycle for cycle (and it must be seen busy at least once)
integer gpi24_bad = 0, gpi24_busy = 0;
always @(posedge dut.clk_br) if (dut.rst_br === 1'b0) begin
	if (dut.sys_top.gp_in_lw[24] !== dut.sys_top.lw_idle_w) gpi24_bad = gpi24_bad + 1;
	if (dut.sys_top.lw_idle_w === 1'b0) gpi24_busy = gpi24_busy + 1;
end

// the serial page (docs/DE25-UART.md): present or absent, the core's idle pins, and with the macro a byte in loopback
localparam [28:0] SER = 29'h1_8000;
task automatic uart_page;
	reg [31:0] d;
	begin
		rd(CAPS, d);
		expect1("the core's UART_RXD, CTS and DSR idle high", &{dut.sys_top.uart_rxd, dut.sys_top.uart_cts_n, dut.sys_top.uart_dsr_n}, 1'b1);
`ifdef MISTER_DE25_UART
		expect1("SHELL_CAPS bit 10 (the serial port)", d[10], 1'b1);
		rd(SER + 'h800, d); expect32("the serial page's ID", d, 32'h5452_4155);
		wr(SER + 'h01C, 32'h5A); rd(SER + 'h01C, d); expect32("SCR", d, 32'h5A);
		wr(SER + 'h00C, 32'h83); wr(SER + 'h000, 32'd1); wr(SER + 'h004, 32'd0); wr(SER + 'h00C, 32'h03);   // D 1, 8N1
		wr(SER + 'h008, 32'h07); wr(SER + 'h010, 32'h10); wr(SER + 'h004, 32'h01);   // FIFOs on, loopback, receive interrupt
		rd(SER + 'h018, d);
		expect1("f2h_irq[22] before the byte", dut.f2h_irq[22], 1'b0);
		wr(SER + 'h000, 32'hC5);
		repeat (120) @(posedge CLOCK2_50);
		expect1("f2h_irq[22] with the byte received", dut.f2h_irq[22], 1'b1);
		rd(SER + 'h000, d); expect32("the byte in loopback", d, 32'hC5);
		rd(SER + 'h014, d); expect32("LSR after it", d, 32'h60);
		expect1("f2h_irq[22] after the read", dut.f2h_irq[22], 1'b0);
		rd(SER + 'h800 + (29'd1 << 21), d); expect32("2 MiB above the page", d, 32'hDEADBEEF);
`else
		expect1("SHELL_CAPS bit 10 (no serial port)", d[10], 1'b0);
		rd(SER + 'h800, d); expect32("the serial page, not built", d, 32'hDEADBEEF);
`endif
	end
endtask

// the clock-rate page (docs/DE25-RATES.md): absent, or with MISTER_DE25_RATES (_BENCH) its words, its bench word, the
// one-PLL-at-a-time grant and the guard's sight of the core's claim. The Template's emu drives no RATE_*: forced here.
localparam [28:0] RATE = 29'h1_5000;
`ifdef MISTER_DE25_RATES
integer rate_lost = 0;                 // cycles a standing claim was not seen by pll_ddr's guard
reg     rate_watch = 1'b0;
initial begin
	force dut.sys_top.rate_req  = 1'b0;
	force dut.sys_top.rate_stat = {32'h7070_0007, 32'h6060_0006, 32'h5050_0005, 32'h4040_0004, 32'h3030_0003, 32'h2020_0002, 32'h1010_0001};
end
always @(posedge dut.clk_br) if (rate_watch && dut.sys_top.guard_own !== 1'b1) rate_lost = rate_lost + 1;
`endif
task rate_page;   // static: it forces
	reg [31:0] d, w0;
	integer    k, bad;
	begin
		rd(CAPS, d);
`ifdef MISTER_DE25_RATES
		expect1("SHELL_CAPS bit 9 (the clock rates)", d[9], 1'b1);
		rd(RATE, d); expect32("the rate page's MAGIC", d, 32'h5241_5445);
		bad = 0;
		for (k = 1; k < 8; k = k + 1) begin rd(RATE + 29'(4 * k), d); if (d !== k * 32'h1010_0000 + k) bad = bad + 1; end
		expect32("the rate page's words 1 to 7, wrong", bad, 32'd0);
		rd(WIN, w0);
		wr(RATE + 'h20, 32'hC0DE_1234); rd(RATE + 'h20, d); expect32("the bench word", d, 32'hC0DE_1234);
		expect32("the bench word at emu", dut.sys_top.rate_ctl, 32'hC0DE_1234);
		for (k = 0; k < 16; k = k + 1) if (k != 8) wr(RATE + 29'(4 * k), 32'hFFFF_FFFF);
		rd(FB + 'h14, d); expect32("FB WIDTH after stores to the rate page", d, 32'd640);
		rd(FB + 'h08, d); expect32("FB CTRL after stores to the rate page", d, 32'd0);
		rd(WIN + 'h18, d); expect1("the window's ENABLE after them", d[31], 1'b0);
		rd(RATE + (29'd1 << 21), d); expect32("2 MiB above the rate page", d, 32'hDEADBEEF);
		wr(RATE + 'h20, 32'd0);
		k = 0; while (dut.sys_top.pix_own !== 1'b0 && k < 20000) begin @(posedge CLOCK2_50); k = k + 1; end
		force dut.sys_top.rate_req = 1'b1;
		k = 0; while (dut.sys_top.rate_gnt !== 1'b1 && k < 200) begin @(posedge CLOCK2_50); k = k + 1; end
		expect1("the grant to a core's request", dut.sys_top.rate_gnt, 1'b1);
		expect1("pll_pix's sequencer held meanwhile", dut.sys_top.pix_hold, 1'b1);
		repeat (20) @(posedge CLOCK2_50);
		expect1("the claim at pll_ddr's guard", dut.sys_top.guard_own, 1'b1);
		force dut.sys_top.rate_req = 1'b0;
		repeat (20) @(posedge CLOCK2_50);
		expect1("the grant after it", dut.sys_top.rate_gnt, 1'b0);
		expect1("the guard's sight after it", dut.sys_top.guard_own, 1'b0);
`else
		expect1("SHELL_CAPS bit 9 (no clock rates)", d[9], 1'b0);
		rd(RATE, d); expect32("the clock-rate page, not built", d, 32'hDEADBEEF);
`endif
	end
endtask

// the f2h_irq map, the DE10's: bit 0 the HDMI vsync, bit 1 video_sync, bits 8..10 the LW lines
task irq_map;   // static: a procedural force may not name an automatic variable
	begin
		force dut.sys_top.hdmi_tx_vs = 1'b0;
		force dut.sys_top.video_sync = 1'b0;
		force dut.sys_top.lw_lines = 3'd0;
`ifdef MISTER_DE25_UART
		force dut.sys_top.uart_irq = 1'b1; #1; irq_is("the serial port", 64'h40_0000);
		force dut.sys_top.uart_irq = 1'b0;
`endif
`ifdef MISTER_OCRAM
		force dut.sys_top.ocram_line = 1'b0;
		force dut.sys_top.ocram_mline = 1'b0;
`endif
		#1; irq_is("every source low", 64'd0);
		force dut.sys_top.hdmi_tx_vs = 1'b1; #1; irq_is("the HDMI vsync", 64'd1);
		force dut.sys_top.hdmi_tx_vs = 1'b0;
		force dut.sys_top.video_sync = 1'b1; #1; irq_is("video_sync", 64'd2);
		force dut.sys_top.video_sync = 1'b0;
		force dut.sys_top.lw_lines = 3'd1; #1; irq_is("LW line 0", 64'h100);
		force dut.sys_top.lw_lines = 3'd2; #1; irq_is("LW line 1", 64'h200);
		force dut.sys_top.lw_lines = 3'd4; #1; irq_is("LW line 2", 64'h400);
`ifdef MISTER_OCRAM
		force dut.sys_top.lw_lines = 3'd0;
		force dut.sys_top.ocram_line = 1'b1;  #1; irq_is("the OCRAM EVT line", 64'h800);
		force dut.sys_top.ocram_line = 1'b0;
		force dut.sys_top.ocram_mline = 1'b1; #1; irq_is("the OCRAM mark line", 64'h1000);
		release dut.sys_top.ocram_line;
		release dut.sys_top.ocram_mline;
`endif
`ifdef MISTER_DE25_UART
		release dut.sys_top.uart_irq;
`endif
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

`ifdef MISTER_OCRAM
// The OCRAM mailbox through the fpga2hps port (MISTER_OCRAM): GPI[26]; a hello as Main's host enable runs it (the page
// zeroed, RUN's rising store, ARMED, the nonce stored and echoed); then RUN dropped and the stop proof (C_HELLO STOP)
// before anything else, as a reconfiguration must; every transaction at the bench's OCRAM model legal and below 0x10000.
localparam [15:0] OC_H_HELLO = 16'h0000, OC_H_LINE = 16'h0008, OC_H_IDX3 = 16'h001C, OC_C_HELLO = 16'h0080;
localparam [31:0] OC_ARMED = 32'h4F43_0000, OC_STOP = 32'h5154_0000, OC_RUN = 32'h1000_0000;
task automatic oc_wait(input [31:0] want, input integer us, output integer ok);
	reg [31:0] v;
	integer n;
	begin
		ok = 0; n = 0;
		while (!ok && n < us * 10) begin
			dut.hps.ocram_peek(OC_C_HELLO, v);
			if (v === want) ok = 1; else begin #100; n = n + 1; end
		end
	end
endtask
task automatic ocram_zero;
	begin
		dut.hps.ocram_poke(OC_H_HELLO, 32'd0);
		dut.hps.ocram_poke(OC_H_LINE, 32'd0);
		dut.hps.ocram_poke(OC_H_IDX3, 32'd0);
		dut.hps.ocram_poke(OC_C_HELLO, 32'd0);
	end
endtask
// the warm reboot's watch: a port cycle out of reset while the master, still in its reset, holds a VALID (oc_stale),
// and the cycles the port is held past rst_f2s (oc_held)
reg     oc_watch = 1'b0;
integer oc_stale = 0, oc_held = 0, oc_n0 = 0;
always @(posedge dut.clk_f2h) if (oc_watch) begin
	if (dut.rst_f2h === 1'b0 && dut.sys_top.ocram_master.hrst_q === 1'b1 &&
	    (dut.ocram_awvalid | dut.ocram_wvalid | dut.ocram_arvalid) !== 1'b0) oc_stale = oc_stale + 1;
	if (dut.rst_f2h === 1'b1 && dut.rst_f2s === 1'b0) oc_held = oc_held + 1;
end
task automatic ocram_path;
	reg [31:0] d;
	integer ok, w0, r0;
	begin
		rd(GPI, d);  expect1("GPI[26] the OCRAM floor present", d[26], 1'b1);
		w0 = dut.hps.ocram_wr; r0 = dut.hps.ocram_rd;
		ocram_zero;
		wr(GPO, IOVIEW);
		wr(GPO, IOVIEW | OC_RUN);
		oc_wait(OC_ARMED, 2000, ok);
		expect1("OCRAM: RUN's rising store, then C_HELLO ARMED", ok[0], 1'b1);
		dut.hps.ocram_poke(OC_H_HELLO, 32'h4F43_25DE);
		oc_wait(32'h4F43_25DE, 2000, ok);
		expect1("OCRAM: the host's nonce echoed in C_HELLO", ok[0], 1'b1);
		wr(GPO, IOVIEW);
		oc_wait(OC_STOP, 2000, ok);
		expect1("OCRAM: RUN dropped, the stop proof (C_HELLO STOP)", ok[0], 1'b1);
		expect1("OCRAM: the master wrote and read through fpga2hps",
		        (dut.hps.ocram_wr - w0 > 0) && (dut.hps.ocram_rd - r0 > 0), 1'b1);
		expect32("OCRAM: transactions at or above 0x10000, unaligned or with a bad attribute", dut.hps.ocram_bad, 32'd0);
		$display("  ok OCRAM: %0d writes, %0d reads through de25_f2h_ocram", dut.hps.ocram_wr - w0, dut.hps.ocram_rd - r0);
	end
endtask
`endif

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
		rd(FB + 'h20, d); expect32({pass, "FB HDMI_CTL at reset (0xBA's value 0x60)"}, d, 32'h0000_0060);
		bad = 0;
		for (k = 11; k < 16; k = k + 1) begin
			wr(FB + k * 4, 32'hFFFF_FFFF);
			rd(FB + k * 4, d); if (d !== 32'd0) bad = bad + 1;
		end
		if (bad) begin $display("FAIL %sFB words 11-15 do not read 0", pass); fails = fails + 1; end
		else $display("  ok %sFB words 11-15 read 0 after a store", pass);
		wr(FB + 'h0C, 32'hB123_45FF);
		rd(FB + 'h0C, d); expect32({pass, "FB BASE_LO keeps bits 31:8"}, d, 32'hB123_4500);
		wr(FB + 'h1C, 32'h0000_1FFF);
		rd(FB + 'h1C, d); expect32({pass, "FB STRIDE keeps bits 15:8"}, d, 32'h0000_1F00);
		wr(FB + 'h08, 32'd1);
		rd(FB + 'h08, d); expect32({pass, "FB CTRL set"}, d, 32'd1);
		rd(FB + 'h24, d); expect1({pass, "FB STATUS still idle: CTRL takes effect at a frame boundary (none: ascal in reset)"}, d[2], 1'b1);
		expect1({pass, "fb_show follows CTRL"}, dut.sys_top.fbr_show, 1'b1);
		expect32({pass, "fb_base"}, dut.sys_top.fbr_base[31:0], 32'hB123_4500);
		wr(FB + 'h0C, 32'hA000_1000);
		wr(FB + 'h1C, 32'd2560);
		wr(FB + 'h08, 32'd0);
	end
endtask

// command 0x40 (Main's framebuffer query): the command word answers fb_crc, words 0-7 the DE10's (sys_top.v), word 2
// {scan_en, FB_EN, FB_FMT}; the words are compared with sys_top's registers as they stand (none moves meanwhile)
task automatic cmd40(input string what, input want_scan);
	reg  [7:0] crc;
	reg [127:0] got, want;
	integer k;
	begin
		crc = {dut.sys_top.scan_en, dut.sys_top.FB_EN, dut.sys_top.FB_FMT}
		      ^ dut.sys_top.FB_WIDTH[7:0]  ^ dut.sys_top.FB_WIDTH[11:8]
		      ^ dut.sys_top.FB_HEIGHT[7:0] ^ dut.sys_top.FB_HEIGHT[11:8]
		      ^ dut.sys_top.arx[7:0] ^ dut.sys_top.arx[11:8] ^ dut.sys_top.arxy
		      ^ dut.sys_top.ary[7:0] ^ dut.sys_top.ary[11:8];
		want = {{3'd0, dut.sys_top.arxy, dut.sys_top.arx}, {3'd0, dut.sys_top.arxy, dut.sys_top.ary},
		        {8'd0, dut.sys_top.scan_en, dut.sys_top.FB_EN, dut.sys_top.FB_FMT},
		        {4'd0, dut.sys_top.FB_WIDTH}, {4'd0, dut.sys_top.FB_HEIGHT},
		        dut.sys_top.FB_BASE[15:0], dut.sys_top.FB_BASE[31:16], {2'd0, dut.sys_top.FB_STRIDE}};
		spi_w(IOVIEW | UIO, 16'h0040, r);
		expect32({what, ": 0x40's command word answers fb_crc"}, {16'd0, r}, {24'd0, crc});
		for (k = 0; k < 8; k = k + 1) begin spi_w(IOVIEW | UIO, 16'h0000, r); got[16*(7-k) +: 16] = r; end
		wr(GPO, IOVIEW);
		bad = 0;
		for (k = 0; k < 8; k = k + 1)
			if (got[16*(7-k) +: 16] !== want[16*(7-k) +: 16]) begin
				$display("FAIL %s: 0x40 word %0d 0x%04h, expected 0x%04h", what, k, got[16*(7-k) +: 16],
				         want[16*(7-k) +: 16]);
				bad = bad + 1;
			end
		expect1({what, ": 0x40 word 2 bit 7 (scan_en)"}, got[16*5 + 7], want_scan);
		if (bad) fails = fails + 1;
		else $display("  ok %s: 0x40 answers fb_crc and words 0-7 (word 2 0x%04h)", what, got[16*5 +: 16]);
	end
endtask
`endif

initial begin
	dut.rst_release.release_ns = 3000.0;
	#1000 dut.hps.hrst = 1'b0;           // the HPS leaves reset first (HPS-first boot)
	wait (dut.ninit_done === 1'b0);
	$display("top_tb: ninit_done fell at %0t ps, bridge clock %0d MHz", $time, 500000 / BR_HALF_PS);
	repeat (40) @(posedge CLOCK2_50);
	// 0a: the boot firmware's bridge enable after the load, before any release
	fw_handshake("after the load, before the release: ");

	// 1
	rd(SH + 0, d);  expect32("SHELL_MAGIC", d, 32'h41355348);
	rd(SH + 4, d);  expect32("SHELL_GEN", d, 32'h0001_0002);
	rd(PMAGIC, d);  expect32("PAIR_MAGIC", d, 32'h5CA623A4);
	rd(GPI, d);     expect32("GPI in the ID view", d, 32'h5CA623A4);
`ifndef MISTER_DE25_VIDEO
	rd(SH + 'h1C, d); expect32("DDR_STAT without the video macro (no DDR master)", d, 32'd0);
`endif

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
`ifdef MISTER_DE25_VIDEO
	expect32("clk_ddr (gated), clk_hdmi, clk_audio edges before the release", e_ddr + e_hdmi + e_aud, 0);
	expect32("pll_audio's reference edges before the release", e_audref, 0);
	expect32("pll_pix's reference (ungated V16) edges before the release, not while its reset was held",
	         e_pixref - pixref_held, 0);
	expect32("the shared text's pll_ddr clock ports (hps_io clk_100, ascal avl_clk): edges before the release",
	         clk100_edges + e_avl, 0);
	if (e_ddrf > 100) $display("  ok the F2SDRAM port's clock runs before the release (%0d edges)", e_ddrf);
	else begin $display("FAIL the F2SDRAM port's clock before the release: %0d edges", e_ddrf); fails = fails + 1; end
	expect1("the F2SDRAM port out of reset before the release", dut.hps.f2sdram_rst_reset, 1'b0);
	expect1("ddr_axi4 held in reset before the release", dut.sys_top.rst_ddr, 1'b1);
	expect1("RUN 0 before the release", dut.sys_top.ddr_run_d, 1'b0);
	if (pre_port_n > 100 && pre_port_bad == 0)
		$display("  ok before the release (%0d port clock edges): VALIDs low, %s", pre_port_n,
		         "ddr_axi4 and fb_scan's clk_ddr side in reset, RUN 0, DDR_STAT bits 0");
	else begin $display("FAIL before the release: %0d of %0d port clock edges bad", pre_port_bad, pre_port_n); fails = fails + 1; end
`endif
	rd(WIN + 'h00, d);  expect32("a window read before the release", d, 32'hDEADBEEF);
	rd(WIN + 'h18, d);  expect32("ENABLE before the release", d, 32'hDEADBEEF);
	wr(WIN + 'h18, 32'h4C57_0001);   // dropped: step 8 finds ENABLE quiet
	rd(FCTRL, d);       expect32("FABRIC_CTRL before the release", d, 32'd0);
	rd(STAT, d);        expect1("SHELL_STAT.released before the release", d[2], 1'b0);
	expect1("SHELL_STAT.ddr_idle before the release", d[1], 1'b1);
	// the runtime view before the release: the presence bits do not wait for it (DESIGN 2.3: the firewall is in the
	// bitstream and answers every LW address), the enable is clear; the directory answers 0xDEADBEEF, a pad store
	// is answered and dropped
	wr(GPO, IOVIEW);
	rd(GPI, d);
	expect32("before the release, the runtime view: GPI bits 31, 25, 24, 22", {28'd0, d[31], d[25], d[24], d[22]},
	         32'b0110);
	rd(WIN + 'h00, d);  expect32("before the release: the directory's first word", d, 32'hDEADBEEF);
	n_padwe_pre = n_padwe;
	wr(pad_a(8'h02, 8'd0), 32'h0000_0081);
	if (pre_checks > 100 && !pre_bad)
		$display("  ok before ninit_done fell (%0d samples): rst_shell, every stage-2 reset asserted, both gates shut",
		         pre_checks);
	else begin $display("FAIL the pre-release reset checks (%0d samples, %0d bad)", pre_checks, pre_bad); fails = fails + 1; end
	rd(FB + 'h00, d);   expect32("the scan-out page before the release", d, 32'hDEADBEEF);
	wr(FB + 'h08, 32'd1);            // a store to CTRL before the release: dropped
	rd(SAVE, d);        expect32("SAVE_STAT before the release: not known, changed", d, 32'd1);
	rd(CAPS, d);
	expect1("SHELL_CAPS bit 11 (SAVE_STAT)", d[11], 1'b1);
`ifdef MISTER_DE25_VIDEO
	expect1("SHELL_CAPS bit 2 (the scan-out block is built)", d[2], 1'b1);
`else
	expect1("SHELL_CAPS bit 2 (no scan-out block)", d[2], 1'b0);
`endif
	h2f_check("before the release: ");
`ifdef MISTER_OCRAM
	// RUN's rising store before the release, while the master's clock has no edge: it arms after the release
	ocram_zero;
	wr(GPO, IOVIEW);
	wr(GPO, IOVIEW | OC_RUN);
`endif

	// 4
	release_fabric("");
`ifdef MISTER_OCRAM
	oc_wait(OC_ARMED, 500, k);
	expect1("OCRAM: RUN's rising store before the release, then C_HELLO ARMED after it", k[0], 1'b1);
	wr(GPO, IOVIEW);
	oc_wait(OC_STOP, 500, k);
	expect1("OCRAM: that run's stop proof (C_HELLO STOP)", k[0], 1'b1);
	wr(GPO, 32'd0);
`endif

`ifdef MISTER_DE25_VIDEO
	fb_words("");
`else
	rd(FB + 'h00, d);   expect32("the scan-out page after the release, not built", d, 32'hDEADBEEF);
`endif

	// 0: no shell register is left at X by its domain's reset (xcheck.vh checks each domain as its reset ends)
	wait (xdone === 1'b1);
	if (xbad) fails = fails + xbad; else $display("  ok every shell register (%0d) left X at its reset", xn);

	uart_page;
	rate_page;
	save_stat;

	// 5, 7
	io_view_and_conf_str("");

	// 6
	rd(GPI, d);
	expect1("GPI[31]", d[31], 1'b0);
	expect1("GPI[25] firewall present", d[25], 1'b1);
	expect1("GPI[24] write machine idle", d[24], 1'b1);
	expect32("GPI[19:18] io_ver", {30'd0, d[19:18]}, 32'd1);

	// 8
	rd(WIN + 'h18, d); expect32("ENABLE before the key: quiet, nothing stale", d, 32'h4000_0000);
	rd(OPEN, d);       expect32("OPEN before the key", d, 32'd0);
	expect32("the pad store before the release reached no core", n_padwe - n_padwe_pre, 32'd0);
	pad_dropped("a pad store after the release, before the enable", 32'h0000_0042);
	rd(WIN + 'h18, d); expect1("ENABLE.stale after the dropped pad store", d[29], 1'b1);
	host_enable("");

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
	while (dut.sys_top.reset !== 1'b0 && cyc < INIT_HOLD + 1000) begin @(posedge CLOCK2_50); cyc = cyc + 1; end
	expect1("the core's RESET released", dut.sys_top.reset, 1'b0);
	pad_path;
	irq_map;
	h2f_check("after the release: ");
	dut.hps.warm_handshake(cyc);
	$display("  ok the warm-reset handshake acknowledged in %0d bridge cycles", cyc);
`ifdef MISTER_DE25_VIDEO
	video_path;
`ifdef MISTER_OCRAM
	ocram_path;
	// a run left polling into the warm reboot below, its transaction held by a port that takes nothing
	ocram_zero;
	wr(GPO, IOVIEW);
	wr(GPO, IOVIEW | OC_RUN);
	oc_wait(OC_ARMED, 2000, k);
	expect1("OCRAM: a run for the warm reboot, ARMED", k[0], 1'b1);
	// not while a response is owed: the master would wait for it and raise no VALID
	while (dut.hps.o_aw | dut.hps.o_ar) @(negedge dut.clk_f2h);
	dut.hps.ocram_stall = 1'b1;
	k = 0;
	while (!(dut.ocram_awvalid === 1'b1 || dut.ocram_arvalid === 1'b1) && k < 100000) begin
		@(posedge dut.clk_f2h); k = k + 1;
	end
	expect1("OCRAM: a transaction in flight at the stalled port", dut.ocram_awvalid | dut.ocram_arvalid, 1'b1);
	oc_n0 = dut.hps.ocram_wr + dut.hps.ocram_rd;
	oc_watch = 1'b1;
`endif
	wr(FB + 'h08, 32'd1);   // the stream on through the warm reboot below
	frames(3);
`endif

	// 11: a warm reboot of the HPS, the fabric image kept
	$display("top_tb: warm reboot (h2f_reset pulsed) at %0t ps", $time);
	dut.hps.hrst = 1'b1;
	repeat (20) @(posedge CLOCK2_50);
	expect1("rst_shell asserted with h2f_reset", dut.rst_br, 1'b1);
`ifdef MISTER_OCRAM
	dut.hps.ocram_stall = 1'b0;   // the port takes again, once out of reset
`endif
	n0 = e_sys; n1 = e_50; n2 = e_lw;
`ifdef MISTER_DE25_VIDEO
	k = e_ddr; cyc = e_hdmi; bad = e_aud;
`endif
	repeat (20) @(posedge CLOCK2_50);
	if (e_sys > n0 && e_50 > n1 && e_lw > n2
`ifdef MISTER_DE25_VIDEO
	    && e_ddr > k && e_hdmi > cyc && e_aud > bad
`endif
	   ) $display("  ok stage 2's clocks keep toggling through the warm reboot");
	else begin $display("FAIL stage 2's clocks stopped at the warm reboot"); fails = fails + 1; end
	expect32("stage-2 resets asserted (rst_lw rst_50 rst_sys rst_vid rst_ram)",
	         {27'd0, dut.sys_top.rst_lw, dut.sys_top.rst_50, dut.sys_top.rst_sys, dut.sys_top.rst_vid,
	          dut.sys_top.rst_ram}, 32'h1F);
	expect1("the core's RESET asserted", dut.sys_top.reset, 1'b1);
`ifdef MISTER_DE25_VIDEO
	expect32("the video path's resets asserted (rst_ddr rst_hdmi rst_aud)",
	         {29'd0, dut.sys_top.rst_ddr, dut.sys_top.rst_hdmi, dut.sys_top.rst_aud}, 32'h7);
	expect1("rst_f2s asserted with the warm reboot", dut.rst_f2s, 1'b1);
	// the port's VALIDs sampled on the bench's free-running BF23, and the port's clock running under its reset
	n0 = dut.hps.n_ar; n1 = dut.hps.n_aw; n2 = e_ddrf; k = e_ddrref; bad = 0;
	repeat (200) begin
		@(posedge CLOCK2_50);
		if (dut.f2s_arvalid !== 1'b0 || dut.f2s_awvalid !== 1'b0 || dut.f2s_wvalid !== 1'b0 ||
		    dut.sys_top.pll_ddr.rst !== 1'b0) bad = bad + 1;
	end
	if (dut.hps.n_ar == n0 && dut.hps.n_aw == n1 && bad == 0 && e_ddrf > n2 + 100 && e_ddrref > k + 100)
		$display("  ok a warm reboot resets the F2SDRAM master with its clock running (%0d port clock, %0d pll_ddr %s",
		         e_ddrf - n2, e_ddrref - k, "reference edges; VALIDs low, pll_ddr not reset)");
	else begin
		$display("FAIL a warm reboot: %0d AR, %0d AW, %0d V16 cycles with a VALID high or pll_ddr reset, %0d port %s %0d",
		         dut.hps.n_ar - n0, dut.hps.n_aw - n1, bad, e_ddrf - n2, "clock edges, pll_ddr reference edges",
		         e_ddrref - k);
		fails = fails + 1;
	end
`ifdef DDR_TB_XSTART
`ifdef DE25_TB_RAMCLK
	if (axi_x_n == 0 || axi_x2_n == 0) begin
		$display("FAIL ddr_axi4's X read never ran: its resets never all ended (%0d edges), or never with both ports open (%0d)",
		         axi_x_n, axi_x2_n);
		fails = fails + 1;
	end
`else
	if (axi_x_n == 0) $display("  -- ddr_axi4's X read skipped: ram1's clock never runs here (rst_ram held)");
`endif
	else if (axi_x_bad == 0 && axi_x_list == 0)
		$display("  ok ddr_axi4 started at X: no X register after its resets (%0d edges; ram2's from both ports open, %0d)",
		         axi_x_n, axi_x2_n);
	else begin
		$display("FAIL ddr_axi4: an X register at %0d of %0d edges after its resets, the own list differs at %0d",
		         axi_x_bad, axi_x_n, axi_x_list);
		fails = fails + 1;
	end
`endif
	if (ddrref_pre == 0 && pllddr_rel_n == 1 && pllddr_rel_bad == 0)
		$display("  ok pll_ddr: no reference edge before user mode, one reset release after its reference ran");
	else begin
		$display("FAIL pll_ddr: %0d reference edges before user mode, %0d releases, %0d bad", ddrref_pre, pllddr_rel_n,
		         pllddr_rel_bad);
		fails = fails + 1;
	end
	if (pllref_rel_n == 2 && pllref_rel_bad == 0)
		$display("  ok pll_pix and pll_audio left reset once each, each with its reference running");
	else begin
		$display("FAIL the reference PLLs' reset: %0d releases, %0d bad", pllref_rel_n, pllref_rel_bad); fails = fails + 1;
	end
	if (rrv_rel_n > 0 && rrv_rel_bad == 0)
		$display("  ok ddr_axi4 left reset %0d times, each with vbuf_reset_req up and the window's domain running", rrv_rel_n);
	else begin $display("FAIL ddr_axi4's reset release: %0d of %0d bad", rrv_rel_bad, rrv_rel_n); fails = fails + 1; end
	if (lock_bad == 0) $display("  ok no video domain left its reset before its PLL locked");
	else begin $display("FAIL %0d video-domain cycles out of reset with the PLL unlocked", lock_bad); fails = fails + 1; end
`endif
	dut.hps.hrst = 1'b0;
	repeat (10) @(posedge CLOCK2_50);
`ifdef MISTER_OCRAM
	// RUN is still high: the master stays stopped, and C_HELLO keeps the host's 0
	dut.hps.ocram_poke(OC_C_HELLO, 32'd0);
	#20000;
	oc_watch = 1'b0;
	dut.hps.ocram_peek(OC_C_HELLO, d);
	expect32("OCRAM: after the warm reboot with RUN left high, C_HELLO untouched", d, 32'd0);
	if (oc_stale == 0 && dut.hps.ocram_wr + dut.hps.ocram_rd == oc_n0 && oc_held > 0)
		$display("  ok OCRAM: the port held in reset %0d cycles past rst_f2s, until the master dropped its transaction %s",
		         oc_held, "(nothing it started before the reboot taken)");
	else begin
		$display("FAIL OCRAM warm reboot: %0d cycles the port out of reset with the master's VALID up in its reset, %0d %s %0d",
		         oc_stale, dut.hps.ocram_wr + dut.hps.ocram_rd - oc_n0, "transactions taken, held cycles", oc_held);
		fails = fails + 1;
	end
`endif
	fw_handshake("after a warm reboot, before the release: ");
	rd(SH + 0, d);      expect32("after the reboot: SHELL_MAGIC", d, 32'h41355348);
	rd(PMAGIC, d);      expect32("after the reboot: PAIR_MAGIC", d, 32'h5CA623A4);
	rd(FCTRL, d);       expect32("after the reboot: FABRIC_CTRL", d, 32'd0);
	rd(STAT, d);        expect1("after the reboot: SHELL_STAT.released", d[2], 1'b0);
	expect1("after the reboot: SHELL_STAT.ddr_idle", d[1], 1'b1);
	rd(SAVE, d);        expect32("after the reboot: SAVE_STAT not known, changed", d, 32'd1);
	rd(WIN + 'h00, d);  expect32("after the reboot: a window read", d, 32'hDEADBEEF);
	expect1("after the reboot: rst_lw still asserted", dut.sys_top.rst_lw, 1'b1);
	n0 = e_lw;
	repeat (4) @(posedge CLOCK2_50);
	if (e_lw > n0) $display("  ok after the reboot: the window clock still toggles");
	else begin $display("FAIL after the reboot: the window clock stopped"); fails = fails + 1; end
	release_fabric("second ");
	io_view_and_conf_str("second ");
	cyc = 0;
	while (dut.sys_top.reset !== 1'b0 && cyc < INIT_HOLD + 1000) begin @(posedge CLOCK2_50); cyc = cyc + 1; end
	expect1("second: the core's RESET released", dut.sys_top.reset, 1'b0);
	rd(WIN + 'h00, d); expect32("second: LWDR MAGIC", d, 32'h5244574C);
	// after the warm reboot the enable is gone: a pad store changes nothing until the host enables again
	rd(WIN + 'h18, d); expect1("second: ENABLE.en after the reboot", d[31], 1'b0);
	rd(GPI, d);        expect1("second: GPI[22] after the reboot", d[22], 1'b0);
	pad_dropped("second: a pad store after the reboot, before the enable", 32'h0000_0300);
	host_enable("second ");
	pad_lands("second: a pad store under the new enable", 8'h02, 8'd0, 32'h0000_0C00);
`ifdef MISTER_OCRAM
	ocram_path;
`endif
`ifdef MISTER_DE25_VIDEO
	wr(FB + 'h08, 32'd1);
`endif

	// GPI[24]
	if (gpi24_bad || !gpi24_busy) begin
		$display("FAIL GPI[24] is not the firewall's idle_w (%0d mismatching cycles, %0d busy)", gpi24_bad, gpi24_busy);
		fails = fails + 1;
	end
	else $display("  ok GPI[24] is the firewall's idle_w in every cycle (busy in %0d)", gpi24_busy);

`ifndef MISTER_DE25_VIDEO
	// hps_io's clk_100 slot is tied low: the video-timing counts the host reads stay 0
	expect32("hps_io vid_htime (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_htime, 32'd0);
	expect32("hps_io vid_vtime (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_vtime, 32'd0);
	expect32("hps_io vid_pix (clk_100 tied low)", dut.sys_top.emu.hps_io.video_calc.vid_pix, 32'd0);
	expect32("hps_io clk_100 (HPS_BUS[43]) edges", clk100_edges, 32'd0);
	// (vid_vtime_hdmi, the fourth count, has no initial value in hps_io: with no clock it holds its power-up value)
`endif

`ifdef MISTER_DE25_VIDEO
	// a warm reboot returns the scan-out block to its reset state (CTRL 0)
`ifdef MISTER_DE25_RATES
	force dut.sys_top.rate_req = 1'b1;   // during a row's write: the claim must stand through the reset
	repeat (100) @(posedge CLOCK2_50);
	rate_watch = 1'b1;
`endif
	dut.hps.hrst = 1'b1;
	repeat (20) @(posedge CLOCK2_50);
	dut.hps.hrst = 1'b0;
	repeat (10) @(posedge CLOCK2_50);
	rd(FB + 'h00, d);   expect32("after a second reboot: the scan-out page", d, 32'hDEADBEEF);
	release_fabric("third ");
	rd(FB + 'h08, d);   expect32("after a warm reboot: FB CTRL back to 0", d, 32'd0);
`ifdef MISTER_DE25_RATES
	rate_watch = 1'b0;
	expect32("cycles pll_ddr's guard lost a core's claim over a warm reboot", rate_lost, 32'd0);
	expect1("the grant over it", dut.sys_top.rate_gnt, 1'b1);
	force dut.sys_top.rate_req = 1'b0;
`endif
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
	$display("top_tb: with the video path (MISTER_DE25_VIDEO)");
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
