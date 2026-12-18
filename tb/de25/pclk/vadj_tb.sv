// SPDX-License-Identifier: GPL-3.0-or-later
// de25_vadj alone at the DE10's frame scale (16.7 ms, clk 50 MHz), V16 following X at once: the lock bit, the held
// rate, and the stop (X nominal at once). pclk_tb runs it through the chip at a 5x shorter frame. About 45 minutes.
// SC_SLOW: the core's frame 5000 ppm long, past the window's slow edge: X clamps at X_HI = INTG 6412, RES 32766.
// Every scenario: a goal outside the trim window (what de25_i2c_host's gl_ok refuses) fails. Both written, not yet run.
`timescale 1ns/1ps
`include "de25_si5332.vh"
module vadj_tb;
`ifdef SC_SLOW
localparam real PPM_IN = 5000.0;     // the core's frame 5000 ppm long: the loop wants V16 slower than the window allows
`else
localparam real PPM_IN = -300.0;     // the core's i_clk period against nominal: its frame is 300 ppm short
`endif
localparam real TO_NS  = 16_700_000.0;
localparam real X_NOM  = 209708800.0;
reg clk = 0, i_clk = 0, ena = 1;
always #10 clk = ~clk;
always #(250.0 * (1.0 + PPM_IN * 1e-6)) i_clk = ~i_clk;
reg [15:0] lltune = 0;
integer ix = 0, iy = 0, nf = 0;
always @(posedge i_clk) begin
	ix <= ix == 99 ? 0 : ix + 1;
	if (ix == 99) iy <= iy == 333 ? 0 : iy + 1;
	lltune[0] <= iy >= 4 && iy < 314; lltune[1] <= ix >= 10 && ix < 90; lltune[5] <= 1'b1;
end
wire [31:0] st, os, ud, of, x; wire [14:0] gi, gr; wire lk;
realtime t_o = 1_100_000.0;
initial forever begin
	#(t_o - $realtime) lltune[4] = 1;
	#(TO_NS * 0.88) lltune[4] = 0;
	t_o = t_o + TO_NS * x / X_NOM; nf = nf + 1;
end
de25_vadj dut(.clk(clk), .rst(1'b0), .ena(ena), .i_clk(i_clk), .lltune(lltune), .locked(lk), .goal_i(gi), .goal_r(gr),
              .w_stat(st), .w_osize(os), .w_udiff(ud), .w_offset(of), .w_x(x));

integer fails = 0, checks = 0, took = -1, held = 0;
real per;
task check(input cond, input string what);
begin
	checks = checks + 1;
	if (!cond) begin fails = fails + 1; $display("  FAIL %0s (at %0t)", what, $time); end
end
endtask
// the goal as presented, every clk: INTG in IMIN..IMAX and RES < DEN, or de25_i2c_host refuses it (gl_ok)
integer n_bad = 0;
always @(posedge clk)
	if (gi < `DE25_SI_IMIN || gi > `DE25_SI_IMAX || gr >= `DE25_SI_DEN) begin
		if (n_bad == 0) $display("  FAIL goal %0d/%0d outside the trim window (X %0d, at %0t)", gi, gr, x, $time);
		n_bad = n_bad + 1;
	end
initial begin
`ifdef SC_SLOW
	while (x != dut.X_HI && nf < 200) @(posedge dut.pulse);
	$display("  loop: X %0d after %0d frames, goal %0d/%0d, VADJ_STAT 0x%h", x, nf, gi, gr, st);
	check(x == 32'd210134770 && x == dut.X_HI, $sformatf("the search reaches the slow clamp: X %0d", x));
	repeat (8) @(posedge dut.pulse);
	check(x == 32'd210134770 && st[28] && gi == 15'd6412 && gr == 15'd32766,
	      $sformatf("held at the clamp, saturated, goal 6412/32766: X %0d, goal %0d/%0d, VADJ_STAT 0x%h", x, gi, gr, st));
	check(n_bad == 0, $sformatf("no goal outside the window (%0d cycles)", n_bad));
`else
	while (took < 0 && nf < 1500) begin
		@(posedge dut.pulse);
		if (lk) took = nf;
	end
	per = (X_NOM / x - 1.0) * 1e6;
	$display("  loop: %0s after %0d frames, VADJ_STAT 0x%h, X %0d (%0.2f ppm), offset %0d of %0d", took >= 0 ? "locked"
	         : "NOT locked", nf, st, x, per, $signed(of), $signed(os));
	check(took >= 0, "the loop locks (the DE10's rule: tune_freq and tune_phase >= 18)");
	repeat (40) begin @(posedge dut.pulse); if (lk) held = held + 1; end
	per = (X_NOM / x - 1.0) * 1e6;
	// the DE10's rule sits at 1/2^18: the bit comes and goes while the rate search still closes its last ppm
	check(held >= 1 && per > -PPM_IN - 10.0 && per < -PPM_IN + 10.0,
	      $sformatf("locked again in %0d of 40 frames, at %0.2f ppm (the core is %0.1f)", held, per, -PPM_IN));
	@(posedge clk) ena = 0;
	@(posedge clk); @(posedge clk);
	check(x == 32'd209708800 && !lk && gi == 15'd6400 && gr == 15'd0, "stopped: X nominal (6400/0) at once, not locked");
	check(n_bad == 0, $sformatf("no goal outside the window (%0d cycles)", n_bad));
`endif
	if (fails == 0) $display("PASS vadj_tb: %0d checks", checks);
	else $display("FAIL vadj_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
