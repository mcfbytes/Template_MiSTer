// SPDX-License-Identifier: GPL-3.0-or-later
// Bench stand-in for sys/audio_out.sv (upstream's, unchanged), whose source Icarus 12 cannot elaborate (an
// assertion in elab_expr.cc on its $clog2 concatenation) and which has implicit nets the top bench's lint rule
// forbids in the shell's own files. Same ports; the I2S lines run at audio_out's rates (bclk = clk/8, lrclk = bclk/64),
// the data line is 0. The real file is what Quartus builds (de25/de25.qip); this bench proves the wiring only.
`timescale 1ns/1ps
`default_nettype none
module audio_out #(parameter CLK_RATE = 24576000)
(
	input  wire        reset,
	input  wire        clk,
	input  wire        sample_rate,
	input  wire [31:0] flt_rate,
	input  wire [39:0] cx,
	input  wire  [7:0] cx0,
	input  wire  [7:0] cx1,
	input  wire  [7:0] cx2,
	input  wire [23:0] cy0,
	input  wire [23:0] cy1,
	input  wire [23:0] cy2,
	input  wire  [4:0] att,
	input  wire  [1:0] boost,
	input  wire  [1:0] mix,
	input  wire        is_signed,
	input  wire [15:0] core_l,
	input  wire [15:0] core_r,
	input  wire [15:0] alsa_l,
	input  wire [15:0] alsa_r,
	output wire        i2s_bclk,
	output wire        i2s_lrclk,
	output wire        i2s_data,
	output wire        spdif,
	output wire        dac_l,
	output wire        dac_r
`ifdef MISTER_DE25_STREAM
	,
	output wire        pcm_ce,
	output wire [15:0] pcm_l,
	output wire [15:0] pcm_r
`endif
);
reg [8:0] div = 9'd0;
always @(posedge clk) div <= reset ? 9'd0 : div + 9'd1;
assign i2s_bclk  = div[2];
assign i2s_lrclk = div[8];
assign i2s_data  = 1'b0;
assign spdif = 1'b0;
assign dac_l = 1'b0;
assign dac_r = 1'b0;
`ifdef MISTER_DE25_STREAM
assign pcm_ce = div == 9'd0;
assign pcm_l  = core_l;
assign pcm_r  = core_r;
`endif
endmodule
`default_nettype wire
