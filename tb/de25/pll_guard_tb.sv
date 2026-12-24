// SPDX-License-Identifier: GPL-3.0-or-later
// de25_pll_guard against pll_guard_model, with a DDR master's side (reset from the masked lock, ran) and a stand-in
// for de25_pll_seq's port (hold, own). One case a run, +c=N; tb/de25/pll_guard.sh lists them.
`timescale 1ns/1ps
module pll_guard_tb;
localparam integer LG = 12, CG = 14;               // 82 us to the first try, 328 us a wait
reg  clk = 0, nd = 1;
always #10 clk = ~clk;
wire rst;
de25_rst_sync r0(.clk(clk), .src(nd), .q(rst));
wire ck, lock, hold, recal, dead, prst, lock_s, lost, arv, awv;
wire [1:0] tries;
wire [4:0] tl;
wire [8:0] aa;
wire [7:0] wd, rd;
reg  own = 0, rel = 0, run = 0;
pll_guard_model m(.refclk(clk), .rst(rst | prst), .outclk_0(ck), .locked(lock), .clk(clk), .address(aa), .read(arv),
	.write(awv), .writedata(wd), .readdata(rd));
wire rst_d, rst_i;
de25_rst_sync r1(.clk(ck), .src(nd | ~rel | ~(lock & ~recal)), .q(rst_d));
de25_rst_sync r2(.clk(ck), .src(nd), .q(rst_i));
reg  ran;
always @(posedge ck or posedge rst_i) if (rst_i) ran <= 0; else if (~rst_d & run) ran <= 1;
de25_pll_guard #(.LOCK_LG(LG), .CAL_LG(CG), .LOOK(50)
`ifdef NO_RECAL
	, .RECAL(0)
`endif
	) dut(.clk(clk), .rst(rst), .locked(lock), .ran(ran), .hold_lwx(hold), .own(own), .recal(recal), .dead(dead),
	.pll_rst(prst), .lock_s(lock_s), .lost(lost), .tries(tries), .t_lock(tl), .core_avl_address(aa), .core_avl_read(arv),
	.core_avl_write(awv), .core_avl_writedata(wd), .core_avl_readdata(rd));

integer c = 0, bad = 0, acc = 0, i;
reg t_port = 0;
always @(posedge clk) if (arv | awv) begin
	acc = acc + 1;
	if (!hold || !recal || own) begin bad = bad + 1; $display("FAIL an access with hold %b recal %b own %b", hold, recal, own); end
end
always @(posedge ck) if (!rst_d && (recal || !lock)) begin   // the reset cell asserts at once: never out of reset here
	#0.1 if (!rst_d) begin bad = bad + 1; $display("FAIL the master out of reset, recal %b lock %b", recal, lock); end
end
task want(input [8*40-1:0] s, input integer got, input integer exp);
	if (got !== exp) begin bad = bad + 1; $display("FAIL %0s: %0d, expected %0d", s, got, exp); end
endtask
task fin(input integer lk, input integer t, input integer dd, input integer ls);
	begin
		want("lock", lock & ~recal, lk); want("tries", tries, t); want("dead", dead, dd); want("lost", lost, ls);
		want("hold at the end", hold, 0); want("the model's protocol", m.bad, 0);
		if (!dd) begin
			want("recal at the end", recal, 0);
			for (i = 0; i < 128; i = i + 1) if (i != 4 && i != 7'h16) want("a register left as compiled", m.r[i], m.m0[i]);
		end
	end
endtask
initial begin
	if (!$value$plusargs("c=%d", c)) c = 0;
	case (c)
		0, 7, 11: ;                                    // locks by itself (7 and 11: then loses it)
		1: m.self_ns = 60000.0;                        // late, before the first try
		2, 8: m.self_ns = -1.0;                        // the first recalibration helps
		13: begin m.self_ns = -1.0; m.dip_ns = 20000.0; end    // and its lock leaves when the request is cleared
		14: begin m.self_ns = -1.0; m.late = 1; end    // and its lock comes only then
		3: begin m.self_ns = -1.0; m.good_try = 3; end
		4, 9, 12: begin m.self_ns = -1.0; m.good_try = 0; end
		5: begin m.self_ns = -1.0; m.port_ns = 200000.0; end   // the port answers late
		6: begin m.self_ns = -1.0; m.port_ns = -1.0; m.pin_try = 2; end   // never: the rst pin, second pulse
		10: begin m.self_ns = -1.0; m.port_ns = -1.0; end
	endcase
	#205 nd = 0;
	rel = (c != 8); run = (c != 11);
	if (c == 2) begin own = 1; #150000 want("accesses while de25_pll_seq has the port", acc, 0); own = 0; end
	case (c)
		0: begin #400000 fin(1, 0, 0, 0); want("accesses", acc, 0); want("t_lock", tl, 0); want("ran", ran, 1); end
		1: begin #400000 fin(1, 0, 0, 0); want("accesses", acc, 0); want("ran", ran, 1); end
		2: begin #400000 fin(1, 1, 0, 0); want("requests", m.n_req, 1); want("ran", ran, 1); end
		13, 14: begin #1000000 fin(1, 1, 0, 0); want("requests", m.n_req, 1); want("ran", ran, 1); end
		3: begin #3000000 fin(1, 3, 0, 0); want("requests", m.n_req, 3); end
		4: begin #3000000 fin(0, 3, 1, 0); want("requests", m.n_req, 3); want("ran", ran, 0); want("t_lock", tl, 31);
			m.cal = 1; m.lk = 1; #100000 want("a lock after dead reaches nobody", ran, 0); end
		5: begin #1000000 fin(1, 1, 0, 0); end
		6: begin #3000000 fin(1, 2, 0, 0); want("rst pulses", m.n_pin, 3); want("writes", m.writes, 0); end
		// lost after the master ran: recorded, never recalibrated; the lock's return is used
		7: begin #20000 m.drop = 1; #3000000 want("accesses", acc, 0); fin(0, 0, 0, 1); m.drop = 0; #5000 fin(1, 0, 0, 1); end
		8: begin #1000000 fin(1, 1, 0, 0); want("ran before the release", ran, 0); rel = 1; #2000 want("ran", ran, 1); end
		12: begin #3000000 want("lock", lock, 0); want("tries", tries, 0); want("accesses", acc, 0); want("recal", recal, 0); want("dead", dead, 0); end
		9: begin #400000 want("t_lock not yet", tl, 31); #20000000 fin(0, 3, 1, 0); end
		10: begin #4000000 fin(0, 3, 1, 0); want("rst pulses", m.n_pin, 4); end
		// lost before the master ran (RUN 0): recalibrated as at the start
		11: begin #20000 want("ran", ran, 0); m.self_ns = -1.0; m.lk = 0; #400000 fin(1, 1, 0, 1); want("requests", m.n_req, 1); end
	endcase
	$display("%s pll_guard_tb case %0d: tries %0d, t_lock %0d, %0d writes, %0d reads", bad ? "FAIL" : "PASS", c, tries, tl,
	         m.writes, m.reads);
	$finish;
end
endmodule
