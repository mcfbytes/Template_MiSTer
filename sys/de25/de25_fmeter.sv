// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_fmeter.sv -- bench: one clock's frequency and its PLL's lock history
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
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//============================================================================

`default_nettype none

// CONTRACT. Built only with MISTER_DE25_PROBE. cnt = rises of clk_x/16 in 2^22 clk cycles, so with clk at 50 MHz
// clk_x = cnt * 190.73 Hz (20 bits: to 200 MHz). cnt SATURATES: a clock too fast reads all ones, never an alias.

module de25_fmeter
(
	input  wire        clk,      // the time base (clk50)
	input  wire        clk_x,    // the measured clock
	input  wire        locked,   // its PLL's lock output (asynchronous)
	output wire  [3:0] stat,     // {locked now, locked seen, lock losses (2 bits, saturating)}
	output wire  [7:0] win,      // windows completed (wraps): the count is live while this moves
	output wire [19:0] cnt       // the last complete window's count
);

reg  [3:0] div = 4'd0;
always @(posedge clk_x) div <= div + 4'd1;

reg  [2:0] d_s = 3'd0;
reg  [2:0] l_s = 3'd0;
reg [21:0] w = 22'd0;
reg [19:0] n = 20'd0;
reg [19:0] cnt_q = 20'd0;
reg  [7:0] win_q = 8'd0;
reg        seen = 1'b0;
reg  [1:0] lost = 2'd0;
wire       rise = d_s[1] & ~d_s[2];

always @(posedge clk) begin
	d_s <= {d_s[1:0], div[3]};
	l_s <= {l_s[1:0], locked};
	w   <= w + 22'd1;
	if (&w) begin
		cnt_q <= n;
		win_q <= win_q + 8'd1;
		n     <= {19'd0, rise};
	end
	else if (rise && !(&n)) n <= n + 20'd1;
	if (l_s[1]) seen <= 1'b1;
	if (l_s[2] && !l_s[1] && !(&lost)) lost <= lost + 2'd1;
end

assign stat = {l_s[1], seen, lost};
assign win  = win_q;
assign cnt  = cnt_q;

endmodule

`default_nettype wire
