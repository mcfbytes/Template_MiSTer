//============================================================================
//  ddr_axi4.sv -- part of the DE25 framework
//  SPDX-License-Identifier: GPL-3.0-or-later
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
`ifdef LW_TB_CDC
`timescale 1ns/1ps
`endif
// Every register's declaration initialiser is also its reset value; correctness rests on the reset alone. The
// bench macro DDR_TB_XSTART removes the initialisers, so a register the reset misses stays X.
`ifdef DDR_TB_XSTART
`define DDR_IV
`else
`define DDR_IV = '0
`endif

// ddr_axi4: the one fabric master into HPS DDR. Three Avalon-MM slaves of sysmem_lite's shapes (ram1, the core's
// DDRAM port; ram2, audio; vbuf, the scaler) onto the F2SDRAM AXI4 port: 256-bit data, 40-bit address, ID 0.
// Its contract:
//  * Window. CPU physical = core byte address + DDR_OFS. A client burst any byte of which lies outside core
//    [DDR_LO, DDR_HI) never reaches AXI: a write is accepted and dropped, a read returns zeros, and `oob` counts
//    it (saturating). Each AXI burst is compared again, at its issue, against the same constants; AxADDR[39:32]
//    are constant 0. So the master can reach [DDR_OFS + DDR_LO, DDR_OFS + DDR_HI) and nothing else; the guard
//    refuses a window whose end passes 2^32, where the 32-bit sum would wrap.
//  * Run and idle. A new AXI transaction starts only while `run` reads 1 (sampled one register after the input).
//    When it falls, every transaction already started completes, all its beats; then `idle` (a register) reads 1,
//    and only then: idle = 1 means no AW, W, B, AR or R is outstanding and none can start before run rises.
//    While run is 0 the clients are served as usual: writes are taken and dropped, reads answered with zeros. A
//    dropped write or a zero read waits only behind its own port's earlier work, never behind another port's
//    transaction, so a slave that stops answering holds only the ports whose transactions it holds.
//  * Drained. `drained` (a register) is idle's terms and, for every port, no segment queued, no write beat claimed,
//    no read room reserved, and, while its clk side reads open, no command at its FIFO's head or in its splitter
//    and no read word left in its read FIFO: every word a client was owed has been handed to its c side (a c side
//    whose clock stops with words left keeps drained 0). A reset then loses nothing but a command the client gave
//    in the last few cycles, not yet crossed. idle alone does not say this (the ports' zero reads and dropped
//    writes are local); a closed port's queues are lost anyway.
//  * Idle bound. Let the slave hold each AW, W beat and AR at most L cycles before its ready, and give each B,
//    first R beat and later R beat at most L cycles after the handshake it follows. Then idle rises at most
//    2 + max(WR_OUT, RD_OUT) * (MAXB * (L + 4) + 2 * L + 2) clk cycles after run falls (defaults: 18 * L + 68).
//    Exactly: with run low, idle is 1 by the second clk edge after the last B, last R beat or AW/AR handshake that
//    leaves nothing owed, and by the third after run falls with nothing owed. A slave that never answers keeps
//    idle at 0.
//  * Every AXI burst finishes, whatever a client does. A write burst is issued only once all its data is in this
//    module's FIFO, so W never waits on a client; a read burst is issued only once its FIFO room is reserved, so
//    RREADY never waits on a client. A stopped client clock leaves its partial burst in the FIFO, unissued.
//  * A client's reset request (ram1_reset_req, ram2_reset_req, vbuf_reset_req: levels on the port's clock) never
//    costs a word the client is owed, because the real clients (ddr_svc, the cores' ddram pattern) have no reset
//    and wait for it forever. While it is high the port serves as usual: read words still owed are delivered,
//    waitrequest stays low but for FIFO room, and a command taken while it is high is answered like one outside
//    the window (a write taken and dropped, a read answered with zeros; oob does not count it). A write burst open
//    when it rises is completed by the port with empty beats (byte enables 0), one each cycle the FIFO has room,
//    to the burst's end, whether the request has fallen or not; a client beat in such a cycle is that empty beat.
//    So a client that keeps writing through the request without gaps (the ddram pattern) ends its burst in step;
//    a client that the request resets must hold it until the burst's end, or its next write's first beats fill
//    the old burst. f2sdram_safe_terminator (the DE10) does the same with three differences: it ignores a command
//    taken during the request (a read gets no data at all); it cuts a read waiting for its command handshake; and
//    it passes the slave's waitrequest through. While a write burst is open a read waits (waitrequest high while
//    read is high and write low), so a read presented during a completion is held, not lost.
//  * Shape. INCR bursts of full-width beats (AxSIZE 5), none crossing 4 KiB, at most MAXB beats; client words
//    are packed into 32-byte beats within a burst and placed by WSTRB; reads pick the lanes. Order per client is
//    the Avalon order for every byte: a client's read waits only for its earlier writes it could overtake, those
//    whose 32-byte beats overlap its own and whose B has not come (at most WR_OUT; the `hazard` block says why
//    that set is complete; ddr_axi4_hz holds the 3 x 4 compares, each a page equality and two 8-bit magnitudes
//    against a write's end registered at its grant, combinational on the grant path); its write waits for
//    all its earlier reads' last R (AXI orders neither way between the channels, and the scaler reads its words
//    before it writes). Clients are not ordered against each other.
//    Up to WR_OUT writes and RD_OUT reads (each 1..4) are in flight at once.
//  * Arbitration per direction: vbuf, then ram2, then ram1; a ready ram1 or ram2 passed over AGE times wins the
//    next grant (an aged ram1 first), so ram1 waits at most AGE grants of its direction.
//  * Throughput, a slave answering L clk after each AW/AR/WLAST and ready otherwise (measured, bench arm T, at
//    L 8/32/64). Alone, vbuf 16-word reads back to back: 1422/611/346 MB/s with RD_OUT 1, 1600/1600/1224 with
//    RD_OUT 4. The scaler's pattern (one 16-word read outstanding, a 16-word write after each read's words, the
//    next read elsewhere) with ram1 single-word reads each waiting for its word, at L 32/64: RD_OUT 1, scaler
//    reads 333/182 MB/s, worst read 60/124 clk, ram1's worst 82/142 clk; RD_OUT 4, 343/242 MB/s, 56/89 clk, ram1
//    62/91 clk. With the order rule of e5744d2..33d7da3 (a read waited for every earlier write's B) the same
//    runs gave 195/112 and 226/144 MB/s. Its reads alone at one outstanding reach 451/288 MB/s: the remaining
//    limit is the pattern's own one read in flight and the time of its writes. 1080p60 needs 373 MB/s (24 bpp).
//  * `port_open[0]` (ram1) and `port_open[1]` (ram2), on clk: the clk side of that cross-clock port reads open,
//    its handshake complete and no lone reset of the other side seen since. 0 from rst until the handshake opens
//    (some 20 cycles of the slower clock after both resets), and 0 for good, until the next rst, once either side
//    has been reset alone (the clk side sees a client side's lone reset within four of its cycles after the code
//    crosses). A 0 while the host wants the core entered means its DDRAM (ram1) or audio (ram2) path is dead:
//    the client is held by waitrequest. For a shell status word; vbuf (on clk) has no such state.
//  * `rerr` is sticky until reset: a non-OKAY B or R, a misplaced RLAST, a non-zero ID, a stray B or R. Read
//    beats answered non-OKAY are delivered as zeros.
//  * Resets. rst (clk; also vbuf's), rst_ram1 (ram1_clk), rst_ram2 (ram2_clk): synchronous, every register of
//    their domain, in any order and of any length. The handshake codes are the one exception: each side's (g_hs:
//    its code ddrh_*_lwx, its copy of the far code, its publish flag and delay) also takes that side's reset
//    asynchronously, so a side whose clock has not run yet, or never runs, reads as reset (code 00) to the other
//    side, never as its power-up value. Each reset input must therefore be a register output, free of glitches
//    (the top's de25_rst_sync cells); its release stays synchronous to the side's clock. Flops with an
//    asynchronous clear cannot become Hyper-Registers, which matters only for these few. The three resets are the
//    configuration reset and the warm reboot (the HPS itself resetting); every domain is reset in each such
//    episode, its reset taking effect when its clock runs. A cross-clock port opens only once both its sides have
//    come out of reset (a handshake through the crossing), so a client clock stopped through the reset, started
//    later, or never running (the Template ties DDRAM_CLK to 0) leaves that port closed (waitrequest high, nothing
//    issued, no pointer trusted) and the other two served. A reset of one side alone while the port is open (every
//    clock running) closes the port until the other side's reset: the open side finishes the bursts it has granted
//    (idle still rises), grants nothing more, and its client is held by waitrequest; a c side reset alone loses
//    the words its client was owed, a clk side reset alone abandons the AXI side as below. Two write losses come
//    with a lone reset, both silent to the client: after a c side's, the part of an accepted write not yet granted
//    is never issued; after the clk side's, every word the c side accepted in the few client cycles before it saw
//    the clk side leave (two synchroniser stages and two agreeing samples) is acknowledged and never written. A
//    closed c side does not deliver the read words still in its FIFO either: a client with no reset of its own
//    waits for its domain's reset. `port_open` shows the host which cross-clock ports are open. Each side's
//    published FIFO pointers hold from its reset until it has seen the other side fresh, so the open side never
//    reads a pointer the reset moved (the g_hs block). While a domain is in reset its port holds waitrequest and
//    the AXI valids are low from the first clk edge of rst: the slave sees the burst in flight abandoned,
//    AWVALID/ARVALID/WVALID falling mid-burst with no WLAST and the B and R owed never taken. That is safe only
//    because the HPS is resetting with it; any other reset must follow a stop with idle read 1.
// Clocks: clk is the DDR clock (clk_ddr, a 100 MHz PLL output), which also clocks vbuf, run and the status
// outputs. ram1 and ram2 cross through dual-clock FIFOs whose Gray pointers cross through lw_sync (lw_cdc.sv), and
// through a 2-bit opening handshake (two lw_sync bits, each code taken on two agreeing samples). A Gray pointer
// is correct only while every bus's skew stays below the period of the clock that writes it; with the tree's 5 ns
// skew groups (lw_bridge.sdc, 0.8 of the period they serve) that sets the client-clock ceiling at 160 MHz
// (clk_ddr is 100 MHz). The top's SDC owes twelve set_max_skew 5 ns groups, one per bus, never one glob: for p in
// p_ram1, p_ram2 and f in f_cmd, f_wr, f_rd, the bus p|f|g_x.ddrf_w_lwgray[*] -> p|f|g_x.w_sync|lws0_q[*] and the
// bus p|f|g_x.ddrf_r_lwgray[*] -> p|f|g_x.r_sync|lws0_q[*]. The handshake codes p|g_hs.ddrh_c_lwx and
// p|g_hs.ddrh_k_lwx need no skew group (each code step is one bit, and a torn reset code leads where the whole one
// does), but the protocol does rest on a code arriving after the pointers it fences, which are published three
// source cycles earlier (cdl, kdl): that holds only under the tree's set_net_delay -max 8.0 on *_lwx* and
// *_lwgray* (lw_bridge.sdc), which the top must apply to these registers too.

module ddr_axi4 #(
	parameter [31:0] DDR_LO  = 32'h1E00_0000,   // the window, core byte addresses; multiples of 32
	parameter [31:0] DDR_HI  = 32'h4000_0000,
	parameter [31:0] DDR_OFS = 32'h8000_0000,   // CPU physical = core address + DDR_OFS
	parameter  [3:0] AXCACHE = 4'h2,            // Altera's F2SDRAM adapter values
	parameter  [2:0] AXPROT  = 3'b011,
	parameter  [7:0] AXUSER  = 8'hE0,            // AWUSER and ARUSER; WUSER is 0, AxREGION 0, AxLOCK 0
	parameter  [3:0] AXQOS   = 4'h0,
	parameter        RD_OUT  = 1,               // real reads in flight, 1..4
	parameter        WR_OUT  = 1,               // real writes in flight, 1..4
	parameter        MAXB    = 16,              // longest AXI burst, beats, 1..(1 << DA)
	parameter        DA      = 5,               // log2 of each data FIFO's depth in 32-byte beats, 1..8
	parameter        CA      = 2,               // log2 of each command FIFO's depth
	parameter        AGE     = 4                // grants a ready ram1/ram2 may be passed over, 1..7
)
(
	input wire          clk,          // clk_ddr: the AXI side, vbuf, run and the status outputs
	input wire          rst,
	input wire          run,          // DDR_CTRL.RUN
	output reg          idle `DDR_IV, // SHELL_STAT.ddr_idle
	output reg          drained `DDR_IV, // idle, and every port's local queues empty (the contract)
	output reg   [15:0] oob `DDR_IV,  // client bursts outside the window, saturating
	output reg          rerr `DDR_IV,
	output wire   [1:0] port_open,    // {ram2, ram1}: the cross-clock port is open (see the contract)

	input wire          ram1_clk,
	input wire          rst_ram1,
	input wire          ram1_reset_req,
	input wire   [28:0] ram1_address,
	input wire    [7:0] ram1_burstcount,
	output wire         ram1_waitrequest,
	output wire  [63:0] ram1_readdata,
	output wire         ram1_readdatavalid,
	input wire          ram1_read,
	input wire   [63:0] ram1_writedata,
	input wire    [7:0] ram1_byteenable,
	input wire          ram1_write,

	input wire          ram2_clk,
	input wire          rst_ram2,
	input wire          ram2_reset_req,
	input wire   [28:0] ram2_address,
	input wire    [7:0] ram2_burstcount,
	output wire         ram2_waitrequest,
	output wire  [63:0] ram2_readdata,
	output wire         ram2_readdatavalid,
	input wire          ram2_read,
	input wire   [63:0] ram2_writedata,
	input wire    [7:0] ram2_byteenable,
	input wire          ram2_write,

	input wire          vbuf_reset_req,   // vbuf is on clk
	input wire   [27:0] vbuf_address,
	input wire    [7:0] vbuf_burstcount,
	output wire         vbuf_waitrequest,
	output wire [127:0] vbuf_readdata,
	output wire         vbuf_readdatavalid,
	input wire          vbuf_read,
	input wire  [127:0] vbuf_writedata,
	input wire   [15:0] vbuf_byteenable,
	input wire          vbuf_write,

	// F2SDRAM AXI4 master, on clk
	output wire   [4:0] m_awid,
	output reg   [39:0] m_awaddr `DDR_IV,
	output reg    [7:0] m_awlen `DDR_IV,
	output wire   [2:0] m_awsize,
	output wire   [1:0] m_awburst,
	output wire         m_awlock,
	output wire   [3:0] m_awcache,
	output wire   [2:0] m_awprot,
	output wire   [3:0] m_awqos,
	output wire   [7:0] m_awuser,
	output wire   [3:0] m_awregion,
	output reg          m_awvalid `DDR_IV,
	input wire          m_awready,
	output wire [255:0] m_wdata,
	output wire  [31:0] m_wstrb,
	output wire         m_wlast,
	output wire   [7:0] m_wuser,
	output wire         m_wvalid,
	input wire          m_wready,
	input wire    [4:0] m_bid,
	input wire    [1:0] m_bresp,
	input wire          m_bvalid,
	output wire         m_bready,
	output wire   [4:0] m_arid,
	output reg   [39:0] m_araddr `DDR_IV,
	output reg    [7:0] m_arlen `DDR_IV,
	output wire   [2:0] m_arsize,
	output wire   [1:0] m_arburst,
	output wire         m_arlock,
	output wire   [3:0] m_arcache,
	output wire   [2:0] m_arprot,
	output wire   [3:0] m_arqos,
	output wire   [7:0] m_aruser,
	output wire   [3:0] m_arregion,
	output reg          m_arvalid `DDR_IV,
	input wire          m_arready,
	input wire    [4:0] m_rid,
	input wire  [255:0] m_rdata,
	input wire    [1:0] m_rresp,
	input wire          m_rlast,
	input wire          m_rvalid,
	output wire         m_rready
);

// The crossings are lw_cdc.sv's cells, built with either floor.
`ifndef MISTER_LW
`ifndef MISTER_OCRAM
ddr_axi4_needs_MISTER_LW cdc_guard();
`endif
`endif
generate
	if (MAXB < 1 || MAXB > (1 << DA) || MAXB > 256 || RD_OUT < 1 || RD_OUT > 4 || WR_OUT < 1 || WR_OUT > 4 ||
	    AGE < 1 || AGE > 7 || DA < 1 || DA > 8 || CA < 1 ||
	    DDR_LO[4:0] != 5'd0 || DDR_HI[4:0] != 5'd0 || DDR_LO >= DDR_HI ||
	    ({1'b0, DDR_OFS} + {1'b0, DDR_HI}) > 33'h1_0000_0000 || ({1'b0, DDR_OFS} + {1'b0, DDR_LO}) > 33'h1_0000_0000)
		begin : g_bad ddr_axi4_bad_geometry geometry_guard(); end
endgenerate

assign m_awid    = 5'd0;
assign m_awsize  = 3'd5;
assign m_awburst = 2'b01;
assign m_awlock  = 1'b0;
assign m_awcache = AXCACHE;
assign m_awprot  = AXPROT;
assign m_awqos   = AXQOS;
assign m_awuser  = AXUSER;
assign m_awregion = 4'h0;
assign m_wuser   = 8'h00;
assign m_arid    = 5'd0;
assign m_arsize  = 3'd5;
assign m_arburst = 2'b01;
assign m_arlock  = 1'b0;
assign m_arcache = AXCACHE;
assign m_arprot  = AXPROT;
assign m_arqos   = AXQOS;
assign m_aruser  = AXUSER;
assign m_arregion = 4'h0;

// ports: 0 ram1, 1 ram2, 2 vbuf
wire   [2:0] sp_v, sp_w, sp_ok, sp_rdy, oob_p, w_rdy, r_rdy, p_quiet;
wire   [7:0] sp_n  [0:2];
wire  [26:0] sp_a  [0:2];
wire [287:0] w_q   [0:2];
reg    [2:0] take, w_pop, r_push;
wire   [2:0] real_c;
wire         r_bad = m_rresp != 2'b00;   // the port hands such a beat over as zeros

ddr_axi4_port #(.CW(64), .AWID(29), .XCLK(1), .CA(CA), .DA(DA), .MAXB(MAXB), .LO(DDR_LO), .HI(DDR_HI)) p_ram1
(
	.c_clk(ram1_clk), .c_rst(rst_ram1), .c_req(ram1_reset_req), .c_address(ram1_address),
	.c_burstcount(ram1_burstcount), .c_waitrequest(ram1_waitrequest), .c_readdata(ram1_readdata),
	.c_readdatavalid(ram1_readdatavalid), .c_read(ram1_read), .c_writedata(ram1_writedata),
	.c_byteenable(ram1_byteenable), .c_write(ram1_write),
	.clk(clk), .rst(rst), .sp_v(sp_v[0]), .sp_w(sp_w[0]), .sp_n(sp_n[0]), .sp_a(sp_a[0]), .sp_ok(sp_ok[0]),
	.sp_rdy(sp_rdy[0]), .opened(port_open[0]), .quiet(p_quiet[0]), .take(take[0]), .take_real(real_c[0]), .oob_p(oob_p[0]),
	.w_q(w_q[0]), .w_rdy(w_rdy[0]), .w_pop(w_pop[0]), .r_rdy(r_rdy[0]), .r_push(r_push[0]), .r_data(m_rdata), .r_bad(r_bad)
);

ddr_axi4_port #(.CW(64), .AWID(29), .XCLK(1), .CA(CA), .DA(DA), .MAXB(MAXB), .LO(DDR_LO), .HI(DDR_HI)) p_ram2
(
	.c_clk(ram2_clk), .c_rst(rst_ram2), .c_req(ram2_reset_req), .c_address(ram2_address),
	.c_burstcount(ram2_burstcount), .c_waitrequest(ram2_waitrequest), .c_readdata(ram2_readdata),
	.c_readdatavalid(ram2_readdatavalid), .c_read(ram2_read), .c_writedata(ram2_writedata),
	.c_byteenable(ram2_byteenable), .c_write(ram2_write),
	.clk(clk), .rst(rst), .sp_v(sp_v[1]), .sp_w(sp_w[1]), .sp_n(sp_n[1]), .sp_a(sp_a[1]), .sp_ok(sp_ok[1]),
	.sp_rdy(sp_rdy[1]), .opened(port_open[1]), .quiet(p_quiet[1]), .take(take[1]), .take_real(real_c[1]), .oob_p(oob_p[1]),
	.w_q(w_q[1]), .w_rdy(w_rdy[1]), .w_pop(w_pop[1]), .r_rdy(r_rdy[1]), .r_push(r_push[1]), .r_data(m_rdata), .r_bad(r_bad)
);

ddr_axi4_port #(.CW(128), .AWID(28), .XCLK(0), .CA(CA), .DA(DA), .MAXB(MAXB), .LO(DDR_LO), .HI(DDR_HI)) p_vbuf
(
	.c_clk(clk), .c_rst(rst), .c_req(vbuf_reset_req), .c_address(vbuf_address),
	.c_burstcount(vbuf_burstcount), .c_waitrequest(vbuf_waitrequest), .c_readdata(vbuf_readdata),
	.c_readdatavalid(vbuf_readdatavalid), .c_read(vbuf_read), .c_writedata(vbuf_writedata),
	.c_byteenable(vbuf_byteenable), .c_write(vbuf_write),
	.clk(clk), .rst(rst), .sp_v(sp_v[2]), .sp_w(sp_w[2]), .sp_n(sp_n[2]), .sp_a(sp_a[2]), .sp_ok(sp_ok[2]),
	.sp_rdy(sp_rdy[2]), .opened(), .quiet(p_quiet[2]), .take(take[2]), .take_real(real_c[2]), .oob_p(oob_p[2]),
	.w_q(w_q[2]), .w_rdy(w_rdy[2]), .w_pop(w_pop[2]), .r_rdy(r_rdy[2]), .r_push(r_push[2]), .r_data(m_rdata), .r_bad(r_bad)
);

// The second compare, on the address an AXI burst is issued with: constants only.
function automatic in_win(input [26:0] a, input [7:0] n);
	reg [32:0] s, e;
	begin
		s      = {1'b0, a, 5'd0};
		e      = s + {20'd0, n, 5'd0};
		in_win = n != 8'd0 && s >= {1'b0, DDR_LO} && e <= {1'b0, DDR_HI};
	end
endfunction

// an aged ram1, an aged ram2, vbuf, ram2, ram1
function automatic [2:0] pick(input [2:0] cand, input aged0, input aged1);
	pick = (cand[0] & aged0) ? 3'b001 : (cand[1] & aged1) ? 3'b010 : cand[2] ? 3'b100 :
	       cand[1] ? 3'b010 : cand[0] ? 3'b001 : 3'b000;
endfunction

function automatic [1:0] idx(input [2:0] g);
	idx = g[2] ? 2'd2 : {1'b0, g[1]};
endfunction

function automatic [2:0] age_n(input [2:0] a, input granted, input cand, input any);
	age_n = granted ? 3'd0 : (any && cand && a != AGE) ? a + 3'd1 : a;
endfunction

reg run_r `DDR_IV;
genvar gc;
for (gc = 0; gc < 3; gc = gc + 1) begin : g_real
	assign real_c[gc] = run_r & sp_ok[gc] & in_win(sp_a[gc], sp_n[gc]);
end

/////////////////////////////// writes ////////////////////////////////////

// real writes in grant order, {port, beats}: issued at wq_wp, their W at wq_wr, their B at wq_bp
reg  [7:0] wq_c `DDR_IV;            // 4 x 2 bits
reg [31:0] wq_n `DDR_IV;            // 4 x 8 bits
reg  [2:0] wq_wp `DDR_IV, wq_wr `DDR_IV, wq_bp `DDR_IV;
reg  [7:0] wbeat `DDR_IV;
reg [107:0] wq_a `DDR_IV;           // 4 x 27 bits: each write's first beat, core byte address [31:5]
reg  [31:0] wq_e `DDR_IV;           // 4 x 8 bits: its end beat in its 4 KiB page, 1..128
reg  [2:0] wage0 `DDR_IV, wage1 `DDR_IV;

// real reads in grant order, {port, beats}
reg  [7:0] rq_c `DDR_IV;
reg [31:0] rq_n `DDR_IV;
reg  [2:0] rq_wp `DDR_IV, rq_rp `DDR_IV;
reg  [7:0] rbeat `DDR_IV;
reg  [2:0] rcnt0 `DDR_IV, rcnt1 `DDR_IV, rcnt2 `DDR_IV;
reg  [2:0] rage0 `DDR_IV, rage1 `DDR_IV;

wire [2:0] wr_out = wq_wp - wq_bp;
wire [2:0] rd_out = rq_wp - rq_rp;

// The read hazard. A read split of port p waits while a real write of port p whose beats overlap the split's
// beats is unanswered (AW granted, B not yet taken): the wq entries from wq_bp, wr_out of them, at most WR_OUT.
// That set holds every earlier write of p the read could overtake: p's commands leave its FIFO in order through
// one splitter, so a read is offered only once every earlier write of p has been granted, and a granted write is
// in wq until its B (a dropped write writes nothing). The compare is on 32-byte beats, so a read sharing even one
// byte with such a write shares its beat; it errs only toward waiting.
// Each write's end beat is registered at its grant (wq_e). hz itself is not registered: a read loaded on the
// edge that grants an earlier write's last split must see that entry at once.
// Neither a write nor a split crosses 4 KiB, so two overlap only in one page, by their 7-bit places in it.
wire [2:0] hz;
ddr_axi4_hz hazard (.wp(wq_wp), .bp(wq_bp), .wq_c(wq_c), .wq_a(wq_a), .wq_e(wq_e),
                    .sp_a({sp_a[2], sp_a[1], sp_a[0]}), .sp_n({sp_n[2], sp_n[1], sp_n[0]}), .hz(hz));
wire [2:0] rcnt_z = {rcnt2 == 3'd0, rcnt1 == 3'd0, rcnt0 == 3'd0};

wire       aw_ok   = !m_awvalid && wr_out < WR_OUT;
wire [2:0] wcand   = sp_v & sp_w & sp_rdy & rcnt_z & (~real_c | {3{aw_ok}});
wire [2:0] gw      = pick(wcand, wage0 == AGE, wage1 == AGE);
wire [1:0] gwi     = idx(gw);
wire       gw_any  = |gw;
wire       gw_real = gw_any & real_c[gwi];

wire [1:0] wh_c    = wq_c[wq_wr[1:0] * 2 +: 2];
wire [7:0] wh_n    = wq_n[wq_wr[1:0] * 8 +: 8];
wire       wh_v    = wq_wp != wq_wr;
wire       wh_last = wbeat == wh_n - 8'd1;
assign m_wvalid = wh_v & w_rdy[wh_c];
assign m_wdata  = w_q[wh_c][255:0];
assign m_wstrb  = w_q[wh_c][287:256];
assign m_wlast  = wh_last;
wire       wgo     = m_wvalid & m_wready;
assign m_bready = 1'b1;
wire       b_take  = m_bvalid && wr_out != 3'd0;

/////////////////////////////// reads /////////////////////////////////////

wire       ar_ok   = !m_arvalid && rd_out < RD_OUT;
wire [2:0] rcand   = sp_v & ~sp_w & sp_rdy & ~hz & (~real_c | {3{ar_ok}});
wire [2:0] gr      = pick(rcand, rage0 == AGE, rage1 == AGE);
wire [1:0] gri     = idx(gr);
wire       gr_any  = |gr;
wire       gr_real = gr_any & real_c[gri];

wire [1:0] rh_c    = rq_c[rq_rp[1:0] * 2 +: 2];
wire [7:0] rh_n    = rq_n[rq_rp[1:0] * 8 +: 8];
wire       rh_v    = rq_wp != rq_rp;
wire       rh_last = rbeat == rh_n - 8'd1;
assign m_rready = rh_v ? r_rdy[rh_c] : 1'b1;   // with no read owed, a stray beat is taken and flagged
wire       rgo     = m_rvalid & m_rready & rh_v;
wire       r_done  = rgo & rh_last;

always @(*) begin
	take   = gw | gr;
	w_pop  = 3'd0;
	r_push = 3'd0;
	w_pop[wh_c]  = wgo;
	r_push[rh_c] = rgo;
end

wire [16:0] oob_sum = {1'b0, oob} + {16'd0, oob_p[0]} + {16'd0, oob_p[1]} + {16'd0, oob_p[2]};

always @(posedge clk) begin
	if (rst) begin
		run_r <= 1'b0;
		idle  <= 1'b0;
		drained <= 1'b0;
		oob   <= 16'd0;
		rerr  <= 1'b0;
		m_awvalid <= 1'b0; m_awaddr <= 40'd0; m_awlen <= 8'd0;
		m_arvalid <= 1'b0; m_araddr <= 40'd0; m_arlen <= 8'd0;
		wq_c <= 8'd0; wq_n <= 32'd0; wq_wp <= 3'd0; wq_wr <= 3'd0; wq_bp <= 3'd0; wbeat <= 8'd0;
		wq_a <= 108'd0; wq_e <= 32'd0; wage0 <= 3'd0; wage1 <= 3'd0;
		rq_c <= 8'd0; rq_n <= 32'd0; rq_wp <= 3'd0; rq_rp <= 3'd0; rbeat <= 8'd0;
		rcnt0 <= 3'd0; rcnt1 <= 3'd0; rcnt2 <= 3'd0; rage0 <= 3'd0; rage1 <= 3'd0;
	end
	else begin
		run_r <= run;

		// write grant: a real one is queued and its AW raised; a dropped one lives in its port alone
		if (gw_real) begin
			wq_c[wq_wp[1:0] * 2 +: 2] <= gwi;
			wq_n[wq_wp[1:0] * 8 +: 8] <= sp_n[gwi];
			wq_a[wq_wp[1:0] * 27 +: 27] <= sp_a[gwi];
			wq_e[wq_wp[1:0] * 8 +: 8] <= {1'b0, sp_a[gwi][6:0]} + sp_n[gwi];
			wq_wp     <= wq_wp + 3'd1;
			m_awvalid <= 1'b1;
			m_awaddr  <= {8'd0, DDR_OFS + {sp_a[gwi], 5'd0}};
			m_awlen   <= sp_n[gwi] - 8'd1;
		end
		else if (m_awready) m_awvalid <= 1'b0;
		wage0 <= age_n(wage0, gw[0], wcand[0], gw_any);
		wage1 <= age_n(wage1, gw[1], wcand[1], gw_any);

		if (wgo) begin
			wbeat <= wh_last ? 8'd0 : wbeat + 8'd1;
			if (wh_last) wq_wr <= wq_wr + 3'd1;
		end
		if (b_take) wq_bp <= wq_bp + 3'd1;
		if (m_bvalid && (wr_out == 3'd0 || m_bresp != 2'b00 || m_bid != 5'd0)) rerr <= 1'b1;

		// read grant
		if (gr_real) begin
			rq_c[rq_wp[1:0] * 2 +: 2] <= gri;
			rq_n[rq_wp[1:0] * 8 +: 8] <= sp_n[gri];
			rq_wp     <= rq_wp + 3'd1;
			m_arvalid <= 1'b1;
			m_araddr  <= {8'd0, DDR_OFS + {sp_a[gri], 5'd0}};
			m_arlen   <= sp_n[gri] - 8'd1;
		end
		else if (m_arready) m_arvalid <= 1'b0;
		rage0 <= age_n(rage0, gr[0], rcand[0], gr_any);
		rage1 <= age_n(rage1, gr[1], rcand[1], gr_any);

		if (rgo) begin
			rbeat <= rh_last ? 8'd0 : rbeat + 8'd1;
			if (rh_last) rq_rp <= rq_rp + 3'd1;
		end
		rcnt0 <= rcnt0 + ((gr_real && gri == 2'd0) ? 3'd1 : 3'd0) - ((r_done && rh_c == 2'd0) ? 3'd1 : 3'd0);
		rcnt1 <= rcnt1 + ((gr_real && gri == 2'd1) ? 3'd1 : 3'd0) - ((r_done && rh_c == 2'd1) ? 3'd1 : 3'd0);
		rcnt2 <= rcnt2 + ((gr_real && gri == 2'd2) ? 3'd1 : 3'd0) - ((r_done && rh_c == 2'd2) ? 3'd1 : 3'd0);
		if (m_rvalid && m_rready && (!rh_v || m_rresp != 2'b00 || m_rlast != rh_last || m_rid != 5'd0))
			rerr <= 1'b1;

		idle <= !run_r && !m_awvalid && !m_arvalid && wr_out == 3'd0 && wq_wr == wq_wp && rd_out == 3'd0;
		drained <= !run_r && !m_awvalid && !m_arvalid && wr_out == 3'd0 && wq_wr == wq_wp && rd_out == 3'd0 && (&p_quiet);
		oob  <= oob_sum[16] ? 16'hFFFF : oob_sum[15:0];
	end
end

`ifdef DDR_TB_XSTART
wire tb_x = (^{run_r, idle, drained, oob, rerr, m_awvalid, m_awaddr, m_awlen, m_arvalid, m_araddr, m_arlen, wq_c, wq_n,
               wq_wp, wq_wr, wq_bp, wbeat, wq_a, wq_e, wage0, wage1, rq_c, rq_n, rq_wp, rq_rp, rbeat,
               rcnt0, rcnt1, rcnt2, rage0, rage1} === 1'bx) || p_ram1.tb_x || p_ram2.tb_x || p_vbuf.tb_x;
`endif

endmodule

// The read hazard's compares, over the four places of the write queue and not from its oldest on: hz[p] when a write of
// port p at a place in [bp, wp) shares a beat with port p's split. tb/de25/ddr_hz.sh proves it against the older form.
module ddr_axi4_hz
(
	input wire    [2:0] wp,
	input wire    [2:0] bp,
	input wire    [7:0] wq_c,           // 4 x 2 bits: port
	input wire  [107:0] wq_a,           // 4 x 27: first beat
	input wire   [31:0] wq_e,           // 4 x 8: end beat in its page
	input wire   [80:0] sp_a,           // 3 x 27: the split's first beat
	input wire   [23:0] sp_n,           // 3 x 8: its beats
	output reg    [2:0] hz
);
wire [2:0] used = wp - bp;
integer p, e;
reg [1:0] age;
reg [7:0] sp_e;
always @(*) begin
	hz   = 3'd0;
	age  = 2'd0;
	sp_e = 8'd0;
	for (p = 0; p < 3; p = p + 1) begin
		sp_e = {1'b0, sp_a[p * 27 +: 7]} + sp_n[p * 8 +: 8];
		for (e = 0; e < 4; e = e + 1) begin
			age = e[1:0] - bp[1:0];
			if ({1'b0, age} < used && wq_c[e * 2 +: 2] == p[1:0] && wq_a[e * 27 + 7 +: 20] == sp_a[p * 27 + 7 +: 20] &&
			    {1'b0, wq_a[e * 27 +: 7]} < sp_e && {1'b0, sp_a[p * 27 +: 7]} < wq_e[e * 8 +: 8])
				hz[p] = 1'b1;
		end
	end
end
endmodule

// One client port: the Avalon slave on c_clk, its three FIFOs, the open command's splitter on clk, and the
// port's segment queues. Command FIFO {write, burstcount, byte address}; write FIFO {strobes, beat}, one entry
// per 32-byte beat of a burst; read FIFO {zero, first, last, lo, hi, beat}, the lanes lo..hi of each entry being client
// words in order (lo applies at a segment's first beat, hi at its last). The splitter offers the open command's
// next split: sp_rdy once its write data is all visible here and unclaimed, or its read beats' room is free and
// unreserved, and its segment queue has room. A granted split becomes a segment, in command order: a real one is
// served by the AXI side (w_rdy/w_pop, r_rdy/r_push), a dropped write or a zero read by the port itself.
// waitrequest depends on this port's registers and c_rst, and, while a write burst is open, on read and write (a
// read waits for the burst's end); never on c_req, the address or the data.
module ddr_axi4_port #(
	parameter        CW   = 64,           // client word width, 64 or 128
	parameter        AWID = 29,           // client word address width: AWID + log2(CW/8) = 32
	parameter        XCLK = 1,            // c_clk is not clk
	parameter        CA   = 2,
	parameter        DA   = 5,
	parameter        MAXB = 16,
	parameter [31:0] LO   = 32'h0,
	parameter [31:0] HI   = 32'h0
)
(
	input wire             c_clk,
	input wire             c_rst,         // the configuration reset, c_clk
	input wire             c_req,         // the client's reset request, c_clk
	input wire  [AWID-1:0] c_address,
	input wire       [7:0] c_burstcount,
	output wire            c_waitrequest,
	output reg    [CW-1:0] c_readdata `DDR_IV,
	output reg             c_readdatavalid `DDR_IV,
	input wire             c_read,
	input wire    [CW-1:0] c_writedata,
	input wire  [CW/8-1:0] c_byteenable,
	input wire             c_write,

	input wire             clk,
	input wire             rst,
	output wire            sp_v,          // a command is open: its next split is offered
	output reg             sp_w `DDR_IV,
	output wire      [7:0] sp_n,          // beats, 1..MAXB
	output wire     [26:0] sp_a,          // its first beat, core byte address [31:5]
	output reg             sp_ok `DDR_IV, // the whole command lies in [LO, HI)
	output wire            sp_rdy,
	output wire            opened,        // clk: the port is open (k_open)
	output wire            quiet,         // clk: nothing queued here that a reset would lose (ddr_axi4's drained)
	input wire             take,          // the split is granted in this cycle
	input wire             take_real,     // and goes to AXI
	output wire            oob_p,         // a command outside the window was opened

	output wire    [287:0] w_q,           // the write FIFO's head
	output wire            w_rdy,         // it belongs to a real segment
	input wire             w_pop,
	output wire            r_rdy,         // the head read segment is real
	input wire             r_push,
	input wire     [255:0] r_data,
	input wire             r_bad          // the beat's words read as zeros
);

localparam B   = CW / 8;
localparam NL  = 256 / CW;
localparam LB  = (NL == 4) ? 2 : 1;
localparam LB0 = (B == 8) ? 3 : 4;
localparam [LB-1:0] LMAX = NL - 1;
localparam [15:0] DEPTH = 1 << DA;

generate
	if (!((CW == 64 && AWID == 29) || (CW == 128 && AWID == 28)))
		begin : g_bad ddr_axi4_bad_port_shape shape_guard(); end
endgenerate

/////////////////////////////// c_clk /////////////////////////////////////

wire          cf_full, wf_full;
wire          c_open;             // both sides have seen their reset (the handshake below)
reg     [7:0] wb_left `DDR_IV;    // beats still to come in the open write burst; 0: none open
reg  [LB-1:0] wl `DDR_IV;         // the lane of its next beat
reg           wmid `DDR_IV;       // the write FIFO's open entry has a beat
reg           term `DDR_IV;       // completing the open burst with empty beats, after a reset request

wire          in_b   = wb_left != 8'd0;
wire          tq     = term | c_req;
wire          rd_try = c_read & ~c_write;
// an open burst takes only its beats: a read waits for its end
assign c_waitrequest = c_rst | ~c_open | (in_b ? (wf_full | rd_try) : (cf_full | wf_full));
wire    [7:0] bc     = (c_burstcount == 8'd0) ? 8'd1 : c_burstcount;
wire   [31:0] ba     = {c_address, {LB0{1'b0}}};
wire          a_beat = c_write & ~c_waitrequest;
wire          s_beat = ~c_rst & tq & in_b & ~wf_full;
wire          first  = a_beat & ~in_b;
wire          beat   = a_beat | s_beat;
wire [LB-1:0] ln     = first ? ba[4:LB0] : wl;
wire    [7:0] left   = first ? bc : wb_left;
wire          last   = left == 8'd1;
wire          wpush  = beat & (ln == LMAX || last);
wire          rd_acc = rd_try & ~in_b & ~c_waitrequest;

// Each lane of an entry is a RAM of its own, written straight from the bus. An entry's first beat also writes the
// other lanes, with strobes 0, so a lane that gets no beat keeps none from the RAM's last use of the entry.
wire [NL-1:0] w_we;
wire  [287:0] w_d, w_e;           // lane by lane: {strobes, data}
genvar gw;
generate
	for (gw = 0; gw < NL; gw = gw + 1) begin : g_wl
		localparam [LB-1:0] GL = gw;
		assign w_we[gw] = beat & (~wmid | ln == GL);
		assign w_d[gw * (CW + B) +: CW + B] = {(ln == GL && !s_beat) ? c_byteenable : {B{1'b0}}, c_writedata};
		assign w_q[gw * CW +: CW]           = w_e[gw * (CW + B) +: CW];
		assign w_q[256 + gw * B +: B]       = w_e[gw * (CW + B) + CW +: B];
	end
endgenerate

// read words back: lanes lo..hi of each entry, one a cycle
wire  [262:0] rq;
wire          rq_f;
wire          rq_v = rq_f & c_open;
reg  [LB-1:0] rcur_r `DDR_IV;
reg           rmid `DDR_IV;       // rcur_r is the next lane of the head entry
wire [LB-1:0] rlo  = rq[261] ? rq[258 +: LB] : {LB{1'b0}};
wire [LB-1:0] rhi  = rq[260] ? rq[256 +: LB] : LMAX;
wire [LB-1:0] rcur = rmid ? rcur_r : rlo;
wire          rpop = rq_v & (rcur == rhi);

always @(posedge c_clk) begin
	if (c_rst) begin
		wb_left <= 8'd0; wl <= {LB{1'b0}}; wmid <= 1'b0; term <= 1'b0;
		c_readdatavalid <= 1'b0; c_readdata <= {CW{1'b0}}; rmid <= 1'b0; rcur_r <= {LB{1'b0}};
	end
	else begin
		if (beat) begin
			wb_left <= left - 8'd1;
			wl      <= ln + 1'd1;
			wmid    <= ~wpush;
		end
		term <= (beat ? !last : in_b) & tq;

		c_readdatavalid <= rq_v;
		c_readdata      <= rq[262] ? {CW{1'b0}} : rq[rcur * CW +: CW];   // zero: outside the window, run 0, a bad RRESP
		if (rq_v) begin
			rmid   <= ~rpop;
			rcur_r <= rcur + 1'd1;
		end
	end
end

/////////////////////////////// FIFOs /////////////////////////////////////

wire  [41:0] cq;
wire         cq_v, ld, w_v, wpop_all, rpush_all;
wire [DA:0]  w_cnt, r_used;
wire [262:0] r_d;

ddr_afifo #(.W(42), .A(CA), .XCLK(XCLK)) f_cmd
(
	.w_clk(c_clk), .w_rst(c_rst), .w_pub(c_pub), .w_push(first | rd_acc), .w_we(first | rd_acc),
	.w_d({c_req, c_write, bc, ba}), .w_full(cf_full), .w_used(),
	.r_clk(clk), .r_rst(rst), .r_pub(k_pub), .r_trust(k_trust), .r_pop(ld), .r_q(cq), .r_v(cq_v), .r_count()
);

ddr_afifo #(.W(288), .L(NL), .A(DA), .XCLK(XCLK)) f_wr
(
	.w_clk(c_clk), .w_rst(c_rst), .w_pub(c_pub), .w_push(wpush), .w_we(w_we), .w_d(w_d), .w_full(wf_full), .w_used(),
	.r_clk(clk), .r_rst(rst), .r_pub(k_pub), .r_trust(k_trust), .r_pop(wpop_all), .r_q(w_e), .r_v(w_v), .r_count(w_cnt)
);

ddr_afifo #(.W(263), .A(DA), .XCLK(XCLK)) f_rd
(
	.w_clk(clk), .w_rst(rst), .w_pub(k_pub), .w_push(rpush_all), .w_we(rpush_all), .w_d(r_d), .w_full(), .w_used(r_used),
	.r_clk(c_clk), .r_rst(c_rst), .r_pub(c_pub), .r_trust(c_trust), .r_pop(rpop), .r_q(rq), .r_v(rq_f), .r_count()
);

/////////////////////////////// clk ///////////////////////////////////////

wire          k_open;             // the clk side of the handshake
assign        opened = k_open;
reg           sp_open `DDR_IV;    // a command is in the splitter
reg    [26:0] hd_a `DDR_IV;       // the next split's first beat
reg     [7:0] hd_left `DDR_IV;    // beats still to split
reg           hd_first `DDR_IV;
reg  [LB-1:0] hd_lo `DDR_IV, hd_hi `DDR_IV;
reg    [DA:0] wclaim `DDR_IV;     // write entries granted, not yet popped
reg    [DA:0] rresv `DDR_IV;      // read entries granted, not yet pushed
// segments, in grant order: write {beats, real}, read {beats, real, lo, hi}
reg    [31:0] ws_n `DDR_IV;
reg     [3:0] ws_r `DDR_IV;
reg     [2:0] ws_wp `DDR_IV, ws_rp `DDR_IV;
reg     [7:0] ws_b `DDR_IV;       // beats popped of the head write segment
reg    [31:0] rs_n `DDR_IV;
reg     [3:0] rs_r `DDR_IV;
reg     [7:0] rs_lo `DDR_IV, rs_hi `DDR_IV;
reg     [2:0] rs_wp `DDR_IV, rs_rp `DDR_IV;
reg     [7:0] rs_b `DDR_IV;

// the command at the FIFO's head
wire   [31:0] q_ba   = cq[31:0];
wire    [7:0] q_bc   = cq[39:32];
wire [LB-1:0] q_l0   = q_ba[4:LB0];
wire    [8:0] q_off  = {7'd0, q_l0} + {1'b0, q_bc} - 9'd1;   // its last word, counted from its first beat's lane 0
wire    [7:0] q_beat = q_off[8:LB] + 8'd1;
wire   [32:0] q_end  = {1'b0, q_ba} + {21'd0, q_bc, {LB0{1'b0}}};
wire          q_ok   = {1'b0, q_ba} >= {1'b0, LO} && q_end <= {1'b0, HI};
wire          q_nx   = cq[41];      // taken during a reset request: answered like a burst outside the window

wire    [7:0] to4k  = 8'd128 - {1'b0, hd_a[6:0]};             // beats to the next 4 KiB boundary
wire    [7:0] n1    = (hd_left < to4k) ? hd_left : to4k;
assign        sp_n  = (n1 < MAXB) ? n1 : MAXB[7:0];
wire          sp_l  = sp_n == hd_left;
assign        sp_a  = hd_a;
wire    [1:0] lo2 = hd_lo, hi2 = hd_hi, lmax2 = LMAX;
wire    [1:0] g_lo  = hd_first ? lo2 : 2'd0;
wire    [1:0] g_hi  = sp_l ? hi2 : lmax2;
wire   [15:0] e_n = sp_n, e_wcnt = w_cnt, e_wclaim = wclaim, e_rused = r_used, e_rresv = rresv;
wire          ws_room = (ws_wp - ws_rp) != 3'd4;
wire          rs_room = (rs_wp - rs_rp) != 3'd4;
assign        sp_rdy = sp_w ? (ws_room && e_wcnt - e_wclaim >= e_n) : (rs_room && e_rused + e_rresv + e_n <= DEPTH);
assign        sp_v  = sp_open & (hd_left != 8'd0) & k_open;
assign        ld    = k_open & cq_v & (~sp_v | (take & sp_l));
assign        oob_p = ld & ~q_ok & ~q_nx;
// a closed port's command, split and read words are lost anyway; its granted segments still end
assign        quiet = ws_wp == ws_rp && rs_wp == rs_rp && wclaim == {(DA+1){1'b0}} && rresv == {(DA+1){1'b0}} &&
                      !(k_open && (cq_v || (sp_open && hd_left != 8'd0) || r_used != {(DA+1){1'b0}}));

// the head segments
wire    [7:0] wsh_n = ws_n[ws_rp[1:0] * 8 +: 8];
wire          wsh_r = ws_r[ws_rp[1:0]];
wire          wsh_v = ws_wp != ws_rp;
assign        w_rdy = wsh_v & wsh_r & w_v;
assign        wpop_all = (wsh_v & ~wsh_r & w_v) | (w_rdy & w_pop);
wire          ws_end = ws_b == wsh_n - 8'd1;

wire    [7:0] rsh_n = rs_n[rs_rp[1:0] * 8 +: 8];
wire          rsh_r = rs_r[rs_rp[1:0]];
wire          rsh_v = rs_wp != rs_rp;
assign        r_rdy = rsh_v & rsh_r;
wire          r_zero = rsh_v & ~rsh_r;
assign        rpush_all = r_zero | (r_rdy & r_push);
wire          rs_end = rs_b == rsh_n - 8'd1;
assign        r_d = {r_zero | r_bad, rs_b == 8'd0, rs_end, rs_lo[rs_rp[1:0] * 2 +: 2], rs_hi[rs_rp[1:0] * 2 +: 2], r_data};

always @(posedge clk) begin
	if (rst) begin
		sp_open <= 1'b0; sp_w <= 1'b0; sp_ok <= 1'b0;
		hd_a <= 27'd0; hd_left <= 8'd0; hd_first <= 1'b0; hd_lo <= {LB{1'b0}}; hd_hi <= {LB{1'b0}};
		wclaim <= {(DA+1){1'b0}}; rresv <= {(DA+1){1'b0}};
		ws_n <= 32'd0; ws_r <= 4'd0; ws_wp <= 3'd0; ws_rp <= 3'd0; ws_b <= 8'd0;
		rs_n <= 32'd0; rs_r <= 4'd0; rs_lo <= 8'd0; rs_hi <= 8'd0; rs_wp <= 3'd0; rs_rp <= 3'd0; rs_b <= 8'd0;
	end
	else begin
		if (ld) begin
			sp_open  <= 1'b1;
			sp_w     <= cq[40];
			sp_ok    <= q_ok & ~q_nx;
			hd_a     <= q_ba[31:5];
			hd_left  <= q_beat;
			hd_first <= 1'b1;
			hd_lo    <= q_l0;
			hd_hi    <= q_off[LB-1:0];
		end
		else if (take) begin
			hd_a     <= hd_a + {19'd0, sp_n};
			hd_left  <= hd_left - sp_n;
			hd_first <= 1'b0;
			if (sp_l) sp_open <= 1'b0;
		end
		else if (hd_left == 8'd0) sp_open <= 1'b0;
		if (take & sp_w) begin
			ws_n[ws_wp[1:0] * 8 +: 8] <= sp_n;
			ws_r[ws_wp[1:0]]          <= take_real;
			ws_wp <= ws_wp + 3'd1;
		end
		if (take & ~sp_w) begin
			rs_n[rs_wp[1:0] * 8 +: 8]  <= sp_n;
			rs_r[rs_wp[1:0]]           <= take_real;
			rs_lo[rs_wp[1:0] * 2 +: 2] <= g_lo;
			rs_hi[rs_wp[1:0] * 2 +: 2] <= g_hi;
			rs_wp <= rs_wp + 3'd1;
		end
		if (wpop_all) begin
			ws_b <= ws_end ? 8'd0 : ws_b + 8'd1;
			if (ws_end) ws_rp <= ws_rp + 3'd1;
		end
		if (rpush_all) begin
			rs_b <= rs_end ? 8'd0 : rs_b + 8'd1;
			if (rs_end) rs_rp <= rs_rp + 3'd1;
		end
		wclaim <= e_wclaim + ((take & sp_w) ? e_n : 16'd0) - {15'd0, wpop_all};
		rresv  <= e_rresv + ((take & ~sp_w) ? e_n : 16'd0) - {15'd0, rpush_all};
	end
end

// The opening handshake of a cross-clock port. Each side publishes a state: 00 in reset, 01 after it (the c side:
// waiting; the clk side: it has seen the c side's 01 after its own reset), 11 open, 10 closed for good (it saw the
// other side leave the open code: that side was reset alone). A code counts only once two successive samples
// agree. The c side opens on the clk side's 01, the clk side on the c side's 11; either side, open, closes on any
// other steady code and stays closed until its own reset. Each side's published FIFO pointers (the Gray
// registers) hold their value from its reset until it has seen the other side fresh (the c side: the clk side's
// 01; the clk side: the c side's 01), then follow its pointers, a few cycles before it shows its next code. So a
// side reset alone never moves the pointers the other side reads: the open side finishes the bursts it has
// granted from FIFO entries it already holds, grants nothing more, and the port stays closed until the other
// side's reset; a side whose clock is stopped through a reset, or never runs, keeps the port closed.
wire c_pub, k_pub;        // the side publishes its pointers
wire c_trust, k_trust;    // the side trusts the far pointers it reads: open, or closed after being open
`ifdef DDR_TB_XSTART
wire htb_x;
`endif
generate
	if (XCLK) begin : g_hs
		(* preserve *) reg [1:0] ddrh_c_lwx `DDR_IV;   // c_clk
		(* preserve *) reg [1:0] ddrh_k_lwx `DDR_IV;   // clk
		reg  [1:0] hk_d `DDR_IV, hc_d `DDR_IV;
		reg        cp `DDR_IV, kp `DDR_IV;
		reg  [1:0] cdl `DDR_IV, kdl `DDR_IV;
		wire [1:0] hk_s, hc_s;
		lw_sync #(.W(2)) k2c (.clk(c_clk), .d(ddrh_k_lwx), .q(hk_s));
		lw_sync #(.W(2)) c2k (.clk(clk), .d(ddrh_c_lwx), .q(hc_s));
		wire k_st = hk_s == hk_d;
		wire c_st = hc_s == hc_d;
		always @(posedge c_clk or posedge c_rst) begin
			if (c_rst) begin
				ddrh_c_lwx <= 2'b00; hk_d <= 2'b00; cp <= 1'b0; cdl <= 2'd0;
			end
			else begin
				hk_d <= hk_s;
				case (ddrh_c_lwx)
					2'b00: ddrh_c_lwx <= 2'b01;
					2'b01: if (!cp) cp <= k_st && hk_s == 2'b01;
					       else if (cdl != 2'd3) cdl <= cdl + 2'd1;
					       else ddrh_c_lwx <= 2'b11;
					2'b11: if (k_st && hk_s != 2'b01 && hk_s != 2'b11) ddrh_c_lwx <= 2'b10;
					default: ;
				endcase
			end
		end
		always @(posedge clk or posedge rst) begin
			if (rst) begin
				ddrh_k_lwx <= 2'b00; hc_d <= 2'b00; kp <= 1'b0; kdl <= 2'd0;
			end
			else begin
				hc_d <= hc_s;
				case (ddrh_k_lwx)
					2'b00: if (!kp) kp <= c_st && hc_s == 2'b01;
					       else if (kdl != 2'd3) kdl <= kdl + 2'd1;
					       else ddrh_k_lwx <= 2'b01;
					2'b01: if (c_st && hc_s == 2'b11) ddrh_k_lwx <= 2'b11;
					2'b11: if (c_st && hc_s != 2'b11) ddrh_k_lwx <= 2'b10;
					default: ;
				endcase
			end
		end
		assign c_open  = ddrh_c_lwx == 2'b11;
		assign k_open  = ddrh_k_lwx == 2'b11;
		assign c_pub   = cp;
		assign k_pub   = kp;
		assign c_trust = ddrh_c_lwx[1];
		assign k_trust = ddrh_k_lwx[1];
`ifdef DDR_TB_XSTART
		assign htb_x = (^{ddrh_c_lwx, ddrh_k_lwx, hk_d, hc_d, cp, kp, cdl, kdl}) === 1'bx;
`endif
	end
	else begin : g_nhs
		assign c_open  = 1'b1;
		assign k_open  = 1'b1;
		assign c_pub   = 1'b1;
		assign k_pub   = 1'b1;
		assign c_trust = 1'b1;
		assign k_trust = 1'b1;
`ifdef DDR_TB_XSTART
		assign htb_x = 1'b0;
`endif
	end
endgenerate

`ifdef DDR_TB_XSTART
wire tb_x = (^{c_readdatavalid, wb_left, wl, wmid, term, rcur_r, rmid,
               sp_open, sp_w, sp_ok, hd_a, hd_left, hd_first, hd_lo, hd_hi, wclaim, rresv, ws_n, ws_r, ws_wp, ws_rp,
               ws_b, rs_n, rs_r, rs_lo, rs_hi, rs_wp, rs_rp, rs_b} === 1'bx) || f_cmd.tb_x || f_wr.tb_x || f_rd.tb_x ||
            htb_x;
`endif

endmodule

// A first-word-fall-through FIFO, 1 << A entries. r_q/r_v hold the head; a pop takes it and the next follows in
// the next cycle. With XCLK the pointers cross as Gray codes through lw_sync, each published a cycle after the
// RAM write or the pop it counts, so a word is in the RAM before the reader can see it; without, w_clk is
// r_clk and the pointers are read directly. w_used and r_count lag the far side, so each errs safe.
// The RAM is read every cycle at the head's address, so a word read during its own write is re-read. Each side
// has its reset; the port's handshake keeps a side from trusting the other's pointer until both are fresh.
module ddr_afifo #(parameter W = 8, parameter A = 2, parameter XCLK = 1, parameter L = 1)
(
	input wire          w_clk,
	input wire          w_rst,
	input wire          w_pub,      // publish wp to the reader (else its Gray register holds)
	input wire          w_push,     // ignored while w_full
	input wire  [L-1:0] w_we,       // the lanes of w_d (W / L bits, a RAM each) to write into the entry w_push ends
	input wire  [W-1:0] w_d,
	output wire         w_full,
	output wire   [A:0] w_used,     // entries taken, as the writer sees them

	input wire          r_clk,
	input wire          r_rst,
	input wire          r_pub,      // publish rp to the writer
	input wire          r_trust,    // the writer's pointer may be read: r_v is 0 until then
	input wire          r_pop,      // ignored while !r_v
	output wire [W-1:0] r_q,        // data only, qualified by r_v
	output reg          r_v `DDR_IV,
	output wire   [A:0] r_count     // entries visible to the reader, the head among them
);

reg     [A:0] wp `DDR_IV;
reg     [A:0] rp `DDR_IV;
wire    [A:0] rp_w, wp_r;
`ifdef DDR_TB_XSTART
wire          gtb_x;
`endif

function automatic [A:0] g2b(input [A:0] g);
	integer n;
	begin
		g2b[A] = g[A];
		for (n = A - 1; n >= 0; n = n - 1) g2b[n] = g2b[n + 1] ^ g[n];
	end
endfunction

assign w_used  = wp - rp_w;
assign w_full  = w_used[A];
assign r_count = wp_r - rp;
wire    [A:0] rp_n = (r_pop && r_v) ? rp + 1'd1 : rp;

// The RAM and its read register hold data only: every word is written before the reader can see it, and r_q
// counts only under r_v. The data FIFOs are block RAM, the command FIFOs MLAB.
localparam LW = W / L;
genvar gl;
generate
	for (gl = 0; gl < L; gl = gl + 1) begin : g_l
		reg [LW-1:0] q;
		assign r_q[gl * LW +: LW] = q;
		if (A >= 4) begin : g_m20k
			(* ramstyle = "M20K, no_rw_check" *) reg [LW-1:0] mem [0:(1 << A) - 1];
			always @(posedge w_clk) if (w_we[gl] && !w_full && !w_rst) mem[wp[A-1:0]] <= w_d[gl * LW +: LW];
			always @(posedge r_clk) q <= mem[rp_n[A-1:0]];
		end
		else begin : g_mlab
			(* ramstyle = "MLAB, no_rw_check" *) reg [LW-1:0] mem [0:(1 << A) - 1];
			always @(posedge w_clk) if (w_we[gl] && !w_full && !w_rst) mem[wp[A-1:0]] <= w_d[gl * LW +: LW];
			always @(posedge r_clk) q <= mem[rp_n[A-1:0]];
		end
	end
endgenerate

always @(posedge w_clk) begin
	if (w_rst) wp <= {(A+1){1'b0}};
	else if (w_push && !w_full) wp <= wp + 1'd1;
end

always @(posedge r_clk) begin
	if (r_rst) begin
		rp  <= {(A+1){1'b0}};
		r_v <= 1'b0;
	end
	else begin
		rp  <= rp_n;
		r_v <= r_trust && rp_n != wp_r;
	end
end

generate
	if (XCLK) begin : g_x
		(* preserve *) reg [A:0] ddrf_w_lwgray `DDR_IV;   // w_clk
		(* preserve *) reg [A:0] ddrf_r_lwgray `DDR_IV;   // r_clk
		wire [A:0] wg_s, rg_s;
		always @(posedge w_clk) if (w_pub) ddrf_w_lwgray <= wp ^ (wp >> 1);   // held through a reset until published
		always @(posedge r_clk) if (r_pub) ddrf_r_lwgray <= rp ^ (rp >> 1);
		lw_sync #(.W(A + 1), .GRAY(1)) w_sync (.clk(r_clk), .d(ddrf_w_lwgray), .q(wg_s));
		lw_sync #(.W(A + 1), .GRAY(1)) r_sync (.clk(w_clk), .d(ddrf_r_lwgray), .q(rg_s));
		assign wp_r  = g2b(wg_s);
		assign rp_w  = g2b(rg_s);
`ifdef DDR_TB_XSTART
		assign gtb_x = (^{ddrf_w_lwgray, ddrf_r_lwgray}) === 1'bx;
`endif
	end
	else begin : g_s
		assign wp_r  = wp;
		assign rp_w  = rp;
`ifdef DDR_TB_XSTART
		assign gtb_x = 1'b0;
`endif
	end
endgenerate

`ifdef DDR_TB_XSTART
wire tb_x = ((^{wp, rp, r_v}) === 1'bx) || gtb_x;
`endif

endmodule

`undef DDR_IV
`default_nettype wire
