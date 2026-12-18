// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_vadj.sv -- vsync_adjust=2 on route A: sys/pll_hdmi_adj.vhd's loop, steering V16 through the Si5332
//
//  pll_hdmi_adj's measurement and search, cycle for cycle on clk; the output is ID1's X = INTG x 32767 + RES
//  (V16 = VCO / X: the DE10's sign turned round), carried out by de25_i2c_host (docs/DE25-VIDEO-INTERFACE.md).
//============================================================================

`default_nettype none
`include "de25_si5332.vh"

module de25_vadj #(
	parameter [29:0] X_NOM = 30'(`DE25_SI_INOM * `DE25_SI_DEN),                       // 209708800: V16 at 50 MHz
	parameter [29:0] X_LO  = 30'(`DE25_SI_IMIN * `DE25_SI_DEN),                       // 209282829: the guard's window
	parameter [29:0] X_HI  = 30'(`DE25_SI_IMAX * `DE25_SI_DEN + (`DE25_SI_DEN - 1))   // 210134770: INTG 6412, RES 32766
)
(
	input  wire        clk,          // clk_lw (BF23): measures both frame periods
	input  wire        rst,
	input  wire        ena,          // the loop runs; low puts the goal back at X_NOM at once
	input  wire        i_clk,        // ascal's input clock
	input  wire [15:0] lltune,       // ascal's o_lltune
	output reg         locked = 1'b0,
	output wire [14:0] goal_i,
	output wire [14:0] goal_r,
	output wire [31:0] w_stat,
	output wire [31:0] w_osize,
	output wire [31:0] w_udiff,
	output wire [31:0] w_offset,
	output wire [31:0] w_x
);

// the input's vsync delayed by four lines, in i_clk's domain (pll_hdmi_adj's Delay)
wire        i_vss = lltune[0], i_de = lltune[1], i_ce = lltune[5];
reg         i_de2 = 1'b0, i_vss2 = 1'b0, i_vss_delay = 1'b0;
reg  [11:0] i_linecpt = 12'd0, i_line = 12'd0;
reg  [13:0] i_delay = 14'd0;
always @(posedge i_clk) if (i_ce) begin
	i_de2 <= i_de;
	if (i_de && !i_de2) begin i_linecpt <= 12'd0; if (i_vss) i_line <= i_linecpt; end
	else i_linecpt <= i_linecpt + 1'd1;
	i_vss2 <= i_vss;
	if (i_vss != i_vss2) i_delay <= 14'd0;
	else if (i_delay == {i_line, 2'b00}) i_vss_delay <= i_vss;
	else i_delay <= i_delay + 1'd1;
end

wire ivss_s, ovss_s;
lw_sync ivs_sync(.clk(clk), .d(i_vss_delay), .q(ivss_s));
lw_sync ovs_sync(.clk(clk), .d(lltune[4]), .q(ovss_s));

// pll_hdmi_adj's Sampler
reg         ivss2 = 1'b0, ovss2 = 1'b0, itog = 1'b0, otog = 1'b0, sync = 1'b0, pulse = 1'b0, los = 1'b0, lop = 1'b0;
reg         expand = 1'b0;
reg  [23:0] icpt = 24'd0, ocpt = 24'd0, o2cpt = 24'd0, ssh = 24'd0, ofsize = 24'd0, ifsize = 24'd0;
reg  signed [23:0] osize = 24'sd0, offset = 24'sd0, osizep = 24'sd0, udiff = 24'sd0;
reg   [4:0] logcpt = 5'd31;
reg   [5:0] tune_freq = 6'd0, tune_phase = 6'd0;
wire        i_rise = ivss_s && !ivss2 && itog, i_fall = !ivss_s && ivss2 && !itog;
wire        o_rise = ovss_s && !ovss2 && otog, o_fall = !ovss_s && ovss2 && !otog;
wire signed [24:0] ssh_s = {1'b0, ssh};
always @(posedge clk) begin
	if (rst) begin
		otog <= 1'b0; itog <= 1'b0; ivss2 <= 1'b0; ovss2 <= 1'b0; pulse <= 1'b0; sync <= 1'b0; logcpt <= 5'd31;
	end else begin
		ivss2 <= ivss_s; ovss2 <= ovss_s;
		otog <= otog ^ (ovss_s & ~ovss2);
		if (o_rise) begin ocpt <= 24'd0; osizep <= ocpt; end else ocpt <= ocpt + 1'd1;
		if (o_fall) begin o2cpt <= 24'd0; ofsize <= ocpt; end else o2cpt <= o2cpt + 1'd1;
		itog <= itog ^ (ivss_s & ~ivss2);
		if (i_rise) begin icpt <= 24'd0; osize <= osizep; udiff <= osizep - $signed(icpt); sync <= 1'b1; end
		else begin icpt <= icpt + 1'd1; sync <= 1'b0; end
		if (i_fall) ifsize <= icpt;
		expand <= ofsize >= ifsize;
		if (expand ? i_rise : i_fall) offset <= expand ? ocpt : o2cpt;
		pulse <= 1'b0;
		if (sync) begin logcpt <= 5'd0; ssh <= osize; los <= 1'b0; lop <= 1'b0; end
		else if (logcpt < 5'd24) begin
			if (udiff > 0 && ssh_s < udiff && !los) begin tune_freq <= {1'b0, logcpt}; los <= 1'b1; end
			else if (udiff <= 0 && ssh_s < -udiff && !los) begin tune_freq <= {1'b1, logcpt}; los <= 1'b1; end
			if (offset < (osize >>> 1) && ssh_s < offset && !lop) begin tune_phase <= {1'b0, logcpt}; lop <= 1'b1; end
			else if (offset >= (osize >>> 1) && ssh_s < osize - offset && !lop) begin tune_phase <= {1'b1, logcpt}; lop <= 1'b1; end
			ssh <= ssh >> 1; logcpt <= logcpt + 1'd1;
		end
		else if (logcpt == 5'd24) begin pulse <= 1'b1; ssh <= ssh >> 1; logcpt <= logcpt + 1'd1; end
	end
end

// pll_hdmi_adj's Schmurtz, on X: its "up" (sign 0) is a higher frequency, here a smaller X
reg  [29:0] x = X_NOM, x_ref = X_NOM;
reg   [1:0] cpt = 2'd0;
reg   [3:0] col = 4'd0;
reg         phm = 1'b0, sign = 1'b0, sat = 1'b0;
reg   [7:0] n_upd = 8'd0;
wire  [5:0] off_f = tune_freq[4:0] < 5'd4 ? 6'd4 : {1'b0, tune_freq[4:0]};
wire  [5:0] ofp   = tune_phase[4:0] < 5'd4 ? 6'd4 : {1'b0, tune_phase[4:0]};
reg   [5:0] off_v;
reg         up_v, sign_v;
reg  [30:0] dx;
always @(*) begin
	off_v = off_f; up_v = 1'b0; sign_v = sign;
	if (pulse && ena && osize == 0) ;   // no whole output frame measured yet
	else if (pulse && ena && !phm && cpt == 2'd0) begin
		sign_v = tune_freq[5];
		if (!(off_f >= 6'd16 && col >= 4'd10)) begin
			off_v = off_f + 6'd1;
			if (off_v > 6'd17) off_v = off_v + 6'd3;
			up_v = 1'b1;
		end
	end
	else if (pulse && ena && cpt == 2'd0) begin
		sign_v = ~tune_phase[5]; up_v = 1'b1;
		if (col >= 4'd10) off_v = 6'd31;
		else off_v = ofp + 6'd1 + (ofp > 6'd7) + (ofp > 6'd14 ? 6'd2 : 6'd0) + (ofp > 6'd17 ? 6'd3 : 6'd0);
	end
	dx = sign_v ? {1'b0, x_ref} + (x_ref >> off_v) : {1'b0, x_ref} - (x_ref >> off_v);
end
wire [29:0] dxc = dx > {1'b0, X_HI} ? X_HI : dx < {1'b0, X_LO} ? X_LO : dx[29:0];

always @(posedge clk) begin
	if (rst || !ena) begin   // stopped: the goal is nominal at once, the search starts afresh
		x <= X_NOM; x_ref <= X_NOM; cpt <= 2'd0; col <= 4'd0; phm <= 1'b0; locked <= 1'b0; sat <= 1'b0;
		if (rst) n_upd <= 8'd0;
	end else begin
		locked <= off_f >= 6'd18 && ofp >= 6'd18;
		if (pulse) begin
			cpt <= cpt + 1'd1;
			if (!phm && cpt == 2'd0) begin
				if (col < 4'd10) col <= col + 1'd1;
				if (off_f >= 6'd16 && col >= 4'd10) begin phm <= 1'b1; col <= 4'd0; end
			end
			else if (cpt == 2'd0) begin
				col <= col + 1'd1;
				if (col >= 4'd10) begin phm <= 1'b0; col <= 4'd0; end
			end
		end
		if (up_v) begin
			sign <= sign_v; x <= dxc; sat <= dxc != dx[29:0] || dx[30]; n_upd <= n_upd + 1'd1;
			if (!phm) x_ref <= dxc;
		end
	end
end

// X as ID1's INTG and RES: X = q x 32768 + lo = q x 32767 + (q + lo)
wire [14:0] xq = x[29:15];
wire [15:0] xr = {1'b0, xq} + {1'b0, x[14:0]};
assign goal_i = xr >= 16'd32767 ? xq + 1'd1 : xq;
assign goal_r = xr >= 16'd32767 ? xr[14:0] - 15'd32767 : xr[14:0];

assign w_stat   = {ena, locked, phm, sat, sign, 1'b0, cpt, col, tune_freq, tune_phase, n_upd};
assign w_osize  = {{8{osize[23]}}, osize};
assign w_udiff  = {{8{udiff[23]}}, udiff};
assign w_offset = {{8{offset[23]}}, offset};
assign w_x      = {2'd0, x};

endmodule

`default_nettype wire
