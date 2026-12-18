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
// - Frame boundary: a rising edge of the scaler's output vsync (vs, another clock's register), seen on clk, taken
//   once no store (wr) has landed in the two cycles before it (so the region product below is the stored words'):
//   two clk cycles after the last store at the latest, so a stream of stores postpones it. At each one the words
//   are judged: en = CTRL.show and the setting valid; frames counts the boundaries; accepted = en; black =
//   CTRL.show and not valid. The word crosses to clk_sys (lw_xfer) at the boundary only, so ascal's o_fb_* change
//   once per frame and a frame is never torn by a store. A boundary while the previous word still crosses (two
//   boundaries closer than a clk_sys round trip, or a stalled clk_sys) keeps the previous word on clk_sys: that
//   setting shows one frame late, STATUS 3 meanwhile reporting the new one, and the next boundary repairs it.
// - Valid: BASE_HI 0; WIDTH 1..1920, HEIGHT 1..1080, STRIDE < 16384 (ascal's 14 bits) and >= WIDTH x 4; and the
//   region ascal reads inside [SCR_HI + OFS, TOP + OFS) (CPU addresses): from BASE, at or above the end of ascal's
//   scratch, to BASE + (HEIGHT + 1) x STRIDE + ceil(WIDTH x 4 / BURST) x BURST, the end of line HEIGHT + 1 as ascal
//   fetches it, in whole BURST-byte bursts from the line's start (sys/ascal.vhd: o_adrs = o_vacpt x o_stride +
//   o_hbcpt x N_BURST, o_hbcpt below o_hburst = ceil(WIDTH x 4 / N_BURST)). o_vacpt starts each frame at 1 and the
//   read on the window's last line follows ivsize + floor((vsize - 3 x ivsize) / (2 x vsize)) carries, so it reads
//   line HEIGHT + 1 when the window is at least three times the frame's height, and never a later one. The bound
//   holds while ascal keeps up: an underrunning ascal (a line shorter than its burst fetch) misses its vmin reset
//   of o_vacpt and reads on past the frame, so oob can move for a frame at the top edge; ddr_axi4 drops those
//   reads, STATUS bit 1 reports them, and they stay inside reserved memory. An invalid setting with CTRL.show is
//   `black` (the caller blanks) and not accepted.
// - idle: 1 only when the block's framebuffer reads have STOPPED, as measured on vbuf: a read outside ascal's
//   scratch [SCR_LO, SCR_HI) while the block owns ascal's framebuffer mode (sys_en, synchronised to clk_ddr), so a
//   core's own MISTER_FB framebuffer, read while CTRL is 0, is not the block's. At each boundary with en 0 a clear
//   request crosses to clk_ddr (lw_xfer), which answers whether such a read was taken since the previous clear, and
//   clears. idle rises on an answer of "none" with en 0 and no boundary taking en 1 in that cycle; a boundary with
//   en 1 clears it. An answer's interval began at the previous clear, so the first answer after en falls covers the
//   whole en stretch and idle rises at the second answer at the earliest, a frame later. ascal's switch lags sys_en
//   by a few cycles (FB_EN on clk_sys, then ascal's copy on clk_ddr), so a block read can follow ownership's end,
//   but only by those cycles: it precedes any answer that can raise idle. Reset: 1 (stage 2's reset resets ascal,
//   which then reads only its scratch).
// - rd_err: a clk pulse per DDR master event: rerr rising, or the oob count changing (a framebuffer past the
//   window). Both are clk_ddr registers; an event sets a pending bit that crosses by handshake (lw_xfer ev_xfer):
//   the events while one crosses coalesce into the next pulse, none is lost.
// Resets: rst (clk), rst_sys (clk_sys), rst_ddr (clk_ddr), synchronous, each its domain's; every register's
// declaration initialiser is its reset value. clk_ddr (sys_top_de25's clk_ddr_f) runs from user mode, before the
// release: its registers rest on rst_ddr, held until the release, not on their initialisers (DE25_I). The lw_sync
// and lw_xfer cells have no reset (they converge from any state onto inputs that are held at their reset values).

`ifndef DE25_I
`ifdef DE25_TB_XSTART
`define DE25_I(v)
`else
`define DE25_I(v) = v
`endif
`endif

module de25_fb_scan #(
	parameter [31:0] SCR_LO = 32'h1E00_0000,   // ascal's scratch, core byte addresses: RAMBASE ..
	parameter [31:0] SCR_HI = 32'h1F80_0000,   // .. RAMBASE + 3 x RAMSIZE
	parameter [31:0] TOP    = 32'h4000_0000,   // the DDR master's window top, core byte addresses
	parameter [31:0] OFS    = 32'h8000_0000,   // CPU physical = core address + OFS
	parameter        BURST  = 256              // ascal's N_BURST, bytes, a power of two
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        wr,           // a store to the scan-out block's page (its words change on this edge)
	input  wire        fb_show,
	input  wire [39:0] fb_base,
	input  wire [11:0] fb_width,
	input  wire [11:0] fb_height,
	input  wire [15:0] fb_stride,
	input  wire        vs,
	output reg  [15:0] frames   = 16'd0,
	output wire        accepted,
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

/////////////////////////////// clk: the judgement at the boundary ///////////////////////////////

localparam [32:0] REG_LO = {1'b0, SCR_HI} + {1'b0, OFS};
localparam [32:0] REG_HI = {1'b0, TOP} + {1'b0, OFS};
localparam [14:0] BMASK  = BURST - 1;

reg  [20:0] prod_q   = 21'd0;   // (HEIGHT + 1) x STRIDE[15:8]: the lines read, bytes / 256, a cycle after the words
reg   [1:0] settle_q = 2'd0;    // cycles left until prod_q is the stored words' product
wire [14:0] span_w   = ({1'b0, fb_width, 2'b00} + BMASK) & ~BMASK;   // line HEIGHT's fetch, bytes
wire [32:0] reg_end  = {1'b0, fb_base[31:0]} + {4'd0, prod_q, 8'd0} + {18'd0, span_w};

wire valid = fb_base[39:32] == 8'd0 && {1'b0, fb_base[31:0]} >= REG_LO && reg_end <= REG_HI &&
             fb_width  != 12'd0 && fb_width  <= 12'd1920 &&
             fb_height != 12'd0 && fb_height <= 12'd1080 &&
             fb_stride[15:14] == 2'd0 && fb_stride >= {2'd0, fb_width, 2'b00};
wire ok = fb_show & valid;

wire vs_s, ack_v, ack_q, ev_v, req_busy;
lw_sync #(.W(1)) vs_sync(.clk(clk), .d(vs), .q(vs_s));

reg  vs_q = 1'b0, pend = 1'b0, en = 1'b0, waiting = 1'b0, req_go = 1'b0;
wire edge_f = vs_s & ~vs_q;
wire go     = (edge_f | pend) && settle_q == 2'd0;   // the boundary, taken
assign accepted = en;

always @(posedge clk) begin
	if (rst) begin
		vs_q <= 0; pend <= 0; en <= 0; waiting <= 0; req_go <= 0; prod_q <= 0; settle_q <= 0;
		frames <= 0; idle <= 1; black <= 0; rd_err <= 0;
	end
	else begin
		prod_q   <= ({1'b0, fb_height} + 13'd1) * fb_stride[15:8];
		settle_q <= wr ? 2'd2 : settle_q - {1'b0, settle_q != 2'd0};
		vs_q     <= vs_s;
		rd_err   <= ev_v;
		pend     <= (edge_f | pend) & ~go;
		if (req_go && !req_busy) req_go <= 0;
		if (go) begin
			frames <= frames + 1'd1;
			en     <= ok;
			black  <= fb_show & ~valid;
			if (ok) idle <= 0;
			else if (!waiting) begin waiting <= 1; req_go <= 1; end
		end
		if (ack_v) begin
			waiting <= 0;
			if (!en && !ack_q && !(go && ok)) idle <= 1;
		end
	end
end

/////////////////////////////// clk -> clk_sys: ascal's framebuffer nets ///////////////////////////////

// {en, core base[31:8] (BASE - OFS: BASE is at least OFS when valid), width, height, stride[13:8]}, at the boundary
wire [54:0] act_q;
wire        act_v;
lw_xfer #(.W(55)) x_act(.s_clk(clk), .s_go(go),
                        .s_d({ok, 1'b0, fb_base[30:8], fb_width, fb_height, fb_stride[13:8]}), .s_busy(),
                        .d_clk(clk_sys), .d_q(act_q), .d_v(act_v));

reg own_lwx = 1'b0;   // sys_en's copy for own_sync (an lw_sync's source is a *_lwx register)
always @(posedge clk_sys) begin
	if (rst_sys) begin
		sys_en <= 0; own_lwx <= 0; sys_base <= 0; sys_width <= 0; sys_height <= 0; sys_stride <= 0;
	end
	else if (act_v) begin
		sys_en     <= act_q[54];
		own_lwx    <= act_q[54];
		sys_base   <= {act_q[53:30], 8'd0};
		sys_width  <= act_q[29:18];
		sys_height <= act_q[17:6];
		sys_stride <= {act_q[5:0], 8'd0};
	end
end

/////////////////////////////// clk_ddr: the framebuffer reads, the DDR master's events ///////////////////////////////

wire req_v;
lw_xfer #(.W(1)) x_req(.s_clk(clk), .s_go(req_go), .s_d(1'b1), .s_busy(req_busy), .d_clk(clk_ddr), .d_q(), .d_v(req_v));

// ownership: sys_en on clk_ddr
wire own_s;
lw_sync #(.W(1)) own_sync(.clk(clk_ddr), .d(own_lwx), .q(own_s));

wire fb_rd = own_s && vbuf_read && !vbuf_waitrequest &&
             ({vbuf_address, 4'd0} < SCR_LO || {vbuf_address, 4'd0} >= SCR_HI);

// clk_ddr is pll_ddr's free clock, running before the release: these registers rest on rst_ddr alone (their
// initialiser is DE25_I, which the top bench's XSTART arms remove)
reg        seen `DE25_I(1'b0), rep `DE25_I(1'b0), ack_go `DE25_I(1'b0), ev_p `DE25_I(1'b0), rerr_q `DE25_I(1'b0);
reg [15:0] oob_q `DE25_I(16'd0);
wire       ack_busy, ev_busy;
always @(posedge clk_ddr) begin
	if (rst_ddr) begin
		seen <= 0; rep <= 0; ack_go <= 0; ev_p <= 0; rerr_q <= 0; oob_q <= 0;
	end
	else begin
		rerr_q <= rerr;
		oob_q  <= oob;
		// an event sets ev_p, its launch clears it; a set wins, so an event in the launch's cycle waits for the next
		if ((rerr & ~rerr_q) | (oob != oob_q)) ev_p <= 1;
		else if (!ev_busy) ev_p <= 0;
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
lw_xfer #(.W(1)) ev_xfer(.s_clk(clk_ddr), .s_go(ev_p & ~ev_busy), .s_d(1'b1), .s_busy(ev_busy), .d_clk(clk), .d_q(),
                         .d_v(ev_v));

endmodule

`default_nettype wire
