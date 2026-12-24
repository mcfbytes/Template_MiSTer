// SPDX-License-Identifier: GPL-3.0-or-later
// de25_pll_seq against iopll_avl_model: mode changes with C1's phase from M/N, the same-setting no-op, every range
// refusal (no write, the PLL keeps its lock), a request during a run, a lock timeout and a read-back fault.
`timescale 1ns/1ps
module pll_seq_tb;
reg clk = 0, rst = 1;
always #10 clk = ~clk;
reg        req = 0, no_lock = 0, rd_fault = 0;
reg [17:0] rm = 0, rn = 0, rc = 0;
wire       busy, done;
wire [31:0] w_stat, w_cnt, w_req, w_app, w_phase, w_r40, w_r44, w_r5c, w_r60;
wire [8:0] aa; wire ar, aw; wire [7:0] awd, ard; wire lk;
reg  hold = 0;
wire own;
de25_pll_seq #(.LOCK_WAIT(500), .LOCK_TMO(100_000), .INIT_DELAY(1000), .RETRY_PAUSE(1000)) dut
(
	.clk(clk), .rst(rst), .req(req), .req_m(rm), .req_n(rn), .req_c(rc), .hold(hold), .own(own), .busy(busy), .done(done),
	.w_stat(w_stat), .w_cnt(w_cnt), .w_req(w_req), .w_app(w_app), .w_phase(w_phase), .w_r40(w_r40), .w_r44(w_r44),
	.w_r5c(w_r5c), .w_r60(w_r60), .core_avl_address(aa), .core_avl_read(ar), .core_avl_write(aw),
	.core_avl_writedata(awd), .core_avl_readdata(ard), .pll_locked(lk)
);
iopll_avl_model pll(.clk(clk), .address(aa), .read(ar), .write(aw), .writedata(awd), .readdata(ard), .locked(lk),
                    .no_lock(no_lock), .rd_fault(rd_fault));

integer fails = 0, checks = 0;
task check(input cond, input string what);
begin
	checks = checks + 1;
	if (!cond) begin fails = fails + 1; $display("  FAIL %0s (at %0t)", what, $time); end
end
endtask
// a Cyclone V counter word for a total t: high = ceil(t/2), low = floor(t/2), odd = t odd
function automatic [17:0] cy(input integer t);
	cy = (t == 1) ? 18'h10000 : {t[0], 1'b0, 8'((t + 1) / 2), 8'(t / 2)};
endfunction
task request(input integer m, input integer n, input integer c);
begin
	@(negedge clk); rm = cy(m); rn = cy(n); rc = cy(c); req = 1; @(negedge clk); req = 0;
end
endtask
task idle;
	integer t;
begin
	t = 0; @(negedge clk);
	while (busy && t < 2_000_000) begin @(negedge clk); t = t + 1; end
	check(!busy, "the sequencer went idle");
end
endtask
// one request that must land: M/N/C in the PLL, C1's phase within one VCO/8 step above TX_PS, locked
task good(input integer m, input integer n, input integer c);
	integer w0;
	real step_ps;
begin
	w0 = pll.writes; request(m, n, c); idle; #(30000);
	step_ps = 1.0e6 / pll.vco_mhz() / 8.0;
	check(w_stat[31:29] == 1 && pll.mt(pll.r[16]) == m && pll.nt(pll.r[16]) == n && pll.ct(pll.r[23]) == c &&
	      pll.ct(pll.r[24]) == c && lk && w_app[31] && w_app[8:0] == m && w_app[26:18] == n && w_app[17:9] == c &&
	      pll.tx_ps() >= 5555.0 && pll.tx_ps() < 5555.0 + step_ps && pll.writes > w0,
	      $sformatf("M %0d N %0d C %0d: %0.4f MHz, C1 at %0.1f ps (step %0.1f), STAT 0x%h, APP 0x%h", m, n, c,
	                pll.fout_mhz(), pll.tx_ps(), step_ps, w_stat, w_app));
	$display("  M %0d N %0d C %0d: %0.4f MHz, VCO %0.0f, C1 at %0.1f ps, steps %0d", m, n, c, pll.fout_mhz(),
	         pll.vco_mhz(), pll.tx_ps(), w_phase[27:16]);
end
endtask
// one request that must be refused for `why` (the STAT reason bits), with no write and the lock kept
task refused(input integer m, input integer n, input integer c, input [9:0] why, input string what);
	integer w0;
	reg [31:0] app0;
begin
	w0 = pll.writes; app0 = w_app; request(m, n, c); idle;
	check(w_stat[31:29] == 2 && w_stat[21:12] == why && pll.writes == w0 && lk && w_app == app0,
	      $sformatf("%0s (M %0d N %0d C %0d) refused: STAT 0x%h, %0d writes", what, m, n, c, w_stat, pll.writes - w0));
end
endtask

// the refusal reasons of de25_pll_seq's STAT [21:12], from the limits as documented
function automatic [9:0] why(input integer m, input integer n, input integer c);
	why = 0;
	if (m < 4 || m > 320) why[0] = 1;
	if (n < 1 || n * 10 > 50) why[1] = 1;
	if (c < 1 || c > 510) why[2] = 1;
	if (50 * m < 600 * n) why[3] = 1;
	if (50 * m > 3200 * n) why[4] = 1;
	if (50000 * m > 148500 * n * c) why[5] = 1;
	if (c == 0) why[8] = 1;
endfunction

integer w0, k;
initial begin
	repeat (10) @(posedge clk); rst = 0;
	idle;
	check(w_r5c == 32'h0500080A && w_r60 == 32'h0520880A && w_stat[2] && w_stat[1] && !w_stat[0],
	      $sformatf("shadow copy read: C0 0x%h C1 0x%h", w_r5c, w_r60));
	// mode changes across the range: C1 lands 5555 ps after C0, rounded up to the VCO's step
	good(297, 5, 40);    // 74.25 MHz
	good(216, 4, 100);   // 27
	good(208, 4, 40);    // 65
	good(192, 4, 32);    // 75
	good(54, 1, 25);     // 108, VCO 2700
	good(12, 1, 24);     // 25, VCO 600 (the lowest)
	good(64, 1, 32);     // 100, VCO 3200 (the highest)
	good(320, 5, 510);   // 6.27, M and C at their limits, N 5
	good(297, 5, 20);    // 148.5, as compiled: C1 back at preset 17, mux 4
	check(pll.r[24] == 32'h0520880A, $sformatf("C1 at 148.5 MHz = the compiled 0x0520880A: 0x%h", pll.r[24]));
	// the same setting again: no write
	w0 = pll.writes; request(297, 5, 20); idle;
	check(w_stat[31:29] == 3 && pll.writes == w0, $sformatf("same setting: no write, STAT 0x%h", w_stat));
	// refusals
	refused(321, 5, 20, why(321, 5, 20), "M 321");
	refused(3, 1, 1, why(3, 1, 1), "M 3");
	refused(60, 6, 10, why(60, 6, 10), "N 6");
	refused(10, 1, 5, why(10, 1, 5), "VCO 500");
	refused(65, 1, 30, why(65, 1, 30), "VCO 3250");
	refused(297, 5, 10, why(297, 5, 10), "297 MHz");
	refused(12, 1, 1, why(12, 1, 1), "600 MHz");
	refused(297, 5, 0, why(297, 5, 0), "C 0");
	check(w_cnt[15:8] >= 8, $sformatf("refusals counted: CNT 0x%h", w_cnt));
	// a request during a run: the last one wins
	request(297, 5, 40); repeat (100) @(negedge clk); request(216, 4, 100); idle; #(30000);
	check(w_stat[31:29] == 1 && w_app[8:0] == 216 && pll.ct(pll.r[23]) == 100, $sformatf("last request wins: APP 0x%h", w_app));
	// a PLL that does not lock: timeout, nothing counted as applied; the next request recovers
	no_lock = 1; request(208, 4, 40); idle;
	check(w_stat[31:29] == 4 && w_stat[4] && !w_app[31], $sformatf("lock timeout: STAT 0x%h APP 0x%h", w_stat, w_app));
	no_lock = 0; good(297, 5, 20);
	// a read-back that never matches: MAX_TRIES runs, then verify-fail
	rd_fault = 1; request(297, 5, 40); idle;
	check(w_stat[31:29] == 5 && w_stat[5] && w_cnt[31:24] == 7, $sformatf("read-back fault: STAT 0x%h CNT 0x%h", w_stat, w_cnt));
	rd_fault = 0; good(297, 5, 20);
	// held (de25_pll_guard): the request waits, no access; one under way when hold rises ends first
	hold = 1; w0 = pll.writes + pll.reads; request(297, 5, 40); repeat (3000) @(negedge clk);
	check(busy && !own && pll.writes + pll.reads == w0, "held: the request waits, the port untouched");
	hold = 0; repeat (100) @(negedge clk); hold = 1; repeat (4) @(negedge clk);
	check(own, "hold during a run: own stays up"); idle; repeat (4) @(negedge clk);
	check(w_stat[31:29] == 1 && !own && w_app[8:0] == 297, $sformatf("the held request applied: STAT 0x%h", w_stat));
	hold = 0; good(297, 5, 20);
	if (fails == 0) $display("PASS pll_seq_tb: %0d checks", checks);
	else $display("FAIL pll_seq_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
