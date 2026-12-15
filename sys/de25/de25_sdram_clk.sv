// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_sdram_clk.sv -- the core's SDRAM_CLK on the DE25-Nano (docs/DE25.md, "SDRAM")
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

// CONTRACT. Replaces the Cyclone V `altddio_out` a MiSTer SDRAM controller drives SDRAM_CLK with (no Agilex 5 model).
// `clk` is a PLL output that is already the SDRAM clock, phase included: the core's `pll` makes it as one more
// outclk of de25_pll_core at the core's own phase, CORE_MHZ's `F@Pps` (de25/ip/make-ip.sh). The phase is the core's
// to set and is not here: it is a board measurement, and so is the controller's ACTIVE-to-READ gap (docs/DE25.md,
// "SDRAM"). This is a wire to the pin, the way HDMI_TX_CLK is one, so the pad gets the clock straight from the PLL.
// The controller's own clock (clk85 in NES) is another outclk of the same PLL at phase 0, so the two share the VCO.

module de25_sdram_clk
(
	input  wire clk,
	output wire SDRAM_CLK
);

assign SDRAM_CLK = clk;

endmodule

`default_nettype wire
