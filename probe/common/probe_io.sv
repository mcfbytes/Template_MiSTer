// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_io.sv -- the DE25 probes' host interface (docs/DE25-PROBES.md)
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

// CONTRACT. The host's two LW paths, both stock framework tiers, so a probe needs no shell change:
//  * host to probe: the PAD block's six 32-bit levels (hps_io joystick_0..5, opcodes 0x02 0x03 0x10-0x13). j0 is
//    the control word {KEY 0xA5[31:24], cmd[23:16], seq[15:8], page[7:0]}; j1..j5 are the arguments. A control
//    word whose key is not 0xA5 is ignored whole. A new run starts when seq changes (with the key); `go` pulses
//    SETTLE cycles after the change was seen, so the arguments stored before it have landed whatever order the
//    PAD scan delivered the slots in, and `args` are j1..j5 sampled at that pulse.
//  * probe to host: hps_io's status_in/status_set, which the EVT block shows at LW 0x4_3008..0x4_3014 (STATUS[0..3]).
//    Every 2^PUB_LOG2 clk cycles the probe publishes the page the control word selects: word 0 = {PROBE_ID[31:24],
//    publish count[23:16], 8'h00, page[7:0]}, words 1..3 = page_data[31:0], [63:32], [95:64]. page_idx is the
//    page selected now; page_data is the parent's view of it (combinational from registers). status_in is loaded
//    in the cycle status_set falls and holds through its rise half a period later, so hps_io's edge takes a word
//    that has stood for 2^(PUB_LOG2-1) cycles.
// One clock (the probe's own); the PAD levels come from hps_io on clk_sys, a clock of the same PLL, register to
// register.

module probe_io #(
	parameter  [7:0] PROBE_ID = 8'h01,
	parameter        PUB_LOG2 = 12,
	parameter        SETTLE   = 256
)
(
	input  wire         clk,
	input  wire         rst,
	input  wire  [31:0] j0, j1, j2, j3, j4, j5,
	output reg          go,              // one cycle: a new run
	output reg    [7:0] go_cmd,          // the command of that run (j0[23:16] at the pulse)
	output reg    [7:0] go_seq,          // its seq
	output reg  [159:0] args,            // {j5, j4, j3, j2, j1} at the pulse
	output wire   [7:0] page_idx,
	input  wire  [95:0] page_data,
	output reg  [127:0] status_in,
	output reg          status_set
);

localparam [7:0] KEY = 8'hA5;

reg  [31:0] j0_q;
reg   [7:0] seq_seen;
reg         armed;
reg  [15:0] settle;
reg [PUB_LOG2-1:0] tick;
reg   [7:0] pubcnt;
reg   [7:0] page_q;

wire key_ok = (j0_q[31:24] == KEY);
assign page_idx = page_q;

always @(posedge clk) begin
	j0_q <= j0;
	go   <= 1'b0;
	if (rst) begin
		seq_seen   <= 8'd0;
		armed      <= 1'b0;
		settle     <= 16'd0;
		tick       <= '0;
		pubcnt     <= 8'd0;
		page_q     <= 8'd0;
		status_set <= 1'b0;
		status_in  <= 128'd0;
		go_cmd     <= 8'd0;
		go_seq     <= 8'd0;
		args       <= 160'd0;
	end
	else begin
		if (key_ok) page_q <= j0_q[7:0];
		if (key_ok && j0_q[15:8] != seq_seen && !armed) begin
			armed  <= 1'b1;
			settle <= SETTLE[15:0];
		end
		else if (armed) begin
			if (settle != 16'd0) settle <= settle - 16'd1;
			else begin
				armed    <= 1'b0;
				go       <= 1'b1;
				seq_seen <= j0_q[15:8];
				go_seq   <= j0_q[15:8];
				go_cmd   <= j0_q[23:16];
				args     <= {j5, j4, j3, j2, j1};
			end
		end
		tick <= tick + 1'd1;
		if (tick == {PUB_LOG2{1'b1}}) begin
			status_set <= 1'b0;
			status_in  <= {page_data, PROBE_ID, pubcnt, 8'h00, page_q};
			pubcnt     <= pubcnt + 8'd1;
		end
		else if (tick == {1'b0, {(PUB_LOG2-1){1'b1}}}) status_set <= 1'b1;
	end
end

endmodule

`default_nettype wire
