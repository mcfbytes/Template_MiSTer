// SPDX-License-Identifier: GPL-3.0-or-later
// de25_rates with its sequencer and the shell's grant, against rates_models.sv: every change measured in hertz, edges
// and phase, no runt, the selected PLL never written, the select moved only in a standstill. One case a run, +c=N;
// tb/de25/rates.sh lists the cases and the builds: V a parking clock, W two rates without a port, D and E reset and bench.
`timescale 1ns/1ps
module rates_tb;
`include "rates_table.vh"
localparam integer NO = RATES_NOUT, RB = 32 * (3 + RATES_NOUT);
`ifdef W
localparam integer NR = 1, TM = 0, RC = 0;
localparam [RB-1:0] TB = RATES_TABLE[RB-1:0];
`else
localparam integer NR = RATES_ROWS, TM = RATES_TIMED, RC = 1;
localparam [NR*RB-1:0] TB = RATES_TABLE;
`endif
localparam [RB-1:0] TROW = TB[TM*RB +: RB];
`ifdef V
localparam integer PO = 1;
`else
localparam integer PO = 0;
`endif
`ifdef E
localparam integer LD = 2, BN = 1;
`elsif D
localparam integer LD = 1, BN = 1;
`else
localparam integer LD = 0, BN = 0;
`endif
localparam [3:0] HOME = 4'hF, NONE = 4'hE;

reg clk = 1'b0;
always #10 clk = ~clk;
integer c = 0, bad = 0, i, j, mi, mj, seed = 1;
task err(input string s); begin
	bad = bad + 1; $display("FAIL %0s at %0t", s, $time);
	if (bad == 200) begin $display("FAILED rates_tb c=%0d: stopped at 200 errors", c); $finish; end
end endtask
task want_i(input string s, input integer got, input integer exp);
	if (got !== exp) err($sformatf("%0s: %0d, expected %0d", s, got, exp));
endtask

// ---- the two PLLs
reg  [3:0]    want = PO ? TM : HOME;
wire [NO-1:0] ah, aa, o;
wire          h_lk, a_lk, hold, locked, busy, fail, req, gnt, arv, awv, sel;
wire [3:0]    now;
wire [27:0]   now_hz;
wire [223:0]  stat;
wire [31:0]   ctl, page;
wire [8:0]    adr;
wire [7:0]    wd, rd, rd_h;
`ifdef V
assign ah = clk;
assign h_lk = 1'b1;
`else
// home: pll_up's 18.152866 MHz, M 139, N 1, C 22 88 22 at 6000 ps, 44
localparam [127:0] HC = {32'h0B000816, 32'h0588800B, 32'h1600082C, 32'h0580080B};
rate_pll_model #(.NOUT(NO), .REF(18.1528662), .C40(32'h08B00100), .CC(HC[32*NO-1:0]),
	.QUIET(1)) mh(.outclk(ah), .locked(h_lk), .clk(clk), .address(9'd0), .read(1'b0), .write(1'b0), .writedata(8'd0),
	.readdata(rd_h), .in_use(1'b1));
`endif
rate_pll_model #(.NOUT(NO), .C40(TROW[31:0]), .C44(TROW[63:32]), .CC(TROW[64 +: 32*NO])) ma(.outclk(aa), .locked(a_lk),
	.clk(clk), .address(adr), .read(arv), .write(awv), .writedata(wd), .readdata(rd), .in_use(sel));

// ---- a memory controller: parks when asked, between its accesses; it refreshes, and reports the longest gap
wire hold_m;
lw_sync hm(.clk(o[0]), .d(hold), .q(hold_m));
reg         parked_r = 1'b0;
reg  [11:0] left = 12'd0, ref_n = 12'd0;
real        slow = 0.0;                      // extra ns before it parks; below 0: never
realtime    t_hold = 0, t_ref = 0, gap = 0;
always @(posedge hold) t_hold = $realtime;
always @(posedge o[0]) begin
	ref_n <= ref_n + 1'd1;
	if (left != 0) left <= left - 1'd1;
	else if (hold_m) begin if (slow >= 0.0 && $realtime - t_hold >= slow) parked_r <= 1'b1; end
	else begin
		parked_r <= 1'b0; left <= 3 + ($urandom % 12);
		if (ref_n > 500) begin
			ref_n <= 0;
			if (t_ref > 0 && $realtime - t_ref > gap) gap = $realtime - t_ref;
			t_ref = $realtime;
		end
	end
end
`ifdef V
wire parked = 1'b1;                          // no memory on a video clock
`else
wire parked = parked_r;
`endif

// ---- the device
reg  [31:0] sctl = 0;
reg         swr = 0;
de25_rates #(.NOUT(NO), .ROWS(NR), .RW(RATES_RW), .TIMED(TM), .RECONF(RC), .PARK_ONLY(PO), .LOCK_DROP(LD), .BENCH(BN), .PH_OUT(PO ? 0 : 2),
	.STATS(1), .HOME_HZ(RATES_HOME_HZ), .TABLE(TB), .WAIT_LG(12), .AGAIN_LG(13), .INIT_CY(500), .LOOK(500), .LOCK_TMO(5000),
	.READ_TMO(5000), .PAUSE(500)) dut
(
	.clk(clk), .hclk(ah), .h_locked(h_lk), .aclk(aa), .a_locked(a_lk), .outclk(o), .want(want), .parked(parked),
	.hold(hold), .now(now), .now_hz(now_hz), .locked(locked), .busy(busy), .fail(fail), .req(req), .gnt(gnt), .stat(stat),
	.ctl(ctl), .core_avl_address(adr), .core_avl_read(arv), .core_avl_write(awv), .core_avl_writedata(wd),
	.core_avl_readdata(rd)
);
assign sel = dut.sel;

// ---- the shell: the grant with stand-ins for de25_pll_seq (hold, own) and de25_pll_guard (hold_lwx, own)
reg         traffic = 1'b0, g_want = 1'b0;
reg         pix_busy = 1'b0, pix_own = 1'b0, pix_go = 1'b0, g_hold = 1'b0, g_use = 1'b0;
integer     pix_n = 0, g_n = 0;
wire        pix_hold, own, g_hold_s, own_s;
reg  [9:0]  pword = 0;
de25_rate_shell #(.BENCH(BN)) shell
(
	.clk(clk), .rst(1'b0), .req(req), .gnt(gnt), .stat(stat), .ctl(ctl), .guard_hold(g_hold_s), .pix_own(pix_own),
	.pix_hold(pix_hold), .own(own), .rword(pword), .rdata(page), .wr(swr), .wword(10'd8), .wdata(sctl), .be(4'hF)
);
lw_sync gs(.clk(clk), .d(g_hold), .q(g_hold_s));
reg own_lwx = 1'b0;
always @(posedge clk) own_lwx <= own | pix_own;
lw_sync os(.clk(clk), .d(own_lwx), .q(own_s));
always @(posedge clk) begin
	pix_own <= pix_busy;                                      // as de25_pll_seq: a register behind its state
	if (pix_busy) begin pix_n <= pix_n - 1; if (pix_n == 0) pix_busy <= 1'b0; end
	else if ((pix_go || (traffic && $urandom % 3000 == 0)) && !pix_hold) begin
		pix_busy <= 1'b1; pix_n <= 50 + $urandom % 3000; pix_go <= 1'b0;
	end
	if (g_use) begin g_n <= g_n - 1; if (g_n == 0) begin g_use <= 1'b0; g_hold <= 1'b0; end end
	else if (g_hold) begin if (g_n < 32) g_n <= g_n + 1; else if (!own_s) begin g_use <= 1'b1; g_n <= 100 + $urandom % 2000; end end
	else if (g_want || (traffic && $urandom % 9000 == 0)) begin g_hold <= 1'b1; g_n <= 0; g_want <= 1'b0; end
	if (pix_busy + g_use + gnt > 1) err($sformatf("two reconfigurations at once: pix %b guard %b rates %b", pix_busy, g_use, gnt));
	if ((arv | awv) && !gnt) err("the port is used without the grant");
end

// ---- what must hold at all times
reg  sel_q = 1'b0;
integer ne [0:NO-1];
always @(sel) begin
	if ($realtime > 1 && (!hold || !parked)) err($sformatf("the select moved with hold %b parked %b", hold, parked));
	if ($realtime > 1 && (sel ? !ma.run : !h_lk)) err("a PLL without lock was selected");
	for (mi = 0; mi < NO; mi = mi + 1) ne[mi] = 0;
end
always @(now) if ($realtime > 1 && !hold) err("now changed without hold");
always @(dut.st) if (dut.st == 3'd6) for (mj = 0; mj < NO; mj = mj + 1) if (ne[mj] < 4) err("settled before an output ran");
always @(negedge hold) if (dut.st == 3'd4 || dut.st == 3'd5) err("hold fell during a move");
real HMIN [0:3];
initial begin
	HMIN[0] = PO ? 6.6 : 4.3; HMIN[1] = 17.3; HMIN[2] = 4.3; HMIN[3] = 8.6;
end
realtime te [0:3], tr [0:3];
genvar g;
generate for (g = 0; g < NO; g = g + 1) begin : g_mon
	initial begin te[g] = 0; tr[g] = 0; ne[g] = 0; end
	always @(o[g]) begin
		if ($realtime > 5 && $realtime - te[g] < HMIN[g]) err($sformatf("a runt of %0.3f ns on output %0d", $realtime - te[g], g));
		te[g] = $realtime;
	end
	always @(posedge o[g]) begin tr[g] = $realtime; ne[g] = ne[g] + 1; end
end endgenerate

// ---- the end of a change: which of `locked` and `hold` came first, and by how much. After a detour that ends at home
// the memories run already with LOCK_DROP 2: there the time counts from the end of the row's write
realtime t_lk = 0, t_hf = 0, t_pe = 0;
integer  n_lk = 0, n_up = 0;
reg [2:0] st_q = 3'd0;
always @(dut.st) begin if (st_q == 3'd2) t_pe = $realtime; st_q = dut.st; end
always @(posedge locked) if ($realtime > 1) begin
	// at the power-up nothing has run that could be cut, and the model has no reset in which to report `parked`
	if (LD == 1 && (!hold || (!parked && n_up > 0))) err($sformatf("locked rose with hold %b parked %b, LOCK_DROP 1", hold, parked));
	n_up = n_up + 1;
	if (LD == 2 && hold) err("locked rose with hold 1, LOCK_DROP 2");
end
always @(posedge locked) begin t_lk = $realtime; n_lk = n_lk + 1; end
always @(negedge hold) t_hf = $realtime;
task order_ok;
	real d;
begin
	d = LD == 2 ? t_lk - (t_pe > t_hf ? t_pe : t_hf) : t_hf - t_lk;
	if (d < 2540.0 || d > 2900.0) err($sformatf("%0.0f ns between locked and hold, LOCK_DROP %0d", d, LD));
end
endtask

// ---- helpers
task settle(input integer us);               // to rest: busy 0, or a parked failure
	integer n;
begin
	n = 0; repeat (12) @(posedge clk);
	while ((busy && !(PO && fail)) && n < us * 50) begin @(posedge clk); n = n + 1; end
	if (busy && !(PO && fail)) err("no rest in time");
	#1000;
end
endtask
task measure(input integer row);             // the clocks that really run: frequency, edges, phase, status
	real t, f, wanted;
	integer k;
	reg [RB-1:0] w;
begin
	wanted = RATES_HOME_HZ; if (row < NR) begin w = TB[row*RB +: RB]; wanted = w[RB-32 +: 28]; end
	want_i("now", now, row); want_i("hold", hold, 0); want_i("locked", locked, 1);
	if (now_hz != wanted) err($sformatf("now_hz %0d, expected %0.0f", now_hz, wanted));
	@(posedge o[0]) t = $realtime; repeat (1000) @(posedge o[0]);
	f = 1000.0e9 / ($realtime - t);
	if (f < wanted * 0.999999 || f > wanted * 1.000001) err($sformatf("%0.0f Hz, expected %0.0f", f, wanted));
	if (NO > 2) begin
		repeat (9) begin
			@(posedge o[1]) #0.02;
			if ($realtime - tr[0] > 0.05) err($sformatf("output 1 rises %0.3f ns after output 0", $realtime - tr[0]));
			@(posedge o[2]);
			if ($realtime - tr[0] < 5.92 || $realtime - tr[0] > 6.08)
				err($sformatf("output 2 rises %0.3f ns after output 0", $realtime - tr[0]));
			@(posedge o[NO-1]) #0.02;
			if (NO > 3 && $realtime - tr[0] > 0.05) err($sformatf("output 3 rises %0.3f ns after output 0", $realtime - tr[0]));
		end
	end
end
endtask
task go(input [3:0] row); begin @(posedge clk) #3 want = row; settle(4000); measure(row); end endtask
task st_f(input string s, input integer lsb, input integer w, input integer exp);
	want_i(s, (stat[63:32] >> lsb) & ((1 << w) - 1), exp);
endtask
integer w0, t0i;
reg     seen;
reg [3:0] a;

initial begin
	if (!$value$plusargs("c=%d", c)) c = 0;
	if ($value$plusargs("seed=%d", seed)) i = $urandom(seed);
	#1;
	case (c)
`ifndef W
		0: begin settle(300); measure(HOME); want_i("accesses", ma.reads + ma.writes, 0); want_i("switches", stat[103:96], 0); end
		// at the power-up: the compiled row, then another one, before the core runs
		1: begin want = TM; settle(300); measure(TM); want_i("accesses", ma.reads + ma.writes, 0); end
		2: begin
			want = 0; seen = 0; repeat (300) @(posedge clk) if (locked || !hold) seen = 1;
			want_i("the core ran before its row", seen, 0); settle(1000); measure(0); want_i("requests", ma.n_req, 1);
			st_f("RESULT", 12, 3, 1); st_f("PORT_OK", 5, 1, 1);
		end
		// every pair of rows, with the pixel PLL and the guard busy at random
		3: begin
			traffic = 1; settle(300);
			for (i = 0; i <= NR; i = i + 1) for (j = 0; j <= NR; j = j + 1)
				if (!PO || (i < NR && j < NR)) begin go(i == NR ? HOME : i); go(j == NR ? HOME : j); end
			if (!PO && gap > (LD == 1 ? 15000.0 : 12000.0)) err($sformatf("%0.0f ns between refreshes", gap));
		end
		// want changes at any moment; only the last value counts
		4: begin
			traffic = 1;
			repeat (150) begin
				repeat (1 + $urandom % 6) begin
					#($urandom % 60000) want = PO ? $urandom % NR : ($urandom % (NR + 1) == NR) ? HOME : $urandom % NR;
				end
				settle(4000); measure(want);
			end
		end
		5: begin ma.no_lock = 1; want = 0; settle(2000); measure(0); st_f("RESULT", 12, 3, 1); want_i("retries", stat[119:112], 1);
			want_i("fail", fail, 0); end
		6: begin                              // no lock, three times; then the PLL is well again
			settle(300); ma.no_lock = 3; #3 want = 0; settle(2000); want_i("fail", fail, 1); st_f("RESULT", 12, 3, 4);
			if (!PO) begin measure(HOME); w0 = ma.writes; #400000 want_i("writes after a failure", ma.writes, w0); go(1); go(0); end
			else begin want_i("hold", hold, 1); want_i("locked", locked, 0); #800000 want_i("fail, tried again", fail, 0); measure(0); end
		end
		7: begin                              // the counters do not read back; the old row is gone from the PLL
			settle(300); ma.rd_fault = 1000000; #3 want = 0; settle(2000); want_i("fail", fail, 1); st_f("RESULT", 12, 3, 5);
			want_i("retries", stat[119:112], 2); ma.rd_fault = 0; go(TM); go(0);
		end
		8: begin                              // the compiled row is not where it is looked for: never written
			// the model takes its clocks from the registers as it locks: the word changes after that, before the first read
			want = 0; @(posedge ma.run) #50 ma.r[7'h17] = ma.r[7'h17] ^ 32'h1; ma.m0[7'h17] = ma.r[7'h17];
			want_i("accesses before the change", ma.reads + ma.writes, 0); settle(2000);
			want_i("fail", fail, 1); want_i("writes", ma.writes, 0); st_f("RESULT", 12, 3, 6); st_f("PORT_OK", 5, 1, 0);
			want_i("in the away PLL", stat[87:80], TM); ma.r[7'h17] = ma.r[7'h17] ^ 32'h1; go(TM);
		end
		9: begin ma.dead = 1; want = 0; settle(2000); want_i("fail", fail, 1); want_i("writes", ma.writes, 0);
			st_f("RESULT", 12, 3, 6); go(TM); end
		10: begin                             // the memory parks late, then not at all, then after all
			go(TM); slow = 30000.0; go(HOME); slow = -1.0; #3 want = TM; #300000;
			want_i("sel", sel, 0); want_i("busy", busy, 1); want_i("hold", hold, 1); st_f("state PARK", 16, 3, 3);
			slow = 0.0; settle(100); measure(TM);
		end
		11: begin go(TM); st_f("ILLEGAL", 6, 1, 0); #3 want = NONE; #20000 want_i("busy", busy, 0); want = TM; measure(TM);
			st_f("ILLEGAL", 6, 1, 1); end
		12: begin                             // the running PLL loses its lock: home, written again, back
			go(1); w0 = ma.n_req; ma.drop = 1; #300 want_i("locked", locked, 0); #20000 ma.drop = 0; settle(4000); measure(1);
			st_f("LOST", 7, 1, 1); if (ma.n_req <= w0) err("the row was not written again");
		end
		13: begin ma.stale_ns = 8000.0; ma.lock_ns = 12000.0; go(0); want_i("retries", stat[119:112], 0); go(1); end
		14: begin                             // another user that starts in the cycles around the request
			settle(300);
			for (t0i = 0; t0i < 60; t0i = t0i + 1) begin
				a = t0i[0] ? 0 : 1;
				if (t0i < 20) fork
					begin @(posedge clk) #3 want = a; end
					begin @(posedge req); repeat (t0i) @(posedge clk); pix_go = 1; end
				join
				else begin g_want = 1; repeat ((t0i - 20) * 3) @(posedge clk); #3 want = a; end
				settle(4000); measure(a);
			end
		end
		15: begin pword = 0; #20 want_i("MAGIC", page, 32'h52415445); pword = 1; #20 want_i("INFO", page[31:8], {8'd1, 8'(NR), 8'(NO)});
			go(1); pword = 3; #20 want_i("ROW", page[23:0], 24'h010101); pword = 5; #20 want_i("HZ", page, now_hz); end
		16: begin ma.dead = 1; want = 0; #40000 ma.dead = 0; settle(2000); measure(0); end    // the port answers late
		17: begin ma.mute = 1; go(0); go(1); go(TM); want_i("retries", stat[119:112], 0); end   // silent until calibrated
		18: begin                             // the port dies after the reset: the PLL is let go, and the next wish works
			go(0); #3 want = 1; @(posedge ma.pr); @(negedge ma.pr) ma.dead = 1; settle(4000); want_i("fail", fail, 1);
			st_f("RESULT", 12, 3, 6); st_f("PORT_OK", 5, 1, 1); want_i("the PLL's reset", ma.pr, 0); measure(HOME);
			ma.dead = 0; go(2); go(1);
		end
`endif
`ifdef D
		// the reset form: locked is low from the first standstill to the end, the detour included, and hold and locked
		// end in LOCK_DROP's order, at the power-up too
		20: begin
			settle(300); order_ok; go(0); order_ok;
			n_lk = 0; #3 want = 1;
			fork : fall
				begin @(negedge locked) if (sel !== 1'b1) err("locked fell after the move"); disable fall; end
				begin #4_000_000 err("locked did not fall"); disable fall; end
			join
			settle(4000); want_i("rises of locked", n_lk, 1); order_ok; measure(1);
			n_lk = 0; ma.no_lock = 3; #3 want = 0; settle(4000); want_i("fail", fail, 1); want_i("rises of locked", n_lk, 1);
			order_ok; measure(HOME);
			go(1); n_lk = 0; #3 want = 0; @(posedge gnt) #5000 want = HOME; settle(4000);     // home wished during the detour
			want_i("rises of locked", n_lk, 1); order_ok; measure(HOME);
		end
		// CTL: a row forced, and the SDRAM clock's phase moved from 8 to 8 + 8*C steps
		21: begin
			settle(300);
			for (t0i = 0; t0i < 176; t0i = t0i + 25) begin
				@(posedge clk) #1 sctl = {1'b1, 4'd0, 11'(8 + t0i), 7'd0, 1'b1, 8'd0}; swr = 1; @(posedge clk) #1 swr = 0; settle(4000);
				want_i("row", now, 0);
				@(posedge o[0]) #0.05 if (t0i > 0) @(posedge o[2]);
				if ($realtime - tr[0] < t0i * 0.049603 - 0.08 || $realtime - tr[0] > t0i * 0.049603 + 0.08)
					err($sformatf("phase %0.3f ns, expected %0.3f", $realtime - tr[0], t0i * 0.049603));
			end
			@(posedge clk) #1 sctl = 0; swr = 1; @(posedge clk) #1 swr = 0; settle(4000); measure(HOME);
		end
`endif
`ifdef W
		0: begin settle(300); measure(HOME); repeat (20) begin go(0); go(HOME); end want_i("PORT", req | arv | awv, 0);
			want_i("switches", stat[103:96], 40); end
		1: begin want = 0; settle(300); measure(0); end
		2: begin ma.drop = 1; want = 0; settle(300); want_i("fail", fail, 1); st_f("RESULT", 12, 3, 4); measure(HOME);
			ma.drop = 0; #1000 want_i("sel", sel, 0);
			#100000 settle(100); want_i("fail, the lock came late", fail, 0); measure(0); go(HOME); go(0); ma.drop = 1; #20000 want_i("sel", sel, 1);
			want_i("locked", locked, 0); ma.drop = 0; #1000 measure(0); go(HOME); go(0); end
`endif
		default: err("no such case in this build");
	endcase
	want_i("the model's protocol", ma.bad, 0);
	if (bad == 0) $display("PASS rates_tb c=%0d: %0d switches, %0d rows, longest refresh gap %0.0f ns", c, stat[103:96], stat[111:104], gap);
	else $display("FAILED rates_tb c=%0d: %0d", c, bad);
	$finish;
end
initial begin #100_000_000 $display("FAIL rates_tb: time out"); $finish; end
endmodule
