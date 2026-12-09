// SPDX-License-Identifier: GPL-3.0-or-later
// probe/pll: E1's idle master for the HVIO PLL's core_avl_* port, so the Fitter routes it (no sequencer).
// GPO shifts a 19-bit word in; it is held on {address, read, write, writedata} after `go` rises.
`default_nettype none

module probe_avl_stub
(
	input  wire       clk,
	input  wire       rst,
	input  wire       sdat,
	input  wire       sclk,
	input  wire       go,
	output reg  [8:0] avl_address,
	output reg        avl_read,
	output reg        avl_write,
	output reg  [7:0] avl_writedata,
	input  wire [7:0] avl_readdata,
	output reg        rd_xor,
	output reg        rd_all
);

reg [2:0] sd_s, sc_s, go_s;
reg [18:0] sh;
always @(posedge clk) begin
	sd_s <= {sd_s[1:0], sdat};
	sc_s <= {sc_s[1:0], sclk};
	go_s <= {go_s[1:0], go};
	rd_xor <= ^avl_readdata;
	rd_all <= &avl_readdata;
	if (rst) begin
		sh <= 19'd0;
		{avl_address, avl_read, avl_write, avl_writedata} <= 19'd0;
	end else begin
		if (sc_s[2:1] == 2'b01) sh <= {sh[17:0], sd_s[2]};
		if (go_s[2:1] == 2'b01) {avl_address, avl_read, avl_write, avl_writedata} <= sh;
	end
end

endmodule

`default_nettype wire
