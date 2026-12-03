// SPDX-License-Identifier: GPL-3.0-or-later
// The probes' small units (tb/probe/run.sh): probe_dps against an IOPLL phase-shift model (+case=dps, dps_high,
// dps_low), and probe_io's control word and publication (+case=io). One verdict line: "PROBE UNIT <case>: ...".
`timescale 1ns/1ps
module units_tb;

reg clk = 0, scan = 0;
always #4.4 clk = ~clk;      // 113.6 MHz
always #10 scan = ~scan;     // 50 MHz
reg rst = 1, rst_s = 1;
reg [8*16-1:0] cs = "dps";
integer fails = 0;
reg [8*80-1:0] why = "";
task fail(input [8*80-1:0] w); begin if (fails == 0) why = w; fails = fails + 1; $display("  check failed: %0s", w); end endtask

// ---- probe_dps and the model
reg        go = 0, updn = 1;
reg  [4:0] csel = 5'd1;
reg  [2:0] nsh = 3'd2;
wire       busy, saw_low, pen, pupdn, pdone;
wire [15:0] ops;
wire [7:0] tmo;
wire [4:0] pcs;
wire [2:0] pnum;
probe_dps #(.DONE_MAX(500)) dps(.clk(clk), .rst(rst), .req_go(go), .req_updn(updn), .req_cntsel(csel), .req_nshift(nsh),
	.busy(busy), .ops(ops), .timeouts(tmo), .saw_low(saw_low), .scanclk(scan), .rst_scan(rst_s),
	.phase_en(pen), .updn(pupdn), .cntsel(pcs), .num_phase_shifts(pnum), .phase_done(pdone));
// the model: phase_en's rise drops phase_done after 30 ns, raises it 200 ns later, and moves the phase
integer mode = 0;   // 0 normal, 1 phase_done stuck high, 2 stuck low
integer phase = 0, ens = 0;
reg done_r = 1;
assign pdone = (mode == 1) ? 1'b1 : (mode == 2) ? 1'b0 : done_r;
always @(posedge pen) begin
	ens = ens + 1;
	if (pcs != 5'd1) begin $display("  cntsel %0d", pcs); end
	#30 done_r = 0;
	#200 begin phase = pupdn ? phase + pnum : phase - pnum; done_r = 1; end
end

task dps_op(input u);
	integer g;
	begin
		@(posedge clk) begin go <= 1; updn <= u; end
		@(posedge clk) go <= 0;
		g = 0;
		@(posedge clk);
		while (busy && g < 100000) begin @(posedge clk); g = g + 1; end
		if (busy) fail("dps never finished");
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
	if (!$value$plusargs("case=%s", cs)) cs = "dps";
	if (cs == "dps_high") mode = 1;
	if (cs == "dps_low") mode = 2;
	repeat (4) @(posedge scan);
	rst <= 0; rst_s <= 0;
	repeat (10) @(posedge clk);
	if (cs == "dps" || cs == "dps_high" || cs == "dps_low") begin
		dps_op(1); dps_op(1); dps_op(1); dps_op(0);
		if (ops != 4) fail("four operations counted");
		if (mode == 0) begin
			if (phase != 4) fail("the model moved +2 +2 +2 -2");
			if (tmo != 0) fail("no timeouts");
			if (!saw_low) fail("phase_done seen low");
			if (ens != 4) fail("one phase_en rise per operation");
		end
		else if (mode == 1) begin
			if (saw_low) fail("stuck high: never low");
			if (tmo != 0) fail("stuck high: done, so no timeout");
		end
		else begin
			if (tmo != 4) fail("stuck low: four timeouts");
		end
		if (pen) fail("phase_en left high");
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
