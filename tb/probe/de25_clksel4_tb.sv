// SPDX-License-Identifier: GPL-3.0-or-later
// The benches' stand-in for de25_clksel4 (tb/probe/run.sh uses the IP's own generated Verilog instead when ipgen has
// written it): Intel's clock control IP with glitch-free four-input switchover, as its documentation describes it.
// Each input has an enable that rises only when no other input's enable is high: the select's request for input i,
// qualified by every other enable being low, passes two flops on clk i's rising edge and one on its falling edge, so
// the enable changes only while clk i is low; outclk is the OR of the inputs ANDed with their enables. A select that
// changes again before a switch completes can enable two inputs (the IP's documented rule is to switch between
// running clocks, one change at a time); probe_sdram holds the select for 1024 cycles after each change.
`timescale 1ns/1ps
`default_nettype none

module de25_clksel4
(
	input  wire       inclk0x,
	input  wire       inclk1x,
	input  wire       inclk2x,
	input  wire       inclk3x,
	input  wire [1:0] clkselect,
	output wire       outclk
);

wire [3:0] clk = {inclk3x, inclk2x, inclk1x, inclk0x};
reg  [3:0] e0 = 4'd0, e1 = 4'd0, en = 4'd0;
genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : g
	wire req = (clkselect == i[1:0]) && ((en & ~(4'd1 << i)) == 4'd0);
	always @(posedge clk[i]) begin e0[i] <= req; e1[i] <= e0[i]; end
	always @(negedge clk[i]) en[i] <= e1[i];
end endgenerate
assign outclk = |(clk & en);

endmodule

`default_nettype wire
