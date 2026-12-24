// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_rate_shell.sv -- the shell's side of de25_rates: the one-PLL-at-a-time grant, the page (docs/DE25-RATES.md)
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

// Three users can reconfigure an HVIO IOPLL: de25_pll_guard (pll_ddr), de25_pll_seq (pll_pix), a core's de25_rate_seq.
// The device takes one at a time. No reset on the grant: a warm reboot must not let a second one in during a write.
module de25_rate_shell #(parameter integer BENCH = 0)
(
	input  wire         clk,          // clk_lw, the core's CLK_50M
	input  wire         rst,          // CTL alone

	input  wire         req,          // emu's RATE_REQ, RATE_STAT and the answers
	output reg          gnt = 1'b0,
	input  wire [223:0] stat,
	output wire  [31:0] ctl,

	input  wire         guard_hold,   // de25_pll_guard wants or has the port, on clk
	input  wire         pix_own,      // de25_pll_seq has it
	output wire         pix_hold,     // to de25_pll_seq
	output reg          own = 1'b0,   // to de25_pll_guard, beside pix_own

	input  wire   [9:0] rword,
	output reg   [31:0] rdata,
	input  wire         wr,
	input  wire   [9:0] wword,
	input  wire  [31:0] wdata,
	input  wire   [3:0] be
);

// `own` goes up first and is waited on for 32 cycles, so whoever started before it is seen; the guard goes first
reg  [4:0] n = 5'd0;
assign pix_hold = guard_hold | own;
always @(posedge clk) begin
	n <= 5'd0;
	if (!req) begin own <= 1'b0; gnt <= 1'b0; end
	else if (gnt) ;
	else if (guard_hold) own <= 1'b0;
	else if (!own) own <= 1'b1;
	else if (n != 5'd31) n <= n + 1'd1;
	else begin
		n <= n;
		if (!pix_own) gnt <= 1'b1;
	end
end

generate if (BENCH != 0) begin : g_ctl
	reg [31:0] ctl_r = 32'd0;
	integer k;
	always @(posedge clk)
		if (rst) ctl_r <= 32'd0;
		else if (wr && wword == 10'd8)
			for (k = 0; k < 4; k = k + 1) if (be[k]) ctl_r[8*k +: 8] <= wdata[8*k +: 8];
	assign ctl = ctl_r;
end else begin : g_noctl
	assign ctl = 32'd0;
end endgenerate

always @(*)
	case (rword)
		10'd0: rdata = 32'h52415445;     // "RATE"
		10'd1: rdata = stat[31:0];       // INFO
		10'd2: rdata = stat[63:32];      // STATUS
		10'd3: rdata = stat[95:64];      // ROW
		10'd4: rdata = stat[127:96];     // COUNT
		10'd5: rdata = stat[159:128];    // HZ
		10'd6: rdata = stat[191:160];    // TIME
		10'd7: rdata = stat[223:192];    // LAST
		10'd8: rdata = ctl;
		default: rdata = 32'd0;
	endcase

endmodule

`default_nettype wire
