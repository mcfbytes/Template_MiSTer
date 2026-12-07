// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  axi4_answer_all.sv -- part of the DE25-Nano framework (sys/de25)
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
`include "de25_map.vh"

//============================================================================
//  axi4_answer_all  --  an AXI4 slave with nothing behind it, for a bridge the shell does not use (hps2fpga)
//
//  CONTRACT: the firewall's (hps_lw_bridge_a5.sv, lw_axi4_regbus, the same state machine) with no register bus.
//  Every address, burst, length and size is answered on both channels, IDs echoed, always OKAY; every read beat
//  is 0xDEADBEEF repeated across the data width, every store is dropped.  Fixed cycles: a store is answered the
//  cycle after its last beat, a read beat two cycles after its address or previous beat.  rst (synchronous)
//  resets every register and holds the slave silent; an HPS reset frees only an orphaned transaction.  Clock: the
//  bridge clock, never a PLL; nothing depends on its frequency.
//============================================================================

module axi4_answer_all #(
	parameter DW = 128,
	parameter AW = 38,
	parameter IW = 4
)
(
	input wire            clk,          // the bridge clock
	input wire            rst,          // synchronous to clk: the fabric is not yet released
	input wire            hps_rst_n,    // the HPS's fabric reset, asynchronous
	output wire           idle,         // a register: both state machines are idle

	input wire   [IW-1:0] awid,
	input wire   [AW-1:0] awaddr,
	input wire      [7:0] awlen,
	input wire      [2:0] awsize,
	input wire      [1:0] awburst,
	input wire            awlock,
	input wire      [3:0] awcache,
	input wire      [2:0] awprot,
	input wire            awvalid,
	output wire           awready,
	input wire   [DW-1:0] wdata,
	input wire [DW/8-1:0] wstrb,
	input wire            wlast,
	input wire            wvalid,
	output wire           wready,
	output wire  [IW-1:0] bid,
	output wire     [1:0] bresp,
	output wire           bvalid,
	input wire            bready,
	input wire   [IW-1:0] arid,
	input wire   [AW-1:0] araddr,
	input wire      [7:0] arlen,
	input wire      [2:0] arsize,
	input wire      [1:0] arburst,
	input wire            arlock,
	input wire      [3:0] arcache,
	input wire      [2:0] arprot,
	input wire            arvalid,
	output wire           arready,
	output wire  [IW-1:0] rid,
	output wire  [DW-1:0] rdata,
	output wire     [1:0] rresp,
	output wire           rlast,
	output wire           rvalid,
	input wire            rready
);

`ifndef MISTER_LW
de25_needs_MISTER_LW guard();
`endif

wire hrst;
lw_arst hrst_c(.clk(clk), .rst_n(hps_rst_n), .q(hrst));

/* verilator lint_off PINCONNECTEMPTY */
lw_axi4_regbus #(.DW(DW), .AW(AW), .IW(IW), .BUS(0)) fw
(
	.clk(clk), .rst(rst), .hrst(hrst), .freed(), .idle(idle), .idle_w(),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst),
	.awlock(awlock), .awcache(awcache), .awprot(awprot), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
	.arlock(arlock), .arcache(arcache), .arprot(arprot), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_raddr(), .lw_rdata({DW{1'b0}}), .lw_waddr(), .lw_write(), .lw_wdata(), .lw_be(), .lw_wburst()
);
/* verilator lint_on PINCONNECTEMPTY */

endmodule

`default_nettype wire
