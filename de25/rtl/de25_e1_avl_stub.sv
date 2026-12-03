// SPDX-License-Identifier: GPL-3.0-or-later
// EXPERIMENT E1 (Template_DE25_E1 only): an idle master for pll_pix's core_avl_* port, so the Fitter has to route it. It
// does nothing the HPS has not asked for. The HPS shifts a 19-bit word through GPO (sdat, sclk, go) and the stub holds it
// on the port levels {address[8:0], read, write, writedata[7:0]} after `go`'s rising edge: all zero (idle) at reset.
// readdata is registered and reported as two bits (xor, and-reduce) back to GPI. No sequencer: that is the next step.
module de25_e1_avl_stub (
	input  wire        clk,         // clk50: core_avl_clk
	input  wire        rst,         // clk50's reset
	input  wire        sdat,        // GPO bits, clk_br: asynchronous to clk
	input  wire        sclk,
	input  wire        go,
	output reg  [8:0]  avl_address,
	output reg         avl_read,
	output reg         avl_write,
	output reg  [7:0]  avl_writedata,
	input  wire [7:0]  avl_readdata,
	input  wire        clk_rep,     // clk_sys: the report bits' clock
	output reg         rd_xor,
	output reg         rd_all
);
reg [2:0] sd_s, sc_s, go_s;
reg [18:0] sh;
reg [7:0] rd_q;
always @(posedge clk) begin
	sd_s <= {sd_s[1:0], sdat};
	sc_s <= {sc_s[1:0], sclk};
	go_s <= {go_s[1:0], go};
	rd_q <= avl_readdata;
	if (rst) begin
		sh <= 19'd0;
		{avl_address, avl_read, avl_write, avl_writedata} <= 19'd0;
	end else begin
		if (sc_s[2:1] == 2'b01) sh <= {sh[17:0], sd_s[2]};
		if (go_s[2:1] == 2'b01) {avl_address, avl_read, avl_write, avl_writedata} <= sh;
	end
end
reg [1:0] x_s, a_s;
always @(posedge clk_rep) begin
	x_s <= {x_s[0], ^rd_q};
	a_s <= {a_s[0], &rd_q};
	rd_xor <= x_s[1];
	rd_all <= a_s[1];
end
endmodule
