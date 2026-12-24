// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/ddr_hz.sh: ddr_axi4_hz (taken out of sys/de25/ddr_axi4.sv) beside the hazard text it replaced, for a SAT proof.
// Combinational, every input free; ok holds what the port and the write queue make true of them.
module ddr_hz_miter #(parameter WR_OUT = 4)
(
	input  wire   [2:0] wp, bp,
	input  wire   [7:0] wq_c,
	input  wire [107:0] wq_a,        // each write's first beat, and what its command had left to split there
	input  wire  [31:0] wq_left,
	input  wire  [80:0] sp_a,        // the same of each port's open split
	input  wire  [23:0] sp_left,
	input  wire   [8:0] maxb,        // MAXB, 1..256
	output reg          ok,          // the inputs are a state of ddr_axi4 with every port's split valid (sp_v)
	output wire         same,
	output wire         mixed        // one port waits and another does not: the proof is not about nothing
);
// ddr_axi4_port's sp_n: no split crosses 4 KiB
function [7:0] split(input [6:0] a, input [7:0] left);
	reg [7:0] to4k, n1;
	begin
		to4k  = 8'd128 - {1'b0, a};
		n1    = (left < to4k) ? left : to4k;
		split = ({1'b0, n1} < maxb) ? n1 : maxb[7:0];
	end
endfunction

// the text before: the places from the oldest on, 28-bit ends
function ovl(input [26:0] a1, input [27:0] e1, input [26:0] a2, input [7:0] n2);
	ovl = {1'b0, a1} < {1'b0, a2} + {20'd0, n2} && {1'b0, a2} < e1;
endfunction
wire   [2:0] wr_out = wp - bp;
reg    [2:0] was;
reg  [111:0] e28;
reg   [31:0] e8;
reg   [23:0] sp_n;
integer p, k, i;
reg    [1:0] e;
always @(*) begin
	ok   = wr_out <= WR_OUT && maxb != 9'd0 && maxb <= 9'd256;
	was  = 3'd0;
	e    = 2'd0;
	e28  = 112'd0;
	e8   = 32'd0;
	sp_n = 24'd0;
	for (i = 0; i < 4; i = i + 1) begin
		if (wq_left[i * 8 +: 8] == 8'd0) ok = 1'b0;
		e28[i * 28 +: 28] = {1'b0, wq_a[i * 27 +: 27]} + {20'd0, split(wq_a[i * 27 +: 7], wq_left[i * 8 +: 8])};
		e8[i * 8 +: 8]    = {1'b0, wq_a[i * 27 +: 7]} + split(wq_a[i * 27 +: 7], wq_left[i * 8 +: 8]);
	end
	for (i = 0; i < 3; i = i + 1) begin
		if (sp_left[i * 8 +: 8] == 8'd0) ok = 1'b0;
		sp_n[i * 8 +: 8] = split(sp_a[i * 27 +: 7], sp_left[i * 8 +: 8]);
	end
	for (p = 0; p < 3; p = p + 1)
		for (k = 0; k < WR_OUT; k = k + 1) begin
			e = bp[1:0] + k[1:0];
			if (k < wr_out && wq_c[e * 2 +: 2] == p[1:0] &&
			    ovl(wq_a[e * 27 +: 27], e28[e * 28 +: 28], sp_a[p * 27 +: 27], sp_n[p * 8 +: 8]))
				was[p] = 1'b1;
		end
end

wire [2:0] hz;
ddr_axi4_hz u_hz (.wp(wp), .bp(bp), .wq_c(wq_c), .wq_a(wq_a), .wq_e(e8), .sp_a(sp_a), .sp_n(sp_n), .hz(hz));
assign same  = hz == was;
assign mixed = (|was) & ~(&was);
endmodule
