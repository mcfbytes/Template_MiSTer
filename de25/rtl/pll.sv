// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  pll.sv -- the Template core's clock on the DE25-Nano (de25/README.md)
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`default_nettype none

// CONTRACT. The module Template.sv instantiates as `pll` (rtl/pll.v on the DE10, a Cyclone V PLL), with its ports,
// so Template.sv builds unchanged. On the DE25 it wraps de25_pll_core, an IOPLL made by de25/ip/make-ip.sh for the
// core's own frequencies (Template: 20 MHz) from refclk_hz.
// Its reset: refclk is CLK_50M, de25_top's stage-2 clock (BF23 through the gate that fab_clk_en opens on the first
// FABRIC_CTRL.RELEASE), so it has no edge before the release. `por` starts at its configuration value (all ones)
// and counts down on refclk, so the IOPLL is held in reset from configuration until 15 reference cycles after the
// release, and locks to a running reference. Template.sv ties `rst` to 0 and emu has no stage-2 reset port, so a
// warm reboot (stage 2 reset with its clocks running) does not reset this PLL: it keeps running, as the DE10's does.
// `por` has no reset input by design: it is this clock's power-on reset.

module pll
(
	input  wire refclk,
	input  wire rst,
	output wire outclk_0,
	output wire locked
);

reg [3:0] por = 4'hF;
always @(posedge refclk) if (por != 4'd0) por <= por - 4'd1;

de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .outclk_0(outclk_0), .locked(locked));

endmodule

`default_nettype wire
