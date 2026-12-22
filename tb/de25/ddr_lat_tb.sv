// SPDX-License-Identifier: GPL-3.0-or-later
// MemTest's ddrlat master on ddr_axi4 or ddr_ll, in front of a timing model of the LPDDR4 controller: CYC port
// cycles + FIX ns + PIPE memory clocks + the DRAM's own time (docs/DE25-DDR-LATENCY.md).
`timescale 1ns/1ps
`default_nettype none
module ddr_lat_tb;
parameter LL = 0, AP = 0, TOC = 6;
parameter real CP = 8.0, KP = 10.003, TCK = 0.9375, FIX = 0.0, PIPE = 97.0;
parameter CYC = 11, RL = 22, BCYC = 6;
parameter real BFIX = 80.0;
reg cclk = 0, clk = 0, rst = 1, crst = 1, start = 0;
always #(CP/2) cclk = ~cclk;
always #(KP/2) clk = ~clk;
wire busy; wire a_busy, a_dv, a_rd, a_we; wire [7:0] a_bc, a_be; wire [28:0] a_addr; wire [63:0] a_dout, a_din;
wire [31:0] rdata; reg [10:0] raddr = 0;
ddrlat #(.HAS_B(0), .RW(16), .N1B(9), .N2B(12), .N3B(8), .N4B(7), .SETB(8), .TMOB(20)) m
(
	.clk(cclk), .rst(crst), .start(start), .port(1'b0), .in_w(12'd0), .in_h(12'd0), .busy(busy), .fb_en(),
	.rclk(cclk), .raddr(raddr), .rdata(rdata), .a_busy(a_busy), .a_bc(a_bc), .a_addr(a_addr), .a_dout(a_dout), .a_dv(a_dv),
	.a_rd(a_rd), .a_din(a_din), .a_be(a_be), .a_we(a_we), .b_busy(1'b1), .b_bc(), .b_addr(), .b_dout(64'd0), .b_dv(1'b0),
	.b_rd(), .b_din(), .b_be(), .b_we()
);
wire [39:0] awa, ara; wire [7:0] awl, arl, aru; wire awv, wv, wl, arv, rr; reg awr = 0, wr = 0, arr = 0, bv = 0, rv = 0, rl = 0;
wire [255:0] wd; wire [31:0] ws; reg [255:0] rd = 0;
generate if (LL) begin : g_ll
	ddr_ll #(.AP1(AP), .TO(TOC)) d
	(
		.c_clk(cclk), .c_rst(crst), .c_req(1'b0), .c_address(a_addr), .c_burstcount(a_bc), .c_waitrequest(a_busy), .c_readdata(a_dout),
		.c_readdatavalid(a_dv), .c_read(a_rd), .c_writedata(a_din), .c_byteenable(a_be), .c_write(a_we),
		.clk(clk), .rst(rst), .run(~rst), .idle(), .drained(), .oob_ev(), .rerr(), .port_open(),
		.m_awid(), .m_awaddr(awa), .m_awlen(awl), .m_awuser(), .m_awvalid(awv), .m_awready(awr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl),
		.m_wvalid(wv), .m_wready(wr), .m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(bv), .m_bready(),
		.m_arid(), .m_araddr(ara), .m_arlen(arl), .m_aruser(aru), .m_arvalid(arv), .m_arready(arr),
		.m_rid(5'd0), .m_rdata(rd), .m_rresp(2'b00), .m_rlast(rl), .m_rvalid(rv), .m_rready(rr)
	);
end
else begin : g_ax
	assign aru = 8'd0;
	ddr_axi4 #(.DDR_LO(32'd0), .DDR_HI(32'h4000_0000), .DDR_OFS(32'd0), .RD_OUT(4), .WR_OUT(4), .MAXB(16)) d
	(
		.clk(clk), .rst(rst), .run(~rst), .idle(), .drained(), .oob(), .rerr(), .port_open(),
		.ram1_clk(cclk), .rst_ram1(crst), .ram1_reset_req(1'b0), .ram1_address(a_addr), .ram1_burstcount(a_bc), .ram1_waitrequest(a_busy),
		.ram1_readdata(a_dout), .ram1_readdatavalid(a_dv), .ram1_read(a_rd), .ram1_writedata(a_din), .ram1_byteenable(a_be), .ram1_write(a_we),
		.ram2_clk(1'b0), .rst_ram2(1'b1), .ram2_reset_req(1'b0), .ram2_address(29'd0), .ram2_burstcount(8'd0), .ram2_waitrequest(),
		.ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0), .ram2_byteenable(8'd0), .ram2_write(1'b0),
		.vbuf_reset_req(1'b0), .vbuf_address(28'd0), .vbuf_burstcount(8'd0), .vbuf_waitrequest(), .vbuf_readdata(),
		.vbuf_readdatavalid(), .vbuf_read(1'b0), .vbuf_writedata(128'd0), .vbuf_byteenable(16'd0), .vbuf_write(1'b0),
		.m_awid(), .m_awaddr(awa), .m_awlen(awl), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(), .m_awprot(),
		.m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(awv), .m_awready(awr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl), .m_wuser(),
		.m_wvalid(wv), .m_wready(wr), .m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(bv), .m_bready(),
		.m_arid(), .m_araddr(ara), .m_arlen(arl), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(), .m_arprot(),
		.m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(arv), .m_arready(arr),
		.m_rid(5'd0), .m_rdata(rd), .m_rresp(2'b00), .m_rlast(rl), .m_rvalid(rv), .m_rready(rr)
	);
end endgenerate

// ---- the memory's bytes: ddrlat's five regions of 512 KiB, one more for its framebuffer
reg [255:0] mem [0:131071]; reg [255:0] mw;
function [16:0] ix(input [39:0] a); ix = {a[25:23], a[18:5]}; endfunction
// ---- the DRAM: 8 banks of 4 KiB rows (two x16 dies side by side), open page; times in ns
localparam real tRCD = 18.0, tRP = 18.0, tWR = 18.0, tRAS = 42.0, tREFI = 3904.0, tRFC = 90.0;
real bank_t [0:7]; real act_t [0:7]; reg [16:0] row [0:7]; reg open_ [0:7];
real bus_t = 0, ref_t = tREFI, t, d; integer rb = 0, i, k, b;
initial for (i = 0; i < 8; i = i + 1) begin bank_t[i] = 0; act_t[i] = 0; row[i] = 0; open_[i] = 0; end
// one access of n beats at address a arriving at time t0; first: when its first 64 bytes are off the bus
task dram(input [39:0] a, input integer n, input isw, input ap, input real t0, output real first);
	begin
		while (ref_t < t0) begin   // per-bank refresh, in turn: the bank is closed and busy
			rb = (rb + 1) % 8; if (bank_t[rb] < ref_t) bank_t[rb] = ref_t; bank_t[rb] = bank_t[rb] + tRFC; open_[rb] = 0; ref_t = ref_t + tREFI / 8.0;
		end
		b = a[14:12]; t = (t0 > bank_t[b]) ? t0 : bank_t[b];
		if (!open_[b] || row[b] != a[31:15]) begin
			if (open_[b]) begin if (t < act_t[b] + tRAS) t = act_t[b] + tRAS; t = t + tRP; end
			act_t[b] = t; t = t + tRCD; row[b] = a[31:15]; open_[b] = 1;
		end
		if (t < bus_t) t = bus_t;
		k = (n + a[5] + 1) / 2;               // 64-byte column accesses, 8 memory clocks each
		bus_t = t + k * 8 * TCK;
		bank_t[b] = isw ? bus_t + RL * TCK + tWR : bus_t;
		if (ap) begin open_[b] = 0; bank_t[b] = ((bank_t[b] > act_t[b] + tRAS) ? bank_t[b] : act_t[b] + tRAS) + tRP; end
		first = t + RL * TCK + 2.5 + 8 * TCK;
	end
endtask
// ---- the port
real rq_t [0:63]; reg [39:0] rq_a [0:63]; reg [8:0] rq_n [0:63]; integer rq_w = 0, rq_r = 0, rb_i = 0;
real bq_t [0:63]; integer bq_w = 0, bq_r = 0; reg [39:0] wq_a [0:63]; reg [8:0] wq_n [0:63]; integer wq_w = 0, wq_r = 0, w_i = 0;
reg [288:0] wb [0:63]; reg [288:0] wt; integer wb_w = 0, wb_r = 0;   // W beats taken: AXI lets them come before their AW
always @(posedge clk) if (!rst) begin
	if (arv && arr) begin
		dram(ara, arl + 1, 1'b0, aru[0], $realtime + CYC * KP / 2 + (FIX + PIPE * TCK) / 2, d);
		rq_t[rq_w % 64] = d + (FIX + PIPE * TCK) / 2 + CYC * KP / 2; rq_a[rq_w % 64] = ara; rq_n[rq_w % 64] = arl + 1; rq_w = rq_w + 1;
	end
	if (awv && awr) begin wq_a[wq_w % 64] = awa; wq_n[wq_w % 64] = awl + 1; wq_w = wq_w + 1; end
	if (wv && wr) begin wb[wb_w % 64] = {wl, ws, wd}; wb_w = wb_w + 1; end
	while (wb_r < wb_w && wq_r < wq_w) begin
		wt = wb[wb_r % 64]; wb_r = wb_r + 1;
		mw = mem[ix(wq_a[wq_r % 64] + w_i * 32)];
		for (k = 0; k < 32; k = k + 1) if (wt[256 + k]) mw[k * 8 +: 8] = wt[k * 8 +: 8];
		mem[ix(wq_a[wq_r % 64] + w_i * 32)] = mw;
		w_i = w_i + 1;
		if (wt[288]) begin
			dram(wq_a[wq_r % 64], wq_n[wq_r % 64], 1'b1, 1'b0, $realtime + CYC * KP / 2, d);
			bq_t[bq_w % 64] = $realtime + BCYC * KP + BFIX; bq_w = bq_w + 1; w_i = 0; wq_r = wq_r + 1;
		end
	end
	bv <= 0;
	if (bq_r < bq_w) if (bq_t[bq_r % 64] <= $realtime) begin bv <= 1; bq_r = bq_r + 1; end
	if (!rv || rr) begin
		rv <= 0;
		if (rq_r < rq_w) if (rq_t[rq_r % 64] + (rb_i / 2) * 8 * TCK <= $realtime + KP) begin
			rv <= 1; rd <= mem[ix(rq_a[rq_r % 64] + rb_i * 32)]; rl <= rb_i + 1 == rq_n[rq_r % 64];
			if (rb_i + 1 == rq_n[rq_r % 64]) begin rb_i = 0; rq_r = rq_r + 1; end else rb_i = rb_i + 1;
		end
	end
	arr <= rq_w - rq_r < 16; awr <= (wq_w - wq_r < 8) && (bus_t < $realtime + 400.0); wr <= wb_w - wb_r < 32;
end

// ---- the run and its figures: ns, or cycles of the 125 MHz master
function real u(input integer rec, input integer w); u = m.res_mem[rec + w] + m.res_mem[rec + w + 1] * 4294967296.0; endfunction
function real n(input integer rec); n = m.res_mem[rec + 1]; endfunction
initial begin
	repeat (20) @(posedge clk); #0.5 rst = 0; repeat (4) @(posedge cclk); #0.5 crst = 0;
	repeat (2100) @(posedge cclk); #0.5 start = 1; @(posedge cclk); #0.5 start = 0;
	repeat (5) @(posedge cclk); wait (!busy); repeat (5) @(posedge cclk);
	$display("ROW %0.1f %0.1f %0.1f %0.1f %0.1f %0.1f | %0.1f %0.1f | %0.1f %0.1f %0.1f | min4 %0d errors %0d state %h",
		CP * u('h080, 9) / n('h080), CP * u('h0A0, 5) / n('h0A0), CP * u('h0A0, 9) / n('h0A0), CP * u('h0B0, 9) / n('h0B0),
		CP * u('h0C0, 9) / n('h0C0), CP * u('h0F0, 9) / n('h0F0),
		CP * u('h010, 12) / n('h010), CP * u('h020, 12) / n('h020),
		u('h030, 9) / n('h030), u('h040, 5) / n('h040), u('h040, 9) / (4 * (n('h040) + 1)),
		m.res_mem['h0A7], m.res_mem['h006], m.res_mem[2]);
	if (m.res_mem['h006] == 0 && m.res_mem[2][15:8] == 8'h0F) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #400_000_000; $display("ROW timeout, step %0d state %0d", m.step, m.st); $display("FAIL"); $finish; end
endmodule
