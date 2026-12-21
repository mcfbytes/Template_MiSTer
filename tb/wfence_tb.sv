// SPDX-License-Identifier: GPL-3.0-or-later
// Arm WD of tb/run.sh: the WORDS fence on ring 1 (docs/LW_BRIDGE.md "WORDS block"): hps_ocram_fplay answers a frame's
// last word, so C_IDX[1] is stored, only after a full WORDS sweep, so an LW read then sees every mirror the record
// changed. A sink counts the frame's words (each strobe holds the wait 8 cycles); role 5 reads its registered count.
`timescale 1ns/1ps
`default_nettype none
module wfence_tb;
parameter integer N = 8;
parameter integer GAP = 5;
parameter integer SEED = 1;
integer seed = SEED;
reg clk = 0, clk_sys = 0;
always #5 clk = ~clk;                   // clk_100m: the LW side and the walker
always #17.6 clk_sys = ~clk_sys;

// the sink: each strobe holds the wait for 8 cycles, then the word lands
reg  [15:0] cnt = 0, cnt_m = 0;         // the core's count and its registered mirror
reg   [3:0] sw = 0;
wire        strobe, own, hold;
wire  [3:0] sel;
wire [15:0] din;
always @(posedge clk_sys) begin
	if (strobe) sw <= 4'd8;
	else if (sw != 0) begin sw <= sw - 4'd1; if (sw == 4'd1) cnt <= cnt + 16'd1; end
	cnt_m <= cnt;
end
wire l_wait = sw != 0;

reg         w_v = 0, w_head = 0;
reg  [31:0] w_d = 0;
wire        a_go, rest, tick;
hps_ocram_fplay #(.GAP(GAP), .WN(N)) player
(
	.clk_sys(clk_sys), .w_tick(tick), .hen_s(1'b1), .w_v(w_v), .w_head(w_head), .w_d(w_d), .a_go(a_go), .a_d(),
	.rest(rest), .l_dout(16'd0), .l_busy(1'b0), .l_wait(l_wait), .own(own), .hold(hold), .sel(sel), .strobe(strobe),
	.din(din)
);

reg  [32*N-1:0] role, rd;
integer i;
initial for (i = 0; i < N; i = i + 1) role[32 * i +: 32] = {16'h0000, 16'h0010 + i[15:0]};
always @(*) begin
	for (i = 0; i < N; i = i + 1) rd[32 * i +: 32] = 32'hC0DE_0000 + i;
	rd[32 * 5 +: 32] = {16'd0, cnt_m};
end
reg   [7:0] raddr = 8'h94;
wire [31:0] rdata;
lw_words #(.N(N)) words
(
	.clk(clk), .raddr(raddr), .rdata(rdata), .waddr(6'd0), .wsel(1'b0), .write(1'b0), .wdata(32'd0), .be(4'h0),
	.role(role), .clk_sys(clk_sys), .rd(rd), .we(), .wi(), .wd(), .tick(tick)
);

integer errors = 0, recs = 0, stale = 0, lat, lat_max = 0, lat_min = 1 << 30;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask

// the tail store as the walker makes it: the last answer crosses to clk, then the HPS's LW read follows at once
reg  last = 0, go_q = 0, go_s1 = 0, go_s2 = 0, go_s3 = 0;
reg [15:0] want;
always @(posedge clk_sys) go_q <= a_go && last;
always @(posedge clk) begin
	go_s1 <= go_q; go_s2 <= go_s1; go_s3 <= go_s2;
	if (go_s2 && !go_s3) begin
		recs = recs + 1;
		if (rdata[15:0] !== want) begin
			stale = stale + 1;
			if (stale <= 4) fail($sformatf("record %0d: WORDS read %0d after C_IDX[1], the record left %0d", recs, rdata[15:0], want));
		end
	end
end
// the fence's cost: from the select's drop to the last answer
integer since = -1;
reg sel_d = 0;
always @(posedge clk_sys) begin
	sel_d <= sel[0];
	if (sel_d && !sel[0]) since = 0; else if (since >= 0) since = since + 1;
	if (a_go && last && since >= 0) begin
		if (since > lat_max) lat_max = since;
		if (since < lat_min) lat_min = since;
		since = -1;
	end
end

task automatic entry(input bit head, input [31:0] d); begin
	@(negedge clk_sys); w_v = 1; w_head = head; w_d = d;
	@(negedge clk_sys); w_v = 0;
	while (!a_go) @(negedge clk_sys);
	@(posedge clk_sys); #1;
end endtask

integer r, k, n;
initial begin
	repeat (20) @(posedge clk_sys);
	for (r = 0; r < 300; r = r + 1) begin
		n = 1 + ($random(seed) & 15);
		entry(1'b1, {8'h30, 8'h00, 2'd0, n[13:0]});
		for (k = 0; k < n; k = k + 1) begin
			last = k == n - 1;
			if (last) want = cnt + 2 * n - 2 * k;
			entry(1'b0, $random(seed));
		end
		repeat (1 + ($random(seed) & 31)) @(negedge clk_sys);
		last = 0;
	end
	repeat (100) @(posedge clk_sys);
	$display("wfence_tb: %0d records, %0d stale WORDS reads, fence %0d-%0d clk_sys cycles after the select's drop (%0d roles)",
		recs, stale, lat_min, lat_max, N);
	if (recs != 300) fail($sformatf("%0d records checked", recs));
	if (lat_max > (N + 1) * 6 + 4) fail($sformatf("the fence took %0d cycles", lat_max));
	if (!rest) fail("the player is not at rest");
	if (errors == 0) $display("PASSED: wfence_tb, %0d records", recs); else $display("FAILED: wfence_tb, %0d errors", errors);
	$finish;
end
initial begin #(64'd50_000_000); $display("FAIL wfence_tb: timeout"); $display("FAILED: wfence_tb, timeout"); $finish; end
endmodule
`default_nettype wire
