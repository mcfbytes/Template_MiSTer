// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_genlock.sv -- vsync_adjust=2 at a fixed pixel clock, by the blanking lines' front porch (docs/DE25-GENLOCK.md)
//
//  Copyright 2026 Ruben Aparicio (@raparici): the method, from BigMig-DE25Nano (e0aa069), bm25_raster.v, rules 5 and 9:
//  the nearest constant htotal, the remainder as d = q x lines + s over the vertical-blank lines alone, +-1 pixel a
//  line for the phase, one buffer only while locked, and following ascal's sweep from its DE and a running counter.
//  The rest was written for this framework: any mode, the phase measured on o_lltune, the acquisition without extra lines.
//
//  This program is free software: you can redistribute it and/or modify it under the terms of
//  the GNU General Public License as published by the Free Software Foundation, either version 3
//  of the License, or (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with this program.
//  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`default_nettype none

module de25_genlock #(
	parameter [6:0]  STEP_DEF = 7'd44,    // the acquisition's largest trim, pixels a blanking line
	parameter [11:0] NB_MIN   = 12'd8,    // fewer blanking lines than this: refused
	parameter [11:0] FP_MIN   = 12'd8     // the shortest front porch ever made
)
(
	input  wire         clk,          // pll_pix's outclk0 = ascal's o_clk
	input  wire         rst,
	input  wire         en,           // asynchronous level: the loop runs
	input  wire   [6:0] step,         // asynchronous, quasi-static: 0 = STEP_DEF
	input  wire         vrr,          // asynchronous, quasi-static, as the eight timing words
	input  wire  [95:0] mode,         // {VBP, VS, VFP, HEIGHT, HBP, HS, HFP, WIDTH}

	input  wire         i_clk,        // ascal's input clock and its o_lltune
	input  wire  [15:0] lltune,
	input  wire         o_vs,         // ascal's outputs, on clk
	input  wire         o_de,

	output reg   [11:0] htotal  = 12'd2204,
	output reg   [11:0] hsstart = 12'd2008,
	output reg   [11:0] hsend   = 12'd2056,
	output reg          lock_lwx = 1'b0,   // one buffer is safe

	input  wire         lclk,         // clk_lw: the status words
	output wire [118:0] stat
);

localparam [3:0] W_NONE = 4'd0, W_VRR = 4'd1, W_MODE = 4'd2, W_PORCH = 4'd3, W_RATE = 4'd4;
localparam [2:0] S_OFF = 3'd0, S_MEAS = 3'd1, S_REF = 3'd2, S_ACQ = 3'd3, S_HOLD = 3'd4;

// ---- the input's image window delayed by four lines, on i_clk (de25_vadj's, pll_hdmi_adj's Delay)
wire        i_vss = lltune[0], i_de = lltune[1], i_ce = lltune[5];
reg         i_de2 = 1'b0, i_vss2 = 1'b0;
(* preserve *) reg i_vssd_lwx = 1'b0;
reg  [11:0] i_linecpt = 12'd0, i_line = 12'd0;
reg  [13:0] i_delay = 14'd0;
always @(posedge i_clk) if (i_ce) begin
	i_de2 <= i_de;
	if (i_de && !i_de2) begin i_linecpt <= 12'd0; if (i_vss) i_line <= i_linecpt; end
	else i_linecpt <= i_linecpt + 1'd1;
	i_vss2 <= i_vss;
	if (i_vss != i_vss2) i_delay <= 14'd0;
	else if (i_delay == {i_line, 2'b00}) i_vssd_lwx <= i_vss;
	else i_delay <= i_delay + 1'd1;
end

// ---- the crossings; a mode is taken after 16 equal samples
wire         en_s, iv_s;
wire [103:0] raw_s;
lw_sync              en_sync (.clk(clk), .d(en), .q(en_s));
lw_sync              iv_sync (.clk(clk), .d(i_vssd_lwx), .q(iv_s));
lw_sync #(.W(104))   raw_sync(.clk(clk), .d({step, vrr, mode}), .q(raw_s));

reg  [103:0] raw_q = 104'd0;
reg    [3:0] raw_n = 4'd0;
reg          raw_ok = 1'b0;           // raw_q is the mode in force
reg    [2:0] geo_n = 3'd0;            // the sums' pipeline
wire         geo_ok = geo_n == 3'd7;
wire  [11:0] m_w = raw_q[11:0], m_hfp = raw_q[23:12], m_hs = raw_q[35:24], m_hbp = raw_q[47:36];
wire  [11:0] m_h = raw_q[59:48], m_vfp = raw_q[71:60], m_vs = raw_q[83:72], m_vbp = raw_q[95:84];
wire         m_vrr = raw_q[96];
wire   [6:0] m_step = raw_q[103:97];
reg   [12:0] g_ha = 13'd0, g_nba = 13'd0;
reg   [13:0] g_ht = 14'd2204, g_vt = 14'd1125, g_nb = 14'd45;
reg   [12:0] g_hb = 13'd196;          // HS + HBP
reg   [19:0] g_lim = 20'd0;           // the acquisition's most pixels a frame
reg    [6:0] g_k = 7'd0;
reg    [3:0] g_why = W_NONE;
wire  [11:0] ht = g_ht[11:0], vt = g_vt[11:0], nb = g_nb[11:0], hb = g_hb[11:0];
always @(posedge clk) begin
	raw_q <= raw_s;
	if (rst || raw_q != raw_s) begin raw_n <= 4'd0; raw_ok <= 1'b0; end
	else if (raw_n != 4'd15) raw_n <= raw_n + 1'd1;
	else raw_ok <= 1'b1;
	if (!raw_ok) begin geo_n <= 3'd0; g_lim <= 20'd0; g_k <= m_step == 7'd0 ? STEP_DEF : m_step; end
	else begin
		if (geo_n < 3'd4) geo_n <= geo_n + 1'd1;
		else if (g_k != 7'd0) begin g_k <= g_k - 1'd1; g_lim <= g_lim + {8'd0, nb}; end
		else geo_n <= 3'd7;
	end
	g_ha  <= {1'b0, m_w} + m_hfp;
	g_hb  <= {1'b0, m_hs} + m_hbp;
	g_nba <= {1'b0, m_vfp} + m_vs;
	g_nb  <= {1'b0, g_nba} + {2'b00, m_vbp};
	g_ht  <= {1'b0, g_ha} + g_hb;
	g_vt  <= g_nb + {2'b00, m_h};
	g_why <= m_vrr ? W_VRR
	       : (g_ht[13:12] != 0 || g_vt[13:12] != 0 || g_nb[13:12] != 0 || nb < NB_MIN || m_w < 12'd256 || m_h < 12'd64) ? W_MODE
	       : m_hfp < FP_MIN + 1'd1 ? W_PORCH : W_NONE;
end

// ---- the output's image window: its period, its two edges' ages (23 bits: 56 ms at 148.5 MHz)
wire        ov = lltune[4];
reg         ov_q = 1'b0, ofr_ok = 1'b0;
reg  [22:0] ocr = 23'd0, ocf = 23'd0, ofr = 23'd0, osz = 23'd0;
always @(posedge clk) begin
	ov_q <= ov;
	if (ov && !ov_q) begin ofr <= ocr; ofr_ok <= !(&ocr); ocr <= 23'd1; end
	else if (!(&ocr)) ocr <= ocr + 1'd1;
	else ofr_ok <= 1'b0;
	if (!ov && ov_q) begin osz <= ocr; ocf <= 23'd1; end
	else if (!(&ocf)) ocf <= ocf + 1'd1;
	if (rst) begin ofr_ok <= 1'b0; ocr <= 23'h7FFFFF; ocf <= 23'h7FFFFF; end
end

// ---- the input: the period of two frames (an interlaced pair), the phase once a pair at the edge that is aligned
reg         iv_q = 1'b0, itog = 1'b0, p_new = 1'b0, i_lost = 1'b0, armf = 1'b0, start = 1'b1, ev = 1'b0;
reg  [23:0] icnt = 24'd0, p2 = 24'd0, tlim = 24'hFFFFFF;
reg  [22:0] ic1 = 23'd0, isz = 23'd0, cap = 23'd0, cap_o = 23'd0;
reg         cap_ok = 1'b0;
wire        ir = iv_s && !iv_q, ifl = !iv_s && iv_q;
always @(posedge clk) begin
	iv_q <= iv_s;
	ev <= 1'b0;
	i_lost <= icnt >= tlim;
	if (ir) begin itog <= !itog; ic1 <= 23'd1; end
	else if (!(&ic1)) ic1 <= ic1 + 1'd1;
	if (ifl) isz <= ic1;
	if (ir && !itog) begin
		p2 <= icnt; icnt <= 24'd1;
		start <= osz >= isz;          // the output image is the longer: align the starts, else the ends
		if (osz >= isz) begin ev <= 1'b1; cap <= ocr; end
		else armf <= 1'b1;
	end
	else if (!(&icnt)) icnt <= icnt + 1'd1;
	if (ifl && armf) begin armf <= 1'b0; ev <= 1'b1; cap <= ocf; end
	if ((ir && !itog) || (ifl && armf)) begin cap_o <= ofr; cap_ok <= ofr_ok; end
	if (rst) begin itog <= 1'b0; armf <= 1'b0; ev <= 1'b0; icnt <= 24'hFFFFFF; end
end

// ---- once a pair: the phase error, the rate, the state, the next frames' pattern
reg   [2:0] st = S_OFF;
reg   [3:0] why = W_NONE;
reg   [4:0] sq = 5'd0;                // the sequencer: 0 idle, 1-6 evaluate, 8-12 select, 16-18 normalise
reg         use_h = 1'b0;             // the matched raster is wanted
reg  [11:0] h = 12'd2204;
reg  [23:0] p2n = 24'd0, p2l = 24'd0; // 2 x vt x h; the last pair's period
reg  signed [23:0] e_a = 24'sd0, e = 24'sd0, r2 = 24'sd0, dp = 24'sd0, co = 24'sd0;
reg  [23:0] ae = 24'd0, ar = 24'd0, ad = 24'd0;
reg         e_wrap = 1'b0, f_big = 1'b0, f_near = 1'b0, f_out = 1'b0, f_jump = 1'b0, f_stab = 1'b0, f_ov = 1'b0, f_un = 1'b0, f_long = 1'b0;
reg   [1:0] nstab = 2'd0, good = 2'd0;
reg         sel = 1'b0;               // the normaliser runs for a selection: r alone
reg   [4:0] dk = 5'd0;
reg  [23:0] dsh = 24'd0;
reg  [12:0] drem = 13'd0;
reg  [23:0] dq = 24'd0;
wire [13:0] drn = {drem, dsh[23]};
wire [12:0] vt2 = {vt, 1'b0};
wire        dge = drn >= {1'b0, vt2};
wire [13:0] drs = drn - {1'b0, vt2};
reg  signed [13:0] rs = 14'sd0;       // the remainder after rounding, -vt .. vt
reg  signed [21:0] nz = 22'sd0;
reg  signed  [9:0] nq = 10'sd0;
wire signed [21:0] nbs = {10'd0, nb};
wire signed [23:0] lim = st == S_HOLD ? {12'd0, nb} : {4'd0, g_lim};
reg  signed [13:0] fp = 14'sd0;       // the visible lines' front porch at h
reg  signed [13:0] qmin = 14'sd0;
reg         short_fp = 1'b0;          // less than half the step to take from the porch: a late output goes the long way
reg  signed  [9:0] pq = 10'sd0, sq_q = 10'sd0;   // the pattern to load; the selection's own, for a loop that stopped
reg  [11:0] ps = 12'd0, sq_s = 12'd0;
reg   [7:0] n_lock = 8'd0, n_loss = 8'd0;
wire [24:0] p2x = {1'b0, p2l} + {4'd0, p2l[23:3]};   // the input is lost an eighth past its period
wire        nclamp = $signed({{4{nq[9]}}, nq}) < qmin;

always @(posedge clk) begin
	short_fp <= qmin > -$signed({8'd0, m_step == 7'd0 ? STEP_DEF[6:1] : m_step[6:1]});
	case (sq)
		5'd0: if (ev && cap_ok) begin e_a <= $signed({1'b0, cap}) - $signed({1'b0, cap_o}); e_wrap <= {cap, 1'b0} > {1'b0, cap_o}; sq <= 5'd1; end
		5'd1: begin e <= e_wrap ? e_a : $signed({1'b0, cap}); r2 <= $signed(p2 - p2n); dp <= $signed(p2 - p2l); p2l <= p2; sq <= 5'd2; end
		5'd2: begin
			ae <= e[23] ? -e : e; ar <= r2[23] ? -r2 : r2; ad <= dp[23] ? -dp : dp;
			co <= e >>> 2; sq <= 5'd3;
		end
		5'd3: begin
			f_big  <= ae > {12'd0, h};                        // over one output line: not locked
			f_near <= ae <= {13'd0, h[11:1]};
			f_out  <= ar > {12'd0, vt} + {14'd0, vt[11:2]};   // another htotal is nearer, with a quarter's hysteresis
			f_jump <= ad > {13'd0, vt[11:1]};
			f_stab <= ad <= {15'd0, vt[11:3]} && !(&p2);
			f_long <= st == S_ACQ && e[23] && ae > {6'd0, nb, 6'd0} && short_fp;   // the porch is too short to go down
			f_ov   <= co > lim; f_un <= co < -lim;
			sq <= 5'd4;
		end
		5'd4: begin
			sq <= 5'd0;
			if (!f_stab) nstab <= 2'd0; else if (nstab != 2'd3) nstab <= nstab + 1'd1;
			case (st)
				S_MEAS: begin tlim <= 24'hFFFFFE; if (f_stab && nstab >= 2'd2) sq <= 5'd8; end
				S_REF:  if (geo_ok && g_why == W_NONE && f_jump) st <= S_MEAS;
				S_ACQ, S_HOLD:
					if (f_jump || f_out) begin st <= S_MEAS; nstab <= 2'd0; pq <= sq_q; ps <= sq_s; end
					else begin
						sel <= 1'b0; sq <= 5'd16;
						co <= f_ov || f_long ? lim : f_un ? -lim : co;
						if (f_big) begin st <= S_ACQ; good <= 2'd0; end
						else if (f_near) begin st <= S_HOLD; if (good != 2'd3) good <= good + 1'd1; end
						else if (good != 2'd3) good <= 2'd0;
					end
				default: ;
			endcase
		end
		// P2 / (2 vt), restoring, 24 steps; then the nearest h
		5'd8:  begin dsh <= p2; drem <= 13'd0; dq <= 24'd0; dk <= 5'd23; sq <= 5'd9; end
		5'd9:  begin
			drem <= dge ? drs[12:0] : drn[12:0]; dq <= {dq[22:0], dge}; dsh <= {dsh[22:0], 1'b0};
			dk <= dk - 1'd1; if (dk == 5'd0) sq <= 5'd10;
		end
		5'd10: begin
			if (drem >= {1'b0, vt}) begin rs <= $signed({1'b0, drem}) - $signed({1'b0, vt2}); dq <= dq + 1'd1; end
			else rs <= $signed({1'b0, drem});
			sq <= 5'd11;
		end
		5'd11: begin
			p2n <= p2l - {{10{rs[13]}}, rs}; r2 <= {{10{rs[13]}}, rs}; co <= 24'sd0;
			fp <= $signed({2'b00, dq[11:0]}) - $signed({2'b00, m_w}) - $signed({2'b00, hb});
			sq <= 5'd12;
		end
		5'd12: begin
			qmin <= $signed({2'b00, FP_MIN}) - fp; sel <= 1'b1;
			if (dq > {12'd0, ht} + {14'd0, ht[11:2]} || dq > 24'd3840) begin st <= S_REF; why <= W_RATE; use_h <= 1'b0; sq <= 5'd0; end
			else if (dq < {13'd0, ht[11:1]} || fp < $signed({2'b00, FP_MIN})) begin
				st <= S_REF; why <= dq < {12'd0, ht} - {15'd0, ht[11:3]} ? W_RATE : W_PORCH; use_h <= 1'b0; sq <= 5'd0;
			end
			else sq <= 5'd16;
		end
		// d = r2 / 2 + the correction = nq x nb + nz
		5'd16: begin nz <= 22'(r2 >>> 1) + 22'(co); nq <= 10'sd0; sq <= 5'd17; end
		5'd17:
			if (nz < 0) begin nz <= nz + nbs; nq <= nq - 10'sd1; end
			else if (nz >= nbs) begin nz <= nz - nbs; nq <= nq + 10'sd1; end
			else sq <= 5'd18;
		5'd18: begin
			sq <= 5'd0;
			if (sel && nclamp) begin st <= S_REF; why <= W_PORCH; use_h <= 1'b0; end
			else begin
				pq <= nclamp ? qmin[9:0] : nq; ps <= nclamp ? 12'd0 : nz[11:0];
				if (sel) begin
					h <= dq[11:0]; use_h <= 1'b1; st <= S_ACQ; why <= W_NONE; good <= 2'd0; sq_q <= nq; sq_s <= nz[11:0];
					tlim <= p2x[24] ? 24'hFFFFFE : p2x[23:0];
				end
			end
		end
		default: sq <= 5'd0;
	endcase
	if (st == S_OFF) begin
		st <= S_MEAS; nstab <= 2'd0; good <= 2'd0; sq <= 5'd0; tlim <= 24'hFFFFFE; why <= W_NONE; use_h <= 1'b0;
		if (g_why != W_NONE) begin st <= S_REF; why <= g_why; end
	end
	if ((i_lost || !ofr_ok) && (st == S_ACQ || st == S_HOLD)) begin   // the core stopped
		st <= S_MEAS; nstab <= 2'd0; sq <= 5'd0; pq <= sq_q; ps <= sq_s;
	end
	if (rst || !en_s || !geo_ok) begin st <= S_OFF; sq <= 5'd0; use_h <= 1'b0; why <= W_NONE; good <= 2'd0; end
	lock_lwx <= !rst && en_s && geo_ok && st == S_HOLD && good == 2'd3;
	if (rst) begin n_lock <= 8'd0; n_loss <= 8'd0; end
	else begin
		if (!lock_lwx && en_s && geo_ok && st == S_HOLD && good == 2'd3) n_lock <= n_lock + 1'd1;
		if (lock_lwx && en_s && geo_ok && st != S_HOLD) n_loss <= n_loss + 1'd1;
	end
end

// ---- ascal's sweep, from its DE and counted on through the blanking; a line's length is set 32 pixels into it
reg         de_q = 1'b0, vs_q = 1'b0, first = 1'b0, geo_q = 1'b0;
reg  [11:0] hc = 12'd0, y = 12'd0, cur_h = 12'd2204, cur_s = 12'd0, k = 12'd0;
reg  signed [9:0] cur_q = 10'sd0;
reg  [22:0] idle = 23'd0;             // no half-height line for this long: load at once
reg         vb = 1'b0, half = 1'b0;
reg  signed [9:0] t = 10'sd0;
reg  [11:0] ln = 12'd2204;
wire        de_r = o_de && !de_q;
always @(posedge clk) begin
	de_q <= o_de; vs_q <= o_vs; geo_q <= geo_ok;
	if (o_vs && !vs_q) first <= 1'b1;
	if (de_r) begin hc <= 12'd0; y <= first ? 12'd0 : y + 1'd1; first <= 1'b0; end
	else if (hc >= htotal - 1'd1) begin hc <= 12'd0; y <= y + 1'd1; end
	else hc <= hc + 1'd1;
	vb <= y >= m_h; k <= y - m_h; half <= y == {1'b0, m_h[11:1]};
	if (hc == 12'd28 && half) begin
		cur_h <= use_h ? h : ht; cur_q <= use_h ? pq : 10'sd0; cur_s <= use_h ? ps : 12'd0; idle <= 23'd0;
	end
	else if (!(&idle)) idle <= idle + 1'd1;
	else if (!use_h) begin cur_h <= ht; cur_q <= 10'sd0; cur_s <= 12'd0; end
	if (hc == 12'd30) t <= vb ? cur_q + $signed({9'd0, k < cur_s}) : 10'sd0;
	if (hc == 12'd31) ln <= cur_h + {{2{t[9]}}, t};
	if (geo_ok && !geo_q) begin cur_h <= ht; cur_q <= 10'sd0; cur_s <= 12'd0; end   // a new mode: at once, as without this block
	if (hc == 12'd32 || (geo_ok && !geo_q) || &idle) begin
		htotal  <= hc == 12'd32 && geo_q ? ln : cur_h;
		hsstart <= (hc == 12'd32 && geo_q ? ln : cur_h) - hb;
		hsend   <= (hc == 12'd32 && geo_q ? ln : cur_h) - m_hbp;
	end
end

// ---- the status, as one word into lclk
wire         x_busy, x_v;
wire [118:0] x_d = {n_loss, n_lock, e, p2l, nb, cur_h, cur_s, cur_q, start, lock_lwx, why, st};
lw_xfer #(.W(119)) st_xfer(.s_clk(clk), .s_go(!x_busy), .s_d(x_d), .s_busy(x_busy), .d_clk(lclk), .d_q(stat), .d_v(x_v));

endmodule

`default_nettype wire
