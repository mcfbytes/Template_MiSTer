// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_fcount.sv -- clk counted against a reference clock over 2^lg reference cycles (probe/i2c/README.md, v3)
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

// The reference domain toggles a flag every 2^lg of its cycles; clk counts its own cycles between the toggles.
// ppb = (n - 2^lg) x 1e9 / 2^lg, floored; each gate is exact to +-1 clk cycle (the synchroniser's).
// hold (the reference reconfigured or unlocked) clears valid and the run of good gates, as an lg change does.
module de25_fcount
(
	input  wire        clk,
	input  wire        rst,
	input  wire        ref_clk,      // free-running, no reset
	input  wire  [4:0] lg,           // gate log2, 10-28, in clk's domain; quasi-static
	input  wire        hold,         // clk's domain: the reference is being reconfigured or is unlocked
	output reg  [15:0] seq   = 16'd0,   // gates ended since reset; counts once the rest is updated
	output reg  [31:0] n_clk = 32'd0,   // clk cycles in the last gate
	output reg  [31:0] diff  = 32'd0,   // n_clk - 2^lg, signed
	output reg  [31:0] ppb   = 32'd0,   // signed
	output reg  [4:0]  lg_m  = 5'd0,    // lg of the last gate
	output reg         valid = 1'b0,    // the last gate was whole, at lg_m and clear of hold
	output reg         alive = 1'b0     // a gate ended within 2^(lg+1) + 2^lg clk cycles
);

// the reference side: lg crosses once, then the toggle every 2^lg cycles
reg  [4:0] lg_lwx = 5'd24;
always @(posedge clk) lg_lwx <= lg;
wire [4:0] lg_r;
lw_sync #(.W(5)) lg_sync(.clk(ref_clk), .d(lg_lwx), .q(lg_r));
reg [28:0] rc = 29'd0;
reg        tg_lwx = 1'b0;
wire [28:0] mask = (29'd1 << lg_r) - 29'd1;
always @(posedge ref_clk) begin
	rc <= rc + 29'd1;
	if ((rc & mask) == mask) tg_lwx <= ~tg_lwx;
end

// clk's side
wire tg_s;
lw_sync tg_sync(.clk(clk), .d(tg_lwx), .q(tg_s));
reg        tg_d = 1'b0;
reg [31:0] cc = 32'd0, c_last = 32'd0, idle = 32'd0;
reg  [4:0] lg_p = 5'd0;
reg  [1:0] good = 2'd0;          // whole gates seen at the current lg
reg  [1:0] pv = 2'd0;            // the product pipeline's valid bits
reg signed [31:0] d0 = 32'sd0;
reg signed [63:0] pr = 64'sd0;
wire [31:0] nc = cc - c_last;
wire [32:0] lim = (33'd3 << lg);
always @(posedge clk) begin
	if (rst) begin
		tg_d <= tg_s; cc <= 0; c_last <= 0; idle <= 0; lg_p <= lg; good <= 0; pv <= 0;
		seq <= 0; n_clk <= 0; diff <= 0; ppb <= 0; lg_m <= 0; valid <= 0; alive <= 0;
	end
	else begin
		cc <= cc + 32'd1;
		tg_d <= tg_s;
		pv <= {pv[0], 1'b0};
		if (lg != lg_p) begin lg_p <= lg; good <= 0; end
		if (tg_s != tg_d) begin
			c_last <= cc; idle <= 0; alive <= 1'b1;
			if (lg == lg_p && good != 2'd3) good <= good + 2'd1;
			n_clk <= nc; lg_m <= lg_p;
			d0 <= $signed(nc - (32'd1 << lg_p));
			valid <= lg == lg_p && good >= 2'd2;   // the two gates after an lg change or a hold are partial
			pv[0] <= 1'b1;
		end
		else begin
			if ({1'b0, idle} >= lim) alive <= 1'b0; else idle <= idle + 32'd1;
		end
		if (hold) begin good <= 0; valid <= 1'b0; end   // no gate ending during a hold, or spanning one, is valid
		if (pv[0]) begin diff <= d0; pr <= d0 * 64'sd1000000000; end
		if (pv[1]) begin ppb <= pr >>> lg_m; seq <= seq + 16'd1; end
	end
end

endmodule

`default_nettype wire
