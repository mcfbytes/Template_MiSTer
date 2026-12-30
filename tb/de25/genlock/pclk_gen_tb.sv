// SPDX-License-Identifier: GPL-3.0-or-later
// de25_pclk with MISTER_DE25_GENLOCK: the choice of the way, the register words, and that every stop gives three buffers.
// SC_GEN_ABSENT: no chip on the bus. SC_GEN_CHIP: the Si5332 model. Frames of 1.09 ms at a 25 MHz pixel clock.
`timescale 1ns/1ps
module pclk_gen_tb;
localparam integer HZ = 10_000_000;
reg clk = 0, clk_pix = 0, i_clk = 0, rst = 1, vrr = 0;
always #10 clk = ~clk;
wire scl, sda, scl_oe, sda_oe;
pullup(scl); pullup(sda);
assign scl = scl_oe ? 1'b0 : 1'bz, sda = sda_oe ? 1'b0 : 1'bz;
`ifdef SC_GEN_CHIP
si5332_model #(.ADDR(7'h6A), .TRIM(1), .MEMH(`BOARD_MEMH), .FLIP_MIN_NS(HZ / 1000 * 20.0 * 0.995)) si
	(.scl(scl), .sda(sda), .nack_data(1'b0), .nack_rd(1'b0), .stretch_ns(32'd0));
function automatic real vratio; vratio = si.period_ns() > 0 ? si.period_ns() / 20.0 : 1.0; endfunction
`else
function automatic real vratio; vratio = 1.0; endfunction
`endif
wire lk;
always #(20.0 * vratio()) if (lk) clk_pix = ~clk_pix;
always #40.013 i_clk = ~i_clk;       // 170 x 80 = 13600 clocks: a frame 0.03 % longer than the output's

reg         f_v = 0, f_adj = 0, wr = 0;
reg  [17:0] f_m = 0, f_n = 0, f_c = 0;
reg   [9:0] rword = 0, wword = 0;
reg  [31:0] wdata = 0;
reg   [3:0] be = 4'hF;
wire [31:0] rdata;
wire [8:0] aa; wire ar, aw; wire [7:0] awd, ard;
wire       lowlat, led, hs, vs, de, vss;
wire [11:0] ht, hss, hse;
reg  [15:0] lltune = 0;
always @(*) lltune[4] = vss;
reg  g_rst = 1;
always @(posedge clk_pix or negedge lk) g_rst <= !lk;
de25_pclk #(.CLK_HZ(HZ), .ID_CY(HZ / 1000), .FLIP_CY(HZ / 1000), .LOCK_WAIT(500), .LOCK_TMO(100_000), .INIT_DLY(1000),
            .RETRY_P(1000)) dut
(
	.clk(clk), .rst(rst), .f_v(f_v), .f_m(f_m), .f_n(f_n), .f_c(f_c), .f_adj(f_adj),
	.rword(rword), .rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(be),
	.core_avl_address(aa), .core_avl_read(ar), .core_avl_write(aw), .core_avl_writedata(awd), .core_avl_readdata(ard),
	.pll_hold(1'b0), .pll_own(), .pix_locked(lk), .clk_pix(clk_pix), .locks({3{lk}}), .i_clk(i_clk), .lltune(lltune),
	.scl_pin(scl), .sda_pin(sda), .scl_oe(scl_oe), .sda_oe(sda_oe),
	.g_rst(g_rst), .g_vs(vs), .g_de(de), .g_htotal(ht), .g_hsstart(hss), .g_hsend(hse), .g_vrr(vrr),
	.g_mode({12'd10, 12'd3, 12'd3, 12'd64, 12'd24, 12'd20, 12'd40, 12'd256}),
	.lowlat(lowlat), .rewalk(), .led_locked(led)
);
iopll_avl_model pll(.clk(clk), .address(aa), .read(ar), .write(aw), .writedata(awd), .readdata(ard), .locked(lk),
                    .no_lock(1'b0), .rd_fault(1'b0));
sweep_model sw(.clk(clk_pix), .ce(1'b1), .load(1'b0), .l_d(60'd0), .htotal(ht), .hsstart(hss), .hsend(hse), .hdisp(12'd256),
	.vtotal(12'd80), .vsstart(12'd67), .vsend(12'd70), .vdisp(12'd64), .vmin(12'd0), .vmax(12'd63), .hs(hs), .vs(vs), .de(de),
	.vss(vss), .hcpt(), .vcpt());
integer ix = 0, iy = 0;
always @(posedge i_clk) begin
	ix <= ix == 169 ? 0 : ix + 1;
	if (ix == 169) iy <= iy == 79 ? 0 : iy + 1;
	lltune[0] <= iy >= 8 && iy < 70; lltune[1] <= ix >= 10 && ix < 160 && iy >= 8 && iy < 70; lltune[5] <= 1'b1;
end

integer fails = 0, checks = 0, t;
task check(input cond, input string what);
begin
	checks = checks + 1;
	if (!cond) begin fails = fails + 1; $display("  FAIL %0s (at %0t)", what, $time); end
end
endtask
function automatic [17:0] cy(input integer n); cy = (n == 1) ? 18'h10000 : {n[0], 1'b0, 8'((n + 1) / 2), 8'(n / 2)}; endfunction
task rd(input [9:0] w, output [31:0] d); begin @(negedge clk); rword = w; #1 d = rdata; end endtask
task wr32(input [9:0] w, input [31:0] d, input [3:0] b);
begin @(negedge clk); wword = w; wdata = d; be = b; wr = 1; @(negedge clk); wr = 0; end
endtask
reg [31:0] st, v;
task frame(input integer m, input integer c, input adj);
begin
	@(negedge clk); f_m = cy(m); f_n = cy(5); f_c = cy(c); f_adj = adj; f_v = 1; @(negedge clk); f_v = 0;
	if (adj === 1'b0 || dut.w_gen) check(!lowlat, "a new frame: three buffers in that cycle");
	t = 0; rd(10'd4, st);
	while (st[1] && t < 100000) begin repeat (20) @(posedge clk); t = t + 1; rd(10'd4, st); end
	check(!st[1], "the sequencer idle");
end
endtask
// one buffer never without a cause: the clock's way in use, or Genlock enabled and locked two clk ago at the latest
reg [3:0] lkh = 0;
integer   nbad = 0;
always @(posedge clk) begin
	lkh <= {lkh[2:0], dut.w_clk || (dut.g_lk && dut.g_en_lwx)};
	if (!rst && lowlat && lkh == 0) begin if (nbad < 6) $display("  FAIL one buffer without a lock (at %0t): en %b lk %b adj %b way %b", $time, dut.g_en_lwx, dut.g_lk, dut.adj_req, dut.g_way); nbad = nbad + 1; end
end
task gen_locks(input string what);
begin
	t = 0; rd(10'd4, st);
	check(st[4] && !st[5] && !st[3] && !st[13] && !st[8] && !lowlat && st[12:11] == 2 && st[22:19] == 0,
	      $sformatf("%0s: Genlock at work, not locked, no fallback: STATUS 0x%h", what, st));
	while (!st[13] && t < 200) begin @(posedge vs); t = t + 1; rd(10'd4, st); end
	repeat (4) @(posedge clk); rd(10'd4, st);
	check(st[13] && st[3] && lowlat && led && st[12:11] == 2 && !st[5], $sformatf("%0s: locked after %0d frames: STATUS 0x%h", what, t, st));
	repeat (8) @(posedge vs);
	rd(10'd25, v); check(v[31:29] == 4 && v[28], $sformatf("GEN_STAT 0x%h", v));
	rd(10'd26, v); check(v[11:0] == 340 && v[27:16] == 16, $sformatf("GEN_RASTER 0x%h: 340 and 16 lines", v));
	rd(10'd27, v); check(v > 54350 && v < 54480, $sformatf("GEN_PERIOD %0d", v));
	rd(10'd28, v); check($signed(v) > -40 && $signed(v) < 40, $sformatf("GEN_PHASE %0d", $signed(v)));
end
endtask
initial begin
	repeat (20) @(posedge clk); rst = 0;
	#(25_000_000);
	rd(10'd1, v); check(v[17], $sformatf("INFO 17, Genlock built: 0x%h", v));
	rd(10'd17, v); check(v == 0, $sformatf("GEN_CTL after the reset: auto, 0x%h", v));
	frame(297, 20, 0); rd(10'd4, st);
	check(!st[3] && !st[4] && !st[5] && st[13:11] == 0 && st[22:19] == 0 && !lowlat && ht == 340, $sformatf("vsync_adjust off: STATUS 0x%h", st));
`ifdef SC_GEN_ABSENT
	frame(297, 20, 1); gen_locks("auto, no chip");
	frame(321, 20, 1); rd(10'd4, st); check(st[2] && st[18:16] == 2, $sformatf("M 321 refused: STATUS 0x%h", st)); gen_locks("a refused frame");
	frame(297, 40, 1); check(st[18:16] == 1, "a new setting written"); gen_locks("a new mode");
	vrr = 1; repeat (3) @(posedge vs); rd(10'd4, st);
	check(!lowlat && st[5] && !st[3] && st[12:11] == 0 && st[22:19] == 1 && ht == 340, $sformatf("VRR: refused 1, fallback: STATUS 0x%h", st));
	vrr = 0; repeat (3) @(posedge vs); gen_locks("VRR off");
	wr32(10'd17, 32'h0000_1001, 4'b0001); repeat (6) @(posedge clk); rd(10'd4, st); rd(10'd17, v);
	check(v == 1, $sformatf("GEN_CTL's byte enables: 0x%h", v));
	check(!lowlat && st[5] && st[12:11] == 0 && !st[13], $sformatf("clock alone, no chip: fallback: STATUS 0x%h", st));
	wr32(10'd17, 32'h0000_1002, 4'b0011); repeat (6) @(posedge clk); rd(10'd17, v); check(v == 32'h1002, $sformatf("GEN_CTL 0x%h", v));
	gen_locks("genlock, step 16");
	frame(297, 40, 0); repeat (2) @(posedge vs); rd(10'd4, st);
	check(!lowlat && !st[4] && !st[5] && st[13:11] == 0 && ht == 340, $sformatf("vsync_adjust off live: STATUS 0x%h", st));
	rd(10'd29, v); check(v == 3, $sformatf("GEN_COUNT 0x%h: three locks since the last new setting, none lost", v));
	wr32(10'd17, 32'd1, 4'hF); @(negedge clk) rst = 1; repeat (4) @(posedge clk); rst = 0; rd(10'd17, v); check(v == 0, "GEN_CTL's reset value: auto");
`else
	rd(10'd4, st); check(st[6] && st[7], $sformatf("the chip usable: STATUS 0x%h", st));
	frame(297, 20, 1); repeat (4) @(posedge clk); rd(10'd4, st); rd(10'd20, v);
	check(st[3] && lowlat && st[12:11] == 1 && !st[5] && !st[13] && v[31], $sformatf("auto with a chip: the clock's way, as before: STATUS 0x%h VADJ 0x%h", st, v));
	repeat (40) @(posedge vs); rd(10'd24, v); check(v != 209708800 && ht == 340, $sformatf("its loop moves the clock (X %0d), not the lines", v));
	wr32(10'd17, 32'd2, 4'hF); repeat (4) @(posedge clk); rd(10'd4, st); rd(10'd24, v);
	check(!lowlat && st[12:11] == 2 && v == 209708800, $sformatf("genlock asked: three buffers, the clock's goal nominal: STATUS 0x%h X %0d", st, v));
	gen_locks("genlock with a chip");
	rd(10'd4, st); check(st[9] && st[7], $sformatf("V16 is back at nominal: STATUS 0x%h", st));
	wr32(10'd17, 32'd0, 4'hF); repeat (4) @(posedge clk); rd(10'd4, st);
	check(st[3] && lowlat && st[12:11] == 1, $sformatf("auto again: the clock's way: STATUS 0x%h", st));
	repeat (2) @(posedge vs); check(ht == 340, "and the mode's lines");
	wr32(10'd64 + 10'd40, 32'd1, 4'hF); repeat (4) @(posedge clk); rd(10'd4, st);
	check(!st[7] && !lowlat && st[12:11] == 2 && !st[5], $sformatf("the chip off: Genlock takes over: STATUS 0x%h", st));
	#(60_000_000); rd(10'd4, st); check(st[13] && lowlat, $sformatf("and locks: STATUS 0x%h", st));
	check(si.bad == 0 && si.act_w == 0 && si.ro_w == 0 && si.perr == 0, "the chip's model saw no rule broken");
`endif
	check(nbad == 0, $sformatf("never one buffer without a lock (%0d cycles)", nbad));
	if (fails == 0) $display("PASS pclk_gen_tb: %0d checks", checks);
	else $display("FAIL pclk_gen_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
