// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  axi4_m.sv -- part of the DE25-Nano framework's benches (tb/de25)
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

`timescale 1ns/1ps
`default_nettype none

// The read model every bench register bus answers with: a word of its address, never 0xDEADBEEF.
`define A5_MODEL(a) (({11'd0, (a) >> 2} * 32'h9E3779B1) ^ 32'h5A5A1234)

//============================================================================
//  axi4_m -- an AXI4 master BFM, one cycle-based machine per channel
//
//  Random traffic (random_en): up to MAXOUT transactions in flight per direction; AW and W independent (a W may
//  be presented before its AW is accepted), every burst type, LEN to 255, every size (and a few above the bus),
//  random IDs, random gaps on AW/W/AR and random BREADY/RREADY stall modes.  MODE 0: the LW bridge's 512 MB
//  (near 0, near 2 MiB, near the top, the word HOT_ADDR); MODE 1: the whole AW-bit space; MODE 2: what
//  the AXI3 firewall also serves (LEN <= 15, below 2 MiB).  Legal bursts except ILLEGAL_PCT of reads that cross
//  4 KB.  Directed traffic: the tasks wr and rd, one single-beat transaction each, through the same channels.
//  rst is the master's reset: every VALID and READY drops at the next edge, everything in flight is abandoned.
//============================================================================

module axi4_m #(
	parameter DW = 32,
	parameter AW = 29,
	parameter IW = 4,
	parameter MODE = 0,
	parameter MAXOUT = 4,
	parameter ILLEGAL_PCT = 10,
	parameter [AW-1:0] HOT_ADDR = 0,
	parameter [AW-1:0] HOT_PAGE = 0,     // MODE 0, nonzero: a fifth of the first-page bucket goes to the shell words
                                      // (offsets 0x000-0x11C) of this page or of a random page below 2 MiB
	parameter SEED_SALT = 0
)
(
	input wire             clk,
	input wire             rst,
	input wire             random_en,
	input wire      [31:0] n_wr,         // random mode: transactions to complete per direction
	input wire      [31:0] n_rd,
	input wire             fast_ready,   // 1: BREADY and RREADY always high, no gaps (cycle-exact arms)

	output reg    [IW-1:0] awid = 0,
	output reg    [AW-1:0] awaddr = 0,
	output reg       [7:0] awlen = 0,
	output reg       [2:0] awsize = 0,
	output reg       [1:0] awburst = 0,
	output reg             awvalid = 0,
	input wire             awready,
	output reg    [DW-1:0] wdata = 0,
	output reg  [DW/8-1:0] wstrb = 0,
	output reg             wlast = 0,
	output reg             wvalid = 0,
	input wire             wready,
	input wire    [IW-1:0] bid,
	input wire       [1:0] bresp,
	input wire             bvalid,
	output reg             bready = 0,
	output reg    [IW-1:0] arid = 0,
	output reg    [AW-1:0] araddr = 0,
	output reg       [7:0] arlen = 0,
	output reg       [2:0] arsize = 0,
	output reg       [1:0] arburst = 0,
	output reg             arvalid = 0,
	input wire             arready,
	input wire    [IW-1:0] rid,
	input wire    [DW-1:0] rdata,
	input wire       [1:0] rresp,
	input wire             rlast,
	input wire             rvalid,
	output reg             rready = 0,

	output integer         wr_done = 0,  // B handshakes taken
	output integer         rd_done = 0,  // read transactions completed (RLAST taken)
	output integer         aband = 0,    // transactions abandoned at a reset
	output reg             busy          // random mode: not yet done
);

localparam integer SMAX = $clog2(DW / 8);
localparam integer Q = 64;

integer sd;
initial begin
	if (!$value$plusargs("lw_seed=%d", sd)) sd = 1;
	sd = sd * 7919 + SEED_SALT * 104729 + 17;
end

function integer rnd(input integer n);
	rnd = (n <= 1) ? 0 : ($unsigned($random(sd)) % n);
endfunction

function [63:0] rnd64(input integer dummy);
	rnd64 = {$random(sd), $random(sd)};
endfunction

// gaps: half zero, the rest short, some long
function integer gap(input integer dummy);
	integer r;
	begin
		r = rnd(100);
		gap = (r < 50) ? 0 : (r < 80) ? 1 + rnd(3) : (r < 95) ? 4 + rnd(17) : 20 + rnd(80);
	end
endfunction

// the transaction tables, Q deep, indexed by sequence number mod Q
reg [IW-1:0]   t_wid    [0:Q-1];
reg [AW-1:0]   t_waddr  [0:Q-1];
reg [7:0]      t_wlen   [0:Q-1];
reg [2:0]      t_wsize  [0:Q-1];
reg [1:0]      t_wburst [0:Q-1];
reg            t_wdir   [0:Q-1];      // directed: data and strobe below
reg [DW-1:0]   t_wd     [0:Q-1];
reg [DW/8-1:0] t_ws     [0:Q-1];
reg [IW-1:0]   t_rid    [0:Q-1];
reg [AW-1:0]   t_raddr  [0:Q-1];
reg [7:0]      t_rlen   [0:Q-1];
reg [2:0]      t_rsize  [0:Q-1];
reg [1:0]      t_rburst [0:Q-1];
reg [DW-1:0]   t_rlast  [0:Q-1];      // the last beat's data

integer w_head = 0, aw_p = 0, w_p = 0, w_beat = 0, b_p = 0;
integer r_head = 0, ar_p = 0, r_p = 0, r_beat = 0;
integer aw_gap = 0, w_gap = 0, ar_gap = 0;
integer b_mode = 0, r_mode = 0, b_hold = 0, r_hold = 0, mode_t = 0;

always @(*) busy = random_en && (wr_done < n_wr || rd_done < n_rd);

// an address for MODE, and a legal burst around it
task automatic gen(output [AW-1:0] a, output [7:0] len, output [2:0] size, output [1:0] burst, input is_rd);
	integer r, nb, bytes;
	reg [63:0] x;
	begin
		x = rnd64(0);
		r = rnd(100);
		if (MODE == 2) a = x[20:0];
		else if (MODE == 1) begin
			if (r < 40)      a = x[AW-1:0];
			else if (r < 60) a = x[11:0];
			else if (r < 80) a = {AW{1'b1}} - x[12:0];
			else             a = x[29:0];
		end
		else begin
			if (r < 20)      a = x[20:0];                          // the register bus
			else if (r < 30) begin
				a = {x[11:0] & 12'hFFC};                            // the first page
				if (HOT_PAGE != 0) begin                           // or the shell words, in their page or aliased
					if (rnd(5) == 0) a = (x[40] ? HOT_PAGE : {x[20:12], 12'h000}) | (x[50:42] & 9'h11C) | x[1:0];
				end
			end
			else if (r < 60) a = 29'h20_0000 + (x[28:0] % 29'h1FE0_0000);   // above 2 MiB, all of the 512 MB
			else if (r < 75) a = 29'h1F_F000 + x[12:0];           // either side of 2 MiB
			else if (r < 85) a = 29'h1FFF_F000 + x[11:0];         // the top
			else             a = HOT_ADDR;                        // single stores to one word
		end
		r = rnd(100);
		if (MODE == 0 && a == HOT_ADDR && rnd(3) != 0) begin
			burst = 2'b01; len = 0; size = SMAX;
		end
		else begin
			burst = (r < 15) ? 2'b00 : (r < 30) ? 2'b10 : (r < 31) ? 2'b11 : 2'b01;
			r = rnd(100);
			if (burst == 2'b10) len = (8'd2 << rnd(4)) - 8'd1;
			else if (burst == 2'b00 || MODE == 2) len = (r < 60) ? rnd(4) : rnd(16);
			else len = (r < 60) ? rnd(4) : (r < 85) ? 4 + rnd(12) : 16 + rnd(240);
			r = rnd(100);
			size = (r < 60) ? SMAX : (r < 99 || !is_rd) ? rnd(SMAX + 1) : SMAX + 1 + rnd(7 - SMAX);
		end
		nb = 1 << ((size > SMAX) ? SMAX : size);
		bytes = (len + 1) * nb;
		if (burst == 2'b10) a = a & ~(nb - 1);                    // WRAP starts aligned
		if (burst != 2'b00 && burst != 2'b10 && (a % 4096) + bytes > 4096 && !(is_rd && rnd(100) < ILLEGAL_PCT))
			a = a - ((a % 4096) + bytes - 4096);                  // INCR inside its 4 KB, unless illegal on purpose
	end
endtask

// directed single-beat transactions; called from one process per direction, between edges
task automatic wr(input [AW-1:0] a, input [DW-1:0] d, input [DW/8-1:0] s);
	integer k;
	begin
		@(negedge clk);
		k = w_head % Q;
		t_wid[k] = rnd(1 << IW); t_waddr[k] = a; t_wlen[k] = 0; t_wsize[k] = SMAX; t_wburst[k] = 2'b01;
		t_wdir[k] = 1; t_wd[k] = d; t_ws[k] = s;
		k = w_head;
		w_head = w_head + 1;
		while (b_p <= k && w_head > k) @(negedge clk);
	end
endtask

// directed INCR bursts of len + 1 beats, full size (the bench checks each beat as it passes)
task automatic wrb(input [AW-1:0] a, input [7:0] len, input [DW-1:0] d);
	integer k;
	begin
		@(negedge clk);
		k = w_head % Q;
		t_wid[k] = rnd(1 << IW); t_waddr[k] = a; t_wlen[k] = len; t_wsize[k] = SMAX; t_wburst[k] = 2'b01;
		t_wdir[k] = 1; t_wd[k] = d; t_ws[k] = {(DW/8){1'b1}};
		k = w_head;
		w_head = w_head + 1;
		while (b_p <= k && w_head > k) @(negedge clk);
	end
endtask

task automatic rdb(input [AW-1:0] a, input [7:0] len);
	integer k;
	begin
		@(negedge clk);
		k = r_head % Q;
		t_rid[k] = rnd(1 << IW); t_raddr[k] = a; t_rlen[k] = len; t_rsize[k] = SMAX; t_rburst[k] = 2'b01;
		k = r_head;
		r_head = r_head + 1;
		while (r_p <= k && r_head > k) @(negedge clk);
	end
endtask

task automatic rd(input [AW-1:0] a, output [DW-1:0] d);
	integer k;
	begin
		@(negedge clk);
		k = r_head % Q;
		t_rid[k] = rnd(1 << IW); t_raddr[k] = a; t_rlen[k] = 0; t_rsize[k] = SMAX; t_rburst[k] = 2'b01;
		k = r_head;
		r_head = r_head + 1;
		while (r_p <= k && r_head > k) @(negedge clk);
		d = t_rlast[k % Q];
	end
endtask

always @(posedge clk) begin : step
	reg aw_hs, w_hs, b_hs, ar_hs, r_hs;
	reg [AW-1:0] a;
	reg [7:0] len;
	reg [2:0] size;
	reg [1:0] burst;
	integer k, i;

	aw_hs = awvalid & awready;
	w_hs  = wvalid & wready;
	b_hs  = bvalid & bready;
	ar_hs = arvalid & arready;
	r_hs  = rvalid & rready;

	if (rst) begin
		awvalid <= 0; wvalid <= 0; arvalid <= 0; bready <= 0; rready <= 0;
		aband = aband + (w_head - b_p) + (r_head - r_p);
		aw_p = w_head; w_p = w_head; b_p = w_head; w_beat = 0;
		ar_p = r_head; r_p = r_head; r_beat = 0;
		aw_gap = 4; w_gap = 4; ar_gap = 4;
	end
	else begin
		// new random transactions
		if (random_en) begin
			while (w_head - b_p < MAXOUT && wr_done + (w_head - b_p) < n_wr) begin
				gen(a, len, size, burst, 0);
				k = w_head % Q;
				t_wid[k] = rnd(1 << IW); t_waddr[k] = a; t_wlen[k] = len; t_wsize[k] = size; t_wburst[k] = burst;
				t_wdir[k] = 0;
				w_head = w_head + 1;
			end
			while (r_head - r_p < MAXOUT && rd_done + (r_head - r_p) < n_rd) begin
				gen(a, len, size, burst, 1);
				k = r_head % Q;
				t_rid[k] = rnd(1 << IW); t_raddr[k] = a; t_rlen[k] = len; t_rsize[k] = size; t_rburst[k] = burst;
				r_head = r_head + 1;
			end
		end

		// AW
		if (aw_hs) aw_p = aw_p + 1;
		if (!awvalid || aw_hs) begin
			if (aw_gap > 0 && !fast_ready) begin aw_gap = aw_gap - 1; awvalid <= 0; end
			else if (aw_p < w_head) begin
				k = aw_p % Q;
				awvalid <= 1; awid <= t_wid[k]; awaddr <= t_waddr[k]; awlen <= t_wlen[k];
				awsize <= t_wsize[k]; awburst <= t_wburst[k];
				aw_gap = gap(0);
			end
			else awvalid <= 0;
		end

		// W: never ahead of the AW still to be accepted
		if (w_hs) begin
			if (w_beat == t_wlen[w_p % Q]) begin w_p = w_p + 1; w_beat = 0; end
			else w_beat = w_beat + 1;
		end
		if (!wvalid || w_hs) begin
			if (w_gap > 0 && !fast_ready) begin w_gap = w_gap - 1; wvalid <= 0; end
			else if (w_p < w_head && w_p <= aw_p) begin
				k = w_p % Q;
				wvalid <= 1;
				wlast  <= (w_beat == t_wlen[k]);
				if (t_wdir[k]) begin wdata <= t_wd[k]; wstrb <= t_ws[k]; end
				else begin
					for (i = 0; i < DW / 32; i = i + 1) wdata[i*32 +: 32] <= $random(sd);
					i = rnd(4);
					wstrb <= (i == 0) ? {(DW/8){1'b1}} : (i == 1) ? {(DW/8){1'b0}} : rnd64(0);
				end
				w_gap = gap(0);
			end
			else wvalid <= 0;
		end

		// B
		if (b_hs) begin b_p = b_p + 1; wr_done = wr_done + 1; end

		// AR
		if (ar_hs) ar_p = ar_p + 1;
		if (!arvalid || ar_hs) begin
			if (ar_gap > 0 && !fast_ready) begin ar_gap = ar_gap - 1; arvalid <= 0; end
			else if (ar_p < r_head) begin
				k = ar_p % Q;
				arvalid <= 1; arid <= t_rid[k]; araddr <= t_raddr[k]; arlen <= t_rlen[k];
				arsize <= t_rsize[k]; arburst <= t_rburst[k];
				ar_gap = gap(0);
			end
			else arvalid <= 0;
		end

		// R
		if (r_hs) begin
			if (r_beat == t_rlen[r_p % Q]) begin
				t_rlast[r_p % Q] = rdata;
				r_p = r_p + 1; r_beat = 0; rd_done = rd_done + 1;
			end
			else r_beat = r_beat + 1;
		end

		// the ready stall modes change every few hundred cycles: always, half, rare, long stalls
		mode_t = mode_t + 1;
		if (mode_t >= 300 + rnd(700)) begin mode_t = 0; b_mode = rnd(4); r_mode = rnd(4); end
		if (fast_ready) begin bready <= 1; rready <= 1; end
		else begin
			if (b_hold > 0) begin b_hold = b_hold - 1; bready <= 0; end
			else case (b_mode)
				0: bready <= 1;
				1: bready <= rnd(2);
				2: bready <= (rnd(10) == 0);
				default: begin bready <= 1; b_hold = rnd(65); end
			endcase
			if (r_hold > 0) begin r_hold = r_hold - 1; rready <= 0; end
			else case (r_mode)
				0: rready <= 1;
				1: rready <= rnd(2);
				2: rready <= (rnd(10) == 0);
				default: begin rready <= 1; r_hold = rnd(65); end
			endcase
		end
	end
end

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, bid, bresp, rid, rresp, rlast};
/* verilator lint_on UNUSEDSIGNAL */

endmodule


//============================================================================
//  axi4_chk -- watches one AXI4 slave port (and, BUS = 1, its register bus's write side) and counts failures
//
//  Every response is matched to its transaction: B only after its AW and last W, BID that transaction's ID, R
//  only for an accepted AR, RID its ID, RLAST on exactly its last beat, RDATA (CHKDATA) the word of the beat's
//  address as the AXI spec steps it (and wrapped inside 4 KB where the burst would cross), B and R held stable
//  until taken.  The slave's own waits are fixed: an address presented to an idle machine is accepted at once, a
//  W after its AW at once, a B is presented in the cycle after the last W, a read beat two cycles after its
//  address or previous beat.  Anything outstanding with no handshake on any channel for STUCK cycles is an
//  unanswered transaction (a backstop: the fixed waits catch it first).  The register bus: each accepted W beat of a
//  single-beat store below 2 MiB is exactly one lw_write with its address, data and strobes; of a burst below
//  2 MiB one lw_wburst; above, neither; and no other cycle pulses either.  mrst (the master's reset) clears
//  everything; checking resumes when it falls.
//============================================================================

module axi4_chk #(
	parameter DW = 32,
	parameter AW = 29,
	parameter IW = 4,
	parameter BUS = 1,
	parameter CHKDATA = 1,
	parameter STUCK = 1000,
	parameter NAME = "axi"
)
(
	input wire             clk,
	input wire             mrst,
	input wire    [IW-1:0] awid,
	input wire    [AW-1:0] awaddr,
	input wire       [7:0] awlen,
	input wire       [2:0] awsize,
	input wire       [1:0] awburst,
	input wire             awvalid,
	input wire             awready,
	input wire    [DW-1:0] wdata,
	input wire  [DW/8-1:0] wstrb,
	input wire             wlast,
	input wire             wvalid,
	input wire             wready,
	input wire    [IW-1:0] bid,
	input wire       [1:0] bresp,
	input wire             bvalid,
	input wire             bready,
	input wire    [IW-1:0] arid,
	input wire    [AW-1:0] araddr,
	input wire       [7:0] arlen,
	input wire       [2:0] arsize,
	input wire       [1:0] arburst,
	input wire             arvalid,
	input wire             arready,
	input wire    [IW-1:0] rid,
	input wire    [DW-1:0] rdata,
	input wire       [1:0] rresp,
	input wire             rlast,
	input wire             rvalid,
	input wire             rready,
	input wire             lw_write,
	input wire             lw_wburst,
	input wire      [20:0] lw_waddr,
	input wire    [DW-1:0] lw_wdata,
	input wire  [DW/8-1:0] lw_be
);

localparam integer SMAX = $clog2(DW / 8);
localparam integer Q = 64;
localparam [DW-1:0] DEF = {(DW / 32){32'hDEADBEEF}};

integer fails = 0, checks = 0;
integer n_wr = 0, n_rd = 0, n_beats = 0, n_fixed = 0, n_incr = 0, n_wrap = 0, n_rsvd = 0, n_long = 0;
integer n_single = 0, n_high = 0, n_wfirst = 0, n_cross = 0, n_narrow = 0, n_oversize = 0;
integer max_r = 0;

reg [IW-1:0] a_wid [0:Q-1];
reg [AW-1:0] a_wad [0:Q-1];
reg [7:0]    a_wln [0:Q-1];
reg [IW-1:0] a_rid [0:Q-1];
reg [AW-1:0] a_rad [0:Q-1];
reg [7:0]    a_rln [0:Q-1];
reg [2:0]    a_rsz [0:Q-1];
reg [1:0]    a_rbt [0:Q-1];

integer aw_n = 0, w_n = 0, w_beat = 0, b_n = 0, ar_n = 0, r_n = 0, r_beat = 0;
integer ob_r = 0, stuck = 0;
reg p_bv = 0, p_br = 0, p_rv = 0, p_rr = 0, p_rl = 0, wfirst_q = 0;
reg [IW-1:0] p_bid = 0, p_rid = 0;
reg [DW-1:0] p_rd = 0;

function high(input [AW-1:0] a);
	high = (BUS == 0) ? 1'b1 : |(a >> 21);
endfunction

// the AXI spec's address of beat n; an INCR that would cross 4 KB wraps inside it, as the firewall's contract says
function [AW-1:0] beat_addr(input [AW-1:0] s, input [7:0] len, input [2:0] size, input [1:0] burst, input integer n);
	reg [AW-1:0] nb, al, wb, cont, a;
	begin
		nb = 1 << ((size > SMAX) ? SMAX : size);
		al = (s / nb) * nb;
		if (burst == 2'b00) a = s;
		else if (burst == 2'b10) begin
			cont = nb * (len + 1);
			wb = (s / cont) * cont;
			a = wb + ((s - wb + n * nb) % cont);
		end
		else begin
			a = (n == 0) ? s : al + n * nb;
			a = (s & ~{{(AW-12){1'b0}}, 12'hFFF}) | (a & {{(AW-12){1'b0}}, 12'hFFF});
		end
		beat_addr = a;
	end
endfunction

function [DW-1:0] expect_r(input [AW-1:0] s, input [AW-1:0] a);
	expect_r = (BUS == 0 || high(s)) ? DEF : `A5_MODEL(a[20:0]);
endfunction

task fail(input [8*72-1:0] what);
	begin
		fails = fails + 1;
		if (fails <= 20) $display("FAIL %0s: %0s at %0t", NAME, what, $time);
	end
endtask

always @(posedge clk) begin : watch
	reg aw_hs, w_hs, b_hs, ar_hs, r_hs, ex_w, ex_b;
	integer k;
	reg [AW-1:0] ba;

	aw_hs = awvalid & awready;
	w_hs  = wvalid & wready;
	b_hs  = bvalid & bready;
	ar_hs = arvalid & arready;
	r_hs  = rvalid & rready;

	if (mrst) begin
		aw_n = 0; w_n = 0; w_beat = 0; b_n = 0; ar_n = 0; r_n = 0; r_beat = 0;
		ob_r = 0; stuck = 0;
		p_bv = 0; p_rv = 0; wfirst_q = 0;
	end
	else begin
		checks = checks + 1;

		// stability of the slave's responses
		if (p_bv && !p_br && (!bvalid || bid !== p_bid)) fail("B dropped or changed before BREADY");
		if (p_rv && !p_rr && (!rvalid || rid !== p_rid || rdata !== p_rd || rlast !== p_rl))
			fail("R dropped or changed before RREADY");
		if (bresp !== 2'b00 && bvalid) fail("BRESP not OKAY");
		if (rresp !== 2'b00 && rvalid) fail("RRESP not OKAY");

		// the slave's fixed waits, on the counts as they stood before this cycle's handshakes
		if (wvalid && !wready && w_n < aw_n) fail("W refused after its AW was accepted");
		if (awvalid && !awready && b_n == aw_n) fail("AW refused by an idle write machine");
		if (b_n < w_n && !bvalid) fail("B not presented in the cycle after the last W");
		if (arvalid && !arready && r_n == ar_n) fail("AR refused by an idle read machine");
		if (r_n < ar_n && !rvalid) ob_r = ob_r + 1; else ob_r = 0;
		if (ob_r > max_r) max_r = ob_r;
		if (ob_r == 2) fail("read beat not presented two cycles after its address or previous beat");

		// W first: a W presented while its own AW is not yet accepted
		if (wvalid && w_n >= aw_n && !wfirst_q) n_wfirst = n_wfirst + 1;
		wfirst_q = wvalid && w_n >= aw_n;

		// W, and the register bus's write side
		if (w_hs) begin
			if (w_n >= aw_n) fail("W accepted before its AW");
			else begin
				k = w_n % Q;
				if (wlast !== (w_beat == a_wln[k])) fail("master WLAST wrong (bench)");
				ex_w = (a_wln[k] == 0) && !high(a_wad[k]);
				ex_b = (a_wln[k] != 0) && !high(a_wad[k]);
				if (BUS && lw_write !== ex_w) fail("lw_write wrong for an accepted beat");
				if (BUS && lw_wburst !== ex_b) fail("lw_wburst wrong for an accepted beat");
				if (BUS && ex_w && (lw_waddr !== a_wad[k][20:0] || lw_wdata !== wdata || lw_be !== wstrb))
					fail("lw_write carries the wrong address, data or strobes");
				if (w_beat == a_wln[k]) begin w_n = w_n + 1; w_beat = 0; end
				else w_beat = w_beat + 1;
			end
		end
		else if (BUS && (lw_write || lw_wburst)) fail("register bus write with no W beat accepted");

		// AW
		if (aw_hs) begin
			k = aw_n % Q;
			a_wid[k] = awid; a_wad[k] = awaddr; a_wln[k] = awlen;
			aw_n = aw_n + 1;
			if (awlen == 0) n_single = n_single + 1;
			if (high(awaddr)) n_high = n_high + 1;
		end

		// B
		if (bvalid) begin
			if (b_n >= w_n) fail("B with no completed write (spurious, or before the last W)");
			else if (bid !== a_wid[b_n % Q]) fail("BID is not the transaction's ID");
		end
		if (b_hs && b_n < w_n) begin b_n = b_n + 1; n_wr = n_wr + 1; end

		// AR
		if (ar_hs) begin
			k = ar_n % Q;
			a_rid[k] = arid; a_rad[k] = araddr; a_rln[k] = arlen; a_rsz[k] = arsize; a_rbt[k] = arburst;
			ar_n = ar_n + 1;
			case (arburst) 2'b00: n_fixed = n_fixed + 1; 2'b10: n_wrap = n_wrap + 1;
			               2'b11: n_rsvd = n_rsvd + 1; default: n_incr = n_incr + 1; endcase
			if (arlen >= 16) n_long = n_long + 1;
			if (arsize < SMAX) n_narrow = n_narrow + 1;
			if (arsize > SMAX) n_oversize = n_oversize + 1;
			if (arburst[0] && (araddr % 4096) + (arlen + 1) * (1 << ((arsize > SMAX) ? SMAX : arsize)) > 4096)
				n_cross = n_cross + 1;
		end

		// R
		if (rvalid) begin
			if (r_n >= ar_n) fail("R with no read outstanding");
			else begin
				k = r_n % Q;
				if (rid !== a_rid[k]) fail("RID is not the transaction's ID");
				if (rlast !== (r_beat == a_rln[k])) fail("RLAST not on exactly the last beat");
				ba = beat_addr(a_rad[k], a_rln[k], a_rsz[k], a_rbt[k], r_beat);
				if (CHKDATA && rdata !== expect_r(a_rad[k], ba)) fail("RDATA is not the beat address's word");
			end
		end
		if (r_hs && r_n < ar_n) begin
			n_beats = n_beats + 1;
			if (r_beat == a_rln[r_n % Q]) begin r_n = r_n + 1; r_beat = 0; n_rd = n_rd + 1; end
			else r_beat = r_beat + 1;
		end

		// nothing moves while something is owed
		if ((aw_n != b_n || ar_n != r_n || awvalid || arvalid || wvalid) && !(aw_hs || w_hs || b_hs || ar_hs || r_hs))
			stuck = stuck + 1;
		else stuck = 0;
		if (stuck == STUCK) fail("a transaction is unanswered (no handshake for the watchdog's bound)");

		p_bv = bvalid; p_br = bready; p_bid = bid;
		p_rv = rvalid; p_rr = rready; p_rid = rid; p_rd = rdata; p_rl = rlast;
	end
end

// a transaction still owed when the bench ends is unanswered
task final_check(input dummy);
	begin
		if (aw_n != b_n || ar_n != r_n) begin
			fails = fails + 1;
			$display("FAIL %0s: unanswered at the end: %0d writes, %0d reads", NAME, aw_n - b_n, ar_n - r_n);
		end
		$display("%0s: %0d writes, %0d reads (%0d beats); bursts FIXED %0d INCR %0d WRAP %0d rsvd %0d, LEN>=16 %0d,",
		         NAME, n_wr, n_rd, n_beats, n_fixed, n_incr, n_wrap, n_rsvd, n_long);
		$display("%0s: narrow %0d, oversize %0d, 4K-crossing %0d, single stores %0d, high %0d, W-first %0d,",
		         NAME, n_narrow, n_oversize, n_cross, n_single, n_high, n_wfirst);
		$display("%0s: longest wait for a read beat %0d cycle(s)", NAME, max_r);
	end
endtask

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, awsize, awburst};
/* verilator lint_on UNUSEDSIGNAL */

endmodule

`default_nettype wire
