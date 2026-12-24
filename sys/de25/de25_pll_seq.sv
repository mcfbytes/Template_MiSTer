// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_pll_seq.sv -- pll_pix's run-time reconfiguration (docs/DE25-VIDEO-INTERFACE.md)
//
//  Derived from Retro25's sys/de25/pll_cfg_de25.v (commit 0d00108, GPL-3.0-or-later): byte engine, shadow copy,
//  charge pump, sequence, read-back; added: range check, C1's phase from M/N, the same-setting no-op, status.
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

// M, N, C arrive in the DE10's Cyclone V counter format ([15:8] high, [7:0] low, [16] bypass, [17] odd); a request
// outside the limits is refused before any write and the PLL keeps its setting. One HVIO IOPLL, core_avl_* at clk.
module de25_pll_seq #(
	parameter integer REF_KHZ      = 50000,       // the reference (V16) the limits are computed for
	parameter integer FMAX_KHZ     = 148500,      // the output frequency the build is timed at: never exceeded
	parameter integer TX_PS        = 5555,        // HDMI_TX_CLK (C1) after outclk0, ps; rounded up to a VCO/8 step
	parameter integer LOCK_WAIT    = 5000,        // cycles before locked is looked at
	parameter integer LOCK_TMO     = 5_000_000,   // cycles without lock: timeout (100 ms at 50 MHz)
	parameter integer INIT_DELAY   = 50_000,      // cycles locked before the shadow copy is read (1 ms)
	parameter integer MAX_TRIES    = 8,
	parameter integer RETRY_PAUSE  = 50_000
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        req,          // one cycle: req_m, req_n, req_c are a new setting
	input  wire [17:0] req_m,
	input  wire [17:0] req_n,
	input  wire [17:0] req_c,
	input  wire        hold,         // start nothing: de25_pll_guard has (or wants) the device's other HVIO IOPLL
	output reg         own = 1'b0,   // the port is in use: hold is granted 32 cycles on, with this 0
	output wire        busy,         // a request is pending or being written, or the shadow copy is not read yet
	output reg         done = 1'b0,  // one cycle: a setting was written, verified and locked
	output wire [31:0] w_stat,
	output wire [31:0] w_cnt,
	output wire [31:0] w_req,
	output wire [31:0] w_app,
	output wire [31:0] w_phase,
	output wire [31:0] w_r40,
	output wire [31:0] w_r44,
	output wire [31:0] w_r5c,
	output wire [31:0] w_r60,

	output reg   [8:0] core_avl_address = 9'd0,
	output reg         core_avl_read = 1'b0,
	output reg         core_avl_write = 1'b0,
	output reg   [7:0] core_avl_writedata = 8'd0,
	input  wire  [7:0] core_avl_readdata,
	input  wire        pll_locked    // asynchronous
);

localparam [63:0] KPH = 64'd8 * TX_PS * REF_KHZ;   // steps = ceil(KPH x M / (N x 10^9))

wire locked_s;
lw_sync lock_sync(.clk(clk), .d(pll_locked), .q(locked_s));

function [8:0] total(input [17:0] v);
	total = v[16] ? 9'd1 : ({1'b0, v[15:8]} + {1'b0, v[7:0]});
endfunction

function [14:0] cp_for_m(input [8:0] m);   // the charge pump by M (UG 813671, Retro25's transcription)
	if      (m <= 2)   cp_for_m = 15'b00011_10101_11111;
	else if (m <= 7)   cp_for_m = 15'b00011_10001_11010;
	else if (m <= 10)  cp_for_m = 15'b00010_10000_11000;
	else if (m <= 15)  cp_for_m = 15'b00010_01100_10010;
	else if (m <= 23)  cp_for_m = 15'b00001_01001_01110;
	else if (m <= 43)  cp_for_m = 15'b00000_01000_01100;
	else if (m <= 64)  cp_for_m = 15'b00000_00110_01001;
	else if (m <= 85)  cp_for_m = 15'b00000_00110_00110;
	else if (m <= 124) cp_for_m = 15'b00000_00101_00101;
	else if (m <= 160) cp_for_m = 15'b00000_00011_00011;
	else               cp_for_m = 15'b00000_00010_00010;
endfunction

// the shadow copy: 0x10 0x58 0x40 0x44 0x5C 0x80 0x48 0x88 0x60
reg [31:0] hw_q [0:8];
function [8:0] reg_addr(input [3:0] k);
	case (k)
		4'd0: reg_addr = 9'h010;  4'd1: reg_addr = 9'h058;  4'd2: reg_addr = 9'h040;  4'd3: reg_addr = 9'h044;
		4'd4: reg_addr = 9'h05C;  4'd5: reg_addr = 9'h080;  4'd6: reg_addr = 9'h048;  4'd8: reg_addr = 9'h060;
		default: reg_addr = 9'h088;
	endcase
endfunction
function [3:0] reg_idx(input [8:0] a);
	case (a)
		9'h010: reg_idx = 4'd0;  9'h058: reg_idx = 4'd1;  9'h040: reg_idx = 4'd2;  9'h044: reg_idx = 4'd3;
		9'h05C: reg_idx = 4'd4;  9'h080: reg_idx = 4'd5;  9'h048: reg_idx = 4'd6;  9'h088: reg_idx = 4'd7;
		default: reg_idx = 4'd8;
	endcase
endfunction

// the request being handled (q_*) and the one waiting (p_*); a_* the last setting written and locked
reg [17:0] p_m = 18'd0, p_n = 18'd0, p_c = 18'd0, q_m = 18'd0, q_n = 18'd0, q_c = 18'd0;
reg [17:0] a_m = 18'd0, a_n = 18'd0, a_c = 18'd0;
reg  [8:0] a_mt = 9'd0, a_nt = 9'd0, a_ct = 9'd0;
reg        pend = 1'b0, a_v = 1'b0;
reg  [8:0] q_mt = 9'd0, q_nt = 9'd0, q_ct = 9'd0;
reg  [9:0] rej = 10'd0;                 // the last request's refusal reasons
reg  [2:0] res = 3'd0;                  // the last request: 1 written, 2 refused, 3 the same setting, 4 timeout, 5 verify
reg  [7:0] n_req = 8'd0, n_done = 8'd0, n_rej = 8'd0, n_retry = 8'd0;
reg [11:0] steps = 12'd0;
reg [10:0] ph1 = 11'd0;                 // C1's preset x 8 + mux
reg        tmo = 1'b0, vfail = 1'b0;

// the limits, on q_* (taken a cycle before they are used)
wire [3:0]  fld = {q_c[16] ? 1'b0 : (q_c[15:8] == 0 || q_c[7:0] == 0), q_n[16] ? 1'b0 : (q_n[15:8] == 0 || q_n[7:0] == 0),
                   q_m[16] | q_m[15:8] == 0 | q_m[7:0] == 0, 1'b0};
wire [40:0] refm = q_mt * REF_KHZ;
wire        r_m   = q_mt < 9'd4 || q_mt > 9'd320;
wire        r_n   = q_nt == 9'd0 || q_nt * 41'd10000 > REF_KHZ;          // the phase detector >= 10 MHz
wire        r_c   = q_ct == 9'd0 || q_ct > 9'd510;
wire        r_vlo = refm < q_nt * 41'd600000;
wire        r_vhi = refm > q_nt * 41'd3200000;
wire        r_fmx = refm > q_nt * q_ct * FMAX_KHZ;

// the phase's division: num / (N x 10^9), 12 quotient bits, rounded up
reg  [63:0] dnum = 64'd0, dden = 64'd0;
reg   [3:0] dk = 4'd0;

// the byte engine (Retro25's, its board settings: word addresses, b0 b1 b2 b3 b3, b0 read in the 7th cycle)
reg        eng_go = 1'b0, eng_wr = 1'b0, eng_busy = 1'b0, eng_busy_q = 1'b0;
reg  [8:0] eng_addr = 9'd0;
reg [31:0] eng_wdata = 32'd0;
reg  [4:0] eng_cyc = 5'd0;
reg [111:0] cap = 112'd0;
wire [31:0] eng_rdata = cap[48 +: 32];
wire        eng_done = eng_busy_q & ~eng_busy;
always @(posedge clk) begin
	if (rst) begin
		eng_busy <= 1'b0; core_avl_read <= 1'b0; core_avl_write <= 1'b0; core_avl_writedata <= 8'h00; eng_cyc <= 5'd0;
	end else if (eng_go & ~eng_busy) begin
		eng_busy <= 1'b1; eng_cyc <= 5'd0;
		core_avl_address <= {2'b00, eng_addr[8:2]};
		core_avl_write <= eng_wr; core_avl_read <= ~eng_wr; core_avl_writedata <= 8'h00;
	end else if (eng_busy) begin
		eng_cyc <= eng_cyc + 1'd1;
		if (core_avl_write)
			case (eng_cyc)
				5'd4: core_avl_writedata <= eng_wdata[7:0];
				5'd5: core_avl_writedata <= eng_wdata[15:8];
				5'd6: core_avl_writedata <= eng_wdata[23:16];
				5'd7, 5'd8: core_avl_writedata <= eng_wdata[31:24];
				default: ;
			endcase
		if (eng_cyc == 5'd9) begin core_avl_write <= 1'b0; core_avl_read <= 1'b0; core_avl_writedata <= 8'h00; end
		if (~eng_wr && eng_cyc < 5'd14) cap[eng_cyc * 8 +: 8] <= core_avl_readdata;
		if (eng_cyc == 5'd21) eng_busy <= 1'b0;
	end
end

localparam [3:0] S_INIT = 0, S_INIT_A = 1, S_INIT_B = 2, S_IDLE = 3, S_CHK = 4, S_DIV = 5, S_STEP = 6, S_WR = 7,
                 S_WAIT = 8, S_LOCK = 9, S_VER = 10, S_PAUSE = 11, S_LIM = 12;
reg  [3:0] state = S_INIT, step = 4'd0, init_k = 4'd0, step_k = 4'd0, retry = 4'd0;
reg [23:0] wcnt = 24'd0;
reg        c1 = 1'b0;
reg [31:0] init_a = 32'd0;

// step k of the sequence: address, mask, value (UG 813671 6.2.2); 12-15 are the read-back
wire [31:0] mn_val = {q_m[16], 2'b00, q_mt, 2'b00, q_n[17], q_n[7:0], q_n[16], q_n[15:8]};
wire [31:0] c_val  = {q_c[17], q_c[7:0], 14'd0, q_c[16], q_c[15:8]};
wire [31:0] c1_val = {q_c[17], q_c[7:0], 1'b0, ph1[2:0], ph1[10:3], 2'b00, q_c[16], q_c[15:8]};
reg  [8:0] s_addr;
reg [31:0] s_mask, s_val;
always @(*) begin
	s_addr = 9'h000; s_mask = 32'h0; s_val = 32'h0;
	case (step)
		4'd0:  begin s_addr = 9'h010; s_mask = 32'h0000_0001; s_val = 32'h0000_0001; end
		4'd1:  begin s_addr = 9'h058; s_mask = 32'h0020_0080; end
		4'd2:  begin s_addr = 9'h040; s_mask = 32'h9FF3_FFFF; s_val = mn_val; end
		4'd3:  begin s_addr = 9'h044; s_mask = 32'h0000_FFFE; s_val = {16'd0, cp_for_m(q_mt), 1'b0}; end
		4'd4:  begin s_addr = c1 ? 9'h060 : 9'h05C; s_mask = c1 ? 32'hFFBF_F9FF : 32'hFF80_01FF; s_val = c1 ? c1_val : c_val; end
		4'd5:  begin s_addr = 9'h080; s_mask = 32'h0000_0004; s_val = 32'h0000_0004; end
		4'd6:  begin s_addr = 9'h080; s_mask = 32'h0000_0004; end
		4'd7:  begin s_addr = 9'h048; s_mask = 32'h0000_4000; s_val = 32'h0000_4000; end
		4'd8:  begin s_addr = 9'h088; s_mask = 32'h0000_0800; s_val = 32'h0000_0800; end
		4'd10: begin s_addr = 9'h088; s_mask = 32'h0000_0800; end
		4'd11: begin s_addr = 9'h048; s_mask = 32'h0000_4000; end
		4'd12: s_addr = 9'h040;
		4'd13: s_addr = 9'h044;
		4'd14: s_addr = 9'h05C;
		4'd15: s_addr = 9'h060;
		default: ;
	endcase
end

wire [10:0] ph0 = {hw_q[4][18:11], hw_q[4][21:19]};   // C0's preset x 8 + mux, as compiled
wire [11:0] ph_t = {1'b0, ph0} + steps + (dnum != 0);
assign busy = pend || state != S_IDLE;

always @(posedge clk) begin
	eng_busy_q <= eng_busy;
	eng_go <= 1'b0;
	done <= 1'b0;
	own <= ~rst && state != S_INIT && state != S_IDLE;
	if (rst) begin
		state <= S_INIT; wcnt <= 24'd0; init_k <= 4'd0; pend <= 1'b0; a_v <= 1'b0; rej <= 10'd0; res <= 3'd0;
		n_req <= 8'd0; n_done <= 8'd0; n_rej <= 8'd0; n_retry <= 8'd0; tmo <= 1'b0; vfail <= 1'b0; c1 <= 1'b0;
		steps <= 12'd0; ph1 <= 11'd0;
	end else begin
		if (req) begin p_m <= req_m; p_n <= req_n; p_c <= req_c; pend <= 1'b1; n_req <= n_req + 1'd1; end
		case (state)
			S_INIT: begin   // locked for INIT_DELAY, then each register read twice until two reads agree
				wcnt <= locked_s ? wcnt + 1'd1 : 24'd0;
				if (locked_s && wcnt >= INIT_DELAY && !hold) begin eng_addr <= reg_addr(init_k); eng_wr <= 1'b0; eng_go <= 1'b1; state <= S_INIT_A; end
			end
			S_INIT_A: if (eng_done) begin init_a <= eng_rdata; eng_go <= 1'b1; state <= S_INIT_B; end
			S_INIT_B: if (eng_done) begin
				if (eng_rdata == 32'hFFFF_FFFF) begin wcnt <= 24'd0; state <= S_INIT; end   // the port is not ready yet
				else if (eng_rdata == init_a) begin
					hw_q[init_k] <= eng_rdata;
					if (init_k == 4'd8) state <= S_IDLE;
					else begin init_k <= init_k + 1'd1; eng_addr <= reg_addr(init_k + 1'd1); eng_go <= 1'b1; state <= S_INIT_A; end
				end
				else begin eng_go <= 1'b1; state <= S_INIT_A; end
			end
			S_IDLE: if (pend && !req && !hold) begin
				pend <= 1'b0; q_m <= p_m; q_n <= p_n; q_c <= p_c;
				q_mt <= total(p_m); q_nt <= total(p_n); q_ct <= total(p_c);
				state <= S_CHK;
			end
			S_CHK:
				if (a_v && locked_s && q_m == a_m && q_n == a_n && q_c == a_c) begin res <= 3'd3; rej <= 10'd0; state <= S_IDLE; end
				else if (r_m || r_n || r_c || r_vlo || r_vhi || r_fmx || fld != 0) begin
					rej <= {1'b0, fld[3:1], r_fmx, r_vhi, r_vlo, r_c, r_n, r_m}; res <= 3'd2; n_rej <= n_rej + 1'd1;
					state <= S_IDLE;
				end
				else begin
					dnum <= KPH * q_mt; dden <= {32'd0, 23'd0, q_nt} * 64'd1000000000 << 11; dk <= 4'd11; steps <= 12'd0;
					state <= S_DIV;
				end
			S_DIV: begin
				if (dnum >= dden) begin dnum <= dnum - dden; steps[dk] <= 1'b1; end
				dden <= dden >> 1;
				if (dk == 4'd0) state <= S_LIM; else dk <= dk - 1'd1;
			end
			S_LIM: begin   // C1 = C0's phase + steps (the remainder rounds up); its preset stays within the counter
				ph1 <= ph_t[10:0]; steps <= steps + (dnum != 0);
				step <= 4'd0; retry <= 4'd0; c1 <= 1'b0; tmo <= 1'b0; vfail <= 1'b0; state <= S_STEP;
				if (ph_t > 12'd2047 || (ph_t >> 3) > {3'd0, q_ct}) begin
					rej <= 10'h200; res <= 3'd2; n_rej <= n_rej + 1'd1; state <= S_IDLE;
				end
			end
			S_STEP:
				if (step == 4'd9) begin wcnt <= 24'd0; state <= S_LOCK; end
				else if (step >= 4'd12) begin
					step_k <= reg_idx(s_addr); eng_addr <= s_addr; eng_wr <= 1'b0; eng_go <= 1'b1; state <= S_VER;
				end
				else begin
					step_k <= reg_idx(s_addr); eng_addr <= s_addr;
					eng_wdata <= (hw_q[reg_idx(s_addr)] & ~s_mask) | (s_val & s_mask);
					eng_wr <= 1'b1; eng_go <= 1'b1; state <= S_WR;
				end
			S_WR: if (eng_done) begin
				hw_q[step_k] <= eng_wdata;
				c1 <= step == 4'd4 && !c1;
				if (step != 4'd4 || c1) step <= step + 1'd1;
				wcnt <= 24'd0;
				state <= step == 4'd5 ? S_WAIT : S_STEP;
			end
			S_WAIT: begin   // the reset pulse: >= 10 ns, here 50 cycles
				wcnt <= wcnt + 1'd1;
				if (wcnt == 24'd50) state <= S_STEP;
			end
			S_LOCK: begin
				wcnt <= wcnt + 1'd1;
				if (wcnt >= LOCK_WAIT && locked_s) begin step <= 4'd10; state <= S_STEP; end
				else if (wcnt == LOCK_TMO) begin tmo <= 1'b1; step <= 4'd10; state <= S_STEP; end
			end
			S_VER: if (eng_done) begin
				wcnt <= 24'd0;
				if (eng_rdata == hw_q[step_k]) begin
					if (step != 4'd15) begin step <= step + 1'd1; state <= S_STEP; end
					else begin   // the setting is in: written, read back, locked or timed out
						state <= S_IDLE; a_m <= q_m; a_n <= q_n; a_c <= q_c; a_v <= !tmo; rej <= 10'd0;
						a_mt <= q_mt; a_nt <= q_nt; a_ct <= q_ct;
						res <= tmo ? 3'd4 : 3'd1;
						if (!tmo) begin n_done <= n_done + 1'd1; done <= 1'b1; end
					end
				end
				else if (retry != MAX_TRIES - 1) begin retry <= retry + 1'd1; n_retry <= n_retry + 1'd1; step <= 4'd0; state <= S_PAUSE; end
				else begin vfail <= 1'b1; a_v <= 1'b0; res <= 3'd5; state <= S_IDLE; end
			end
			S_PAUSE: begin
				wcnt <= wcnt + 1'd1;
				if (wcnt >= RETRY_PAUSE) state <= S_STEP;
			end
			default: state <= S_IDLE;
		endcase
	end
end

assign w_stat  = {res, 1'b0, state, 2'd0, rej, 6'd0, vfail, tmo, a_v, locked_s, state >= S_IDLE, busy};
assign w_cnt   = {n_retry, n_rej, n_done, n_req};
assign w_req   = {5'd0, q_nt, q_ct, q_mt};
assign w_app   = {a_v, 4'd0, a_nt, a_ct, a_mt};
assign w_phase = {4'd0, steps, 5'd0, ph1};
assign w_r40   = hw_q[2];
assign w_r44   = hw_q[3];
assign w_r5c   = hw_q[4];
assign w_r60   = hw_q[8];

endmodule

`default_nettype wire
