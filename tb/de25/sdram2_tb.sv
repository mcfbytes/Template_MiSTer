// SPDX-License-Identifier: GPL-3.0-or-later
// The second SDRAM bus through the shell (tb/de25/sdram2.sh): sys_top_de25 with MISTER_DUAL_SDRAM and an emu that drives
// SDRAM2_* all the time, but for DQ, which it releases while SDRAM2_EN is 0, as sys/emu_ports.vh asks of a core.
`timescale 1ns/1ps
`default_nettype none
module emu(
`include "sys/emu_ports.vh"
);
wire _i = &{1'b0, RESET};
assign CLK_VIDEO = CLK_50M;
assign DDRAM_CLK = 1'b0;
reg [12:0] a = 13'h0001; reg [15:0] d = 16'h5A01;
always @(posedge CLK_50M) begin a <= {a[11:0], a[12] ^ a[3]}; d <= d + 16'h1235; end
assign SDRAM_nCS = 1'b1;
assign SDRAM2_A = a; assign SDRAM2_BA = a[5:4]; assign {SDRAM2_nCS, SDRAM2_nWE, SDRAM2_nRAS, SDRAM2_nCAS} = a[9:6];
assign SDRAM2_CLK = ~CLK_50M;
assign SDRAM2_DQ = (SDRAM2_EN & a[0]) ? d : 16'hZZZZ;
reg [15:0] din; always @(posedge CLK_50M) din <= SDRAM2_DQ;
endmodule

module sdram2_tb;
reg clk = 0, nid = 1, hrst_n = 0; reg [3:0] sw = 0;
always #10 clk = ~clk;
wire [12:0] A; wire [1:0] BA; wire [15:0] DQ; wire nCS, nWE, nRAS, nCAS, CK; wire [7:0] LED;
integer errs = 0, on = 0, off = 0, blinks = 0; reg want = 0, chk = 0, led = 0; time t_sw;
task bad(input [8*48-1:0] s); begin errs = errs + 1; if (errs < 12) $display("FAIL %0s at %0t", s, $time); end endtask
sys_top_de25 #(.INIT_HOLD(21'd100)) dut(.clk_br(clk), .rst_br(nid), .ninit_done(nid), .clk_lw(clk), .clk50(clk), .clk_pixref(clk),
	.hps_rst_n(hrst_n), .pll_rst(nid), .KEY(2'b11), .SW(sw), .LED(LED), .HDMI_TX_INT(1'b1),
	.h2f_lw_awvalid(1'b0), .h2f_lw_wvalid(1'b0), .h2f_lw_arvalid(1'b0), .h2f_lw_bready(1'b1), .h2f_lw_rready(1'b1),
	.SDRAM2_A(A), .SDRAM2_DQ(DQ), .SDRAM2_BA(BA), .SDRAM2_nWE(nWE), .SDRAM2_nCAS(nCAS), .SDRAM2_nRAS(nRAS), .SDRAM2_nCS(nCS), .SDRAM2_CLK(CK));
wire [18:0] cmd = {A, BA, nCS, nWE, nRAS, nCAS};
wire [18:0] core = {dut.emu.a, dut.emu.a[5:4], dut.emu.a[9:6]};
always @(negedge clk) #1 if (chk) begin
	if (want) begin on = on + 1;
		if (cmd !== core) bad("a pin that is not the core's");
		if (CK !== ~clk) bad("the module's clock");
		if (DQ !== (dut.emu.a[0] ? dut.emu.d : 16'hZZZZ)) bad("the data bus");
		if (LED[7] !== 1'b0) bad("LED[7] with the bus on");
	end else begin off = off + 1;
		if (cmd !== 19'hZZZZZ || CK !== 1'bZ || DQ !== 16'hZZZZ) bad("a pin driven with SDRAM2_EN 0");
		if (LED[7] !== led) begin led = LED[7]; blinks = blinks + 1; end
	end
end
// the fabric's release: lw_gp's register, held here in place of a host's store
task release_fab; begin force dut.fabric_release = 1'b1; end endtask
task skip; begin force dut.sdr2_deb = 20'hFFFF0; @(posedge clk); #1 release dut.sdr2_deb; end endtask
integer i;
initial begin
	force dut.fabric_release = 1'b0;
	#5 chk = 1; #400 nid = 0; hrst_n = 1; #400;
	// 1. the switch down: nothing is driven, before the release or after it, and LED[7] blinks
	release_fab; #20000; if (dut.sdr2_en !== 1'b0) bad("SDRAM2_EN with the switch down");
	for (i = 0; i < 4; i = i + 1) begin force dut.sdr2_cnt = {i[0], 24'd0}; #100; end release dut.sdr2_cnt;
	if (blinks < 3) bad("LED[7] does not blink");
	// 2. the switch up while the machine runs: only a steady rise counts
	sw = 4'h7; #20000; if (dut.sdr2_en !== 1'b0) bad("another switch turned the bus on");
	sw = 4'h8; #2000; skip; sw = 4'h0; #200; sw = 4'h8; #20000; if (dut.sdr2_en !== 1'b0) bad("a bounce turned the bus on");
	chk = 0; skip; #400; want = 1; chk = 1; #20000;
	// 3. down again: off within four clocks
	@(negedge clk) sw = 4'h0; chk = 0; t_sw = $time; wait (CK === 1'bZ); if ($time - t_sw > 90) bad("the bus let go late");
	want = 0; #1 chk = 1; #4000;
	// 4. up before the release: on as soon as the fabric is released; a warm reset lets go at once and comes back
	chk = 0; force dut.fabric_release = 1'b0; sw = 4'h8; #200 chk = 1; #400 chk = 0; release_fab; #300; want = 1; chk = 1; #4000;
	@(negedge clk) chk = 0; hrst_n = 0; #100 want = 0; chk = 1; #2000 chk = 0; hrst_n = 1; #300 want = 1; chk = 1; #4000;
	if (on < 500 || off < 1000) bad("too few checks");
	if (errs == 0) $display("PASS sdram2_tb: %0d clocks on, %0d off", on, off); else $display("FAIL sdram2_tb: %0d errors", errs);
	$finish(0);
end
initial begin #2000000 $display("FAIL sdram2_tb: timeout"); $finish(0); end
endmodule
