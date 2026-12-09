// SPDX-License-Identifier: GPL-3.0-or-later
// de25_pin_scan against synthetic clocks (probe/pinscan/README.md): counts within 1 of theory, the mux, the history,
// the sequence word and the timeout gate.
`timescale 1ps/1ps
`default_nettype none
module pin_scan_tb;
localparam integer N = 7, G = 14, TMO = 17;
localparam integer TCLK = 10000;                 // V16 at 100 MHz, so its own count is 2x the gate's REF cycles
reg clk = 0, rst = 1;
always #(TCLK/2) clk = ~clk;
reg  [N-1:0] pins = 0;
reg  ref_on = 1;
// periods in ps: REF 50 MHz, 125 MHz, 50 MHz +100 ppm slow, 33.333 MHz, static, chatter, 200 MHz
localparam integer P0 = 20000, P1 = 8000, P2 = 20002, P3 = 30000, P6 = 5000;
initial begin #3000; forever begin #(P0/2); if (ref_on) pins[0] = ~pins[0]; end end
initial begin #1100; forever #(P1/2) pins[1] = ~pins[1]; end
initial begin #700;  forever #(P2/2) pins[2] = ~pins[2]; end
initial begin #2900; forever #(P3/2) pins[3] = ~pins[3]; end
initial begin #4100; forever #(P6/2) pins[6] = ~pins[6]; end
integer seed = 7;
initial forever begin #($urandom(seed) % 900000 + 1000); pins[5] = ~pins[5]; end

reg [5:0] rword = 0, wword = 0; reg wr = 0; reg [31:0] wdata = 0; wire [31:0] rdata;
de25_pin_scan #(.N(N), .REF(0), .GATE_LOG2(G), .TMO_LOG2(TMO)) dut(.clk(clk), .rst(rst), .pins(pins), .rword(rword),
	.rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(4'hF));

integer fails = 0, checks = 0;
task automatic rd(input [5:0] w, output [31:0] v); begin @(negedge clk); rword = w; #1; v = rdata; end endtask
task automatic wsel(input integer s); begin @(negedge clk); wword = 4; wdata = s; wr = 1; @(negedge clk); wr = 0; end endtask
task automatic expect_near(input integer ch, input integer got, input real want);
	begin
		checks = checks + 1;
		if (got < want - 1.0001 || got > want + 1.0001) begin
			fails = fails + 1; $display("FAIL ch %0d: count %0d, expected %0.3f +-1", ch, got, want);
		end else $display("ok   ch %0d: count %0d, expected %0.3f", ch, got, want);
	end
endtask
task automatic expect_eq(input [255:0] what, input integer got, input integer want);
	begin
		checks = checks + 1;
		if (got !== want) begin fails = fails + 1; $display("FAIL %0s: %0d, expected %0d", what, got, want); end
	end
endtask
task automatic wait_seq(input integer n); reg [31:0] s; begin s = 0; while (s < n) rd(2, s); end endtask

real gate_ps, want[0:N];
reg [31:0] v, v1, v2;
integer c, k;
initial begin
	repeat (20) @(posedge clk); rst = 0;
	rd(0, v); expect_eq("MAGIC", v, 32'h5053434E);
	rd(1, v); expect_eq("INFO", v, 32'h01080000 + G);
	gate_ps = (2.0 ** G) * P0;
	want[0] = (2.0 ** G) / 16; want[1] = gate_ps / P1 / 16; want[2] = gate_ps / P2 / 16; want[3] = gate_ps / P3 / 16;
	want[4] = 0; want[6] = gate_ps / P6 / 16; want[N] = gate_ps / TCLK;
	wait_seq(4);                                   // the first gate starts mid-period: skip it, then three full ones
	for (c = 0; c <= N; c = c + 1) begin
		if (c != 5) begin
		wsel(c);
		rd(4, v); expect_eq("SEL", v, c);
		for (k = 5; k <= 7; k = k + 1) begin rd(k[5:0], v); expect_near(c, v, want[c]); end
		if (c == 0) for (k = 5; k <= 7; k = k + 1) begin rd(k[5:0], v); expect_eq("REF count exact", v, 1 << (G - 4)); end
		end
	end
	wsel(5); rd(5, v); rd(6, v1); rd(7, v2);
	$display("info ch 5 (chatter): %0d %0d %0d", v, v1, v2);
	wsel(100); rd(5, v); expect_eq("SEL out of range reads channel 0", v, 1 << (G - 4));
	// the history shifts: h1 now equals the old h0 after one more gate
	wsel(1); rd(2, v); rd(5, v1); wait_seq(v + 1); rd(6, v2); expect_eq("history shift", v2, v1);
	rd(3, v); expect_eq("no timeout yet", v, 0);
	// REF stops: gates end on the timeout
	ref_on = 0; rd(2, v); wait_seq(v + 2);
	rd(3, v); expect_eq("timeout flags", v, 3);
	wsel(N); rd(5, v); expect_eq("V16 count in a timeout gate", v, 1 << TMO);
	ref_on = 1; rd(2, v); wait_seq(v + 3);
	rd(3, v); expect_eq("timeout clears, sticky stays", v, 2);
	wsel(0); rd(5, v); expect_eq("REF exact after recovery", v, 1 << (G - 4));
	if (fails == 0) $display("PASS pin_scan_tb: %0d checks", checks);
	else $display("FAIL pin_scan_tb: %0d of %0d checks", fails, checks);
	$finish;
end
endmodule
