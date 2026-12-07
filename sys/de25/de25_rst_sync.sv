// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_rst_sync.sv -- part of the DE25-Nano framework (sys/de25)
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

// CONTRACT. The one reset cell of the DE25 top (DESIGN.md 2.2, "No reset here rests on a power-up value").
// - q is ASSERTED ASYNCHRONOUSLY by src: every flop of the chain has src as its asynchronous preset, so q is 1
//   while src is 1, with or without a clock edge and whatever the flops woke as.
// - q is RELEASED SYNCHRONOUSLY: after src falls, q falls on the third rising edge of clk.
// - The chain has no initial value (none is needed: src holds it while it matters). The top bench starts it at X,
//   and with DE25_TB_RS0 at 0, to show that; a simulation-only block models the preset as the level it is.
// - The flops are named de25rs_q so de25.sdc can cut the asynchronous source paths into their presets, and carry
//   the attribute that makes Quartus treat them as a synchroniser.

module de25_rst_sync
(
	input  wire clk,
	input  wire src,     // the asynchronous sources, OR-ed by the caller; active high
	output wire q        // the reset, active high
);

(* altera_attribute = {"-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS"} *)
`ifdef DE25_TB_RS0
reg [2:0] de25rs_q = 3'b000;
`else
reg [2:0] de25rs_q;
`endif

always @(posedge clk or posedge src) begin
	if (src) de25rs_q <= 3'b111;
	else     de25rs_q <= {de25rs_q[1:0], 1'b0};
end

assign q = de25rs_q[2];

`ifndef VERILATOR   // (verilator lints the synthesised text; it has no timing model for this)
// synthesis translate_off
// Simulation only. The device's preset is level-sensitive; the edge-triggered process above misses a src that is
// already 1 when simulation starts. This holds the chain at 1 for as long as src is 1, as the silicon does.
always begin   // evaluated once at time 0, then at every change of src
	if (src === 1'b1) force de25rs_q = 3'b111;
	else release de25rs_q;
	@(src);
end
// synthesis translate_on
`endif

endmodule

`default_nettype wire
