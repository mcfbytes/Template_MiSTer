// SPDX-License-Identifier: GPL-3.0-or-later
// PROBE 2's engine bench (tb/probe/run.sh): f2s_engine on ram1 of the real sys/de25/ddr_axi4.sv, built with the
// shell's parameters (window 0x1E00_0000..0x4000_0000, RD_OUT 4, WR_OUT 4, MAXB 16), against an AXI slave that
// answers every read and write LAT clk cycles after its address (+lat=N, default 30), and an optional vbuf client
// reading back to back as a 1080p scan-out does (+vbuf). The slave counts any address outside the 16 MiB at CPU
// 0xB000_0000 (+corrupt flips a bit of every read beat whose line index is 3 mod 7). clk (ddr_axi4) 100 MHz, the
// engine's clock 125 MHz. One verdict line: "PROBE F2S <case>: PASS" or "... FAIL (<why>)".
`timescale 1ns/1ps
module f2s_tb;

reg clk = 0, rclk = 0;
always #5 clk = ~clk;
always #4 rclk = ~rclk;
reg rst = 1, rrst = 1;
integer LAT = 30;
reg corrupt = 0, vbuf_on = 0;
reg [8*16-1:0] cs = "rdlat1";
integer fails = 0;
reg [8*80-1:0] why = "";
task fail(input [8*80-1:0] w); begin if (fails == 0) why = w; fails = fails + 1; $display("  check failed: %0s", w); end endtask

// ---- the engine
reg         start = 0;
reg   [3:0] mode = 1, shift = 0;
reg   [7:0] bc = 1;
reg         rnd = 0;
reg  [16:0] n = 100;
reg   [4:0] rlog = 16;
reg  [15:0] gap = 0;
wire        busy, done;
wire [31:0] count, sum_first, sum_last, wait_sum, t_acc, t_done, words, mism, mm_off, mm_exp, mm_got;
wire [15:0] min_first, max_first, max_last, wait_max;
wire [1023:0] hist;
wire [28:0] d_addr;
wire  [7:0] d_bc, d_be;
wire        d_busy, d_rd, d_we, d_rdv;
wire [63:0] d_din, d_dout;
f2s_engine eng(.clk(rclk), .rst(rrst), .start(start), .mode(mode), .bc_arg(bc), .shift(shift), .random(rnd),
	.n_arg(n), .region_log2(rlog), .gap(gap), .seed(32'hC0FFEE01),
	.busy(busy), .done(done), .count(count), .sum_first(sum_first), .sum_last(sum_last), .wait_sum(wait_sum),
	.min_first(min_first), .max_first(max_first), .max_last(max_last), .wait_max(wait_max), .t_acc(t_acc),
	.t_done(t_done), .words(words), .mism(mism), .mm_off(mm_off), .mm_exp(mm_exp), .mm_got(mm_got), .hist(hist),
	.DDRAM_ADDR(d_addr), .DDRAM_BURSTCNT(d_bc), .DDRAM_BUSY(d_busy), .DDRAM_DOUT(d_dout), .DDRAM_DOUT_READY(d_rdv),
	.DDRAM_RD(d_rd), .DDRAM_DIN(d_din), .DDRAM_BE(d_be), .DDRAM_WE(d_we));

// ---- vbuf: ascal's reads, 16 x 128 bits back to back
reg  [27:0] v_addr = 28'h1E0_0000;
reg         v_rd = 0;
wire        v_wait, v_rdv;
wire [127:0] v_rdata;
integer     v_words = 0, v_owed = 0;
always @(posedge clk) begin
	if (v_rdv) begin v_words = v_words + 1; v_owed = v_owed - 1; end
	if (v_rd && !v_wait) begin v_addr <= v_addr + 28'd16; v_owed = v_owed + 16; end
	v_rd <= vbuf_on && !rst && v_owed < 64;
end

// ---- ddr_axi4 as the shell builds it
wire [4:0] awid, arid;
wire [39:0] awaddr, araddr;
wire [7:0] awlen, arlen;
wire awvalid, arvalid, wvalid, wlast, bready, rready;
wire [255:0] wdata;
wire [31:0] wstrb;
reg  awready = 1, arready = 1, wready = 1;
reg  bvalid = 0, rvalid = 0, rlast = 0;
reg  [4:0] bid = 0, rid = 0;
reg  [255:0] rdata = 0;
wire idle, rerr;
wire [15:0] oob;
wire [1:0] popen;
ddr_axi4 #(.DDR_LO(32'h1E00_0000), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h8000_0000), .RD_OUT(4), .WR_OUT(4), .MAXB(16)) dut
(
	.clk(clk), .rst(rst), .run(1'b1), .idle(idle), .oob(oob), .rerr(rerr), .port_open(popen),
	.ram1_clk(rclk), .rst_ram1(rrst), .ram1_reset_req(rrst), .ram1_address(d_addr), .ram1_burstcount(d_bc),
	.ram1_waitrequest(d_busy), .ram1_readdata(d_dout), .ram1_readdatavalid(d_rdv), .ram1_read(d_rd),
	.ram1_writedata(d_din), .ram1_byteenable(d_be), .ram1_write(d_we),
	.ram2_clk(clk), .rst_ram2(rst), .ram2_reset_req(1'b1), .ram2_address(29'd0), .ram2_burstcount(8'd1),
	.ram2_waitrequest(), .ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0),
	.ram2_byteenable(8'd0), .ram2_write(1'b0),
	.vbuf_reset_req(rst), .vbuf_address(v_addr), .vbuf_burstcount(8'd16), .vbuf_waitrequest(v_wait),
	.vbuf_readdata(v_rdata), .vbuf_readdatavalid(v_rdv), .vbuf_read(v_rd), .vbuf_writedata(128'd0),
	.vbuf_byteenable(16'd0), .vbuf_write(1'b0),
	.m_awid(awid), .m_awaddr(awaddr), .m_awlen(awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(),
	.m_awprot(), .m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(awvalid), .m_awready(awready),
	.m_wdata(wdata), .m_wstrb(wstrb), .m_wlast(wlast), .m_wuser(), .m_wvalid(wvalid), .m_wready(wready),
	.m_bid(bid), .m_bresp(2'b00), .m_bvalid(bvalid), .m_bready(bready),
	.m_arid(arid), .m_araddr(araddr), .m_arlen(arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(),
	.m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(arvalid), .m_arready(arready),
	.m_rid(rid), .m_rdata(rdata), .m_rresp(2'b00), .m_rlast(rlast), .m_rvalid(rvalid), .m_rready(rready)
);

// ---- the slave: in order, LAT cycles from the address to the first beat / the B
reg [255:0] mem [0:65535];   // 32-byte lines by address[20:5]
integer i;
initial for (i = 0; i < 65536; i = i + 1) mem[i] = 256'd0;
integer cyc = 0;
always @(posedge clk) cyc <= cyc + 1;
integer ar_t [0:255]; reg [39:0] ar_a [0:255]; reg [7:0] ar_l [0:255]; reg [4:0] ar_i [0:255];
integer ar_w = 0, ar_r = 0, rbeat = 0;
integer aw_t [0:255]; reg [39:0] aw_a [0:255]; reg [4:0] aw_i [0:255];
integer aw_w = 0, aw_wd = 0, wbeat = 0;
integer b_t [0:255]; reg [4:0] b_i [0:255];
integer b_w = 0, b_r = 0;
integer outside = 0, probe_ar = 0, probe_aw = 0;
task win(input [39:0] a, input [7:0] l, input w);
	begin
		if (a >= 40'h9E00_0000 && a < 40'h9E80_0000 && !w) ;   // vbuf's buffer
		else if (a < 40'hB000_0000 || a + (l + 1) * 32 > 40'hB100_0000) begin
			outside = outside + 1;
			if (outside <= 4) $display("  outside the probe window: %h len %0d write %0d", a, l, w);
		end
		else if (w) probe_aw = probe_aw + 1;
		else probe_ar = probe_ar + 1;
	end
endtask
reg [255:0] line;
integer k;
always @(posedge clk) begin
	if (arvalid && arready) begin
		win(araddr, arlen, 0);
		ar_t[ar_w % 256] = cyc; ar_a[ar_w % 256] = araddr; ar_l[ar_w % 256] = arlen; ar_i[ar_w % 256] = arid;
		ar_w = ar_w + 1;
	end
	if (awvalid && awready) begin
		win(awaddr, awlen, 1);
		aw_t[aw_w % 256] = cyc; aw_a[aw_w % 256] = awaddr; aw_i[aw_w % 256] = awid;
		aw_w = aw_w + 1;
	end
	if (wvalid && wready) begin
		if (aw_wd >= aw_w) fail("W before its AW (the bench takes AW first)");
		line = mem[aw_a[aw_wd % 256][20:5] + wbeat];
		for (k = 0; k < 32; k = k + 1) if (wstrb[k]) line[8 * k +: 8] = wdata[8 * k +: 8];
		mem[aw_a[aw_wd % 256][20:5] + wbeat] = line;
		wbeat = wbeat + 1;
		if (wlast) begin
			b_t[b_w % 256] = aw_t[aw_wd % 256] + LAT; b_i[b_w % 256] = aw_i[aw_wd % 256]; b_w = b_w + 1;
			aw_wd = aw_wd + 1; wbeat = 0;
		end
	end
	// B
	if (bvalid && bready) begin bvalid <= 0; b_r = b_r + 1; end
	if ((!bvalid || bready) && b_r < b_w && b_t[b_r % 256] <= cyc) begin bvalid <= 1; bid <= b_i[b_r % 256]; end
	// R
	if (rvalid && rready) begin
		rvalid <= 0;
		if (rlast) begin ar_r = ar_r + 1; rbeat = 0; end
		else rbeat = rbeat + 1;
	end
	if ((!rvalid || rready) && ar_r < ar_w && ar_t[ar_r % 256] + LAT <= cyc) begin
		rvalid <= 1;
		rid <= ar_i[ar_r % 256];
		rlast <= (rbeat == ar_l[ar_r % 256]);
		line = mem[ar_a[ar_r % 256][20:5] + rbeat];
		if (corrupt && ((ar_a[ar_r % 256][20:5] + rbeat) % 7) == 3) line[0] = ~line[0];
		rdata <= line;
	end
end

task run(input [3:0] md, input [7:0] b, input [16:0] nn);
	integer g;
	begin
		@(posedge rclk) begin mode <= md; bc <= b; n <= nn; start <= 1; end
		@(posedge rclk) start <= 0;
		g = 0;
		@(posedge rclk);
		while (!done && g < 2000000) begin @(posedge rclk); g = g + 1; end
		if (!done) fail("no done");
		@(posedge rclk);
	end
endtask

function integer hsum(input dummy);
	integer j;
	begin hsum = 0; for (j = 0; j < 64; j = j + 1) hsum = hsum + hist[16 * j +: 16]; end
endfunction

integer mean_idle, mean_busy;
initial begin
	if (!$value$plusargs("case=%s", cs)) cs = "rdlat1";
	if ($value$plusargs("lat=%d", LAT)) ;
	if ($test$plusargs("corrupt")) corrupt = 1;
	repeat (10) @(posedge clk);
	rst <= 0;
	repeat (10) @(posedge rclk);
	rrst <= 0;
	repeat (200) @(posedge clk);
	if (popen[0] !== 1'b1) fail("ram1's port is not open");
	if (cs == "rdlat1") begin
		run(1, 1, 200);
		if (count != 200 || words != 200) fail("200 one-word reads");
		if (hsum(0) != 200) fail("the histogram holds every read");
		if (min_first < LAT || min_first > max_first) fail("first-word latency below the slave's");
		if (sum_first < 200 * min_first) fail("sum below count x min");
		if (probe_ar != 200 || outside != 0) fail("reads: count and window");
		$display("  bc1 lat=%0d: min %0d max %0d mean %0d (ram1 cycles)", LAT, min_first, max_first, sum_first / count);
	end
	else if (cs == "rdlat8") begin
		shift <= 2;
		run(1, 8, 100);
		if (count != 100 || words != 800) fail("100 eight-word reads");
		if (hsum(0) != 100) fail("histogram total");
		if (sum_last <= sum_first || max_last < max_first) fail("last word after the first");
		if (hist[16 * (min_first >> 2) +: 16] == 0) fail("min's bin is empty (shift)");
		if (outside != 0) fail("window");
		$display("  bc8: first %0d..%0d last max %0d", min_first, max_first, max_last);
	end
	else if (cs == "wrtp") begin
		run(2, 8, 100);
		if (words != 800 || mism != 0) fail("800 words written and the last read back");
		if (t_acc == 0 || t_done <= t_acc) fail("t_done after t_acc");
		if (probe_aw == 0 || outside != 0) fail("writes: window");
		run(2, 1, 300);
		if (words != 300 || mism != 0) fail("single-word writes");
		$display("  single writes: 300 in %0d accepted, %0d done; wait max %0d", t_acc, t_done, wait_max);
	end
	else if (cs == "rdtp") begin
		run(3, 16, 100);
		if (words != 1600 || t_done == 0) fail("1600 words read back to back");
		if (outside != 0) fail("window");
		$display("  rdtp: 1600 words in %0d cycles", t_done);
	end
	else if (cs == "raw") begin
		run(4, 1, 200);
		if (count != 200 || mism != 0) fail("200 read-after-writes, all matching");
		if (corrupt) fail("unused");
	end
	else if (cs == "raw_bad") begin
		run(4, 1, 200);
		if (mism == 0) fail("corrupted reads were not seen");
	end
	else if (cs == "random") begin
		rnd <= 1; rlog <= 24;
		run(4, 1, 300);
		if (mism != 0 || outside != 0) fail("random 16 MiB read-after-write");
		rlog <= 30;
		run(1, 16, 200);
		if (outside != 0) fail("region_log2 30 is clamped to the 16 MiB");
	end
	else if (cs == "vbuf") begin
		run(1, 1, 300);
		mean_idle = sum_first / count;
		vbuf_on = 1;
		repeat (500) @(posedge clk);
		run(1, 1, 300);
		mean_busy = sum_first / count;
		if (v_words < 1000) fail("vbuf moved too little");
		if (mean_busy <= mean_idle) fail("scan-out did not raise the mean latency");
		if (outside != 0) fail("window");
		$display("  mean idle %0d, under vbuf %0d (max %0d); vbuf words %0d", mean_idle, mean_busy, max_first, v_words);
	end
	else fail("unknown case");
	if (oob != 0) fail("ddr_axi4 counted an out-of-window burst");
	if (fails == 0) $display("PROBE F2S %0s: PASS", cs);
	else $display("PROBE F2S %0s: FAIL (%0s)", cs, why);
	$finish;
end
initial begin #50_000_000; $display("PROBE F2S %0s: FAIL (timeout)", cs); $finish; end

endmodule
