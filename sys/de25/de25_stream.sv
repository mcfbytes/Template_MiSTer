//============================================================================
//  de25_stream.sv -- part of the DE25 framework
//  SPDX-License-Identifier: GPL-3.0-or-later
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

`default_nettype none
`ifdef LW_TB_CDC
`timescale 1ns/1ps
`endif

// de25_stream (MISTER_DE25_STREAM): the final audio mix, and which picture HDMI shows, in reserved HPS DDR for a
// Linux reader that touches no fabric register. The layout and the reader's rules: docs/DE25-STREAM.md.
//  * Where. It is a second client of ddr_axi4's ram2 port, whose only other client is ddr_svc's palette reads. All of
//    it but the scan-out words' source runs on clk_audio, the port's clock and audio_out's: no DDR master, FIFO or
//    audio crossing of its own. ddr_axi4's RUN, idle, window and reset rules hold for it unchanged: with RUN 0 or
//    during a reset request its writes are taken and dropped there, so a quiesce needs nothing from this block.
//  * What. Every 4 samples, two bursts of 4 x 64 bits, each one whole 32-byte AXI beat: the 4 records
//    {number, right, left}, then the header line. Each record carries its own number, so a reader needs no order
//    between the two bursts and sees a dropped write as a number that does not fit.
//  * Backpressure. The sample counter never stops. A sample that finds the last batch still waiting is not stored,
//    and its batch is not written: a gap in the numbers, never a record with another sample's number.
//  * The mux. A palette read is held only while s_read is high. s_waitrequest is low otherwise, because ddr_svc
//    drops read data that arrives while its waitrequest is high.
module de25_stream #(
	parameter [31:0] HDR  = 32'h1F80_0000,   // core byte address of the header line, a multiple of 32
	parameter [31:0] RING = 32'h1F82_0000,   // of the ring, a multiple of its size
	parameter integer LOG2 = 14,             // log2 of the ring's records, 3..28
	parameter [31:0] RATE = 32'd48000
)
(
	input  wire        clk,          // clk_audio
	input  wire        rst,

	input  wire        pcm_ce,       // one clk cycle a sample; pcm_l and pcm_r are new from the next cycle on
	input  wire [15:0] pcm_l,
	input  wire [15:0] pcm_r,

	// the scan-out block's state as ascal has it, and the HDMI osd's "shown", all clk_sys registers
	input  wire        clk_sys,
	input  wire        scan_en,
	input  wire [31:0] scan_base,    // core byte address, 256-byte aligned
	input  wire [11:0] scan_width,
	input  wire [11:0] scan_height,
	input  wire [13:0] scan_stride,
	input  wire        osd_on,

	// ddr_svc (reads only)
	input  wire [28:0] s_address,
	input  wire  [7:0] s_burstcount,
	input  wire        s_read,
	output wire        s_waitrequest,

	// ddr_axi4's ram2; its readdata and readdatavalid go to ddr_svc directly
	output wire [28:0] m_address,
	output wire  [7:0] m_burstcount,
	input  wire        m_waitrequest,
	output wire        m_read,
	output wire [63:0] m_writedata,
	output wire  [7:0] m_byteenable,
	output wire        m_write
);

localparam [31:0] MAGIC = 32'h5335_3244;     // "D25S" in memory order
localparam  [7:0] VER   = 8'd1;
localparam  [7:0] LG    = LOG2[7:0];

// the scan-out words, taken over again and again: whole words, never torn, a few cycles old
wire [58:0] scan;
lw_xfer #(.W(59)) scan_xfer
(
	.s_clk(clk_sys), .s_go(1'b1), .s_d({osd_on, scan_en, scan_base[30:8], scan_width, scan_height, scan_stride[13:4]}),
	.s_busy(), .d_clk(clk), .d_q(scan), .d_v()
);

reg         ce_q  = 1'b0;
reg  [31:0] cnt   = 32'd0;     // the next sample's number
reg  [31:0] b0    = 32'd0;     // the batch's samples {right, left}
reg  [31:0] b1    = 32'd0;
reg  [31:0] b2    = 32'd0;
reg  [31:0] b3    = 32'd0;
reg  [29:0] line  = 30'd0;     // the waiting batch's number / 4
reg         bad   = 1'b0;      // a sample of this batch was not stored
reg         pend  = 1'b0;      // a batch waits or is being written; b0..b3 and line hold still
reg         busy  = 1'b0;      // the port is this block's
reg   [2:0] beat  = 3'd0;      // 0-3 the records, 4-7 the header

wire        acc   = busy & ~m_waitrequest;

always @(posedge clk) begin
	if (rst) begin
		ce_q <= 1'b0;
		cnt  <= 32'd0;
		line <= 30'd0;
		bad  <= 1'b0;
		pend <= 1'b0;
		busy <= 1'b0;
		beat <= 3'd0;
	end
	else begin
		ce_q <= pcm_ce;
		if (ce_q) begin
			cnt <= cnt + 32'd1;
			if (!pend) begin
				case (cnt[1:0])
					2'd0: b0 <= {pcm_r, pcm_l};
					2'd1: b1 <= {pcm_r, pcm_l};
					2'd2: b2 <= {pcm_r, pcm_l};
					default: b3 <= {pcm_r, pcm_l};
				endcase
			end
			bad <= (cnt[1:0] != 2'd3) & (bad | pend);
			if (cnt[1:0] == 2'd3 && !pend && !bad) begin
				pend <= 1'b1;
				line <= cnt[31:2];
			end
		end
		// the port is taken only while no read is offered; one offered later is held by s_waitrequest
		if (pend && !busy && !s_read) busy <= 1'b1;
		if (acc) begin
			beat <= beat + 3'd1;
			if (beat == 3'd7) begin
				busy <= 1'b0;
				pend <= 1'b0;
			end
		end
	end
end

wire [31:0] smp  = beat[1] ? (beat[0] ? b3 : b2) : (beat[0] ? b1 : b0);
wire [29:0] nxt  = line + 30'd1;
wire [31:0] base = scan[57] ? {1'b1, scan[56:34], 8'd0} : 32'd0;    // CPU address = core address + 0x8000_0000

reg  [63:0] hw;
always @(*) begin
	case (beat[1:0])
		2'd0:    hw = {8'd0, 8'd3, LG, VER, MAGIC};
		2'd1:    hw = {RATE, nxt, 2'b00};
		2'd2:    hw = {4'd0, scan[21:10], 4'd0, scan[33:22], base[31:8], 6'd0, scan[58], scan[57]};
		default: hw = {50'd0, scan[9:0], 4'd0};
	endcase
end

wire [28:0] ring_a = {RING[31:LOG2+3], line[LOG2-3:0], 2'b00};

assign m_address     = busy ? (beat[2] ? HDR[31:3] : ring_a) : s_address;
assign m_burstcount  = busy ? 8'd4 : s_burstcount;
assign m_write       = busy;
assign m_read        = s_read & ~busy;
assign m_writedata   = beat[2] ? hw : {line, beat[1:0], smp};
assign m_byteenable  = 8'hFF;
assign s_waitrequest = s_read & (busy | m_waitrequest);

generate
	if (LOG2 < 3 || LOG2 > 28 || HDR[4:0] != 5'd0 || (RING & ((32'd8 << LOG2) - 32'd1)) != 32'd0)
		begin : g_bad de25_stream_bad_geometry geometry_guard(); end
endgenerate

endmodule

`default_nettype wire
