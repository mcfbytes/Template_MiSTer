// SPDX-License-Identifier: GPL-3.0-or-later
// PROBE 1's `pll`: de25_pll_core as make-ip.sh builds it from de25/core_mhz.<revision>: outclk_0 F (the controller and
// hps_io), outclk_1 F at the revision's fixed SDRAM_CLK phase (probe/mkrev.sh), wired to the pin by de25_sdram_clk.
// The instance is named pll in emu, so the revision's IOPLL location assignment (sys_top|emu|pll|pll_core|...) holds.
`default_nettype none

module probe_sdram_pll
(
	input  wire refclk,
	input  wire rst,
	output wire outclk_0,
	output wire outclk_1,
	output wire locked
);

reg [3:0] por = 4'hF;
always @(posedge refclk) if (por != 4'd0) por <= por - 4'd1;

de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .outclk_0(outclk_0), .outclk_1(outclk_1),
	.locked(locked));

endmodule

`default_nettype wire
