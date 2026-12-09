// SPDX-License-Identifier: GPL-3.0-or-later
// probe/pll: the PSX core's `pll` (its de25/rtl/pll.sv): de25_pll_core on the cascade, permit_cal from the upstream.
`default_nettype none

module pll
(
	input  wire refclk,     // PLL_CASCCLK
	input  wire rst,
	input  wire clk_fab,    // CLK_50M, for por
	input  wire permit_cal, // PLL_CASCLOCKED
	output wire outclk_0,
	output wire outclk_1,
	output wire outclk_2,
	output wire outclk_3,
	output wire locked
);

reg [3:0] por = 4'hF;
always @(posedge clk_fab) if (por != 4'd0) por <= por - 4'd1;

de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .permit_cal(permit_cal), .outclk_0(outclk_0),
	.outclk_1(outclk_1), .outclk_2(outclk_2), .outclk_3(outclk_3), .locked(locked));

endmodule

`default_nettype wire
