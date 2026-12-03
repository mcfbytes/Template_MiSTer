// SPDX-License-Identifier: GPL-3.0-or-later
// The probes' small units (tb/probe/run.sh): probe_clksel over six phases of one clock (+case=clksel: every switch,
// in order and at random times, leaves no pulse shorter than half a period, one enable at a time, the output the
// selected input), and probe_io's control word and publication (+case=io). One verdict line: "PROBE UNIT <case>: ...".
`timescale 1ns/1ps
module units_tb;

reg clk = 0;
always #4.4 clk = ~clk;      // 113.6 MHz
reg rst = 1;
reg [8*16-1:0] cs = "clksel";
integer fails = 0;
reg [8*80-1:0] why = "";
task fail(input [8*80-1:0] w); begin if (fails == 0) why = w; fails = fails + 1; $display("  check failed: %0s", w); end endtask

// ---- probe_clksel: clk's six copies 7.7, 0, 1.1, 2.2, 3.3 and 4.4 ns late (-45 to 180 degrees)
reg  [5:0] ph = 6'd0;
always @(clk) begin ph[0] <= #7.7 clk; ph[1] <= clk; ph[2] <= #1.1 clk; ph[3] <= #2.2 clk; ph[4] <= #3.3 clk; ph[5] <= #4.4 clk; end
reg  [2:0] sel = 3'd3;
wire       cko;
wire [5:0] en;
probe_clksel #(.N(6), .DEF(3)) csel(.clk(clk), .rst(rst), .sel(sel), .clk_in(ph), .clk_out(cko), .en(en));
integer  short = 0, multi = 0, wrong = 0;
realtime t_e = -1.0;
always @(cko) begin
	if (t_e >= 0.0 && $realtime - t_e < 4.3) begin
		short = short + 1;
		if (short <= 3) $display("  %0t a %0.3f ns pulse", $time, $realtime - t_e);
	end
	t_e = $realtime;
end
always @(csel.r2) if ((csel.r2 & (csel.r2 - 6'd1)) != 0) multi = multi + 1;
// once settled the output is the selected copy: sample just after each of its rising edges
task settle_check(input [2:0] k);
	integer g;
	begin
		sel <= k;
		g = 0;
		while (en != (6'd1 << k) && g < 200) begin @(posedge clk); g = g + 1; end
		if (en != (6'd1 << k)) fail("the enable never followed sel");
		repeat (8) @(posedge clk);
		repeat (4) begin @(posedge ph[k]); #0.05 if (cko !== 1'b1) wrong = wrong + 1; @(negedge ph[k]); #0.05 if (cko !== 1'b0) wrong = wrong + 1; end
	end
endtask

// ---- probe_io
reg  [31:0] j0 = 0, j1 = 0, j2 = 0, j3 = 0, j4 = 0, j5 = 0;
wire        io_go;
wire  [7:0] io_cmd, io_seq, pidx;
wire [159:0] io_args;
wire [127:0] st_in;
wire        st_set;
probe_io #(.PROBE_ID(8'h51), .PUB_LOG2(6), .SETTLE(20)) pio(.clk(clk), .rst(rst), .j0(j0), .j1(j1), .j2(j2), .j3(j3),
	.j4(j4), .j5(j5), .go(io_go), .go_cmd(io_cmd), .go_seq(io_seq), .args(io_args), .page_idx(pidx),
	.page_data({8'hC0, pidx, 16'h0003, 8'hB0, pidx, 16'h0002, 8'hA0, pidx, 16'h0001}),
	.status_in(st_in), .status_set(st_set));
integer gos = 0;
always @(posedge clk) if (io_go) gos = gos + 1;
// hps_io's edge: the word it would take
reg st_old = 0;
reg [127:0] taken;
integer takes = 0;
always @(posedge clk) begin st_old <= st_set; if (!st_old && st_set) begin taken <= st_in; takes = takes + 1; end end

initial begin
	if (!$value$plusargs("case=%s", cs)) cs = "clksel";
	repeat (4) @(posedge clk);
	rst <= 0;
	repeat (10) @(posedge clk);
	if (cs == "clksel") begin : cs_blk
		integer k, r;
		begin : rs integer g; g = 0; while (en != 6'b001000 && g < 50) begin @(posedge clk); g = g + 1; end end
		if (en != 6'b001000) fail("after reset: input 3");
		for (k = 0; k < 6; k = k + 1) settle_check(k[2:0]);
		settle_check(3'd0); settle_check(3'd5); settle_check(3'd1);
		// sel changing at random times, faster than a switch completes
		for (k = 0; k < 200; k = k + 1) begin
			r = $urandom % 23;
			repeat (r) @(posedge clk);
			#($urandom % 9) sel <= $urandom % 6;
		end
		settle_check(3'd3);
		sel <= 3'd7; repeat (20) @(posedge clk);
		if (en != 6'b001000) fail("an out-of-range sel: input DEF");
		if (short != 0) fail("a pulse shorter than half a period at clk_out");
		if (multi != 0) fail("two enables at once");
		if (wrong != 0) fail("clk_out is not the selected input");
	end
	else if (cs == "io") begin
		// a wrong key: nothing
		j1 <= 32'h1111; j0 <= 32'h5A_01_01_03;
		repeat (100) @(posedge clk);
		if (gos != 0) fail("a word with the wrong key started a run");
		// arguments first, then the control word with a new seq: one go, its args, its command
		j1 <= 32'hA1; j2 <= 32'hA2; j3 <= 32'hA3; j4 <= 32'hA4; j5 <= 32'hA5;
		@(posedge clk) j0 <= 32'hA5_03_07_02;
		repeat (100) @(posedge clk);
		if (gos != 1) fail("one go per seq");
		if (io_cmd != 8'h03 || io_seq != 8'h07) fail("command and seq");
		if (io_args !== {32'hA5, 32'hA4, 32'hA3, 32'hA2, 32'hA1}) fail("arguments");
		// the same seq again: nothing; a page change alone: no go, a new page published
		j0 <= 32'hA5_03_07_04;
		repeat (300) @(posedge clk);
		if (gos != 1) fail("an unchanged seq started a run");
		if (taken[7:0] != 8'h04 || taken[31:24] != 8'h51) fail("word 0: page and probe id");
		if (taken[127:32] !== {8'hC0, 8'h04, 16'h0003, 8'hB0, 8'h04, 16'h0002, 8'hA0, 8'h04, 16'h0001}) fail("words 1-3");
		if (takes < 3) fail("published periodically");
		// a later arg store that races the control word: SETTLE covers it
		@(posedge clk) j0 <= 32'hA5_01_08_00;
		repeat (5) @(posedge clk) j2 <= 32'hB2;
		repeat (100) @(posedge clk);
		if (gos != 2 || io_args[63:32] != 32'hB2) fail("an argument landing after the seq inside SETTLE is taken");
	end
	else fail("unknown case");
	if (fails == 0) $display("PROBE UNIT %0s: PASS", cs);
	else $display("PROBE UNIT %0s: FAIL (%0s)", cs, why);
	$finish;
end
initial begin #20_000_000; $display("PROBE UNIT %0s: FAIL (timeout)", cs); $finish; end

endmodule
