// de25_axi_join.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// Two AXI4 masters on one slave port, one clock, no added cycle: IDs 0 and 1 (docs/DE25-DDR-LATENCY.md).

`default_nettype none

module de25_axi_join
(
	input  wire         clk,
	input  wire         rst,

	input  wire  [55:0] a_aw,   input  wire a_awvalid, output wire a_awready,   // {len, user, addr}
	input  wire [288:0] a_w,    input  wire a_wvalid,  output wire a_wready,    // {last, strb, data}
	output wire         a_bvalid,
	input  wire  [55:0] a_ar,   input  wire a_arvalid, output wire a_arready,
	output wire         a_rvalid, input  wire a_rready,

	input  wire  [55:0] b_aw,   input  wire b_awvalid, output wire b_awready,
	input  wire [288:0] b_w,    input  wire b_wvalid,  output wire b_wready,
	output wire         b_bvalid,
	input  wire  [55:0] b_ar,   input  wire b_arvalid, output wire b_arready,
	output wire         b_rvalid, input  wire b_rready,

	output wire  [55:0] m_aw,   output wire m_awid,    output wire m_awvalid,   input  wire m_awready,
	output wire [288:0] m_w,    output wire m_wvalid,  input  wire m_wready,
	input  wire         m_bid,  input  wire m_bvalid,
	output wire  [55:0] m_ar,   output wire m_arid,    output wire m_arvalid,   input  wire m_arready,
	input  wire         m_rid,  input  wire m_rvalid,  output wire m_rready
);

// hold: the grant shown last cycle was not taken; last: the master granted last
reg  ar_hold, ar_h, ar_last, aw_hold, aw_h, aw_last;
wire ar_s = ar_hold ? ar_h : (b_arvalid & (~a_arvalid | ~ar_last));
wire aw_s = aw_hold ? aw_h : (b_awvalid & (~a_awvalid | ~aw_last));

assign m_ar      = ar_s ? b_ar : a_ar;
assign m_arid    = ar_s;
assign m_arvalid = ar_s ? b_arvalid : a_arvalid;
assign a_arready = m_arready & ~ar_s;
assign b_arready = m_arready &  ar_s;

reg  [7:0] wo;                      // whose W beats come next, in AW order
reg  [3:0] wo_w, wo_r;
wire       wo_full = (wo_w - wo_r) == 4'd8;
wire       wo_v    = wo_w != wo_r;
wire       wo_s    = wo[wo_r[2:0]];
assign m_aw      = aw_s ? b_aw : a_aw;
assign m_awid    = aw_s;
assign m_awvalid = (aw_s ? b_awvalid : a_awvalid) & ~wo_full;
assign a_awready = m_awready & ~aw_s & ~wo_full;
assign b_awready = m_awready &  aw_s & ~wo_full;

assign m_w       = wo_s ? b_w : a_w;
assign m_wvalid  = wo_v & (wo_s ? b_wvalid : a_wvalid);
assign a_wready  = m_wready & wo_v & ~wo_s;
assign b_wready  = m_wready & wo_v &  wo_s;

assign a_bvalid  = m_bvalid & ~m_bid;
assign b_bvalid  = m_bvalid &  m_bid;
assign a_rvalid  = m_rvalid & ~m_rid;
assign b_rvalid  = m_rvalid &  m_rid;
assign m_rready  = m_rid ? b_rready : a_rready;

always @(posedge clk) begin
	if (rst) begin
		ar_hold <= 1'b0; ar_h <= 1'b0; ar_last <= 1'b0; aw_hold <= 1'b0; aw_h <= 1'b0; aw_last <= 1'b0;
		wo <= 8'd0; wo_w <= 4'd0; wo_r <= 4'd0;
	end
	else begin
		ar_hold <= m_arvalid & ~m_arready;
		ar_h    <= ar_s;
		if (m_arvalid & m_arready) ar_last <= ar_s;
		aw_hold <= m_awvalid & ~m_awready;
		aw_h    <= aw_s;
		if (m_awvalid & m_awready) begin
			aw_last <= aw_s;
			wo[wo_w[2:0]] <= aw_s;
			wo_w <= wo_w + 1'd1;
		end
		if (m_wvalid & m_wready & m_w[288]) wo_r <= wo_r + 1'd1;
	end
end

endmodule

`default_nettype wire
