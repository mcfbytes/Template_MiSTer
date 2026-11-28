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
// so Template.sv builds unchanged. On the DE25 in this revision it is a PASS-THROUGH: outclk_0 IS refclk, the
// core's CLK_50M, and `locked` is high. There is no PLL and no register here.
// Holding the core clock off until the fabric is released is done upstream, not here: de25_top drives CLK_50M from
// CLOCK2_50 through a clock gate that stays shut while the reset-release IP's ninit_done is high, so outclk_0 has no
// edge before the whole fabric is in user mode, and the core's registers keep their configured values until then.
// `rst` is ignored (Template.sv ties it to 0).
// What remains for a core that replaces this with a real IOPLL (a later revision): the IOPLL's reference is then a
// gated clock, so its lock is only reached after the release; its `rst` must be held while ninit_done is high (the
// wrapper must take that from the top, since a core's PLL instance cannot see it), and the core must hold its own
// logic in reset until `locked`, which Template.sv does not read.

module pll
(
	input  wire refclk,
	input  wire rst,
	output wire outclk_0,
	output wire locked
);

assign outclk_0 = refclk;
assign locked   = 1'b1;

endmodule

`default_nettype wire
