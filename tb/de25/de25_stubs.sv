// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_stubs.sv -- bench stand-ins for the DE25 shell's Altera IP (tb/de25/top.sh)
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

`timescale 1ns/1ps
`default_nettype none

// BENCH ONLY. user_rst_clkgate (the reset-release IP): ninit_done is high from time 0 and falls at `release_ns`,
// which the bench sets before time 0 ends (the IP's output; the fabric's release, as the SDM reports it).
module user_rst_clkgate
(
	output wire ninit_done
);
// X at time 0, then high from 1 ps: an edge, so every asynchronously-set flop it reaches sees its assertion, as the
// device's level-sensitive presets would from configuration on; low after release_ns
reg  nd = 1'bx;
real release_ns = 2000.0;
assign ninit_done = nd;
initial begin
	#0.001 nd = 1'b1;
	#(release_ns) nd = 1'b0;
end
endmodule

// BENCH ONLY. de25_clkgate (de25/ip/make-ip.sh's intelclkctrl variant: root-level gate, negative-latch enable):
// the enable is latched while inclk is low, so outclk is inclk with whole pulses only.
module de25_clkgate
(
	input  wire inclk,
	input  wire ena,
	output wire outclk
);
reg en_l = 1'b0;
always @(*) if (!inclk) en_l = ena;
assign outclk = inclk & en_l;
endmodule

// BENCH ONLY. rtl/cos.sv's table initialiser is beyond Icarus (as tb/sys_stubs.sv notes for the DE10 arm): the
// Template's cosine, as a constant, which changes only the picture.
module cos(input wire [9:0] x, output wire [7:0] y);
assign y = 8'd0;
endmodule

// BENCH ONLY. rtl/lfsr.v chains lcells into a ring with no register; in a zero-delay simulator it never settles
// (tb/sys_stubs.sv stubs it the same way).
module lcell(input wire in, output wire out);
assign out = 1'b0;
endmodule

`default_nettype wire
