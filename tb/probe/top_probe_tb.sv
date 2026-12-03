// SPDX-License-Identifier: GPL-3.0-or-later
// The probes inside the whole DE25 shell (tb/probe/run.sh, arm T): de25_top with a probe's emu against
// hps_subsys_bfm, driven over the LW bridge as tb/hps/de25_probe.c drives the board: the boot handshake, RELEASE,
// the core's reset released (GPO), the window's ENABLE, then commands as PAD stores (j1..j5, then j0) and results as
// the EVT block's STATUS words. Build with PROBE_SDRAM (two sdram_model chips on the SDRAM pins) or PROBE_F2S
// (without the video macro the shell's stand-in answers ram1's reads with zeros and drops its writes). The core
// PLL is this file's stand-in (tb/de25/de25_stubs.sv's is removed by run.sh): outclk_0 = the 50 MHz reference,
// outclk_1 half of it, outclk_2..6 the reference 17.5, 2.5, 5, 7.5 and 10 ns later (-45, 45 .. 180 degrees, as
// mkrev.sh's).
// One verdict line: "PROBE TOP <probe>: PASS" or "... FAIL (n checks)".
`timescale 1ns/1ps
`default_nettype none

module de25_pll_core
(
	input  wire refclk, input wire rst,
	output wire outclk_0, output wire outclk_1, output wire outclk_2, output wire outclk_3, output wire outclk_4,
	output wire outclk_5, output wire outclk_6, output wire locked
);
reg c1 = 1'b0, m1 = 1'b0, p1 = 1'b0, p2 = 1'b0, p3 = 1'b0, p4 = 1'b0;
assign outclk_0 = refclk;
always @(posedge refclk) c1 <= ~c1;
always @(refclk) begin m1 <= #17.5 refclk; p1 <= #2.5 refclk; p2 <= #5.0 refclk; p3 <= #7.5 refclk; p4 <= #10.0 refclk; end
assign outclk_1 = c1;
assign {outclk_2, outclk_3, outclk_4, outclk_5, outclk_6} = {m1, p1, p2, p3, p4};
assign locked = 1'b1;
endmodule

module top_probe_tb;

reg CLOCK1_50 = 1'b0;
always #10 CLOCK1_50 = ~CLOCK1_50;
wire hdmi_scl, hdmi_sda;
pullup(hdmi_scl);
pullup(hdmi_sda);
wire [12:0] sa;
wire [15:0] sdq;
wire  [1:0] sba;
wire        sdqml, sdqmh, snwe, sncas, snras, sncs, sncs2, sclk, scke;
wire  [7:0] LED;

de25_top #(.INIT_HOLD(21'd2000)) dut
(
	.CLOCK1_50(CLOCK1_50), .KEY(2'b11), .SW(4'd0), .LED(LED),
	.SDRAM_A(sa), .SDRAM_DQ(sdq), .SDRAM_BA(sba), .SDRAM_DQML(sdqml), .SDRAM_DQMH(sdqmh), .SDRAM_nWE(snwe),
	.SDRAM_nCAS(sncas), .SDRAM_nRAS(snras), .SDRAM_nCS(sncs), .SDRAM_nCS2(sncs2), .SDRAM_CLK(sclk), .SDRAM_CKE(scke),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(), .HDMI_TX_INT(1'b1),
	.HDMI_I2C_SCL(hdmi_scl), .HDMI_I2C_SDA(hdmi_sda), .HDMI_MCLK(), .HDMI_SCLK(), .HDMI_LRCLK(), .HDMI_I2S()
);
initial begin
	force dut.sys_top.emu.hps_io.ioctl_wait = 1'b0;
	force dut.sys_top.emu.hps_io.EXT_BUS[32] = 1'b0;
end

`ifdef PROBE_SDRAM
// the chips see the pins 1 ns late (the board); the 50 MHz bench clock has a 20 ns period, so the model's own ns
// timings are far inside it
wire [12:0] sa_d; wire [1:0] sba_d; wire sdqml_d, sdqmh_d, snwe_d, sncas_d, snras_d, sncs_d, sncs2_d, scke_d;
assign #1 {sa_d, sba_d, sdqml_d, sdqmh_d, snwe_d, sncas_d, snras_d, sncs_d, sncs2_d, scke_d} =
          {sa, sba, sdqml, sdqmh, snwe, sncas, snras, sncs, sncs2, scke};
sdram_model #(.MIN_PW_NS(9.0)) chip0(.clk(sclk), .cke(scke_d), .cs_n(sncs_d), .ras_n(snras_d), .cas_n(sncas_d), .we_n(snwe_d),
	.ba(sba_d), .a(sa_d), .dq(sdq), .dqml(sdqml_d), .dqmh(sdqmh_d));
sdram_model #(.MIN_PW_NS(9.0)) chip1(.clk(sclk), .cke(scke_d), .cs_n(sncs2_d), .ras_n(snras_d), .cas_n(sncas_d), .we_n(snwe_d),
	.ba(sba_d), .a(sa_d), .dq(sdq), .dqml(sdqml_d), .dqmh(sdqmh_d));
localparam [7:0] PID = 8'h51;
`else
localparam [7:0] PID = 8'h52;
`endif

`ifdef MISTER_DE25_VIDEO
// the F2SDRAM port's addresses: ascal's scratch and framebuffer, or the probe's 16 MiB; anything else is a fault
integer n_px_ar = 0, n_px_aw = 0, n_px_bad = 0;
function automatic integer px_class(input [39:0] a, input [7:0] len);   // 0 ascal's, 1 the probe's, 2 neither
	if (a >= 40'h9E00_0000 && a < 40'hA800_0000) px_class = 0;
	else if (a >= 40'hB000_0000 && a + (len + 1) * 32 <= 40'hB100_0000) px_class = 1;
	else px_class = 2;
endfunction
always @(posedge dut.hps.f2sdram_clk_clk) begin
	if (dut.f2s_arvalid === 1'b1 && dut.f2s_arready === 1'b1)
		case (px_class(dut.f2s_araddr, dut.f2s_arlen)) 1: n_px_ar = n_px_ar + 1; 2: n_px_bad = n_px_bad + 1; default: ; endcase
	if (dut.f2s_awvalid === 1'b1 && dut.f2s_awready === 1'b1)
		case (px_class(dut.f2s_awaddr, dut.f2s_awlen)) 1: n_px_aw = n_px_aw + 1; 2: n_px_bad = n_px_bad + 1; default: ; endcase
end
`endif
localparam [28:0] SH = 29'h1_0000, STAT = 29'h1_000C, FCTRL = 29'h1_0014, GPO = 29'h1_0100, WIN = 29'h4_0000,
                  OPEN = 29'h4_002C, PAD = 29'h8_0000, EVT = 29'h4_3000;
integer fails = 0;
reg [31:0] d;
task automatic rd(input [28:0] a, output [31:0] v); dut.hps.lw_read(a, v); endtask
task automatic wr(input [28:0] a, input [31:0] v);  dut.hps.lw_write(a, v, 4'hF); endtask
task automatic chk(input string what, input ok);
	if (!ok) begin $display("FAIL %s", what); fails = fails + 1; end
	else $display("  ok %s", what);
endtask
function automatic [28:0] pad_a(input [7:0] op); pad_a = PAD + {op, 10'd0}; endfunction

// a command as the host tool sends it: the arguments, then the control word with a new seq; then page 0 until
// done_seq is the seq; returns the four STATUS words of `page` after that
reg [7:0] seq = 8'd0, cmd_b = 8'd0;   // the control word keeps the last command and seq: a page change is not a command
reg [31:0] s0, s1, s2, s3;
task automatic page(input [7:0] p);
	integer w;
	begin
		wr(pad_a(8'h02), {8'hA5, cmd_b, seq, p});
		w = 0; s0 = 0;
		while ((s0[7:0] != p || s0[31:24] != PID) && w < 4000) begin
			rd(EVT + 'h08, s0); w = w + 1;
			if (s0[7:0] == p && s0[31:24] == PID) begin
				// one more publication, so every word is of this page
				rd(EVT + 'h08, s0);
				w = w + 1;
				begin : again
					reg [7:0] c0; c0 = s0[23:16];
					while (s0[23:16] == c0 && w < 4000) begin rd(EVT + 'h08, s0); w = w + 1; end
				end
			end
		end
		rd(EVT + 'h0C, s1); rd(EVT + 'h10, s2); rd(EVT + 'h14, s3);
		if (w >= 4000) begin $display("FAIL page %0d never published", p); fails = fails + 1; end
	end
endtask
task automatic command(input [7:0] c, input [31:0] a1, a2, a3, a4, a5);
	integer w;
	begin
		wr(pad_a(8'h03), a1); wr(pad_a(8'h10), a2); wr(pad_a(8'h11), a3); wr(pad_a(8'h12), a4); wr(pad_a(8'h13), a5);
		seq = seq + 8'd1;
		cmd_b = c;
		wr(pad_a(8'h02), {8'hA5, c, seq, 8'h00});
		w = 0; s1 = 0;
		while (s1[31:24] != seq && w < 400) begin page(8'd0); w = w + 1; end
		if (s1[31:24] != seq) begin $display("FAIL command 0x%02h seq %0d never done", c, seq); fails = fails + 1; end
	end
endtask

initial begin
	dut.rst_release.release_ns = 3000.0;
	#1000 dut.hps.hrst = 1'b0;
	wait (dut.ninit_done === 1'b0);
	repeat (40) @(posedge CLOCK1_50);
	begin : hs integer to, fc; dut.hps.load_handshake(to, fc); chk("the boot handshake", to == 0); end
	wr(FCTRL, 32'd1);
	d = 0; while (!d[2]) rd(STAT, d);
	wr(SH + 'h10, 32'd1);   // DDR_CTRL.RUN: ddr_axi4 starts AXI transactions (without it ram1 reads give zeros)
	wr(GPO, 32'd0);
	wr(GPO, 32'h8000_0000);
	wr(WIN + 'h18, 32'h4C57_0001);
	d = 0; while (!d[0]) rd(OPEN, d);
	wait (dut.sys_top.reset === 1'b0);
	repeat (200) @(posedge CLOCK1_50);
	page(8'd0);
	chk("page 0 is the probe's (its id in STATUS[0])", s0[31:24] == PID);
	chk("page 0: the PLL locked", s1[10] == 1'b1);
`ifdef PROBE_SDRAM
	chk("page 0: TAG is the build's", s2[15:0] == 16'd5000);
	chk("page 0: phase 3 (90 degrees) selected and enabled", s2[18:16] == 3'd3 && s2[29:24] == 6'b001000);
	// a memtest over 1 KiB at the top of chip 0 and the bottom of chip 1, every pattern, CL2, defaults otherwise
	command(8'h01, 32'h0000_0002, 32'h03FF_FE00, 32'd1024, 32'h0000_0000, 32'h0000_0000);
	page(8'd1); chk("RUN at CL2: no errors", s1 == 0);
	page(8'd2);
	chk("RUN: 512 words x 6 patterns written and read, no failing DQ", s2 == 32'd3072 && s3 == 32'd3072 && s1[15:0] == 0);
	chk("RUN: chip 0 and chip 1 each took half", chip0.writes == 1536 && chip1.writes == 1536);
	chk("RUN: no timing violation in either chip", chip0.viol == 0 && chip1.viol == 0);
	chk("RUN: CL2 in the mode register", chip0.cl == 2 && chip1.cl == 2);
	page(8'd3); chk("RUN: refreshes counted", s1 != 0);
	// CL3 with rd_extra 0 (field 1): the capture a cycle before the data
	command(8'h01, 32'h0010_0003, 32'h03FF_FE00, 32'd256, 32'h0000_0001, 32'h0000_0000);
	page(8'd1); chk("RUN with a capture a cycle early: errors seen", s1 != 0);
	page(8'd6); chk("first error recorded (n_first)", s3[2:0] != 3'd0);
	// SELECT phase 5, then a SWEEP of the six: a run at each, the table six entries, back at phase 5 after
	command(8'h02, 0, 0, 0, 0, {13'd0, 3'd5, 16'd0});
	page(8'd0); chk("SELECT 5: selected and enabled", s2[18:16] == 3'd5 && s2[29:24] == 6'b100000);
	command(8'h02, 0, 0, 0, 0, {13'd0, 3'd6, 16'd0});
	page(8'd0); chk("SELECT 6 (none such): still 5", s2[18:16] == 3'd5 && s2[29:24] == 6'b100000);
	command(8'h03, 32'h0000_0002, 32'h03FF_FE00, 32'd256, 32'h0000_0010, 32'd0);
	page(8'd0); chk("SWEEP: back at phase 5", s2[18:16] == 3'd5 && s2[29:24] == 6'b100000);
	page(8'd3); chk("SELECTs and SWEEP: nine switches, no timeout", s3[15:0] == 16'd9 && s3[31:24] == 8'd0);
	page(8'd10); chk("SWEEP: six points", s1[2:0] == 3'd6 && s1[10:8] == 3'd5);
	page(8'd16);
	$display("  SWEEP table: %0d %0d %0d %0d %0d %0d", s1[15:0], s1[31:16], s2[15:0], s2[31:16], s3[15:0], s3[31:16]);
	// the chips see the commands 1 ns late: at -45 and 0 degrees SDRAM_CLK's edge comes first, so each command is taken
	// an edge later and the capture at extra 1 misses; 45..180 degrees are clean. So the table is per phase, and the
	// phase reaches the pins.
	chk("SWEEP: phases 0 and 1 read errors, 2..5 are clean", s1[15:0] != 0 && s1[31:16] != 0 && s2 == 0 && s3 == 0);
	chk("SDRAM_CLK: no cut pulse at either chip through every switch", chip0.glitches == 0 && chip1.glitches == 0);
	chk("the selector: phase 5's enable alone", dut.sys_top.emu.clksel.r2 == 6'b100000);
	$display("PROBE TOP sdram: %s", fails ? "FAIL" : "PASS");
`else
	chk("page 0: TAG 12500", s2[15:0] == 16'd12500);
	// without the video macro the stand-in answers each ram1 read with zeros: RDLAT and RAW run to the end
	command(8'h01, 32'h0000_0101, 32'd50, 32'd16, 32'd0, 32'd0);
	page(8'd1); chk("RDLAT: 50 reads counted", s1 == 32'd50);
	page(8'd2); chk("RDLAT: min <= max, both above 0", s1[15:0] != 0 && s1[15:0] <= s1[31:16]);
	page(8'd16); chk("RDLAT: the histogram's first bins hold no more than the count", s1[15:0] + s1[31:16] <= 50);
	command(8'h01, 32'h0000_0104, 32'd20, 32'd16, 32'd0, 32'd0);
`ifdef MISTER_DE25_VIDEO
	// hps_subsys_bfm's F2SDRAM slave keeps only ascal's scratch: the probe's writes are dropped, its reads give 0
	page(8'd4); chk("RAW through ddr_axi4 to the bench's F2SDRAM slave (which drops them): every read mismatches", s1 == 32'd20);
	command(8'h01, 32'h0000_0802, 32'd20, 32'd16, 32'd0, 32'd0);
	page(8'd3); chk("WRTP: 160 words, the completion read after the last accept", s3 == 32'd160 && s2 > s1 && s1 != 0);
	command(8'h01, 32'h0010_1001, 32'd200, 32'd24, 32'd0, 32'd0);
	page(8'd1); chk("RDLAT random over 16 MiB, burst 16: 200 reads", s1 == 32'd200);
	rd(SH + 'h1C, d); chk("DDR_STAT: no out-of-window burst, no read error, ram1 open", d[16:0] == 0 && d[17] == 1'b1);
	chk("every probe AR and AW at the F2SDRAM port inside CPU 0xB000_0000 + 16 MiB", n_px_bad == 0 && n_px_ar > 200 && n_px_aw >= 20);
	$display("  F2SDRAM: %0d probe ARs, %0d probe AWs, %0d outside every known region", n_px_ar, n_px_aw, n_px_bad);
`else
	page(8'd4); chk("RAW against a responder that drops writes: every read mismatches", s1 == 32'd20);
`endif
	$display("PROBE TOP f2s: %s", fails ? "FAIL" : "PASS");
`endif
	$finish(0);
end
initial begin #40_000_000; $display("PROBE TOP: FAIL (timeout at %0t)", $time); $finish(1); end

endmodule

`default_nettype wire
