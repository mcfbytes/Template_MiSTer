// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/sdstat.sh's bench: UIO_SET_SDSTAT (0x1C) on the real hps_io with 10, 9, 8, 7 and 2 slots: which slot's
// img_mounted pulses, and img_readonly, for the host's 8-bit word and for the wide one (docs/DE25.md, site U).
`timescale 1ns/1ps
`default_nettype none
module sdstat_tb;
integer checks = 0, fails = 0;
reg clk_sys = 1'b0;
always #10 clk_sys = ~clk_sys;
reg         io_strobe = 1'b0, io_enable = 1'b0;
reg  [15:0] io_din = 16'd0;

localparam integer N = 5;
wire [9:0] mnt [0:N-1];
wire       ro  [0:N-1];
genvar g;
generate for (g = 0; g < N; g = g + 1) begin : u
	localparam integer VDN = (g == 0) ? 10 : (g == 1) ? 9 : (g == 2) ? 8 : (g == 3) ? 7 : 2;   // not 1: Icarus 12 refuses an array port of one element
	wire [383:0] bus;
	assign (weak0, weak1) bus[383:46] = 0;
	assign bus[45:38] = 8'd0;
	assign bus[35:33] = {1'b0, io_enable, io_strobe};
	assign bus[31:16] = io_din;
	wire  [35:0] ext;
	assign ext[32] = 1'b0;
	wire [VDN-1:0] m;
	reg     [31:0] lba [0:VDN-1];
	reg      [5:0] cnt [0:VDN-1];
	reg      [7:0] din [0:VDN-1];
	integer k;
	initial for (k = 0; k < VDN; k = k + 1) begin lba[k] = 0; cnt[k] = 0; din[k] = 0; end
	hps_io #(.CONF_STR("SD;;"), .VDNUM(VDN)) io
	(
		.clk_sys(clk_sys), .HPS_BUS(bus), .EXT_BUS(ext), .img_mounted(m), .img_readonly(ro[g]),
		.sd_lba(lba), .sd_blk_cnt(cnt), .sd_rd({VDN{1'b0}}), .sd_wr({VDN{1'b0}}), .sd_buff_din(din)
	);
	assign mnt[g] = m;
end endgenerate

task word(input [15:0] w);
	begin
		@(negedge clk_sys); io_din = w; io_strobe = 1'b1;
		@(negedge clk_sys); io_strobe = 1'b0;
		repeat (2) @(negedge clk_sys);
	end
endtask
task sdstat(input [15:0] w);
	begin
		@(negedge clk_sys); io_enable = 1'b1;
		word(16'h001C); word(w);
	end
endtask
task over; begin @(negedge clk_sys); io_enable = 1'b0; repeat (4) @(negedge clk_sys); end endtask
task want(input integer i, input integer vdn, input [15:0] w, input [9:0] m, input r);
	begin
		checks = checks + 1;
		if (mnt[i] !== m || ro[i] !== r) begin
			fails = fails + 1;
			$display("FAIL %0d slots, 0x1C word %h: mounted %b read-only %b, expected %b %b", vdn, w, mnt[i], ro[i], m, r);
		end
	end
endtask

integer s, r, i, vdn;
reg [15:0] w;
initial begin
	repeat (8) @(negedge clk_sys);
	// slots 0 to 6: the same word from every host, one slot alone, also when read-only
	for (s = 0; s < 7; s = s + 1) for (r = 0; r < 2; r = r + 1) begin
		w = (16'd1 << s) | (r << 7); sdstat(w);
		for (i = 0; i < 4; i = i + 1) want(i, 10 - i, w, 10'd1 << s, r[0]);
		if (s < 2) want(4, 2, w, 10'd1 << s, r[0]);
		over;
	end
	// a wide host: slot s above 6 as bit s + 1, bit 7 the read-only flag
	for (s = 7; s < 10; s = s + 1) for (r = 0; r < 2; r = r + 1) begin
		w = (16'd2 << s) | (r << 7); sdstat(w);
		for (i = 0; i < 3; i = i + 1) begin vdn = 10 - i; if (s < vdn) want(i, vdn, w, 10'd1 << s, r[0]); end
		over;
	end
	// today's 8-bit host cuts 1 << s: slot 7 is 0x80, slot 8 is 0. Never slot 0
	sdstat(16'h0080); want(0, 10, 16'h0080, 10'h080, 1'b1); want(1, 9, 16'h0080, 10'h080, 1'b1); want(2, 8, 16'h0080, 10'h080, 1'b1);
	want(3, 7, 16'h0080, 10'h001, 1'b1); want(4, 2, 16'h0080, 10'h001, 1'b1); over;
	sdstat(16'h0000); want(0, 10, 16'h0000, 10'h100, 1'b0); want(1, 9, 16'h0000, 10'h100, 1'b0); want(2, 8, 16'h0000, 10'h001, 1'b0);
	want(3, 7, 16'h0000, 10'h001, 1'b0); want(4, 2, 16'h0000, 10'h001, 1'b0); over;
	// the pulse ends with the command
	for (i = 0; i < N; i = i + 1) begin checks = checks + 1; if (mnt[i] !== 10'd0) begin fails = fails + 1; $display("FAIL img_mounted stays up"); end end
	if (fails == 0) $display("PASS sdstat_tb: %0d checks", checks); else $display("FAIL sdstat_tb: %0d of %0d", fails, checks);
	$finish;
end
endmodule
`default_nettype wire
