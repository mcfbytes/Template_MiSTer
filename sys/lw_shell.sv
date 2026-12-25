//============================================================================
//  lw_shell.sv -- part of the LW bridge framework (docs/LW_BRIDGE.md)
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

`ifdef MISTER_LW
`ifdef MISTER_LW_SAVE_STAT
`define LW_SHELL_BUILT
`endif
`ifdef MISTER_WIDE_MOUNT
`define LW_SHELL_BUILT
`endif
`ifdef LW_SHELL_BUILT
`default_nettype none

//============================================================================
//  lw_shell  --  the shell page, LW 0x1_0000 (docs/LW_BRIDGE.md, "The shell page"): what the core offers a host beside
//  the window. lw_sys_window builds it for the macros below.
//============================================================================
module lw_shell
(
	input wire         clk,
	input wire         rst,          // the HPS reset as a clk level: the next host is told "changed"
	input wire  [11:0] raddr,
	output wire [31:0] rdata,
	input wire  [11:0] waddr,
	input wire         write,        // a store to the page
	input wire  [31:0] wdata,
	input wire   [3:0] be,

	input wire         clk_sys,
	input wire         quiet         // HPS_BUS[383]
);

localparam [31:0] MAGIC = 32'h43355348;           // "C5SH"
localparam [31:0] GEN   = 32'h00010002;           // map generation 1, shell version 2
`ifdef MISTER_LW_SAVE_STAT
localparam [31:0] CAP_S = 32'd1 << 11;            // SAVE: the word SAVE_STAT
`else
localparam [31:0] CAP_S = 32'd0;
`endif
`ifdef MISTER_WIDE_MOUNT
localparam [31:0] CAP_M = 32'd1 << 12;            // WIDE_MOUNT: hps_io takes the wide mount word
`else
localparam [31:0] CAP_M = 32'd0;
`endif
localparam [31:0] STAT  = 32'd1 << 2;             // released: always

wire [1:0] stat;
`ifdef MISTER_LW_SAVE_STAT
wire       clr = write && waddr == 12'h024 && &be && wdata[0];
lw_save_stat save(.clk_sys(clk_sys), .rst_sys(1'b0), .quiet(quiet), .clk(clk), .rst(rst), .clr(clr), .stat(stat));
`else
assign     stat = 2'd0;
`endif

wire [9:0] a = raddr[11:2];
assign rdata = a == 10'h000 ? MAGIC :
               a == 10'h001 ? GEN :
               a == 10'h002 ? CAP_S | CAP_M :
               a == 10'h003 ? STAT :
               a == 10'h009 ? {30'd0, stat} : 32'd0;

endmodule

`default_nettype wire
`endif
`undef LW_SHELL_BUILT
`endif
