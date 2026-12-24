// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_disk_sys.sv -- part of the DE25-Nano framework (sys/de25)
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

// The disk lane's clk_sys half (docs/DE25-DISK.md, "The files"): picks a slot, holds its request, plays or reads
// its buffer. Every code but 0 on t_lane gets exactly one answer (a_go), whatever the state.

module de25_disk_sys #(
	parameter integer    VDNUM = 1,
	parameter integer    WIDE  = 0,
	parameter      [2:0] BLKSZ = 3'd2,
	parameter     [31:0] GAP   = 32'd4,   // clocks between two write strobes, 3-15
	parameter     [31:0] WGAP  = 32'd8    // clocks an address stays: sd_buff_din may answer WGAP - 2 clocks after it, 3-31
)
(
	input  wire                     clk_sys,

	// the core's slots
	input  wire              [31:0] sd_lba[VDNUM],
	input  wire               [5:0] sd_blk_cnt[VDNUM],
	input  wire         [VDNUM-1:0] sd_rd,
	input  wire         [VDNUM-1:0] sd_wr,
	output wire         [VDNUM-1:0] sd_ack,
	output wire [(WIDE ? 12 : 13):0] sd_buff_addr,
	output wire [(WIDE ? 15 : 7):0] sd_buff_dout,
	input  wire [(WIDE ? 15 : 7):0] sd_buff_din[VDNUM],
	output wire                     sd_buff_wr,

	// the link inside hps_io: the requests it may see, its transfer, its mount strobe
	output wire         [VDNUM-1:0] l_rd,
	output wire         [VDNUM-1:0] l_wr,
	input  wire         [VDNUM-1:0] l_ack,
	input  wire [(WIDE ? 12 : 13):0] l_addr,
	input  wire [(WIDE ? 15 : 7):0] l_dout,
	input  wire                     l_buff_wr,
	input  wire         [VDNUM-1:0] l_mounted,

	// the link's own words, and the reply to GET_SDSTAT while a cut transfer waits
	input  wire                     io_enable,
	input  wire                     io_strobe,
	input  wire              [15:0] io_din,
	output wire                     reply_v,
	output wire              [15:0] reply,

	input  wire              [36:0] t_lane,
	output wire              [86:0] f_lane
);

localparam integer DW = WIDE ? 15 : 7;
localparam integer AW = WIDE ? 12 : 13;
localparam integer VLAST_I = VDNUM - 1;
localparam   [3:0] VLAST  = VLAST_I[3:0];
localparam   [1:0] SLAST  = WIDE ? 2'd1 : 2'd3;    // a word's last strobe
localparam   [7:0] SETTLE = 8'd63;                 // a request holds still for 64 clocks before it is posted
localparam   [7:0] LEAD   = 8'd31;                 // the acknowledge's rise to the first address or strobe
localparam   [7:0] TRAIL  = 8'd31;                 // the last strobe to the acknowledge's fall
localparam   [7:0] HOLD   = 8'd128;                // a served slot is not looked at: a core may drop its request late

generate
	if (VDNUM < 1 || VDNUM > 10) begin : g_vdnum
		ocram_disk_needs_VDNUM_1_to_10 guard();
	end
	if (GAP < 3 || GAP > 15 || WGAP < 3 || WGAP > 31) begin : g_gap
		ocram_disk_unservable_gap guard();
	end
endgenerate

// one bit a state: sd_ack may be sampled on another clock, so its gates come straight from registers
localparam [7:0] S_OFF   = 8'h01,      // the link has the slots
                 S_SCAN  = 8'h02,      // looking for a request
                 S_SET   = 8'h04,      // one found: it must hold still
                 S_WAIT  = 8'h08,      // posted: the host's answer is awaited, the acknowledge is low
                 S_READ  = 8'h10,      // host to core
                 S_WRITE = 8'h20,      // core to host
                 S_TRAIL = 8'h40,      // the acknowledge's last clocks
                 S_CUT   = 8'h80;      // the lane died in a transfer: the link finishes it under the same acknowledge

localparam [2:0] C_HEAD = 3'd1,        // an answer begins or goes on: its tag in d[19:16]
                 C_SKIP = 3'd2,        // the host has no answer now: go on to the other slots
                 C_DATA = 3'd3,        // a read's word, first byte in [7:0]
                 C_LAST = 3'd4,        // its last one
                 C_PULL = 3'd5,        // a write's next word is asked for
                 C_WEND = 3'd6;        // the host has the whole write

reg          [7:0] st = S_OFF;
reg          [3:0] slot = 4'd0;        // the slot looked at, or served
reg                ph = 1'b0;          // live_q is slot's
reg         [39:0] live_q = 40'd0;     // slot's request now: {wr, rd, blk_cnt, lba}
reg         [39:0] rq = 40'd0;         // the request held
reg          [3:0] tag = 4'd0;         // counts the requests posted, across binds and sessions
reg          [7:0] tmr = 8'd0;
reg          [7:0] hold = 8'd0;
reg          [3:0] hslot = 4'd0;       // the slot served last
reg    [VDNUM-1:0] skip = {VDNUM{1'b0}};   // slots the host had no answer for
reg         [15:0] tick = 16'd0;       // its wrap forgets skip
reg    [VDNUM-1:0] ack_v = {VDNUM{1'b0}};
reg         [AW:0] adr = {(AW+1){1'b0}};
reg         [DW:0] dout_q = {(DW+1){1'b0}};
reg         [DW:0] din_q = {(DW+1){1'b0}};
reg                wr_q = 1'b0;
reg                dn = 1'b0;          // the strobe at adr has gone out
reg                wp = 1'b0;          // it goes out in the next clock
reg                fin = 1'b0;         // the answer's last strobe is out or in wp
reg         [31:0] sh = 32'd0;         // the word being strobed, or put together
reg                sv = 1'b0;          // sh has strobes left (read)
reg                sl = 1'b0;          // sh is the last word
reg          [1:0] sn = 2'd0;
reg                have = 1'b0;        // a word waits in d
reg                hlast = 1'b0;
reg                full = 1'b0;        // sh is a whole word (write)
reg                pull = 1'b0;        // it is asked for
reg                seen = 1'b0;        // CUT: the link's transfer has begun
reg                a_go = 1'b0, a_ok = 1'b0, rq_go = 1'b0;
reg                rep_v = 1'b0;
reg          [2:0] rep_n = 3'd0;
reg         [15:0] rep_q = 16'd0;

wire        [31:0] w_d  = t_lane[31:0];
wire         [2:0] code = t_lane[34:32];
wire               en   = t_lane[35];
wire               go   = t_lane[36] & en;         // bound: new requests may be taken

wire               off   = st[0];
wire               cut   = st[7];
wire               own   = ~st[0] & ~st[7];
wire               tz    = tmr == 8'd0;
wire               want  = live_q[39] | live_q[38];
wire               same  = live_q == rq;
wire               is_wr = rq[39] & ~rq[38];       // both up is a read, as the host has it on the link
wire               tagm  = w_d[19:16] == tag;
wire         [3:0] nslot = (slot == VLAST) ? 4'd0 : slot + 4'd1;
wire        [15:0] onehot = 16'd1 << slot;
wire               begin_ok = st == S_WAIT && go && same && tagm;
wire               ld    = sv && tz && !wp;        // the next strobe's address and data

// CUT: a strobe the lane already played is not played again
wire               fresh = l_addr > adr || (l_addr == adr && !dn);

assign l_rd         = sd_rd & {VDNUM{off}};
assign l_wr         = sd_wr & {VDNUM{off}};
assign sd_ack       = (l_ack & {VDNUM{off}}) | ack_v;
assign sd_buff_addr = own ? adr : l_addr;
assign sd_buff_dout = own ? dout_q : l_dout;
assign sd_buff_wr   = own ? wr_q : l_buff_wr & (off | (l_ack[slot] & fresh));
assign reply_v      = rep_v;
assign reply        = rep_q;
assign f_lane       = {BLKSZ, own, sh, a_ok, a_go, tag, rq[39:38], slot, rq[37:32], rq[31:0], rq_go};

always @(posedge clk_sys) begin
	live_q <= {sd_wr[slot], sd_rd[slot], sd_blk_cnt[slot], sd_lba[slot]};
	din_q  <= sd_buff_din[slot];
	a_go   <= 1'b0;
	a_ok   <= 1'b0;
	rq_go  <= 1'b0;
	wr_q   <= 1'b0;
	if (!tz) tmr <= tmr - 8'd1;
	if (hold != 8'd0) hold <= hold - 8'd1;
	tick <= tick + 16'd1;
	if (tick == 16'd0) skip <= {VDNUM{1'b0}};

	// the answers; a word or a pull that has to wait is answered below
	case (code)
		C_HEAD: begin a_go <= 1'b1; a_ok <= begin_ok || (st == S_READ && en && !fin && tagm); end
		C_SKIP: begin a_go <= 1'b1; a_ok <= begin_ok; end
		C_DATA, C_LAST:
			if (st == S_READ && en) begin have <= 1'b1; hlast <= code == C_LAST; end
			else a_go <= 1'b1;
		C_PULL:
			if (st == S_WRITE && en) pull <= 1'b1;
			else a_go <= 1'b1;
		C_WEND: begin a_go <= 1'b1; a_ok <= 1'b1; end
		default: ;
	endcase
	if (have && st != S_READ) begin have <= 1'b0; a_go <= 1'b1; end
	if (pull && st != S_WRITE) begin pull <= 1'b0; a_go <= 1'b1; end

	case (st)
	S_OFF: begin
		skip <= {VDNUM{1'b0}};
		hold <= 8'd0;
		ph   <= 1'b0;
		seen <= 1'b0;
		if (go && !io_enable && l_ack == {VDNUM{1'b0}}) st <= S_SCAN;
	end
	S_SCAN:
		if (!go) st <= S_OFF;
		else if (!ph) ph <= 1'b1;
		else if (want && !skip[slot] && !(hold != 8'd0 && slot == hslot)) begin
			rq  <= live_q;
			tmr <= SETTLE;
			st  <= S_SET;
		end
		else begin slot <= nslot; ph <= 1'b0; end
	S_SET:
		if (!go) st <= S_OFF;
		else if (!want) begin slot <= nslot; ph <= 1'b0; st <= S_SCAN; end
		else if (!same) begin rq <= live_q; tmr <= SETTLE; end
		else if (tz) begin tag <= tag + 4'd1; rq_go <= 1'b1; st <= S_WAIT; end
	S_WAIT:
		if (!go) st <= S_OFF;
		else if (!want) begin slot <= nslot; ph <= 1'b0; st <= S_SCAN; end
		else if (!same) begin rq <= live_q; tmr <= SETTLE; st <= S_SET; end
		else if (code == C_SKIP && tagm) begin
			skip[slot] <= 1'b1;
			slot <= nslot; ph <= 1'b0; st <= S_SCAN;
		end
		else if (code == C_HEAD && tagm) begin
			ack_v <= onehot[VDNUM-1:0];
			adr   <= {(AW+1){1'b0}};
			sn    <= 2'd0;
			dn    <= 1'b0; wp <= 1'b0; fin <= 1'b0; sv <= 1'b0; full <= 1'b0;
			tmr   <= LEAD;
			st    <= is_wr ? S_WRITE : S_READ;
		end
	S_READ:
		if (!en && !wr_q) st <= S_CUT;                  // not in a strobe: its address stays a clock longer
		else begin
			if (ld) begin
				dout_q <= sh[DW:0];
				sh     <= sh >> (DW + 1);
				sn     <= sn + 2'd1;
				if (dn && ~&adr) adr <= adr + 1'd1;     // it stops at the top, as hps_io's does
				dn     <= 1'b0;
				wp     <= 1'b1;
				if (sn == SLAST) begin sv <= 1'b0; fin <= sl; end
			end
			if (wp) begin
				wr_q <= 1'b1;
				dn   <= 1'b1;
				wp   <= 1'b0;
				tmr  <= GAP[7:0] - 8'd2;
				if (fin) begin tmr <= TRAIL; st <= S_TRAIL; end
			end
			if (have && !sv) begin
				sh    <= w_d;
				sv    <= 1'b1;
				sl    <= hlast;
				sn    <= 2'd0;
				have  <= 1'b0;
				a_go  <= 1'b1;
				a_ok  <= 1'b1;
			end
		end
	S_WRITE:
		if (!en) st <= S_CUT;
		else begin
			if (!full && tz) begin
				sh  <= {din_q, sh[31:DW+1]};
				sn  <= sn + 2'd1;
				if (sn == SLAST) begin full <= 1'b1; sn <= 2'd0; end
				if (~&adr) adr <= adr + 1'd1;
				tmr <= WGAP[7:0] - 8'd1;
			end
			if (full && pull) begin full <= 1'b0; pull <= 1'b0; a_go <= 1'b1; a_ok <= 1'b1; end
			if (code == C_WEND) begin tmr <= TRAIL; st <= S_TRAIL; end
		end
	S_TRAIL:
		if (tz) begin
			ack_v <= {VDNUM{1'b0}};
			hold  <= HOLD;
			hslot <= slot;
			slot  <= nslot;
			ph    <= 1'b0;
			st    <= S_SCAN;
		end
	S_CUT: begin
		// it ends with the link's transfer, or with a mount: an old write must not reach a new image
		if (l_ack[slot]) seen <= 1'b1;
		if (l_mounted[slot] || (seen && !l_ack[slot])) begin
			ack_v <= {VDNUM{1'b0}};
			st    <= S_OFF;
		end
	end
	default: st <= S_OFF;
	endcase
end

// GET_SDSTAT (0x16) in CUT shows the held request and no other, word for word as hps_io shows one.
always @(posedge clk_sys) begin
	if (!io_enable) begin
		rep_v <= 1'b0;
		rep_n <= 3'd0;
		rep_q <= 16'd0;
	end
	else if (io_strobe) begin
		if (~&rep_n) rep_n <= rep_n + 3'd1;
		rep_q <= 16'd0;
		if (rep_n == 3'd0) begin
			rep_v <= cut && io_din == 16'h0016;
			if (cut && io_din == 16'h0016) rep_q <= {1'b1, rq[37:32], BLKSZ, slot, rq[39:38]};
		end
		else if (rep_n == 3'd2) rep_q <= rq[15:0];
		else if (rep_n == 3'd3) rep_q <= rq[31:16];
	end
end

endmodule

`default_nettype wire
`endif
