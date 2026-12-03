// SPDX-License-Identifier: GPL-3.0-or-later
// PROBE 2's `pll`: de25_pll_core as make-ip.sh builds it from de25/core_mhz.Probe_F2S_DE25 ("125 62.5"):
// outclk_0 125 MHz (DDRAM_CLK, the engine, the host interface, the picture), outclk_1 62.5 MHz (hps_io).
// The instance is named pll in emu, so the revision's IOPLL location assignment (sys_top|emu|pll|pll_core|...) holds.
`default_nettype none

module probe_f2s_pll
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
