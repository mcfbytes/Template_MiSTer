// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_disk_ring.sv -- part of the DE25-Nano framework (sys/de25)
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

// The disk lane's half on the mailbox's clock: ring 4's reader on consumer port 1, and the lane's EVT records
// (docs/DE25-DISK.md, "Records"). A record that is not the open request's is skipped by its length.

module de25_disk_ring
(
	input  wire        clk,

	// the master's session
	input  wire        s_live,
	input  wire        s_tick,
	input  wire        evt_stop,
	output wire        c_bound,          // C_BIND bit 3
	output wire        c_idle,           // no word is out to the clk_sys half
	output reg         c_fault = 1'b0,   // one cycle: ring 4 stopped on a fault
	output wire        c_mid,            // a DSEG is part-played

	// consumer port 1
	output reg         c_req = 1'b0,
	output reg         c_we = 1'b0,
	output reg  [15:0] c_off = 16'd0,
	output wire [31:0] c_wdata,
	input  wire        c_grant,
	input  wire        c_done,
	input  wire        c_ok,
	input  wire [31:0] c_rdata,

	// the record source (ocram_evt_wr's bundle), the EVT ring's tail and the open record's head
	output wire        r_post,
	output wire [31:0] r_hdr,
	output wire        r_wv,
	output wire [31:0] r_wd,
	input  wire        r_start,
	input  wire        r_wtake,
	input  wire        r_pub,
	input  wire [15:0] e_tail,
	input  wire [15:0] e_head_nx,

	// the crossing
	output wire        hen_d,            // the enable and the bind level, before their registers
	output wire        bind_d,
	input  wire        on_b,             // the clk_sys half has the slots
	input  wire  [2:0] blksz,            // hps_io's BLKSZ, a constant
	output wire        x_go,
	output wire [34:0] x_d,              // {code, d}
	input  wire        b_v,
	input  wire [32:0] b_q,              // {ok, d}
	input  wire        q_v,
	input  wire [47:0] q_q               // {tag, wr, rd, slot, blk_cnt, lba}
);

localparam [15:0] H_SECTOR = 16'h000C;
localparam [15:0] H_IDX4   = 16'h0020;
localparam [15:0] C_IDX4   = 16'h00A0;
localparam [15:0] DSK_BASE = 16'h7000;
localparam [15:0] DSK_WORDS = 16'd8192;

generate
	if (DSK_BASE + DSK_WORDS * 4 > 16'hF000) begin : g_span
		ocram_disk_span_above_0xF000 guard();
	end
	if (H_SECTOR >= 16'h0100 || H_IDX4 >= 16'h0100 || C_IDX4 >= 16'h0100) begin : g_ctrl
		ocram_disk_control_constant_above_0xFF guard();
	end
endgenerate

localparam [2:0] C_HEAD = 3'd1, C_SKIP = 3'd2, C_DATA = 3'd3, C_LAST = 3'd4, C_PULL = 3'd5, C_WEND = 3'd6;
localparam [2:0] R_IDLE = 3'd0, R_SECT = 3'd1, R_HEAD = 3'd2, R_HDR = 3'd3, R_DEC = 3'd4, R_ANS = 3'd5,
                 R_PLAY = 3'd6, R_TAIL = 3'd7;
localparam [2:0] E_IDLE = 3'd0, E_STAT = 3'd1, E_LBA = 3'd2, E_DPUB = 3'd3, E_SEG = 3'd4, E_WORDS = 3'd5,
                 E_WPUB = 3'd6, E_DRAIN = 3'd7;

// the reader
reg   [2:0] rs = R_IDLE;
reg  [31:0] nx = 32'd0;                // the last word read
reg         dv = 1'b0, dok = 1'b0;     // the bus answered in the last cycle
reg   [2:0] bad = 3'd0;                // non-OKAY answers in a row
reg         stop = 1'b0;               // ring 4 stopped on a fault this session
reg         ask = 1'b0;                // H_SECTOR bit 3
reg         due_s = 1'b0, due_h = 1'b0;
reg   [6:0] fast = 7'd0;
reg  [15:0] tail = 16'd0, avail = 16'd0;
reg  [15:0] len = 16'd0;
reg         last = 1'b0;
reg  [13:0] k = 14'd0;                 // the next word to read, 1..len
reg         nx_v = 1'b0;               // nx is a word to play
reg         rd_out = 1'b0;             // its read is out
reg         out = 1'b0;                // a word is out to clk_sys
// the source
reg   [2:0] est = E_IDLE;
reg  [47:0] rec = 48'd0;               // the newest request
reg         q_new = 1'b0;              // q_q is newer than rec
reg         dq = 1'b0;                 // rec's DREQ is owed
reg         open = 1'b0;               // rec may still be answered
reg         wgo = 1'b0;                // its write has begun
reg   [7:0] ru = 8'd0;                 // the write's words left, in 32s
reg   [7:0] wn = 8'd0;                 // the segment's words left
reg         wd_v = 1'b0;               // b_q holds a write word
reg         pl = 1'b0, we = 1'b0;      // a pull, the write's end, are owed to clk_sys
reg         wend = 1'b0;               // the write's end is out
reg  [15:0] tgt = 16'd0;               // the EVT head past its last segment
reg         nop = 1'b0;                // that segment's head did not land: an empty one is owed, to store it again

wire        ses   = s_live && !evt_stop;
wire        rec_wr = rec[43] & ~rec[42];           // as Main: both up is a read
wire [16:0] rlen  = {1'b0, nx[15:0]} + 17'd1;
wire        ours  = open && nx[19:16] == rec[47:44] && nx[22:20] == 3'd0;
wire        is_seg  = ours && !rec_wr && nx[31:24] == 8'h12 && nx[15:0] != 16'd0;
wire        is_skip = ours && !nx[23] && nx[31:24] == 8'h13 && nx[15:0] == 16'd0;
wire        is_take = ours && !nx[23] && rec_wr && nx[31:24] == 8'h14 && nx[15:0] == 16'd0;
wire        mine  = is_seg | is_skip | is_take;
wire [15:0] widx  = tail + {2'd0, k};
wire [15:0] hoff  = DSK_BASE + ((tail & (DSK_WORDS - 16'd1)) << 2);
wire [15:0] woff  = DSK_BASE + ((widx & (DSK_WORDS - 16'd1)) << 2);
wire [15:0] gap   = nx[15:0] - tail;
wire [15:0] ntail = tail + len + 16'd1;

wire        x_dec  = rs == R_DEC && rlen <= {1'b0, avail} && mine && !out;
wire        x_play = rs == R_PLAY && nx_v && !out;
wire        x_wr   = (pl | we) && !out;
wire [16:0] sum_u  = ({11'd0, rec[37:32]} + 17'd1) << blksz;   // the write's 32-word units, 128 at most

wire        ld     = (q_new | q_v) && est == E_IDLE && !r_start && !wgo;
wire        lseg   = ru <= 8'd4;
wire  [7:0] swords = lseg ? {ru[2:0], 5'd0} : 8'd128;
wire [15:0] drain  = e_tail - tgt;

assign x_go    = x_dec | x_play | x_wr;
assign x_d     = {x_dec  ? (is_skip ? C_SKIP : C_HEAD) :
                  x_play ? ((last && k > len[13:0]) ? C_LAST : C_DATA) :
                  we     ? C_WEND : C_PULL, nx};
assign c_wdata = {16'd0, tail};
assign c_idle  = !out;
assign c_mid   = rs == R_PLAY;
assign c_bound = on_b && s_live;
// a write goes on without ring 4, so a fault there drops the lane only once the source is idle
assign hen_d   = ses && !(stop && est == E_IDLE && !wgo);
assign bind_d  = hen_d && ask && !stop;

assign r_post  = (est == E_IDLE && dq) || (est == E_SEG && wd_v) || (est == E_DRAIN && nop);
assign r_hdr   = (est == E_IDLE) ? {8'h2B, 4'd0, rec[47:44], 16'd2} :
                 (est == E_DRAIN) ? {8'h2C, 4'd0, rec[47:44], 16'd0} :
                                   {8'h2C, lseg, 3'd0, rec[47:44], 8'd0, swords};
assign r_wv    = est == E_STAT || est == E_LBA || (est == E_WORDS && wd_v);
assign r_wd    = (est == E_STAT) ? {16'd0, 1'b1, rec[37:32], blksz, rec[41:38], rec[43:42]} :
                 (est == E_LBA)  ? rec[31:0] : b_q[31:0];

always @(posedge clk) begin
	c_fault <= 1'b0;
	dv      <= c_done;
	dok     <= c_ok;
	if (c_done && !c_we) nx <= c_rdata;
	if (c_grant) c_req <= 1'b0;
	if (b_v) out <= 1'b0;
	if (x_go) out <= 1'b1;

	fast <= fast + 7'd1;
	if (s_tick) begin due_s <= 1'b1; due_h <= 1'b1; end
	else if (open && fast == 7'd0) due_h <= 1'b1;    // an answer is due: look every 128 clocks

	///////////////////////////////  the reader  ///////////////////////////////
	if (dv && !dok) begin
		// made again, seven times in a row at most; the eighth stops the ring
		if (bad == 3'd7) begin c_fault <= 1'b1; stop <= 1'b1; nx_v <= 1'b0; rs <= R_IDLE; end
		else begin bad <= bad + 3'd1; c_req <= 1'b1; end
	end
	else begin
		if (dv) bad <= 3'd0;
		case (rs)
		R_IDLE:
			if (stop) c_req <= 1'b0;                         // until the next hello
			else if (due_s) begin
				due_s <= 1'b0;
				c_req <= 1'b1; c_we <= 1'b0; c_off <= H_SECTOR;
				rs   <= R_SECT;
			end
			else if (avail != 16'd0) begin
				c_req <= 1'b1; c_we <= 1'b0; c_off <= hoff;
				rs   <= R_HDR;
			end
			else if (due_h) begin
				due_h <= 1'b0;
				c_req <= 1'b1; c_we <= 1'b0; c_off <= H_IDX4;
				rs   <= R_HEAD;
			end
		R_SECT: if (dv) begin ask <= nx[3]; rs <= R_IDLE; end
		R_HEAD: if (dv) begin
			if (gap > DSK_WORDS) begin c_fault <= 1'b1; stop <= 1'b1; end
			else avail <= gap;
			rs <= R_IDLE;
		end
		R_HDR: if (dv) rs <= R_DEC;
		R_DEC: begin
			len  <= nx[15:0];
			last <= nx[23];
			k    <= 14'd1;
			if (rlen > {1'b0, avail}) begin c_fault <= 1'b1; stop <= 1'b1; rs <= R_IDLE; end
			else if (!mine) rs <= R_TAIL;
			else if (!out) rs <= R_ANS;
		end
		R_ANS: if (b_v) begin
			if (!b_q[32]) rs <= R_TAIL;                  // the request has gone: the record is skipped
			else if (len != 16'd0) begin nx_v <= 1'b0; rd_out <= 1'b0; rs <= R_PLAY; end
			else begin
				open <= 1'b0;
				wgo  <= rec_wr && nx[31:24] == 8'h14;
				rs  <= R_TAIL;
			end
		end
		R_PLAY: begin
			// the next word is read while this one plays
			if (x_play) nx_v <= 1'b0;
			if (dv) begin nx_v <= 1'b1; rd_out <= 1'b0; k <= k + 14'd1; end
			else if (!nx_v && !rd_out && k <= len[13:0]) begin
				c_req <= 1'b1; c_we <= 1'b0; c_off <= woff;
				rd_out <= 1'b1;
			end
			else if (!nx_v && !rd_out && !out) begin
				if (last) open <= 1'b0;
				rs <= R_TAIL;
			end
		end
		R_TAIL:
			// first the tail, then its store, then the store's answer
			if (len != 16'hFFFF) begin
				tail  <= ntail;
				avail <= avail - len - 16'd1;
				len   <= 16'hFFFF;
				c_req <= 1'b1; c_we <= 1'b1; c_off <= C_IDX4;
			end
			else if (dv) rs <= R_IDLE;
		default: rs <= R_IDLE;
		endcase
	end

	///////////////////////////////  the source  ///////////////////////////////
	q_new <= (q_new | q_v) && !ld;
	if (ld) begin
		rec  <= q_q;
		dq   <= 1'b1;
		open <= 1'b1;
	end
	if (pl | we) begin
		if (!out) begin
			if (we) begin we <= 1'b0; wend <= 1'b1; end
			else pl <= 1'b0;
		end
	end

	case (est)
	E_IDLE:
		if (r_start) begin dq <= 1'b0; est <= E_STAT; end
		else if (wgo) begin
			ru  <= (sum_u > 17'd128) ? 8'd128 : sum_u[7:0];
			pl  <= 1'b1;
			est <= E_SEG;
		end
	E_STAT: if (r_wtake) est <= E_LBA;
	E_LBA:  if (r_wtake) est <= E_DPUB;
	E_DPUB: if (r_pub) begin est <= E_IDLE; dq <= !c_ok; end   // the head did not land: once more
	E_SEG: begin
		if (b_v && b_q[32]) wd_v <= 1'b1;
		wn <= swords;
		if (r_start) est <= E_WORDS;
	end
	E_WORDS: begin
		if (b_v && b_q[32]) wd_v <= 1'b1;
		if (r_wtake) begin
			wd_v <= 1'b0;
			wn   <= wn - 8'd1;
			if (!(lseg && wn == 8'd1)) pl <= 1'b1;        // the next word, of this segment or the next
			if (wn == 8'd1) est <= E_WPUB;
		end
	end
	E_WPUB: begin
		if (b_v && b_q[32]) wd_v <= 1'b1;
		if (r_pub) begin
			tgt <= e_head_nx;
			nop <= lseg && !c_ok;
			ru  <= ru - 8'd4;
			est <= lseg ? E_DRAIN : E_SEG;
		end
	end
	E_DRAIN: begin
		if (r_start) nop <= 1'b0;
		else if (r_pub && !c_ok) nop <= 1'b1;
		// the core's acknowledge falls only once the host's tail has passed the last segment
		if (wend) begin
			if (b_v) begin wend <= 1'b0; wgo <= 1'b0; est <= E_IDLE; end
		end
		else if (!we && !drain[15]) we <= 1'b1;
	end
	default: est <= E_IDLE;
	endcase

	// off the bind an unposted request, and an unanswered one, are void
	if (!on_b && est == E_IDLE && !r_start && !ld) begin dq <= 1'b0; open <= 1'b0; end

	if (!ses) begin
		// out stays: the clk_sys half still answers the word it has
		rs <= R_IDLE; dv <= 1'b0; bad <= 3'd0; c_req <= 1'b0;
		ask <= 1'b0; due_s <= 1'b1; due_h <= 1'b1;
		avail <= 16'd0; nx_v <= 1'b0; rd_out <= 1'b0;
		est <= E_IDLE; q_new <= 1'b0; dq <= 1'b0; open <= 1'b0; wgo <= 1'b0;
		wd_v <= 1'b0; pl <= 1'b0; we <= 1'b0; wend <= 1'b0; nop <= 1'b0;
	end
	if (!s_live) begin tail <= 16'd0; stop <= 1'b0; end
end

endmodule

`default_nettype wire
`endif
