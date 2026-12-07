// de25_ddram_split.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// One master of DDRAM's shape in front of two ports, by address: for a core that kept everything in one DDRAM on
// the DE10 and on the DE25 keeps what Main reads there (port A, DDRAM) and moves the rest to DDRAM2 (port B).
//  - A command whose word address is in [A_LO, A_HI) goes to A, any other to B, each with its address unchanged.
//    A write burst stays on the port of its first beat.
//  - Read data comes back in the order of the reads: a read for the other port waits (BUSY) until every word
//    owed by the first has come. A write never waits for that.
//  - All three ports are on clk; rst is the reset the core gives its own DDRAM logic (both ports reset with it).

`default_nettype none

module de25_ddram_split
#(
	parameter [28:0] A_LO = 29'h07C0_0000,
	parameter [28:0] A_HI = 29'h0800_0000
)
(
	input  wire        clk,
	input  wire        rst,

	input  wire [28:0] m_addr,
	input  wire  [7:0] m_burstcnt,
	output wire        m_busy,
	output wire [63:0] m_dout,
	output wire        m_dout_ready,
	input  wire        m_rd,
	input  wire [63:0] m_din,
	input  wire  [7:0] m_be,
	input  wire        m_we,

	output wire [28:0] a_addr,
	output wire  [7:0] a_burstcnt,
	input  wire        a_busy,
	input  wire [63:0] a_dout,
	input  wire        a_dout_ready,
	output wire        a_rd,
	output wire [63:0] a_din,
	output wire  [7:0] a_be,
	output wire        a_we,

	output wire [28:0] b_addr,
	output wire  [7:0] b_burstcnt,
	input  wire        b_busy,
	input  wire [63:0] b_dout,
	input  wire        b_dout_ready,
	output wire        b_rd,
	output wire [63:0] b_din,
	output wire  [7:0] b_be,
	output wire        b_we
);

reg   [7:0] wleft = 8'd0;          // beats left of the write burst in progress
reg         wside = 1'b0;          // its port (1 = B)
reg  [11:0] owed  = 12'd0;         // read words not yet returned
reg         rside = 1'b0;          // their port

wire        in_a  = (m_addr >= A_LO) && (m_addr < A_HI);
wire        side  = (|wleft) ? wside : ~in_a;
// a read may not start on the other port while words are owed, nor past the counter
wire        hold  = m_rd & (((|owed) & (side != rside)) | owed[11]);
wire        busy  = hold | (side ? b_busy : a_busy);
wire        din_v = rside ? b_dout_ready : a_dout_ready;

assign m_busy       = busy;
assign m_dout       = rside ? b_dout : a_dout;
assign m_dout_ready = din_v & (|owed);

assign a_addr = m_addr;       assign b_addr = m_addr;
assign a_burstcnt = m_burstcnt; assign b_burstcnt = m_burstcnt;
assign a_din = m_din;         assign b_din = m_din;
assign a_be = m_be;           assign b_be = m_be;
assign a_rd = m_rd & ~side & ~hold;
assign b_rd = m_rd &  side & ~hold;
assign a_we = m_we & ~side;
assign b_we = m_we &  side;

always @(posedge clk) begin
	if (rst) begin
		wleft <= 8'd0; owed <= 12'd0; wside <= 1'b0; rside <= 1'b0;
	end
	else begin
		if (m_we & ~busy) begin
			if (|wleft) wleft <= wleft - 1'd1;
			else begin wleft <= m_burstcnt - 1'd1; wside <= side; end
		end
		if (m_rd & ~m_we & ~busy) begin
			rside <= side;
			owed  <= owed + {4'd0, m_burstcnt} - {11'd0, m_dout_ready};
		end
		else if (m_dout_ready) owed <= owed - 1'd1;
	end
end

endmodule

`default_nettype wire
