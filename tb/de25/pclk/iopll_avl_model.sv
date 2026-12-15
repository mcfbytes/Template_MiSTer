// SPDX-License-Identifier: GPL-3.0-or-later
// An HVIO IOPLL's core_avl_* byte port as the board answers it (de25_pll_seq's engine: data bytes in the 6th-9th
// cycles after the read or write starts), its counters as compiled at 148.5 MHz, and a lock that follows them.
`timescale 1ns/1ps
module iopll_avl_model #(parameter real REF_MHZ = 50.0, parameter integer LOCK_NS = 20000)
(
	input  wire       clk,
	input  wire [8:0] address,
	input  wire       read,
	input  wire       write,
	input  wire [7:0] writedata,
	output reg  [7:0] readdata = 8'h00,
	output reg        locked = 1'b0,
	input  wire       no_lock,     // the PLL never locks again
	input  wire       rd_fault     // reads of 0x5C come back with bit 0 flipped
);
reg [31:0] r [0:127];
integer n = 0, wr_n = 0, k;
reg     act = 0, was_wr = 0;
reg [6:0] a = 0;
reg [31:0] wbuf = 0;
initial begin
	for (k = 0; k < 128; k = k + 1) r[k] = 32'h0;
	r[9'h040 >> 2] = {1'b0, 2'b00, 9'd297, 2'b00, 1'b1, 8'd2, 1'b0, 8'd3};   // M 297, N 5 (3 + 2, odd)
	r[9'h044 >> 2] = {16'd0, 15'b00000_00010_00010, 1'b0};
	r[9'h05C >> 2] = 32'h0500080A;   // C0: 10 + 10, preset 1, mux 0
	r[9'h060 >> 2] = 32'h0520880A;   // C1: 10 + 10, preset 17, mux 4 (5555 ps at VCO 2970)
	r[9'h010 >> 2] = 32'h0; r[9'h058 >> 2] = 32'h00200080; r[9'h080 >> 2] = 32'h0; r[9'h048 >> 2] = 32'h0;
	r[9'h088 >> 2] = 32'h0;
	#(LOCK_NS) locked = 1;
end
function automatic integer mt(input [31:0] v); mt = v[31] ? 1 : v[28:20]; endfunction
function automatic integer nt(input [31:0] v); nt = v[8] ? 1 : v[7:0] + v[16:9]; endfunction
function automatic integer ct(input [31:0] v); ct = v[8] ? 1 : v[7:0] + v[30:23]; endfunction
function automatic real vco_mhz(); vco_mhz = REF_MHZ * mt(r[16]) / nt(r[16]); endfunction
function automatic real fout_mhz(); fout_mhz = vco_mhz() / ct(r[23]); endfunction
// C1 after C0, ps: (preset x 8 + mux) difference in eighths of a VCO period
function automatic real tx_ps();
	tx_ps = (($itor({r[24][18:11], r[24][21:19]}) - $itor({r[23][18:11], r[23][21:19]})) / 8.0) * 1.0e6 / vco_mhz();
endfunction
integer writes = 0, reads = 0;
always @(posedge clk) begin
	if ((read || write) && !act) begin act = 1; n = 1; was_wr = write; a = address[6:0]; wbuf = 0; end
	else if (act) n = n + 1;
	if (act && n >= 6 && n <= 9) begin
		if (was_wr) wbuf[(n - 6) * 8 +: 8] = writedata;
		else readdata <= (r[a] ^ ((rd_fault && a == 7'h17) ? 32'h1 : 32'h0)) >> ((n - 6) * 8);
	end
	if (act && n == 10) begin
		if (was_wr) begin
			writes = writes + 1;
			r[a] = wbuf;
			if (a == 7'h20 && wbuf[2]) locked = 0;   // 0x80[2]: the PLL's reset
			if (a == 7'h20 && !wbuf[2] && !no_lock) begin
				if (vco_mhz() >= 600.0 && vco_mhz() <= 3200.0 && REF_MHZ / nt(r[16]) >= 10.0) fork begin #(LOCK_NS); locked = 1; end join_none
			end
		end
		else reads = reads + 1;
	end
	if (act && n == 22) act = 0;
end
endmodule
