// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_hex.sv -- the DE25 probes' picture: their pages as hex (docs/DE25-PROBES.md)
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

// CONTRACT. A 320 x 240 picture (400 x 262 total, one pixel per CE_DIV clk cycles) of 30 text rows of 8 x 8 cells:
// row r shows page first + r as "PP WWWWWWWW WWWWWWWW WWWWWWWW" (the page number, then its words 1..3 as the host
// reads them), white on blue; a row whose page is the host's selected page is yellow. row_page is the page the
// parent's view must show on row_data; it changes only at a line start, and row_data is taken at the next one, so
// the view has a whole line to settle. The outputs are registered on ce and lag the counters by one pixel.
// The picture is what ascal scales: it is the probes' "core picture" load and their results on the screen.

module probe_hex #(
	parameter CE_DIV = 16
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire  [7:0] first,         // the page on row 0
	input  wire  [7:0] sel_page,
	output reg   [7:0] row_page,
	input  wire [95:0] row_data,
	output reg         ce_pix,
	output reg   [7:0] r, g, b,
	output reg         hs, vs, de
);

localparam HT = 400, HA = 320, HS0 = 336, HS1 = 368;
localparam VT = 262, VA = 240, VS0 = 244, VS1 = 247;

reg  [7:0] div;
reg  [8:0] x;
reg  [8:0] y;
reg [95:0] line;
reg  [7:0] line_page;
reg  [3:0] nib;
reg        blank_c, sel_c;
reg  [2:0] gx, gy;
reg        on;

// 5 x 7 hex glyphs, one row per entry, bit 4 the leftmost pixel
function [4:0] glyph(input [3:0] c, input [2:0] row);
	reg [34:0] gl;
	begin
		case (c)
			4'h0: gl = {5'h0E, 5'h11, 5'h13, 5'h15, 5'h19, 5'h11, 5'h0E};
			4'h1: gl = {5'h04, 5'h0C, 5'h04, 5'h04, 5'h04, 5'h04, 5'h0E};
			4'h2: gl = {5'h0E, 5'h11, 5'h01, 5'h02, 5'h04, 5'h08, 5'h1F};
			4'h3: gl = {5'h1F, 5'h02, 5'h04, 5'h02, 5'h01, 5'h11, 5'h0E};
			4'h4: gl = {5'h02, 5'h06, 5'h0A, 5'h12, 5'h1F, 5'h02, 5'h02};
			4'h5: gl = {5'h1F, 5'h10, 5'h1E, 5'h01, 5'h01, 5'h11, 5'h0E};
			4'h6: gl = {5'h06, 5'h08, 5'h10, 5'h1E, 5'h11, 5'h11, 5'h0E};
			4'h7: gl = {5'h1F, 5'h01, 5'h02, 5'h04, 5'h08, 5'h08, 5'h08};
			4'h8: gl = {5'h0E, 5'h11, 5'h11, 5'h0E, 5'h11, 5'h11, 5'h0E};
			4'h9: gl = {5'h0E, 5'h11, 5'h11, 5'h0F, 5'h01, 5'h02, 5'h0C};
			4'hA: gl = {5'h0E, 5'h11, 5'h11, 5'h11, 5'h1F, 5'h11, 5'h11};
			4'hB: gl = {5'h1E, 5'h11, 5'h11, 5'h1E, 5'h11, 5'h11, 5'h1E};
			4'hC: gl = {5'h0E, 5'h11, 5'h10, 5'h10, 5'h10, 5'h11, 5'h0E};
			4'hD: gl = {5'h1C, 5'h12, 5'h11, 5'h11, 5'h11, 5'h12, 5'h1C};
			4'hE: gl = {5'h1F, 5'h10, 5'h10, 5'h1E, 5'h10, 5'h10, 5'h1F};
			default: gl = {5'h1F, 5'h10, 5'h10, 5'h1E, 5'h10, 5'h10, 5'h10};
		endcase
		glyph = (row == 3'd7) ? 5'd0 : gl[34 - 5 * row -: 5];
	end
endfunction

wire [4:0] gl_row = glyph(nib, gy);

// the text column (0..39) of pixel x: "PP WWWWWWWW WWWWWWWW WWWWWWWW", blanks elsewhere
wire [5:0] col = x[8:3];
always @(posedge clk) begin
	// stage 1, every clk: the cell's nibble and whether it is blank
	blank_c <= 1'b1;
	nib     <= 4'd0;
	if (y < VA && x < HA) begin
		if (col < 6'd2) begin blank_c <= 1'b0; nib <= col[0] ? line_page[3:0] : line_page[7:4]; end
		else if (col >= 6'd3 && col <= 6'd10) begin blank_c <= 1'b0; nib <= line[31 - 4 * (col - 6'd3) -: 4]; end
		else if (col >= 6'd12 && col <= 6'd19) begin blank_c <= 1'b0; nib <= line[63 - 4 * (col - 6'd12) -: 4]; end
		else if (col >= 6'd21 && col <= 6'd28) begin blank_c <= 1'b0; nib <= line[95 - 4 * (col - 6'd21) -: 4]; end
	end
	gx    <= x[2:0];
	gy    <= y[2:0];
	sel_c <= (line_page == sel_page);
	// stage 2, every clk: the pixel
	on <= !blank_c && gx < 3'd5 && gl_row[3'd4 - gx];
end

always @(posedge clk) begin
	ce_pix <= 1'b0;
	if (rst) begin
		div <= 8'd0; x <= 9'd0; y <= 9'd0; hs <= 1'b0; vs <= 1'b0; de <= 1'b0; r <= 8'd0; g <= 8'd0; b <= 8'd0;
		row_page <= 8'd0; line <= 96'd0; line_page <= 8'd0;
	end
	else if (div == CE_DIV[7:0] - 8'd1) begin
		div    <= 8'd0;
		ce_pix <= 1'b1;
		// the outputs of the pixel the counters stood on (two clk stages ago, CE_DIV >= 3)
		de <= (x < HA) && (y < VA);
		hs <= (x >= HS0) && (x < HS1);
		vs <= (y >= VS0) && (y < VS1);
		r  <= (x < HA && y < VA) ? (on ? 8'hFF : 8'h10) : 8'h00;
		g  <= (x < HA && y < VA) ? (on ? 8'hFF : 8'h18) : 8'h00;
		b  <= (x < HA && y < VA) ? (on ? (sel_c ? 8'h00 : 8'hFF) : 8'h60) : 8'h00;
		if (x == HT - 1) begin
			x <= 9'd0;
			y <= (y == VT - 1) ? 9'd0 : y + 9'd1;
			// the next line's text row: take the view the row_page set a line ago, then ask for the next
			line      <= row_data;
			line_page <= row_page;
		end
		else x <= x + 9'd1;
		if (x == HA) row_page <= first + ((y == VT - 1) ? 8'd0 : {2'd0, y[8:3] + {5'd0, &y[2:0]}});
	end
	else div <= div + 8'd1;
end

endmodule

`default_nettype wire
