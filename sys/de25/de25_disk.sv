// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_disk.sv -- part of the DE25-Nano framework (sys/de25)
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


`ifdef MISTER_OCRAM_DISK
`default_nettype none

// The disk lane beside the mailbox's master (docs/DE25-DISK.md): de25_disk_ring.sv and every crossing to
// de25_disk_sys.sv. No lw_xfer here is launched while it is busy (docs, "The crossings"; tb/de25/disk_tb.sv).

module de25_disk
(
	input  wire        clk,              // the mailbox's clock (clk_ddr)

	input  wire        s_live,
	input  wire        s_tick,
	input  wire        evt_stop,
	output wire        c_bound,
	output wire        c_rest,           // both halves at rest: a hello may go on
	output wire        c_fault,
	output wire        c_mid,

	output wire        c_req,
	output wire        c_we,
	output wire [15:0] c_off,
	output wire [31:0] c_wdata,
	input  wire        c_grant,
	input  wire        c_done,
	input  wire        c_ok,
	input  wire [31:0] c_rdata,

	output wire        r_post,
	output wire [31:0] r_hdr,
	output wire        r_wv,
	output wire [31:0] r_wd,
	input  wire        r_start,
	input  wire        r_wtake,
	input  wire        r_pub,
	input  wire [15:0] e_tail,
	input  wire [15:0] e_head_nx,

	input  wire        gp_view,          // raw GPO bit 31, the I/O view
	input  wire        gp_run,           // raw GPO bit 28, RUN
	input  wire        clk_sys,
	input  wire [86:0] f_lane,           // {BLKSZ, on, a_d[31:0], a_ok, a_go, rq_d[47:0], rq_go}
	output wire [36:0] t_lane            // {bind, enable, code[2:0], d[31:0]}
);

`include "sys/ocram_cfg.vh"

// Two users of ring 4's span, of the block slots, or of the consumer port stop the build.
`ifdef MISTER_OCRAM_DIAG
ocram_disk_excludes_MISTER_OCRAM_DIAG diag_guard();
`endif
`ifdef MISTER_LW_SECTOR_SLOT
disk_slots_on_two_feeders lw_guard();
`endif
generate
	if (OCRAM_SEC_EN != 0 || OCRAM_MNT_EN != 2'd0) begin : g_two
		disk_slots_on_two_feeders guard();
	end
	if (OCRAM_FIO_EN != 0 && OCRAM_FIO_RING == 32'd13) begin : g_span
		ocram_fio_ring_on_ring4_span guard();
	end
endgenerate

// clk
wire        hen_d, bind_d, on_b, quiet_b, idle, x_go, b_v, q_v;
wire [34:0] x_d;
wire [32:0] b_q;
wire [47:0] q_q;
(* preserve *) reg hen_lwx  = 1'b0;     // the enable: a session, no fault
(* preserve *) reg bind_lwx = 1'b0;     // the host asks for the slots
// clk_sys
wire        hen_s, bind_s, rn_s, idv_s, w_v;
wire [34:0] w_q;
(* preserve *) reg on_lwx    = 1'b0;    // the lane has the slots
(* preserve *) reg quiet_lwx = 1'b0;    // the levels are down here and the lane is off or cut
reg         armed = 1'b0;

wire        rq_go = f_lane[0];
wire [47:0] rq_d  = f_lane[48:1];
wire        a_go  = f_lane[49];
wire        a_ok  = f_lane[50];
wire [31:0] a_d   = f_lane[82:51];
wire        on    = f_lane[83];

always @(posedge clk) begin
	hen_lwx  <= hen_d;
	bind_lwx <= bind_d;
end
always @(posedge clk_sys) begin
	on_lwx    <= on;
	quiet_lwx <= !hen_s && !bind_s && !on;
	// RUN or the view lost ends the session here too, should clk have stopped; it takes a new enable to go on
	armed     <= !hen_s || (armed && !rn_s && !idv_s);
end

lw_sync #(.W(2)) lvl_sync(.clk(clk_sys), .d({bind_lwx, hen_lwx}), .q({bind_s, hen_s}));
lw_sync #(.W(2)) back_sync(.clk(clk), .d({quiet_lwx, on_lwx}), .q({quiet_b, on_b}));
lw_arst run_c(.clk(clk_sys), .rst_n(gp_run), .q(rn_s));
lw_arst view_c(.clk(clk_sys), .rst_n(gp_view), .q(idv_s));

/* verilator lint_off PINCONNECTEMPTY */   // busy: docs/DE25-DISK.md
lw_xfer #(.W(35)) x_word(.s_clk(clk), .s_go(x_go), .s_d(x_d), .s_busy(), .d_clk(clk_sys), .d_q(w_q), .d_v(w_v));
lw_xfer #(.W(33)) x_ans(.s_clk(clk_sys), .s_go(a_go), .s_d({a_ok, a_d}), .s_busy(), .d_clk(clk), .d_q(b_q), .d_v(b_v));
lw_xfer #(.W(48)) x_req(.s_clk(clk_sys), .s_go(rq_go), .s_d(rq_d), .s_busy(), .d_clk(clk), .d_q(q_q), .d_v(q_v));
/* verilator lint_on PINCONNECTEMPTY */

assign t_lane = {bind_s, hen_s & armed & ~rn_s & ~idv_s, w_v ? w_q[34:32] : 3'd0, w_q[31:0]};
assign c_rest = quiet_b & !hen_lwx & idle;

de25_disk_ring ring
(
	.clk(clk), .s_live(s_live), .s_tick(s_tick), .evt_stop(evt_stop),
	.c_bound(c_bound), .c_idle(idle), .c_fault(c_fault), .c_mid(c_mid),
	.c_req(c_req), .c_we(c_we), .c_off(c_off), .c_wdata(c_wdata),
	.c_grant(c_grant), .c_done(c_done), .c_ok(c_ok), .c_rdata(c_rdata),
	.r_post(r_post), .r_hdr(r_hdr), .r_wv(r_wv), .r_wd(r_wd),
	.r_start(r_start), .r_wtake(r_wtake), .r_pub(r_pub), .e_tail(e_tail), .e_head_nx(e_head_nx),
	.hen_d(hen_d), .bind_d(bind_d), .on_b(on_b), .blksz(f_lane[86:84]),
	.x_go(x_go), .x_d(x_d), .b_v(b_v), .b_q(b_q), .q_v(q_v), .q_q(q_q)
);

endmodule

`default_nettype wire
`endif
