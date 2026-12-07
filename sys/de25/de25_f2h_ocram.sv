// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_f2h_ocram.sv -- part of the DE25-Nano framework (sys/de25)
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

// CONTRACT. The OCRAM mailbox's width adapter: sys/ocram_axi.sv's AXI3 bundle (32-bit data, one single-beat
// transaction at a time, payloads held until each ready) onto hps_subsys's fpga2hps port (ACE5-Lite, 256-bit data,
// 38-bit addresses). No register: every output is a function of the inputs in the same cycle, and both sides are
// on the port's clock.
// - Addresses: the master's 32 bits, zero-extended. With MISTER_DE25 ocram_axi drives {16'h0000, off}: OCRAM at
//   0x0 and nothing above 0xFFFF (tb/de25/f2h_ocram_tb.sv holds it).
// - One beat of one word: LEN 0, the master's SIZE (a 32-bit word) and INCR. The write word is replicated on all
//   eight lanes and WSTRB enables the one at the address's bits 4:2; a read returns the lane at the same bits.
//   The address is the master's held register for the whole transaction, so the lane select is stable.
// - IDs 0. BID, RID, BUSER, RUSER and RLAST are not read (de25_top keeps them). QOS, REGION, ATOP, the stash
//   fields and AxSNOOP are 0; AxPROT is the master's.
// - The memory attributes are parameters: CACHE (Device non-bufferable, as on the DE10), DOMAIN (System) and USER.
//   Altera's GHRD translator overrides to DOMAIN 1 and USER 4 (vds/fabric_subsys's cache coherency translator);
//   whether the Agilex 5 CCU takes a narrow Device write to OCRAM with the defaults is unverified.

module de25_f2h_ocram #(
	parameter [3:0] CACHE  = 4'b0000,   // AxCACHE: Device non-bufferable
	parameter [1:0] DOMAIN = 2'b11,     // AxDOMAIN: System
	parameter [7:0] USER   = 8'd0       // AxUSER and WUSER
)
(
	// sys/ocram_axi.sv's bundle (the AXI3 side)
	/* verilator lint_off UNUSEDSIGNAL */   // the IDs, LEN, LOCK, CACHE and USER are constants there; WLAST is 1
	input  wire  [7:0] awid,
	input  wire [31:0] awaddr,
	input  wire  [3:0] awlen,
	input  wire  [2:0] awsize,
	input  wire  [1:0] awburst,
	input  wire  [1:0] awlock,
	input  wire  [3:0] awcache,
	input  wire  [2:0] awprot,
	input  wire  [4:0] awuser,
	input  wire        awvalid,
	output wire        awready,
	input  wire  [7:0] wid,
	input  wire [31:0] wdata,
	input  wire  [3:0] wstrb,
	input  wire        wlast,
	input  wire        wvalid,
	output wire        wready,
	output wire  [1:0] bresp,
	output wire        bvalid,
	input  wire        bready,
	input  wire  [7:0] arid,
	input  wire [31:0] araddr,
	input  wire  [3:0] arlen,
	input  wire  [2:0] arsize,
	input  wire  [1:0] arburst,
	input  wire  [1:0] arlock,
	input  wire  [3:0] arcache,
	input  wire  [2:0] arprot,
	input  wire  [4:0] aruser,
	input  wire        arvalid,
	output wire        arready,
	output wire [31:0] rdata,
	output wire  [1:0] rresp,
	output wire        rvalid,
	input  wire        rready,
	/* verilator lint_on UNUSEDSIGNAL */

	// hps_subsys fpga2hps (the ACE5-Lite side)
	output wire  [4:0] f2h_awid,
	output wire [37:0] f2h_awaddr,
	output wire  [1:0] f2h_awdomain,
	output wire  [3:0] f2h_awsnoop,
	output wire  [7:0] f2h_awlen,
	output wire  [2:0] f2h_awsize,
	output wire  [1:0] f2h_awburst,
	output wire        f2h_awlock,
	output wire  [3:0] f2h_awcache,
	output wire  [2:0] f2h_awprot,
	output wire  [3:0] f2h_awqos,
	output wire  [3:0] f2h_awregion,
	output wire  [7:0] f2h_awuser,
	output wire [10:0] f2h_awstashnid,
	output wire        f2h_awstashniden,
	output wire  [4:0] f2h_awstashlpid,
	output wire        f2h_awstashlpiden,
	output wire  [5:0] f2h_awatop,
	output wire        f2h_awvalid,
	input  wire        f2h_awready,
	output wire [255:0] f2h_wdata,
	output wire [31:0] f2h_wstrb,
	output wire  [7:0] f2h_wuser,
	output wire        f2h_wlast,
	output wire        f2h_wvalid,
	input  wire        f2h_wready,
	input  wire  [1:0] f2h_bresp,
	input  wire        f2h_bvalid,
	output wire        f2h_bready,
	output wire  [4:0] f2h_arid,
	output wire [37:0] f2h_araddr,
	output wire  [1:0] f2h_ardomain,
	output wire  [3:0] f2h_arsnoop,
	output wire  [7:0] f2h_arlen,
	output wire  [2:0] f2h_arsize,
	output wire  [1:0] f2h_arburst,
	output wire        f2h_arlock,
	output wire  [3:0] f2h_arcache,
	output wire  [2:0] f2h_arprot,
	output wire  [3:0] f2h_arqos,
	output wire  [3:0] f2h_arregion,
	output wire  [7:0] f2h_aruser,
	output wire        f2h_arvalid,
	input  wire        f2h_arready,
	input  wire [255:0] f2h_rdata,
	input  wire  [1:0] f2h_rresp,
	input  wire        f2h_rvalid,
	output wire        f2h_rready
);

assign f2h_awid          = 5'd0;
assign f2h_awaddr        = {6'd0, awaddr};
assign f2h_awdomain      = DOMAIN;
assign f2h_awsnoop       = 4'd0;
assign f2h_awlen         = 8'd0;
assign f2h_awsize        = awsize;
assign f2h_awburst       = awburst;
assign f2h_awlock        = 1'b0;
assign f2h_awcache       = CACHE;
assign f2h_awprot        = awprot;
assign f2h_awqos         = 4'd0;
assign f2h_awregion      = 4'd0;
assign f2h_awuser        = USER;
assign f2h_awstashnid    = 11'd0;
assign f2h_awstashniden  = 1'b0;
assign f2h_awstashlpid   = 5'd0;
assign f2h_awstashlpiden = 1'b0;
assign f2h_awatop        = 6'd0;
assign f2h_awvalid       = awvalid;
assign awready           = f2h_awready;

assign f2h_wdata         = {8{wdata}};
assign f2h_wstrb         = {28'd0, wstrb} << {awaddr[4:2], 2'b00};
assign f2h_wuser         = USER;
assign f2h_wlast         = 1'b1;
assign f2h_wvalid        = wvalid;
assign wready            = f2h_wready;

assign bresp             = f2h_bresp;
assign bvalid            = f2h_bvalid;
assign f2h_bready        = bready;

assign f2h_arid          = 5'd0;
assign f2h_araddr        = {6'd0, araddr};
assign f2h_ardomain      = DOMAIN;
assign f2h_arsnoop       = 4'd0;
assign f2h_arlen         = 8'd0;
assign f2h_arsize        = arsize;
assign f2h_arburst       = arburst;
assign f2h_arlock        = 1'b0;
assign f2h_arcache       = CACHE;
assign f2h_arprot        = arprot;
assign f2h_arqos         = 4'd0;
assign f2h_arregion      = 4'd0;
assign f2h_aruser        = USER;
assign f2h_arvalid       = arvalid;
assign arready           = f2h_arready;

assign rdata             = f2h_rdata[{araddr[4:2], 5'd0} +: 32];
assign rresp             = f2h_rresp;
assign rvalid            = f2h_rvalid;
assign f2h_rready        = rready;

endmodule

`default_nettype wire
