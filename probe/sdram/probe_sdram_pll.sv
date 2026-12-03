// SPDX-License-Identifier: GPL-3.0-or-later
// PROBE 1's `pll`: de25_pll_core as make-ip.sh builds it from de25/core_mhz.<revision>: outclk_0 F (the controller),
// outclk_1 F/2 (hps_io), outclk_2..6 F at -45, 45, 90, 135 and 180 degrees (probe/mkrev.sh); with outclk_0 they are
// the six SDRAM_CLK phases probe_clksel picks from.
// The instance is named pll in emu, so the revision's IOPLL location assignment (sys_top|emu|pll|pll_core|...) holds.
`default_nettype none

module probe_sdram_pll
(
	input  wire       refclk,
	input  wire       rst,
	output wire       outclk_0,
	output wire       outclk_1,
	output wire [4:0] outclk_ph,
	output wire       locked
);

reg [3:0] por = 4'hF;
always @(posedge refclk) if (por != 4'd0) por <= por - 4'd1;

de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .outclk_0(outclk_0), .outclk_1(outclk_1),
	.outclk_2(outclk_ph[0]), .outclk_3(outclk_ph[1]), .outclk_4(outclk_ph[2]), .outclk_5(outclk_ph[3]),
	.outclk_6(outclk_ph[4]), .locked(locked));

endmodule

`default_nettype wire
