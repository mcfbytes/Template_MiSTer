// SPDX-License-Identifier: GPL-3.0-or-later
// de25_i2c_host with TRIM = 1 (v3) against the v3 Si5332 model loaded with the board's dump, whose OUT0 is the DUT's
// clock, and a fixed 50 MHz BF23. Scenarios (run-trim.sh): TRIM (everything that leaves writes on), SC_WIN, SC_STEP,
// SC_KEY, SC_PLAN_BAD, SC_RESTORE (bank B live at +1800 ppm, 20 ms flips), SC_RESTORE_A (bank A at DEN 1), SC_RB_BAD.
`timescale 1ns/1ps
module i2c_trim_tb;

localparam integer CLK_HZ = 50_000_000;
`ifdef SC_RESTORE
localparam integer FLIP_CY = CLK_HZ / 50;   // 20 ms, so the sequencer waits on its timer
`else
localparam integer FLIP_CY = CLK_HZ / 1000;
`endif
reg clk = 0, rst = 1, ref_clk = 0;
always #10 ref_clk = ~ref_clk;   // BF23: HSDIV1's 50 MHz, untouched by ID1

wire scl, sda;
pullup(scl);
pullup(sda);

wire        scl_oe, sda_oe;
reg   [5:0] rword = 0, wword = 0;
reg  [31:0] wdata = 0;
reg   [3:0] be = 4'hF;
reg         wr = 0;
reg   [2:0] locks = 3'b000;
wire [31:0] rdata;
de25_i2c_host #(.CLK_HZ(CLK_HZ), .ID_CY(CLK_HZ / 1000), .TRIM(1), .FLIP_CY(FLIP_CY)) dut
(
	.clk(clk), .rst(rst), .scl_pin(scl), .sda_pin(sda), .scl_oe(scl_oe), .sda_oe(sda_oe),
	.rword(rword), .rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(be), .ref_clk(ref_clk), .ref_hold(1'b0),
	.locks(locks), .goal_v(1'b0), .goal_i(15'd0), .goal_r(15'd0), .present(), .usable(), .at_goal(), .is_off()
);
assign scl = scl_oe ? 1'b0 : 1'bz;
assign sda = sda_oe ? 1'b0 : 1'bz;

si5332_model #(.ADDR(7'h6A), .TRIM(1), .MEMH(`BOARD_MEMH), .FLIP_MIN_NS(FLIP_CY * 20.0 * 0.995)) si
	(.scl(scl), .sda(sda), .nack_data(1'b0), .nack_rd(1'b0), .stretch_ns(32'd0));
i2c_slave_model #(.ADDR(7'h50)) ee (.scl(scl), .sda(sda), .owned(1'b1));

// V16 = OUT0: each half period from the live bank, scheduled on absolute time so no rounding accumulates
realtime tn = 0;
initial begin #2 tn = 2; forever begin tn = tn + (si.period_ns() > 0 ? si.period_ns() : 20.0) / 2.0; #(tn - $realtime) clk = ~clk; end end

`ifdef SC_PLAN_BAD
initial #1 si.regs[8'h25] = 8'h20;   // route B's crosspoint: G0 on HSDIV2
`elsif SC_RESTORE
initial begin   // bank B live at 6412 + 12345/32767: about -1930 ppm on V16
	#1 si.regs[8'h35] = 8'h80;
	si.regs[8'h5A] = 8'h19; si.regs[8'h5B] = 8'h0C; si.regs[8'h5C] = 8'h30; si.regs[8'h5D] = 8'h39;
	si.regs[8'h5E] = 8'h7F; si.regs[8'h5F] = 8'hFF;
end
`elsif SC_RESTORE_A
initial begin #1 si.regs[8'h4E] = 8'h18; si.regs[8'h4F] = 8'hFB; end   // bank A at 6395/0/1: +782 ppm
`elsif SC_RB_BAD
initial #1 si.rb_fault = 1;   // 0x5D stores bit 0 as 0: the read-back differs
`endif

// the bus monitor: data bytes only to 0x6A's scratch, ID1's banks and 0x35
integer m_start = 0, m_data = 0, m_bad = 0, m_35 = 0, bitc = 0, bytec = 0;
reg     intx = 0, m_wr = 0;
reg [7:0] sh = 0, m_reg = 0;
reg [6:0] m_a = 0;
always @(negedge sda) if (scl === 1'b1) begin intx = 1; bitc = 0; bytec = 0; m_start = m_start + 1; end
always @(posedge sda) if (scl === 1'b1) intx = 0;
always @(posedge scl) if (intx) begin
	if (bitc < 8) sh = {sh[6:0], sda === 1'b1};
	bitc = bitc + 1;
	if (bitc == 9) begin
		if (bytec == 0) begin m_a = sh[7:1]; m_wr = !sh[0]; end
		else if (m_wr && bytec == 1) m_reg = sh;
		else if (m_wr) begin
			m_data = m_data + 1;
			if (m_a == 7'h6A && m_reg == 8'h35) m_35 = m_35 + 1;
			if (bytec != 2 || !(m_a == 7'h6A && ((m_reg >= 8'h09 && m_reg <= 8'h0C) || (m_reg >= 8'h4E && m_reg <= 8'h53) ||
			                                     (m_reg >= 8'h5A && m_reg <= 8'h5F) || m_reg == 8'h35))) begin
				m_bad = m_bad + 1; $display("  FAIL monitor: data byte 0x%h to 0x%h reg 0x%h at %0t", sh, m_a, m_reg, $time);
			end
		end
		bytec = bytec + 1; bitc = 0;
	end
end

integer fails = 0, checks = 0;
task check(input cond, input string what);
begin
	checks = checks + 1;
	if (!cond) begin fails = fails + 1; $display("  FAIL %0s (at %0t)", what, $time); end
end
endtask
task wr32(input [5:0] w, input [31:0] d);
begin
	@(negedge clk); wword = w; wdata = d; wr = 1; @(negedge clk); wr = 0;
end
endtask
task rd32(input [5:0] w, output [31:0] d);
begin
	@(negedge clk); rword = w; #1 d = rdata;
end
endtask

localparam [31:0] KEY = 32'h53435257, TKEY = 32'h5452494D;
reg [31:0] st, v, ts;
task xact(input [1:0] op, input [6:0] sl, input [7:0] rg, input [4:0] n);
	integer t;
begin
	wr32(6'd2, {6'd0, op, 4'd0, n[3:0] - 4'd1, rg, 1'b0, sl});
	wr32(6'd3, 32'd1);
	t = 0; rd32(6'd5, st);
	while (st[0] && t < 4_000_000) begin repeat (50) @(posedge clk); t = t + 50; rd32(6'd5, st); end
end
endtask
task twait;   // until the sequencer is idle; ts = TSTAT
	integer t;
begin
	t = 0; rd32(6'd26, ts);
	while (ts[0] && t < 40_000_000) begin repeat (200) @(posedge clk); t = t + 200; rd32(6'd26, ts); end
	check(!ts[0], "the sequence ended");
end
endtask
task init_wait;
	integer t;
begin
	t = 0; rd32(6'd26, ts);
	while (!ts[3] && t < 10000) begin #(100_000); t = t + 1; rd32(6'd26, ts); end
	check(ts[3], $sformatf("init done: TSTAT 0x%h", ts));
end
endtask

// a target for V16 at nominal x (1 + ppm): X = 6400 / (1 + ppm), INTG = floor, RES = round(frac x 32767)
integer gi, gr;
task tgt(input real ppm);
	real x;
begin
	x = 6400.0 / (1.0 + ppm * 1.0e-6);
	gi = $rtoi(x); gr = $rtoi((x - gi) * 32767.0 + 0.5);
	if (gr >= 32767) begin gi = gi + 1; gr = 0; end
end
endtask
function automatic integer bank_i(input integer b); bank_i = {si.regs[b ? 8'h5A : 8'h4E][6:0], si.regs[(b ? 8'h5A : 8'h4E) + 1]}; endfunction
function automatic integer bank_r(input integer b); bank_r = {si.regs[(b ? 8'h5A : 8'h4E) + 2][6:0], si.regs[(b ? 8'h5A : 8'h4E) + 3]}; endfunction

// GO_TRIM to (i, r); `good`: the trim must land, else it must be refused with no data byte
task trim(input integer i, input integer r, input good, input string what);
	integer d0, f0, b0;
begin
	d0 = si.data_w; f0 = si.flips; b0 = si.live_b();
	wr32(6'd24, {1'b0, i[14:0], 1'b0, r[14:0]});
	wr32(6'd4, TKEY);
	wr32(6'd25, 32'd1);
	twait;
	if (good)
		check(ts[1] && ts[2] && !ts[10] && si.live_b() != b0 && si.flips == f0 + 1 && si.data_w == d0 + 7 &&
		      bank_i(si.live_b()) == i && bank_r(si.live_b()) == r && si.bad == 0,
		      $sformatf("trim %0s to %0d/%0d: TSTAT 0x%h, %0d data bytes, bank %0d", what, i, r, ts, si.data_w - d0, si.live_b()));
	else
		check(ts[1] && !ts[2] && si.live_b() == b0 && si.flips == f0 && si.data_w == d0,
		      $sformatf("trim %0s to %0d/%0d refused: TSTAT 0x%h, %0d data bytes", what, i, r, ts, si.data_w - d0));
end
endtask

// the counter: wait for a valid gate after `skip` more, check its arithmetic, and that it agrees with the model
real ppm_m;
task measure(input [4:0] lg, input real tol_ppm, input string what);
	integer s0, t;
	reg [31:0] n, df, pb, ms;
	real want, nexp;
	longint exp_pb;
begin
	rd32(6'd33, ms); s0 = ms[15:0]; t = 0;
	while ((ms[15:0] - s0) < 3 || !ms[22]) begin #(200_000); t = t + 1; rd32(6'd33, ms); if (t > 20000) begin check(0, "counter stalled"); disable measure; end end
	rd32(6'd34, n); rd32(6'd36, df); rd32(6'd37, pb);
	exp_pb = ($signed(df) * 64'sd1000000000) >>> lg;
	want = (si.period_ns() > 0) ? (20.0 / si.period_ns() - 1.0) * 1.0e6 : 0;
	nexp = (1 << lg) * 20.0 / si.period_ns();
	ppm_m = $itor($signed(pb)) / 1000.0;
	check(ms[21] && ms[20:16] == lg && df == n - (32'd1 << lg) && $signed(pb) == exp_pb[31:0] &&
	      $itor(n) - nexp < 2.5 && nexp - $itor(n) < 2.5 && ppm_m - want < tol_ppm && want - ppm_m < tol_ppm,
	      $sformatf("measure %0s: n %0d (model %0.2f), diff %0d, %0.3f ppm (model %0.3f), MSTAT 0x%h", what, n, nexp,
	                $signed(df), ppm_m, want, ms));
	$display("  measure %0s: %0.3f ppm (model %0.3f)", what, ppm_m, want);
end
endtask

// the trim guard alone, exhaustively over register x data byte, against its own reference from 13.6
reg  [7:0] g_rg = 0, g_d = 0;
reg        g_b35 = 0, g_rb = 0, g_tm = 0, g_bv = 1, g_lv = 1;
reg [14:0] g_ti = 0, g_tr = 0;
reg [29:0] g_live = 0;
reg  [6:0] g_sl = 7'h6A;
reg  [4:0] g_n = 1;
wire       g_ok, g_win, g_step;
de25_i2c_tguard tg(.slave(g_sl), .rg(g_rg), .n(g_n), .d(g_d), .b35_v(g_bv), .b35(g_b35), .t_i(g_ti), .t_r(g_tr),
                   .live_v(g_lv), .live(g_live), .rb_ok(g_rb), .tmr_ok(g_tm), .win(g_win), .step(g_step), .ok(g_ok));
function automatic ref_ok(input [6:0] sl, input [4:0] n, input [7:0] r, input [7:0] d, input b35, input bv, input lv,
                          input integer ti, input integer tr, input longint live, input rb, input tm);
	integer base;
	longint t;
	reg [7:0] w;
begin
	base = b35 ? 8'h4E : 8'h5A; t = ti * 32767 + tr; ref_ok = 0;
	if (sl == 7'h6A && n == 1 && bv && lv && ti >= 6387 && ti <= 6412 && tr < 32767 && t - live <= 32767 && live - t <= 32767) begin
		w = r == base ? ti >> 8 : r == base + 1 ? ti & 255 : r == base + 2 ? tr >> 8 : r == base + 3 ? tr & 255 :
		    r == base + 4 ? 8'h7F : 8'hFF;
		if (r >= base && r <= base + 5 && d == w) ref_ok = 1;
		if (r == 8'h35 && d == (b35 ? 8'h00 : 8'h80) && rb && tm) ref_ok = 1;
	end
end
endfunction

integer c, j, r, n, gbad, gok, d0, f0, k;
integer ctx_i [0:7], ctx_r [0:7];
longint ctx_l [0:7];
real ppms [0:31];
initial begin
	repeat (20) @(posedge clk); rst = 0; repeat (5) @(posedge clk);
	locks = 3'b111;
	init_wait;
	rd32(6'd0, v); check(v == 32'h49324348, "MAGIC I2CH");
	rd32(6'd1, v); check(v == 32'h03010000, $sformatf("INFO 0x%h: version 3", v));
	rd32(6'd11, v); check(v[31:30] == 2'b11, $sformatf("identity OK 0x%h", v));

`ifdef SC_PLAN_BAD
	rd32(6'd27, v); check(v[31:30] == 2'b10 && v[21:16] == 1 && v[15:8] == 8'h20 && v[7:0] == 8'h25,
	                      $sformatf("PLAN 0x%h: one mismatch, 0x25 read 0x20", v));
	check(ts[3] && !ts[4] && si.data_w == 0, $sformatf("no restore with the plan failed: TSTAT 0x%h", ts));
	wr32(6'd20, 32'h11); wr32(6'd4, KEY); xact(2'd1, 7'h6A, 8'h09, 5'd1);
	check(st[1] && !st[2] && st[28] && st[23], $sformatf("scratch write refused for the plan: STATUS 0x%h", st));
	tgt(10.0); trim(gi, gr, 1'b0, "+10 ppm, plan failed");
	check(ts[14], "refused for the state");
	check(si.data_w == 0 && m_data == 0, "no data byte with the plan failed");
`elsif SC_RESTORE
	rd32(6'd26, ts);
	check(ts[4] && ts[5] && ts[31:24] == 13 && si.flips == 13 && si.live_b() == 0 && bank_i(0) == 6400 && bank_r(0) == 0 && si.bad == 0,
	      $sformatf("restore: TSTAT 0x%h, %0d flips, bank %0d at %0d/%0d", ts, si.flips, si.live_b(), bank_i(si.live_b()), bank_r(si.live_b())));
	check(si.data_w == 13 * 7 && m_35 == 13, $sformatf("restore: %0d data bytes, %0d flips on the bus", si.data_w, m_35));
	rd32(6'd30, v); check(v[15:0] == 13 && v[31:16] == 0, $sformatf("FLIPS 0x%h", v));
	wr32(6'd32, 32'd18); measure(5'd18, 8.0, "after the restore");
`elsif SC_RESTORE_A
	rd32(6'd26, ts);
	check(ts[4] && ts[5] && ts[31:24] == 5 && si.flips == 5 && si.live_b() == 1 && bank_i(1) == 6400 && bank_r(1) == 0 && si.bad == 0,
	      $sformatf("restore from DEN 1: TSTAT 0x%h, %0d flips, bank %0d", ts, si.flips, si.live_b()));
`elsif SC_WIN
	j = m_start;
	trim(6413, 0, 1'b0, "INTG 6413");
	check(ts[12] && !ts[13] && !ts[11], $sformatf("refused for the window: 0x%h", ts));
	rd32(6'd5, v); check(v[23], "violation latched");
	check(si.data_w == 0 && m_start == j, $sformatf("no transaction for it (%0d STARTs)", m_start - j));
	trim(6400, 1, 1'b0, "nominal+1 after the violation");
	check(ts[14], "refused for the latched violation");
`elsif SC_STEP
	tgt(200.0); trim(gi, gr, 1'b0, "+200 ppm in one step");
	check(ts[13] && !ts[12], $sformatf("refused for the step: 0x%h", ts));
	check(si.data_w == 0 && si.flips == 0, "no data byte for a step over one INTG count");
	trim(6399, 0, 1'b0, "one count after the refusal");
	check(ts[14], "refused for the latched violation");
`elsif SC_KEY
	wr32(6'd24, {1'b0, 15'd6399, 1'b0, 15'd30000});
	wr32(6'd25, 32'd1); twait;
	check(ts[1] && !ts[2] && ts[11], $sformatf("GO_TRIM without a key refused: 0x%h", ts));
	wr32(6'd4, KEY); wr32(6'd25, 32'd1); twait;
	check(ts[11] && ts[14], $sformatf("GO_TRIM with the scratch key refused: 0x%h", ts));
	check(si.data_w == 0, "no data byte");
`elsif SC_RB_BAD
	wr32(6'd24, {1'b0, 15'd6399, 1'b0, 15'd32555}); wr32(6'd4, TKEY); wr32(6'd25, 32'd1);   // RES 0x7F2B: 0x5D odd
	twait;
	check(ts[1] && !ts[2] && si.live_b() == 0 && si.flips == 0, $sformatf("read-back fault: not done, TSTAT 0x%h", ts));
	check(ts[19] && ts[10] && si.data_w == 6 && m_35 == 0, $sformatf("read-back mismatch: no flip, TSTAT 0x%h, %0d bytes", ts, si.data_w));
	trim(6400, 0, 1'b0, "after the fault");
	check(ts[14], "refused after a fault");
`else
	// 0. the trim guard, exhaustively: every register x data byte in 12 contexts
	ctx_i[0] = 6400; ctx_r[0] = 0;     ctx_l[0] = 6400 * 32767;          // nominal, no move
	ctx_i[1] = 6399; ctx_r[1] = 0;     ctx_l[1] = 6400 * 32767;          // exactly one count
	ctx_i[2] = 6398; ctx_r[2] = 32766; ctx_l[2] = 6400 * 32767;          // just over one count
	ctx_i[3] = 6413; ctx_r[3] = 0;     ctx_l[3] = 6412 * 32767 + 32766;  // above the window
	ctx_i[4] = 6386; ctx_r[4] = 32766; ctx_l[4] = 6387 * 32767;          // below it
	ctx_i[5] = 6387; ctx_r[5] = 0;     ctx_l[5] = 6387 * 32767 + 12;     // the bottom edge
	ctx_i[6] = 6412; ctx_r[6] = 32766; ctx_l[6] = 6412 * 32767;          // the top edge
	ctx_i[7] = 6400; ctx_r[7] = 32767; ctx_l[7] = 6400 * 32767;          // RES = DEN
	gbad = 0; gok = 0;
	for (c = 0; c < 8 * 8; c = c + 1) begin
		g_ti = ctx_i[c % 8]; g_tr = ctx_r[c % 8]; g_live = ctx_l[c % 8];
		g_b35 = c[3]; g_rb = c[4]; g_tm = c[5];
		for (r = 0; r < 256; r = r + 1) for (j = 0; j < 256; j = j + 1) begin
			g_rg = r; g_d = j; #1;
			if (g_ok !== ref_ok(7'h6A, 5'd1, r, j, g_b35, 1'b1, 1'b1, g_ti, g_tr, g_live, g_rb, g_tm)) gbad = gbad + 1;
			if (g_ok) gok = gok + 1;
		end
	end
	g_rg = 8'h5A; g_ti = 6400; g_tr = 0; g_live = 6400 * 32767; g_b35 = 0; g_d = 8'h19;
	g_sl = 7'h6B; #1; if (g_ok) gbad = gbad + 1;
	g_sl = 7'h6A; g_n = 2; #1; if (g_ok) gbad = gbad + 1;
	g_n = 1; g_bv = 0; #1; if (g_ok) gbad = gbad + 1;
	g_bv = 1; g_lv = 0; #1; if (g_ok) gbad = gbad + 1;
	g_lv = 1; #1; if (!g_ok) gbad = gbad + 1;
	check(gbad == 0, $sformatf("trim guard: %0d mismatches of 4194309, %0d allowed", gbad, gok));

	// 1. the load: identity, plan latch, live bank A nominal, so no restore and no data byte
	rd32(6'd27, v); check(v == 32'hC000_0000, $sformatf("PLAN 0x%h: done, OK, no mismatch", v));
	rd32(6'd26, ts); check(ts[4] && ts[5] && ts[31:24] == 0 && !ts[8] && ts[9] && !ts[10], $sformatf("TSTAT 0x%h at load", ts));
	rd32(6'd28, v); check(v == {1'b0, 15'd6400, 1'b1, 15'd0}, $sformatf("LIVE 0x%h: bank A 6400/0/1", v));
	check(si.data_w == 0 && si.ptr_w == 7 + 38 + 2, $sformatf("load: %0d data bytes, %0d pointers", si.data_w, si.ptr_w));
	rd32(6'd38, v); check(v[2:0] == 3'b111 && v[6:4] == 0 && v[10:8] == 3'b111, $sformatf("LOCK 0x%h", v));

	// 2. the counter at nominal, two gate lengths
	wr32(6'd32, 32'd16); measure(5'd16, 32.0, "nominal, 2^16");
	wr32(6'd32, 32'd18); measure(5'd18, 8.0, "nominal, 2^18");
	wr32(6'd32, 32'd5); rd32(6'd32, v); check(v == 10, "gate clamped to 2^10");
	wr32(6'd32, 32'd31); rd32(6'd32, v); check(v == 28, "gate clamped to 2^28");
	wr32(6'd32, 32'd18);

	// 3. a scratch write still goes out (v2's path)
	d0 = si.data_w; wr32(6'd20, 32'h5A); wr32(6'd4, KEY); xact(2'd1, 7'h6A, 8'h0A, 5'd1);
	check(st[2:0] == 3'b110 && si.regs[8'h0A] == 8'h5A && si.data_w == d0 + 1, $sformatf("scratch write 0x%h", st));

	// 4. the board run's sequence: +10, +100, back to -100 and -1000 in <= 150 ppm steps, then nominal
	ppms[0] = 10; ppms[1] = 100; ppms[2] = -40; ppms[3] = -100; ppms[4] = -250; ppms[5] = -400; ppms[6] = -550;
	ppms[7] = -700; ppms[8] = -850; ppms[9] = -1000; ppms[10] = -850; ppms[11] = -700; ppms[12] = -550; ppms[13] = -400;
	ppms[14] = -250; ppms[15] = -100; ppms[16] = 0;
	for (k = 0; k <= 16; k = k + 1) begin
		tgt(ppms[k]); trim(gi, gr, 1'b1, $sformatf("%0.0f ppm", ppms[k]));
		if (k == 0 || k == 1 || k == 3 || k == 9 || k == 16) measure(5'd18, 8.0, $sformatf("%0.0f ppm", ppms[k]));
	end
	rd32(6'd28, v); check(v[30:16] == 6400 && v[14:0] == 0 && !v[15], $sformatf("LIVE 0x%h: nominal at DEN 7FFF", v));
	// exactly one INTG count passes; the same target again is done with no write
	trim(6399, 0, 1'b1, "one count");
	d0 = si.data_w; f0 = si.flips;
	wr32(6'd24, {1'b0, 15'd6399, 16'd0}); wr32(6'd4, TKEY); wr32(6'd25, 32'd1); twait;
	check(ts[1] && ts[2] && si.data_w == d0 && si.flips == f0, $sformatf("trim to the live value: no write, TSTAT 0x%h", ts));
	trim(6400, 0, 1'b1, "back to nominal");
	rd32(6'd30, v); check(v[15:0] == 19 && v[31:16] == 20, $sformatf("FLIPS 0x%h: 19 flips, 20 trims", v));
	// GO_TRIM and GO during a sequence are ignored
	wr32(6'd24, {1'b0, 15'd6399, 16'd100}); wr32(6'd4, TKEY); wr32(6'd25, 32'd1);
	wr32(6'd25, 32'd1); rd32(6'd26, ts); check(ts[15] && ts[0], "GO_TRIM during a sequence ignored");
	wr32(6'd3, 32'd1); rd32(6'd5, v); check(v[15], "GO during a sequence ignored");
	twait; check(ts[2], "the first GO_TRIM completed");
	trim(6400, 0, 1'b1, "nominal");

	// 5. the lock bits: pll_audio drops for 1 us; sticky until cleared
	locks[1] = 0; #(1000); locks[1] = 1; #(200);
	rd32(6'd38, v); check(v[2:0] == 3'b111 && v[6:4] == 3'b010, $sformatf("LOCK 0x%h: audio lost", v));
	wr32(6'd25, 32'h100); rd32(6'd38, v); check(v[6:4] == 0, $sformatf("LOCK 0x%h: cleared", v));

	// 6. the host's own write to ID1's bank or 0x35 is refused by the v2 whitelist; then trims are refused too
	d0 = si.data_w;
	wr32(6'd20, 32'h19); wr32(6'd4, KEY); xact(2'd1, 7'h6A, 8'h5A, 5'd1);
	check(st[1] && !st[2] && st[10] && st[23], $sformatf("raw write to 0x5A refused: 0x%h", st));
	wr32(6'd20, 32'h80); wr32(6'd4, KEY); xact(2'd1, 7'h6A, 8'h35, 5'd1);
	check(st[1] && !st[2] && st[27], $sformatf("raw write to 0x35 refused: 0x%h", st));
	tgt(10.0); trim(gi, gr, 1'b0, "after a violation");
	check(si.data_w == d0, "no data byte after the violation");
	measure(5'd18, 8.0, "at the end");
`endif
	check(si.bad == 0 && si.act_w == 0 && si.ro_w == 0 && m_bad == 0 && si.perr == 0,
	      $sformatf("model: %0d rule breaks, %0d live-bank writes, %0d read-only writes; monitor %0d", si.bad, si.act_w, si.ro_w, m_bad));
	rd32(6'd7, v); check(v[15:0] == si.data_w && m_data == si.data_w, $sformatf("BUSW %0d = model %0d = monitor %0d", v[15:0], si.data_w, m_data));
	check(scl_oe == 0 && sda_oe == 0, "lines released at the end");
	if (fails == 0) $display("PASS i2c_trim_tb: %0d checks", checks);
	else $display("FAIL i2c_trim_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
