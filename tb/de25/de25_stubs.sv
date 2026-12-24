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

// The IOPLLs of de25/ip/make-ip.sh, as models: outclk_0 at the nominal frequency from the first refclk edge after
// rst falls, locked LOCK_NS later; both stop at once while rst is high (an IOPLL in reset has no output). The core's
// de25_pll_core passes refclk through, so every bench of the core keeps the clock it had with the pass-through pll.
module de25_iopll_model #(parameter real HALF_NS = 5.0, parameter real LOCK_NS = 200.0)
(
	input  wire refclk,
	input  wire rst,
	output reg  outclk_0 = 1'b0,
	output reg  locked = 1'b0
);
reg run = 1'b0;
always @(posedge refclk or posedge rst) begin
	if (rst) run <= 1'b0;
	else run <= 1'b1;
end
`ifdef VERILATOR
// top.sh's lint (--no-timing) reads the ports only: the clock is the reference's
always @* begin outclk_0 = refclk & run; locked = run; end
`else
always @(posedge rst) begin locked <= 1'b0; outclk_0 <= 1'b0; end
initial forever begin
	wait (run === 1'b1);
	#(HALF_NS) if (run === 1'b1) outclk_0 = ~outclk_0; else outclk_0 = 1'b0;
end
always @(posedge run) begin
	#(LOCK_NS) if (run === 1'b1) locked <= 1'b1;
end
`endif
endmodule

// pll_ddr: with the fabric memory (DE25_LP4B_PINS in the shell) it has the reconfiguration port, and then a bench may
// give it a start of its own: tb/de25/pll_guard_model.sv (DE25_TB_GUARD_MODEL)
`ifdef MISTER_DE25_DDRAM2
`define DE25_TB_DDR_AVL
`elsif MISTER_DE25_DDRAM2_CPU
`define DE25_TB_DDR_AVL
`elsif MISTER_DE25_LP4B_PROBE
`define DE25_TB_DDR_AVL
`endif
module de25_pll_ddr
(
	input  wire refclk, input wire rst, output wire outclk_0,
`ifdef MISTER_DE25_DDRAM2_FAST
	output wire outclk_1,
`endif
`ifdef DE25_TB_DDR_AVL
	input  wire core_avl_clk, input wire [8:0] core_avl_address, input wire core_avl_read, input wire core_avl_write,
	input  wire [7:0] core_avl_writedata, output wire [7:0] core_avl_readdata,
`endif
	output wire locked
);
`ifdef MISTER_DE25_DDRAM2_FAST
wire locked_1;
de25_iopll_model #(.HALF_NS(2.5)) m1(.refclk(refclk), .rst(rst), .outclk_0(outclk_1), .locked(locked_1));
`endif
`ifdef DE25_TB_GUARD_MODEL
pll_guard_model #(.HALF_NS(5.0)) m(.refclk(refclk), .rst(rst), .outclk_0(outclk_0), .locked(locked), .clk(core_avl_clk),
	.address(core_avl_address), .read(core_avl_read), .write(core_avl_write), .writedata(core_avl_writedata),
	.readdata(core_avl_readdata));
`else
`ifdef DE25_TB_DDR_AVL
assign core_avl_readdata = 8'h00;
`endif
de25_iopll_model #(.HALF_NS(5.0)) m(.refclk(refclk), .rst(rst), .outclk_0(outclk_0), .locked(locked));
`endif
endmodule
// outclk_1 is outclk_0 delayed by DE25_PIX_TX_PS ps (top.sh takes it from de25/ip/make-ip.sh's PIX_TX_PS)
module de25_pll_pix(input wire refclk, input wire rst, output wire outclk_0, output wire outclk_1, output wire locked,
                    input wire core_avl_clk, input wire [8:0] core_avl_address, input wire core_avl_read,
                    input wire core_avl_write, input wire [7:0] core_avl_writedata, output wire [7:0] core_avl_readdata);
assign core_avl_readdata = 8'h00;   // the reconfiguration port: tb/de25/pclk/iopll_avl_model.sv models it
de25_iopll_model #(.HALF_NS(3.367)) m(.refclk(refclk), .rst(rst), .outclk_0(outclk_0), .locked(locked));
`ifdef VERILATOR
assign outclk_1 = outclk_0 & locked;
`else
reg tx = 1'b0;
always @(outclk_0) tx <= #(`DE25_PIX_TX_PS * 0.001) outclk_0;   // a transport delay: every pulse kept
assign outclk_1 = tx & locked;
`endif
endmodule
module de25_pll_audio(input wire refclk, input wire rst, output wire outclk_0, output wire locked);
de25_iopll_model #(.HALF_NS(20.345)) m(.refclk(refclk), .rst(rst), .outclk_0(outclk_0), .locked(locked));
endmodule
// de25/core_up's upstream (MISTER_DE25_UP): the reference passed on, as de25_pll_core's stand-in does
module de25_pll_up(input wire refclk, input wire rst, output wire outclk_0, output wire locked);
assign outclk_0 = refclk;
assign locked   = ~rst;
endmodule
module de25_pll_core(input wire refclk, input wire rst, output wire outclk_0, output wire locked);
assign outclk_0 = refclk;
assign locked   = 1'b1;
endmodule

`default_nettype wire
