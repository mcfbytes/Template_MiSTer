// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_pclk.sv -- route A's pixel clock: pll_pix per mode, vsync_adjust=2, the Si5332 (docs/DE25-VIDEO-INTERFACE.md)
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

// The LW page DE25_PCLK_PAGE: words 0-31 this module's, 64-127 de25_i2c_host's window (zero without SI).
// Everything runs on clk (BF23's clk_lw); the frame arrives here already crossed.
module de25_pclk #(
	parameter integer CLK_HZ    = 50_000_000,
	parameter integer SI        = 1,                 // the Si5332 master and vsync_adjust=2 are built
	parameter integer REF_KHZ   = 50000,
	parameter integer FMAX_KHZ  = 148500,
	parameter integer TX_PS     = 5555,
	parameter integer ID_CY     = CLK_HZ / 100,      // the bench shortens these
	parameter integer FLIP_CY   = CLK_HZ / 1000,
	parameter integer LOCK_WAIT = 5000,
	parameter integer LOCK_TMO  = 5_000_000,
	parameter integer INIT_DLY  = 50_000,
	parameter integer RETRY_P   = 50_000
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        f_v,          // one cycle: a 0x20 frame with its PLL words ended
	input  wire [17:0] f_m,
	input  wire [17:0] f_n,
	input  wire [17:0] f_c,
	input  wire        f_adj,        // its word 9 bit 15: vsync_adjust=2 (and not the Menu)

	input  wire  [9:0] rword,
	output reg  [31:0] rdata,
	input  wire        wr,
	input  wire  [9:0] wword,
	input  wire [31:0] wdata,
	input  wire  [3:0] be,

	output wire  [8:0] core_avl_address,
	output wire        core_avl_read,
	output wire        core_avl_write,
	output wire  [7:0] core_avl_writedata,
	input  wire  [7:0] core_avl_readdata,
	input  wire        pll_hold,     // de25_pll_seq's hold and own
	output wire        pll_own,
	input  wire        pix_locked,   // asynchronous
	input  wire        clk_pix,      // pll_pix's outclk0: de25_fcount's reference
	input  wire  [2:0] locks,        // pll_pix, pll_audio, pll_ddr; asynchronous
	input  wire        i_clk,        // ascal's input clock and its o_lltune
	input  wire [15:0] lltune,

	input  wire        scl_pin,
	input  wire        sda_pin,
	output wire        scl_oe,
	output wire        sda_oe,

`ifdef MISTER_DE25_GENLOCK
	input  wire        g_rst,        // on clk_pix, as the four below (docs/DE25-GENLOCK.md)
	input  wire        g_vs,         // ascal's o_vs and o_de
	input  wire        g_de,
	output wire [11:0] g_htotal,     // ascal's three
	output wire [11:0] g_hsstart,
	output wire [11:0] g_hsend,
	input  wire        g_vrr,        // clk_sys, quasi-static, as the timing words
	input  wire [95:0] g_mode,       // {VBP, VS, VFP, HEIGHT, HBP, HS, HFP, WIDTH}
`endif

	output reg         lowlat = 1'b0,   // vsync_adjust=2 in effect (ascal's low-lag mode, FB_LL)
	output reg         rewalk = 1'b0,   // one cycle: pll_pix took a new setting
	output wire        led_locked
);

wire        seq_busy, seq_done, pix_s;
wire [31:0] s_stat, s_cnt, s_req, s_app, s_ph, s_r40, s_r44, s_r5c, s_r60;
de25_pll_seq #(.REF_KHZ(REF_KHZ), .FMAX_KHZ(FMAX_KHZ), .TX_PS(TX_PS), .LOCK_WAIT(LOCK_WAIT), .LOCK_TMO(LOCK_TMO),
               .INIT_DELAY(INIT_DLY), .RETRY_PAUSE(RETRY_P)) seq
(
	.clk(clk), .rst(rst), .req(f_v), .req_m(f_m), .req_n(f_n), .req_c(f_c), .hold(pll_hold), .own(pll_own),
	.busy(seq_busy), .done(seq_done),
	.w_stat(s_stat), .w_cnt(s_cnt), .w_req(s_req), .w_app(s_app), .w_phase(s_ph), .w_r40(s_r40), .w_r44(s_r44),
	.w_r5c(s_r5c), .w_r60(s_r60), .core_avl_address(core_avl_address), .core_avl_read(core_avl_read),
	.core_avl_write(core_avl_write), .core_avl_writedata(core_avl_writedata), .core_avl_readdata(core_avl_readdata),
	.pll_locked(pix_locked)
);
assign pix_s = s_stat[2];

// vsync_adjust=2: requested by the last frame; runs while the chip is usable and pll_pix is idle and locked
reg         adj_req = 1'b0, run = 1'b0;
reg   [7:0] n_frm = 8'd0;
wire        si_present, si_usable, si_at, si_off;
wire [14:0] g_i, g_r;
wire        v_locked;
wire [31:0] v_stat, v_osize, v_udiff, v_offset, v_x, h_rdata;
`ifdef MISTER_DE25_GENLOCK
// GEN_CTL's way: 0 auto (the Si5332 if usable, else Genlock), 1 the Si5332 alone, 2 Genlock alone
reg   [1:0] g_way = 2'd0;
reg   [6:0] g_step_lwx = 7'd0;
(* preserve *) reg g_en_lwx = 1'b0;
reg   [7:0] g_off = 8'd0;            // g_en low for 256 cycles at least: clk_pix sees every stop
wire        w_clk = g_way != 2'd2 && si_usable && SI != 0;
wire        w_gen = g_way != 2'd1 && !w_clk;
wire        g_lk, g_lk_s;
wire [118:0] g_stat;
wire  [2:0] g_st  = g_stat[2:0];
wire  [3:0] g_why = g_en_lwx ? g_stat[6:3] : 4'd0;
wire        g_lkd = g_en_lwx && g_lk_s;
wire        g_can = adj_req && w_gen && g_why == 4'd0;
always @(posedge clk) begin
	if (wr && wword == 10'd17) begin
		if (be[0]) g_way <= wdata[1:0];
		if (be[1]) g_step_lwx <= wdata[14:8];
	end
	if (!(adj_req && w_gen && !seq_busy && !f_v && pix_s)) begin g_off <= 8'd0; g_en_lwx <= 1'b0; end
	else if (!(&g_off)) g_off <= g_off + 1'd1;
	else g_en_lwx <= 1'b1;
	if (rst) begin g_way <= 2'd0; g_step_lwx <= 7'd0; g_off <= 8'd0; g_en_lwx <= 1'b0; end
end
de25_genlock genlock
(
	.clk(clk_pix), .rst(g_rst), .en(g_en_lwx), .step(g_step_lwx), .vrr(g_vrr), .mode(g_mode), .i_clk(i_clk),
	.lltune(lltune), .o_vs(g_vs), .o_de(g_de), .htotal(g_htotal), .hsstart(g_hsstart), .hsend(g_hsend),
	.lock_lwx(g_lk), .lclk(clk), .stat(g_stat)
);
lw_sync g_lk_sync(.clk(clk), .d(g_lk), .q(g_lk_s));
`endif
always @(posedge clk) begin
	rewalk <= seq_done;
	if (rst) begin adj_req <= 1'b0; run <= 1'b0; lowlat <= 1'b0; n_frm <= 8'd0; end
	else begin
		if (f_v) begin adj_req <= f_adj; n_frm <= n_frm + 1'd1; end
`ifdef MISTER_DE25_GENLOCK
		run    <= w_clk && adj_req && !seq_busy && !f_v && pix_s;
		lowlat <= (f_v ? f_adj : adj_req) && (w_clk || (w_gen && !f_v && !seq_busy && pix_s && g_lkd));
`else
		run    <= SI != 0 && adj_req && si_usable && !seq_busy && !f_v && pix_s;
		lowlat <= SI != 0 && (f_v ? f_adj : adj_req) && si_usable;
`endif
	end
end
`ifdef MISTER_DE25_GENLOCK
assign led_locked = run ? v_locked : g_can ? g_lkd : pix_s;
`else
assign led_locked = run ? v_locked : pix_s;
`endif

generate if (SI != 0) begin : g_si
	de25_vadj vadj
	(
		.clk(clk), .rst(rst), .ena(run), .i_clk(i_clk), .lltune(lltune), .locked(v_locked), .goal_i(g_i), .goal_r(g_r),
		.w_stat(v_stat), .w_osize(v_osize), .w_udiff(v_udiff), .w_offset(v_offset), .w_x(v_x)
	);
	de25_i2c_host #(.CLK_HZ(CLK_HZ), .ID_CY(ID_CY), .TRIM(1), .FLIP_CY(FLIP_CY), .HOST(0)) i2c_host
	(
		.clk(clk), .rst(rst), .scl_pin(scl_pin), .sda_pin(sda_pin), .scl_oe(scl_oe), .sda_oe(sda_oe),
		.rword(rword[5:0]), .rdata(h_rdata), .wr(wr && wword[9:6] == 4'd1), .wword(wword[5:0]), .wdata(wdata),
		.be(be), .ref_clk(clk_pix), .ref_hold(seq_busy | ~pix_s), .locks(locks), .goal_v(run), .goal_i(g_i),
		.goal_r(g_r), .present(si_present), .usable(si_usable), .at_goal(si_at), .is_off(si_off)
	);
end else begin : g_nosi
	assign {v_locked, g_i, g_r, si_present, si_usable, si_at, si_off, scl_oe, sda_oe} = 0;
	assign {v_stat, v_osize, v_udiff, v_offset, v_x, h_rdata} = 0;
end endgenerate

wire [2:0] s_res = s_stat[31:29];
`ifdef MISTER_DE25_GENLOCK
wire  [1:0] way = !adj_req ? 2'd0 : w_clk ? 2'd1 : g_can ? 2'd2 : 2'd0;
wire [31:0] status = {n_frm, 1'b0, g_why, s_res, 2'd0, g_lkd, way, si_off, si_at, v_locked, si_usable, si_present,
                      adj_req & !lowlat & !g_can, adj_req, lowlat, s_res == 3'd2, seq_busy, pix_s};
`else
wire [31:0] status = {n_frm, 5'd0, s_res, 5'd0, si_off, si_at, v_locked, si_usable, si_present, adj_req & !lowlat,
                      adj_req, lowlat, s_res == 3'd2, seq_busy, pix_s};
`endif
always @(*) begin
	rdata = 32'd0;
	if (rword[9:6] == 4'd1) rdata = h_rdata;
	else if (rword[9:5] == 5'd0)
		case (rword[4:0])
			5'd0:  rdata = 32'h50434C4B;   // "PCLK"
`ifdef MISTER_DE25_GENLOCK
			5'd1:  rdata = {8'h01, 6'd0, 1'b1, SI != 0, TX_PS[15:0]};
			5'd17: rdata = {17'd0, g_step_lwx, 6'd0, g_way};
			5'd25: rdata = {g_st, g_stat[7], g_stat[8], 1'b0, g_stat[18:9], 4'd0, g_stat[30:19]};
			5'd26: rdata = {4'd0, g_stat[54:43], 4'd0, g_stat[42:31]};
			5'd27: rdata = {8'd0, g_stat[78:55]};
			5'd28: rdata = {{8{g_stat[102]}}, g_stat[102:79]};
			5'd29: rdata = {16'd0, g_stat[118:103]};
`else
			5'd1:  rdata = {8'h01, 7'd0, SI != 0, TX_PS[15:0]};
`endif
			5'd2:  rdata = FMAX_KHZ;
			5'd3:  rdata = REF_KHZ;
			5'd4:  rdata = status;
			5'd8:  rdata = s_stat;
			5'd9:  rdata = s_cnt;
			5'd10: rdata = s_req;
			5'd11: rdata = s_app;
			5'd12: rdata = s_ph;
			5'd13: rdata = s_r40;
			5'd14: rdata = s_r44;
			5'd15: rdata = s_r5c;
			5'd16: rdata = s_r60;
			5'd20: rdata = v_stat;
			5'd21: rdata = v_osize;
			5'd22: rdata = v_udiff;
			5'd23: rdata = v_offset;
			5'd24: rdata = v_x;
			default: rdata = 32'd0;
		endcase
end

endmodule

`default_nettype wire
