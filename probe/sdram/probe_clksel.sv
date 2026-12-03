// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_clksel.sv -- PROBE 1's SDRAM_CLK selector: one of N phases of one PLL (docs/DE25-PROBES.md)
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

// CONTRACT. A glitch-free N:1 clock multiplexer in fabric logic: input i reaches clk_out through an AND with its own
// enable r2[i], and clk_out is the OR of the N. Each enable follows a request want[i] through two flops on clk_in[i]'s
// rising edge and one on its FALLING edge, so it changes only while clk_in[i] is low, and every pulse at clk_out is a
// whole high or low phase of one input. The requests come from one state machine on clk (a free clock), which holds
// at most one request high and moves it only through "every enable off": it drops the old request only once the old
// enable is seen on (so no rise is still in its flops), and raises the new one only once every enable is seen off. A
// switch leaves clk_out low for a few cycles of the old and new inputs; sel changes during a switch wait for it to end.
// sel at or above N selects DEF; after rst the machine passes through "every enable off" to DEF. All N inputs must run
// (a stopped one never shows its enable, and the machine waits). en is every enable as clk sees it, for the host.
// The output's delay from each input differs by its routing to the OR: a fit-time constant (docs/DE25-PROBES.md).

module probe_clksel #(
	parameter integer N   = 4,
	parameter integer DEF = 2
)
(
	input  wire         clk,
	input  wire         rst,
	input  wire   [2:0] sel,
	input  wire [N-1:0] clk_in,
	output wire         clk_out,
	output wire [N-1:0] en          // clk's view of the enables
);

wire [2:0] tgt = (sel < 3'(N)) ? sel : 3'(DEF);
reg  [N-1:0] want = '0;            // at most one bit high
reg    [2:0] cur = 3'(DEF);
reg          off = 1'b1;           // the machine waits for every enable off, then requests cur
always @(posedge clk)
	if (rst) begin want <= '0; cur <= 3'(DEF); off <= 1'b1; end
	else if (off) begin
		if (en == '0) begin want <= N'(1) << cur; off <= 1'b0; end
	end
	else if (en == want && tgt != cur) begin want <= '0; cur <= tgt; off <= 1'b1; end

(* preserve *) reg [N-1:0] r0 = '0;
(* preserve *) reg [N-1:0] r1 = '0;
(* preserve *) reg [N-1:0] r2 = '0;
wire [N-1:0] gated /* synthesis keep */;
genvar i;
generate for (i = 0; i < N; i = i + 1) begin : g
	always @(posedge clk_in[i]) begin r0[i] <= want[i]; r1[i] <= r0[i]; end
	always @(negedge clk_in[i]) r2[i] <= r1[i];
	assign gated[i] = clk_in[i] & r2[i];
end endgenerate
assign clk_out = |gated;

lw_sync #(.W(N)) s_en(.clk(clk), .d(r2), .q(en));

endmodule

`default_nettype wire
