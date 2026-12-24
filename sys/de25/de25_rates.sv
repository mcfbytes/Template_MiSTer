// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_rates.sv -- a core's clocks at several rates: a fixed PLL and a spare one (docs/DE25-RATES.md)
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

// "Home" is a fixed PLL, "away" the spare one, rewritten only while nobody uses it. The core stands still (`hold`,
// `parked`) while the selectors move; between two away rows it runs on home. Everything but the outputs is on clk.
module de25_rates #(
	parameter integer NOUT      = 1,          // clocks of a set, 1 to 4
	parameter integer ROWS      = 1,          // away rows
	parameter integer RW        = 4,          // bits of a row code: all ones is home, all ones less one is none
	parameter integer TIMED     = 0,          // the row de25_pll_rate is compiled with
	parameter integer RECONF    = 0,          // 0: one row, de25_pll_rate has no reconfiguration port
	parameter integer PARK_ONLY = 0,          // 1: home is a parking clock, not a rate
	parameter integer LOCK_DROP = 0,          // `locked` falls across a change, so the core's own reset runs, and at the end
	                                          // 1: rises first, `hold` falls POST_N later  2: the other way round (docs)
	parameter integer POST_N    = 128,        // cycles between the two
	parameter integer STATS     = RECONF,     // the status page's counters and times
	parameter integer BENCH     = 0,          // 1: ctl forces a row and the phase of output PH_OUT
	parameter integer PH_OUT    = NOUT - 1,   // the SDRAM clock's output
	parameter [27:0]  HOME_HZ   = 28'd0,
	parameter [ROWS*32*(3+NOUT)-1:0] TABLE = {(ROWS*32*(3+NOUT)){1'b0}},   // de25/rtl/rates_table.vh
	parameter integer PARK_N    = 48,         // cycles of `parked` before the select moves (docs, "hold and parked")
	parameter integer BLANK_N   = 16,         // cycles in which the old clock may still have edges
	parameter integer SETTLE_N  = 32,
	parameter integer WAIT_LG   = 20,         // 21 ms for a PLL that should lock by itself
	parameter integer AGAIN_LG  = 22,         // PARK_ONLY: 84 ms between attempts at a row that failed
	parameter integer INIT_CY   = 50_000,     // de25_rate_seq's
	parameter integer LOOK      = 5000,
	parameter integer LOCK_TMO  = 1_000_000,
	parameter integer READ_TMO  = 1_000_000,
	parameter integer PAUSE     = 50_000
)
(
	input  wire            clk,               // CLK_50M: the shell's clk_lw is the same net
	input  wire [NOUT-1:0] hclk,              // home's outputs
	input  wire            h_locked,          // asynchronous; 1 for a parking clock
	input  wire [NOUT-1:0] aclk,              // de25_pll_rate's outputs
	input  wire            a_locked,          // asynchronous
	output wire [NOUT-1:0] outclk,

	input  wire   [RW-1:0] want,              // any clock; the newest value wins
	input  wire            parked,            // a register, any clock: the memories stand still
	output reg             hold,              // stop; synchronise it
	output reg    [RW-1:0] now,               // the row that runs; changes only while hold is 1
	output reg      [27:0] now_hz,            // clock 0's made frequency, with now
	output reg             locked,            // the running PLL's lock; synchronise it
	output reg             busy,              // not at the wanted row yet
	output reg             fail,              // the wanted row could not be had: home runs

	output wire            req,               // emu's RATE_* ports (0 and unused without RECONF)
	input  wire            gnt,
	output wire    [223:0] stat,
	input  wire     [31:0] ctl,

	output wire      [8:0] core_avl_address,
	output wire            core_avl_read,
	output wire            core_avl_write,
	output wire      [7:0] core_avl_writedata,
	input  wire      [7:0] core_avl_readdata
);

localparam integer RB = 32 * (3 + NOUT);      // one row: 0x40, 0x44, C0 on, the made frequency of clock 0
localparam [RW-1:0] HOME = {RW{1'b1}};
localparam [RW-1:0] NONE = {{(RW-1){1'b1}}, 1'b0};
localparam [2:0] S_BOOT = 0, S_LOOK = 1, S_PROG = 2, S_PARK = 3, S_SEL = 4, S_RUN = 5, S_SETTLE = 6, S_POST = 7;

reg              sel;                         // 0 home, 1 away: the one register every selector takes
reg        [2:0] st;
reg       [22:0] cnt;
reg              boot;                        // no row has been reached yet
reg              drop;                        // locked is held low
reg              tgt;                         // the side PARK leads to
reg     [RW-1:0] goal, have, fgoal;           // the row wanted, the one in the away PLL, the one that failed
reg       [11:0] have_ph, fph;                // the bench's phase with have and fgoal
reg              illegal, lost;               // sticky
reg        [2:0] result;

initial begin
	sel = 1'b0; st = S_BOOT; cnt = 23'd0; boot = 1'b1; drop = 1'b0; tgt = 1'b0;
	goal = PARK_ONLY != 0 ? TIMED : HOME; have = TIMED; fgoal = NONE; have_ph = 12'd0; fph = 12'd0;
	illegal = 1'b0; lost = 1'b0; result = 3'd0;
	hold = 1'b1; now = HOME; now_hz = HOME_HZ; locked = 1'b0; busy = 1'b1; fail = 1'b0;
end

// the selectors, and a level that changes every 8 clocks of each output
wire [NOUT-1:0] tg_s;
genvar i;
generate for (i = 0; i < NOUT; i = i + 1) begin : g_out
	de25_clksel mux(.inclk0x(hclk[i]), .inclk1x(aclk[i]), .clkselect(sel), .outclk(outclk[i]));
	(* preserve *) reg [3:0] run_lwx = 4'd0;
	always @(posedge outclk[i]) run_lwx <= run_lwx + 1'd1;
	lw_sync tg_sync(.clk(clk), .d(run_lwx[3]), .q(tg_s[i]));
end endgenerate

// an output runs on the new clock at its second change after BLANK_N: at most one change can be the old clock's
reg  [NOUT-1:0] tg_q = {NOUT{1'b0}}, once = {NOUT{1'b0}}, twice = {NOUT{1'b0}};
always @(posedge clk) begin
	tg_q <= tg_s;
	if (st != S_RUN || cnt < BLANK_N) begin once <= {NOUT{1'b0}}; twice <= {NOUT{1'b0}}; end
	else begin once <= once | (tg_s ^ tg_q); twice <= twice | (once & (tg_s ^ tg_q)); end
end

wire          h_lk, a_lk, parked_s;
wire [RW-1:0] want_s;
reg  [RW-1:0] want_q = HOME;
lw_sync h_sync(.clk(clk), .d(h_locked), .q(h_lk));
lw_sync a_sync(.clk(clk), .d(a_locked), .q(a_lk));
lw_sync park_sync(.clk(clk), .d(parked), .q(parked_s));
lw_sync #(.W(RW)) want_sync(.clk(clk), .d(want), .q(want_s));

// the row wanted: two equal samples, or the bench's; a code that names no row leaves the old one
wire          ctl_row = BENCH != 0 && ctl[8];
wire   [11:0] ph      = BENCH != 0 ? {ctl[31], ctl[26:16]} : 12'd0;   // use it, eighths of a VCO period plus 8
wire [RW-1:0] asked   = ctl_row ? ctl[RW-1:0] : want_s;
wire          legal   = asked < ROWS || (PARK_ONLY == 0 && asked == HOME);
always @(posedge clk) begin
	want_q <= want_s;
	if (ctl_row || want_s == want_q) begin
		if (legal) goal <= asked;
		else illegal <= 1'b1;
	end
end

function [RB-1:0] row_at(input [RW-1:0] n);
	integer k;
	begin
		row_at = {RB{1'b0}};
		for (k = 0; k < ROWS; k = k + 1) if (n == k) row_at = row_at | TABLE[k * RB +: RB];
	end
endfunction

// the row's words: the compiled row's for the sequencer's first comparison
wire           chk, seq_done, seq_dirty, port_ok, seq_retry;
wire     [2:0] seq_res;
wire     [3:0] seq_step;
wire    [31:0] seq_cap;
reg   [RW-1:0] prow = {RW{1'b0}};             // the row being written
wire  [RB-1:0] words = row_at(chk ? TIMED : prow);
wire  [RB-1:0] hword = row_at(have);
generate if (RECONF != 0) begin : g_seq
	reg [32*NOUT-1:0] wc;
	always @(*) begin
		wc = words[64 +: 32*NOUT];
		if (ph[11] && !chk) begin
			wc[32*PH_OUT + 19 +: 3] = ph[2:0];
			wc[32*PH_OUT + 11 +: 8] = ph[10:3];
		end
	end
	de25_rate_seq #(.NOUT(NOUT), .INIT_CY(INIT_CY), .LOOK(LOOK), .LOCK_TMO(LOCK_TMO), .READ_TMO(READ_TMO),
	                .PAUSE(PAUSE)) seq
	(
		.clk(clk), .go(st == S_PROG), .done(seq_done), .res(seq_res), .dirty(seq_dirty), .chk(chk),
		.w40(words[31:0]), .w44(words[63:32]), .wc(wc), .req(req), .gnt(gnt), .port_ok(port_ok), .retry(seq_retry),
		.step(seq_step), .cap(seq_cap), .locked(a_lk), .core_avl_address(core_avl_address),
		.core_avl_read(core_avl_read), .core_avl_write(core_avl_write), .core_avl_writedata(core_avl_writedata),
		.core_avl_readdata(core_avl_readdata)
	);
end else begin : g_noseq
	assign {chk, seq_done, seq_dirty, port_ok, seq_retry, seq_res, seq_step, seq_cap, req} = 0;
	assign {core_avl_address, core_avl_read, core_avl_write, core_avl_writedata} = 0;
end endgenerate

wire       ready   = have == goal && have_ph == ph;            // the wanted row is in the away PLL
wire       at_goal = sel ? ready : (goal == HOME);
// it failed and nothing new is asked. A parked video clock is tried again: without it there is no picture. Otherwise
// only a lock that came after all, and has stood for 2^WAIT_LG cycles, is taken: a failed write leaves no such row
wire       late    = PARK_ONLY == 0 && fail && ready && a_lk;
wire       given   = fail && fgoal == goal && fph == ph && !(PARK_ONLY != 0 ? cnt[AGAIN_LG] : late && cnt[WAIT_LG]);
// the wanted row runs, or home does after a failure
wire       quiet   = sel ? at_goal && (a_lk || RECONF == 0 || !port_ok) : at_goal || (given && PARK_ONLY == 0);
wire [2:0] why     = (RECONF != 0 && !port_ok) ? 3'd6 : 3'd4;

// nothing to do: the core runs, or a parked one waits
task rest(input keep);
	begin
		busy <= keep; hold <= keep;
		if (PARK_ONLY == 0 && !late) cnt <= 23'd0;     // else it times the next attempt, or the late lock
	end
endtask

always @(posedge clk) begin
	cnt <= cnt + 1'd1;
	locked <= (sel ? a_lk : h_lk && PARK_ONLY == 0) && !drop && !boot;
	if (goal != fgoal) fail <= 1'b0;
	if (sel && !a_lk) lost <= 1'b1;
	case (st)
		// home runs, and `want` has been seen
		S_BOOT: if (cnt >= 16 && h_lk) begin cnt <= 23'd0; st <= S_LOOK; end

		S_LOOK:
			if (quiet) begin
				// a detour that ends at home runs already: LOCK_DROP 1 stops it again before `locked` rises
				if (LOCK_DROP == 1 && drop && !hold) begin tgt <= sel; hold <= 1'b1; cnt <= 23'd0; st <= S_PARK; end
				else if (drop || boot) begin                   // `locked` and `hold` end POST_N cycles apart
					if (LOCK_DROP == 2) hold <= 1'b0; else begin drop <= 1'b0; boot <= 1'b0; end
					cnt <= 23'd0; st <= S_POST;
				end
				else rest(1'b0);
			end
			else if (sel) begin
				busy <= 1'b1; hold <= 1'b0;
				if (h_lk) begin
					tgt <= 1'b0; hold <= 1'b1; cnt <= 23'd0; st <= S_PARK;
					if (!a_lk && RECONF != 0 && port_ok) have <= NONE;   // it lost lock: written again from home
				end
			end
			else if (given) rest(1'b1);                        // PARK_ONLY
			else begin
				busy <= 1'b1;
				if (!boot && PARK_ONLY == 0) hold <= 1'b0;     // between two away rows the core runs on home
				if (ready && a_lk) begin tgt <= 1'b1; hold <= 1'b1; cnt <= 23'd0; st <= S_PARK; end
				else if (RECONF != 0 && port_ok && (!ready || cnt[WAIT_LG])) begin
					prow <= goal; cnt <= 23'd0; st <= S_PROG;
				end
				else if (!ready || cnt[WAIT_LG]) begin
					fail <= 1'b1; fgoal <= goal; fph <= ph; result <= why; cnt <= 23'd0;
				end
			end

		S_PROG: if (seq_done) begin
			cnt <= 23'd0; st <= S_LOOK; result <= seq_res;
			if (seq_res == 3'd1) begin have <= prow; have_ph <= ph; fail <= 1'b0; end
			else begin fail <= 1'b1; fgoal <= prow; fph <= ph; if (seq_dirty) have <= NONE; end
		end

		// long enough for hold to reach a core clock of 5 MHz and for a late `parked` to fall again
		S_PARK: begin
			if (LOCK_DROP != 0) drop <= 1'b1;
			if (!parked_s) cnt <= 23'd0;
			else if (cnt >= PARK_N) begin cnt <= 23'd0; st <= tgt != sel && (tgt ? a_lk : h_lk) ? S_SEL : S_LOOK; end
		end
		S_SEL: begin
			sel <= tgt; now <= tgt ? have : HOME; now_hz <= tgt ? hword[RB-32 +: 28] : HOME_HZ;
			if (tgt) fail <= 1'b0;
			cnt <= 23'd0; st <= S_RUN;
		end
		S_RUN: if (&twice) begin cnt <= 23'd0; st <= S_SETTLE; end
		S_SETTLE: if (cnt >= SETTLE_N) begin cnt <= 23'd0; st <= S_LOOK; end
		// the core's reset is still on (LOCK_DROP 2): a new wish goes straight on. Else its reset pulse runs, under hold
		S_POST:
			if (LOCK_DROP == 2 && !quiet) begin cnt <= 23'd0; st <= S_LOOK; end
			else if (cnt >= POST_N) begin drop <= 1'b0; boot <= 1'b0; cnt <= 23'd0; st <= S_LOOK; end
		default: st <= S_LOOK;
	endcase
end

// the status page's words (docs/DE25-RATES.md, "Registers")
function [7:0] code8(input [RW-1:0] c);       // home 0xFF, none 0xFE, whatever RW is
	code8 = {{8{&c[RW-1:1]}}, c};
endfunction
wire [7:0] nout8 = NOUT, rows8 = ROWS;
wire [31:0] w_info = {8'd1, rows8, nout8, 4'd0, LOCK_DROP != 0, PARK_ONLY != 0, RECONF != 0, BENCH != 0};
wire [31:0] w_stat = {8'd0, seq_step, 1'b0, st, 1'b0, result, 2'd0, req, fail,
                      lost, illegal, port_ok, sel, hold, busy, a_lk, h_lk};
wire [31:0] w_row  = {8'd0, code8(have), code8(goal), code8(now)};
wire [31:0] w_cnt, w_time;
generate if (STATS != 0) begin : g_stats
	reg  [7:0] n_sel = 8'd0, n_row = 8'd0, n_try = 8'd0, n_bad = 8'd0;
	reg [15:0] t_hold = 16'd0, t_hold_l = 16'd0;    // cycles, stopping at the top
	reg [21:0] t_prog = 22'd0;                      // 64 cycles a count
	reg [15:0] t_prog_l = 16'd0;
	reg        hold_q = 1'b0;
	always @(posedge clk) begin
		hold_q <= hold;
		if (st == S_SEL) n_sel <= n_sel + 1'd1;
		if (seq_retry) n_try <= n_try + 1'd1;
		if (st == S_PROG && seq_done && seq_res == 3'd1) n_row <= n_row + 1'd1;
		if (st == S_PROG && seq_done && seq_res != 3'd1) n_bad <= n_bad + 1'd1;
		t_hold <= !hold ? 16'd0 : t_hold + {15'd0, ~&t_hold};
		if (hold_q && !hold) t_hold_l <= t_hold;
		t_prog <= !gnt ? 22'd0 : t_prog + {21'd0, ~&t_prog};
		if (seq_done) t_prog_l <= t_prog[21:6];
	end
	assign w_cnt = {n_bad, n_try, n_row, n_sel};
	assign w_time = {t_hold_l, t_prog_l};
end else begin : g_nostats
	assign w_cnt = 32'd0;
	assign w_time = 32'd0;
end endgenerate
assign stat = {seq_cap, w_time, 4'd0, now_hz, w_cnt, w_row, w_stat, w_info};

endmodule

`default_nettype wire
