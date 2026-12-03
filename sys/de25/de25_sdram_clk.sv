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
// to set and is not here: 180 degrees (MiSTer's inverted clock) fails on the 1.8 V parts, and the phase that works
// is a board measurement (Retro25, GPL-3.0, cores/nes/README.md: +90 degrees of an 85.9 MHz clock). This is a wire to
// the pin, the way HDMI_TX_CLK is one, so the clock reaches the pad from the PLL and not through a LUT.
// The controller's own clock (clk85 in NES) is another outclk of the same PLL at phase 0, so the two share the VCO.
// `clk` may also be a clock control block's output (de25_clksel4, phases picked at run time): it must come from the
// clock network; a clock made in fabric logic here stops the Fitter (docs/DE25.md, "SDRAM").

module de25_sdram_clk
(
	input  wire clk,
	output wire SDRAM_CLK
);

assign SDRAM_CLK = clk;

endmodule

`default_nettype wire
