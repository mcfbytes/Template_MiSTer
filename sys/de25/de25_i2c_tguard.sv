// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_i2c_tguard.sv -- the route A write guard of de25_i2c_host's trim sequencer (probe/i2c/README.md, v3)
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
`include "de25_si5332.vh"

// ok = one data byte to SL that is either a byte of the target in ID1's inactive bank, or the flip of 0x35[7]
// after a matching read-back, a quiet ms and a step of at most one INTG count (docs/DE25-SI5332.md 13.6).
module de25_i2c_tguard #(
	parameter [6:0]  SL    = 7'h6A,
	parameter [14:0] IMIN  = `DE25_SI_IMIN,   // INTG window around 6400 (D = 50): +2035.4 / -2027.1 ppm
	parameter [14:0] IMAX  = `DE25_SI_IMAX,
	parameter [14:0] DEN   = `DE25_SI_DEN,    // the only DEN written
	parameter [7:0]  BANKA = 8'h4E,      // ID1 bank A, B: INTG, RES, DEN, the field's bits 14:8 first
	parameter [7:0]  BANKB = 8'h5A,
	parameter [7:0]  SEL   = 8'h35       // bit 7 = ID1_CFG_SEL
)
(
	input  wire  [6:0] slave,
	input  wire  [7:0] rg,
	input  wire  [4:0] n,
	input  wire  [7:0] d,
	input  wire        b35_v,    // 0x35 was read in this sequence
	input  wire        b35,      // and its bit 7: 0 = bank A live, 1 = bank B
	input  wire [14:0] t_i,      // the target INTG and RES (DEN is DEN)
	input  wire [14:0] t_r,
	input  wire        live_v,   // the live bank was read and is DEN 1 with RES 0, or DEN 7FFF
	input  wire [29:0] live,     // the live D x 128 x 32767
	input  wire        rb_ok,    // the inactive bank read back as the target, in this sequence
	input  wire        tmr_ok,   // no flip in the last ms
	output wire        win,
	output wire        step,
	output reg         ok
);

wire [29:0] tv   = {t_i, 15'd0} - {15'd0, t_i} + {15'd0, t_r};   // t_i x 32767 + t_r
wire [30:0] dv   = {1'b0, tv} - {1'b0, live};
assign win  = t_i >= IMIN && t_i <= IMAX && t_r < DEN;
assign step = live_v && ($signed(dv) <= $signed({16'd0, DEN})) && ($signed(dv) >= -$signed({16'd0, DEN}));

wire [7:0] base = b35 ? BANKA : BANKB;   // the inactive bank
wire [7:0] off  = rg - base;
reg  [7:0] want;
always @(*) begin
	case (off[2:0])
		3'd0:    want = {1'b0, t_i[14:8]};
		3'd1:    want = t_i[7:0];
		3'd2:    want = {1'b0, t_r[14:8]};
		3'd3:    want = t_r[7:0];
		3'd4:    want = {1'b0, DEN[14:8]};
		default: want = DEN[7:0];
	endcase
	ok = 1'b0;
	if (slave == SL && n == 5'd1 && b35_v && win && step) begin
		if (rg >= base && off <= 8'd5 && d == want) ok = 1'b1;
		if (rg == SEL && d == {~b35, 7'd0} && rb_ok && tmr_ok) ok = 1'b1;
	end
end

endmodule

`default_nettype wire
