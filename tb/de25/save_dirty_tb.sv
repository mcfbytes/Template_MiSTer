// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/save_dirty.sh's bench: hps_io's save_idle to SAVE_STAT, through the real hps_io, de25_save_dirty and lw_gp.
// A game writes a small save memory at random; a host does what docs/DE25.md tells it: read SAVE_STAT, and only if it
// may have changed store 1, read it back, then copy the memory. The judge: whenever the host is told "unchanged" and
// no write is younger than the stated delay, its copy equals the memory. SD_UNPREP: the core leaves save_idle open.
// SD_MEM2: the memory is on a clock of its own, through de25_save_wr. Plusargs: hs, hb, hm half periods in ps
// (clk_sys, clk, clk_mem), seed, ops.
`timescale 1ps/1ps
`include "de25_map.vh"
module save_dirty_tb;

integer hs = 10000, hb = 10000, hm = 5000, seed = 1, ops = 1500;
integer fails = 0, checks = 0;
reg clk_sys = 0, clk = 0, clk_mem = 0, sys_run = 0;
initial begin
	if ($value$plusargs("hs=%d", hs)) ; if ($value$plusargs("hb=%d", hb)) ; if ($value$plusargs("hm=%d", hm)) ;
	if ($value$plusargs("lw_seed=%d", seed)) ; if ($value$plusargs("ops=%d", ops)) ;
	fork
		begin #1234 forever begin #hs; if (sys_run || clk_sys) clk_sys = ~clk_sys; end end
		begin #77 forever #hb clk = ~clk; end
		begin #3456 forever #hm clk_mem = ~clk_mem; end
	join
end
function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction
task check(input ok, input string what);
	begin
		checks = checks + 1;
		if (ok !== 1'b1) begin fails = fails + 1; $display("FAIL %s at %0t", what, $time); if (fails == 8) $finish; end
	end
endtask

// the save memory and the game's side of it
`ifdef SD_MEM2
wire clk_w = clk_mem;
`else
wire clk_w = clk_sys;
`endif
reg  [15:0] ram [0:15];
reg  [15:0] file [0:15];
reg         we = 0;
reg   [3:0] wa = 0;
reg  [15:0] wd = 0;
reg         play = 0;
time        t_wr = 0;
integer     n_wr = 0, gap = 0, i;
initial for (i = 0; i < 16; i = i + 1) begin ram[i] = 0; file[i] = 16'hFFFF; end
always @(posedge clk_w) begin
	if (we) begin ram[wa] <= wd; t_wr = $time; n_wr = n_wr + 1; end
	we <= 0;
	if (play) begin
		if (gap == 0) begin
			we <= 1; wa <= rnd(16); wd <= $random(seed);
			case (rnd(4)) 0: gap = 0; 1: gap = rnd(6); 2: gap = rnd(40); default: gap = 100 + rnd(400); endcase
		end
		else gap = gap - 1;
	end
end
`ifdef SD_MEM2
wire save_idle;
de25_save_wr save_wr(.clk_mem(clk_mem), .wr(we), .clk_sys(clk_sys), .save_idle(save_idle));
`else
wire save_idle = ~we;
`endif

// hps_io on its bus; a bit nothing drives reads 0, as in synthesis
wire [383:0] bus;
assign (weak0, weak1) bus[383:46] = 338'd0;
reg         io_strobe = 0, io_enable = 0;
reg  [15:0] io_din = 0;
assign bus[35:33] = {1'b0, io_enable, io_strobe};
assign bus[31:16] = io_din;
wire [35:0] ext;
assign ext[32] = 1'b0;
wire [127:0] status;
wire   [0:0] img_mounted;
hps_io #(.CONF_STR("SAV;;")) hps_io
(
	.clk_sys(clk_sys), .HPS_BUS(bus), .EXT_BUS(ext), .status(status), .img_mounted(img_mounted), .sd_rd(1'b0), .sd_wr(1'b0)
`ifndef SD_UNPREP
	, .save_idle(save_idle)
`endif
);
task link2(input [15:0] c, input [15:0] d);
	begin
		@(negedge clk_sys) io_enable = 1; io_din = c; io_strobe = 1; @(negedge clk_sys) io_strobe = 0;
		repeat (2) @(negedge clk_sys); io_din = d; io_strobe = 1; @(negedge clk_sys) io_strobe = 0;
		repeat (2) @(negedge clk_sys); io_enable = 0; repeat (2) @(negedge clk_sys);
	end
endtask

// the shell: its register bus driven directly
reg         rst = 1, rst_sys = 1;
reg  [20:0] raddr = 0, waddr = 0;
reg         lw_write = 0;
reg  [31:0] wdata = 0;
wire [31:0] rdata;
wire  [1:0] stat;
wire        clr;
time        t_clr = 0;
integer     n_close = 0;
always @(posedge clk) if (clr) t_clr = $time;
de25_save_dirty dut(.clk_sys(clk_sys), .rst_sys(rst_sys), .quiet(bus[383]), .clk(clk), .rst(rst), .clr(clr), .stat(stat));
/* verilator lint_off PINCONNECTEMPTY */
lw_gp gp
(
	.clk(clk), .rst(rst), .lw_hrst(1'b0), .lw_raddr(raddr), .bus_rdata(rdata), .win_rdata(32'd0), .lw_waddr(waddr),
	.lw_write(lw_write), .lw_wburst(1'b0), .lw_wdata(wdata), .lw_be(4'hF), .win_write(), .win_wburst(), .released(~rst),
	.fabric_release(), .gp_out(), .clk_sys(clk_sys), .rst_sys(1'b0), .gp_out_sys(), .gp_in(32'd0), .gp_in_lw(32'd0),
	.core_magic(32'd0), .ddr_run(), .ddr_idle(1'b1), .ddr_stat(32'd0), .cram(2'd0), .cram_stat(32'd0), .cram_clr(),
	.save_stat(stat), .save_clr(clr)
);
/* verilator lint_on PINCONNECTEMPTY */
task rd(output [31:0] d);
	begin @(negedge clk) raddr = {`DE25_SHELL_PAGE, `DE25_SH_SAVE_STAT}; @(posedge clk) d = rdata; end
endtask
task store1;
	begin
		@(negedge clk) waddr = {`DE25_SHELL_PAGE, `DE25_SH_SAVE_STAT}; wdata = 1; lw_write = 1;
		@(negedge clk) lw_write = 0;
	end
endtask

// the stated delay, write to report: 7 clk_sys and 5 clk cycles, twice (an event behind another), and de25_save_wr's
time lag;
integer n_same = 0, n_judged = 0, n_fetch = 0, n_mid = 0, w0;
reg [31:0] s;
task settle; begin #(lag * 2); end endtask
task judge(input string what);
	integer a, bad;
	begin
		bad = 0;
		for (a = 0; a < 16; a = a + 1) if (file[a] !== ram[a]) bad = bad + 1;
		check(bad == 0, what);
	end
endtask
task host_step;    // one poll
	integer a;
	begin
		rd(s);
		check(s[31:2] == 0 && (s[1:0] == 2'b10 || s[1:0] == 2'b11), "a prepared core reads known");
		if (s[1:0] == 2'b10) begin
			n_same = n_same + 1;
			if ($time > t_wr + lag) begin n_judged = n_judged + 1; judge("told unchanged, but the copy differs from the memory"); end
		end
		else begin
			store1; rd(s);
			n_fetch = n_fetch + 1; w0 = n_wr;
			for (a = 0; a < 16; a = a + 1) begin repeat (1 + rnd(4)) @(posedge clk); file[a] = ram[a]; end
			if (n_wr != w0) n_mid = n_mid + 1;
		end
	end
endtask
task quiet_then_same(input string what);   // no writes: at most two more fetches, then "unchanged" for good
	begin
		play = 0; settle; repeat (3) begin host_step; settle; end
		rd(s); check(s == 32'd2, what); judge(what);
	end
endtask
task one_write(input [15:0] v);
	begin @(negedge clk_w) force we = 1'b1; force wd = v; @(negedge clk_w) release we; release wd; we = 1'b0; end
endtask

integer k;
initial begin
	#10;
	lag = 2 * (2 * hs * 8 + 2 * hb * 6);
`ifdef SD_MEM2
	lag = lag + 2 * (2 * hm * 8 + 2 * hs * 6);
`endif
	repeat (5) @(negedge clk); rst = 0;
	rd(s); check(s == 32'd1, "before the core's clock runs: not known, changed");
	store1; rd(s); check(s == 32'd1, "a clear before the core's clock runs shows nothing");
	repeat (200) @(posedge clk);
	sys_run = 1; repeat (4) @(posedge clk_sys); #1 rst_sys = 0;
	settle;
`ifdef SD_UNPREP
	check(bus[383] !== 1'b1, "save_idle open: HPS_BUS[383] is not 1");
	play = 1;
	for (k = 0; k < ops; k = k + 1) begin
		if (rnd(3) == 0) store1;
		rd(s); check(s == 32'd1, "an unprepared core is never known, never unchanged");
	end
	link2(16'h1c, 16'd1); settle; rd(s); check(s == 32'd1, "an unprepared core after a mount");
`else
	rd(s); check(s == 32'd3, "after the core load: known, changed");
	quiet_then_same("the first fetch, then unchanged");

	// single writes at every distance from the clear and through the fetch
	for (k = 0; k < ops / 4; k = k + 1) begin
		one_write($random(seed)); settle;
		fork
			host_step;
			begin #(rnd(2 * hs + 60 * hb)); one_write($random(seed)); end
		join
		settle; host_step; settle;
		rd(s); check(s == 32'd2, "one write, one or two fetches, then unchanged");
		judge("single writes around the clear");
	end

	// a write just after a clear that came soon after the last write's report: the crossing is still ending
	for (k = 0; k < ops * 4 / 5; k = k + 1) begin
		one_write($random(seed)); for (i = 0; i < 1000 && !stat[0]; i = i + 1) @(posedge clk);
		#(rnd(12 * hs + 20 * hb));
		fork
			#(rnd(4 * hs)) store1;
			#(rnd(8 * hs)) one_write($random(seed));
		join
		settle; rd(s);
		if (t_wr >= t_clr) begin n_close = n_close + 1; check(s == 32'd3, "a write after a clear, the crossing still busy, is reported"); end
		store1; settle;
	end
	one_write(16'h3333); settle;    // those clears had no fetch: the copy is old, so the host must be sent again

	play = 1;
	for (k = 0; k < ops; k = k + 1) begin
		if (rnd(8) == 0) begin play = 0; settle; end
		host_step; play = 1;
		#(rnd(lag));
	end
	quiet_then_same("after the random game");

	// the core's own reset (status bit 0): changes neither state, and a write during it counts
	link2(16'h1e, 16'd1); check(status[0], "the core reset is on"); settle; rd(s); check(s == 32'd2, "a core reset, unchanged stays");
	one_write(16'h1111); settle; rd(s); check(s == 32'd3, "a write in a core reset is reported");
	link2(16'h1e, 16'd0); settle; rd(s); check(s == 32'd3, "a core reset does not clear it");
	quiet_then_same("after the core reset");

	// a mount: the core will load a save
	link2(16'h1c, 16'd1); settle; rd(s); check(s == 32'd3, "a mount counts as a change");
	quiet_then_same("after the mount");

`ifndef SD_MEM2
	// clk_sys stops with a report on its way
	one_write(16'h2222); sys_run = 0; #(lag * 4); store1; sys_run = 1; settle; rd(s);
	check(s == 32'd3 || file[0] === ram[0], "a write as clk_sys stops is reported when it runs");
	quiet_then_same("after the stop");
`endif

	// a warm reboot of the shell: a clean state reads not known, then known and changed
	@(negedge clk) rst = 1; #1 rst_sys = 1; repeat (6) @(negedge clk); rst = 0;
	rd(s); check(s == 32'd1, "a warm reboot: not known, changed");
	repeat (4) @(posedge clk_sys); #1 rst_sys = 0; settle;
	rd(s); check(s == 32'd3, "after a warm reboot: known, changed");
	quiet_then_same("after the warm reboot");

	check(n_close > ops / 15 && n_judged > ops / 20 && n_mid >= (hs > 10 * hb ? 0 : ops / 20) && n_fetch > ops / 10, "coverage: too few unchanged answers, fetches or writes in a fetch");
`endif
	$display("save_dirty_tb: %0d checks, %0d writes, %0d fetches (%0d with a write inside), %0d unchanged answers, %0d judged",
	         checks, n_wr, n_fetch, n_mid, n_same, n_judged);
	if (fails == 0) $display("PASS"); else $display("FAIL: %0d of %0d checks", fails, checks);
	$finish;
end
initial begin #(64'd400_000_000_000); $display("FAIL timeout"); $finish; end
endmodule
