// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_save_dirty.sv -- part of the DE25-Nano framework (sys/de25)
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

`ifndef DE25_I
`ifdef DE25_TB_XSTART
`define DE25_I(v)
`else
`define DE25_I(v) = v
`endif
`endif

//============================================================================
//  de25_save_dirty  --  "the core's save memory has changed", for the shell page's SAVE_STAT (docs/DE25.md)
//
//  CONTRACT.
//   * quiet (clk_sys, HPS_BUS[383]) is 1 in a cycle without a write to the core's save memory. hps_io makes it from
//     its input save_idle; a core that leaves that input open, or has an hps_io without it, gives a constant 0.
//   * stat[1] KNOWN: quiet has been 1 since the release, so the core reports its writes. 0: nothing is known.
//   * stat[0] CHANGED: 1 from reset; cleared only by clr (a store of 1); set again by every write that comes after the
//     clear, and by one still crossing. A set and a clear in one cycle: set. It reads 1 while KNOWN is 0.
//   * No write is lost, whatever the two clocks: de25_save_evt holds an event until the other side has answered.
//     The report follows the write by at most about 7 clk_sys and 5 clk cycles.
//   * A core reset touches nothing here. rst_sys and rst belong to the shell (configuration, warm reboot).
//============================================================================
module de25_save_dirty
(
	input wire        clk_sys,
	input wire        rst_sys,     // synchronised to clk_sys, may assert without a clock
	input wire        quiet,

	input wire        clk,         // the bridge clock
	input wire        rst,         // synchronous to clk
	input wire        clr,         // a store of 1 to SAVE_STAT bit 0
	output wire [1:0] stat         // {KNOWN, CHANGED}
);

(* preserve *) reg seen_lwx `DE25_I(1'b0);
always @(posedge clk_sys or posedge rst_sys) begin
	if (rst_sys)    seen_lwx <= 1'b0;
	else if (quiet) seen_lwx <= 1'b1;
end

wire known, ev;
lw_sync #(.W(1)) seen_sync(.clk(clk), .d(seen_lwx), .q(known));
de25_save_evt evt(.s_clk(clk_sys), .s_rst(rst_sys), .s_quiet(quiet), .d_clk(clk), .d_ev(ev));

reg changed `DE25_I(1'b1);
always @(posedge clk) begin
	if (rst | ev) changed <= 1'b1;
	else if (clr) changed <= 1'b0;
end

assign stat = {known, changed | ~known};

endmodule

//============================================================================
//  de25_save_evt  --  one event (s_quiet = 0) across clocks, never lost: events that come while one crosses become one more.
//  d_ev is a level of one or more d_clk cycles that ends after the last event it stands for.
//  Four phases: req rises only with the answer low, falls on the answer; pend keeps what came meanwhile. Reset: an event.
//============================================================================
module de25_save_evt
(
	input wire  s_clk,
	input wire  s_rst,       // may assert without a clock; 0 if there is none
	input wire  s_quiet,
	input wire  d_clk,
	output wire d_ev
);

reg                pend    `DE25_I(1'b1);
(* preserve *) reg req_lwx `DE25_I(1'b0);
(* preserve *) reg ack_lwx = 1'b0;         // d_clk: req as seen there

wire ack_s;
lw_sync #(.W(1)) req_sync(.clk(d_clk), .d(req_lwx), .q(d_ev));
lw_sync #(.W(1)) ack_sync(.clk(s_clk), .d(ack_lwx), .q(ack_s));
always @(posedge d_clk) ack_lwx <= d_ev;

wire go = pend & ~req_lwx & ~ack_s;

always @(posedge s_clk or posedge s_rst) begin
	if (s_rst) begin
		pend    <= 1'b1;
		req_lwx <= 1'b0;
	end
	else begin
		if (s_quiet) pend <= pend & ~go;    // an unknown s_quiet counts as an event
		else         pend <= 1'b1;
		req_lwx <= go | (req_lwx & ~ack_s);
	end
end

endmodule

//============================================================================
//  de25_save_wr  --  for a core whose save memory is written on another clock than clk_sys: wr (clk_mem, one cycle or
//  more a write) becomes hps_io's save_idle (clk_sys). Instantiate it under MISTER_DE25.
//============================================================================
module de25_save_wr
(
	input wire  clk_mem,
	input wire  wr,
	input wire  clk_sys,
	output wire save_idle
);

wire ev;
de25_save_evt evt(.s_clk(clk_mem), .s_rst(1'b0), .s_quiet(~wr), .d_clk(clk_sys), .d_ev(ev));
assign save_idle = ~ev;

endmodule

`default_nettype wire
