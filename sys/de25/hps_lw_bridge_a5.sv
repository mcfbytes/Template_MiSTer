// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  hps_lw_bridge_a5.sv -- part of the DE25-Nano framework (sys/de25)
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
//  hps_lw_bridge_a5  --  the AXI4 firewall of the Agilex 5 lightweight bridge
//
//  CONTRACT.  The Agilex 5 has no bus timeout: an LW access this module does not answer is a fatal SError or a
//  hung CPU.  So, once rst has fallen:
//   * It answers every address of the 512 MB bridge (29 address bits), every burst type (FIXED, INCR, WRAP, and
//     the reserved code as INCR), every length up to 256 beats and every size, on both channels; IDs echoed,
//     BRESP/RRESP always OKAY, RLAST on the last beat of the AR's own length.  AxLOCK, AxCACHE and AxPROT are
//     accepted and ignored: an exclusive access gets OKAY (exclusive failed) and a store is performed.
//   * Every access is answered in fixed cycles of clk, whatever any other clock does: an address is accepted in
//     the cycle it is presented to an idle machine; a W beat in the cycle it is presented after its AW; a store's
//     response follows its last data beat by one cycle; a read beat is presented two cycles after its address or
//     previous beat is accepted.  Nothing but the bus's own handshakes and rst delays anything.
//   * Behind it is exactly the register bus of hps_lw_bridge.sv, for the low 2 MiB only.  At or above 2 MiB a
//     read returns 0xDEADBEEF and a store is dropped: neither lw_write nor lw_wburst pulses and lw_rdata is not
//     used, so no block decode on lw_raddr/lw_waddr[20:0] can alias a high address.
//   * Reads are pure: the register bus has no read strobe.  Only a single-beat store (AWLEN 0) reaches the bus,
//     on lw_write in the cycle its data beat is accepted.  The beats of a burst store are accepted, answered and
//     dropped, each pulsing lw_wburst.  A read samples lw_rdata in the cycle after its address (or previous beat)
//     is accepted; a read burst steps on the address's low 12 bits, so one that would cross 4 KB wraps inside it.
//   * rst (synchronous, clk; the top's ninit_done | h2f_reset, so it comes again at every warm reboot) resets
//     every register and holds the slave silent (no READY, no VALID): the HPS issues nothing while it is high.
//     Each register's initial value is its reset value, the idle state, and idle is a fixed point while no VALID
//     is presented, so a register that wakes late from configuration stays idle.  rst lasts four clk cycles or
//     more, so the HPS reset's chain (lw_arst, no reset by design) has flushed
//     whatever it woke with before the machines may be marked.
//   * An HPS reset (hps_rst_n) frees only an orphaned transaction, as hps_lw_bridge.sv does: one whose master made
//     no handshake on its channel from the reset's rise (as lw_hrst) to its fall.  On the DE25 rst (h2f_reset)
//     reaches the machines first (hrst_q <= rst | hrst), so none is marked and RESETS.freed never counts here.
//   * No constant here depends on the frequency of clk.  Clock: the board oscillator through a buffer, no PLL.
//============================================================================

module hps_lw_bridge_a5
(
	input wire         clk,          // the bridge clock, a board oscillator
	input wire         rst,          // synchronous to clk: the fabric is not yet released
	input wire         hps_rst_n,    // the HPS's fabric reset, asynchronous

	output wire        lw_hrst,      // hps_rst_n as a clk level: high while the reset is seen
	output wire  [1:0] lw_freed,     // pulses: [0] the read, [1] the write state machine was freed at a release
	output wire        present,      // the constant 1: this firewall is built
	output wire        idle,         // a register: both state machines are idle
	output wire        idle_w,       // a register: the write machine is idle (what a read through here can see)

	// AXI4 slave: the lwhps2fpga port of hps_subsys
	input wire   [3:0] awid,
	input wire  [28:0] awaddr,
	input wire   [7:0] awlen,
	input wire   [2:0] awsize,
	input wire   [1:0] awburst,
	input wire         awlock,
	input wire   [3:0] awcache,
	input wire   [2:0] awprot,
	input wire         awvalid,
	output wire        awready,
	input wire  [31:0] wdata,
	input wire   [3:0] wstrb,
	input wire         wlast,
	input wire         wvalid,
	output wire        wready,
	output wire  [3:0] bid,
	output wire  [1:0] bresp,
	output wire        bvalid,
	input wire         bready,
	input wire   [3:0] arid,
	input wire  [28:0] araddr,
	input wire   [7:0] arlen,
	input wire   [2:0] arsize,
	input wire   [1:0] arburst,
	input wire         arlock,
	input wire   [3:0] arcache,
	input wire   [2:0] arprot,
	input wire         arvalid,
	output wire        arready,
	output wire  [3:0] rid,
	output wire [31:0] rdata,
	output wire  [1:0] rresp,
	output wire        rlast,
	output wire        rvalid,
	input wire         rready,

	// the register bus of hps_lw_bridge.sv
	output wire [20:0] lw_raddr,
	input wire  [31:0] lw_rdata,     // combinational, must answer every lw_raddr
	output wire [20:0] lw_waddr,
	output wire        lw_write,     // the accepted beat of a single-beat store below 2 MiB
	output wire [31:0] lw_wdata,
	output wire  [3:0] lw_be,
	output wire        lw_wburst     // an accepted beat of a burst store below 2 MiB, dropped
);

`ifndef MISTER_LW
de25_needs_MISTER_LW guard();
`endif

assign present = 1'b1;

lw_arst hrst_c(.clk(clk), .rst_n(hps_rst_n), .q(lw_hrst));

lw_axi4_regbus #(.DW(32), .AW(29), .IW(4), .BUS(1)) fw
(
	.clk(clk), .rst(rst), .hrst(lw_hrst), .freed(lw_freed), .idle(idle), .idle_w(idle_w),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst),
	.awlock(awlock), .awcache(awcache), .awprot(awprot), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
	.arlock(arlock), .arcache(arcache), .arprot(arprot), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_raddr(lw_raddr), .lw_rdata(lw_rdata), .lw_waddr(lw_waddr), .lw_write(lw_write), .lw_wdata(lw_wdata),
	.lw_be(lw_be), .lw_wburst(lw_wburst)
);

endmodule


/* verilator lint_off DECLFILENAME */   // the firewall's state machine shares its file, as hps_lw_bridge.sv's does

//============================================================================
//  lw_axi4_regbus -- AXI4 slave -> the register bus, or (BUS = 0) no bus at all.
//  Shared by hps_lw_bridge_a5 (32-bit, the register bus) and axi4_answer_all (any width, no bus).  One
//  transaction in flight per channel; the read and write machines share nothing, so neither can hold the other.
//
//  Write order: AW is taken only by an idle machine and W only after it, so a W that precedes its AW waits (a
//  slave may wait for AWVALID before WREADY; the master may not wait for AWREADY before WVALID, so this cannot
//  deadlock).  The response follows the beat that carries WLAST.
//
//  HPS reset: the rule of lw_axi_regbus.  In the cycle hrst rises, each machine that will hold a transaction
//  after it is marked; a handshake on its own channels (R; W or B), or idle, clears the mark; in the cycle hrst
//  falls a machine still marked goes idle (freed pulses the cycle after), unless a handshake in that cycle takes
//  its normal step.  A transaction accepted while hrst is high is never marked.
//
//  rst: every register to its idle value, every READY and VALID low while it is high.  The unused state code of
//  each machine goes idle in one cycle.
//============================================================================

module lw_axi4_regbus #(
	parameter DW = 32,               // data width: 32 for the LW bridge, 128 for H2F
	parameter AW = 29,               // address width
	parameter IW = 4,                // ID width
	parameter BUS = 1                // 1: the low 2 MiB is the register bus; 0: no bus, every address reads the default
)
(
	input wire          clk,
	input wire          rst,         // synchronous
	input wire          hrst,        // the HPS reset as a clk level
	output wire   [1:0] freed,       // [0] read, [1] write: freed at the release, one cycle
	output wire         idle,        // a register: both machines are idle
	output wire         idle_w,      // a register: the write machine is idle

	input wire [IW-1:0] awid,
	input wire [AW-1:0] awaddr,
	input wire    [7:0] awlen,
	input wire    [2:0] awsize,
	input wire    [1:0] awburst,
	input wire          awlock,
	input wire    [3:0] awcache,
	input wire    [2:0] awprot,
	input wire          awvalid,
	output wire         awready,

	input wire   [DW-1:0] wdata,
	input wire [DW/8-1:0] wstrb,
	input wire            wlast,
	input wire            wvalid,
	output wire           wready,

	output wire [IW-1:0] bid,
	output wire    [1:0] bresp,
	output wire          bvalid,
	input wire           bready,

	input wire [IW-1:0] arid,
	input wire [AW-1:0] araddr,
	input wire    [7:0] arlen,
	input wire    [2:0] arsize,
	input wire    [1:0] arburst,
	input wire          arlock,
	input wire    [3:0] arcache,
	input wire    [2:0] arprot,
	input wire          arvalid,
	output wire         arready,

	output wire [IW-1:0] rid,
	output wire [DW-1:0] rdata,
	output wire    [1:0] rresp,
	output wire          rlast,
	output wire          rvalid,
	input wire           rready,

	output wire     [20:0] lw_raddr,
	input wire    [DW-1:0] lw_rdata,
	output wire     [20:0] lw_waddr,
	output wire            lw_write,
	output wire   [DW-1:0] lw_wdata,
	output wire [DW/8-1:0] lw_be,
	output wire            lw_wburst
);

localparam integer  SMXI = $clog2(DW / 8);
localparam [2:0]    SMAX = SMXI[2:0];                  // the bus's full size; a larger AxSIZE steps as this
localparam [DW-1:0] DEF  = {(DW / 32){`DE25_LW_DEFAULT}};

// above the register bus: every address of a bus-less instance, else every address at or above 2 MiB
function high(input [AW-1:0] a);
	high = (BUS == 0) ? 1'b1 : |(a >> 21);
endfunction

// burst stepping on the low 12 bits, as lw_axi_regbus: FIXED holds, INCR and the reserved code add 1 << size,
// WRAP wraps inside the (len + 1) << size container (exact for the legal lengths 2, 4, 8, 16)
function [11:0] step_addr(input [11:0] a, input [2:0] size, input [1:0] burst, input [11:0] mask);
	reg [11:0] inc;
	begin
		inc = 12'd1 << size;
		case (burst)
			2'b00:   step_addr = a;
			2'b10:   step_addr = (a & ~mask) | ((a + inc) & mask);
			default: step_addr = a + inc;
		endcase
	end
endfunction

//////////////////////////////// HPS reset ///////////////////////////////

reg  hrst_q = 1'b1;                       // reset high: a level already high at the release is no rise
wire hrst_rise = hrst & ~hrst_q;
wire hrst_fall = ~hrst & hrst_q;

always @(posedge clk) hrst_q <= rst | hrst;

////////////////////////////// read channel //////////////////////////////

localparam [1:0] R_IDLE  = 2'd0;
localparam [1:0] R_FETCH = 2'd1;          // samples lw_rdata at its end
localparam [1:0] R_DATA  = 2'd2;          // RVALID with the registered word

wire  [2:0] arsize_c = (arsize > SMAX) ? SMAX : arsize;
wire [12:0] armask   = ({5'd0, arlen} + 13'd1) << arsize_c;

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, awsize, awburst, awlock, awcache, awprot, arlock, arcache, arprot, armask[12]};
/* verilator lint_on UNUSEDSIGNAL */

reg     [1:0] rstate   = R_IDLE;
reg  [IW-1:0] rid_q    = {IW{1'b0}};
reg    [20:0] raddr_q  = 21'd0;
reg           rhigh_q  = 1'b0;
reg     [7:0] rlen_q   = 8'd0;
reg     [7:0] rbeat    = 8'd0;
reg     [2:0] rsize_q  = 3'd0;
reg     [1:0] rburst_q = 2'd0;
reg    [11:0] rmask_q  = 12'd0;
reg  [DW-1:0] rdata_q  = {DW{1'b0}};

assign arready  = !rst && (rstate == R_IDLE);
assign rvalid   = !rst && (rstate == R_DATA);
assign rdata    = rdata_q;
assign rid      = rid_q;
assign rresp    = 2'b00;
assign rlast    = (rbeat == rlen_q);
assign lw_raddr = raddr_q;

wire ar_hs  = arvalid & arready;
wire r_hs   = rvalid & rready;
wire r_hold = (rstate == R_IDLE && ar_hs) || rstate == R_FETCH ||
              (rstate == R_DATA && !(rready && rbeat == rlen_q));
reg  rmark  = 1'b0;
reg  rfreed = 1'b0;
wire r_free = hrst_fall & rmark & ~r_hs;

always @(posedge clk) begin
	if (rst) rmark <= 1'b0;
	else if (hrst_rise) rmark <= r_hold;
	else if (hrst_fall || r_hs || rstate == R_IDLE) rmark <= 1'b0;
	rfreed <= !rst && r_free;
end

always @(posedge clk) begin
	if (rst) begin
		rstate   <= R_IDLE;
		rid_q    <= {IW{1'b0}};
		raddr_q  <= 21'd0;
		rhigh_q  <= 1'b0;
		rlen_q   <= 8'd0;
		rbeat    <= 8'd0;
		rsize_q  <= 3'd0;
		rburst_q <= 2'd0;
		rmask_q  <= 12'd0;
		rdata_q  <= {DW{1'b0}};
	end
	else if (r_free) rstate <= R_IDLE;
	else case (rstate)
	R_IDLE:
		if (ar_hs) begin
			rid_q    <= arid;
			raddr_q  <= araddr[20:0];
			rhigh_q  <= high(araddr);
			rlen_q   <= arlen;
			rsize_q  <= arsize_c;
			rburst_q <= arburst;
			rmask_q  <= armask[11:0] - 12'd1;
			rbeat    <= 8'd0;
			rstate   <= R_FETCH;
		end

	R_FETCH: begin
		rdata_q <= rhigh_q ? DEF : lw_rdata;
		rstate  <= R_DATA;
	end

	R_DATA:
		if (rready) begin
			if (rbeat == rlen_q) rstate <= R_IDLE;
			else begin
				rbeat   <= rbeat + 8'd1;
				raddr_q <= {raddr_q[20:12], step_addr(raddr_q[11:0], rsize_q, rburst_q, rmask_q)};
				rstate  <= R_FETCH;
			end
		end

	default: rstate <= R_IDLE;
	endcase
end

////////////////////////////// write channel /////////////////////////////

localparam [1:0] W_IDLE = 2'd0;
localparam [1:0] W_DATA = 2'd1;
localparam [1:0] W_RESP = 2'd2;

reg     [1:0] wstate    = W_IDLE;
reg  [IW-1:0] bid_q     = {IW{1'b0}};
reg    [20:0] waddr_q   = 21'd0;
reg           wsingle_q = 1'b0;
reg           whigh_q   = 1'b0;

assign awready   = !rst && (wstate == W_IDLE);
assign wready    = !rst && (wstate == W_DATA);
assign bvalid    = !rst && (wstate == W_RESP);
assign bid       = bid_q;
assign bresp     = 2'b00;
assign lw_waddr  = waddr_q;
wire   w_beat    = wvalid & wready;
assign lw_write  = w_beat &  wsingle_q & ~whigh_q;
assign lw_wburst = w_beat & ~wsingle_q & ~whigh_q;
assign lw_wdata  = wdata;
assign lw_be     = wstrb;

wire aw_hs  = awvalid & awready;
wire w_hs   = w_beat | (bvalid & bready);
wire w_hold = (wstate == W_IDLE && aw_hs) || wstate == W_DATA || (wstate == W_RESP && !bready);
reg  wmark  = 1'b0;
reg  wfreed = 1'b0;
wire w_free = hrst_fall & wmark & ~w_hs;

always @(posedge clk) begin
	if (rst) wmark <= 1'b0;
	else if (hrst_rise) wmark <= w_hold;
	else if (hrst_fall || w_hs || wstate == W_IDLE) wmark <= 1'b0;
	wfreed <= !rst && w_free;
end

always @(posedge clk) begin
	if (rst) begin
		wstate    <= W_IDLE;
		bid_q     <= {IW{1'b0}};
		waddr_q   <= 21'd0;
		wsingle_q <= 1'b0;
		whigh_q   <= 1'b0;
	end
	else if (w_free) wstate <= W_IDLE;
	else case (wstate)
	W_IDLE:
		if (aw_hs) begin
			bid_q     <= awid;
			waddr_q   <= awaddr[20:0];
			wsingle_q <= (awlen == 8'd0);
			whigh_q   <= high(awaddr);
			wstate    <= W_DATA;
		end

	W_DATA: if (wvalid && wlast) wstate <= W_RESP;

	W_RESP: if (bready) wstate <= W_IDLE;

	default: wstate <= W_IDLE;
	endcase
end

////////////////////////////////// idle //////////////////////////////////

// the next states, registered: 1 exactly while the machine(s) will be in IDLE
reg idle_q  = 1'b1;
reg idlew_q = 1'b1;

always @(posedge clk) begin
	idle_q  <= rst || (!(r_hold && !r_free) && !(w_hold && !w_free));
	idlew_q <= rst || !(w_hold && !w_free);
end

assign idle   = idle_q;
assign idle_w = idlew_q;
assign freed  = {wfreed, rfreed};

endmodule

/* verilator lint_on DECLFILENAME */
`default_nettype wire
