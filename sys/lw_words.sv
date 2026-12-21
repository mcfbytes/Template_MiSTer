//============================================================================
//  lw_words.sv -- part of the LW bridge framework (docs/LW_BRIDGE.md)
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

`ifdef MISTER_LW
`ifdef MISTER_LW_WORDS
`default_nettype none

// WORDS block (kind 6, 2.0; MISTER_LW_WORDS = N roles, 1-15): role table, mirrored read words, latest-wins write
// slots; side-effect-free reads, fixed-cycle answers on clk_100m. Layout and rationale: docs/LW_BRIDGE.md "WORDS".

module lw_words #(parameter integer N = 1)
(
	input wire          clk,          // clk_100m

	input wire    [7:0] raddr,        // block-relative bytes
	output wire  [31:0] rdata,
	input wire    [7:2] waddr,
	input wire          wsel,
	input wire          write,        // the window's gated store
	input wire   [31:0] wdata,
	input wire    [3:0] be,

	input wire [32*N-1:0] role,       // the descriptors, constants from the core
	input wire          clk_sys,
	input wire [32*N-1:0] rd,         // clk_sys: the read roles' values
	output wire         we,           // clk_sys: a write role's store
	output wire   [3:0] wi,
	output wire  [31:0] wd,
	output wire         tick          // clk_sys: a role's value launched to its mirror, so the last launch has landed
);

// the descriptor's direction bit, by role
wire [14:0] is_wr;
genvar g;
generate for (g = 0; g < 15; g = g + 1) begin : dir
	if (g < N) begin : r
		assign is_wr[g] = role[32*g + 24];
	end else begin : n
		assign is_wr[g] = 1'b0;
	end
end endgenerate

// reads: the table, then the mirrors; registers, as the bridge reads them on its own gated clock (no RAM's
// undefined read-during-write)
(* ramstyle = "logic" *) reg [31:0] mir [0:14];
wire  [5:0] rw  = raddr[7:2];
wire  [4:0] ti  = rw[4:0] - 5'd1;                         // table word 1 + 2i (descriptor), 2 + 2i (offset)
wire  [3:0] tr  = ti[4:1];
wire  [3:0] mi  = rw[3:0];
reg  [31:0] rq;
always @(*) begin
	rq = 32'd0;
	if (rw == 6'd0) rq = N;
	else if (rw < 6'h20) begin
		if (tr < N) rq = ti[0] ? {24'd0, 8'h80 + {2'd0, tr, 2'd0}} : role[32*tr +: 32];
	end
	else if (rw < 6'h30 && mi < N && !is_wr[mi]) rq = mir[mi];
end
assign rdata = rq;

// stores: a write role's slot and its dirty bit, drained to clk_sys one at a time
wire  [3:0] wsl = waddr[5:2];
wire        st  = write && wsel && &be && waddr[7:6] == 2'b10 && wsl < N && is_wr[wsl];
reg  [31:0] slot [0:14];
reg  [14:0] dirty = 0;
reg   [3:0] dp = 0;
reg   [1:0] ds = 0;                // 0 scan, 1 launch
reg  [35:0] wq;
wire        w_busy;
always @(posedge clk) begin
	if (st) slot[wsl] <= wdata;
	case (ds)
		2'd0: if (!w_busy) begin
			if (dirty[dp]) begin
				wq <= {dp, slot[dp]};
				ds <= 2'd1;
			end
			else dp <= (dp == N - 1) ? 4'd0 : dp + 4'd1;
		end
		default: begin
			ds <= 2'd0;
			dp <= (dp == N - 1) ? 4'd0 : dp + 4'd1;
		end
	endcase
	// after the drain's clear, so a store in the launch cycle stays dirty with its new word
	if (ds == 2'd0 && !w_busy && dirty[dp]) dirty[dp] <= 1'b0;
	if (st) dirty[wsl] <= 1'b1;
end

wire [35:0] w_q;
wire        w_v;
lw_xfer #(.W(36)) wx
(
	.s_clk(clk), .s_go(ds == 2'd1), .s_d(wq), .s_busy(w_busy),
	.d_clk(clk_sys), .d_q(w_q), .d_v(w_v)
);
assign we = w_v;
assign wi = w_q[35:32];
assign wd = w_q[31:0];

// the sweep: each role's value in turn, on clk_sys, into its mirror on clk_100m
reg   [3:0] sp = 0;
wire        r_busy;
wire        r_go = !r_busy;
assign tick = r_go;
always @(posedge clk_sys) if (r_go) sp <= (sp == N - 1) ? 4'd0 : sp + 4'd1;
wire [35:0] r_q;
wire        r_v;
lw_xfer #(.W(36)) rx
(
	.s_clk(clk_sys), .s_go(r_go), .s_d({sp, rd[32*sp +: 32]}), .s_busy(r_busy),
	.d_clk(clk), .d_q(r_q), .d_v(r_v)
);
always @(posedge clk) if (r_v) mir[r_q[35:32]] <= r_q[31:0];

endmodule

`default_nettype wire
`endif
`endif
