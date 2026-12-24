// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  lp4b_tb.sv -- part of the DE25-Nano framework's benches (tb/de25)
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

// The shell's fabric-memory path (tb/de25/lp4b.sh): de25_lp4b on a stand-in for its EMIF (lp4b_emif_stub.sv), with
// de25_h2f_ram on its bridge port and de25_vbuf_route in front of its scaler port, wired as sys_top_de25 wires them
// with MISTER_DE25_DDRAM2, _CPU and _FB. Three masters share the memory and one model: an AXI4 master at the bridge
// (every size, bursts to 8 beats), the core's DDRAM2 port (bursts of 8-byte words) and the scaler (16-word reads).
//   1  before "calibrated": the bridge answers by itself (zeros, the write dropped, one event each); the scaler is
//      served by memory A whatever core_fb says
//   2  ready follows the calibration            3  each path alone, then each reads what another wrote; a bridge
//      access at bit 30 or 37 reads zeros, writes nothing, and counts one event
//   4  all three together, every word checked
//   5  a warm reboot in the middle of traffic (the shell's resets rise together, the EMIF keeps running): the master
//      drains before its reset, the stub sees no protocol violation; forty more at random instants; then checked
//      traffic again. 5b: the memory port stops answering and the bridge's watchdog answers in its place
//   6  the EMIF reports a failure: fail, not ready, nothing hangs
//   F  (TMO below 20: the calibration never comes) fail rises at the timeout and every master is still answered
// +var=N (0..3) moves the seeds and the first reboot's instant. Variants 4 and up are cases of their own:
//   4  de25_vbuf_route alone (a second instance, simple A and B models): 64 words owed to B, b_ok low 17 cycles,
//      then high: the 64 words are zeros, a read held through it is A's, owed returns to 0, then B serves again
//   5  after 2: the EMIF's port drops (rdy_drop) at the first R beat of ram1's 128-word read, for 40 clk_axi
//      cycles: ram1 gets all 128 words (each its own or a zero), the master's reset follows `drained`, not the
//      drain's timeout; then fail 1, ready 0, and B never runs again once the port is back
//   6  after 2: a warm reboot without a lock loss starts B again; then the PLL loses lock and clk_axi stops: ready
//      and core_open fall while unlocked, fail rises; after clk_axi and the lock return (and the stub has
//      calibrated again) B never runs and fail stays
//   7  the status read is answered SLVERR (both status bits set) from the start: past the stub's calibration,
//      neither calibrated nor fail; then the read is never answered (RVALID; after a new configuration, ARREADY):
//      fail 2^16 clk_br cycles later each time
//   8  the PLL never locks (clk_axi runs free, the memory calibrates): neither ready nor fail until pll_dead, then
//      fail with reason 6 and the calibration visible; every master is still answered
//   9  the PLL locks long after the memory calibrated: ready, no fail, no core_init_n pulse; then the whole run
//   10 calibrated and locked, the port closed until the second core_init_n pulse: ready; then the whole run
// The verdict is the last line: PASS or FAIL.
`timescale 1ns/1ps
module lp4b_tb;
parameter TMO = 28;
parameter CAL = 3000;
parameter RTY = 10;
reg clk_br = 0, clk_axi = 0, clk_c = 0, ninit_done = 1, locked = 0, rst_br = 1, rst_ddr = 1, rst_c = 1, axi_stop = 0;
always #10 clk_br = ~clk_br;
always #5 if (!axi_stop) clk_axi = ~clk_axi;     // variant 6 stops it with the lock
always #7.385 clk_c = ~clk_c;
wire [3:0] dm, dqs, dqsn; wire [31:0] dq;
integer errors = 0;

// ---- the bridge
wire en, nr_ev, dead; wire [26:0] m_a; wire [7:0] m_bc, m_be; wire m_wait, m_rdv, m_rd, m_wr; wire [63:0] m_rdata, m_wdata;
reg [3:0] awid = 0, arid = 0; reg [37:0] awaddr = 0, araddr = 0; reg [7:0] awlen = 0, arlen = 0; reg [2:0] awsize = 4, arsize = 4;
reg [1:0] awburst = 1, arburst = 1; reg awvalid = 0, wvalid = 0, wlast = 0, bready = 0, arvalid = 0, rready = 0;
reg [127:0] wd = 0; reg [15:0] ws = 0; reg [7:0] h2f_hi = 0;   // the bridge address's bits 37:30
wire awready, wready, bvalid, arready, rvalid, rlast; wire [127:0] rd; wire [3:0] bid, rid; wire [1:0] bresp, rresp;
de25_h2f_ram #(.WD(10)) bridge
(
	.clk(clk_br), .rst(rst_br), .en(en), .nr_ev(nr_ev), .dead(dead),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid), .awready(awready),
	.wdata(wd), .wstrb(ws), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid), .arready(arready),
	.rid(rid), .rdata(rd), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
	.ram_address(m_a), .ram_burstcount(m_bc), .ram_waitrequest(m_wait), .ram_readdata(m_rdata),
	.ram_readdatavalid(m_rdv), .ram_read(m_rd), .ram_writedata(m_wdata), .ram_byteenable(m_be), .ram_write(m_wr)
);
integer nr_n = 0; always @(posedge clk_br) if (nr_ev) nr_n = nr_n + 1;

// ---- the core's DDRAM port
reg [28:0] c_a = 0; reg [7:0] c_bc = 1, c_be = 8'hFF; reg c_rd = 0, c_wr = 0; reg [63:0] c_wd = 0;
wire c_wait, c_rdv; wire [63:0] c_rdata;

// ---- the scaler and memory A
reg [27:0] s_a = 0; reg [7:0] s_bc = 16; reg s_rd = 0, s_wr = 0; reg core_fb = 0;
wire s_wait, s_rdv; wire [127:0] s_rdata;
wire a_rd, a_wr, b_rd, b_ok, b_wait, b_rdv; wire [127:0] b_rdata;
reg a_rnd = 0; always @(posedge clk_axi) a_rnd <= ($random & 3) == 0;
reg [27:0] a_addr = 0; integer a_left = 0, a_delay = 0, a_writes = 0;
wire a_wait = a_rnd | (a_left != 0);
reg a_rdv = 0; reg [127:0] a_rdata = 0;
function [127:0] apat(input [27:0] a); apat = {4{4'hA, a}}; endfunction
always @(posedge clk_axi) begin
	a_rdv <= 0;
	if (a_rd && !a_wait) begin a_addr <= s_a; a_left <= s_bc; a_delay <= 6; end
	else if (a_left != 0) begin
		if (a_delay != 0) a_delay <= a_delay - 1;
		else begin a_rdv <= 1; a_rdata <= apat(a_addr); a_addr <= a_addr + 1; a_left <= a_left - 1; end
	end
	if (a_wr && !a_wait) a_writes <= a_writes + 1;
end
reg rr_v = 0;
de25_vbuf_route route
(
	.clk(clk_axi), .rst(rst_ddr), .core_fb(core_fb),
	.s_address(s_a), .s_burstcount(s_bc), .s_waitrequest(s_wait), .s_readdata(s_rdata), .s_readdatavalid(s_rdv),
	.s_read(s_rd), .s_write(s_wr),
	.a_waitrequest(a_wait), .a_readdata(a_rdata), .a_readdatavalid(a_rdv), .a_read(a_rd), .a_write(a_wr),
	.b_ok(b_ok), .b_waitrequest(b_wait), .b_readdata(b_rdata), .b_readdatavalid(b_rdv), .b_read(b_rd)
);

wire ready, fail, rerr, core_open; wire [15:0] t_cal;
reg pll_dead = 0; wire [12:0] diag;
de25_lp4b #(.TMO(TMO), .DRN(12), .RTY(RTY)) dut
(
	.clk_br(clk_br), .ninit_done(ninit_done), .rst_br(rst_br), .clk_axi(clk_axi), .axi_locked(locked), .rst_ddr(rst_ddr),
	.pll_dead(pll_dead), .diag(diag),
	.ready(ready), .fail(fail), .rerr(rerr), .t_cal(t_cal),
	.ram1_clk(clk_c), .rst_ram1(rst_c), .ram1_reset_req(1'b0), .ram1_address(c_a), .ram1_burstcount(c_bc),
	.ram1_waitrequest(c_wait), .ram1_readdata(c_rdata), .ram1_readdatavalid(c_rdv), .ram1_read(c_rd),
	.ram1_writedata(c_wd), .ram1_byteenable(c_be), .ram1_write(c_wr), .core_open(core_open),
	.h2f_address(m_a), .h2f_burstcount(m_bc), .h2f_waitrequest(m_wait), .h2f_readdata(m_rdata),
	.h2f_readdatavalid(m_rdv), .h2f_read(m_rd), .h2f_writedata(m_wdata), .h2f_byteenable(m_be), .h2f_write(m_wr),
	.vbuf_reset_req(rr_v), .vbuf_address(s_a), .vbuf_burstcount(s_bc), .vbuf_waitrequest(b_wait),
	.vbuf_readdata(b_rdata), .vbuf_readdatavalid(b_rdv), .vbuf_read(b_rd), .vbuf_ok(b_ok),
	.LPDDR4B_REFCLK_p(1'b0), .LPDDR4B_CS_n(), .LPDDR4B_CA(), .LPDDR4B_CK(), .LPDDR4B_CK_n(), .LPDDR4B_CKE(),
	.LPDDR4B_DM(dm), .LPDDR4B_DQ(dq), .LPDDR4B_DQS(dqs), .LPDDR4B_DQS_n(dqsn), .LPDDR4B_RESET_n(), .LPDDR4B_RZQ(1'b0)
);
defparam dut.emif_b.MB = 12;
defparam dut.emif_b.CAL_CYCLES = CAL;
assign en = ready;

// the memory as each master believes it: 128 KiB. The bridge owns [0, 32 KiB), the core [32 KiB, 96 KiB).
reg [7:0] model [0:131071];
reg chk_on = 1; reg stop = 0;             // a reset is under way: the masters let go
integer i, k, n, t0, var_ns = 0, sd = 1;

// ---- variant 4: a second router, driven directly. B holds its answers (u_hold) and loses its queue while u_bok
// is low, as ddr_axi4 in reset does; u_gen marks B's words by the b_ok episode that answered them.
reg u_rst = 1, u_bok = 0, u_rd = 0, u_hold = 1; reg [27:0] u_a = 0; reg [7:0] u_bc = 16; integer u_gen = 0;
wire u_wait, u_rdv, u_ard, u_awr, u_brd; wire [127:0] u_rdata;
reg u_ardv = 0, u_brdv = 0; reg [127:0] u_ardata = 0, u_brdata = 0;
function [127:0] bpat(input [27:0] a, input integer g); bpat = {32'hB0B0_0000 + g, 4'hB, a, 64'd0}; endfunction
de25_vbuf_route route4
(
	.clk(clk_axi), .rst(u_rst), .core_fb(1'b1),
	.s_address(u_a), .s_burstcount(u_bc), .s_waitrequest(u_wait), .s_readdata(u_rdata), .s_readdatavalid(u_rdv),
	.s_read(u_rd), .s_write(1'b0),
	.a_waitrequest(1'b0), .a_readdata(u_ardata), .a_readdatavalid(u_ardv), .a_read(u_ard), .a_write(u_awr),
	.b_ok(u_bok), .b_waitrequest(1'b0), .b_readdata(u_brdata), .b_readdatavalid(u_brdv), .b_read(u_brd)
);
reg [27:0] uq_a [0:1][0:7]; reg [7:0] uq_n [0:1][0:7]; integer uq_w [0:1], uq_r [0:1], uq_i [0:1];
initial begin uq_w[0] = 0; uq_r[0] = 0; uq_i[0] = 0; uq_w[1] = 0; uq_r[1] = 0; uq_i[1] = 0; end
always @(posedge clk_axi) begin
	u_ardv <= 0; u_brdv <= 0;
	if (u_ard) begin uq_a[0][uq_w[0] & 7] <= u_a; uq_n[0][uq_w[0] & 7] <= u_bc; uq_w[0] <= uq_w[0] + 1; end
	if (uq_r[0] != uq_w[0]) begin
		u_ardv <= 1; u_ardata <= apat(uq_a[0][uq_r[0] & 7] + uq_i[0]);
		if (uq_i[0] + 1 == uq_n[0][uq_r[0] & 7]) begin uq_i[0] <= 0; uq_r[0] <= uq_r[0] + 1; end else uq_i[0] <= uq_i[0] + 1;
	end
	if (!u_bok) begin uq_w[1] <= 0; uq_r[1] <= 0; uq_i[1] <= 0; end
	else begin
		if (u_brd) begin uq_a[1][uq_w[1] & 7] <= u_a; uq_n[1][uq_w[1] & 7] <= u_bc; uq_w[1] <= uq_w[1] + 1; end
		if (!u_hold && uq_r[1] != uq_w[1]) begin
			u_brdv <= 1; u_brdata <= bpat(uq_a[1][uq_r[1] & 7] + uq_i[1], u_gen);
			if (uq_i[1] + 1 == uq_n[1][uq_r[1] & 7]) begin uq_i[1] <= 0; uq_r[1] <= uq_r[1] + 1; end else uq_i[1] <= uq_i[1] + 1;
		end
	end
end
reg [127:0] u_got [0:255]; integer u_n = 0;
always @(posedge clk_axi) if (u_rdv && u_n < 256) begin u_got[u_n] <= u_rdata; u_n <= u_n + 1; end
task u_read(input [27:0] a, input [7:0] n);
	begin
		@(posedge clk_axi); #1 u_a = a; u_bc = n; u_rd = 1;
		@(posedge clk_axi); while (u_wait) @(posedge clk_axi);
		#1 u_rd = 0;
	end
endtask
task u_words(input integer upto);
	integer w;
	begin
		w = 0;
		while (u_n < upto && w < 4000) begin @(posedge clk_axi); w = w + 1; end
		if (u_n < upto) begin errors = errors + 1; $display("4 the scaler waits: %0d of %0d words, owed %0d", u_n, upto, route4.owed); end
	end
endtask
task route_unit;
	begin
		repeat (3) @(posedge clk_axi); #1 u_rst = 0; u_bok = 1;
		repeat (4) @(posedge clk_axi);
		for (k = 0; k < 4; k = k + 1) u_read(28'h100 + k * 16, 16);
		@(posedge clk_axi);
		if (route4.owed != 64 || !route4.side || u_n != 0) begin errors = errors + 1; $display("4 setup: owed %0d side %b words %0d", route4.owed, route4.side, u_n); end
		// B's reset: its 64 answers are lost; b_ok is back after 17 cycles, B answering what it is asked from now on
		#1 u_bok = 0; repeat (17) @(posedge clk_axi); #1 u_bok = 1; u_gen = 1; u_hold = 0;
		u_read(28'h200, 16);      // presented at once: held until nothing is owed, then A's (B not re-armed)
		u_words(80);
		for (k = 0; k < 64 && k < u_n; k = k + 1)
			if (u_got[k] !== 128'd0) begin errors = errors + 1; if (errors < 12) $display("4 owed word %0d: %h, expected 0", k, u_got[k]); end
		for (k = 64; k < 80 && k < u_n; k = k + 1)
			if (u_got[k] !== apat(28'h200 + k - 64)) begin errors = errors + 1; if (errors < 12) $display("4 held read word %0d: %h, expected A's", k - 64, u_got[k]); end
		repeat (8) @(posedge clk_axi);
		if (route4.owed != 0 || u_n != 80) begin errors = errors + 1; $display("4 after the drop: owed %0d, words %0d (80)", route4.owed, u_n); end
		// a fresh read, from a cycle with no read held: B's again, this episode's data
		u_read(28'h300, 16); u_words(96);
		for (k = 80; k < 96 && k < u_n; k = k + 1)
			if (u_got[k] !== bpat(28'h300 + k - 80, 1)) begin errors = errors + 1; if (errors < 12) $display("4 fresh B word %0d: %h", k - 80, u_got[k]); end
		repeat (8) @(posedge clk_axi);
		$display("4 router alone: words %0d, owed %0d, errors %0d", u_n, route4.owed, errors);
		if (route4.owed != 0 || u_n != 96) errors = errors + 1;
		if (errors == 0) $display("PASS"); else $display("FAIL");
		$finish;
	end
endtask

// ---- variant 5: the EMIF's port drops in the middle of a 128-word ram1 read
integer v_rdv = 0, v_rise = 0, v_rise_ok = 0, v_runs = 0, vi, n_brun = 0;
reg v_cnt = 0, v_drop = 0, rstb_d = 1, drn_seen = 0; reg [1:0] bs_d = 0; reg [63:0] v_e;
always @(posedge clk_c) if (v_cnt && c_rdv) begin
	for (vi = 0; vi < 8; vi = vi + 1) v_e[vi*8 +: 8] = model[((4096 + v_rdv) * 8 + vi) & 131071];
	if (c_rdata !== 64'd0 && c_rdata !== v_e) begin
		errors = errors + 1; if (errors < 12) $display("5 word %0d: %h, neither %h nor 0", v_rdv, c_rdata, v_e);
	end
	v_rdv = v_rdv + 1;
end
// B_DRAIN is 2, B_RUN 1: drn_seen once a drain after the drop saw drained; each rise of rst_b after the drop counts
always @(posedge clk_axi) begin
	rstb_d <= dut.rst_b; bs_d <= dut.bs;
	if (v_drop && dut.bs == 2'd2 && dut.b_drained) drn_seen <= 1;
	if (v_drop && dut.rst_b && !rstb_d) begin v_rise = v_rise + 1; if (drn_seen) v_rise_ok = v_rise_ok + 1; end
	if (v_drop && dut.bs == 2'd1 && bs_d != 2'd1) v_runs = v_runs + 1;
	if (dut.bs == 2'd1 && bs_d != 2'd1) n_brun = n_brun + 1;
end
task drop_case;
	begin
		core_wr(4096, 128);
		repeat (50) @(posedge clk_c);
		@(posedge clk_c); #1 c_a = 4096; c_bc = 128; c_rd = 1; v_cnt = 1;
		@(posedge clk_c); while (c_wait) @(posedge clk_c);
		#1 c_rd = 0;
		@(posedge clk_axi); while (!dut.emif_b.s0_axi4_rvalid) @(posedge clk_axi);
		#1 v_drop = 1; dut.emif_b.rdy_drop = 1;
		repeat (40) @(posedge clk_axi);
		#1 dut.emif_b.rdy_drop = 0;
		repeat (20000) @(posedge clk_axi);
		$display("5 port drop: ram1 words %0d, resets %0d (after drained %0d), stuck %b, fail %b ready %b, B runs %0d, viol %0d, errors %0d",
		         v_rdv, v_rise, v_rise_ok, dut.stuck_lwx, fail, ready, v_runs, dut.emif_b.viol, errors);
		if (v_rdv != 128 || v_rise != 1 || v_rise_ok != 1 || dut.stuck_lwx || !fail || ready || v_runs != 0 ||
		    dut.emif_b.viol != 0) errors = errors + 1;
		if (errors == 0) $display("PASS"); else $display("FAIL");
		$finish;
	end
endtask

// ---- variant 6: the PLL's lock
task lock_case;
	integer r0;
	begin
		r0 = n_brun;
		rst_br = 1; rst_ddr = 1; rst_c = 1; #5000; rst_br = 0;
		@(posedge clk_axi); #1 rst_ddr = 0; @(posedge clk_c); #1 rst_c = 0;
		t0 = $time; while (!ready && $time - t0 < 400000) @(posedge clk_br);
		$display("6 warm reboot: ready %b fail %b, B runs +%0d", ready, fail, n_brun - r0);
		if (!ready || fail || n_brun != r0 + 1) errors = errors + 1;
		#1 locked = 0; axi_stop = 1;
		repeat (4) @(posedge clk_br);
		$display("6 unlocked: ready %b core_open %b fail %b", ready, core_open, fail);
		if (ready || core_open || !fail) errors = errors + 1;
		repeat (200) @(posedge clk_br);
		if (ready || core_open || !fail) begin errors = errors + 1; $display("  ready %b core_open %b fail %b later", ready, core_open, fail); end
		#1 axi_stop = 0; repeat (100) @(posedge clk_axi); #1 locked = 1;
		r0 = n_brun;
		repeat (3 * CAL + 2000) @(posedge clk_axi);
		$display("6 relocked: port %b, ready %b fail %b, B runs +%0d, viol %0d, errors %0d", dut.emif_b.s0_axi4_reset_n,
		         ready, fail, n_brun - r0, dut.emif_b.viol, errors);
		if (dut.emif_b.s0_axi4_reset_n !== 1'b1 || ready || !fail || n_brun != r0 || dut.emif_b.viol != 0) errors = errors + 1;
		if (errors == 0) $display("PASS"); else $display("FAIL");
		$finish;
	end
endtask

// ---- variant 7: the status poll's response and its timeout
task lite_case;
	integer c0;
	begin
		while (dut.emif_b.s0_axi4_reset_n !== 1'b1) @(posedge clk_br);
		repeat (2000) @(posedge clk_br);
		$display("7 SLVERR: calibrated %b, fail %b, ready %b", dut.cal_lwx, fail, ready);
		if (dut.cal_lwx || fail || ready) errors = errors + 1;
		for (k = 3; k >= 2; k = k - 1) begin
			#1 dut.emif_b.lite_mode = k; c0 = 0;
			while (!fail && c0 < 70000) begin @(posedge clk_br); c0 = c0 + 1; end
			$display("7 lite_mode %0d: fail after %0d clk_br cycles", k, c0);
			if (!fail || c0 < 65536 || c0 > 65536 + 48) errors = errors + 1;
			if (k == 3) begin
				#1 ninit_done = 1; repeat (4) @(posedge clk_br); #1 ninit_done = 0; repeat (8) @(posedge clk_br);
				if (fail) begin errors = errors + 1; $display("  fail not cleared by a new configuration"); end
			end
		end
		if (errors == 0) $display("PASS"); else $display("FAIL");
		$finish;
	end
endtask

task axi_wr(input [29:0] a, input [7:0] len, input [2:0] size, input integer seed, input upd);
	reg [29:0] ba; integer b, j, lane;
	begin
		@(posedge clk_br); #1 awaddr = {h2f_hi, a}; awlen = len; awsize = size; awid = seed; awvalid = 1;
		@(posedge clk_br); while (!awready && !stop) @(posedge clk_br);
		#1 awvalid = 0;
		ba = a;
		for (b = 0; b <= len && !stop; b = b + 1) begin
			wd = {$random, $random, $random, $random}; ws = 0;
			for (j = 0; j < (1 << size) - (ba & ((1 << size) - 1)); j = j + 1) begin
				lane = (ba + j) & 15; ws[lane] = 1;
				if (upd) model[(ba + j) & 131071] = wd[lane*8 +: 8];
			end
			wlast = (b == len); wvalid = 1;
			@(posedge clk_br); while (!wready && !stop) @(posedge clk_br);
			#1 wvalid = 0;
			ba = ((ba >> size) << size) + (1 << size);
		end
		bready = 1; @(posedge clk_br); while (!bvalid && !stop) @(posedge clk_br);
		if (!stop && (bresp != 0 || bid != (seed & 15))) begin errors = errors + 1; $display("BAD B"); end
		#1 bready = 0; wvalid = 0;
	end
endtask
task axi_rd(input [29:0] a, input [7:0] len, input [2:0] size, input integer seed, input zeros);
	reg [29:0] ba; integer b, j, lane; reg [7:0] exp;
	begin
		@(posedge clk_br); #1 araddr = {h2f_hi, a}; arlen = len; arsize = size; arid = seed; arvalid = 1;
		@(posedge clk_br); while (!arready && !stop) @(posedge clk_br);
		#1 arvalid = 0; rready = 1;
		ba = a;
		for (b = 0; b <= len && !stop; b = b + 1) begin
			@(posedge clk_br); while (!rvalid && !stop) @(posedge clk_br);
			if (!stop) begin
				for (j = 0; j < (1 << size) - (ba & ((1 << size) - 1)); j = j + 1) begin
					lane = (ba + j) & 15; exp = zeros ? 8'd0 : model[(ba + j) & 131071];
					if (chk_on && rd[lane*8 +: 8] !== exp) begin
						errors = errors + 1;
						if (errors < 12) $display("H2F MISMATCH at %h: %h, expected %h (%0t)", ba + j, rd[lane*8 +: 8], exp, $time);
					end
				end
				if (rlast !== (b == len) || rid != (seed & 15) || rresp != 0) begin errors = errors + 1; $display("BAD R"); end
			end
			ba = ((ba >> size) << size) + (1 << size);
		end
		#1 rready = 0;
	end
endtask
// the core: bursts of n 8-byte words
task core_wr(input [28:0] wa, input integer cnt);
	integer b, j;
	begin
		for (b = 0; b < cnt && !stop; b = b + 1) begin
			@(posedge clk_c); #1 c_a = wa; c_bc = cnt; c_wd = {$random, $random}; c_be = 8'hFF; c_wr = 1;
			for (j = 0; j < 8; j = j + 1) model[((wa + b) * 8 + j) & 131071] = c_wd[j*8 +: 8];
			@(posedge clk_c); while (c_wait && !stop) @(posedge clk_c);
			#1 c_wr = 0;
		end
	end
endtask
task core_rd(input [28:0] wa, input integer cnt);
	integer b, j;
	begin
		@(posedge clk_c); #1 c_a = wa; c_bc = cnt; c_rd = 1;
		@(posedge clk_c); while (c_wait && !stop) @(posedge clk_c);
		#1 c_rd = 0;
		for (b = 0; b < cnt && !stop; b = b + 1) begin
			@(posedge clk_c); while (!c_rdv && !stop) @(posedge clk_c);
			if (!stop && chk_on) for (j = 0; j < 8; j = j + 1) if (c_rdata[j*8 +: 8] !== model[((wa + b) * 8 + j) & 131071]) begin
				errors = errors + 1;
				if (errors < 12) $display("CORE MISMATCH at word %h byte %0d: %h (%0t)", wa + b, j, c_rdata[j*8 +: 8], $time);
			end
		end
	end
endtask
// the scaler: a read of cnt 16-byte words; from_b says where the words must come from
task scal_rd(input [27:0] wa, input integer cnt, input from_b, input chk);
	integer b, j; reg [127:0] e;
	begin
		@(posedge clk_axi); #1 s_a = wa; s_bc = cnt; s_rd = 1;
		@(posedge clk_axi); while (s_wait && !stop) @(posedge clk_axi);
		#1 s_rd = 0;
		for (b = 0; b < cnt && !stop; b = b + 1) begin
			@(posedge clk_axi); while (!s_rdv && !stop) @(posedge clk_axi);
			if (chk && chk_on && !stop) begin
				if (from_b) for (j = 0; j < 16; j = j + 1) e[j*8 +: 8] = model[((wa + b) * 16 + j) & 131071];
				else e = apat(wa + b);
				if (s_rdata !== e) begin
					errors = errors + 1;
					if (errors < 12) $display("SCALER MISMATCH at word %h (%s): %h, expected %h (%0t)", wa + b, from_b ? "B" : "A", s_rdata, e, $time);
				end
			end
		end
	end
endtask
task scal_wr(input [27:0] wa, input integer cnt);
	integer b;
	begin
		for (b = 0; b < cnt && !stop; b = b + 1) begin
			@(posedge clk_axi); #1 s_a = wa; s_bc = cnt; s_wr = 1;
			@(posedge clk_axi); while (s_wait && !stop) @(posedge clk_axi);
			#1 s_wr = 0;
		end
	end
endtask

task traffic(input integer rounds);
	begin
		fork
			begin : t_h2f
				integer q, sz, ad;
				for (q = 0; q < rounds && !stop; q = q + 1) begin
					sz = $urandom % 5; ad = $urandom % (32768 - 16 * 16);
					if ($urandom & 1) axi_wr(ad, $urandom % 8, sz, q, 1); else axi_rd(ad, $urandom % 8, sz, q, 0);
				end
			end
			begin : t_core
				integer q, ad, cn;
				for (q = 0; q < rounds && !stop; q = q + 1) begin
					cn = 1 + $urandom % 8; ad = 4096 + $urandom % (8192 - 8);
					if ($urandom & 1) core_wr(ad, cn); else core_rd(ad, cn);
				end
			end
			begin : t_scal
				integer q;
				for (q = 0; q < rounds / 2 && !stop; q = q + 1) begin
					// the core's framebuffer is the core's region, read as 16-byte words; the scratch is A's
					if ($urandom & 1) scal_rd(28'h1E0_0000 + ($urandom % 1024), 16, 0, 1);
					else begin scal_rd(2048 + ($urandom % (4096 - 16)), 16, core_fb & b_ok, 0); end
					if ($urandom & 1) scal_wr(28'h1E0_0000 + ($urandom % 1024), 4);
				end
			end
		join
	end
endtask

initial begin
	if ($value$plusargs("var=%d", var_ns)) $display("variant %0d", var_ns);
	sd = var_ns + 1; i = $urandom(sd); i = $random(sd);
	if (var_ns == 4) route_unit;
	if (var_ns == 7) begin #1 dut.emif_b.lite_mode = 1; end   // after the stub's own initialiser
	if (var_ns >= 8) begin #1 dut.emif_b.hw_cal = 1; if (var_ns == 10) dut.emif_b.port_need = 3; end
	for (i = 0; i < 131072; i = i + 1) model[i] = 0;
	for (i = 0; i < 4096; i = i + 1) dut.emif_b.mem[i] = 256'd0;
	#95 ninit_done = 0; #200 locked = (var_ns != 8 && var_ns != 9); #100 rst_br = 0;
	// 1: not calibrated: the bridge answers by itself, before the release and after it; then the scaler is
	// served by A whatever core_fb says
	axi_wr(30'h100, 0, 4, 1, 0);
	@(posedge clk_axi); #1 rst_ddr = 0; @(posedge clk_c); #1 rst_c = 0;
	axi_rd(30'h100, 0, 4, 2, 1);
	core_fb = 1; scal_rd(28'h300_0000, 16, 0, 1); scal_rd(28'h1E0_0010, 16, 0, 1);
	$display("1 not ready: errors %0d, nr events %0d, ready %b fail %b", errors, nr_n, ready, fail);
	if (nr_n != 2 || ready) begin errors = errors + 1; $display("  expected 2 events and ready 0"); end
	if (TMO < 20) begin
		// calibration never comes in this run: fail must rise, and nothing may hang
		while (!fail) @(posedge clk_br);
		repeat (200) @(posedge clk_br);
		axi_rd(30'h100, 0, 4, 2, 1); scal_rd(28'h300_0000, 16, 0, 1);
		$display("F never calibrated: fail %b ready %b t_cal %h, errors %0d", fail, ready, t_cal, errors);
		if (ready) errors = errors + 1;
		if (errors == 0) $display("PASS"); else $display("FAIL");
		$finish;
	end
	if (var_ns == 7) lite_case;
	if (var_ns == 8 || var_ns == 9) begin
		repeat (20000) @(posedge clk_br);
		$display("%0d unlocked: ready %b fail %b diag %h", var_ns, ready, fail, diag);
		if (ready || fail || diag[2:0] != 3'b100 || diag[11:10] != 0) begin errors = errors + 1; $display("  expected calibrated alone"); end
		if (var_ns == 9) locked = 1;
		else begin
			@(posedge clk_br); #1 pll_dead = 1; repeat (4) @(posedge clk_br);
			if (!fail || ready || diag[9:7] != 3'd6) begin errors = errors + 1; $display("  no fail with reason 6: diag %h", diag); end
			axi_rd(30'h100, 0, 4, 2, 1); scal_rd(28'h300_0000, 16, 0, 1);
			if (errors == 0) $display("PASS"); else $display("FAIL");
			$finish;
		end
	end
	// 2: ready follows the calibration
	while (!ready) @(posedge clk_br);
	$display("2 ready at %0t, t_cal %0d, core port open %b", $time, t_cal, core_open);
	if (diag[2:0] != 3'b111 || diag[9:7] != 0 || diag[11:10] != (var_ns == 10 ? 2 : 0)) begin
		errors = errors + 1; $display("  diag %h", diag);
	end
	if (var_ns == 5) drop_case;
	if (var_ns == 6) lock_case;
	// 3: each master alone, then each reads what another wrote
	core_wr(4096, 8); core_rd(4096, 8);
	axi_wr(30'h200, 3, 4, 3, 1); axi_rd(30'h200, 3, 4, 4, 0);
	// beyond the first GiB: zeros, the writes dropped, one event each, the memory unchanged
	n = nr_n;
	h2f_hi = 8'h01; axi_wr(30'h200, 1, 4, 11, 0); axi_rd(30'h200, 1, 4, 12, 1);
	h2f_hi = 8'h80; axi_wr(30'h200, 0, 4, 13, 0); axi_rd(30'h200, 0, 4, 14, 1);
	h2f_hi = 8'h00; axi_rd(30'h200, 3, 4, 15, 0);
	if (nr_n != n + 4) begin errors = errors + 1; $display("3 beyond 1 GiB: %0d events, expected 4", nr_n - n); end
	axi_rd(30'd32768, 3, 4, 5, 0);                      // the core's words through the bridge
	scal_rd(2048, 4, 1, 1);                             // and through the scaler (core_fb 1)
	core_fb = 0; repeat (8) @(posedge clk_axi); scal_rd(2048, 4, 0, 1);    // Main's surface: A
	core_fb = 1; repeat (8) @(posedge clk_axi);
	scal_rd(28'h1E0_0000, 16, 0, 1);                    // the scratch stays on A
	$display("3 single paths: errors %0d, nr events %0d", errors, nr_n);
	// 4: all together
	t0 = $time; traffic(1500);
	$display("4 mixed traffic: errors %0d, viol %0d, rerr %b, a_writes %0d", errors, dut.emif_b.viol, rerr, a_writes);
	// 5: a warm reboot in the middle of traffic: the shell's resets rise together, the EMIF keeps running
	fork
		traffic(100000);
		begin
			#(300000 + var_ns * 7919 + ($urandom % 5000));
			stop = 1; rst_br = 1; rst_ddr = 1; rst_c = 1;
		end
	join
	$display("5 reset at %0t: bs %0d", $time, dut.bs);
	#20000;
	if (dut.rst_b !== 1'b1) begin errors = errors + 1; $display("  the master is not in reset after the drain (bs %0d)", dut.bs); end
	#1 awvalid = 0; wvalid = 0; arvalid = 0; rready = 0; bready = 0; c_rd = 0; c_wr = 0; s_rd = 0; s_wr = 0;
	stop = 0; rst_br = 0;
	// released later: until then the bridge answers by itself
	n = nr_n; axi_rd(30'h200, 0, 4, 6, 1);
	if (nr_n != n + 1) begin errors = errors + 1; $display("  no event for the access before the release"); end
	@(posedge clk_axi); #1 rst_ddr = 0; @(posedge clk_c); #1 rst_c = 0;
	while (!ready) @(posedge clk_br);
	// forty more reboots at short random distances, the content unchecked (a reset cuts writes the model has)
	chk_on = 0;
	for (k = 0; k < 40; k = k + 1) begin
		fork
			traffic(100000);
			begin #(20000 + ($urandom % 60000)); stop = 1; rst_br = 1; rst_ddr = 1; rst_c = 1; end
		join
		#(3000 + ($urandom % 20000));
		#1 awvalid = 0; wvalid = 0; arvalid = 0; rready = 0; bready = 0; c_rd = 0; c_wr = 0; s_rd = 0; s_wr = 0;
		stop = 0; rst_br = 0;
		@(posedge clk_axi); #1 rst_ddr = 0; @(posedge clk_c); #1 rst_c = 0;
		while (!ready) @(posedge clk_br);
	end
	chk_on = 1;
	$display("5 forty reboots: viol %0d, rerr %b, fail %b, w_open %b", dut.emif_b.viol, rerr, fail, dut.emif_b.w_open);
	// fresh writes over both regions, then the full traffic again, checked
	for (i = 0; i < 32768 / 256; i = i + 1) axi_wr(i * 256, 15, 4, i, 1);
	for (i = 0; i < 8192 / 8; i = i + 1) core_wr(4096 + i * 8, 8);
	traffic(800);
	$display("5 after the reboot: errors %0d, viol %0d, rerr %b, fail %b", errors, dut.emif_b.viol, rerr, fail);
	// 5b: the memory port stops answering: the watchdog answers in its place, once, and then at once
	force bridge.ram_waitrequest = 1'b1;
	n = nr_n; t0 = $time; axi_rd(30'h300, 1, 4, 8, 1); k = $time - t0; t0 = $time; axi_wr(30'h300, 0, 4, 9, 0); axi_rd(30'h300, 0, 4, 10, 1);
	$display("5b watchdog: dead %b, events +%0d, first %0d ns, then %0d ns, errors %0d", dead, nr_n - n, k, $time - t0, errors);
	if (!dead || nr_n != n + 3) errors = errors + 1;
	release bridge.ram_waitrequest;
	// a second warm reboot, from idle this time, clears it
	stop = 1; rst_br = 1; rst_ddr = 1; rst_c = 1; #5000; stop = 0; rst_br = 0;
	@(posedge clk_axi); #1 rst_ddr = 0; @(posedge clk_c); #1 rst_c = 0;
	while (!ready) @(posedge clk_br);
	if (dead) errors = errors + 1;
	traffic(300);
	$display("5c after the second reboot: errors %0d, viol %0d, rerr %b", errors, dut.emif_b.viol, rerr);
	// 6: the EMIF reports a failure: fail, and nothing hangs
	dut.emif_b.fail_inject = 1;
	while (!fail) @(posedge clk_br);
	repeat (5000) @(posedge clk_br);
	n = nr_n; axi_rd(30'h200, 0, 4, 7, 1);
	scal_rd(2048, 4, 0, 1); scal_rd(28'h1E0_0000, 16, 0, 1);
	$display("6 failure: fail %b ready %b, nr events +%0d, bs %0d, dead %b, errors %0d", fail, ready, nr_n - n, dut.bs, dead, errors);
	if (ready || nr_n != n + 1) errors = errors + 1;
	if (dut.emif_b.viol != 0 || rerr) errors = errors + 1;
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
always #2000000 $fflush;
initial begin #400000000 $display("TIMEOUT st %0d bs %0d", bridge.st, dut.bs); $finish; end
endmodule
