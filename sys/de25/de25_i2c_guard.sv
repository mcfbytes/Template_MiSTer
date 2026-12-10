// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_i2c_guard.sv -- the write whitelist of de25_i2c_host (probe/i2c/README.md, v2)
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

// ok = a write of n <= MAXN data bytes whose registers (reg .. reg+n-1, no wrap) lie inside one whitelisted range.
// Range k of WL is bits 24k+23..24k: {1'b0, slave, first register, last register}. Default: Si5332 scratch.
module de25_i2c_guard #(
	parameter integer      N    = 1,
	parameter [N*24-1:0]   WL   = {1'b0, 7'h6A, 8'h09, 8'h0C},
	parameter integer      MAXN = 1     // data bytes per write transaction
)
(
	input  wire [6:0] slave,
	input  wire [7:0] rg,
	input  wire [4:0] n,       // data bytes, 1-16; 0 is refused
	output reg        ok
);

wire [8:0] last = {1'b0, rg} + {4'd0, n} - 9'd1;
integer k;
always @(*) begin
	ok = 1'b0;
	for (k = 0; k < N; k = k + 1)
		if (n != 5'd0 && n <= MAXN && slave == WL[24*k+16 +: 7] && rg >= WL[24*k+8 +: 8] && last <= {1'b0, WL[24*k +: 8]})
			ok = 1'b1;
end

endmodule

`default_nettype wire
