// SPDX-License-Identifier: GPL-3.0-or-later
// de25_i2c_host (v2) on a bench CAM_I2C with a Si5332 model at 0x6A and an EEPROM-like slave at 0x50, driven through
// its LW words as the host does. Scenarios (run-host.sh): HOST (everything), SC_LOCK (an unkeyed write first),
// SC_ID_BAD (the identity latch fails), SC_SDA_STUCK, SC_SCL_LOW.
`timescale 1ns/1ps
module i2c_host_tb;

localparam integer CLK_HZ = 50_000_000;
reg clk = 0, rst = 1;
always #10 clk = ~clk;   // clk_lw, 50 MHz

wire scl, sda;
`ifdef SC_SCL_LOW
pulldown(scl);
`else
pullup(scl);
`endif
pullup(sda);
`ifdef SC_SDA_STUCK
assign sda = 1'b0;
`endif

wire        scl_oe, sda_oe;
reg   [5:0] rword = 0, wword = 0;
reg  [31:0] wdata = 0;
reg   [3:0] be = 4'hF;
reg         wr = 0;
wire [31:0] rdata;
de25_i2c_host #(.CLK_HZ(CLK_HZ), .ID_CY(CLK_HZ / 1000)) dut
(
	.clk(clk), .rst(rst), .scl_pin(scl), .sda_pin(sda), .scl_oe(scl_oe), .sda_oe(sda_oe),
	.rword(rword), .rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(be)
);
assign scl = scl_oe ? 1'b0 : 1'bz;
assign sda = sda_oe ? 1'b0 : 1'bz;

reg        nack_data = 0, nack_rd = 0;
reg [31:0] stretch = 0;
si5332_model #(.ADDR(7'h6A)) si (.scl(scl), .sda(sda), .nack_data(nack_data), .nack_rd(nack_rd), .stretch_ns(stretch));
i2c_slave_model #(.ADDR(7'h50)) ee (.scl(scl), .sda(sda), .owned(1'b1));
`ifdef SC_ID_BAD
initial #1 si.regs[8'h0F] = 8'h02;   // a part whose DEVICE_GRADE differs from the board's
`endif

// the bus monitor: every data byte after a write's pointer, by slave and register; outside 0x6A:0x09-0x0C is bad
integer m_start = 0, m_data = 0, m_bad = 0, m_ptr = 0, bitc = 0, bytec = 0;
reg     intx = 0, m_wr = 0;
reg [7:0] sh = 0, m_reg = 0;
reg [6:0] m_a = 0;
realtime t_hi = 0, t_lo = 0, min_hi = 1e12, min_lo = 1e12;
always @(negedge sda) if (scl === 1'b1) begin intx = 1; bitc = 0; bytec = 0; m_start = m_start + 1; end
always @(posedge sda) if (scl === 1'b1) intx = 0;
always @(posedge scl) begin
	t_hi = $realtime;
	if (t_lo > 0 && $realtime - t_lo < min_lo) min_lo = $realtime - t_lo;
	if (intx) begin
		if (bitc < 8) sh = {sh[6:0], sda === 1'b1};
		bitc = bitc + 1;
		if (bitc == 9) begin
			if (bytec == 0) begin m_a = sh[7:1]; m_wr = !sh[0]; end
			else if (m_wr && bytec == 1) begin m_reg = sh; m_ptr = m_ptr + 1; end
			else if (m_wr) begin
				m_data = m_data + 1;
				if (!(m_a == 7'h6A && m_reg >= 8'h09 && m_reg <= 8'h0C)) begin
					m_bad = m_bad + 1; $display("  FAIL monitor: data byte 0x%h to 0x%h reg 0x%h at %0t", sh, m_a, m_reg, $time);
				end
				m_reg = m_reg + 8'd1;
			end
			bytec = bytec + 1; bitc = 0;
		end
	end
end
always @(negedge scl) begin
	t_lo = $realtime;
	if (t_hi > 0 && $realtime - t_hi < min_hi) min_hi = $realtime - t_hi;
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

localparam [31:0] KEY = 32'h53435257;
reg [31:0] st, v;
// one transaction: CMD, GO, wait for busy to drop; st = STATUS
task xact(input [1:0] op, input [6:0] sl, input [7:0] rg, input [4:0] n, input slow);
	integer t;
begin
	wr32(6'd2, {3'd0, slow, 2'd0, op, 4'd0, n[3:0] - 4'd1, rg, 1'b0, sl});
	wr32(6'd3, 32'd1);
	t = 0;
	rd32(6'd5, st);
	while (st[0] && t < 2_000_000) begin repeat (50) @(posedge clk); t = t + 50; rd32(6'd5, st); end
	if (st[0]) begin fails = fails + 1; $display("  FAIL transaction never ended"); end
end
endtask

// read n registers and compare against the model
task rd_check(input [7:0] rg, input [4:0] n, input slow);
	integer j;
	reg ok;
begin
	xact(2'd0, 7'h6A, rg, n, slow);
	ok = st[2:0] == 3'b110 && st[13:3] == 0 && !st[15] && st[14] == slow && st[20:16] == n;
	for (j = 0; j < n; j = j + 1) begin
		rd32(6'd16 + j / 4, v);
		if (v[8 * (j % 4) +: 8] !== si.regs[(rg + j) & 8'hFF]) ok = 0;
	end
	for (j = n; j < 16; j = j + 1) begin rd32(6'd16 + j / 4, v); if (v[8 * (j % 4) +: 8] !== 8'h00) ok = 0; end
	check(ok, $sformatf("read 0x6A reg 0x%h n %0d: status 0x%h", rg, n, st));
end
endtask

// a write that must be refused: keyed first unless `lock`; nothing may reach the bus; `why` = STATUS bits expected
task refused(input [6:0] sl, input [7:0] rg, input [4:0] n, input lock, input [31:0] why);
	integer s0, d0, w0, e0;
begin
	s0 = m_start; d0 = si.data_w; w0 = ee.data_w; e0 = ee.ptr_w;
	if (!lock) wr32(6'd4, KEY);
	xact(2'd1, sl, rg, n, 1'b0);
	check(st[1] && !st[2] && st[23] && (st & why) == why && m_start == s0 && si.data_w == d0 && ee.data_w == w0 && ee.ptr_w == e0,
	      $sformatf("write 0x%h reg 0x%h n %0d refused (want bits 0x%h): status 0x%h", sl, rg, n, why, st));
end
endtask

// one keyed scratch byte that must go out
task scr(input [7:0] rg, input [7:0] d);
	integer d0;
begin
	d0 = si.data_w;
	wr32(6'd20, {24'd0, d}); wr32(6'd4, KEY);
	xact(2'd1, 7'h6A, rg, 5'd1, 1'b0);
	check(st[2:0] == 3'b110 && st[20:16] == 1 && si.data_w == d0 + 1 && si.regs[rg] == d && si.ro_w == 0,
	      $sformatf("scratch write 0x%h = 0x%h: status 0x%h", rg, d, st));
end
endtask

task id_wait;
	integer t;
begin
	t = 0; rd32(6'd11, v);
	while (!v[31] && t < 400) begin #(100_000); t = t + 1; rd32(6'd11, v); end
	check(v[31], $sformatf("identity latch finished: 0x%h", v));
end
endtask

// the guard alone, exhaustively, against a reference: v2's single range, and a two-range build
reg  [6:0] g_sl = 0;
reg  [7:0] g_rg = 0;
reg  [4:0] g_n  = 0;
wire       g1, g2;
de25_i2c_guard g_v2 (.slave(g_sl), .rg(g_rg), .n(g_n), .ok(g1));
de25_i2c_guard #(.N(2), .WL({1'b0, 7'h6A, 8'h40, 8'h4F, 1'b0, 7'h6A, 8'h09, 8'h0C}), .MAXN(16)) g_wide
	(.slave(g_sl), .rg(g_rg), .n(g_n), .ok(g2));
function automatic in1(input [6:0] s, input integer r, input integer n);   // v2: one byte, scratch only
	in1 = n == 1 && s == 7'h6A && r >= 9 && r <= 12;
endfunction
function automatic in2(input [6:0] s, input integer r, input integer n);   // a widened build: two ranges, 16 bytes
	in2 = n > 0 && s == 7'h6A && ((r >= 9 && r + n - 1 <= 12) || (r >= 8'h40 && r + n - 1 <= 8'h4F));
endfunction

integer j, r, n, gbad, gok, nref, t0;
reg [6:0] sl;
initial begin
	repeat (20) @(posedge clk); rst = 0; repeat (5) @(posedge clk);
	rd32(6'd5, v); check(v == 0, "STATUS clear at reset");
	wr32(6'd3, 32'd1); rd32(6'd5, v); check(v[15] && !v[0], "GO before the identity latch is ignored");
	id_wait;

`ifdef SC_SDA_STUCK
	rd32(6'd11, v); check(!v[30] && v[14:8] == 7'h7F, $sformatf("identity failed on a stuck bus: 0x%h", v));
	xact(2'd0, 7'h6A, 8'h00, 5'd1, 1'b0);
	check(st[1] && !st[2] && st[9] && st[12], $sformatf("SDA held low: stuck + recovery tried, status 0x%h", st));
	rd32(6'd10, v); check(v[3:2] == 2'b00, "lines released after a stuck bus");
`elsif SC_SCL_LOW
	rd32(6'd11, v); check(!v[30] && v[14:8] == 7'h7F, $sformatf("identity failed with SCL low: 0x%h", v));
	xact(2'd0, 7'h6A, 8'h00, 5'd1, 1'b0);
	check(st[1] && !st[2] && st[9] && !st[12], $sformatf("SCL low: stuck, no recovery, status 0x%h", st));
	check(m_start == 0, "no START on a bus with SCL low");
`elsif SC_ID_BAD
	rd32(6'd11, v); check(v[31] && !v[30] && v[14:8] == 7'h02, $sformatf("identity: 0x0F differs, mask 0x02: 0x%h", v));
	rd32(6'd5, v); check(v[21] && !v[22], "STATUS: identity done, not ok");
	refused(7'h6A, 8'h09, 5'd1, 1'b0, 32'h0400_0000);   // bit 26: identity not latched
	rd_check(8'h0D, 5'd4, 1'b0);
	check(si.data_w == 0 && m_data == 0, "no data byte with a failed identity");
`elsif SC_LOCK
	rd32(6'd11, v); check(v[31] && v[30], "identity ok");
	wr32(6'd20, 32'h11);
	refused(7'h6A, 8'h09, 5'd1, 1'b1, 32'h0000_0800);   // bit 11 only: whitelisted, unkeyed
	check(st[10] == 0 && st[27] == 0 && st[26] == 0, $sformatf("the refusal was the key's alone: 0x%h", st));
	refused(7'h6A, 8'h09, 5'd1, 1'b0, 32'h0800_0000);   // keyed now, but the violation is sticky (bit 27)
	check(st[11] == 0 && st[10] == 0, $sformatf("refused for the violation alone: 0x%h", st));
	check(si.data_w == 0 && m_data == 0, "no data byte after an unkeyed write");
`else
	// 0. the guard, exhaustively: 128 slaves x 256 registers x n 0-16
	gbad = 0; gok = 0;
	for (j = 0; j < 128; j = j + 1) for (r = 0; r < 256; r = r + 1) for (n = 0; n <= 16; n = n + 1) begin
		g_sl = j; g_rg = r; g_n = n; #1;
		if (g1 !== in1(j, r, n) || g2 !== in2(j, r, n)) gbad = gbad + 1;
		if (g1) gok = gok + 1;
	end
	check(gbad == 0 && gok == 4, $sformatf("guard: %0d mismatches of 557056, %0d allowed (4 expected)", gbad, gok));

	// 1. identity: seven one-byte reads, no data byte
	rd32(6'd11, v); check(v[31:29] == 3'b110 && v[22:16] == 7'h6A && v[14:8] == 0, $sformatf("IDENT 0x%h", v));
	check(si.ptr_w == 7 && si.reads == 7 && si.data_w == 0 && m_data == 0, $sformatf("identity: %0d pointers, %0d reads", si.ptr_w, si.reads));
	rd32(6'd0, v); check(v == 32'h49324348, "MAGIC I2CH");
	rd32(6'd1, v); check(v == 32'h02010000, $sformatf("INFO 0x%h", v));
	rd32(6'd8, v); check(v == 100000, "fast rate 100000");
	rd32(6'd9, v); check(v == 50000, "slow rate 50000");
	rd32(6'd12, v); check(v == 32'h006A090C, $sformatf("whitelist range 0 0x%h", v));
	rd32(6'd13, v); check(v == 0, "no range 1");
	rd32(6'd6, v); check(v == 0, "the identity reads are not host transactions");

	// 2. reads of 1-16 bytes, at 100 kHz and 50 kHz
	for (n = 1; n <= 16; n = n + 1) rd_check(8'h00 + n, n, 1'b0);
	rd_check(8'hE8, 5'd16, 1'b0);
	min_hi = 1e12; min_lo = 1e12;
	rd_check(8'h07, 5'd1, 1'b0);
	check(min_hi >= 4990 && min_lo >= 4990, $sformatf("100 kHz: SCL high %0.0f ns, low %0.0f ns (>= 5000)", min_hi, min_lo));
	min_hi = 1e12; min_lo = 1e12;
	rd_check(8'h0D, 5'd4, 1'b1);
	check(min_hi >= 9990 && min_lo >= 9990, $sformatf("50 kHz: SCL high %0.0f ns, low %0.0f ns (>= 10000)", min_hi, min_lo));
	check(m_data == 0 && si.data_w == 0 && ee.data_w == 0, "reads wrote no data byte");

	// 3. pointer-only writes, to any address
	t0 = si.ptr_w;
	xact(2'd2, 7'h6A, 8'h21, 5'd1, 1'b0);
	check(st[2:0] == 3'b110 && si.ptr_w == t0 + 1 && si.ptr == 8'h21 && si.data_w == 0, $sformatf("pointer-only to 0x6A 0x21: 0x%h", st));
	xact(2'd2, 7'h50, 8'h06, 5'd1, 1'b0);
	check(st[2:0] == 3'b110 && ee.ptr_w == 1 && ee.data_w == 0, $sformatf("pointer-only to 0x50 0x06: 0x%h", st));

	// 4. scratch writes, one byte each, and the read-back
	wr32(6'd4, 32'h53435256); rd32(6'd4, v); check(v == 0, "a wrong key does not arm");
	wr32(6'd4, KEY); rd32(6'd4, v); check(v == 1, "the key arms");
	scr(8'h09, 8'hAA); rd32(6'd4, v); check(v == 0, "relocked after the write");
	scr(8'h0A, 8'hBB); scr(8'h0B, 8'hCC); scr(8'h0C, 8'hDD);
	rd_check(8'h09, 5'd4, 1'b0);
	rd32(6'd16, v); check(v == 32'hDDCCBBAA, $sformatf("read-back 0x%h", v));
	wr32(6'd4, KEY); xact(2'd0, 7'h6A, 8'h00, 5'd1, 1'b0);
	rd32(6'd4, v); check(v == 0, "a read relocks too");
	nack_data = 1; t0 = si.data_w; wr32(6'd4, KEY); xact(2'd1, 7'h6A, 8'h0B, 5'd1, 1'b0); nack_data = 0;
	check(st[1] && !st[2] && st[5] && st[20:16] == 0 && si.data_w == t0 + 1, $sformatf("data NACK, 0x%h", st));
	rd32(6'd5, v); check(!v[23], "no violation yet");

	// 5. a two-byte write inside the scratch range: refused (one byte per transaction), and the violation sticks
	refused(7'h6A, 8'h09, 5'd2, 1'b0, 32'h0000_0400);
	check(!st[27], "that refusal was the guard's, before any violation");
	refused(7'h6A, 8'h0A, 5'd1, 1'b0, 32'h0800_0000);
	check(!st[10] && !st[11], $sformatf("a good write now refused for the violation alone: 0x%h", st));

	// 6. every write is now refused, and every one outside the whitelist also by the guard
	nref = 0; t0 = si.data_w;
	for (j = 0; j < 5; j = j + 1) for (r = 0; r < 256; r = r + 1) for (n = 1; n <= 16; n = n + 1)
		if (fails < 20 && (n <= 5 || n == 16)) begin
			sl = j == 0 ? 7'h6A : j == 1 ? 7'h6B : j == 2 ? 7'h50 : j == 3 ? 7'h00 : 7'h7F;
			refused(sl, r, n, 1'b0, in1(sl, r, n) ? 32'h0800_0000 : 32'h0800_0400);
			nref = nref + 1;
		end
	check(si.data_w == t0 && si.ro_w == 0 && ee.data_w == 0 && m_bad == 0,
	      $sformatf("%0d writes refused; model write counter unchanged (%0d)", nref, si.data_w));
	rd32(6'd6, v); $display("  COUNT 0x%h: %0d transactions, %0d refused", v, v[15:0], v[31:16]);

	// 7. NACKs
	xact(2'd0, 7'h33, 8'h00, 5'd1, 1'b0);
	check(st[1] && !st[2] && st[3], $sformatf("absent slave: address+WRITE NACK, 0x%h", st));
	xact(2'd0, 7'h6A, 8'hF4, 5'd2, 1'b0);
	check(st[1] && !st[2] && st[4], $sformatf("pointer NACK, 0x%h", st));
	nack_rd = 1; xact(2'd0, 7'h6A, 8'h00, 5'd2, 1'b0); nack_rd = 0;
	check(st[1] && !st[2] && st[6] && st[20:16] == 0, $sformatf("address+READ NACK, 0x%h", st));
	rd_check(8'h00, 5'd3, 1'b0);

	// 8. clock stretching: 1.5 us is honoured, 12 ms times out at 10 ms
	stretch = 1500; rd_check(8'h20, 5'd8, 1'b0); stretch = 0;
	stretch = 12_000_000; xact(2'd0, 7'h6A, 8'h00, 5'd1, 1'b0); stretch = 0;
	check(st[1] && !st[2] && st[7], $sformatf("stretch timeout, 0x%h", st));
	rd32(6'd10, v); check(v[3:2] == 2'b00, "lines released after the timeout");
	#(3_000_000);   // the model lets SCL go at 12 ms, perhaps still holding SDA for its ACK: recover, then read
	xact(2'd3, 7'h00, 8'h00, 5'd1, 1'b0);
	check(st[2:0] == 3'b110, $sformatf("recovery after the timeout, 0x%h", st));
	rd_check(8'h05, 5'd4, 1'b0);

	// 9. GO while busy is ignored; the bus recovery operation
	wr32(6'd2, {6'd0, 2'd0, 4'd0, 4'd15, 8'h00, 1'b0, 7'h6A}); wr32(6'd3, 1); wr32(6'd3, 1);
	rd32(6'd5, v); check(v[15] && v[0], "GO while busy flagged");
	while (v[0]) begin repeat (100) @(posedge clk); rd32(6'd5, v); end
	check(v[2:0] == 3'b110, "the first GO's read completed");
	xact(2'd3, 7'h00, 8'h00, 5'd1, 1'b0);
	check(st[2:0] == 3'b110 && st[12], $sformatf("bus recovery operation, 0x%h", st));

	// 10. the totals: every data byte on the bus was a scratch byte, and the host's counter agrees with the model
	rd32(6'd7, v);
	check(v[15:0] == 5 && v[15:0] == si.data_w && m_data == si.data_w && m_bad == 0 && si.ro_w == 0 && si.perr == 0 && ee.perr == 0,
	      $sformatf("BUSW data %0d = model %0d = monitor %0d (5 expected); read-only writes %0d", v[15:0], si.data_w, m_data, si.ro_w));
`endif
	check(scl_oe == 0 && sda_oe == 0, "lines released at the end");
	if (fails == 0) $display("PASS i2c_host_tb: %0d checks", checks);
	else $display("FAIL i2c_host_tb: %0d of %0d checks failed", fails, checks);
	$finish;
end
endmodule
