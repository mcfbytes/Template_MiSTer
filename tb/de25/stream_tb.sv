// SPDX-License-Identifier: GPL-3.0-or-later
// de25_stream alone (tb/de25/stream.sh, docs/DE25-STREAM.md) against a slave with random waits that keeps Avalon's
// rules for a master: a command, its address and its data hold still while waitrequest is high, a burst is not
// interrupted, and a read offered is a read taken. ddr_svc's side offers reads at random and holds them. Every record
// written is compared with the sample of its number. The ring is 64 records here, so it wraps often.
`timescale 1ns/1ps
`default_nettype none
module stream_tb;

localparam integer L = 6;
localparam [31:0] HDR = 32'h1F80_0000, RING = 32'h1F82_0000;

reg clk = 0, clk_sys = 0, rst = 1;
always #20.345 clk = ~clk;                         // 24.576 MHz
always #10 clk_sys = ~clk_sys;

reg         pcm_ce = 0, scan_en = 0, osd_on = 0, s_read = 0, wt = 0, stall = 0;
reg  [15:0] pcm_l = 0, pcm_r = 0;
reg  [28:0] s_addr = 0;
wire        s_wait, m_read, m_write;
wire [28:0] m_addr;
wire  [7:0] m_cnt, m_be;
wire [63:0] m_wd;

de25_stream #(.HDR(HDR), .RING(RING), .LOG2(L)) dut
(
	.clk(clk), .rst(rst), .pcm_ce(pcm_ce), .pcm_l(pcm_l), .pcm_r(pcm_r), .clk_sys(clk_sys),
	.scan_en(scan_en), .scan_base(32'h1E12_3400), .scan_width(12'd1920), .scan_height(12'd1080),
	.scan_stride(14'd7680), .osd_on(osd_on),
	.s_address(s_addr), .s_burstcount(8'd128), .s_read(s_read), .s_waitrequest(s_wait),
	.m_address(m_addr), .m_burstcount(m_cnt), .m_waitrequest(wt), .m_read(m_read), .m_writedata(m_wd),
	.m_byteenable(m_be), .m_write(m_write)
);

reg  [63:0] ring [0:(1 << L) - 1];
reg  [63:0] hdr [0:3];
reg  [31:0] sent [0:65535];                        // {right, left} by number
integer     n = 0, fails = 0, bursts = 0, reads = 0, beat = 0, div = 0, waits = 0, gaps = 0, i, seed, f0;
reg  [28:0] ba = 0;
reg  [31:0] last = 0;
reg         w_q = 0, r_q = 0, wt_q = 0, rst_q = 1;  // the port one cycle ago
reg  [28:0] a_q = 0;
reg  [63:0] d_q = 0;
initial begin
	if (!$value$plusargs("seed=%d", seed)) seed = 1;
	for (i = 0; i < (1 << L); i = i + 1) ring[i] = {64{1'b1}};
end

task bad(input [8*48-1:0] s); begin fails = fails + 1; if (fails < 20) $display("FAIL %0t %0s", $time, s); end endtask
task ok(input [8*64-1:0] s); begin if (fails == f0) $display("ok   %0s", s); f0 = fails; end endtask

// a sample every 64 clocks (512 in the shell), new on the cycle after pcm_ce as audio_out has them
always @(posedge clk) begin
	pcm_ce <= 0;
	if (rst) begin div <= 0; n <= 0; end
	else begin
		div <= div + 1;
		if (div % 64 == 62) pcm_ce <= 1;
		if (pcm_ce) begin : smp
			reg [31:0] v;
			v = $random(seed);
			pcm_l <= v[15:0]; pcm_r <= v[31:16]; sent[n] = v; n <= n + 1;
		end
	end
end

// the slave
always @(posedge clk) begin
	wt <= stall | ($random(seed) & 1);
	w_q <= m_write; r_q <= m_read; wt_q <= wt; a_q <= m_addr; d_q <= m_wd; rst_q <= rst;
	if (m_write && m_read) bad("write and read together");
	if (s_wait && !s_read) bad("waitrequest without a read");
	if (!rst && !rst_q && wt_q && w_q && (!m_write || m_wd != d_q || m_addr != a_q)) bad("a waiting write changed");
	if (!rst && !rst_q && wt_q && r_q && (!m_read || m_addr != a_q)) bad("a waiting read changed");
	if (!m_write && beat != 0 && !rst) bad("a burst interrupted");
	if (rst) beat = 0;
	else if (m_write && !wt) begin
		if (beat == 0) begin
			ba = m_addr;
			if (m_addr[1:0] != 0) bad("burst not on a 32-byte line");
		end
		else if (m_addr != ba) bad("address moved in a burst");
		if (m_cnt != 4 || m_be != 8'hFF) bad("burst shape");
		if (ba == HDR[31:3]) hdr[beat] = m_wd;
		else if (ba >= RING[31:3] && ba < RING[31:3] + (1 << L)) begin
			ring[ba[L-1:0] + beat] = m_wd;
			if (m_wd[L+31:32] != ba[L-1:0] + beat[L-1:0]) bad("number not in its slot");
			if (m_wd[63:32] >= n) bad("a record from the future");
			else if (m_wd[31:0] != sent[m_wd[63:32]]) bad("a record is not its sample");
			if (beat == 0 && m_wd[63:32] != 0 && m_wd[63:32] != last + 1) gaps = gaps + 1;
			last = m_wd[63:32];
		end
		else bad("address outside");
		if (beat == 3) begin beat = 0; bursts = bursts + 1; end else beat = beat + 1;
	end
end

// ddr_svc: a read is held until it is taken
always @(posedge clk) begin
	if (s_read) begin
		waits = stall ? 0 : waits + 1;
		if (!s_wait) begin
			if (!m_read || wt || m_addr != s_addr || m_cnt != 128) bad("read not passed on");
			s_read <= 0; reads = reads + 1; waits = 0;
		end
		else if (waits > 200) bad("read starved");
	end
	else if (($random(seed) & 63) == 0) begin s_read <= 1; s_addr <= $random(seed); end
end

task check_ring(input integer lag);                // the newest records are in memory, at most lag samples old
	integer w, k;
	begin
		w = hdr[1][31:0];
		if (hdr[0] != 64'h0003_0601_5335_3244) bad("header word 0");
		if (hdr[1][63:32] != 48000 || w % 4 != 0) bad("header word 1");
		if (n - w > lag) bad("widx is late");
		if (w > n) bad("widx is early");
		for (k = w - 4; k < w; k = k + 1) if (ring[k % (1 << L)][63:32] != k) bad("newest records missing");
	end
endtask

initial begin
	#1 f0 = 0;
	repeat (20) @(posedge clk); rst <= 0;
	for (i = 0; i < 40; i = i + 1) begin
		repeat (1500) @(posedge clk);
		@(negedge clk); check_ring(6);
	end
	if (gaps != 0) bad("a gap without a stall");
	ok("records, header and reads under random waits");
	// width, height and stride keep their values with the framebuffer off; its address and both flags are 0
	if (hdr[2][31:0] != 32'd0) bad("word 2 with the framebuffer off");
	scan_en <= 1; osd_on <= 1; repeat (2000) @(posedge clk);
	@(negedge clk);
	if (hdr[2] != {4'd0, 12'd1080, 4'd0, 12'd1920, 32'h9E12_3403}) bad("word 2");
	if (hdr[3] != 64'd7680) bad("word 3");
	ok("the scan-out words");
	for (i = 0; i < 8; i = i + 1) begin
		stall <= 1; repeat (600 + 33 * i) @(posedge clk); stall <= 0; repeat (1200) @(posedge clk);
		@(negedge clk); check_ring(6);
	end
	if (gaps == 0) bad("no gap after a stall");
	ok("a stalled port: a gap in the numbers, no wrong record");
	rst <= 1; repeat (20) @(posedge clk); rst <= 0; repeat (2000) @(posedge clk);
	@(negedge clk); check_ring(6);
	if (hdr[1][31:0] > 80) bad("numbers do not restart");
	ok("numbers restart at 0 after a reset");
	if (bursts < 500 || reads < 300) bad("too little traffic");
	if (fails == 0) $display("PASS stream_tb");
	else $display("FAIL stream_tb %0d", fails);
	$finish;
end
endmodule
`default_nettype wire
