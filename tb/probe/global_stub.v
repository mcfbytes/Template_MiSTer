// SPDX-License-Identifier: GPL-3.0-or-later
// The benches' GLOBAL (a Quartus clock-network buffer primitive, instantiated by the clock control IP's Verilog): a wire.
`timescale 1ps/1ps
module GLOBAL(input wire in, output wire out); assign out = in; endmodule
