// SPDX-License-Identifier: GPL-3.0-or-later
// de25_vadj alone at the DE10's frame scale (16.7 ms, clk 50 MHz), V16 following X at once: the lock bit, the held
// rate, and the stop (X nominal at once). pclk_tb runs it through the chip at a 5x shorter frame. About 45 minutes.
`timescale 1ns/1ps
module vadj_tb;
localparam real PPM_IN = -300.0;     // the core's i_clk period against nominal: its frame is 300 ppm short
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
initial begin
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
	if (fails == 0) $display("PASS vadj_tb: %0d checks", checks);
	else $display("FAIL vadj_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
