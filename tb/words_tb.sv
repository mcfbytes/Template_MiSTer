// SPDX-License-Identifier: GPL-3.0-or-later
// Arm WD of tb/run.sh: the WORDS block in lw_sys_window (docs/LW_BRIDGE.md "WORDS block"): its directory entry,
// the role table under a host's refusal rules, mirrored reads with no side effect, write roles' stores to clk_sys
// behind the gate, latest wins; PAD K9's code set beside it. N roles; every third role (0, 3, ...) is a write role.
`timescale 1ns/1ps
`default_nettype none
module words_tb;
parameter integer N = 4;
reg clk = 0, clk_sys = 0;
always #5 clk = ~clk;                   // clk_100m
always #17.6 clk_sys = ~clk_sys;

reg  [20:0] raddr = 0, waddr = 0;
reg  [31:0] wdata = 0;
reg   [3:0] be = 4'hF;
reg         write = 0, hrst = 1, idv = 0;
wire [31:0] rdata;
wire [383:46] bus;
assign bus[375] = 1'b1;                 // hps_io's LW write arm is present: PAD listed
assign bus[376] = 1'b0;
assign bus[381:377] = 5'd0;
wire        we, tick;
wire  [3:0] wi;
wire [31:0] wd;
reg  [32*N-1:0] role, rd;
function automatic bit is_w(input integer i); is_w = (i % 3) == 0; endfunction
function automatic [31:0] desc(input integer i); desc = {7'd0, is_w(i), 8'h10 + i[7:0], 16'h0100 + i[15:0]}; endfunction
function automatic [31:0] val(input integer i, input integer k); val = 32'hA000_0000 + (k << 8) + i; endfunction
integer i;
initial for (i = 0; i < N; i = i + 1) begin role[32 * i +: 32] = desc(i); rd[32 * i +: 32] = val(i, 0); end

lw_sys_window #(.PAD_EN(1), .WORDS_N(N)) win
(
	.clk(clk), .lw_raddr(raddr), .lw_rdata(rdata), .lw_waddr(waddr), .lw_write(write), .lw_wdata(wdata), .lw_be(be),
	.lw_wburst(1'b0), .lw_hrst(hrst), .lw_freed(2'b00), .lw_idv(idv), .held(), .lines(), .clk_sys(clk_sys),
	.hps_lw(bus), .io_wide(1'b1),
	.lane_busy(1'b0), .lane_wait(1'b0), .lane_dout(16'd0), .lane_own(), .lane_hold(), .lane_sel(), .lane_strobe(),
	.lane_din(), .osd_sel(2'b00), .osd_view(1'b0), .osd_we(), .osd_addr(), .osd_byte(),
	.xsec_en(1'b0), .xsec_ack(1'b0), .xsec_wr(1'b0), .xsec_dat(16'd0), .xsec_adr(14'd0), .xsec_reset(),
	.xsec_hps_ack(), .xsec_req(), .xsec_lba(), .xsec_commit(), .xmnt_en(2'd0), .xmnt_ack(2'd0), .xmnt_hps_ack(),
	.xmnt_rd(), .xmnt_wr(), .xmnt_lba(),
	.words_role(role), .words_rd(rd), .words_we(we), .words_wi(wi), .words_wd(wd), .words_tick(tick)
);

integer errors = 0, checks = 0;
task automatic fail(input string s); begin
	errors = errors + 1;
	if (errors <= 12) $display("FAIL %s at %0t", s, $time);
end endtask
task automatic rd32(input [20:0] a, output [31:0] v); begin
	@(negedge clk); raddr = a; @(posedge clk); #1 v = rdata;
end endtask
task automatic chk(input [20:0] a, input [31:0] e, input string what); reg [31:0] v; begin
	rd32(a, v); checks = checks + 1;
	if (v !== e) fail($sformatf("%s: [%h] = %h, expected %h", what, a, v, e));
end endtask
task automatic st32(input [20:0] a, input [31:0] d, input [3:0] b); begin
	@(negedge clk); waddr = a; wdata = d; be = b; write = 1; @(negedge clk); write = 0; be = 4'hF;
end endtask

// every clk_sys store pulse, logged; the sweep's launches counted
integer nwe = 0, nt = 0;
reg  [3:0] log_i [0:255];
reg [31:0] log_d [0:255];
always @(posedge clk_sys) begin
	if (we === 1'b1) begin
		if (nwe < 256) begin log_i[nwe] = wi; log_d[nwe] = wd; end
		nwe = nwe + 1;
	end
	if (tick === 1'b1) nt = nt + 1;
end

localparam [20:0] W = 21'h40000, DIR = W, E0 = W + 21'h40, WB = W + 21'h01000;

// a host's refusal rules (docs/LW_BRIDGE.md): the count fits the block; each offset 4-aligned, past the table, inside
// the block; no {use, protocol} named twice; the descriptor's reserved bits 0
task automatic host_rules; reg [31:0] c, d, o, dj; integer a, b; begin
	rd32(WB, c); checks = checks + 1;
	if (c > 31 || 4 + 8 * c > 32'h100) fail($sformatf("a host refuses: count %0d", c));
	for (a = 0; a < c && a < 31; a = a + 1) begin
		rd32(WB + 4 + 8 * a, d); rd32(WB + 8 + 8 * a, o); checks = checks + 1;
		if (o[1:0] != 2'd0 || o < 4 + 8 * c || o >= 32'h100 || d[31:25] != 7'd0)
			fail($sformatf("a host refuses role %0d: descriptor %h offset %h", a, d, o));
		for (b = 0; b < a; b = b + 1) begin
			rd32(WB + 4 + 8 * b, dj);
			if (dj[23:0] == d[23:0]) fail($sformatf("a host refuses: roles %0d and %0d are both %h", b, a, d[23:0]));
		end
	end
end endtask

integer k, base, r, fw, sw;
real t0, lat, lat_max = 0.0;
reg [31:0] v;
initial begin
	// the first read role and the last write role
	r = -1; for (i = 0; i < N; i = i + 1) if (!is_w(i) && r < 0) r = i;
	fw = 0; sw = -1; for (i = 0; i < N; i = i + 1) if (is_w(i)) sw = i;
	repeat (8) @(posedge clk); hrst = 0; repeat (8) @(posedge clk);
	// the directory: PAD (entry 0) then WORDS (entry 1), count 2
	chk(DIR + 21'h0C, 32'd2, "COUNT");
	chk(E0 + 21'h80 + 21'h00, 32'd6, "WORDS KIND");
	chk(E0 + 21'h80 + 21'h04, 32'h0002_0000, "WORDS VERSION");
	chk(E0 + 21'h80 + 21'h08, 32'h0000_1000, "WORDS OFFSET");
	chk(E0 + 21'h80 + 21'h0C, 32'h0000_0100, "WORDS SIZE");
	chk(E0 + 21'h80 + 21'h10, 32'd0, "WORDS CAUSE");
	chk(E0 + 21'h80 + 21'h14, 32'd0, "WORDS LINE");
	chk(E0 + 21'h80 + 21'h20, 32'd0, "WORDS K0");
	chk(E0 + 21'h80 + 21'h44, 32'd0, "WORDS K9");
`ifdef MISTER_LW_KBM_CODES
	chk(E0 + 21'h44, 32'h0000_0002, "PAD K9 (code set 1 in bits 2:1)");
`else
	chk(E0 + 21'h44, 32'h0000_0000, "PAD K9");
`endif
	// the role table: the refusal rules on what a host reads, then the descriptors and offsets
	host_rules;
	chk(WB, N, "count");
	for (i = 0; i < N; i = i + 1) begin
		chk(WB + 4 + 8 * i, desc(i), $sformatf("descriptor %0d", i));
		chk(WB + 8 + 8 * i, 32'h80 + 4 * i, $sformatf("offset %0d", i));
	end
	if (N < 15) chk(WB + 4 + 8 * N, 32'd0, "past the table");
	chk(WB + 21'h7C, 32'd0, "the table's last word");
	// mirrors: a read role shows the core's value after one sweep; a write role reads 0
	repeat (N * 30 + 20) @(posedge clk);
	for (i = 0; i < N; i = i + 1)
		chk(WB + 21'h80 + 4 * i, is_w(i) ? 32'd0 : val(i, 0), $sformatf("role %0d's word", i));
	if (N < 15) chk(WB + 21'h80 + 4 * N, 32'd0, "past the roles");
	chk(WB + 21'hFC, 32'd0, "the block's last word");
	chk(W + 21'h01100, 32'hDEADBEEF, "outside the block");
	// a read role changes on clk_sys: the mirror follows within a sweep, and reads cause no store
	if (r >= 0) for (k = 1; k <= 20; k = k + 1) begin
		@(negedge clk_sys); rd[32 * r +: 32] = val(r, k);
		base = nwe; t0 = $realtime;
		rd32(WB + 21'h80 + 4 * r, v);
		while (v !== val(r, k) && $realtime - t0 < 20000.0) rd32(WB + 21'h80 + 4 * r, v);
		lat = $realtime - t0; if (lat > lat_max) lat_max = lat;
		checks = checks + 1;
		if (v !== val(r, k)) fail($sformatf("role %0d's mirror %h, expected %h", r, v, val(r, k)));
		// the bound: one sweep, N handshakes of at most 6 clk_sys cycles
		if (lat > N * 6 * 35.2 + 20.0) fail($sformatf("role %0d's mirror after %0.0f ns", r, lat));
		for (i = 0; i < 20; i = i + 1) rd32(WB + 21'h80 + 4 * r, v);
		if (nwe != base) fail("a read made a store");
	end
	// a store before ENABLE is dropped
	st32(WB + 21'h80, 32'h1111_1111, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 0) fail("a store before ENABLE reached the core");
	// ENABLE, then a store to role 0: one pulse {0, word}
	st32(DIR + 21'h18, 32'h4C57_0001, 4'hF);
	st32(WB + 21'h80, 32'h0000_0005, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 1 || log_i[0] !== 4'd0 || log_d[0] !== 32'd5) fail($sformatf("role 0: %0d pulses, first {%0d, %h}", nwe, log_i[0], log_d[0]));
	// ignored: a partial store, a store to a read role, to the table, past the roles
	st32(WB + 21'h80, 32'h0000_0006, 4'h3);
	if (r >= 0) st32(WB + 21'h80 + 4 * r, 32'h0000_0007, 4'hF);
	st32(WB + 21'h04, 32'h0000_0008, 4'hF);
	if (N < 15) st32(WB + 21'h80 + 4 * N, 32'h0000_0009, 4'hF);
	repeat (40) @(posedge clk);
	checks = checks + 1;
	if (nwe != 1) fail($sformatf("an ignored store reached the core (%0d pulses)", nwe));
	// back-to-back stores: latest wins, never a lost last word, in order
	base = nwe;
	for (k = 0; k < 8; k = k + 1) st32(WB + 21'h80, 32'h100 + k, 4'hF);
	repeat (60) @(posedge clk);
	checks = checks + 1;
	if (nwe < base + 1 || log_d[nwe - 1] !== 32'h107) fail($sformatf("burst: %0d pulses, last %h", nwe - base, log_d[nwe - 1]));
	for (i = base + 1; i < nwe && i < 256; i = i + 1) if (log_d[i] <= log_d[i - 1]) fail("burst stores out of order");
	// two write roles stored together: each role's last word arrives, under its own index
	if (sw > 0) begin
		base = nwe;
		st32(WB + 21'h80, 32'h0000_0A00, 4'hF);
		st32(WB + 21'h80 + 4 * sw, 32'h0000_0B00, 4'hF);
		st32(WB + 21'h80, 32'h0000_0A01, 4'hF);
		repeat (60) @(posedge clk);
		checks = checks + 1;
		k = 0;
		for (i = base; i < nwe && i < 256; i = i + 1) begin
			if (log_i[i] == 4'd0 && log_d[i] == 32'h0A01) k = k | 1;
			if (log_i[i] == sw[3:0] && log_d[i] == 32'h0B00) k = k | 2;
			if (log_i[i] != 4'd0 && log_i[i] != sw[3:0]) fail($sformatf("a store under role %0d", log_i[i]));
		end
		if (k != 3) fail($sformatf("roles 0 and %0d: %0d pulses, not each role's last word", sw, nwe - base));
	end
	checks = checks + 1;
	if (nt < 20) fail($sformatf("the sweep launched %0d roles", nt));
	$display("words_tb: %0d roles, %0d checks, %0d store pulses, %0d launches, mirror latency max %0.0f ns", N, checks,
		nwe, nt, lat_max);
	if (errors == 0) $display("PASSED: words_tb, %0d checks", checks); else $display("FAILED: words_tb, %0d errors", errors);
	$finish;
end
initial begin #(64'd20_000_000); $display("FAIL words_tb: timeout"); $display("FAILED: words_tb, timeout"); $finish; end
endmodule
`default_nettype wire
