// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  sdram_tester.sv -- PROBE 1's SDRAM controller and memtest (docs/DE25-PROBES.md)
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

// CONTRACT. A closed-page SDR SDRAM controller for the DE25-Nano's module (two IS42VM16320G, 32M x 16 each: 13 row,
// 10 column and 2 bank bits; chip 0 with SDRAM_nCS low, chip 1 with it high, the shell driving nCS2 = ~nCS), with
// every timing a run argument, and a memtest over a byte region of the 128 MB.
//  * Word address wa[25:0] = {chip, row[12:0], bank[1:0], col[9:0]}: byte address bit 26 is the chip.
//  * A run (start for one pulse) initialises both chips (CKE high, INIT_CYC cycles of NOP, PRECHARGE ALL, eight
//    REFRESH each, MODE REGISTER SET with the run's CL and burst length, sequential, burst writes; then, if asked,
//    the mobile EXTENDED MODE REGISTER with BA = 2'b10), then for each pattern of the mask in order, `passes` times:
//    a write pass over the region, burst by burst, then a read pass that compares every word.
//    CKE falls when the run ends and stays low until the next run's init, so SDRAM_CLK may change in between.
//  * Each burst: ACTIVE, tRCD, READ or WRITE (write data from the command's cycle on), then PRECHARGE of that bank no
//    sooner than tRAS after the ACTIVE, tWR after the last write word or after the last read word is compared, and
//    tRP before the next ACTIVE. Every REFI cycles a refresh is due; it is served between bursts: REFRESH chip 0,
//    tRFC, REFRESH chip 1, tRFC (all banks are precharged then).
//  * Read word k is the one the I/O input register took at edge L + RD + k, L the edge that launched the READ and
//    RD = CL + rd_extra; it is compared, against the pattern regenerated in step, at the edge after. On the pins
//    the window moves with SDRAM_CLK's phase: rd_extra and the phase together place the capture edge in it.
//  * Patterns (mask bit = number): 0 walking one (1 << wa[3:0]), 1 walking zero, 2 address low (wa[15:0]),
//    3 address high (wa[25:10]), 4 random (a 32-bit Galois LFSR from the seed, one step a word, its low half),
//    5 inverted address low, 6 checkerboard (0x5555 / 0xAAAA by wa[0] ^ wa[10]). A run of mask 0 runs 0..5.
//  * Results: errors (all, per chip, per pattern), the OR of every failing word's XOR (the DQ lines that failed),
//    the first four errors {wa, expected, got, pattern}, the words written and read, the refreshes, and the run's
//    cycles. A run never stops early.
// The SDRAM pins are registers with nothing after them (the I/O registers of de25_pins.tcl).

module sdram_tester #(
	parameter INIT_CYC = 23000,             // >= 200 us at the clock
	parameter REFI_DEF = 780                // default refresh interval, cycles (7.8 us at 100 MHz)
)
(
	input  wire         clk,
	input  wire         rst,
	input  wire         start,
	// the run's arguments, stable from start to done
	input  wire   [2:0] t_cl,               // 2 or 3
	input  wire   [3:0] t_rcd, t_rp, t_ras, t_wr, t_rfc, t_mrd,
	input  wire   [3:0] rd_extra,
	input  wire   [3:0] bl,                 // 1, 2, 4 or 8
	input  wire  [15:0] refi,               // 0: REFI_DEF
	input  wire         emrs_en,
	input  wire  [12:0] emrs_val,
	input  wire  [25:0] wa_start,           // first word
	input  wire  [26:0] n_words,            // words in the region (a multiple of bl; 0 = none)
	input  wire   [6:0] pat_mask,
	input  wire   [7:0] passes,             // 0 = 1
	input  wire  [31:0] seed,
	// status
	output reg          busy,
	output reg          done,               // one cycle at the end of a run
	output reg    [2:0] cur_pat,
	output reg   [31:0] err_all,
	output reg   [31:0] err_c0, err_c1,
	output reg  [111:0] err_pat,            // 7 x 16 bits, saturating
	output reg   [15:0] dq_fail,
	output reg  [255:0] first_err,          // 4 x {pat[2:0], 3'd0, wa[25:0], exp[15:0], got[15:0]}
	output reg    [2:0] n_first,
	output reg   [31:0] words_wr, words_rd,
	output reg   [31:0] refreshes,
	output reg   [31:0] run_cycles,
	// the SDRAM pins
	output reg          SDRAM_CKE,
	output reg   [12:0] SDRAM_A,
	output reg    [1:0] SDRAM_BA,
	inout  wire  [15:0] SDRAM_DQ,
	output reg          SDRAM_DQML,
	output reg          SDRAM_DQMH,
	output reg          SDRAM_nCS,
	output reg          SDRAM_nRAS,
	output reg          SDRAM_nCAS,
	output reg          SDRAM_nWE
);

localparam [2:0] C_NOP = 3'b111, C_ACT = 3'b011, C_RD = 3'b101, C_WR = 3'b100, C_PRE = 3'b010, C_REF = 3'b001,
                 C_MRS = 3'b000;

localparam [3:0] S_IDLE = 4'd0, S_INIT = 4'd1, S_PALL = 4'd2, S_IREF = 4'd3, S_MRS = 4'd4, S_EMRS = 4'd5,
                 S_NEXT = 4'd6, S_BURST = 4'd7, S_RCD = 4'd8, S_DATA = 4'd9, S_RWAIT = 4'd10, S_PRE = 4'd11,
                 S_REF = 4'd12, S_WAIT = 4'd13, S_DONE = 4'd14;

// I/O registers
reg  [15:0] dq_o;
reg         dq_oe;
reg  [15:0] dq_in;
assign SDRAM_DQ = dq_oe ? dq_o : 16'hZZZZ;
always @(posedge clk) dq_in <= SDRAM_DQ;

reg   [3:0] st, st_ret;
reg  [23:0] wcnt;                 // the generic wait
reg   [4:0] ras_cnt;              // cycles since the last ACTIVE, saturating
reg  [15:0] refi_cnt;
reg         ref_due;
reg         chip;                 // the chip of a two-chip step
reg   [3:0] iref;
reg         wr_pass;              // this pass writes (else it reads)
reg   [7:0] pass_n;
reg   [6:0] mask_left;
reg  [25:0] wa;                   // the burst's first word
reg  [26:0] left;                 // words left in the pass
reg   [3:0] dcnt;                 // data words left to send in this burst
reg  [31:0] lfsr_w, lfsr_r;
reg  [25:0] ca;                   // the compare side's word address
reg  [31:0] rd_mark;              // markers: bit m set after edge L + m for a read word launched at edge L
reg   [3:0] rd_push;              // markers still to push after the READ's own
reg         b_chip;               // the open burst's chip and bank
reg   [1:0] b_bank;

wire [4:0]  rd_tap = {2'b00, t_cl} + {1'b0, rd_extra};
wire [15:0] refi_v = (refi == 16'd0) ? REFI_DEF[15:0] : refi;
wire [7:0]  passes_v = (passes == 8'd0) ? 8'd1 : passes;
wire [6:0]  mask_v = (pat_mask == 7'd0) ? 7'h3F : pat_mask;

function [31:0] lfsr_step(input [31:0] v);
	lfsr_step = v[0] ? ((v >> 1) ^ 32'hA3000000) : (v >> 1);
endfunction

function [15:0] pat_word(input [2:0] p, input [25:0] a, input [31:0] l);
	case (p)
		3'd0: pat_word = 16'h0001 << a[3:0];
		3'd1: pat_word = ~(16'h0001 << a[3:0]);
		3'd2: pat_word = a[15:0];
		3'd3: pat_word = a[25:10];
		3'd4: pat_word = l[15:0];
		3'd5: pat_word = ~a[15:0];
		default: pat_word = (a[0] ^ a[10]) ? 16'hAAAA : 16'h5555;
	endcase
endfunction

// the lowest pattern left in the mask
function [2:0] first_of(input [6:0] m);
	integer i;
	begin
		first_of = 3'd0;
		for (i = 6; i >= 0; i = i - 1) if (m[i]) first_of = i[2:0];
	end
endfunction

wire [31:0] seed_v = (seed == 32'd0) ? 32'hACE1_2468 : seed;

function [15:0] sat16(input [15:0] v);
	sat16 = (v == 16'hFFFF) ? v : v + 16'd1;
endfunction

task automatic cmd(input [2:0] c, input ch, input [1:0] ba, input [12:0] a);
	begin
		{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} <= c;
		SDRAM_nCS <= ch;
		SDRAM_BA  <= ba;
		SDRAM_A   <= a;
	end
endtask

wire [12:0] mrs_word = {3'b000, 1'b0, 2'b00, t_cl, 1'b0,
                        (bl == 4'd8) ? 3'd3 : (bl == 4'd4) ? 3'd2 : (bl == 4'd2) ? 3'd1 : 3'd0};

always @(posedge clk) begin
	done <= 1'b0;
	{SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} <= C_NOP;
	dq_oe <= 1'b0;
	dq_o <= pat_word(cur_pat, wa, lfsr_w);   // every edge, no reset: a plain register in the DQ pin's output buffer
	SDRAM_DQML <= 1'b0;
	SDRAM_DQMH <= 1'b0;
	if (ras_cnt != 5'd31) ras_cnt <= ras_cnt + 5'd1;
	// the compare side: markers shift every edge; a marker at the tap compares the word the pins carried
	rd_mark <= {rd_mark[30:0], (st == S_DATA && !wr_pass && !rst) || rd_push != 4'd0};
	if (rd_push != 4'd0) rd_push <= rd_push - 4'd1;
	if (rd_mark[rd_tap]) begin
		words_rd <= words_rd + 32'd1;
		if (dq_in !== pat_word(cur_pat, ca, lfsr_r)) begin   // !==: a bench's X is an error too
			if (err_all != 32'hFFFF_FFFF) err_all <= err_all + 32'd1;
			if (ca[25]) begin if (err_c1 != 32'hFFFF_FFFF) err_c1 <= err_c1 + 32'd1; end
			else begin if (err_c0 != 32'hFFFF_FFFF) err_c0 <= err_c0 + 32'd1; end
			err_pat[16 * cur_pat +: 16] <= sat16(err_pat[16 * cur_pat +: 16]);
			dq_fail <= dq_fail | (dq_in ^ pat_word(cur_pat, ca, lfsr_r));
			if (n_first != 3'd4) begin
				first_err[64 * n_first[1:0] +: 64] <= {cur_pat, 3'd0, ca, pat_word(cur_pat, ca, lfsr_r), dq_in};
				n_first <= n_first + 3'd1;
			end
		end
		ca <= ca + 26'd1;
		lfsr_r <= lfsr_step(lfsr_r);
	end
	if (busy) run_cycles <= run_cycles + 32'd1;
	if (refi_cnt != 16'd0) refi_cnt <= refi_cnt - 16'd1;
	else begin refi_cnt <= refi_v; ref_due <= busy; end

	if (rst) begin
		st <= S_IDLE; busy <= 1'b0; SDRAM_CKE <= 1'b0; SDRAM_nCS <= 1'b0; SDRAM_A <= 13'd0; SDRAM_BA <= 2'd0;
		rd_mark <= 32'd0; rd_push <= 4'd0; ref_due <= 1'b0; refi_cnt <= 16'd0; cur_pat <= 3'd0;
		err_all <= 32'd0; err_c0 <= 32'd0; err_c1 <= 32'd0; err_pat <= 112'd0; dq_fail <= 16'd0;
		first_err <= 256'd0; n_first <= 3'd0; words_wr <= 32'd0; words_rd <= 32'd0; refreshes <= 32'd0;
		run_cycles <= 32'd0; mask_left <= 7'd0; pass_n <= 8'd0; wr_pass <= 1'b0; wa <= 26'd0;
		left <= 27'd0; dcnt <= 4'd0; lfsr_w <= 32'd0; lfsr_r <= 32'd0; ca <= 26'd0; chip <= 1'b0; iref <= 4'd0;
		wcnt <= 24'd0; st_ret <= S_IDLE; b_chip <= 1'b0; b_bank <= 2'd0; ras_cnt <= 5'd0;
	end
	else case (st)
		S_IDLE: if (start) begin
			busy <= 1'b1;
			err_all <= 32'd0; err_c0 <= 32'd0; err_c1 <= 32'd0; err_pat <= 112'd0; dq_fail <= 16'd0;
			first_err <= 256'd0; n_first <= 3'd0; words_wr <= 32'd0; words_rd <= 32'd0; refreshes <= 32'd0;
			run_cycles <= 32'd0; ref_due <= 1'b0; refi_cnt <= refi_v;
			mask_left <= mask_v; cur_pat <= first_of(mask_v); pass_n <= 8'd0; wr_pass <= 1'b1;
			SDRAM_CKE <= 1'b1;
			wcnt <= INIT_CYC[23:0];
			st <= S_INIT;
		end
		S_INIT: if (wcnt != 24'd0) wcnt <= wcnt - 24'd1; else begin chip <= 1'b0; st <= S_PALL; end
		S_PALL: begin   // PRECHARGE ALL, each chip, then tRP
			cmd(C_PRE, chip, 2'd0, 13'h0400);
			chip <= ~chip;
			wcnt <= {20'd0, t_rp};
			st_ret <= chip ? S_IREF : S_PALL;
			iref <= 4'd0;
			st <= S_WAIT;
		end
		S_IREF: begin   // eight REFRESH each chip, tRFC after each
			cmd(C_REF, chip, 2'd0, 13'd0);
			chip <= ~chip;
			wcnt <= {20'd0, t_rfc};
			if (chip) iref <= iref + 4'd1;
			st_ret <= (chip && iref == 4'd7) ? S_MRS : S_IREF;
			st <= S_WAIT;
		end
		S_MRS: begin
			cmd(C_MRS, chip, 2'b00, mrs_word);
			chip <= ~chip;
			wcnt <= {20'd0, t_mrd};
			st_ret <= chip ? (emrs_en ? S_EMRS : S_NEXT) : S_MRS;
			st <= S_WAIT;
		end
		S_EMRS: begin
			cmd(C_MRS, chip, 2'b10, emrs_val);
			chip <= ~chip;
			wcnt <= {20'd0, t_mrd};
			st_ret <= chip ? S_NEXT : S_EMRS;
			st <= S_WAIT;
		end
		S_NEXT: begin   // a pass starts: (cur_pat, wr_pass) chosen by S_DONE, or by the start
			wa <= wa_start;
			left <= n_words;
			ca <= wa_start;
			lfsr_w <= seed_v;
			lfsr_r <= seed_v;
			st <= S_BURST;
		end
		S_BURST: begin
			if (ref_due) begin
				ref_due <= 1'b0;
				chip <= 1'b0;
				st <= S_REF;
			end
			else if (left == 27'd0) st <= S_DONE;
			else begin
				cmd(C_ACT, wa[25], wa[11:10], wa[24:12]);
				b_chip <= wa[25];
				b_bank <= wa[11:10];
				ras_cnt <= 5'd0;
				wcnt <= (t_rcd > 4'd1) ? {20'd0, t_rcd - 4'd2} : 24'd0;
				st <= (t_rcd > 4'd1) ? S_RCD : S_DATA;
			end
		end
		S_RCD: if (wcnt != 24'd0) wcnt <= wcnt - 24'd1; else st <= S_DATA;
		S_DATA: begin   // the READ or WRITE command; a write's data starts in its cycle
			if (wr_pass) begin
				cmd(C_WR, wa[25], wa[11:10], {3'b000, wa[9:0]});
				dq_oe <= 1'b1;
				lfsr_w <= lfsr_step(lfsr_w);
				words_wr <= words_wr + 32'd1;
				dcnt <= bl - 4'd1;
				wa <= wa + 26'd1;
				st <= S_RWAIT;
			end
			else begin
				cmd(C_RD, wa[25], wa[11:10], {3'b000, wa[9:0]});
				rd_push <= bl - 4'd1;
				wa <= wa + {22'd0, bl};
				dcnt <= 4'd0;
				st <= S_RWAIT;
			end
			left <= left - {23'd0, bl};
			wcnt <= {20'd0, t_wr};
		end
		S_RWAIT: begin  // a write's remaining words, then tWR; a read waits for its last compare
			if (dcnt != 4'd0) begin
				dq_oe <= 1'b1;
				lfsr_w <= lfsr_step(lfsr_w);
				words_wr <= words_wr + 32'd1;
				wa <= wa + 26'd1;
				dcnt <= dcnt - 4'd1;
			end
			else if (wr_pass ? (wcnt == 24'd0) : (rd_push == 4'd0 && rd_mark == 32'd0)) st <= S_PRE;
			else if (wcnt != 24'd0) wcnt <= wcnt - 24'd1;
		end
		S_PRE: if (ras_cnt >= {1'b0, t_ras}) begin
			cmd(C_PRE, b_chip, b_bank, 13'd0);
			wcnt <= {20'd0, t_rp};
			st_ret <= S_BURST;
			st <= S_WAIT;
		end
		S_REF: begin
			cmd(C_REF, chip, 2'd0, 13'd0);
			refreshes <= refreshes + 32'd1;
			chip <= ~chip;
			wcnt <= {20'd0, t_rfc};
			st_ret <= chip ? S_BURST : S_REF;
			st <= S_WAIT;
		end
		S_WAIT: if (wcnt > 24'd1) wcnt <= wcnt - 24'd1; else st <= st_ret;
		S_DONE: begin   // the pass is over: the next pass, the next pattern, or the end
			if (wr_pass) begin wr_pass <= 1'b0; st <= S_NEXT; end
			else if (pass_n + 8'd1 < passes_v) begin pass_n <= pass_n + 8'd1; wr_pass <= 1'b1; st <= S_NEXT; end
			else if ((mask_left & ~(7'd1 << cur_pat)) != 7'd0) begin
				mask_left <= mask_left & ~(7'd1 << cur_pat);
				cur_pat <= first_of(mask_left & ~(7'd1 << cur_pat));
				pass_n <= 8'd0;
				wr_pass <= 1'b1;
				st <= S_NEXT;
			end
			else begin busy <= 1'b0; done <= 1'b1; SDRAM_CKE <= 1'b0; st <= S_IDLE; end   // CKE low until the next init
		end
		default: st <= S_IDLE;
	endcase
end

endmodule

`default_nettype wire
