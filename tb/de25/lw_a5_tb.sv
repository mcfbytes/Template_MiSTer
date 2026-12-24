// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  lw_a5_tb.sv -- part of the DE25-Nano framework's benches (tb/de25)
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

// The bench of sys/de25's firewall, answering stub and shell page; tb/de25/run.sh names the arms.
//   A5_ARM_A  hps_lw_bridge_a5 under random AXI4 traffic (tb/de25/axi4_m.sv), HPS resets mid-transaction
//   A5_ARM_B  hps_lw_bridge_a5 and the AXI3 hps_lw_bridge driven alike, compared cycle by cycle
//   A5_ARM_C  hps_lw_bridge_a5 + lw_gp with a clk_sys link front: the release, the directed addresses, P1, P2,
//             P2b, P2c, P3, the warm reboot
//   A5_ARM_D  axi4_answer_all at 128 bits under random traffic
//   A5_ARM_Q  lw_gp alone at the register bus: random stores, resets mid-transfer, an independent model
//   A5_ARM_P  the shell's fixed point: registers woken one at a time from their initial values (or X), bus idle
// Every arm starts its DUT's registers at X (the crossing cells' at random: the a5_scramble.vh run.sh writes),
// applies the resets, and fails on any register still X.  A5_BR_HP_PS is the bridge clock's half period.

`ifndef A5_BR_HP_PS
`define A5_BR_HP_PS 5000
`endif
`ifndef A5_SYS_HP_PS
`define A5_SYS_HP_PS 14762
`endif
`ifndef A5_WORDS
`define A5_WORDS 10000
`endif
`ifndef A5_ORDERS
`define A5_ORDERS 400
`endif
`ifndef A5_TXNS
`define A5_TXNS 60000
`endif

module tb;

`ifndef A5_TIMEOUT_NS
`define A5_TIMEOUT_NS 64'd4000000000
`endif
initial begin #(`A5_TIMEOUT_NS); $display("FAILED: timeout"); $finish; end

integer fails = 0, checks = 0, seed = 1, i, j, k;
reg clk = 0;
always #(`A5_BR_HP_PS / 1000.0) clk = ~clk;

task check(input ok, input [8*80-1:0] what);
	begin
		checks = checks + 1;
		if (!ok) begin
			fails = fails + 1;
			if (fails <= 30) $display("FAIL %0s at %0t", what, $time);
		end
	end
endtask

task cycles(input integer n);
	repeat (n) @(posedge clk);
endtask

// a bench that has failed this often has shown what it can: stop instead of running into the timeout
`define A5_GIVE_UP always @(posedge clk) if (fails + chk.fails > 40) begin \
	$display("FAILED: %0d checks, %0d failures (stopped early)", checks + chk.checks, fails + chk.fails); $finish; end

`include "a5_scramble.vh"

initial if (!$value$plusargs("lw_seed=%d", seed)) seed = 1;

function integer rnd(input integer n);
	rnd = (n <= 1) ? 0 : ($unsigned($random(seed)) % n);
endfunction

//////////////////////////////////////////////////////////////////////////////
// arms A and D: random traffic, HPS resets, every state encoding forced
//////////////////////////////////////////////////////////////////////////////
`ifdef A5_ARM_A
`define A5_RANDOM
localparam DW = 32, AW = 29, MODE = 0, BUS = 1;
`define A5_DUT fw
`define A5_FW  fw.fw
`endif
`ifdef A5_ARM_D
`define A5_RANDOM
localparam DW = 128, AW = 38, MODE = 1, BUS = 0;
`define A5_DUT aa
`define A5_FW  aa.fw
`endif

`ifdef A5_RANDOM
reg rst = 1, hps_rst_n = 1, mrst = 1, ren = 0, fast = 0;
reg [31:0] n_target = 0;
wire [3:0] awid, bid, arid, rid;
wire [AW-1:0] awaddr, araddr;
wire [7:0] awlen, arlen;
wire [2:0] awsize, arsize;
wire [1:0] awburst, arburst, bresp, rresp;
wire awvalid, awready, wlast, wvalid, wready, bvalid, bready, arvalid, arready, rlast, rvalid, rready;
wire [DW-1:0] wdata, rdata;
wire [DW/8-1:0] wstrb;
wire [20:0] lw_raddr, lw_waddr;
wire lw_write, lw_wburst, lw_hrst, present, idle, idle_w;
wire [1:0] lw_freed;
wire [DW-1:0] lw_wdata;
wire [DW/8-1:0] lw_be;
integer wr_done, rd_done, aband;
wire busy;

axi4_m #(.DW(DW), .AW(AW), .IW(4), .MODE(MODE), .MAXOUT(4), .HOT_ADDR(29'h1_0100)) m
(
	.clk(clk), .rst(mrst), .random_en(ren), .n_wr(n_target), .n_rd(n_target), .fast_ready(fast),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid),
	.awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid),
	.arready(arready), .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.wr_done(wr_done), .rd_done(rd_done), .aband(aband), .busy(busy)
);

`ifdef A5_ARM_A
hps_lw_bridge_a5 fw
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .lw_hrst(lw_hrst), .lw_freed(lw_freed), .present(present),
	.idle(idle), .idle_w(idle_w),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(1'b0),
	.awcache(4'd0), .awprot(3'd0), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(1'b0),
	.arcache(4'd0), .arprot(3'd0), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_raddr(lw_raddr), .lw_rdata(`A5_MODEL(lw_raddr)), .lw_waddr(lw_waddr), .lw_write(lw_write),
	.lw_wdata(lw_wdata), .lw_be(lw_be), .lw_wburst(lw_wburst)
);
`else
assign lw_raddr = 0; assign lw_waddr = 0; assign lw_write = 0; assign lw_wburst = 0;
assign lw_wdata = 0; assign lw_be = 0; assign present = 1; assign idle_w = 1;
assign lw_hrst = aa.hrst; assign lw_freed = aa.fw.freed;
axi4_answer_all #(.DW(128), .AW(38), .IW(4)) aa
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .idle(idle),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(1'b0),
	.awcache(4'd0), .awprot(3'd0), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(1'b0),
	.arcache(4'd0), .arprot(3'd0), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready)
);
`endif

axi4_chk #(.DW(DW), .AW(AW), .IW(4), .BUS(BUS), .CHKDATA(1), .NAME("fw")) chk
(
	.clk(clk), .mrst(mrst),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid),
	.awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid),
	.arready(arready), .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_write(lw_write), .lw_wburst(lw_wburst), .lw_waddr(lw_waddr), .lw_wdata(lw_wdata), .lw_be(lw_be)
);
`A5_GIVE_UP

integer n_hrst = 0, n_rfreed = 0, n_wfreed = 0, n_rst = 0, n_wrst = 0, n_warmfreed = 0;
reg     warm = 1'b0;   // a warm reboot's HPS reset, from its rise until the master leaves reset
always @(posedge clk) begin
	if (lw_freed[0]) n_rfreed = n_rfreed + 1;
	if (lw_freed[1]) n_wfreed = n_wfreed + 1;
	if (warm && |lw_freed) n_warmfreed = n_warmfreed + 1;
	// while rst is high the slave is silent
	if (rst) check(!awready && !wready && !arready && !bvalid && !rvalid, "a READY or VALID while rst is high");
end

// a few directed transactions through the random machine: a short run from the current state
task short_run(input integer n);
	integer t0;
	begin
		n_target = wr_done + n; ren = 1;
		t0 = 0;
		while ((wr_done < n_target || rd_done < n_target) && t0 < 200000) begin @(posedge clk); t0 = t0 + 1; end
		check(t0 < 200000, "short run did not complete");
		ren = 0;
	end
endtask

// the HPS reset: the master is reset with it (its VALIDs and READYs drop at the next edge), the fabric sees
// hps_rst_n at a random instant; the master issues nothing until the fabric has seen the release.  Half of them
// are warm reboots: the shell's rst rises at the instant hps_rst_n falls, as de25_top's rst_br (h2f_reset preset
// into de25_rst_sync) does, in the middle of whatever the slave holds, and falls 1 to 10 cycles after hps_rst_n,
// 4 cycles or more after it rose; rst reaches hrst_q before lw_hrst, so a warm reboot frees nothing
reg hrst_go = 0;
always begin : hps_resets
	wait (hrst_go);
	cycles(2000 + rnd(20000));
	if (hrst_go) begin
		#(rnd(9000) / 1000.0);
		mrst = 1;
		hps_rst_n = 0;
		n_hrst = n_hrst + 1;
		if (rnd(2)) fork begin : warm_reboot
			rst = 1; warm = 1'b1; n_wrst = n_wrst + 1;
			cycles(4); wait (hps_rst_n); cycles(1 + rnd(10)); @(negedge clk) rst = 0;
		end join_none
		if (rnd(5) == 0) #(0.3 + rnd(3000) / 1000.0);
		else cycles(1 + rnd(300));
		hps_rst_n = 1;
		cycles(8);
		wait (!rst);
		cycles(2);
		@(negedge clk) begin mrst = 0; warm = 1'b0; end
	end
end

initial begin : main
	integer s, w, t0, pg;
	// every DUT register X (the cells' random), then the reset
	#0.1;
	scramble(0);
	cycles(4 + rnd(5));
	@(negedge clk) rst = 0;
	@(posedge clk);
	xcheck(0);
	@(negedge clk) mrst = 0;
	cycles(4);

	// every encoding of both machines, the reset from each, then a short run
	for (s = 0; s < 4; s = s + 1)
		for (w = 0; w < 4; w = w + 1) begin
			@(negedge clk);
			mrst = 1; rst = 1;
			scramble(0);
			`A5_FW.rstate = s; `A5_FW.wstate = w;
			cycles(4 + rnd(3));
			@(negedge clk) rst = 0;
			@(posedge clk);
			xcheck(0);
			check(`A5_FW.rstate == 0 && `A5_FW.wstate == 0, "a machine not idle after rst");
			@(negedge clk) mrst = 0;
			cycles(2);
			check(idle === 1'b1, "idle not 1 after rst");
			short_run(20);
		end

	// the unused state code (3) of each machine without rst, the bus idle: idle in one cycle, silent meanwhile
	for (s = 0; s < 3; s = s + 1) begin
		@(negedge clk);
		mrst = 1;
		if (s != 1) `A5_FW.rstate = 2'd3;
		if (s != 0) `A5_FW.wstate = 2'd3;
		#0.1 check((s == 1 || (!arready && !rvalid)) && (s == 0 || (!awready && !wready && !bvalid)),
		           "a READY or VALID in the unused state code");
		@(posedge clk); #0.1;
		check(`A5_FW.rstate == 0 && `A5_FW.wstate == 0, "the unused state code not idle one cycle later, rst low");
		check(!lw_write && !lw_wburst, "a register-bus store from the unused state code");
		cycles(2);
		check(idle === 1'b1, "idle not 1 after the unused state code");
		@(negedge clk) mrst = 0;
		short_run(20);
	end

	// the torture run: random traffic, HPS resets at random instants (half of them warm reboots)
	hrst_go = 1;
	n_target = `A5_TXNS;
	ren = 1;
	t0 = 0;
	pg = 0;
	while ((wr_done < n_target || rd_done < n_target) && t0 < 200000) begin
		@(posedge clk);
		t0 = (wr_done + rd_done != pg) ? 0 : t0 + 1;     // cycles since the last completion
		pg = wr_done + rd_done;
	end
	check(t0 < 200000, "no transaction completed for 200000 cycles");
	hrst_go = 0;
	ren = 0;
	wait (!mrst);
	cycles(2000);
	chk.final_check(0);

	check(wr_done + rd_done >= 2 * `A5_TXNS, "torture run incomplete");
	check(n_hrst >= 5 && n_wrst >= 2, "too few HPS resets or warm reboots");
	check(n_rfreed > 0 && n_wfreed > 0, "no orphan freed on one of the machines");
	check(n_warmfreed == 0, "a machine freed in a warm reboot (rst reaches hrst_q first)");
	check(chk.n_wfirst > 0, "no W before its AW");
	check(chk.n_cross > 0 && chk.n_oversize > 0 && chk.n_narrow > 0, "no 4K-crossing, oversize or narrow read");
	check(chk.n_fixed > 0 && chk.n_wrap > 0 && chk.n_rsvd > 0 && chk.n_long > 0, "a burst kind never ran");
	check(chk.n_high > 0 && chk.n_single > 0, "no high or no single-beat store");
	$display("%0d HPS resets (%0d with the shell's rst, mid-traffic), %0d read and %0d write machines freed, %0d transactions abandoned",
	         n_hrst, n_wrst, n_rfreed, n_wfreed, aband);
	fails = fails + chk.fails;
	checks = checks + chk.checks;
	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end
`endif

//////////////////////////////////////////////////////////////////////////////
// arm B: the AXI4 firewall equals the AXI3 one on what both serve
//////////////////////////////////////////////////////////////////////////////
`ifdef A5_ARM_B
reg rst = 1, hps_rst_n = 1, mrst = 1, ren = 0, fast = 0;
reg [31:0] n_target = 0;
wire [3:0] m_awid, bid4, m_arid, rid4;
wire [28:0] m_awaddr, m_araddr;
wire [7:0] m_awlen, m_arlen;
wire [2:0] m_awsize, m_arsize;
wire [1:0] m_awburst, m_arburst, bresp4, rresp4;
wire m_awvalid, awready4, m_wlast, m_wvalid, wready4, bvalid4, m_bready, m_arvalid, arready4, rlast4, rvalid4, m_rready;
wire [31:0] m_wdata, rdata4;
wire [3:0] m_wstrb;
integer wr_done, rd_done, aband;
wire busy;

// the names tb/lw_stub_atom.sv reads
wire [11:0] awid = {8'd0, m_awid}, arid = {8'd0, m_arid};
wire [20:0] awaddr = m_awaddr[20:0], araddr = m_araddr[20:0];
wire  [3:0] awlen = m_awlen[3:0], arlen = m_arlen[3:0];
wire  [2:0] awsize = m_awsize, arsize = m_arsize;
wire  [1:0] awburst = m_awburst, arburst = m_arburst;
wire        awvalid = m_awvalid, arvalid = m_arvalid, wvalid = m_wvalid, wlast = m_wlast;
wire [31:0] wdata = m_wdata;
wire  [3:0] wstrb = m_wstrb;
wire        bready = m_bready, rready = m_rready;

axi4_m #(.DW(32), .AW(29), .IW(4), .MODE(2), .MAXOUT(4)) m
(
	.clk(clk), .rst(mrst), .random_en(ren), .n_wr(n_target), .n_rd(n_target), .fast_ready(fast),
	.awid(m_awid), .awaddr(m_awaddr), .awlen(m_awlen), .awsize(m_awsize), .awburst(m_awburst),
	.awvalid(m_awvalid), .awready(awready4), .wdata(m_wdata), .wstrb(m_wstrb), .wlast(m_wlast),
	.wvalid(m_wvalid), .wready(wready4), .bid(bid4), .bresp(bresp4), .bvalid(bvalid4), .bready(m_bready),
	.arid(m_arid), .araddr(m_araddr), .arlen(m_arlen), .arsize(m_arsize), .arburst(m_arburst),
	.arvalid(m_arvalid), .arready(arready4), .rid(rid4), .rdata(rdata4), .rresp(rresp4), .rlast(rlast4),
	.rvalid(rvalid4), .rready(m_rready), .wr_done(wr_done), .rd_done(rd_done), .aband(aband), .busy(busy)
);

wire [20:0] raddr4, waddr4, raddr3, waddr3;
wire        write4, wburst4, hrst4, idle4, write3, wburst3, hrst3, idle3, present3, present4, idlew4;
wire [31:0] wdata4, wdata3;
wire  [3:0] be4, be3;
wire  [1:0] freed4, freed3;

hps_lw_bridge_a5 fw
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .lw_hrst(hrst4), .lw_freed(freed4), .present(present4),
	.idle(idle4), .idle_w(idlew4),
	.awid(m_awid), .awaddr(m_awaddr), .awlen(m_awlen), .awsize(m_awsize), .awburst(m_awburst), .awlock(1'b0),
	.awcache(4'd0), .awprot(3'd0), .awvalid(m_awvalid), .awready(awready4),
	.wdata(m_wdata), .wstrb(m_wstrb), .wlast(m_wlast), .wvalid(m_wvalid), .wready(wready4),
	.bid(bid4), .bresp(bresp4), .bvalid(bvalid4), .bready(m_bready),
	.arid(m_arid), .araddr(m_araddr), .arlen(m_arlen), .arsize(m_arsize), .arburst(m_arburst), .arlock(1'b0),
	.arcache(4'd0), .arprot(3'd0), .arvalid(m_arvalid), .arready(arready4),
	.rid(rid4), .rdata(rdata4), .rresp(rresp4), .rlast(rlast4), .rvalid(rvalid4), .rready(m_rready),
	.lw_raddr(raddr4), .lw_rdata(`A5_MODEL(raddr4)), .lw_waddr(waddr4), .lw_write(write4),
	.lw_wdata(wdata4), .lw_be(be4), .lw_wburst(wburst4)
);

hps_lw_bridge a3
(
	.clk(clk), .hps_rst_n(hps_rst_n), .lw_hrst(hrst3), .lw_freed(freed3), .present(present3), .idle(idle3),
	.lw_raddr(raddr3), .lw_rdata(`A5_MODEL(raddr3)), .lw_waddr(waddr3), .lw_write(write3), .lw_wdata(wdata3),
	.lw_be(be3), .lw_wburst(wburst3)
);

axi4_chk #(.DW(32), .AW(29), .IW(4), .BUS(1), .CHKDATA(1), .NAME("fw")) chk
(
	.clk(clk), .mrst(mrst),
	.awid(m_awid), .awaddr(m_awaddr), .awlen(m_awlen), .awsize(m_awsize), .awburst(m_awburst),
	.awvalid(m_awvalid), .awready(awready4), .wdata(m_wdata), .wstrb(m_wstrb), .wlast(m_wlast),
	.wvalid(m_wvalid), .wready(wready4), .bid(bid4), .bresp(bresp4), .bvalid(bvalid4), .bready(m_bready),
	.arid(m_arid), .araddr(m_araddr), .arlen(m_arlen), .arsize(m_arsize), .arburst(m_arburst),
	.arvalid(m_arvalid), .arready(arready4), .rid(rid4), .rdata(rdata4), .rresp(rresp4), .rlast(rlast4),
	.rvalid(rvalid4), .rready(m_rready),
	.lw_write(write4), .lw_wburst(wburst4), .lw_waddr(waddr4), .lw_wdata(wdata4), .lw_be(be4)
);
`A5_GIVE_UP

integer n_cmp = 0, n_hrst = 0, n_freed = 0, n_wr3 = 0, n_rd3 = 0;
reg cmp_on = 0;
always @(posedge clk) if (cmp_on) begin
	n_cmp = n_cmp + 1;
	check(a3.awready === awready4 && a3.wready === wready4 && a3.arready === arready4, "B: a READY differs");
	check(a3.bvalid === bvalid4 && a3.rvalid === rvalid4, "B: a VALID differs");
	check(!bvalid4 || a3.bid === {8'd0, bid4}, "B: BID differs");
	check(!rvalid4 || (a3.rid === {8'd0, rid4} && a3.rdata === rdata4 && a3.rlast === rlast4),
	      "B: R payload differs");
	check(raddr3 === raddr4 && waddr3 === waddr4, "B: a register-bus address differs");
	check(write3 === write4 && wburst3 === wburst4, "B: lw_write or lw_wburst differs");
	check(!write4 || (wdata3 === wdata4 && be3 === be4), "B: store data or strobes differ");
	check(hrst3 === hrst4 && freed3 === freed4 && idle3 === idle4 && present3 === present4,
	      "B: lw_hrst, lw_freed, idle or present differs");
	if (write3) n_wr3 = n_wr3 + 1;
	if (a3.rvalid && a3.rready) n_rd3 = n_rd3 + 1;
	if (|freed3) n_freed = n_freed + 1;
end

reg hrst_go = 0;
always begin : hps_resets
	wait (hrst_go);
	cycles(2000 + rnd(20000));
	if (hrst_go) begin
		@(negedge clk);           // both firewalls' cells resolve alike without the delay models
		mrst = 1;
		hps_rst_n = 0;
		n_hrst = n_hrst + 1;
		cycles(1 + rnd(300));
		@(negedge clk) hps_rst_n = 1;
		cycles(8);
		@(negedge clk) mrst = 0;
	end
end

initial begin : main
	integer t0;
	cycles(4);
	@(negedge clk) rst = 0;
	cycles(4);
	@(negedge clk) begin mrst = 0; cmp_on = 1; end
	hrst_go = 1;
	n_target = `A5_TXNS / 2;
	ren = 1;
	t0 = 0;
	while ((wr_done < n_target || rd_done < n_target) && t0 < 200000000) begin @(posedge clk); t0 = t0 + 1; end
	hrst_go = 0; ren = 0;
	wait (!mrst);
	cycles(1000);
	chk.final_check(0);
	check(wr_done + rd_done >= `A5_TXNS, "compare run incomplete");
	check(n_hrst > 0 && n_freed > 0, "no HPS reset freed a machine");
	$display("%0d cycles compared, %0d register-bus stores, %0d read beats, %0d HPS resets, %0d frees",
	         n_cmp, n_wr3, n_rd3, n_hrst, n_freed);
	fails = fails + chk.fails;
	checks = checks + chk.checks;
	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end
`endif

//////////////////////////////////////////////////////////////////////////////
// arm C: the pair's contract against a clk_sys link front
//////////////////////////////////////////////////////////////////////////////
`ifdef A5_ARM_C
localparam [28:0] SH = 29'h1_0000;
localparam [28:0] A_GPO = SH + 29'h100, A_GPI = SH + 29'h104, A_PSTS = SH + 29'h108, A_PSTAT = SH + 29'h114;
localparam [28:0] A_PMAG = SH + 29'h11C, A_STAT = SH + 29'h00C, A_DDR = SH + 29'h010;
localparam [28:0] A_FAB = SH + 29'h014, A_TICK = SH + 29'h018;
localparam [31:0] DSTAT = 32'h0006_8001;   // the DDR_STAT word the bench presents: open bits, rerr 0, oob 0x8001
localparam [31:0] MAGIC = 32'h5CA623A4;
localparam        DEPTH = 16, MIN_HOLD = 2;
localparam [31:0] IOV = 32'h8000_0000, STB = 32'h0002_0000;

reg clk_sys = 0, sys_run = 0;     // stage 2: no clk_sys until the release
integer n_sys_edges = 0;
always @(posedge clk_sys) n_sys_edges = n_sys_edges + 1;
real sys_hp;
initial begin
	sys_hp = `A5_SYS_HP_PS * 1.00005 / 1000.0;
	forever begin #(sys_hp); if (sys_run || clk_sys) clk_sys = ~clk_sys; end
end

reg rst = 1, rst_sys = 1, hps_rst_n = 1, mrst = 1, fast = 0;
wire [3:0] awid, bid, arid, rid;
wire [28:0] awaddr, araddr;
wire [7:0] awlen, arlen;
wire [2:0] awsize, arsize;
wire [1:0] awburst, arburst, bresp, rresp;
wire awvalid, awready, wlast, wvalid, wready, bvalid, bready, arvalid, arready, rlast, rvalid, rready;
wire [31:0] wdata, rdata;
wire [3:0] wstrb;
wire [20:0] lw_raddr, lw_waddr;
wire lw_write, lw_wburst, lw_hrst, present, idle, idle_w;
wire [1:0] lw_freed;
wire [31:0] lw_wdata, lw_rdata;
wire [3:0] lw_be;
integer wr_done, rd_done, aband;
wire busy;

reg        ren = 0;
reg [31:0] n_target = 0;
axi4_m #(.DW(32), .AW(29), .IW(4), .MODE(0), .MAXOUT(1), .HOT_ADDR(29'h1_0100), .HOT_PAGE(29'h1_0000)) m
(
	.clk(clk), .rst(mrst), .random_en(ren), .n_wr(n_target), .n_rd(n_target), .fast_ready(fast),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid),
	.awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid),
	.arready(arready), .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.wr_done(wr_done), .rd_done(rd_done), .aband(aband), .busy(busy)
);

hps_lw_bridge_a5 fw
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .lw_hrst(lw_hrst), .lw_freed(lw_freed), .present(present),
	.idle(idle), .idle_w(idle_w),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(1'b0),
	.awcache(4'd0), .awprot(3'd0), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(1'b0),
	.arcache(4'd0), .arprot(3'd0), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_raddr(lw_raddr), .lw_rdata(lw_rdata), .lw_waddr(lw_waddr), .lw_write(lw_write),
	.lw_wdata(lw_wdata), .lw_be(lw_be), .lw_wburst(lw_wburst)
);

axi4_chk #(.DW(32), .AW(29), .IW(4), .BUS(1), .CHKDATA(0), .NAME("fw")) chk
(
	.clk(clk), .mrst(mrst),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid),
	.awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid),
	.arready(arready), .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_write(lw_write), .lw_wburst(lw_wburst), .lw_waddr(lw_waddr), .lw_wdata(lw_wdata), .lw_be(lw_be)
);
`A5_GIVE_UP

// the core side: the word sys_top composes, a link front copied in behaviour from sys_top.v's
wire [31:0] gp_out, gp_out_sys;
wire        ddr_run, fabric_release, win_write, win_wburst;
reg         released = 0;
reg         p3_mode = 0, lwbits = 1, io_wait = 0, stalls = 0, resp_chk = 1;
reg  [31:0] p3_word = 0;
reg  [13:0] p3_n = 0;
wire        io_clk = gp_out_sys[17];
wire [15:0] io_din = gp_out_sys[15:0];
reg         rack = 0, io_ack = 0;
reg  [15:0] io_dout = 0, io_word = 0;
wire        io_strobe = ~rack & io_clk;
wire [31:0] link_word = {14'd0, io_ack, 1'b0, io_dout};
wire [31:0] gp_in = p3_mode ? p3_word : link_word;
wire [31:0] gp_in_lw = lwbits ? {6'd0, present, idle_w, 1'b0, 1'b0, 22'd0} : 32'd0;

// the top's stage-2 gate as the bench stands it in: RELEASE as the stage-2 logic sees it, a cycle later
always @(posedge clk) released <= !rst && fabric_release;

integer n_winw = 0, n_winb = 0, cyc = 0, ar_cyc = 0, r_cyc = 0, w_cyc = 0, b_cyc = 0, d_beat = 0;
reg     d_on = 0;
reg [28:0] d_start = 0;
reg  [31:0] tk_prev = 0;
reg         tk_on = 0;
always @(posedge clk) begin
	cyc = cyc + 1;
	if (win_write) n_winw = n_winw + 1;
	if (win_wburst) n_winb = n_winb + 1;
	check(released || !(win_write || win_wburst), "a store reached the window before the release");
	if (arvalid && arready) begin ar_cyc = cyc; d_beat = 0; end
	if (rvalid && rready) begin
		r_cyc = cyc;
		if (d_on) check(rdata == d_expect(d_start + 4 * d_beat), "directed: a read beat's word");
		d_beat = d_beat + 1;
	end
	if (wvalid && wready) w_cyc = cyc;
	if (bvalid && bready) b_cyc = cyc;
	// TICKS: one per bridge-clock cycle from the shell's reset
	if (tk_on && !rst) check(gp.ticks == tk_prev + 1, "TICKS did not advance by one");
	tk_prev = gp.ticks; tk_on = !rst;
end

// what a directed read beat returns: the shell page's words are not among the directed addresses
function [31:0] d_expect(input [28:0] a);
	d_expect = (a >= 29'h20_0000 || !released) ? 32'hDEADBEEF : `A5_MODEL(a[20:0]);
endfunction

// the fabric-side memory's words (SHELL_STAT 4:3, CRAM_STAT), as the top presents them: 0 but in C0's check
reg   [1:0] cram_tb = 2'b00;
reg  [31:0] cstat_tb = 32'd0;
wire        cram_clr;
integer     n_cclr = 0;
always @(posedge clk) if (cram_clr) n_cclr = n_cclr + 1;
reg   [1:0] sstat_tb = 2'b01;     // SAVE_STAT's two bits
wire        save_clr;
integer     n_sclr = 0;
always @(posedge clk) if (save_clr) n_sclr = n_sclr + 1;

lw_gp #(.CAPS(32'hF), .DEPTH(DEPTH), .MIN_HOLD(MIN_HOLD)) gp
(
	.clk(clk), .rst(rst), .lw_hrst(lw_hrst),
	.lw_raddr(lw_raddr), .bus_rdata(lw_rdata), .win_rdata(`A5_MODEL(lw_raddr)), .lw_waddr(lw_waddr),
	.lw_write(lw_write), .lw_wburst(lw_wburst), .lw_wdata(lw_wdata), .lw_be(lw_be), .win_write(win_write),
	.win_wburst(win_wburst), .released(released), .fabric_release(fabric_release),
	.gp_out(gp_out), .clk_sys(clk_sys), .rst_sys(rst_sys), .gp_out_sys(gp_out_sys), .gp_in(gp_in),
	.gp_in_lw(gp_in_lw), .core_magic(MAGIC), .ddr_run(ddr_run), .ddr_idle(1'b1), .ddr_stat(DSTAT),
	.cram(cram_tb), .cram_stat(cstat_tb), .cram_clr(cram_clr), .save_stat(sstat_tb), .save_clr(save_clr)
);

function [15:0] f_up(input [15:0] w);  f_up = {w[7:0], w[15:8]} ^ 16'h5A3C; endfunction
function [15:0] f_dn(input [15:0] w);  f_dn = ~w ^ 16'h0F0F;               endfunction
function [15:0] h16(input [13:0] n);   h16 = (n * 16'd40503) ^ {n[5:0], n[13:4]} ^ 16'hC3A5; endfunction

// the words the host strobes, in order, and the link front's check of each (zero loss, zero repeat)
reg  [15:0] sq [0:4095];
integer     sq_w = 0, sq_r = 0, n_link = 0, link_bad = 0;

always @(posedge clk_sys) begin
	// the link front of sys_top.v: rack follows the strobe unless io_wait, io_ack follows rack
	if (~io_wait | io_strobe) begin
		rack   <= io_clk;
		io_ack <= rack;
		if (rack != io_ack) io_dout <= rack ? f_up(io_word) : f_dn(io_word);   // reply moves with the ack edge
	end
	if (io_strobe) begin
		io_word <= io_din;
		n_link = n_link + 1;
		if (resp_chk) begin
			if (sq_r == sq_w || sq[sq_r % 4096] !== io_din) link_bad = link_bad + 1;
			if (sq_r != sq_w) sq_r = sq_r + 1;
		end
	end
	io_wait <= stalls ? (io_wait ? (rnd(4) != 0) : (rnd(8) == 0)) : 1'b0;
	// P3's word: a count that moves every other cycle at random, each sample self-describing
	if (p3_mode) begin
		if (rnd(2)) p3_n = p3_n + 1;
		p3_word <= {1'b1, p3_n[13:1], p3_n[0], 1'b0, h16(p3_n)};
	end
end

// the P1 monitor: every word clk_sys presents is the next accepted store, held MIN_HOLD samples or more
reg  [31:0] eq [0:4095];
integer     eq_w = 0, eq_r = 0, run = 0, min_run = 1000000, n_pres = 0, n_drop = 0, max_level = 0;
reg  [31:0] last_push = 0, last_seen = 0;
reg         mon = 0;

always @(posedge clk) if (rst) begin
	if (last_push != 0) begin eq[eq_w % 4096] = 0; eq_w = eq_w + 1; last_push = 0; end
end
else begin
	if (gp.hrst_rise) begin
		if (last_push != 0) begin eq[eq_w % 4096] = 0; eq_w = eq_w + 1; last_push = 0; end
	end
	else if (gp.st_gpo) begin
		if (gp.full) n_drop = n_drop + 1;
		else if (lw_wdata != last_push) begin eq[eq_w % 4096] = lw_wdata; eq_w = eq_w + 1; last_push = lw_wdata; end
	end
	if (gp.level > max_level) max_level = gp.level;
end

always @(posedge clk_sys) if (mon) begin
	if (gp_out_sys !== last_seen) begin
		n_pres = n_pres + 1;
		if (run < min_run) min_run = run;
		check(run >= MIN_HOLD, "P1: a word presented for fewer than MIN_HOLD clk_sys cycles");
		check(eq_r != eq_w, "P1: a word presented that no accepted store made");
		check(eq_r == eq_w || eq[eq_r % 4096] === gp_out_sys, "P1: words presented out of order or wrong");
		if (eq_r != eq_w) eq_r = eq_r + 1;
		last_seen = gp_out_sys;
		run = 1;
	end
	else run = run + 1;
end

// an independent model of the shell's stored state, from the register bus alone: RELEASE, RUN and GPO as the
// contract defines them (a shell word takes only a single full store in the page), checked every cycle
reg        m_rel = 0, m_run = 0, m_hq = 1, m_on = 0;
reg [31:0] m_gpo = 0;
integer    n_mdl = 0, n_shst = 0, n_alias = 0, n_part = 0;
always @(posedge clk) begin : shell_model
	reg pg, full, hr;
	if (!rst) m_on = 1;                                   // from the first reset's end: the scramble is over
	checks = checks + m_on;
	if (m_on && (gp.rel_q !== m_rel || ddr_run !== m_run || gp_out !== m_gpo)) begin
		fails = fails + 1;
		if (n_mdl < 10) $display("FAIL the shell's state left the model at %0t: RELEASE %b/%b RUN %b/%b GPO %h/%h", $time,
		                         gp.rel_q, m_rel, ddr_run, m_run, gp_out, m_gpo);
		n_mdl = n_mdl + 1;
		m_rel = gp.rel_q; m_run = ddr_run; m_gpo = gp_out;
	end
	pg = lw_waddr[20:12] == 9'h010;
	full = lw_write && pg && lw_be == 4'hF;
	hr = lw_hrst && !m_hq;
	if (lw_write && pg) begin if (lw_be == 4'hF) n_shst = n_shst + 1; else n_part = n_part + 1; end
	if (lw_write && !pg && (lw_waddr[11:0] == 12'h014 || lw_waddr[11:0] == 12'h010 || lw_waddr[11:0] == 12'h100 ||
	                         lw_waddr[11:0] == 12'h114)) n_alias = n_alias + 1;
	if (rst) begin m_rel = 0; m_run = 0; m_gpo = 0; end
	else begin
		if (full && lw_waddr[11:2] == 10'h005 && lw_wdata[0]) m_rel = 1;
		if (lw_hrst) m_run = 0;
		else if (full && lw_waddr[11:2] == 10'h004) m_run = lw_wdata[0];
		if (hr) m_gpo = 0;
		else if (full && lw_waddr[11:2] == 10'h040 && !lw_hrst) begin
			if (!gp.full) m_gpo = lw_wdata;
			else if (!lw_wdata[28]) m_gpo[28] = 0;               // a dropped store still clears RUN, and no other bit
		end
	end
	m_hq = rst || lw_hrst;
end

// F2's stores: the shell words' offsets in other pages, and partial or burst stores to the shell words; nothing
// the shell holds may change (the model above checks the same every cycle)
task noalias(input [8*24-1:0] when);
	integer i;
	reg [31:0] f0, d0, g0, p0, r, d;
	reg [28:0] a;
	begin
		rd(A_FAB, f0); rd(A_DDR, d0); rd(A_GPO, g0); rd(A_PSTAT, p0);
		for (i = 0; i < 14; i = i + 1) begin
			case (i % 7)
				0: a = 29'h0_0014; 1: a = 29'h4_0014; 2: a = 29'h1_1014; 3: a = 29'h0_0100;
				4: a = 29'h4_0100; 5: a = 29'h1_1100; default: a = 29'h1F_F014;
			endcase
			d = (i < 7) ? 32'hFFFF_FFFF : 32'd0;
			wr(a, d); wr(a - 29'h4, d); wr(a + 29'h14, d);       // offsets 0x010 / 0x0FC, and 0x028 / 0x114
		end
		for (i = 0; i < 8; i = i + 1) begin
			case (i % 4) 0: a = A_FAB; 1: a = A_DDR; 2: a = A_GPO; default: a = A_PSTAT; endcase
			wrp(a, (i < 4) ? 32'hFFFF_FFFF : 32'd0, 4'h1);
			wrp(a, (i < 4) ? 32'hFFFF_FFFF : 32'd0, 4'hE);
			wrp(a, (i < 4) ? 32'hFFFF_FFFF : 32'd0, 4'h7);
		end
		m.wrb(SH, 8'd15, 32'hFFFF_FFFF); m.wrb(SH + 29'h100, 8'd15, 32'hFFFF_FFFF); m.wrb(SH, 8'd15, 32'd0);
		rd(A_FAB, r);   check(r == f0, "F2: FABRIC_CTRL moved by a store outside the page, partial or burst");
		rd(A_DDR, r);   check(r == d0, "F2: DDR_CTRL moved by a store outside the page, partial or burst");
		rd(A_GPO, r);   check(r == g0, "F2: GPO moved by a store outside the page, partial or burst");
		rd(A_PSTAT, r); check(r == p0, "F2: PAIR_STAT (ovf, count, level) moved by a store outside the page");
		$display("-- F2, %0s: shell offsets in 7 other pages, partial and burst stores to the shell words: no change",
		         when);
	end
endtask

task wr(input [28:0] a, input [31:0] d);
	m.wr(a, d, 4'hF);
endtask

task wrp(input [28:0] a, input [31:0] d, input [3:0] s);
	m.wr(a, d, s);
endtask

task rd(input [28:0] a, output [31:0] d);
	m.rd(a, d);
endtask

task gpo(input [31:0] v);
	begin
		if (v[17] && resp_chk) begin sq[sq_w % 4096] = v[15:0]; sq_w = sq_w + 1; end
		wr(A_GPO, v);
	end
endtask

// every stored word presented, the handshake idle, the monitor caught up
task quiet(input [8*40-1:0] where);
	integer t;
	begin
		t = 0;
		while ((gp.level != 0 || eq_r != eq_w) && t < 400000) begin
			@(posedge clk); t = t + 1;
		end
		cycles(8 * `A5_SYS_HP_PS / `A5_BR_HP_PS + 8);
		check(t < 400000, where);
	end
endtask

// the directed cases: each address as a single read, a single store, and a 16-beat INCR read and store (one that
// ends on the address where 16 beats from it would cross 4 KB), each answered OKAY in its fixed cycles
reg [28:0] d_list [0:9];
initial begin
	d_list[0] = 29'h0000_0000; d_list[1] = 29'h0000_0004; d_list[2] = 29'h0000_FFFC; d_list[3] = 29'h0001_1000;
	d_list[4] = 29'h0003_FFFC; d_list[5] = 29'h0007_FFFC; d_list[6] = 29'h0008_0000; d_list[7] = 29'h001F_FFFC;
	d_list[8] = 29'h0020_0000; d_list[9] = 29'h1FFF_FFFC;
end

task directed(input [8*24-1:0] when);
	integer i, w0, b0;
	reg [28:0] a, bs;
	reg [31:0] r;
	reg low;
	begin
		fast = 1;
		for (i = 0; i < 10; i = i + 1) begin
			a = d_list[i];
			bs = ((a % 4096) + 64 > 4096) ? a - 60 : a;
			low = released && a < 29'h20_0000;
			d_on = 1; d_start = a;
			rd(a, r);
			check(r_cyc - ar_cyc == 2, "directed: a single read not answered in its fixed cycles");
			d_start = bs;
			m.rdb(bs, 8'd15);
			check(r_cyc - ar_cyc == 32, "directed: a 16-beat read not answered in its fixed cycles");
			d_on = 0;
			w0 = n_winw; b0 = n_winb;
			wr(a, 32'hA5A5_0000 | i);
			check(b_cyc - w_cyc == 1, "directed: a single store not answered in its fixed cycles");
			check(n_winw - w0 == low, "directed: a single store reached the window wrongly");
			m.wrb(bs, 8'd15, 32'h5A5A_0000 | i);
			check(b_cyc - w_cyc == 1, "directed: a 16-beat store not answered in its fixed cycles");
			check(n_winb - b0 == (low ? 16 : 0) && n_winw - w0 == low, "directed: a burst reached the window wrongly");
			$display("-- directed, %0s: LW 0x%08h single read, single store, 16-beat read and store at 0x%08h: OKAY, fixed cycles",
			         when, a, bs);
		end
		fast = 0;
	end
endtask

initial begin : main
	reg [31:0] v, r, last;
	reg [13:0] n, pn;
	integer t, w, polls, base_ovf, drops0, mn_gpo, mn_gpi;
	reg [15:0] word;

	#0.1;
	scramble(0);
	cycles(4 + rnd(4));
	@(negedge clk) rst = 0;
	@(posedge clk); #0.1;
	xcheck(0);
	@(negedge clk) mrst = 0;

	$display("-- C9: stage 1 alone, before the release (clk_sys has no edge)");
	t = n_sys_edges;
	rd(SH, r);          check(r == 32'h41355348, "before the release: SHELL_MAGIC");
	rd(SH + 4, r);      check(r == 32'h00010002, "before the release: SHELL_GEN");
	rd(A_PMAG, r);      check(r == MAGIC, "before the release: PAIR_MAGIC");
	rd(A_GPI, r);       check(r == MAGIC, "before the release: GPI's ID view");
	rd(A_STAT, r);      check(r == 32'h00000002, "before the release: SHELL_STAT.released is 0");
	rd(A_FAB, r);       check(r == 0 && !fabric_release, "FABRIC_CTRL starts 0");
	rd(A_TICK, v); w = ar_cyc; cycles(1000 + rnd(1000)); rd(A_TICK, r);
	check(r - v == ar_cyc - w, "TICKS: two reads differ by the bridge cycles between their addresses");
	$display("TICKS: %0d ticks in %0d bridge cycles of %0d ps", r - v, ar_cyc - w, 2 * `A5_BR_HP_PS);
	rd(29'h4_0000, r);  check(r == 32'hDEADBEEF, "before the release: the window reads 0xDEADBEEF");
	wr(29'h4_0010, 32'h1234_5678); check(n_winw == 0, "before the release: a window store is dropped");
	directed("before the release");
	noalias("before the release");
	wr(A_FAB, 0);       rd(A_FAB, r); check(r == 0, "a store of 0 does not set RELEASE");
	check(n_sys_edges == t, "clk_sys moved before the release");
	wr(A_FAB, 1);       rd(A_FAB, r); check(r == 1 && fabric_release, "RELEASE set by a store of 1");
	rd(A_STAT, r);      check(r == 32'h00000006, "SHELL_STAT.released follows the gate");
	wr(A_FAB, 0);       rd(A_FAB, r); check(r == 1, "RELEASE is sticky: a store of 0 is ignored");
	@(negedge clk) begin sys_run = 1; rst_sys = 0; end
	directed("after the release");

	// the reset word reaches clk_sys from whatever the cells woke with
	t = 0;
	while ((gp_out_sys !== 32'd0 || gp.level != 0) && t < 100000) begin
		@(posedge clk); t = t + 1;
	end
	check(t < 100000, "the reset word never reached clk_sys");
	cycles(8 * `A5_SYS_HP_PS / `A5_BR_HP_PS + 8);
	last_seen = gp_out_sys; mon = 1;
`ifdef LW_TB_CDC
	// the scramble moved the cells' hold registers at time 0: those captures are not a handshake's
	mn_gpo = gp.gpo_x.cap.m_n; mn_gpi = gp.gpi_c.cap.m_n;
`endif

	$display("-- C0: the shell page");
	wr(A_DDR, 1); gpo(32'h0000_5A5A); quiet("F2 quiet");
	noalias("after, RUN and GPO set");
	wr(A_DDR, 0); gpo(32'd0); quiet("F2 quiet after");
	rd(SH, r);          check(r == 32'h41355348, "SHELL_MAGIC");
	rd(SH + 4, r);      check(r == 32'h00010002, "SHELL_GEN");
	rd(SH + 29'h01C, r); check(r == DSTAT, "DDR_STAT reads ddr_stat");
	wr(SH + 29'h01C, 32'hFFFF_FFFF); rd(SH + 29'h01C, r); check(r == DSTAT, "a store to DDR_STAT is dropped");
	wr(29'h1001_001C, 32'hFFFF_FFFF); wr(29'h0011_001C, 32'hFFFF_FFFF); rd(SH + 29'h01C, r);
	check(r == DSTAT, "stores aliased to DDR_STAT above 2 MiB and in another page are dropped");
	rd(SH + 8, r);      check(r == 32'h0000000F, "SHELL_CAPS");
	rd(A_STAT, r);      check(r == 32'h00000006, "SHELL_STAT");
	// the fabric-side memory's words: SHELL_STAT 4:3, CRAM_STAT read-only but for bit 0's clear strobe
	rd(SH + 29'h020, r); check(r == 0, "CRAM_STAT reads 0 without the memory");
	cram_tb = 2'b01; cstat_tb = 32'h0388_0004; cycles(2);
	rd(A_STAT, r);      check(r == 32'h0000000E, "SHELL_STAT: CRAM_READY");
	rd(SH + 29'h020, r); check(r == 32'h0388_0004, "CRAM_STAT reads cram_stat");
	w = n_cclr; wr(SH + 29'h020, 32'hFFFF_FFFE); cycles(4);
	check(n_cclr == w, "a store of 0 to CRAM_STAT bit 0 raised the clear strobe");
	wr(SH + 29'h020, 32'h0000_0001); cycles(4);
	check(n_cclr == w + 1, "a store of 1 to CRAM_STAT bit 0: one clear strobe");
	wr(29'h0011_0020, 32'h0000_0001); cycles(4);
	check(n_cclr == w + 1, "a store aliased to CRAM_STAT in another page raised the clear strobe");
	rd(SH + 29'h020, r); check(r == 32'h0388_0004, "a store to CRAM_STAT changed its word");
	cram_tb = 2'b10; cycles(2);
	rd(A_STAT, r);      check(r == 32'h00000016, "SHELL_STAT: CRAM_FAIL");
	cram_tb = 2'b00; cstat_tb = 32'd0; cycles(2);
	// SAVE_STAT, the same way
	rd(SH + 29'h024, r); check(r == 32'h1, "SAVE_STAT reads save_stat (1)");
	sstat_tb = 2'b10; cycles(2);
	rd(SH + 29'h024, r); check(r == 32'h2, "SAVE_STAT reads save_stat (2)");
	w = n_sclr; k = n_cclr;
	wr(SH + 29'h024, 32'hFFFF_FFFE); wr(29'h0011_0024, 32'h1); wr(SH + 29'h020, 32'h1); cycles(4);
	check(n_sclr == w && n_cclr == k + 1, "a store of 0, in another page or to CRAM_STAT raised SAVE_STAT's clear");
	wr(SH + 29'h024, 32'h0000_0001); cycles(4);
	check(n_sclr == w + 1 && n_cclr == k + 1, "a store of 1 to SAVE_STAT bit 0: one clear strobe, its own");
	sstat_tb = 2'b01;
	rd(A_DDR, r);       check(r == 0 && !ddr_run, "DDR_CTRL starts 0");
	wr(A_DDR, 1);       rd(A_DDR, r); check(r == 1 && ddr_run, "DDR_CTRL.RUN set");
	wrp(A_DDR, 0, 4'h3); rd(A_DDR, r); check(r == 1, "a partial store to DDR_CTRL is dropped");
	wr(A_DDR, 0);       rd(A_DDR, r); check(r == 0 && !ddr_run, "DDR_CTRL.RUN cleared");
	rd(A_GPI, r);       check(r == MAGIC, "GPI in the ID view is the core magic");
	rd(A_PMAG, r);      check(r == MAGIC, "PAIR_MAGIC");
	rd(A_PSTAT, r);     check(r == 0, "PAIR_STAT starts 0");
	wrp(A_GPO, 32'hFFFF_FFFF, 4'h7); rd(A_GPO, r); check(r == 0 && gp.level == 0, "a partial GPO store is dropped");
	wr(SH + 29'h10C, 32'hFFFF_FFFF); wr(SH + 29'h110, 32'hFFFF_FFFF);
	rd(SH + 29'h10C, r); check(r == 0, "+0x0C reads 0");
	rd(SH + 29'h110, r); check(r == 0, "+0x10 reads 0");
	rd(SH + 29'h118, r); check(r == 0, "pair +0x18 reads 0");
	rd(SH + 29'h200, r); check(r == 0, "an unassigned offset reads 0");
	rd(A_PSTAT, r);     check(r == 0 && !ddr_run, "stores to dead words alias nothing");
	rd(29'h1000_0100, r); check(r == 32'hDEADBEEF, "an address above 2 MiB reads 0xDEADBEEF");
	wr(29'h1001_0100, 32'h8000_1234); rd(A_GPO, r); check(r == 0, "a store above 2 MiB aliases nothing");
	rd(29'h4_0000, r);  check(r == `A5_MODEL(21'h4_0000), "the window's word beside the page");
	gpo(IOV);
	rd(A_GPO, r);       check(r == IOV, "GPO reads back the last stored word");
	rd(A_GPI, r);       check(r[31] == 0 && r[25] && r[24], "GPI: bit 31 is 0, present and idle_w are 1");
	rd(A_PSTS, r);      check(r[31:1] == 1, "STATUS: ~gp_in[31] is 1");
	quiet("C0 quiet");

	// random traffic through lw_gp: every burst kind and size, partial strobes, the shell words in their page and
	// at their offsets in other pages; the shell model checks every cycle
	$display("-- C-R: random AXI4 traffic through lw_gp");
	resp_chk = 0;
	n_target = wr_done + `A5_TXNS / 4; ren = 1;
	t = 0;
	while ((wr_done < n_target || rd_done < n_target) && t < 2000000) begin @(posedge clk); t = t + 1; end
	check(t < 2000000, "C-R: the random traffic did not complete");
	ren = 0;
	cycles(20);
	$display("C-R: %0d transactions; single stores to the shell page %0d full, %0d partial; %0d at its offsets elsewhere",
	         wr_done + rd_done, n_shst, n_part, n_alias);
	check(n_shst > 20 && n_part > 5 && n_alias > 5, "C-R: the random traffic missed the shell words");
	wr(A_PSTAT, 1); wr(A_DDR, 0); gpo(IOV); resp_chk = 1;
	quiet("C-R quiet");

	$display("-- P3: GPI samples are snapshots of one clk_sys edge");
	@(negedge clk_sys) begin lwbits = 0; p3_mode = 1; end
	cycles(8 * `A5_SYS_HP_PS / `A5_BR_HP_PS + 8);
	pn = 0; t = 0;
	for (w = 0; w < `A5_WORDS; w = w + 1) begin
		rd(A_GPI, r);
		n = {r[30:18], r[17]};
		check(r[31] == 0, "P3: GPI bit 31 reads 0");
		check(r[15:0] == h16(n), "P3: a torn GPI sample");
		check(n - pn < 14'h2000, "P3: a GPI sample older than the one before it");
		if (n != pn) t = t + 1;
		pn = n;
		if (w % 1000 == 0) begin rd(A_PSTS, r); check(r[1] == 0, "STATUS: ~gp_in[31] is 0"); end
		cycles(rnd(30));
	end
	check(t > `A5_WORDS / 50, "P3: the samples rarely moved");
	$display("P3: %0d samples, %0d distinct", `A5_WORDS, t);
	@(negedge clk_sys) begin p3_mode = 0; lwbits = 1; end
	cycles(8 * `A5_SYS_HP_PS / `A5_BR_HP_PS + 8);   // a GPI sample is up to one round trip old

	$display("-- P2b: the stock acked four-phase handshake");
	stalls = 1; resp_chk = 1; max_level = 0; n_link = 0; link_bad = 0; sq_r = sq_w;   // from here on
	rd(A_PSTAT, r); base_ovf = r[31:16];
	for (w = 0; w < `A5_WORDS; w = w + 1) begin
		word = $random(seed);
		v = IOV | word;
		gpo(v);
		gpo(v | STB);
		polls = 0;
		do begin rd(A_GPI, r); polls = polls + 1; end while (!r[17] && polls < 100000);
		check(r[17], "P2b: the ack never rose");
		check(r[15:0] == f_up(word), "P2b: the sample with the ack's rise is not its reply");
		check(r[25] && r[24] && !r[31], "P2b: GPI's present/idle_w/bit 31");
		gpo(v);
		polls = 0;
		do begin rd(A_GPI, r); polls = polls + 1; end while (r[17] && polls < 100000);
		check(!r[17], "P2b: the ack never fell");
		check(r[15:0] == f_dn(word), "P2b: the sample with the ack's fall is not its reply");
	end
	stalls = 0;
	quiet("P2b quiet");
	rd(A_PSTAT, r);
	check(r[0] == 0 && r[31:16] == base_ovf, "P2b: the acked handshake overflowed");
	check(max_level <= 2, "P2b: level rose above 2");
	check(link_bad == 0 && sq_r == sq_w, "P2b: the link front lost or repeated a word");
	$display("P2b: %0d words, link front saw %0d strobes, max level %0d, %0d bad", `A5_WORDS, n_link, max_level,
	         link_bad);

	$display("-- P1: bursts of up to DEPTH stores, back to back");
	fast = 1; resp_chk = 0;
	for (w = 0; w < 200; w = w + 1) begin
		k = 1 + rnd(DEPTH);
		for (j = 0; j < k; j = j + 1) begin v = $random(seed); gpo(v); end
		quiet("P1 burst quiet");
	end
	rd(A_PSTAT, r); check(r[0] == 0 && r[31:16] == base_ovf, "P1: a burst of DEPTH or fewer overflowed");
	rd(A_GPO, r);   check(r == v, "P1: GPO reads the last stored word");

	$display("-- P2: clk_sys stopped");
	for (k = 0; k < 2; k = k + 1) begin
		if (k == 1) begin @(negedge clk) gp.ovf_n = 16'hFFFD; base_ovf = 16'hFFFD; end
		else begin rd(A_PSTAT, r); base_ovf = r[31:16]; end
		sys_run = 0;
		wait (!clk_sys);
		cycles(4);
		for (j = 0; j < DEPTH + 7; j = j + 1) begin
			v = {1'b1, k[0], j[7:0], 22'h1234};                  // distinct for every j and k
			if (j == DEPTH - 1) last = v;
			gpo(v);
		end
		rd(A_PSTAT, r);
		check(r[12:8] == DEPTH, "P2: level is not DEPTH with clk_sys stopped");
		check(r[0] == 1, "P2: the overflow is not flagged");
		check(r[31:16] == ((k == 0) ? base_ovf + 7 : 16'hFFFF), "P2: ovf_count wrong (or not saturating)");
		rd(A_GPO, r);   check(r == last, "P2: GPO is not the last accepted word");
		if (k == 0) noalias("P2, ovf set, queue full");
		check(gp_out == last, "P2: gp_out is not the last accepted word");
		sys_run = 1;
		quiet("P2: the queued words never applied");
		check(gp_out_sys == last, "P2: clk_sys does not end on the last accepted word");
		wr(A_PSTAT, 1);
		rd(A_PSTAT, r); check(r[0] == 0 && r[12:8] == 0, "P2: ovf not cleared by W1C, or level not 0");
	end
	rd(A_PSTAT, r); check(r[31:16] == 16'hFFFF, "P2: W1C cleared the count");

	$display("-- P2d: clk_sys stopped, the queue full, RUN (bit 28) set: a dropped store with bit 28 at 0 clears it alone");
	sys_run = 0;
	wait (!clk_sys);
	cycles(4);
	for (j = 0; j < DEPTH; j = j + 1) begin
		last = {4'b1101, j[7:0], 20'h0_4321};
		gpo(last);
	end
	gpo(32'h7000_0F0F);
	rd(A_GPO, r);   check(r == last && gp_out == last, "P2d: a dropped store with bit 28 at 1 changed GPO");
	gpo(32'h2000_0F0F);
	rd(A_GPO, r);   check(r == (last & ~32'h1000_0000), "P2d: GPO is not the last accepted word with bit 28 at 0");
	check(gp_out == (last & ~32'h1000_0000), "P2d: gp_out is not the last accepted word with bit 28 at 0");
	gpo(32'hF000_0F0F);
	cycles(2);
	check(gp_out == (last & ~32'h1000_0000), "P2d: a dropped store set bit 28 again, or moved another bit");
	sys_run = 1;
	quiet("P2d: the queued words never applied");
	check(gp_out_sys == last, "P2d: clk_sys saw a dropped store: it does not end on the last accepted word");
	check(gp_out == (last & ~32'h1000_0000), "P2d: gp_out moved as the queue drained");
	gpo(32'hD000_4322);
	cycles(2);
	check(gp_out == 32'hD000_4322, "P2d: the next store taken does not write the whole word");
	quiet("P2d quiet");
	wr(A_PSTAT, 1);

	$display("-- P2c: the unacked fast discipline");
	resp_chk = 1; sq_r = sq_w; link_bad = 0; drops0 = n_drop; t = n_link;
	rd(A_PSTAT, r); base_ovf = r[31:16];
	@(negedge clk) gp.ovf_n = 0;
	for (w = 0; w < `A5_WORDS; w = w + 1) begin
		word = $random(seed);
		v = IOV | word;
		gpo(v);
		gpo(v | STB);
		gpo(v);
		if (n_drop != drops0) resp_chk = 0;
	end
	quiet("P2c quiet");
	rd(A_PSTAT, r);
	if (n_drop != drops0) begin
		check(r[0] == 1, "P2c: drops not flagged");
		check(r[31:16] == ((n_drop - drops0 > 16'hFFFF) ? 16'hFFFF : n_drop - drops0), "P2c: ovf_count != drops");
	end
	else check(link_bad == 0 && n_link - t == `A5_WORDS && r[0] == 0, "P2c: no overflow, yet a word was lost");
`ifdef A5_SLOW
	check(n_drop != drops0, "P2c: the fast discipline did not overflow at a slow clk_sys");
`endif
	$display("P2c: %0d words, %0d stores dropped, link front saw %0d strobes", `A5_WORDS, n_drop - drops0,
	         n_link - t);
	wr(A_PSTAT, 1);
	fast = 0;

	$display("-- the HPS reset returns GPO to 0");
	wr(A_DDR, 1);
	gpo(32'hC000_5555);
	quiet("pre-reset quiet");
	@(negedge clk) begin mrst = 1; hps_rst_n = 0; end
	cycles(50);
	@(negedge clk) hps_rst_n = 1;
	cycles(8);
	@(negedge clk) mrst = 0;
	quiet("post-reset quiet");
	rd(A_GPO, r); check(r == 0 && gp_out == 0, "GPO not 0 after the HPS reset");
	check(gp_out_sys == 0, "gp_out_sys not 0 after the HPS reset");
	rd(A_DDR, r); check(r == 0, "RUN not cleared by the HPS reset");
	rd(A_GPI, r); check(r == MAGIC, "GPI not the ID view after the HPS reset");
	rd(A_FAB, r); check(r == 1, "the HPS reset alone cleared RELEASE");

	$display("-- C10: a warm reboot resets the shell (h2f_reset in rst), the clocks stay open");
	gpo(IOV | 32'h0000_0123);
	quiet("pre-reboot quiet");
	@(negedge clk) begin mrst = 1; hps_rst_n = 0; rst = 1; end
	cycles(4 + rnd(20));
	@(negedge clk) begin rst = 0; hps_rst_n = 1; end
	cycles(8);
	@(negedge clk) mrst = 0;
	rd(A_FAB, r);  check(r == 0 && !fabric_release, "RELEASE not 0 after the shell's reset");
	rd(A_STAT, r); check(r == 32'h00000002, "SHELL_STAT.released not 0 after the shell's reset");
	rd(29'h4_0000, r); check(r == 32'hDEADBEEF, "the window not masked after the shell's reset");
	rd(A_GPO, r);  check(r == 0, "GPO not 0 after the shell's reset");
	quiet("post-reboot quiet");
	check(gp_out_sys == 0, "gp_out_sys not 0 after the shell's reset");
	rd(A_PSTAT, r); check(r == 0, "PAIR_STAT not 0 after the shell's reset");
	wr(A_FAB, 1); rd(A_STAT, r); check(r == 32'h00000006, "the second release");
	rd(29'h4_0000, r); check(r == `A5_MODEL(21'h4_0000), "the window after the second release");
	gpo(IOV); quiet("after the second release");
	check(gp_out_sys == IOV, "a GPO store after the second release");

	mon = 0;
	chk.final_check(0);
	check(eq_r == eq_w, "a stored word never presented");
`ifdef LW_TB_CDC
	check(gp.gpo_x.cap.m_n == mn_gpo && gp.gpi_c.cap.m_n == mn_gpi, "a capture took a bit still in flight");
	$display("delay models: GPO captures in flight %0d, GPI %0d (after the reset); edges moved %0d, %0d",
	         gp.gpo_x.cap.m_n - mn_gpo, gp.gpi_c.cap.m_n - mn_gpi, gp.gpo_x.sync_r.m_n, gp.gpi_c.sync_r.m_n);
`endif
	check(min_run >= 3, "P1: a word held fewer than the three cycles the handshake promises");
	$display("%0d words presented, shortest hold %0d clk_sys cycles", n_pres, min_run);
	fails = fails + chk.fails;
	checks = checks + chk.checks;
	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end
`endif

//////////////////////////////////////////////////////////////////////////////
// arm P: the shell's fixed point (C9).  The three shell modules with the HPS presenting no request: every VALID
// low, every payload random each cycle, hps_rst_n high, rst low, released low.  Each order: every register (ours
// and lw_cdc.sv's cells: a5_fixpt.vh, written by run.sh) is held, at its initial value (or X, xm), then woken one
// at a time in a random order with random gaps; every output port of the three modules is checked each cycle
// against its idle value (the value a full reset leaves): equal (or X while a register is still held X) and,
// once every register is awake, equal with no X.  lw_hrst alone may fall once per order: lw_arst's initial value
// is "in reset", and with hps_rst_n high it flushes.  lw_wdata and lw_be are the W payload passed through and are
// left out (lw_write and lw_wburst qualify them).  Before the orders: each of our registers' reset value equals
// its initial value.  The first half of the orders runs with clk_sys stopped (stage 1 before the release), the
// rest with it running and gp_in random, the registers then held at their initial values only (clk_sys is stage
// 2: it has no edge while configuration wakes the shell).
//////////////////////////////////////////////////////////////////////////////
`ifdef A5_ARM_P
`include "a5_fixpt.vh"

reg clk_sys = 0, sys_run = 0;
always #7.3 if (sys_run) clk_sys = ~clk_sys; else clk_sys = 0;

reg         rst = 0, hps_rst_n = 1;
reg  [3:0]  awid = 0, arid = 0;
reg  [28:0] awaddr = 0, araddr = 0;
reg  [7:0]  awlen = 0, arlen = 0;
reg  [2:0]  awsize = 0, arsize = 0, awprot = 0, arprot = 0;
reg  [1:0]  awburst = 0, arburst = 0;
reg         awlock = 0, arlock = 0, wlast = 0, bready = 1, rready = 1;
reg  [3:0]  awcache = 0, arcache = 0, wstrb = 0;
reg  [31:0] wdata = 0, gp_in = 0, win_rdata = 32'h1234_5678;
reg  [127:0] wdata4 = 0;
reg  [15:0] wstrb4 = 0;
reg  [37:0] awaddr4 = 0, araddr4 = 0;
wire        awvalid = 1'b0, wvalid = 1'b0, arvalid = 1'b0;

wire        awready, wready, bvalid, arready, rvalid, rlast, lw_hrst, present, idle, idle_w;
wire [3:0]  bid, rid;
wire [1:0]  bresp, rresp, lw_freed;
wire [31:0] rdata, lw_wdata;
wire [20:0] lw_raddr, lw_waddr;
wire        lw_write, lw_wburst;
wire [3:0]  lw_be;

hps_lw_bridge_a5 fw
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .lw_hrst(lw_hrst), .lw_freed(lw_freed), .present(present),
	.idle(idle), .idle_w(idle_w),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(awlock),
	.awcache(awcache), .awprot(awprot), .awvalid(awvalid), .awready(awready),
	.wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(arlock),
	.arcache(arcache), .arprot(arprot), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.lw_raddr(lw_raddr), .lw_rdata(bus_rdata), .lw_waddr(lw_waddr), .lw_write(lw_write), .lw_wdata(lw_wdata),
	.lw_be(lw_be), .lw_wburst(lw_wburst)
);

wire         awready4, wready4, bvalid4, arready4, rvalid4, rlast4, idle4;
wire [3:0]   bid4, rid4;
wire [1:0]   bresp4, rresp4;
wire [127:0] rdata4;

axi4_answer_all #(.DW(128), .AW(38), .IW(4)) aa
(
	.clk(clk), .rst(rst), .hps_rst_n(hps_rst_n), .idle(idle4),
	.awid(awid), .awaddr(awaddr4), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(awlock),
	.awcache(awcache), .awprot(awprot), .awvalid(awvalid), .awready(awready4),
	.wdata(wdata4), .wstrb(wstrb4), .wlast(wlast), .wvalid(wvalid), .wready(wready4),
	.bid(bid4), .bresp(bresp4), .bvalid(bvalid4), .bready(bready),
	.arid(arid), .araddr(araddr4), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(arlock),
	.arcache(arcache), .arprot(arprot), .arvalid(arvalid), .arready(arready4),
	.rid(rid4), .rdata(rdata4), .rresp(rresp4), .rlast(rlast4), .rvalid(rvalid4), .rready(rready)
);

wire [31:0] bus_rdata, gp_out, gp_out_sys;
wire        win_write, win_wburst, fabric_release, ddr_run;

lw_gp gp
(
	.clk(clk), .rst(rst), .lw_hrst(lw_hrst),
	.lw_raddr(lw_raddr), .bus_rdata(bus_rdata), .win_rdata(win_rdata), .lw_waddr(lw_waddr), .lw_write(lw_write),
	.lw_wburst(lw_wburst), .lw_wdata(lw_wdata), .lw_be(lw_be), .win_write(win_write), .win_wburst(win_wburst),
	.released(1'b0), .fabric_release(fabric_release),
	.gp_out(gp_out), .clk_sys(clk_sys), .rst_sys(1'b0), .gp_out_sys(gp_out_sys), .gp_in(gp_in),
	.gp_in_lw(32'd0), .core_magic(32'h5CA6_2301), .ddr_run(ddr_run), .ddr_idle(1'b1), .ddr_stat(32'd0),
	.cram(2'b00), .cram_stat(32'd0), .cram_clr(), .save_stat(2'b01), .save_clr()
);

// every output port of the shell but lw_hrst (and the W payload passed through)
wire [511:0] outs = {
	awready, wready, bid, bresp, bvalid, arready, rid, rdata, rresp, rlast, rvalid, lw_freed, present, idle, idle_w,
	lw_raddr, lw_waddr, lw_write, lw_wburst,
	awready4, wready4, bid4, bresp4, bvalid4, arready4, rid4, rdata4, rresp4, rlast4, rvalid4, idle4,
	bus_rdata, gp_out, gp_out_sys, win_write, win_wburst, fabric_release, ddr_run };
reg  [511:0] idle_ref = 0;
reg          mon = 0, xm = 0, hrst_fell = 0;
integer      n_moves = 0, n_xcyc = 0, n_cyc = 0, n_xrel = 0, n_xdrain = 0;

// the HPS presents no request: the payloads move, no VALID rises
always @(negedge clk) begin
	awid <= $random(seed); arid <= $random(seed); awaddr <= $random(seed); araddr <= $random(seed);
	awlen <= $random(seed); arlen <= $random(seed); awsize <= $random(seed); arsize <= $random(seed);
	awburst <= $random(seed); arburst <= $random(seed); awlock <= $random(seed); arlock <= $random(seed);
	awcache <= $random(seed); arcache <= $random(seed); awprot <= $random(seed); arprot <= $random(seed);
	wdata <= $random(seed); wstrb <= $random(seed); wlast <= $random(seed);
	bready <= $random(seed); rready <= $random(seed);
	wdata4 <= {$random(seed), $random(seed), $random(seed), $random(seed)}; wstrb4 <= $random(seed);
	awaddr4 <= {$random(seed), $random(seed)}; araddr4 <= {$random(seed), $random(seed)};
end
always @(negedge clk_sys) gp_in <= $random(seed);

task outcheck;
	integer b;
	reg bad, xs;
	begin
		bad = 0; xs = 0;
		for (b = 0; b < 512; b = b + 1) begin
			if (outs[b] === 1'bx || outs[b] === 1'bz) xs = 1;
			else if (outs[b] !== idle_ref[b]) bad = 1;
		end
		n_cyc = n_cyc + 1;
		if (xs) n_xcyc = n_xcyc + 1;
		checks = checks + 1;
		if (bad || (xs && !xm)) begin
			n_moves = n_moves + 1; fails = fails + 1;
			if (n_moves < 10) $display("FAIL an output left its idle value at %0t (xm %0d): %h vs %h", $time, xm, outs, idle_ref);
		end
		checks = checks + 1;
		if (lw_hrst === 1'b0) hrst_fell = 1;
		else if (hrst_fell || (lw_hrst !== 1'b1 && !xm)) begin
			fails = fails + 1; $display("FAIL lw_hrst rose or was unknown at %0t", $time);
		end
	end
endtask

always @(posedge clk) if (mon) begin #0.1; outcheck; end

initial begin : main
	integer o, k, t, n, perm [0:FX_N-1];
	#1;
	fx_snap(0);
	fx_init(0);
	$display("-- P: reset value equals initial value, %0d registers (%0d of ours)", FX_N, FX_OURS);
	@(negedge clk) rst = 1;
	cycles(6);
	#0.1 fx_rst(0);
	@(negedge clk) rst = 0;
	cycles(40);
	#0.1 idle_ref = outs;
	check(^idle_ref !== 1'bx, "the idle outputs after a reset are not all known");
	check(lw_hrst === 1'b0, "lw_hrst high with hps_rst_n high after the reset");
	check(awready && arready && !bvalid && !rvalid && idle && idle_w && awready4 && arready4 && idle4,
	      "the idle state is not ready and idle");
	check(bus_rdata == 32'hDEADBEEF && !fabric_release && !win_write && !win_wburst && gp_out == 0, "the shell's idle");
	for (o = 0; o < `A5_ORDERS; o = o + 1) begin
		if (o == `A5_ORDERS / 2) begin sys_run = 1; $display("-- P: clk_sys running from order %0d", o); end
		// X only while clk_sys is stopped: clk_sys is stage 2 and has no edge before RELEASE, so it cannot run while
		// configuration wakes the shell; with it running, a held-X lw_xfer hold register would be captured as data
		xm = (o < `A5_ORDERS / 2) && o % 2;
		for (k = 0; k < FX_N; k = k + 1) perm[k] = k;
		for (k = FX_N - 1; k > 0; k = k - 1) begin t = rnd(k + 1); n = perm[k]; perm[k] = perm[t]; perm[t] = n; end
		@(negedge clk);
		for (k = 0; k < FX_N; k = k + 1) fx_hold(k, xm);
		hrst_fell = 0; mon = 1;
		cycles(rnd(4));
		for (k = 0; k < FX_N; k = k + 1) begin
			@(negedge clk);
			fx_wake(perm[k]);
			n = rnd(8); if (n) cycles(n - 1);
		end
		cycles(40);
		#0.1;
		checks = checks + 1;
		if (outs !== idle_ref) begin fails = fails + 1; $display("FAIL order %0d: not idle once every register woke: %b", o, outs ^ idle_ref); end
		// after an X order the release: clk_sys starts with the queue's two reset words still to cross (the case
		// they exist for); every output stays idle each cycle, gp_out_sys 0 among them, and the queue drains
		if (xm) begin : after_x
			integer t2;
			xm = 0; sys_run = 1; n_xrel = n_xrel + 1;
			t2 = 0;
			while ((gp.level != 0 || gp.busy) && t2 < 2000) begin @(posedge clk); t2 = t2 + 1; end
			cycles(20);
			#0.1;
			checks = checks + 1;
			if (gp.level != 0 || gp_out_sys !== 32'd0 || outs !== idle_ref) begin
				fails = fails + 1; $display("FAIL order %0d: after the release gp_out_sys %h level %0d", o, gp_out_sys, gp.level);
			end
			if (t2 > 0) n_xdrain = n_xdrain + 1;
			mon = 0; sys_run = 0; wait (!clk_sys); cycles(4);
		end
		mon = 0;
	end
	check(n_moves == 0, "an output moved");
	check(n_xrel == `A5_ORDERS / 4 && n_xdrain > 0, "no X order released into a running clk_sys with words to cross");
	$display("P: %0d X orders then released, %0d of them with the reset words still to cross; gp_out_sys stayed 0",
	         n_xrel, n_xdrain);
	$display("P: %0d orders of %0d registers, %0d cycles checked (%0d with an X while held), %0d moves", `A5_ORDERS,
	         FX_N, n_cyc, n_xcyc, n_moves);
	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end
`endif

//////////////////////////////////////////////////////////////////////////////
// arm Q: lw_gp alone at the register bus, adversarial (the lw_cdc delay models on).  Each bridge cycle one of:
// a GPO store of the next unique word (some partial), a PAIR_STAT W1C, a store to RELEASE or DDR_CTRL, a partial
// or burst-beat store to a shell word, a store at a shell word's offset in another page, the shell's rst
// (1-12 cycles, in the middle of transfers), lw_hrst (1-40 cycles; some rise with a W1C in the same cycle, F8),
// clk_sys started or stopped, `released` toggled, or a gap.  An independent model checks every cycle RELEASE,
// RUN, GPO, ovf and ovf_count, TICKS, the read mux (random lw_raddr) and win_write / win_wburst.  On clk_sys,
// every word presented must be 0 (once per reset) or an accepted store, in store order, never skipping one
// accepted since the last reset, held 3 cycles or more; after a reset at most the one word in flight is old (F7).
// A drop is legal only with DEPTH words unpresented (within the reset words' slack) and clears GPO's bit 28 if its own
// is 0.  At the end the queue drains
// to the last accepted word.
//////////////////////////////////////////////////////////////////////////////
`ifdef A5_ARM_Q
`ifndef A5_QOPS
`define A5_QOPS 200000
`endif
localparam DEPTH = 16;
localparam QN = 1 << 19;

reg clk_sys = 0, sys_run = 0;
real sys_hp;
initial begin
	sys_hp = `A5_SYS_HP_PS * 1.00005 / 1000.0;
	#(rnd(1000) / 100.0);
	forever begin #(sys_hp); if (sys_run || clk_sys) clk_sys = ~clk_sys; end
end

reg         rst = 1, hrst = 0, lw_write = 0, lw_wburst = 0, released = 0;
reg  [20:0] lw_waddr = 0, lw_raddr = 0;
reg  [31:0] lw_wdata = 0, win_rdata = 0;
reg   [3:0] lw_be = 4'hF;
wire [31:0] gp_out, gp_out_sys, bus_rdata;
wire        win_write, win_wburst, fabric_release, ddr_run;

lw_gp #(.CAPS(32'h1), .DEPTH(DEPTH), .MIN_HOLD(2)) gp
(
	.clk(clk), .rst(rst), .lw_hrst(hrst), .lw_raddr(lw_raddr), .bus_rdata(bus_rdata), .win_rdata(win_rdata),
	.lw_waddr(lw_waddr), .lw_write(lw_write), .lw_wburst(lw_wburst), .lw_wdata(lw_wdata), .lw_be(lw_be),
	.win_write(win_write), .win_wburst(win_wburst), .released(released), .fabric_release(fabric_release),
	.gp_out(gp_out), .clk_sys(clk_sys), .rst_sys(1'b0), .gp_out_sys(gp_out_sys), .gp_in(32'h0123_4567),
	.gp_in_lw(32'd0), .core_magic(32'h5CA6_23A4), .ddr_run(ddr_run), .ddr_idle(1'b1), .ddr_stat(32'h0005_A5C3),
	.cram(2'b00), .cram_stat(32'd0), .cram_clr(), .save_stat(2'b01), .save_clr()
);

// the model, on clk: compared first (the DUT's state after the last edge), then stepped from this cycle's inputs
reg  [31:0] seq = 1, m_gpo = 0, m_ticks = 0, last_acc = 0;
integer     acc_ep [0:QN-1];
integer     epoch = 0, unp = 0, n_acc = 0, n_drop = 0, n_rst = 0, n_midrst = 0, n_hrst = 0, n_coinc = 0;
integer     n_w1c = 0, n_alias = 0, n_part = 0, n_burst = 0, n_rel = 0, n_mdl = 0;
reg         m_rel = 0, m_run = 0, m_ovf = 0, m_hq = 1, m_rq = 1, by_rst = 0;
reg  [31:0] rst_inflight = 0;
reg  [15:0] m_cnt = 0;
integer     n_runclr = 0, n_first = 0, n_hfull = 0;
integer     ii;
initial for (ii = 0; ii < QN; ii = ii + 1) acc_ep[ii] = -1;
// store number s as GPO's word: RUN (bit 28) from the number, so a drop meets it both ways
function [31:0] qw(input [31:0] s);
	qw = {3'd0, s[0] ^ s[2] ^ s[5], s[27:0]};
endfunction

task qfail(input [8*72-1:0] what);
	begin
		fails = fails + 1;
		if (n_mdl < 20) $display("FAIL %0s at %0t", what, $time);
		n_mdl = n_mdl + 1;
	end
endtask

function [31:0] m_word(input [20:0] a);
	if (a[20:12] != 9'h010) m_word = released ? win_rdata : 32'hDEADBEEF;
	else case ({a[11:2], 2'b00})
		12'h000: m_word = 32'h4135_5348;
		12'h00C: m_word = {29'd0, released, 1'b1, 1'b0};
		12'h010: m_word = {31'd0, m_run};
		12'h014: m_word = {31'd0, m_rel};
		12'h018: m_word = m_ticks;
		12'h01C: m_word = 32'h0005_A5C3;
		12'h100: m_word = m_gpo;
		12'h114: m_word = {m_cnt, 3'd0, gp.level[4:0], 7'd0, m_ovf};
		12'h11C: m_word = 32'h5CA6_23A4;
		12'h10C, 12'h110, 12'h118: m_word = 0;
		default: m_word = (a[11:2] > 10'h047) ? 32'd0 : bus_rdata;    // the words the model does not hold
	endcase
endfunction

always @(posedge clk) begin : model
	reg pg, full, hr;
	pg = lw_waddr[20:12] == 9'h010;
	full = lw_write && pg && lw_be == 4'hF;
	hr = hrst && !m_hq;
	if (!rst) begin
		checks = checks + 1;
		if (gp.rel_q !== m_rel || fabric_release !== m_rel) qfail("RELEASE differs from the model");
		if (ddr_run !== m_run) qfail("RUN differs from the model");
		if (gp_out !== m_gpo) qfail("GPO (gp_out) differs from the model");
		if (gp.ovf_q !== m_ovf || gp.ovf_n !== m_cnt) qfail("ovf or ovf_count differs from the model");
		if (gp.ticks !== m_ticks) qfail("TICKS differs from the model");
		if (gp.level > DEPTH) qfail("level above DEPTH");
		if (bus_rdata !== m_word(lw_raddr)) qfail("a shell read differs from the model");
	end
	checks = checks + 1;
	if (win_write !== (lw_write && !pg && released) || win_wburst !== (lw_wburst && !pg && released))
		qfail("win_write or win_wburst wrong");
	if (rst && !m_rq) begin                               // F7: only the word already in flight may still cross
		rst_inflight = gp.busy ? gp.gpo_x.lwsrc_d : 32'd0; by_rst = 1;
	end
	m_rq = rst;
	if (rst) begin
		m_rel = 0; m_run = 0; m_gpo = 0; m_ovf = 0; m_cnt = 0; m_ticks = 0; unp = 0;
		if (gp.busy) n_midrst = n_midrst + 1;
		epoch = epoch + 1;
	end
	else begin
		m_ticks = m_ticks + 1;
		if (hr && gp.full) n_hfull = n_hfull + 1;
		if (hr) begin m_gpo = 0; epoch = epoch + 1; unp = 0; by_rst = 0; end
		if (full && lw_waddr[11:2] == 10'h040 && !hrst) begin
			if (gp.full) begin
				n_drop = n_drop + 1;
				if (unp + 3 < DEPTH) begin qfail("a store dropped while the queue had room"); $display("   unpresented %0d", unp); end
				m_ovf = 1; if (m_cnt != 16'hFFFF) m_cnt = m_cnt + 1;
				if (m_gpo[28] && !lw_wdata[28]) n_runclr = n_runclr + 1;
				if (!lw_wdata[28]) m_gpo[28] = 0;                // RUN alone is cleared by a dropped store
			end
			else begin acc_ep[lw_wdata[27:0]] = epoch; unp = unp + 1; n_acc = n_acc + 1; last_acc = lw_wdata; m_gpo = lw_wdata; end
		end
		if (full && lw_waddr[11:2] == 10'h045 && lw_wdata[0]) begin
			if (hr && m_ovf) n_coinc = n_coinc + 1;
			m_ovf = 0;
		end
		if (full && lw_waddr[11:2] == 10'h005 && lw_wdata[0]) m_rel = 1;
		if (hrst) m_run = 0;
		else if (full && lw_waddr[11:2] == 10'h004) m_run = lw_wdata[0];
	end
	m_hq = rst || hrst;
end

// the clk_sys monitor
integer run = 100, min_run = 1000000, n_pres = 0, n_zero = 0, zero_ep = -1, seen_ep = 0, n_old = 0, max_old = 0;
integer n_old1 = 0, last_idx = 0, idx, jj;
reg [31:0] last_seen = 0;
always @(posedge clk_sys) begin #0.001;
	if (gp_out_sys !== last_seen) begin
		checks = checks + 1;
		n_pres = n_pres + 1;
		if (run < 3) begin qfail("a word held fewer than three clk_sys cycles"); end
		if (run < min_run) min_run = run;
		if (seen_ep != epoch) begin seen_ep = epoch; n_old = 0; end
		idx = gp_out_sys[27:0];
		if (^gp_out_sys === 1'bx) qfail("an unknown word presented");
		else if (gp_out_sys == 0) begin
			n_zero = n_zero + 1;
			if (epoch == zero_ep) qfail("a 0 presented with no reset since the last 0");
			zero_ep = epoch;
		end
		else if (idx >= seq || gp_out_sys !== qw(idx) || acc_ep[idx] < 0)
			qfail("a word presented that no accepted store made");
		else if (idx <= last_idx) qfail("a word presented out of order or twice");
		else begin
			for (jj = last_idx + 1; jj < idx; jj = jj + 1)
				if (acc_ep[jj] == epoch) qfail("an accepted store skipped with no reset after it");
			if (acc_ep[idx] == epoch && last_seen != 0 && zero_ep != epoch)
				qfail("a word stored after a reset presented before the reset's 0");
			if (acc_ep[idx] == epoch) zero_ep = epoch;       // the reset's 0 is past, also one that changed nothing
			if (acc_ep[idx] == epoch) unp = unp - 1;
			else begin
				n_old = n_old + 1; if (n_old > max_old) max_old = n_old;
				if (n_old == 1) n_old1 = n_old1 + 1;
				if (n_old > 1) qfail("after a reset, a word presented that was not the one in flight");
				if (by_rst && gp_out_sys !== rst_inflight) qfail("after rst, an old word presented that was not in flight at it");
			end
			last_idx = idx;
		end
		last_seen = gp_out_sys;
		run = 1;
	end
	else run = run + 1;
end

task shell_store(input [11:0] o, input [31:0] d);
	begin lw_write = 1; lw_waddr = {9'h010, o}; lw_wdata = d; lw_be = 4'hF; end
endtask

initial begin : stim
	integer op, k, g;
	reg [11:0] o;
	cycles(6);
	@(negedge clk) rst = 0;
	for (op = 0; op < `A5_QOPS; op = op + 1) begin
		@(negedge clk);
		lw_write = 0; lw_wburst = 0; lw_be = 4'hF;
		g = rnd(80) * 4;
		lw_raddr = rnd(4) ? {9'h010, g[11:0]} : $random(seed);
		win_rdata = $random(seed);
		k = rnd(1000);
		case (rnd(4)) 0: o = 12'h014; 1: o = 12'h010; 2: o = 12'h100; default: o = 12'h114; endcase
		if (k < 3) begin
			rst = 1; n_rst = n_rst + 1; cycles(rnd(12)); @(negedge clk) rst = 0;
			// a store in the first cycle after it, behind the two zeros the reset queued
			if (op % 2) begin shell_store(12'h100, qw(seq)); seq = seq + 1; n_first = n_first + 1; end
		end
		else if (k < 6) begin hrst = 1; n_hrst = n_hrst + 1; cycles(rnd(40)); @(negedge clk) hrst = 0; end
		else if (k < 9) begin                                    // lw_hrst rises with a W1C in the same cycle
			hrst = 1; n_hrst = n_hrst + 1; shell_store(12'h114, 1);
			@(negedge clk) lw_write = 0; cycles(rnd(20)); @(negedge clk) hrst = 0;
		end
		else if (k < 14) sys_run = !sys_run;
		else if (k < 16) released = !released;
		else if (k < 30) begin shell_store(12'h114, rnd(4) != 0); n_w1c = n_w1c + 1; end
		else if (k < 33) begin shell_store(12'h014, $random(seed)); n_rel = n_rel + 1; end
		else if (k < 36) shell_store(12'h010, $random(seed));
		else if (k < 44) begin shell_store(o, $random(seed)); lw_be = rnd(15); n_part = n_part + 1; end
		else if (k < 50) begin lw_wburst = 1; lw_waddr = {9'h010, o}; lw_wdata = $random(seed); n_burst = n_burst + 1; end
		else if (k < 58) begin
			lw_write = rnd(2); lw_wburst = !lw_write; lw_wdata = $random(seed); n_alias = n_alias + 1;
			g = rnd(512); if (g == 9'h010) g = 9'h011;
			lw_waddr = {g[8:0], o};
		end
		else if (k < 70) begin shell_store(12'h100, qw(seq)); lw_be = 1 + rnd(14); seq = seq + 1; n_part = n_part + 1; end
		else if (k < 700) begin shell_store(12'h100, qw(seq)); seq = seq + 1; end
		else begin g = rnd(100); cycles((g < 90) ? rnd(4) : rnd(200)); end
		if (seq >= QN - 2) op = `A5_QOPS;
	end
	@(negedge clk) begin lw_write = 0; lw_wburst = 0; sys_run = 1; end
	cycles(20000 + 20 * `A5_SYS_HP_PS / `A5_BR_HP_PS * DEPTH);
	check(gp.level == 0, "the queue did not drain");
	check(acc_ep[last_acc[27:0]] != epoch || gp_out_sys == last_acc, "the last accepted store was not presented");
`ifdef LW_TB_CDC
	check(gp.gpo_x.cap.m_n == 0, "a capture took a bit still in flight");
`endif
	check(n_runclr > 0, "coverage: no dropped store cleared RUN");
	check(n_first > 0 && n_hfull > 0, "coverage: no store in the cycle after rst, or no lw_hrst rise at a full queue");
	check(n_drop > 0 && n_coinc > 0 && n_midrst > 0 && n_old1 > 0 && n_rel > 0 && n_alias > 0,
	      "coverage: no drop, no W1C at an lw_hrst rise with ovf set, no mid-transfer rst, or no old word after one");
	$display("Q: stores %0d accepted %0d dropped %0d; W1C %0d (%0d at an lw_hrst rise with ovf set); partial %0d, burst %0d,",
	         seq - 1, n_acc, n_drop, n_w1c, n_coinc, n_part, n_burst);
	$display("Q: aliased %0d; rst %0d (%0d rst cycles with the crossing busy), lw_hrst %0d; presented %0d (zeros %0d), the one word",
	         n_alias, n_rst, n_midrst, n_hrst, n_pres, n_zero);
	$display("Q: in flight presented after a reset %0d times, never more than %0d; shortest hold %0d", n_old1, max_old,
	         min_run);
	$display("%s: %0d checks, %0d failures", fails ? "FAILED" : "PASSED", checks, fails);
	$finish;
end
`endif

endmodule

`default_nettype wire
