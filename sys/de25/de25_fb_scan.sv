// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_fb_scan.sv -- part of the DE25-Nano framework (sys/de25)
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

// CONTRACT. The scan-out block's words (de25_fb_regs, clk_lw) to ascal's framebuffer mode (the nets command 0x2F
// drives on the DE10, here on clk_sys), and the block's STATUS inputs from the scan-out path (DESIGN.md 2.6).
// - Frame boundary: a rising edge of the scaler's output vsync (vs, another clock's register), seen on clk.
//   At each one the words are latched: en = CTRL.show and the setting valid; frames counts the boundaries;
//   accepted = en as latched. The latched word crosses to clk_sys continuously (lw_xfer); it changes only at a
//   boundary, and ascal takes its o_fb_* once per frame, so a frame is never torn by a store.
// - Valid: BASE_HI 0 and BASE_LO >= 0x8000_0000 (so the scaler's address, BASE - 0x8000_0000, does not wrap),
//   WIDTH 1..1920, HEIGHT 1..1080, STRIDE < 16384 (ascal's 14 bits) and >= WIDTH x 4. ddr_axi4's window bounds
//   the rest: a frame past it reads zeros. An invalid setting with CTRL.show is `black` (the caller blanks).
// - idle: 1 only when the framebuffer reads have STOPPED, as measured on vbuf: a read outside ascal's scratch
//   region [SCR_LO, SCR_HI) is a framebuffer read. At each boundary with en latched 0, a clear request crosses
//   to clk_ddr (lw_xfer), which answers with whether such a read was taken since the previous clear and clears.
//   idle rises on an answer of "none" for an interval that began after a boundary with en 0; any boundary with
//   en 1 clears it. Reset: 1 (stage 2's reset resets ascal, which then reads only its scratch).
// - rd_err: one clk pulse per DDR master event: rerr rising, or the oob count changing (a framebuffer past the
//   window). Both are clk_ddr registers; one toggle carries them.
// Resets: rst (clk), rst_sys (clk_sys), rst_ddr (clk_ddr), synchronous, each its domain's; every register's
// declaration initialiser is its reset value, so a domain whose clock has not started yet (clk_ddr before pll_ddr
// locks) presents its reset values to the others; the lw_xfer cells have no reset (they converge from any state).

module de25_fb_scan #(
	parameter [31:0] SCR_LO = 32'h1E00_0000,   // ascal's scratch, core byte addresses: RAMBASE ..
	parameter [31:0] SCR_HI = 32'h1F80_0000    // .. RAMBASE + 3 x RAMSIZE
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        fb_show,
	input  wire [39:0] fb_base,
	input  wire [11:0] fb_width,
	input  wire [11:0] fb_height,
	input  wire [15:0] fb_stride,
	input  wire        vs,
	output reg  [15:0] frames   = 16'd0,
	output reg         accepted = 1'b0,
	output reg         idle     = 1'b1,
	output reg         black    = 1'b0,
	output reg         rd_err   = 1'b0,

	input  wire        clk_sys,
	input  wire        rst_sys,
	output reg         sys_en     = 1'b0,
	output reg  [31:0] sys_base   = 32'd0,
	output reg  [11:0] sys_width  = 12'd0,
	output reg  [11:0] sys_height = 12'd0,
	output reg  [13:0] sys_stride = 14'd0,

	input  wire        clk_ddr,
	input  wire        rst_ddr,
	input  wire [27:0] vbuf_address,
	input  wire        vbuf_read,
	input  wire        vbuf_waitrequest,
	input  wire        rerr,
	input  wire [15:0] oob
);

/////////////////////////////// clk: the latch ///////////////////////////////

wire valid = fb_base[39:32] == 8'd0 && fb_base[31] &&
             fb_width  != 12'd0 && fb_width  <= 12'd1920 &&
             fb_height != 12'd0 && fb_height <= 12'd1080 &&
             fb_stride[15:14] == 2'd0 && fb_stride >= {2'd0, fb_width, 2'b00};

wire vs_s, ack_v, ack_q, ev_s, req_busy;
lw_sync #(.W(1)) vs_sync(.clk(clk), .d(vs), .q(vs_s));

reg        vs_q = 1'b0, en = 1'b0, armed = 1'b0, waiting = 1'b0, req_go = 1'b0, ev_q = 1'b0;
reg [54:0] act = 55'd0;   // {en, core base[31:8], width, height, stride[13:8]}
wire       edge_f = vs_s & ~vs_q;

always @(posedge clk) begin
	if (rst) begin
		vs_q <= 0; en <= 0; armed <= 0; waiting <= 0; req_go <= 0; ev_q <= 0;
		frames <= 0; accepted <= 0; idle <= 1; black <= 0; rd_err <= 0; act <= 0;
	end
	else begin
		vs_q   <= vs_s;
		ev_q   <= ev_s;
		rd_err <= ev_s ^ ev_q;
		if (req_go && !req_busy) req_go <= 0;
		if (edge_f) begin
			frames   <= frames + 1'd1;
			en       <= fb_show & valid;
			accepted <= fb_show & valid;
			black    <= fb_show & ~valid;
			act      <= {fb_show & valid, 1'b0, fb_base[30:8], fb_width, fb_height, fb_stride[13:8]};
			if (fb_show & valid) begin idle <= 0; armed <= 0; end
			else if (!waiting) begin waiting <= 1; req_go <= 1; end
		end
		if (ack_v) begin
			waiting <= 0;
			if (!en) begin
				if (armed && !ack_q) idle <= 1;
				armed <= 1;
			end
		end
	end
end

/////////////////////////////// clk -> clk_sys: ascal's framebuffer nets ///////////////////////////////

wire [54:0] act_q;
wire        act_v;
lw_xfer #(.W(55)) x_act(.s_clk(clk), .s_go(1'b1), .s_d(act), .s_busy(), .d_clk(clk_sys), .d_q(act_q), .d_v(act_v));

always @(posedge clk_sys) begin
	if (rst_sys) begin
		sys_en <= 0; sys_base <= 0; sys_width <= 0; sys_height <= 0; sys_stride <= 0;
	end
	else if (act_v) begin
		sys_en     <= act_q[54];
		sys_base   <= {act_q[53:30], 8'd0};
		sys_width  <= act_q[29:18];
		sys_height <= act_q[17:6];
		sys_stride <= {act_q[5:0], 8'd0};
	end
end

/////////////////////////////// clk_ddr: the framebuffer reads, the DDR master's events ///////////////////////////////

wire req_v;
lw_xfer #(.W(1)) x_req(.s_clk(clk), .s_go(req_go), .s_d(1'b1), .s_busy(req_busy), .d_clk(clk_ddr), .d_q(), .d_v(req_v));

wire fb_rd = vbuf_read && !vbuf_waitrequest &&
             ({vbuf_address, 4'd0} < SCR_LO || {vbuf_address, 4'd0} >= SCR_HI);

reg        seen = 1'b0, rep = 1'b0, ack_go = 1'b0, ev_t = 1'b0, rerr_q = 1'b0;
reg [15:0] oob_q = 16'd0;
wire       ack_busy;
always @(posedge clk_ddr) begin
	if (rst_ddr) begin
		seen <= 0; rep <= 0; ack_go <= 0; ev_t <= 0; rerr_q <= 0; oob_q <= 0;
	end
	else begin
		rerr_q <= rerr;
		oob_q  <= oob;
		if ((rerr & ~rerr_q) | (oob != oob_q)) ev_t <= ~ev_t;
		if (ack_go && !ack_busy) ack_go <= 0;
		if (req_v) begin
			rep    <= seen | fb_rd;
			seen   <= 0;
			ack_go <= 1;
		end
		else if (fb_rd) seen <= 1;
	end
end

lw_xfer #(.W(1)) x_ack(.s_clk(clk_ddr), .s_go(ack_go), .s_d(rep), .s_busy(ack_busy), .d_clk(clk), .d_q(ack_q), .d_v(ack_v));
lw_sync #(.W(1)) ev_sync(.clk(clk), .d(ev_t), .q(ev_s));

endmodule

`default_nettype wire
