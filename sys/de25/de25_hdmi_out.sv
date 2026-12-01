// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_hdmi_out.sv -- part of the DE25-Nano framework (sys/de25)
//
//  The ADV7513 initialiser is adapted from the Buildroot tree's fpga/de25-base/rtl/de25_adv7513_init.v
//  (GPL-3.0-or-later): the same table walk and I2C bit engine, a synchronous reset, and the table extended
//  with Main_MiSTer's I2S audio registers (video.cpp hdmi_config_audio, GPL-3.0).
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

// CONTRACT. The HDMI transmitter on the DE25-Nano (DESIGN.md 2.6): its I2C is on fabric pins, so the fabric
// programs it, once after its reset, from a fixed table: 24-bit RGB 4:4:4 in with separate syncs, HDMI mode,
// I2S audio 16-bit 48 kHz (N 6144; CTS measured by the chip, 0x0A bit 7 = 0). Nothing else writes the chip (no
// host I2C on this board).
// - The video is registered twice on pclk, as sys_top.v's HDMI output; the second stage is the I/O cell's register
//   (FAST_OUTPUT_REGISTER in the pin script). HDMI_TX_CLK is pclk_tx, pll_pix's second output: pclk delayed by
//   de25/ip/make-ip.sh's PIX_TX_PS (later than the inverted pixel clock Buildroot's base image forwards, so its edge
//   sits near the middle of the bus's window at the pins), from the PLL and not a LUT inversion.
//   The ADV7513's input clock delay (table entry 38, register 0xBA) is the knob if the picture sparkles.
// - init_done / init_nack: clk levels (STATUS bits 7 and 8 of the scan-out block); nack is sticky to reset.
// - rst (clk) and prst (pclk): synchronous, each its domain's (de25_rst_sync cells in sys_top_de25); each register's
//   declaration initialiser is its reset value.
// - WAIT_CY clk cycles (200 ms at 50 MHz by default) let the chip leave power-on before the first byte.

module de25_hdmi_out #(
	parameter CLK_HZ  = 50_000_000,
	parameter I2C_HZ  = 100_000,
	parameter WAIT_CY = CLK_HZ / 5
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        pclk,
	input  wire        pclk_tx,      // pclk delayed by PIX_TX_PS: forwarded to HDMI_TX_CLK
	input  wire        prst,

	input  wire [23:0] d,
	input  wire        hs,
	input  wire        vs,
	input  wire        de,

	output wire        HDMI_TX_CLK,
	output reg  [23:0] HDMI_TX_D  = 24'd0,
	output reg         HDMI_TX_DE = 1'b0,
	output reg         HDMI_TX_HS = 1'b0,
	output reg         HDMI_TX_VS = 1'b0,
	inout  wire        HDMI_I2C_SCL,
	inout  wire        HDMI_I2C_SDA,

	output reg         init_done = 1'b0,
	output reg         init_nack = 1'b0
);

/////////////////////////////// the pixel output ///////////////////////////////

reg [23:0] d1 = 24'd0;
reg        hs1 = 1'b0, vs1 = 1'b0, de1 = 1'b0;
always @(posedge pclk) begin
	if (prst) begin
		{d1, hs1, vs1, de1} <= 0;
		{HDMI_TX_D, HDMI_TX_HS, HDMI_TX_VS, HDMI_TX_DE} <= 0;
	end
	else begin
		{d1, hs1, vs1, de1} <= {d, hs, vs, de};
		{HDMI_TX_D, HDMI_TX_HS, HDMI_TX_VS, HDMI_TX_DE} <= {d1, hs1, vs1, de1};
	end
end
assign HDMI_TX_CLK = pclk_tx;

/////////////////////////////// the ADV7513 table ///////////////////////////////

localparam QDIV = CLK_HZ / (I2C_HZ * 4);
localparam N    = 54;

function automatic [15:0] entry(input [5:0] i);
	case (i)
		// Buildroot's de25_adv7513_init.v (after Main_MiSTer's hdmi_config_init): 1080p RGB 4:4:4 in, HDMI out
		0: entry = 16'h98_03;  1: entry = 16'hD6_C0;  2: entry = 16'h41_10;  3: entry = 16'h9A_70;
		4: entry = 16'h9C_30;  5: entry = 16'h9D_61;  6: entry = 16'hA2_A4;  7: entry = 16'hA3_A4;
		8: entry = 16'hE0_D0;  9: entry = 16'h15_20; 10: entry = 16'h16_38; 11: entry = 16'h17_02;
		12: entry = 16'h3B_80; 13: entry = 16'h3C_00; 14: entry = 16'h48_08; 15: entry = 16'h49_A8;
		16: entry = 16'h40_00; 17: entry = 16'h4A_80; 18: entry = 16'h4C_00; 19: entry = 16'h55_10;
		20: entry = 16'h56_08; 21: entry = 16'h57_08; 22: entry = 16'h59_00; 23: entry = 16'h73_01;
		24: entry = 16'h96_FF; 25: entry = 16'h99_02; 26: entry = 16'h9B_18; 27: entry = 16'h9F_00;
		28: entry = 16'hA1_00; 29: entry = 16'hA4_08; 30: entry = 16'hA5_04; 31: entry = 16'hA6_00;
		32: entry = 16'hA7_00; 33: entry = 16'hA8_00; 34: entry = 16'hA9_00; 35: entry = 16'hAA_00;
		36: entry = 16'hAB_40; 37: entry = 16'hB9_00; 38: entry = 16'hBA_60; 39: entry = 16'hBB_00;
		40: entry = 16'hDE_9C; 41: entry = 16'hE4_60;
		// Main_MiSTer's hdmi_config_audio: I2S, standard format, 16-bit words, 48 kHz, N 6144, automatic CTS
		42: entry = 16'h0A_00; 43: entry = 16'h0B_0E; 44: entry = 16'h0C_04; 45: entry = 16'h0D_10;
		46: entry = 16'h14_02; 47: entry = 16'h01_00; 48: entry = 16'h02_18; 49: entry = 16'h03_00;
		50: entry = 16'h07_01; 51: entry = 16'h08_22; 52: entry = 16'h09_0A;
		// HDMI mode, unencrypted: the last write, as both sources end
		53: entry = 16'hAF_06;
		default: entry = 16'h00_00;
	endcase
endfunction

localparam [2:0] S_WAIT = 0, S_START = 1, S_BIT = 2, S_STOP = 3, S_GAP = 4, S_DONE = 5;
reg  [2:0] st     = S_WAIT;
reg [31:0] cnt    = 32'd0;
reg  [1:0] q      = 2'd0;
reg  [5:0] idx    = 6'd0;
reg  [1:0] byte_n = 2'd0;
reg  [3:0] bit_n  = 4'd0;
reg        scl_oe = 1'b0, sda_oe = 1'b0;
wire [15:0] e   = entry(idx);
wire  [7:0] cur = byte_n == 2'd0 ? 8'h72 : byte_n == 2'd1 ? e[15:8] : e[7:0];

always @(posedge clk) begin
	if (rst) begin
		st <= S_WAIT; cnt <= 0; q <= 0; idx <= 0; byte_n <= 0; bit_n <= 0;
		scl_oe <= 0; sda_oe <= 0; init_done <= 0; init_nack <= 0;
	end
	else if (st == S_WAIT) begin
		if (cnt == WAIT_CY) begin cnt <= 0; st <= S_START; q <= 0; end
		else cnt <= cnt + 1'd1;
	end
	else if (st == S_DONE) init_done <= 1;
	else if (cnt != QDIV - 1) cnt <= cnt + 1'd1;
	else begin
		cnt <= 0;
		q <= q + 2'd1;
		case (st)
			S_START: case (q)       // SDA falls while SCL is high
				0: begin scl_oe <= 0; sda_oe <= 0; end
				1: sda_oe <= 1;
				2: scl_oe <= 1;
				3: begin st <= S_BIT; byte_n <= 0; bit_n <= 4'd7; end
			endcase
			S_BIT: case (q)         // change SDA with SCL low, sample with SCL high
				0: sda_oe <= (bit_n == 4'd8) ? 1'b0 : ~cur[bit_n[2:0]];
				1: scl_oe <= 0;
				2: if (bit_n == 4'd8 && HDMI_I2C_SDA) init_nack <= 1;
				3: begin
					scl_oe <= 1;
					if (bit_n == 4'd0) bit_n <= 4'd8;
					else if (bit_n == 4'd8) begin
						if (byte_n == 2'd2) st <= S_STOP;
						else begin byte_n <= byte_n + 2'd1; bit_n <= 4'd7; end
					end
					else bit_n <= bit_n - 4'd1;
				end
			endcase
			S_STOP: case (q)        // SDA rises while SCL is high
				0: sda_oe <= 1;
				1: scl_oe <= 0;
				2: sda_oe <= 0;
				3: st <= S_GAP;
			endcase
			S_GAP: if (q == 2'd3) begin
				if (idx == N - 1) st <= S_DONE;
				else begin idx <= idx + 6'd1; st <= S_START; end
			end
			default: ;
		endcase
	end
end

assign HDMI_I2C_SCL = scl_oe ? 1'b0 : 1'bz;
assign HDMI_I2C_SDA = sda_oe ? 1'b0 : 1'bz;

endmodule

`default_nettype wire
