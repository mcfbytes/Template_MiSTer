// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_i2c_host.sv -- the Si5332's I2C master on CAM_I2C: route A's guarded trim (docs/DE25-VIDEO-INTERFACE.md)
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
`include "de25_si5332.vh"

// Probe v2/v3's master (HOST = 1); the framework's (HOST = 0, TRIM = 1) takes no host transaction and steps ID1
// toward goal_i/goal_r (nominal while !goal_v or OFF) through de25_i2c_tguard alone.
module de25_i2c_host #(
	parameter integer    CLK_HZ  = 50_000_000,
	parameter integer    N       = 1,                                 // the whitelist (de25_i2c_guard)
	parameter [N*24-1:0] WL      = {1'b0, 7'h6A, 8'h09, 8'h0C},
	parameter integer    MAXN    = 1,                                 // data bytes per write transaction
	parameter integer    STR_CY  = CLK_HZ / 100,                      // a clock stretched longer aborts
	parameter integer    IDLE_CY = CLK_HZ / 10000,                    // both lines high this long before a START
	parameter integer    ID_CY   = CLK_HZ / 100,                      // the identity reads start this long after rst
	parameter [6:0]      ID_SL   = 7'h6A,                             // the identity latch (docs/DE25-SI5332.md 7.1):
	parameter [55:0]     ID_RG   = 56'h07_21_12_11_10_0F_0E,          // registers, the first at the right
	parameter [55:0]     ID_VAL  = 56'h02_6A_01_66_38_01_21,          // and the values they must read
	parameter integer    TRIM    = 0,                                 // v3 (MISTER_DE25_I2C_TRIM)
	parameter integer    FLIP_CY = CLK_HZ / 1000,                     // v3: at most one bank flip per this many cycles
	parameter integer    HOST    = 1                                  // 0: no host CMD/GO/GO_TRIM (the framework)
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        scl_pin,          // asynchronous
	input  wire        sda_pin,
	output reg         scl_oe = 1'b0,    // 1 pulls the line low; nothing here drives a line high
	output reg         sda_oe = 1'b0,
	input  wire  [5:0] rword,            // word index in the 256-byte window
	output reg  [31:0] rdata,
	input  wire        wr,
	input  wire  [5:0] wword,
	input  wire [31:0] wdata,
	input  wire  [3:0] be,
	input  wire        ref_clk,          // de25_fcount's reference: BF23 in the probe, clk_hdmi in the framework
	input  wire        ref_hold,         // clk's domain: ref_clk is being reconfigured or is unlocked (fcount's hold)
	input  wire  [2:0] locks,            // v3: pll_pix, pll_audio, pll_ddr locked; asynchronous
	input  wire        goal_v,           // HOST = 0: step toward goal_i/goal_r, else toward nominal
	input  wire [14:0] goal_i,
	input  wire [14:0] goal_r,
	output wire        present,          // identity and plan latch OK, OFF clear
	output wire        usable,           // present, restore done OK, no fault or violation
	output wire        at_goal,          // idle, and the live bank is the goal
	output wire        is_off            // OFF (word 40 bit 0): the goal is nominal, then no transaction
);

localparam integer QF    = CLK_HZ / (100_000 * 4);   // a quarter bit at 100 kHz
localparam integer QS    = CLK_HZ / (50_000 * 4);    // and at 50 kHz
localparam [31:0]  MAGIC = 32'h49324348;             // "I2CH"
localparam [7:0]   VER   = HOST == 0 ? 8'h04 : TRIM ? 8'h03 : 8'h02;
localparam [31:0]  KEY   = 32'h53435257;             // "SCRW": arms the next transaction's data writes
localparam [31:0]  TKEY  = 32'h5452494D;             // "TRIM": arms the next GO_TRIM
localparam [1:0]   C_RD = 0, C_WR = 1, C_PTR = 2, C_REC = 3;

wire scl_s, sda_s;
lw_sync #(.W(2), .INIT(1'b1)) pin_sync(.clk(clk), .d({scl_pin, sda_pin}), .q({scl_s, sda_s}));

// the bit engine (v1's, de25_i2c_probe.sv): one operation at a time, each quarter of a bit qd+1 cycles
localparam [2:0] OP_START = 0, OP_RSTART = 1, OP_TX = 2, OP_RX = 3, OP_STOP = 4, OP_CLK9 = 5;
reg        op_busy = 1'b0;
reg  [2:0] op      = 3'd0;
reg  [7:0] op_d    = 8'd0;
reg        op_mack = 1'b0;   // RX: ACK the byte (another follows)
reg        op_ack  = 1'b0;
reg        op_err  = 1'b0;
reg  [3:0] bn      = 4'd0;
reg  [2:0] q       = 3'd0;
reg  [8:0] qd      = 9'd0;
reg  [8:0] qc      = 9'd0;
reg        wscl    = 1'b0;
reg [31:0] stc     = 32'd0;

// the host's registers and the latched command
reg [31:0] cmd     = 32'd0;
reg  [7:0] wbuf [0:15];
reg  [7:0] rbuf [0:15];
reg        armed   = 1'b0;
reg  [6:0] c_sl    = 7'd0;
reg  [7:0] c_rg    = 8'd0;
reg  [4:0] c_n     = 5'd1;
reg  [1:0] c_op    = 2'd0;
reg        c_slow  = 1'b0;
reg  [4:0] k       = 5'd0, nb = 5'd0;
reg        busy = 1'b0, done = 1'b0, ok = 1'b0, ok_p = 1'b0, go_ign = 1'b0;
reg        s_naw = 1'b0, s_nptr = 1'b0, s_ndat = 1'b0, s_nar = 1'b0, s_str = 1'b0, s_mis = 1'b0, s_stuck = 1'b0;
reg        s_wl = 1'b0, s_lock = 1'b0, s_rec = 1'b0;
reg [15:0] n_txn = 16'd0, n_ref = 16'd0, n_dat = 16'd0, n_ptr = 16'd0;
reg        viol = 1'b0, s_id = 1'b0, s_vr = 1'b0;   // viol: a write was refused; writes stay off until reset
reg        id_run = 1'b0, id_done = 1'b0, id_ok = 1'b0;
reg  [2:0] id_i   = 3'd0;
reg  [6:0] id_bad = 7'd0;                            // per identity register: failed or differed
reg [31:0] id_tmr = 32'd0;
wire       id_hit = ok_p && rbuf[0] == ID_VAL[8 * id_i +: 8];

// v3: the plan latch and the trim sequencer (docs/DE25-SI5332.md 13.5-13.6); each step is one transaction of ours
localparam [4:0] S_IDLE = 0, S_BOOT = 1, S_PL = 2, S_T0 = 3, S_T1 = 4, S_T2 = 5, S_T3 = 6, S_W = 7, S_RB = 8,
                 S_FW = 9, S_FL = 10, S_F35 = 11, S_F07 = 12;
localparam [14:0] NOM_I = `DE25_SI_INOM, TDEN = `DE25_SI_DEN;
localparam integer PL_N = 38;
reg  [4:0] sq      = S_BOOT;
reg        sq_run  = 1'b0, sq_wt = 1'b0, sq_rst = 1'b0, init_done = 1'b0;
reg  [5:0] pi      = 6'd0;
reg        pl_done = 1'b0, pl_ok = 1'b0;
reg  [5:0] pl_nbad = 6'd0;
reg  [7:0] pl_frg  = 8'd0, pl_fval = 8'd0;
reg        b35_v = 1'b0, b35 = 1'b0, rb_ok = 1'b0, live_v = 1'b0, tfault = 1'b0, arm_t = 1'b0;
reg [14:0] l_i = 15'd0, l_r = 15'd0, l_d = 15'd0, t_i = 15'd0, t_r = 15'd0;
reg [31:0] trim    = {1'b0, NOM_I, 16'd0};
reg  [7:0] int_d   = 8'd0;
reg  [2:0] wi      = 3'd0;
reg [31:0] ftmr    = 32'd0;
reg [15:0] n_flip  = 16'd0, n_trim = 16'd0, n_int = 16'd0;
reg  [7:0] r_steps = 8'd0;
reg        t_done = 1'b0, t_ok = 1'b0, t_ign = 1'b0, r_key = 1'b0, r_state = 1'b0, r_win = 1'b0, r_step = 1'b0;
reg        f_35 = 1'b0, f_io = 1'b0, f_live = 1'b0, f_rb = 1'b0, f_35b = 1'b0, f_07 = 1'b0;
reg        rs_done = 1'b0, rs_ok = 1'b0, s_pl = 1'b0, sq_boot = 1'b0, off = 1'b0;
reg  [4:0] m_lg    = 5'd24;
reg        lk_clr  = 1'b0;

function [23:0] pl(input [5:0] x);   // {register, value, mask}: the factory plan of 13.6
begin
	if (x < 6'd18) case (x)
		6'd0: pl = 24'h24_01_FF;  6'd1: pl = 24'h25_60_FF;  6'd2: pl = 24'h26_10_FF;  6'd3: pl = 24'h27_10_FF;
		6'd4: pl = 24'h28_50_FF;  6'd7: pl = 24'h2B_0F_FF;  6'd9: pl = 24'h2D_0A_FF;  6'd17: pl = 24'h35_00_7F;
		default: pl = {8'h24 + {2'd0, x}, 16'h00_FF};
	endcase
	else if (x < 6'd24) pl = {8'h67 + {2'd0, x} - 8'd18, x == 6'd18 ? 8'h32 : x == 6'd23 ? 8'h01 : 8'h00, 8'hFF};
	else if (x == 6'd24) pl = 24'h75_01_FF;
	else if (x == 6'd25) pl = 24'h7B_01_FF;
	else if (x < 6'd32) pl = {8'h54 + {2'd0, x} - 8'd26, 16'h00_FF};
	else pl = {8'h60 + {2'd0, x} - 8'd32, 16'h00_FF};
end
endfunction
wire [23:0] pl_e = pl(pi);
function [7:0] tbyte(input [2:0] o, input [14:0] ti, input [14:0] tr);   // a bank byte at offset o
	case (o)
		3'd0: tbyte = {1'b0, ti[14:8]}; 3'd1: tbyte = ti[7:0]; 3'd2: tbyte = {1'b0, tr[14:8]}; 3'd3: tbyte = tr[7:0];
		3'd4: tbyte = {1'b0, TDEN[14:8]}; default: tbyte = TDEN[7:0];
	endcase
endfunction
wire [2:0]  woff  = wi == 3'd0 ? 3'd4 : wi == 3'd1 ? 3'd5 : wi == 3'd2 ? 3'd2 : wi == 3'd3 ? 3'd3 : wi == 3'd4 ? 3'd0 : 3'd1;
wire [7:0]  b_act = b35 ? 8'h5A : 8'h4E, b_ina = b35 ? 8'h4E : 8'h5A;
wire [29:0] live  = {l_i, 15'd0} - {15'd0, l_i} + (l_d == 15'd1 ? 30'd0 : {15'd0, l_r});
wire        l_ok  = (l_d == 15'd1 && l_r == 15'd0) || (l_d == TDEN && l_r < TDEN);
wire [14:0] rb_i  = {rbuf[0][6:0], rbuf[1]}, rb_r = {rbuf[2][6:0], rbuf[3]}, rb_d = {rbuf[4][6:0], rbuf[5]};
wire        rb_hi = !rbuf[0][7] && !rbuf[2][7] && !rbuf[4][7];
wire        rq_win = trim[30:16] >= `DE25_SI_IMIN && trim[30:16] <= `DE25_SI_IMAX && trim[14:0] < TDEN;
wire        tg_ok, tg_win, tg_step;
wire [14:0] gl_i  = (HOST == 0 && goal_v && !off) ? goal_i : NOM_I;
wire [14:0] gl_r  = (HOST == 0 && goal_v && !off) ? goal_r : 15'd0;
wire [29:0] gx    = {gl_i, 15'd0} - {15'd0, gl_i} + {15'd0, gl_r};
wire        gl_ok = gl_i >= `DE25_SI_IMIN && gl_i <= `DE25_SI_IMAX && gl_r < TDEN;
wire        l_at  = l_i == gl_i && (l_d == 15'd1 ? 15'd0 : l_r) == gl_r;
wire        host_w = HOST != 0;
assign present = id_ok && pl_ok && !off;
assign usable  = present && rs_done && rs_ok && !viol && !tfault;
assign at_goal = sq == S_IDLE && !busy && l_at;
assign is_off  = off;

localparam [2:0] T_WAIT = 0, T_CHK = 1, T_IDLE = 2, T_RECOV = 3, T_SEQ = 4, T_END = 5, T_FIX = 6;
reg  [2:0] cs      = T_WAIT;
reg  [3:0] ts      = 4'd0;
reg [31:0] tmr     = 32'd0;
reg        recov = 1'b0, fixed = 1'b0, chk_scl = 1'b0, chk_sda = 1'b0;
integer    i;

// the guard, twice: the whole command when it is taken, and each data byte again just before it goes out
wire g_cmd, g_byte;
de25_i2c_guard #(.N(N), .WL(WL), .MAXN(MAXN)) guard_cmd (.slave(c_sl), .rg(c_rg), .n(c_n), .ok(g_cmd));
de25_i2c_guard #(.N(N), .WL(WL), .MAXN(MAXN)) guard_byte(.slave(c_sl), .rg(c_rg + {3'd0, k}), .n(5'd1), .ok(g_byte));
// v3: the trim guard, for the sequencer's writes only; the host's own writes stay on the whitelist above
de25_i2c_tguard tguard(.slave(c_sl), .rg(c_rg + {3'd0, k}), .n(c_n), .d(int_d), .b35_v(b35_v), .b35(b35), .t_i(t_i), .t_r(t_r),
                       .live_v(live_v), .live(live), .rb_ok(rb_ok), .tmr_ok(ftmr == 32'd0), .win(tg_win), .step(tg_step), .ok(tg_ok));
wire h_ok = TRIM == 0 || pl_ok;   // v3: a failed plan latch turns the host's scratch writes off as well

task go(input [2:0] o, input [7:0] d, input m);
begin
	op <= o; op_d <= d; op_mack <= m; bn <= (o == OP_CLK9) ? 4'd8 : 4'd7; q <= 3'd0; qc <= qd;
	op_busy <= 1'b1; op_err <= 1'b0; op_ack <= 1'b0; wscl <= 1'b0;
end
endtask

task rel_scl;
begin
	scl_oe <= 1'b0; wscl <= 1'b1; stc <= STR_CY;
end
endtask

task finish;   // every transaction, refused or not, ends here and relocks
begin
	busy <= 1'b0; done <= 1'b1; ok <= ok_p; armed <= 1'b0; arm_t <= 1'b0; cs <= T_WAIT;
	if (id_run) begin
		id_run <= 1'b0; id_bad[id_i] <= !id_hit;
		if (id_i == 3'd6) begin id_done <= 1'b1; id_ok <= id_bad == 7'd0 && id_hit; end
		else id_i <= id_i + 3'd1;
	end
	else if (sq_run) begin sq_run <= 1'b0; n_int <= n_int + 16'd1; end
	else n_txn <= n_txn + 16'd1;
end
endtask

task take(input [6:0] sl, input [7:0] rg, input [3:0] n1, input [1:0] o, input slow);   // a transaction starts
begin
	busy <= 1'b1; done <= 1'b0; ok <= 1'b0; ok_p <= 1'b0; go_ign <= 1'b0; nb <= 5'd0; k <= 5'd0;
	s_naw <= 0; s_nptr <= 0; s_ndat <= 0; s_nar <= 0; s_str <= 0; s_mis <= 0; s_stuck <= 0;
	s_wl <= 0; s_lock <= 0; s_rec <= 0; s_id <= 0; s_vr <= 0; s_pl <= 0;
	c_sl <= sl; c_rg <= rg; c_n <= {1'b0, n1} + 5'd1; c_op <= o;
	c_slow <= slow; qd <= slow ? QS[8:0] - 9'd1 : QF[8:0] - 9'd1;
	for (i = 0; i < 16; i = i + 1) rbuf[i] <= 8'd0;
	cs <= T_CHK; ts <= 4'd0;
end
endtask

task sq_end(input good);   // the sequence ends; a restore's end is init's
begin
	t_done <= 1'b1; t_ok <= good; b35_v <= 1'b0; rb_ok <= 1'b0; sq <= S_IDLE; sq_wt <= 1'b0;
	if (!good) tfault <= 1'b1;
	if (sq_boot) begin rs_done <= 1'b1; rs_ok <= good; init_done <= 1'b1; sq_boot <= 1'b0; end
	else if (good) n_trim <= n_trim + 16'd1;
end
endtask

task sq_take(input [7:0] rg, input [3:0] n1, input [1:0] o, input [7:0] d);
begin
	sq_run <= 1'b1; sq_wt <= 1'b1; int_d <= d; take(ID_SL, rg, n1, o, 1'b1);
end
endtask

always @(posedge clk) begin
	if (rst) begin
		op_busy <= 0; op <= 0; op_d <= 0; op_mack <= 0; op_ack <= 0; op_err <= 0; bn <= 0; q <= 0; qd <= 0; qc <= 0;
		wscl <= 0; stc <= 0; scl_oe <= 0; sda_oe <= 0;
		cmd <= 0; armed <= 0; c_sl <= 0; c_rg <= 0; c_n <= 5'd1; c_op <= 0; c_slow <= 0; k <= 0; nb <= 0;
		busy <= 0; done <= 0; ok <= 0; ok_p <= 0; go_ign <= 0;
		s_naw <= 0; s_nptr <= 0; s_ndat <= 0; s_nar <= 0; s_str <= 0; s_mis <= 0; s_stuck <= 0;
		s_wl <= 0; s_lock <= 0; s_rec <= 0; n_txn <= 0; n_ref <= 0; n_dat <= 0; n_ptr <= 0;
		viol <= 0; s_id <= 0; s_vr <= 0; id_run <= 0; id_done <= 0; id_ok <= 0; id_i <= 0; id_bad <= 0; id_tmr <= ID_CY;
		cs <= T_WAIT; ts <= 0; tmr <= 0; recov <= 0; fixed <= 0; chk_scl <= 0; chk_sda <= 0;
		for (i = 0; i < 16; i = i + 1) begin wbuf[i] <= 8'd0; rbuf[i] <= 8'd0; end
		sq <= S_BOOT; sq_run <= 0; sq_wt <= 0; sq_rst <= 0; init_done <= 0; pi <= 0; pl_done <= 0; pl_ok <= 0;
		pl_nbad <= 0; pl_frg <= 0; pl_fval <= 0; b35_v <= 0; b35 <= 0; rb_ok <= 0; live_v <= 0; tfault <= 0; arm_t <= 0;
		l_i <= 0; l_r <= 0; l_d <= 0; t_i <= 0; t_r <= 0; trim <= {1'b0, NOM_I, 16'd0}; int_d <= 0; wi <= 0; ftmr <= 0;
		n_flip <= 0; n_trim <= 0; n_int <= 0; r_steps <= 0; t_done <= 0; t_ok <= 0; t_ign <= 0; r_key <= 0; r_state <= 0;
		r_win <= 0; r_step <= 0; f_35 <= 0; f_io <= 0; f_live <= 0; f_rb <= 0; f_35b <= 0; f_07 <= 0; rs_done <= 0;
		rs_ok <= 0; s_pl <= 0; m_lg <= 5'd24; lk_clr <= 0; sq_boot <= 0; off <= 0;
	end
	else begin
		// the host's stores: CMD and WDATA by byte, GO, UNLOCK; only CMD is taken while busy (it is latched at GO)
		if (wr && wword == 6'd40 && be[0] && wdata[0] && HOST == 0) off <= 1'b1;
		if (wr && wword == 6'd2 && host_w)
			for (i = 0; i < 4; i = i + 1) if (be[i]) cmd[8*i +: 8] <= wdata[8*i +: 8];
		if (wr && wword[5:2] == 4'd5 && !busy && host_w)
			for (i = 0; i < 4; i = i + 1) if (be[i]) wbuf[{wword[1:0], i[1:0]}] <= wdata[8*i +: 8];
		if (wr && wword == 6'd4 && !busy && be == 4'hF && host_w) begin armed <= wdata == KEY; arm_t <= TRIM != 0 && wdata == TKEY; end
		lk_clr <= 1'b0;
		if (ftmr != 0) ftmr <= ftmr - 32'd1;
		if (TRIM != 0) begin
			if (wr && wword == 6'd24 && host_w) for (i = 0; i < 4; i = i + 1) if (be[i]) trim[8*i +: 8] <= wdata[8*i +: 8];
			if (wr && wword == 6'd32 && be[0]) m_lg <= wdata[4:0] < 5'd10 ? 5'd10 : wdata[4:0] > 5'd28 ? 5'd28 : wdata[4:0];
			if (wr && wword == 6'd25 && be[1] && wdata[8]) lk_clr <= 1'b1;
			if (wr && wword == 6'd25 && be[0] && wdata[0] && host_w) begin   // GO_TRIM: refused here, or the sequence from S_T0
				if (busy || !init_done || sq != S_IDLE) t_ign <= 1'b1;
				else begin
					t_done <= 0; t_ok <= 0; t_ign <= 0; r_key <= 0; r_state <= 0; r_win <= 0; r_step <= 0;
					f_35 <= 0; f_io <= 0; f_live <= 0; f_rb <= 0; f_35b <= 0; f_07 <= 0; armed <= 1'b0; arm_t <= 1'b0;
					b35_v <= 1'b0; rb_ok <= 1'b0; live_v <= 1'b0;
					if (!arm_t || !id_ok || !pl_ok || viol || tfault || !rq_win) begin
						r_key <= !arm_t; r_state <= !id_ok || !pl_ok || viol || tfault; r_win <= !rq_win;
						viol <= 1'b1; t_done <= 1'b1; n_ref <= n_ref + 16'd1;
					end
					else begin t_i <= trim[30:16]; t_r <= trim[14:0]; sq_rst <= 1'b0; sq <= S_T0; sq_wt <= 1'b0; end
				end
			end
		end
		if (wr && wword == 6'd3 && be[0] && wdata[0] && host_w) begin
			if (busy || !id_done || (TRIM != 0 && (!init_done || sq != S_IDLE))) go_ign <= 1'b1;   // ours come first
			else take(cmd[6:0], cmd[15:8], cmd[19:16], cmd[25:24], cmd[28]);
		end
		else if (!id_done && !busy && !off) begin   // the identity latch: one-byte reads at 50 kHz, once after reset
			if (id_tmr != 0) id_tmr <= id_tmr - 1'd1;
			else begin id_run <= 1'b1; take(ID_SL, ID_RG[8 * id_i +: 8], 4'd0, C_RD, 1'b1); end
		end
		else if (TRIM != 0 && HOST == 0 && !busy && sq == S_IDLE && init_done && id_ok && pl_ok && !viol && !tfault &&
		         gl_ok && !l_at) begin   // the framework: a run of steps toward the goal
			sq_rst <= 1'b1; r_steps <= 8'd0; t_done <= 1'b0; t_ok <= 1'b0; f_live <= 1'b0; sq <= S_T0; sq_wt <= 1'b0;
		end
		else if (TRIM != 0 && !busy && sq != S_IDLE && !(sq_wt && sq_run)) begin
			if (!sq_wt) case (sq)   // issue this step's transaction, or decide without one
				S_BOOT: if (id_ok) begin pi <= 0; sq <= S_PL; end else begin init_done <= 1'b1; sq <= S_IDLE; end
				S_PL:   sq_take(pl_e[23:16], 4'd0, C_RD, 8'd0);
				S_T0:   sq_take(8'h35, 4'd0, C_RD, 8'd0);
				S_T1:   sq_take(b_act, 4'd5, C_RD, 8'd0);
				S_T2:
					if (!l_ok) begin f_live <= 1'b1; sq_end(1'b0); end
					else if (sq_rst && l_at) begin live_v <= 1'b1; sq_end(1'b1); end
					else if (sq_boot && r_steps == 8'd40) begin f_live <= 1'b1; sq_end(1'b0); end
					else if (sq_rst && (r_steps == 8'd40 || !gl_ok)) begin live_v <= 1'b1; sq_end(1'b1); end   // run again
					else if (sq_rst) begin   // one step toward the goal (nominal at load), at most one INTG count
						r_steps <= r_steps + 8'd1; live_v <= 1'b1; sq <= S_T3;
						if (gx > live + {15'd0, TDEN}) begin t_i <= l_i + 15'd1; t_r <= l_d == 15'd1 ? 15'd0 : l_r; end
						else if (live > gx + {15'd0, TDEN}) begin t_i <= l_i - 15'd1; t_r <= l_d == 15'd1 ? 15'd0 : l_r; end
						else begin t_i <= gl_i; t_r <= gl_r; end
					end
					else if (t_i == l_i && t_r == (l_d == 15'd1 ? 15'd0 : l_r)) begin live_v <= 1'b1; sq_end(1'b1); end   // there
					else begin live_v <= 1'b1; sq <= S_T3; end
				S_T3:
					if (!tg_win || !tg_step) begin
						if (!sq_rst) begin r_win <= !tg_win; r_step <= !tg_step; viol <= 1'b1; n_ref <= n_ref + 16'd1; end
						else f_live <= 1'b1;
						sq_end(1'b0);
					end
					else begin wi <= 3'd0; sq <= S_W; end
				S_W:    sq_take(b_ina + {5'd0, woff}, 4'd0, C_WR, tbyte(woff, t_i, t_r));
				S_RB:   sq_take(b_ina, 4'd5, C_RD, 8'd0);
				S_FW:   if (ftmr == 32'd0) sq <= S_FL;
				S_FL:   sq_take(8'h35, 4'd0, C_WR, {~b35, 7'd0});
				S_F35:  sq_take(8'h35, 4'd0, C_RD, 8'd0);
				S_F07:  sq_take(8'h07, 4'd0, C_RD, 8'd0);
				default: sq <= S_IDLE;
			endcase
			else begin   // its result
				sq_wt <= 1'b0;
				case (sq)
					S_PL: begin
						if (!ok || (rbuf[0] & pl_e[7:0]) != pl_e[15:8]) begin
							pl_nbad <= pl_nbad + 6'd1;
							if (pl_nbad == 0) begin pl_frg <= pl_e[23:16]; pl_fval <= ok ? rbuf[0] : 8'hFF; end
						end
						if (pi != PL_N - 1) pi <= pi + 6'd1;
						else begin
							pl_done <= 1'b1;
							if (pl_nbad == 0 && ok && (rbuf[0] & pl_e[7:0]) == pl_e[15:8]) begin
								pl_ok <= 1'b1; sq_rst <= 1'b1; sq_boot <= 1'b1; r_steps <= 0; sq <= S_T0;
							end
							else begin init_done <= 1'b1; sq <= S_IDLE; end
						end
					end
					S_T0:
						if (!ok || rbuf[0][6:0] != 7'd0) begin f_35 <= 1'b1; sq_end(1'b0); end
						else begin b35 <= rbuf[0][7]; b35_v <= 1'b1; sq <= S_T1; end
					S_T1:
						if (!ok || !rb_hi) begin f_io <= !ok; f_live <= ok; sq_end(1'b0); end
						else begin l_i <= rb_i; l_r <= rb_r; l_d <= rb_d; sq <= S_T2; end
					S_W:
						if (!ok) begin f_io <= 1'b1; sq_end(1'b0); end
						else if (wi == 3'd5) sq <= S_RB;
						else wi <= wi + 3'd1;
					S_RB:
						if (ok && rbuf[0] == tbyte(3'd0, t_i, t_r) && rbuf[1] == tbyte(3'd1, t_i, t_r) &&
						    rbuf[2] == tbyte(3'd2, t_i, t_r) && rbuf[3] == tbyte(3'd3, t_i, t_r) &&
						    rbuf[4] == tbyte(3'd4, t_i, t_r) && rbuf[5] == tbyte(3'd5, t_i, t_r)) begin rb_ok <= 1'b1; sq <= S_FW; end
						else begin f_rb <= ok; f_io <= !ok; sq_end(1'b0); end
					S_FL: begin
						ftmr <= FLIP_CY; rb_ok <= 1'b0; b35_v <= 1'b0;
						if (ok) begin n_flip <= n_flip + 16'd1; sq <= S_F35; end
						else begin f_io <= 1'b1; sq_end(1'b0); end
					end
					S_F35:
						if (!ok || rbuf[0] != {~b35, 7'd0}) begin f_35b <= 1'b1; sq_end(1'b0); end
						else begin b35 <= ~b35; l_i <= t_i; l_r <= t_r; l_d <= TDEN; sq <= S_F07; end
					S_F07:
						if (!ok || rbuf[0] != 8'h02) begin f_07 <= 1'b1; sq_end(1'b0); end
						else if (sq_rst) begin live_v <= 1'b0; sq <= S_T0; end
						else sq_end(1'b1);
					default: sq <= S_IDLE;
				endcase
			end
		end

		if (op_busy) begin
			if (wscl) begin
				if (scl_s) begin wscl <= 0; qc <= qd; end
				else if (stc == 0) begin s_str <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; wscl <= 0; end
				else stc <= stc - 1'd1;
			end
			else if (qc != 0) qc <= qc - 1'd1;
			else begin
				qc <= qd;
				q  <= q + 3'd1;
				case (op)
					OP_START: case (q)
						3'd0: begin sda_oe <= 0; rel_scl; end
						3'd1: if (!sda_s || !scl_s) begin s_mis <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; end
						      else sda_oe <= 1'b1;
						3'd2: scl_oe <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_RSTART: case (q)
						3'd0: sda_oe <= 1'b0;
						3'd1: rel_scl;
						3'd2: sda_oe <= 1'b1;
						3'd3: scl_oe <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_TX, OP_RX: case (q)
						3'd0: sda_oe <= bn == 4'd8 ? (op == OP_RX && op_mack) : (op == OP_TX && !op_d[bn[2:0]]);
						3'd1: rel_scl;
						3'd2: if (bn == 4'd8) begin if (op == OP_TX) op_ack <= !sda_s; end
						      else if (op == OP_RX) op_d <= {op_d[6:0], sda_s};
						      else if (op_d[bn[2:0]] && !sda_s) begin
							      s_mis <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; sda_oe <= 1'b0;
						      end
						default: begin
							scl_oe <= 1'b1; q <= 3'd0;
							if (bn == 4'd8) op_busy <= 1'b0;
							else if (bn == 4'd0) bn <= 4'd8;
							else bn <= bn - 4'd1;
						end
					endcase
					OP_STOP: case (q)
						3'd0: sda_oe <= 1'b1;
						3'd1: rel_scl;
						3'd2: sda_oe <= 1'b0;
						3'd7: op_busy <= 1'b0;
						default: ;
					endcase
					default: case (q)   // OP_CLK9: nine clocks with SDA released, ending with SCL low
						3'd0: begin sda_oe <= 1'b0; scl_oe <= 1'b1; end
						3'd1: rel_scl;
						3'd2: ;
						default: begin
							scl_oe <= 1'b1; q <= 3'd1;
							if (bn == 4'd0) op_busy <= 1'b0; else bn <= bn - 4'd1;
						end
					endcase
				endcase
			end
		end
		else if (op_err) begin   // a stretch timeout or a line not where this master left it: abandon, release
			op_err <= 1'b0; scl_oe <= 1'b0; sda_oe <= 1'b0; ok_p <= 1'b0; cs <= T_END; ts <= 4'd0;
		end
		else case (cs)
			T_CHK: begin
				recov <= 1'b0; fixed <= 1'b0; chk_scl <= 1'b0; chk_sda <= 1'b0;
				if (c_op == C_WR && (sq_run ? !tg_ok || !id_ok || !pl_ok || viol
				                            : !g_cmd || !armed || !id_ok || viol || !h_ok)) begin   // refused: nothing reaches the bus
					s_wl <= sq_run ? !tg_ok : !g_cmd; s_lock <= !sq_run && !armed; s_id <= !id_ok; s_vr <= viol;
					s_pl <= !h_ok; viol <= 1'b1; n_ref <= n_ref + 16'd1; finish;
				end
				else if (c_op == C_REC) begin recov <= 1'b1; s_rec <= 1'b1; go(OP_CLK9, 8'd0, 1'b0); ts <= 4'd0; cs <= T_RECOV; end
				else begin tmr <= IDLE_CY; cs <= T_IDLE; end
			end
			T_IDLE:
				if (tmr != 0) begin
					tmr <= tmr - 1'd1;
					if (!scl_s) chk_scl <= 1'b1;
					if (!sda_s) chk_sda <= 1'b1;
				end
				else if (chk_scl || (chk_sda && recov)) begin s_stuck <= 1'b1; finish; end
				else if (chk_sda) begin recov <= 1'b1; s_rec <= 1'b1; go(OP_CLK9, 8'd0, 1'b0); ts <= 4'd0; cs <= T_RECOV; end
				else if (c_op == C_REC) begin ok_p <= 1'b1; ts <= 4'd0; cs <= T_END; end
				else begin ts <= 4'd0; cs <= T_SEQ; end
			T_RECOV:
				if (ts == 0) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd1; end
				else begin chk_scl <= 0; chk_sda <= 0; tmr <= IDLE_CY; cs <= T_IDLE; end
			T_SEQ: case (ts)
				4'd0: begin go(OP_START, 8'd0, 1'b0); ts <= 4'd1; end
				4'd1: begin go(OP_TX, {c_sl, 1'b0}, 1'b0); ts <= 4'd2; end
				4'd2: if (!op_ack) begin s_naw <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin go(OP_TX, c_rg, 1'b0); n_ptr <= n_ptr + 16'd1; ts <= 4'd3; end
				4'd3: if (!op_ack) begin s_nptr <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else if (c_op == C_WR) ts <= 4'd4;
				      else if (c_op == C_RD) begin go(OP_RSTART, 8'd0, 1'b0); ts <= 4'd6; end
				      else begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
				4'd4: if ((sq_run ? !tg_ok || !pl_ok : !g_byte || !armed || !h_ok) || !id_ok || viol || c_op != C_WR || k >= MAXN) begin
					      s_wl <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15;
				      end
				      else begin go(OP_TX, sq_run ? int_d : wbuf[k[3:0]], 1'b0); n_dat <= n_dat + 16'd1; ts <= 4'd5; end
				4'd5: if (!op_ack) begin s_ndat <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin
					      nb <= k + 5'd1;
					      if (k + 5'd1 == c_n || k + 5'd1 >= MAXN) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
					      else begin k <= k + 5'd1; ts <= 4'd4; end
				      end
				4'd6: begin go(OP_TX, {c_sl, 1'b1}, 1'b0); ts <= 4'd7; end
				4'd7: if (!op_ack) begin s_nar <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin go(OP_RX, 8'd0, c_n != 5'd1); k <= 5'd0; ts <= 4'd8; end
				4'd8: begin
					rbuf[k[3:0]] <= op_d; nb <= k + 5'd1;
					if (k + 5'd1 == c_n) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
					else begin k <= k + 5'd1; go(OP_RX, 8'd0, k + 5'd2 != c_n); end
				end
				4'd14: begin ok_p <= 1'b1; ts <= 4'd0; cs <= T_END; end
				default: begin ok_p <= 1'b0; ts <= 4'd0; cs <= T_END; end
			endcase
			T_END:   // lines released; one recovery if a slave still holds SDA
				if (ts == 0) begin scl_oe <= 0; sda_oe <= 0; tmr <= {21'd0, qd, 2'd0} + 32'd4; ts <= 4'd1; end
				else if (tmr != 0) tmr <= tmr - 1'd1;
				else if (!fixed && scl_s && !sda_s) begin
					fixed <= 1'b1; s_rec <= 1'b1; ok_p <= 1'b0; go(OP_CLK9, 8'd0, 1'b0); cs <= T_FIX;
				end
				else finish;
			T_FIX: begin go(OP_STOP, 8'd0, 1'b0); cs <= T_END; ts <= 4'd0; end
			default: ;   // T_WAIT
		endcase
	end
end

// v3: the trim status, the counter and the lock bits
wire [31:0] tstat = {r_steps, 2'd0, f_07, f_35b, f_rb, f_live, f_io, f_35, t_ign, r_state, r_step, r_win, r_key, tfault, live_v, b35,
                     2'd0, rs_ok, rs_done, init_done, t_ok, t_done, sq != S_IDLE};
wire [15:0] m_seq;
wire [31:0] m_n, m_diff, m_ppb;
wire  [4:0] m_lgm;
wire        m_valid, m_alive;
wire  [2:0] lk_s;
reg   [2:0] lk_seen = 3'd0, lk_lost = 3'd0;
generate if (TRIM != 0) begin : g_v3
	de25_fcount fcount(.clk(clk), .rst(rst), .ref_clk(ref_clk), .lg(m_lg), .hold(ref_hold), .seq(m_seq), .n_clk(m_n),
	                   .diff(m_diff), .ppb(m_ppb), .lg_m(m_lgm), .valid(m_valid), .alive(m_alive));
	lw_sync #(.W(3)) lk_sync(.clk(clk), .d(locks), .q(lk_s));
	always @(posedge clk) begin   // lost: low after it was seen high, until cleared (TGO bit 8) or reset
		if (rst) begin lk_seen <= 3'd0; lk_lost <= 3'd0; end
		else begin
			lk_seen <= lk_seen | lk_s;
			lk_lost <= lk_clr ? 3'd0 : lk_lost | (lk_seen & ~lk_s);
		end
	end
end
else begin : g_v2
	assign m_seq = 16'd0; assign m_n = 32'd0; assign m_diff = 32'd0; assign m_ppb = 32'd0; assign m_lgm = 5'd0;
	assign m_valid = 1'b0; assign m_alive = 1'b0; assign lk_s = 3'd0;
end
endgenerate

// the window (probe/i2c/README.md, v2): 0 MAGIC, 1 INFO, 2 CMD, 3 GO, 4 UNLOCK, 5 STATUS, ... 16-19 RDATA, 20-23 WDATA
wire [N*24+95:0] wlp = {96'd0, WL};   // the whitelist's first four ranges, readable at words 12-15
wire [31:0] status = {3'd0, s_pl, s_vr, s_id, c_op, viol, id_ok, id_done, nb, go_ign, c_slow, armed, s_rec, s_lock, s_wl, s_stuck, s_mis, s_str,
                      s_nar, s_ndat, s_nptr, s_naw, ok, done, busy};
always @(*) begin
	rdata = 32'd0;
	case (rword)
		6'd0:  rdata = MAGIC;
		6'd1:  rdata = {VER, N[7:0], 16'd0};
		6'd2:  rdata = cmd;
		6'd4:  rdata = {30'd0, arm_t, armed};
		6'd5:  rdata = status;
		6'd6:  rdata = {n_ref, n_txn};
		6'd7:  rdata = {n_ptr, n_dat};
		6'd8:  rdata = CLK_HZ / (4 * QF);
		6'd9:  rdata = CLK_HZ / (4 * QS);
		6'd10: rdata = {13'd0, cs, 4'd0, ts, 4'd0, sda_oe, scl_oe, sda_s, scl_s};
		6'd11: rdata = {id_done, id_ok, id_run, 6'd0, ID_SL, 1'b0, id_bad, 5'd0, id_i};
		6'd16, 6'd17, 6'd18, 6'd19:
		       rdata = {rbuf[{rword[1:0], 2'd3}], rbuf[{rword[1:0], 2'd2}], rbuf[{rword[1:0], 2'd1}], rbuf[{rword[1:0], 2'd0}]};
		6'd20, 6'd21, 6'd22, 6'd23:
		       rdata = {wbuf[{rword[1:0], 2'd3}], wbuf[{rword[1:0], 2'd2}], wbuf[{rword[1:0], 2'd1}], wbuf[{rword[1:0], 2'd0}]};
		default:
			if (rword[5:2] == 4'd3 && {28'd0, rword[1:0]} < N) rdata = {8'd0, wlp[24 * rword[1:0] +: 24]};
			else if (TRIM != 0) case (rword)
				6'd24: rdata = trim;
				6'd26: rdata = tstat;
				6'd27: rdata = {pl_done, pl_ok, 8'd0, pl_nbad, pl_fval, pl_frg};
				6'd28: rdata = {1'b0, l_i, l_d == 15'd1, l_r};
				6'd29: rdata = {1'b0, t_i, 1'b0, t_r};
				6'd30: rdata = {n_trim, n_flip};
				6'd31: rdata = {n_int, 1'b0, l_d};
				6'd32: rdata = {27'd0, m_lg};
				6'd33: rdata = {9'd0, m_valid, m_alive, m_lgm, m_seq};
				6'd34: rdata = m_n;
				6'd35: rdata = 32'd1 << m_lgm;
				6'd36: rdata = m_diff;
				6'd37: rdata = m_ppb;
				6'd38: rdata = {21'd0, lk_seen, 1'b0, lk_lost, 1'b0, lk_s};
				6'd39: rdata = {1'b0, gl_i, HOST == 0 && goal_v && !off, gl_r};
				6'd40: rdata = {26'd0, at_goal, gl_ok, usable, present, 1'b0, off};
				default: ;
			endcase
	endcase
end


endmodule

`default_nettype wire
