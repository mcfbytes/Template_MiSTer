// SPDX-License-Identifier: GPL-3.0-or-later
// de25_pclk: 0x20 frames into pll_pix (iopll_avl_model) and vsync_adjust=2 through the Si5332 model, frames scaled
// to 3.4 ms and the bus 5x faster. Scenarios (tb/de25/pclk.sh): A, TOGGLE, ABSENT (no chip on the bus), OFF, and HOLD
// (de25_fcount across a pll_pix mode change and a pix_locked drop; its monitor below runs in every scenario). HOLD and
// the fcount monitor are written, not yet run.
`timescale 1ns/1ps
module pclk_tb;
localparam integer HZ = 10_000_000;          // de25_i2c_host's CLK_HZ: its bus 5x faster on the 50 MHz clk
localparam real    TO_NS = 3_400_000.0;      // the output frame at V16 nominal (170000 clk: the DE10 loop's scale)
localparam real    PPM_IN = -300.0;          // the core's frame period against it
reg clk = 0, rst = 1;
always #10 clk = ~clk;

wire scl, sda;
pullup(scl);
pullup(sda);
wire scl_oe, sda_oe;
assign scl = scl_oe ? 1'b0 : 1'bz;
assign sda = sda_oe ? 1'b0 : 1'bz;
`ifndef SC_ABSENT
si5332_model #(.ADDR(7'h6A), .TRIM(1), .MEMH(`BOARD_MEMH), .FLIP_MIN_NS(HZ / 1000 * 20.0 * 0.995)) si
	(.scl(scl), .sda(sda), .nack_data(1'b0), .nack_rd(1'b0), .stretch_ns(32'd0));
function automatic real vratio; vratio = si.period_ns() > 0 ? si.period_ns() / 20.0 : 1.0; endfunction
`else
function automatic real vratio; vratio = 1.0; endfunction
`endif
i2c_slave_model #(.ADDR(7'h50)) ee (.scl(scl), .sda(sda), .owned(1'b1));

reg        f_v = 0, f_adj = 0;
reg [17:0] f_m = 0, f_n = 0, f_c = 0;
reg  [9:0] rword = 0, wword = 0;
reg [31:0] wdata = 0;
reg        wr = 0;
wire [31:0] rdata;
wire [8:0] aa; wire ar, aw; wire [7:0] awd, ard; wire lk;
reg        drop = 1'b0;                      // HOLD: pix_locked forced low, the model's own lock untouched
wire       lk_pin = lk & ~drop;
wire       lowlat, rewalk, led;
reg        i_clk = 0, clk_pix = 0;
reg  [15:0] lltune = 0;
de25_pclk #(.CLK_HZ(HZ), .ID_CY(HZ / 1000), .FLIP_CY(HZ / 1000), .LOCK_WAIT(500), .LOCK_TMO(100_000), .INIT_DLY(1000),
            .RETRY_P(1000)) dut
(
	.clk(clk), .rst(rst), .f_v(f_v), .f_m(f_m), .f_n(f_n), .f_c(f_c), .f_adj(f_adj),
	.rword(rword), .rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(4'hF),
	.core_avl_address(aa), .core_avl_read(ar), .core_avl_write(aw), .core_avl_writedata(awd), .core_avl_readdata(ard),
	.pll_hold(1'b0), .pll_own(), .pix_locked(lk_pin), .clk_pix(clk_pix), .locks({3{lk_pin}}), .i_clk(i_clk), .lltune(lltune),
	.scl_pin(scl), .sda_pin(sda), .scl_oe(scl_oe), .sda_oe(sda_oe), .lowlat(lowlat), .rewalk(rewalk), .led_locked(led)
);
iopll_avl_model pll(.clk(clk), .address(aa), .read(ar), .write(aw), .writedata(awd), .readdata(ard), .locked(lk),
                    .no_lock(1'b0), .rd_fault(1'b0));
`ifdef SC_HOLD
always #100 if (lk_pin) clk_pix = ~clk_pix;   // pll_pix's outclk stops while it is unlocked
`else
always #100 clk_pix = ~clk_pix;
`endif

// the core's video: i_clk at 2 MHz x (1 + PPM_IN), 100 x 68 = 6800 clocks a frame; ascal's i_vss is the active
// window's level (lines 4-63), as its o_vss is the output's (88 % of the frame)
always #(250.0 * (1.0 + PPM_IN * 1e-6)) i_clk = ~i_clk;
integer ix = 0, iy = 0;
always @(posedge i_clk) begin
	ix <= ix == 99 ? 0 : ix + 1;
	if (ix == 99) iy <= iy == 67 ? 0 : iy + 1;
	lltune[0] <= iy >= 4 && iy < 64;
	lltune[1] <= ix >= 10 && ix < 90;
	lltune[5] <= 1'b1;
end
// the HDMI output's window: frames of TO_NS x V16's period, phase continuous
realtime t_o = 1_100_000.0, t_i = 0;
integer n_ofr = 0;
initial forever begin
	#(t_o - $realtime) lltune[4] = 1; n_ofr = n_ofr + 1;
	#(TO_NS * 0.88) lltune[4] = 0;
	t_o = t_o + TO_NS * vratio();
end

integer fails = 0, checks = 0;
task check(input cond, input string what);
begin
	checks = checks + 1;
	if (!cond) begin fails = fails + 1; $display("  FAIL %0s (at %0t)", what, $time); end
end
endtask
function automatic [17:0] cy(input integer t);
	cy = (t == 1) ? 18'h10000 : {t[0], 1'b0, 8'((t + 1) / 2), 8'(t / 2)};
endfunction
task frame(input integer m, input integer n, input integer c, input adj);
begin
	@(negedge clk); f_m = cy(m); f_n = cy(n); f_c = cy(c); f_adj = adj; f_v = 1; @(negedge clk); f_v = 0;
end
endtask
task rd(input [9:0] w, output [31:0] d); begin @(negedge clk); rword = w; #1 d = rdata; end endtask
task wr32(input [9:0] w, input [31:0] d); begin @(negedge clk); wword = w; wdata = d; wr = 1; @(negedge clk); wr = 0; end endtask
reg [31:0] st, v, x;
task seq_idle;
	integer t;
begin
	t = 0; rd(10'd4, st);
	while (st[1] && t < 100000) begin repeat (20) @(posedge clk); t = t + 1; rd(10'd4, st); end
	check(!st[1], "pll_pix's sequencer idle");
end
endtask
task frames(input integer k); integer n0; begin n0 = n_ofr; wait (n_ofr >= n0 + k); end endtask

// de25_fcount, de25_i2c_host's MSTAT: a gate is dirty if a hold (seq_busy or pix_s low, its ref_hold) or an lg change
// touches its window, toggle to toggle inclusive (one on the toggle dirties both gates); valid must be exactly "this gate
// and the one before are clean"
`define FC dut.g_si.i2c_host.g_v3.fcount
wire       f_hold = dut.seq_busy | ~dut.pix_s;
wire       f_tog  = `FC.tg_s != `FC.tg_d;
reg        f_dirty = 1'b1, f_gd = 1'b0, f_chk = 1'b0;   // from reset the first gate has no clean start
integer    f_clean = 0, n_fgate = 0, n_fdirty = 0, n_fbad = 0;
always @(posedge clk) if (rst) begin f_dirty <= 1'b1; f_chk <= 1'b0; f_clean = 0; end else begin
	f_chk <= f_tog;
	if (f_tog) begin f_gd <= f_dirty | f_hold | `FC.lg != `FC.lg_p; f_dirty <= f_hold | `FC.lg != `FC.lg_p; end
	else if (f_hold || `FC.lg != `FC.lg_p) f_dirty <= 1'b1;
	if (f_chk) begin   // the gate that ended last cycle: valid is out, seq follows next cycle
		f_clean = f_gd ? 0 : f_clean + 1; n_fgate = n_fgate + 1; if (f_gd) n_fdirty = n_fdirty + 1;
		if (`FC.valid != (f_clean >= 2)) begin
			n_fbad = n_fbad + 1;
			$display("  FAIL fcount: gate %0d valid %0d, %0s, %0d clean in a row (at %0t)", n_fgate, `FC.valid,
			         f_gd ? "its window touches a hold" : "clean", f_clean, $time);
		end
	end
end

// STARTs on the bus
integer n_start = 0;
always @(negedge sda) if (scl === 1'b1) n_start = n_start + 1;
`ifndef SC_ABSENT
integer m_ub = 0;
task model_clean;
	check(si.bad == 0 && si.act_w == 0 && si.ro_w == 0 && si.perr == 0,
	      $sformatf("model: %0d rule breaks, %0d live-bank writes, %0d read-only writes, %0d errors", si.bad, si.act_w, si.ro_w, si.perr));
endtask
function automatic integer live_i; live_i = {si.regs[si.live_b() ? 8'h5A : 8'h4E][6:0], si.regs[(si.live_b() ? 8'h5A : 8'h4E) + 1]}; endfunction
function automatic integer live_r; live_r = {si.regs[(si.live_b() ? 8'h5A : 8'h4E) + 2][6:0], si.regs[(si.live_b() ? 8'h5A : 8'h4E) + 3]}; endfunction
`endif

// the loop until it tracks (rate within 15 ppm of the core's, phase within 1/1024 of osize) or locks, or `lim` frames;
// the lock bit (phase within 1/2^18) needs the DE10's frame scale: vadj_tb
integer nf, upd0;
function automatic bit tracks(input [31:0] v, input [31:0] x);
	real p;
	p = (1.0 - $itor(x) / 209708800.0) * 1e6;
	tracks = v[12:8] >= 5'd10 && p > -PPM_IN - 15.0 && p < -PPM_IN + 15.0;
endfunction
task converge(input integer lim, output integer took);
	integer n0;
begin
	n0 = n_ofr; took = -1;
	while (n_ofr < n0 + lim && took < 0) begin
		frames(4); rd(10'd20, v); rd(10'd24, x);
		if ((v[30] || tracks(v, x)) && took < 0) took = n_ofr - n0;
	end
	rd(10'd22, st);
	$display("  loop: %0s after %0d frames, VADJ_STAT 0x%h, X %0d (%0.1f ppm), udiff %0d", took >= 0 ? (v[30] ? "locked" : "tracking") : "NOT tracking",
	         n_ofr - n0, v, x, (1.0 - $itor(x) / 209708800.0) * 1e6, $signed(st));
end
endtask
// the bus at nominal and then quiet
task back_to_nominal(input string what);
	integer t, s0;
begin
	t = 0; rd(10'd4, st);
	while (!st[9] && t < 2000) begin #(100_000); t = t + 1; rd(10'd4, st); end
`ifndef SC_ABSENT
	check(st[9] && live_i() == 6400 && live_r() == 0, $sformatf("%0s: back at 6400/0 (live %0d/%0d), STATUS 0x%h", what, live_i(), live_r(), st));
`endif
	s0 = n_start; #(20_000_000);
	check(n_start == s0, $sformatf("%0s: the bus quiet for 20 ms after (%0d STARTs)", what, n_start - s0));
end
endtask

integer took, took2;
real per;
// HOLD: the hold is over, then two clean gates and MSTAT is valid again, the count whole (10240 +- 2 clk)
task settled(input string what);
	integer t, c0;
begin
	t = 0; while (f_hold && t < 200000) begin @(posedge clk); t = t + 1; end
	check(!f_hold, $sformatf("%0s: the hold ends", what));
	c0 = n_fgate; t = 0;
	while (!(f_clean >= 2 && n_fgate >= c0 + 3) && t < 100000) begin @(posedge clk); t = t + 1; end
	repeat (4) @(posedge clk); rd(10'd64 + 10'd33, v); rd(10'd64 + 10'd34, x);
	check(v[22] && v[20:16] == 10 && v[15:0] == `FC.seq && x >= 10238 && x <= 10242,
	      $sformatf("%0s: valid again after the gate across it and two clean ones: MSTAT 0x%h, MCOUNT %0d", what, v, x));
end
endtask
initial begin
	repeat (20) @(posedge clk); rst = 0;
	#(25_000_000);   // the identity and plan latches (5x the bus), the shadow copy
	seq_idle;
	rd(10'd0, v); check(v == 32'h50434C4B, $sformatf("MAGIC 0x%h", v));
	rd(10'd1, v); check(v == {8'h01, 8'h01, 16'd5555}, $sformatf("INFO 0x%h", v));
	rd(10'd4, st);
`ifdef SC_ABSENT
	check(!st[6] && !st[7], $sformatf("no chip: not present, not usable: STATUS 0x%h", st));
	frame(297, 5, 40, 1); seq_idle; frames(2); rd(10'd4, st);
	check(st[4] && st[5] && !st[3] && !lowlat && st[18:16] == 1, $sformatf("vsync_adjust=2 asked: fallback, lowlat 0, 74.25 applied: STATUS 0x%h", st));
	rd(10'd20, v); check(!v[31], $sformatf("the loop does not run: VADJ 0x%h", v));
	took = n_start; #(50_000_000);
	check(n_start == took, $sformatf("no START after the identity reads failed (%0d)", n_start - took));
	frame(297, 5, 20, 0); seq_idle; rd(10'd4, st);
	check(!st[4] && !st[5] && st[18:16] == 1, $sformatf("vsync_adjust=0: no fallback flagged: STATUS 0x%h", st));
`else
	check(st[6] && st[7] && st[9] && !st[10], $sformatf("chip present and usable, at nominal: STATUS 0x%h", st));
	// the Menu's frame at 148.5 (the compiled setting: written once), then vsync_adjust=2
	frame(297, 5, 20, 0); seq_idle; rd(10'd4, st);
	check(st[18:16] == 1 && !st[3] && !lowlat, $sformatf("first frame written, no low lag: STATUS 0x%h", st));
	frame(297, 5, 20, 1); seq_idle; frames(1); rd(10'd4, st);
	check(st[18:16] == 3 && st[3] && st[4] && !st[5] && lowlat, $sformatf("vsync_adjust=2 on the same mode: no rewrite, low lag: STATUS 0x%h", st));
 `ifdef SC_A
	converge(400, took);
	check(took >= 0, "the loop tracks the core");
	frames(40); rd(10'd20, v); rd(10'd24, x);
	per = (1.0 - $itor(x) / 209708800.0) * 1e6;
	check((v[30] || tracks(v, x)) && per > -PPM_IN - 15.0 && per < -PPM_IN + 15.0,
	      $sformatf("still tracking 40 frames on at %0.1f ppm (the core is %0.1f): VADJ 0x%h", per, -PPM_IN, v));
	check(live_i() * 32767 + live_r() - $signed(x) < 32767 * 2 && $signed(x) - (live_i() * 32767 + live_r()) < 32767 * 2,
	      $sformatf("the chip follows the goal: live %0d/%0d", live_i(), live_r()));
	model_clean;
	frame(297, 5, 20, 0); frames(1); rd(10'd4, st);
	check(!st[3] && !lowlat && !st[4], $sformatf("vsync_adjust off live: low lag off at once: STATUS 0x%h", st));
	back_to_nominal("off");
 `elsif SC_TOGGLE
	frames(24); rd(10'd24, x);
	check(x != 209708800, $sformatf("the loop moved the goal: X %0d", x));
	frame(297, 5, 20, 0); repeat (4) @(posedge clk); rd(10'd24, x); rd(10'd64 + 10'd39, v);
	check(x == 209708800 && v[30:16] == 6400 && v[14:0] == 0 && !lowlat, $sformatf("stopped mid-trim: the goal nominal at once (0x%h)", v));
	back_to_nominal("stopped mid-trim");
	// on again with a new mode: the loop waits for pll_pix, then runs
	frame(297, 5, 40, 1); repeat (8) @(posedge clk); rd(10'd20, v); rd(10'd4, st);
	check(!v[31] && st[1] && lowlat, $sformatf("new mode: the loop waits while pll_pix changes: VADJ 0x%h STATUS 0x%h", v, st));
	seq_idle; repeat (8) @(posedge clk); rd(10'd20, v); rd(10'd4, st);
	check(v[31] && st[18:16] == 1, $sformatf("then runs: VADJ 0x%h STATUS 0x%h", v, st));
	// a refused frame with vsync_adjust=2: pll_pix keeps 74.25, the loop restarts on it
	frames(12); frame(321, 5, 20, 1); seq_idle; repeat (8) @(posedge clk); rd(10'd4, st); rd(10'd20, v); rd(10'd8, x);
	check(st[2] && st[18:16] == 2 && x[12] && lk && v[31] && lowlat && pll.ct(pll.r[23]) == 40,
	      $sformatf("M 321 refused, 74.25 kept, loop on: STATUS 0x%h VADJ 0x%h SEQ 0x%h", st, v, x));
	converge(400, took);
	check(took >= 0, "the loop tracks after the toggles");
	model_clean;
 `elsif SC_OFF
	frames(24); rd(10'd24, x);
	check(x != 209708800, $sformatf("the loop moved the goal: X %0d", x));
	wr32(10'd64 + 10'd40, 32'd1); repeat (4) @(posedge clk); rd(10'd4, st);
	check(st[10] && !st[6] && !st[7] && st[5] && !st[3] && !lowlat, $sformatf("OFF: not present, fallback: STATUS 0x%h", st));
	back_to_nominal("OFF");
	frame(297, 5, 40, 1); seq_idle; frames(1); rd(10'd4, st);
	check(st[5] && !st[3] && st[18:16] == 1, $sformatf("after OFF a vsync_adjust=2 frame falls back: STATUS 0x%h", st));
	took = n_start; #(20_000_000); check(n_start == took, "no START after OFF");
	model_clean;
 `elsif SC_HOLD
	frame(297, 5, 20, 0); seq_idle;
	wr32(10'd64 + 10'd32, 32'd10);   // MLG 10: 1024 clk_pix cycles (204.8 us) a gate, 10240 clk
	settled("lg 10");
	frame(297, 5, 40, 0); repeat (8) @(posedge clk); rd(10'd64 + 10'd33, v);
	check(f_hold && !v[22], $sformatf("mode change: MSTAT not valid while pll_pix is reconfigured: 0x%h", v));
	seq_idle; settled("after the mode change");
	drop = 1'b1; #(30_000); rd(10'd64 + 10'd33, v);
	check(f_hold && !v[22], $sformatf("pix_locked low: MSTAT not valid: 0x%h", v));
	drop = 1'b0; settled("after the pix_locked drop");
	frame(297, 5, 20, 0); seq_idle; settled("back at 148.5");
	check(n_fdirty >= 3 && n_fbad == 0, $sformatf("fcount: %0d gates, %0d touching a hold or lg change, %0d wrong", n_fgate,
	      n_fdirty, n_fbad));
 `endif
`endif
	if (fails == 0) $display("PASS pclk_tb: %0d checks", checks);
	else $display("FAIL pclk_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
