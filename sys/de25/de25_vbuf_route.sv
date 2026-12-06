// de25_vbuf_route.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// The scaler's memory port (ascal's Avalon side, 16-byte words) in front of two memories (MISTER_DE25_DDRAM2_FB):
// A, the HPS's (ddr_axi4 on F2SDRAM: the scaler's scratch and the surfaces Main draws), and B, the fabric-side
// LPDDR4 (de25_lp4b: a framebuffer the core draws through DDRAM2).
//  - A write goes to A: the scaler writes only its scratch.
//  - A read goes to B when `core_fb` is 1 and its first word is outside the scratch [SCR_LO, SCR_HI) (word
//    addresses); otherwise to A. core_fb is taken only in a cycle with no read held, so a held read keeps its side.
//  - Read words come back from one side at a time: a read for the other side waits (waitrequest) until every
//    word owed by the first has come. Words owed are counted; a side never answers a word it was not asked.
//  - While core_fb changes, a read may still fetch the old source's address from the new side for a frame: it
//    reads memory nobody else is promised, and returns what is there.
//  - B may be in reset (b_ok 0: not calibrated, failed, or between a shell reset and the release): it then holds
//    no command and delivers nothing. Reads go to A meanwhile, a read held at B moves to A, and the words B
//    still owed are delivered as zeros, so the scaler never waits for B. B is used again only from a cycle
//    with no read held.
// rst: synchronous, every register. One clock (clk_ddr_f), as both ddr_axi4 vbuf ports.

`default_nettype none

module de25_vbuf_route
#(
	parameter [27:0] SCR_LO = 28'h1E0_0000,
	parameter [27:0] SCR_HI = 28'h1F8_0000
)
(
	input  wire         clk,
	input  wire         rst,
	input  wire         core_fb,      // clk: the scaler's framebuffer is the core's (not Main's surface, not off)

	// the scaler
	input  wire  [27:0] s_address,
	input  wire   [7:0] s_burstcount,
	output wire         s_waitrequest,
	output wire [127:0] s_readdata,
	output wire         s_readdatavalid,
	input  wire         s_read,
	input  wire         s_write,

	// A: address, burstcount, writedata and byteenable are the scaler's own wires
	input  wire         a_waitrequest,
	input  wire [127:0] a_readdata,
	input  wire         a_readdatavalid,
	output wire         a_read,
	output wire         a_write,

	// B: reads only
	input  wire         b_ok,
	input  wire         b_waitrequest,
	input  wire [127:0] b_readdata,
	input  wire         b_readdatavalid,
	output wire         b_read
);

reg         fb_q = 1'b0;       // core_fb as the reads see it
reg         bok_q = 1'b0;      // b_ok, its rise taken with no read held
wire        b_use = bok_q & b_ok;
reg         side = 1'b0;       // the side that owes read words (1 = B)
reg  [11:0] owed = 12'd0;      // read words owed

wire        scratch = (s_address >= SCR_LO) && (s_address < SCR_HI);
wire        to_b    = fb_q & ~scratch & b_use;
wire        room    = (owed[11:9] == 3'd0);              // at most 255 more words fit
wire        block   = ((owed != 12'd0) & (side != to_b)) | ~room;
wire        r_wait  = block | (to_b ? b_waitrequest : a_waitrequest);
wire        taken   = s_read & ~r_wait;
wire        word    = side ? (b_readdatavalid | ~b_ok) : a_readdatavalid;

assign a_read  = s_read & ~to_b & ~block;
assign b_read  = s_read &  to_b & ~block;
assign a_write = s_write;
assign s_waitrequest   = s_read ? r_wait : a_waitrequest;
assign s_readdata      = side ? (b_ok ? b_readdata : 128'd0) : a_readdata;
assign s_readdatavalid = word & (owed != 12'd0);

always @(posedge clk) begin
	if (rst) begin
		fb_q <= 1'b0; bok_q <= 1'b0; side <= 1'b0; owed <= 12'd0;
	end
	else begin
		if (~s_read | ~r_wait) begin fb_q <= core_fb; bok_q <= b_ok; end
		else if (~b_ok) bok_q <= 1'b0;
		if (taken) side <= to_b;
		owed <= owed + (taken ? {4'd0, s_burstcount} : 12'd0) - ((word && owed != 12'd0) ? 12'd1 : 12'd0);
	end
end

endmodule

`default_nettype wire
