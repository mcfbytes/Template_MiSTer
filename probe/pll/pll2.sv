// SPDX-License-Identifier: GPL-3.0-or-later
// probe/pll: the PSX core's `pll2` (its de25/rtl/pll2.sv): NTSC and PAL video PLLs on PLL_REFCLK, de25_clkmux after.
`default_nettype none

module pll2
(
	input  wire refclk,
	input  wire rst,
	input  wire clk_fab,
	input  wire pal,
	output wire outclk_0,
	output wire locked
);

wire clk_ntsc, clk_pal, locked_ntsc, locked_pal;
de25_pll_vid     pll_vid    (.refclk(refclk), .rst(rst), .outclk_0(clk_ntsc), .locked(locked_ntsc));
de25_pll_vid_alt pll_vid_alt(.refclk(refclk), .rst(rst), .outclk_0(clk_pal),  .locked(locked_pal));
assign locked = pal ? locked_pal : locked_ntsc;

reg [1:0] rel = 2'b00;
always @(posedge clk_fab) rel <= {rel[0], 1'b1};

de25_clkmux sel_vid(.inclk0x(clk_ntsc), .inclk1x(clk_pal), .clkselect(pal), .ena(rel[1]), .outclk(outclk_0));

endmodule

`default_nettype wire
