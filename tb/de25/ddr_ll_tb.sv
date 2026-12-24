// SPDX-License-Identifier: GPL-3.0-or-later
// ddr_ll alone (JOIN 0) or beside ddr_axi4 behind de25_axi_join (JOIN 1), against a slave that reorders as AXI allows.
// Arms D traffic, R run drops, Q reset requests, X a reset in mid-write, O one-sided resets (docs/DE25-DDR-LATENCY.md).
// B a client that takes read words only while BUSY is low: 1 to 255 words from every lane and page offset.
// W AWREADY low for 2,000 clocks while 16 to 29 reads pass a waiting write, then the written lines are read.
`timescale 1ns/1ps
`default_nettype none
module ddr_ll_tb;
parameter JOIN = 0;
parameter real CP = 8.0, KP = 5.0;      // c_clk and clk periods, ns
parameter MAXB = 16;
localparam [31:0] LO = 32'h1E00_0000, HI = 32'h4000_0000, OFS = 32'h8000_0000;
integer seed = 1, seed0, errors = 0, nops = 20000;
reg [8*4-1:0] arm = "D";
reg cclk = 0, clk = 0, crst = 1, rst = 1, run = 0;
always #(CP/2) cclk = ~cclk;
always #(KP/2) clk = ~clk;
`define ERR(m) begin errors = errors + 1; if (errors < 20) $display("ERROR %0t %s", $time, m); end
function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

// 128 KiB: [0, 64K) the client's (4 pages of 16 KiB, spread over the window), [64K, 128K) vbuf's
reg [7:0] mem [0:131071];
reg [7:0] refm [0:131071];
function [31:0] pbase(input [1:0] p);
	case (p) 0: pbase = LO; 1: pbase = 32'h2ABC_0000; 2: pbase = 32'h3000_4000; default: pbase = HI - 32'h4000; endcase
endfunction
function integer midx(input [31:0] a);     // core byte address to memory index, -1 when nobody's
	begin
		midx = -1;
		if (a >= LO && a < LO + 32'h4000) midx = a - LO;
		if (a >= 32'h2ABC_0000 && a < 32'h2ABC_4000) midx = 32'h4000 + (a - 32'h2ABC_0000);
		if (a >= 32'h3000_4000 && a < 32'h3000_8000) midx = 32'h8000 + (a - 32'h3000_4000);
		if (a >= HI - 32'h4000 && a < HI) midx = 32'hC000 + (a - (HI - 32'h4000));
		if (a >= 32'h2000_0000 && a < 32'h2001_0000) midx = 32'h10000 + (a - 32'h2000_0000);
	end
endfunction

// ---- the device under test
reg c_req = 0, c_rd = 0, c_wr = 0; reg [28:0] c_a = 0; reg [7:0] c_bc = 1, c_be = 0; reg [63:0] c_wd = 0;
wire c_wait, c_dv; wire [63:0] c_q;
wire l_idle, l_drained, l_rerr, l_open, l_oob;
wire [4:0] l_awid, l_arid; wire [39:0] l_awaddr, l_araddr; wire [7:0] l_awlen, l_arlen, l_awuser, l_aruser;
wire l_awv, l_awr, l_wl, l_wv, l_wr, l_bv, l_arv, l_arr, l_rv, l_rr; wire [255:0] l_wd; wire [31:0] l_ws;
wire m_awv, m_wv, m_arv, m_rr, m_wl; reg m_awr = 0, m_wr = 0, m_arr = 0, m_bv = 0, m_rv = 0, m_rl = 0;
wire [55:0] m_aw, m_ar; wire [255:0] m_wd; wire [31:0] m_ws; wire m_awid, m_arid; reg m_bid = 0, m_rid = 0;
reg [255:0] m_rd = 0;
ddr_ll #(.DDR_LO(LO), .DDR_HI(HI), .DDR_OFS(OFS), .ID(JOIN ? 5'd1 : 5'd0), .AXUSER(8'hE0), .MAXB(MAXB)) dut
(
	.c_clk(cclk), .c_rst(crst), .c_req(c_req), .c_address(c_a), .c_burstcount(c_bc), .c_waitrequest(c_wait),
	.c_readdata(c_q), .c_readdatavalid(c_dv), .c_read(c_rd), .c_writedata(c_wd), .c_byteenable(c_be), .c_write(c_wr),
	.clk(clk), .rst(rst), .run(run), .idle(l_idle), .drained(l_drained), .oob_ev(l_oob), .rerr(l_rerr), .port_open(l_open),
	.m_awid(l_awid), .m_awaddr(l_awaddr), .m_awlen(l_awlen), .m_awuser(l_awuser), .m_awvalid(l_awv), .m_awready(l_awr),
	.m_wdata(l_wd), .m_wstrb(l_ws), .m_wlast(l_wl), .m_wvalid(l_wv), .m_wready(l_wr),
	.m_bid(l_awid), .m_bresp(2'b00), .m_bvalid(l_bv), .m_bready(),
	.m_arid(l_arid), .m_araddr(l_araddr), .m_arlen(l_arlen), .m_aruser(l_aruser), .m_arvalid(l_arv), .m_arready(l_arr),
	.m_rid(l_arid), .m_rdata(m_rd), .m_rresp(2'b00), .m_rlast(m_rl), .m_rvalid(l_rv), .m_rready(l_rr)
);
reg v_rd = 0, v_wr = 0; reg [27:0] v_a = 0; reg [7:0] v_bc = 1; reg [127:0] v_wd = 0; reg [15:0] v_be = 0;
wire v_wait, v_dv; wire [127:0] v_q; wire a_rerr, a_idle;
generate if (JOIN) begin : g_j
	wire [39:0] a_awaddr, a_araddr; wire [7:0] a_awlen, a_arlen, a_awuser, a_aruser; wire a_awv, a_awr, a_wl, a_wv, a_wr, a_bv;
	wire a_arv, a_arr, a_rv, a_rr; wire [255:0] a_wd; wire [31:0] a_ws;
	ddr_axi4 #(.DDR_LO(LO), .DDR_HI(HI), .DDR_OFS(OFS), .RD_OUT(4), .WR_OUT(4), .MAXB(16)) other
	(
		.clk(clk), .rst(rst), .run(run), .idle(a_idle), .drained(), .oob(), .rerr(a_rerr), .port_open(),
		.ram1_clk(1'b0), .rst_ram1(1'b1), .ram1_reset_req(1'b0), .ram1_address(29'd0), .ram1_burstcount(8'd0), .ram1_waitrequest(),
		.ram1_readdata(), .ram1_readdatavalid(), .ram1_read(1'b0), .ram1_writedata(64'd0), .ram1_byteenable(8'd0), .ram1_write(1'b0),
		.ram2_clk(1'b0), .rst_ram2(1'b1), .ram2_reset_req(1'b0), .ram2_address(29'd0), .ram2_burstcount(8'd0), .ram2_waitrequest(),
		.ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0), .ram2_byteenable(8'd0), .ram2_write(1'b0),
		.vbuf_reset_req(1'b0), .vbuf_address(v_a), .vbuf_burstcount(v_bc), .vbuf_waitrequest(v_wait), .vbuf_readdata(v_q),
		.vbuf_readdatavalid(v_dv), .vbuf_read(v_rd), .vbuf_writedata(v_wd), .vbuf_byteenable(v_be), .vbuf_write(v_wr),
		.m_awid(), .m_awaddr(a_awaddr), .m_awlen(a_awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(), .m_awprot(),
		.m_awqos(), .m_awuser(a_awuser), .m_awregion(), .m_awvalid(a_awv), .m_awready(a_awr),
		.m_wdata(a_wd), .m_wstrb(a_ws), .m_wlast(a_wl), .m_wuser(), .m_wvalid(a_wv), .m_wready(a_wr),
		.m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(a_bv), .m_bready(),
		.m_arid(), .m_araddr(a_araddr), .m_arlen(a_arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(), .m_arprot(),
		.m_arqos(), .m_aruser(a_aruser), .m_arregion(), .m_arvalid(a_arv), .m_arready(a_arr),
		.m_rid(5'd0), .m_rdata(m_rd), .m_rresp(2'b00), .m_rlast(m_rl), .m_rvalid(a_rv), .m_rready(a_rr)
	);
	de25_axi_join join_u
	(
		.clk(clk), .rst(rst),
		.a_aw({a_awlen, a_awuser, a_awaddr}), .a_awvalid(a_awv), .a_awready(a_awr), .a_w({a_wl, a_ws, a_wd}), .a_wvalid(a_wv),
		.a_wready(a_wr), .a_bvalid(a_bv), .a_ar({a_arlen, a_aruser, a_araddr}), .a_arvalid(a_arv), .a_arready(a_arr), .a_rvalid(a_rv), .a_rready(a_rr),
		.b_aw({l_awlen, l_awuser, l_awaddr}), .b_awvalid(l_awv), .b_awready(l_awr), .b_w({l_wl, l_ws, l_wd}), .b_wvalid(l_wv),
		.b_wready(l_wr), .b_bvalid(l_bv), .b_ar({l_arlen, l_aruser, l_araddr}), .b_arvalid(l_arv), .b_arready(l_arr), .b_rvalid(l_rv), .b_rready(l_rr),
		.m_aw(m_aw), .m_awid(m_awid), .m_awvalid(m_awv), .m_awready(m_awr), .m_w({m_wl, m_ws, m_wd}), .m_wvalid(m_wv), .m_wready(m_wr),
		.m_bid(m_bid), .m_bvalid(m_bv), .m_ar(m_ar), .m_arid(m_arid), .m_arvalid(m_arv), .m_arready(m_arr),
		.m_rid(m_rid), .m_rvalid(m_rv), .m_rready(m_rr)
	);
end
else begin : g_a
	assign m_aw = {l_awlen, l_awuser, l_awaddr}; assign m_awv = l_awv; assign l_awr = m_awr; assign m_awid = 0;
	assign {m_wl, m_ws, m_wd} = {l_wl, l_ws, l_wd}; assign m_wv = l_wv; assign l_wr = m_wr; assign l_bv = m_bv;
	assign m_ar = {l_arlen, l_aruser, l_araddr}; assign m_arv = l_arv; assign l_arr = m_arr; assign m_arid = 0;
	assign l_rv = m_rv; assign m_rr = l_rr; assign a_rerr = 0; assign a_idle = 1; assign v_wait = 1; assign v_dv = 0; assign v_q = 0;
end endgenerate

// ---- the slave: 16 write and 16 read slots. ws_ord/rs order is slot order; per ID, B and R keep it
reg        ws_v [0:15], ws_f [0:15], ws_l [0:15], ws_id [0:15]; reg [31:0] ws_a [0:15]; reg [7:0] ws_n [0:15]; integer ws_c [0:15];
reg [287:0] ws_d [0:255];
integer ws_h = 0, ws_t = 0, ws_w = 0;             // oldest unanswered, tail, the burst taking W
reg [31:0] rs_a [0:15]; reg [7:0] rs_n [0:15]; reg rs_id [0:15], rs_v [0:15]; reg [15:0] rs_s [0:15]; reg [255:0] rs_d [0:255];
integer rs_t = 0, rs_cur = -1, rs_b = 0;
reg aw_dead = 0; integer nhold = 0;           // arm W: AWREADY held low; clocks ddr_ll held its reads
integer i, j, k, q, naw = 0, nar = 0, starts = 0, stall = 0;
reg p_awv = 0, p_arv = 0, p_wv = 0; reg [55:0] p_aw, p_ar; reg [288:0] p_w;
initial for (i = 0; i < 16; i = i + 1) begin ws_v[i] = 0; rs_v[i] = 0; ws_l[i] = 0; ws_f[i] = 0; rs_s[i] = 0; end
reg [287:0] wt; reg [255:0] rt;
task land(input integer s);
	begin
		for (j = 0; j <= ws_n[s]; j = j + 1) begin
			wt = ws_d[s * 16 + j];
			for (k = 0; k < 32; k = k + 1) if (wt[256 + k]) begin
				q = midx(ws_a[s] + j * 32 + k);
				if (q < 0) `ERR("write outside the traffic") else mem[q] = wt[k * 8 +: 8];
			end
		end
		ws_l[s] = 1;
	end
endtask
task samp(input integer s, input integer b);
	begin
		for (k = 0; k < 32; k = k + 1) begin q = midx(rs_a[s] + b * 32 + k); rt[k * 8 +: 8] = (q < 0) ? 8'hEE : mem[q]; end
		rs_d[s * 16 + b] = rt; rs_s[s][b] = 1;
	end
endtask
integer sl, old, nn, blk0, blk1;
always @(posedge clk) begin
	// what the masters did in the cycle now ending
	if (!rst) begin
		if (p_awv && (!m_awv || m_aw !== p_aw)) `ERR("AW changed before its ready")
		if (p_arv && (!m_arv || m_ar !== p_ar)) `ERR("AR changed before its ready")
		if (p_wv && (!m_wv || {m_wl, m_ws, m_wd} !== p_w)) `ERR("W changed before its ready")
	end
	p_awv <= m_awv & ~m_awr; p_aw <= m_aw; p_arv <= m_arv & ~m_arr; p_ar <= m_ar; p_wv <= m_wv & ~m_wr; p_w <= {m_wl, m_ws, m_wd};
	if (m_awv && m_awr) begin
		sl = ws_t % 16; ws_v[sl] = 1; ws_f[sl] = 0; ws_l[sl] = 0; ws_id[sl] = m_awid; ws_a[sl] = m_aw[31:0] - OFS; ws_n[sl] = m_aw[55:48]; ws_c[sl] = 0;
		ws_t = ws_t + 1; naw = naw + 1; starts = starts + 1;
		if (m_aw[4:0] != 0 || m_aw[11:0] + (m_aw[55:48] + 1) * 32 > 4096 || m_aw[39:32] != 0) `ERR("bad AW")
	end
	if (m_wv && m_wr) begin
		sl = ws_w % 16;
		if (ws_w >= ws_t) `ERR("W before its AW")
		ws_d[sl * 16 + ws_c[sl]] = {m_ws, m_wd};
		if (m_wl !== (ws_c[sl] == ws_n[sl])) `ERR("WLAST")
		ws_c[sl] = ws_c[sl] + 1;
		if (m_wl) begin ws_f[sl] = 1; ws_w = ws_w + 1; end
	end
	if (m_arv && m_arr) begin
		sl = rs_t % 16; if (rs_v[sl]) `ERR("read slots")
		rs_v[sl] = 1; rs_id[sl] = m_arid; rs_a[sl] = m_ar[31:0] - OFS; rs_n[sl] = m_ar[55:48]; rs_s[sl] = 0; rs_t = rs_t + 1; nar = nar + 1; starts = starts + 1;
		if (m_ar[4:0] != 0 || m_ar[11:0] + (m_ar[55:48] + 1) * 32 > 4096 || m_ar[39:32] != 0) `ERR("bad AR")
	end
	if (m_rv && !m_rr && !JOIN) `ERR("RREADY low")
	// a write lands when it likes, after the older ones of its ID; a read's beat is sampled when it likes
	blk0 = 0; blk1 = 0;
	for (nn = ws_h; nn < ws_t; nn = nn + 1) begin
		sl = nn % 16;
		if (ws_v[sl] && !ws_l[sl]) begin
			if (ws_f[sl] && !(ws_id[sl] ? blk1 : blk0) && rnd(12) == 0) land(sl);
			else if (ws_id[sl]) blk1 = 1; else blk0 = 1;
		end
	end
	for (i = 0; i < 16; i = i + 1) if (rs_v[i]) for (nn = 0; nn <= rs_n[i]; nn = nn + 1) if (!rs_s[i][nn] && rnd(20) == 0) samp(i, nn);
	// B: the oldest unanswered write of a random ID, once it has landed
	m_bv <= 0;
	if (rnd(3) == 0) begin
		j = JOIN ? rnd(2) : 0; old = -1;
		for (nn = ws_h; nn < ws_t; nn = nn + 1) if (old < 0 && ws_v[nn % 16] && ws_id[nn % 16] == j[0]) old = nn % 16;
		if (old >= 0) if (ws_l[old]) begin m_bv <= 1; m_bid <= j[0]; ws_v[old] = 0; end
	end
	while (ws_h < ws_t && !ws_v[ws_h % 16]) ws_h = ws_h + 1;
	// R: the oldest burst of a random ID, its beats in order
	if (!m_rv || m_rr) begin
		m_rv <= 0;
		if (rs_cur < 0 && rnd(4) == 0) begin
			old = -1; j = JOIN ? rnd(2) : 0;
			for (nn = (rs_t > 16) ? rs_t - 16 : 0; nn < rs_t; nn = nn + 1) if (old < 0 && rs_v[nn % 16] && rs_id[nn % 16] == j[0]) old = nn % 16;
			rs_cur = old; rs_b = 0;
		end
		if (rs_cur >= 0 && rnd(8) != 0) begin
			if (!rs_s[rs_cur][rs_b]) samp(rs_cur, rs_b);
			m_rv <= 1; m_rd <= rs_d[rs_cur * 16 + rs_b]; m_rid <= rs_id[rs_cur]; m_rl <= rs_b == rs_n[rs_cur];
			if (rs_b == rs_n[rs_cur]) begin rs_v[rs_cur] = 0; rs_cur = -1; end else rs_b = rs_b + 1;
		end
	end
	m_awr <= rnd(3) != 0 && (ws_t - ws_h) < 14 && !aw_dead; m_wr <= rnd(4) != 0; m_arr <= rnd(3) != 0 && !rs_v[rs_t % 16] && !rs_v[(rs_t + 1) % 16];
	if (rst) begin
		for (i = 0; i < 16; i = i + 1) begin if (ws_v[i] && ws_f[i] && !ws_l[i]) land(i); ws_v[i] = 0; rs_v[i] = 0; end
		ws_h = ws_t; ws_w = ws_t; rs_cur = -1; m_bv <= 0; m_rv <= 0; m_awr <= 0; m_wr <= 0; m_arr <= 0;
	end
end

// ---- the client: commands on cclk, a queue of expected words
reg [63:0] eq [0:4095]; reg eqx [0:4095]; reg [28:0] eqa [0:4095]; integer eq_w = 0, eq_r = 0; reg loose = 0; integer nrd = 0, zeros = 0;
reg strict = 0; integer nblk = 0;      // arm B: no command is up while words are owed, so BUSY may not hide one
always @(posedge cclk) if (c_dv) begin
	if (strict && dut.rblk) nblk = nblk + 1;
	if (strict && c_wait) `ERR("a read word came while BUSY")
	if (eq_r == eq_w) `ERR("a word nobody asked for")
	else begin
		if (c_q !== eq[eq_r % 4096] && !(eqx[eq_r % 4096] && c_q === 64'd0)) begin
			errors = errors + 1;
			if (errors < 20) $display("ERROR %0t read %h: %h, want %h", $time, {eqa[eq_r % 4096], 3'd0}, c_q, eq[eq_r % 4096]);
		end
		if (c_q === 64'd0) zeros = zeros + 1;
		eq_r = eq_r + 1; nrd = nrd + 1;
	end
end
integer cs = 77; function integer cr(input integer n); cr = $unsigned($random(cs)) % n; endfunction
reg [31:0] hot = LO; integer x, y, z, op, n, w; reg inwin; reg [31:0] a; reg [63:0] et;
task cyc; begin @(posedge cclk); #0.2; end endtask
// present the command set up in c_a, c_bc (and c_wd, c_be) until the edge that takes it
task put(input isrd);
	begin
		if (!cclk) `ERR("bench: a command set up past the falling edge is taken twice")
		c_rd = isrd; c_wr = !isrd;
		@(negedge cclk);
		while (c_wait) begin
			stall = stall + 1; if (stall > 200000) begin $display("TIMEOUT client held"); $display("FAIL"); $finish; end
			@(negedge cclk);
		end
		stall = 0;
	end
endtask
task expect_rd(input zero);      // the words of the read in a, n
	for (x = 0; x < n; x = x + 1) begin
		w = midx(a + x * 8); et = 0;
		if (!zero) for (y = 0; y < 8; y = y + 1) et[y * 8 +: 8] = refm[w + y];
		eq[eq_w % 4096] = et; eqx[eq_w % 4096] = loose; eqa[eq_w % 4096] = a[31:3] + x; eq_w = eq_w + 1;
	end
endtask
task model_wr;                   // c_wd, c_be at a + x * 8
	for (y = 0; y < 8; y = y + 1) if (c_be[y]) refm[midx(a + x * 8) + y] = c_wd[y * 8 +: 8];
endtask
task ops(input integer cnt);
	begin cyc;
	for (op = 0; op < cnt; op = op + 1) begin
		// an address: near the last one, or elsewhere in the four pages
		if (cr(3) == 0) hot = pbase(cr(4)) + (cr(512) * 32);
		a = hot + cr(12) * 8 - 32; if (midx(a) < 0 || midx(a) >= 65536) a = hot;
		inwin = 1;
		n = (cr(4) != 0) ? 1 + cr(4) : (cr(8) == 0) ? 1 + cr(255) : 1 + cr(40);
		if (cr(2)) n = 1;
		if (cr(40) == 0) begin a = (cr(2)) ? LO - 8 * (1 + cr(4)) : HI - 8; inwin = 0; n = 5 + cr(8); end
		else if (midx(a + n * 8 - 1) != midx(a) + n * 8 - 1) n = 1;
		c_a = a[31:3]; c_bc = n;
		if (cr(5) < 2) begin
			expect_rd(!inwin || c_req); put(1); cyc; c_rd = 0;
			while (eq_w - eq_r > 3000) cyc;
		end
		else for (x = 0; x < n; x = x + 1) begin
			c_wd = {$random(cs), $random(cs)}; c_be = (cr(3) == 0) ? $random(cs) : 8'hFF;
			put(0);
			if (inwin && !c_req) model_wr;
			cyc; c_wr = 0;
			if (cr(6) == 0) repeat (cr(12)) cyc;
		end
		if (cr(3) == 0) repeat (cr(20)) cyc;
		if (cr(300) == 0) repeat (200) cyc;
	end end
endtask
// arm B: nw one-word writes inside the read's words, then the read, then nothing until its last word
task strict_rd(input [31:0] ba, input integer len, input integer nw);
	begin
		a = ba;
		for (rr = 0; rr < nw; rr = rr + 1) begin
			x = cr(len); c_a = ba[31:3] + x; c_bc = 1; c_wd = {$random(cs), $random(cs)}; c_be = (cr(3) == 0) ? $random(cs) : 8'hFF;
			put(0); model_wr; cyc; c_wr = 0;
		end
		n = len; c_a = ba[31:3]; c_bc = len;
		expect_rd(0); put(1); cyc; c_rd = 0;
		z = 0; while (eq_r != eq_w && z < 20000) begin cyc; z = z + 1; end
		if (eq_r != eq_w) begin `ERR("words owed") eq_r = eq_w; end
	end
endtask
task settle;     // every word back, every line out
	begin z = 0; while (eq_r != eq_w && z < 100000) begin cyc; z = z + 1; end if (eq_r != eq_w) `ERR("words owed") repeat (600) cyc; end
endtask
task compare(input integer lo_, input integer hi_);
	for (x = lo_; x < hi_; x = x + 1) if (mem[x] !== refm[x]) begin errors = errors + 1; if (errors < 20) $display("ERROR memory %h: %h, want %h", x, mem[x], refm[x]); end
endtask

// vbuf's client (JOIN 1), on clk
integer vs = 99, vo, vn, vx, vy, vw = 0, vr = 0; reg [127:0] ve [0:1023]; reg [127:0] vt; reg v_on = 0, v_done = 1;
always @(posedge clk) if (v_dv) begin if (v_q !== ve[vr % 1024]) `ERR("vbuf word") vr = vr + 1; end
initial forever begin
	@(posedge clk); #0.2;
	if (v_on) begin
		v_done = 0; vn = 1 + $unsigned($random(vs)) % 16; vo = ($unsigned($random(vs)) % 4000) * 16; if (vo + vn * 16 > 65536) vn = 1;
		v_a = (32'h2000_0000 + vo) >> 4; v_bc = vn;
		if ($random(vs) & 1) begin
			for (vx = 0; vx < vn; vx = vx + 1) begin
				for (vy = 0; vy < 16; vy = vy + 1) vt[vy * 8 +: 8] = refm[65536 + vo + vx * 16 + vy];
				ve[(vw + vx) % 1024] = vt;
			end
			v_rd = 1; @(negedge clk); while (v_wait) @(negedge clk); vw = vw + vn; @(posedge clk); #0.2; v_rd = 0;
		end
		else for (vx = 0; vx < vn; vx = vx + 1) begin
			v_wd = {$random(vs), $random(vs), $random(vs), $random(vs)}; v_be = $random(vs);
			v_wr = 1; @(negedge clk); while (v_wait) @(negedge clk);
			for (vy = 0; vy < 16; vy = vy + 1) if (v_be[vy]) refm[65536 + vo + vx * 16 + vy] = v_wd[vy * 8 +: 8];
			@(posedge clk); #0.2; v_wr = 0;
		end
		while (vw - vr > 500) @(posedge clk);
	end
	else begin while (vw != vr) @(posedge clk); v_done = 1; end
end

// idle: nothing starts while it is high; drained implies idle
integer st0 = 0;
always @(posedge clk) begin
	if (l_idle && !rst && (l_awv | l_arv | l_wv)) `ERR("a valid under idle")
	if (l_drained && !l_idle) `ERR("drained without idle")
end
integer t, rr, oobn = 0;
always @(posedge clk) if (dut.ar_hold === 1'b1) nhold = nhold + 1;
always @(posedge clk) if (l_oob) oobn = oobn + 1;
initial begin
	if ($value$plusargs("seed=%d", seed)) begin end seed0 = seed; begin cs = seed * 7919 + 1; vs = seed * 104729 + 3; end
	if (!$value$plusargs("arm=%s", arm)) arm = "D";
	if ($value$plusargs("n=%d", nops)) ;
	for (i = 0; i < 131072; i = i + 1) begin mem[i] = $random(seed); refm[i] = mem[i]; end
	repeat (10) @(posedge clk); #0.2 rst = 0; repeat (7) cyc; crst = 0;
	repeat (20) @(posedge clk); if (!l_idle) `ERR("not idle before run")
	run = 1; v_on = JOIN;
	case (arm)
		"R": for (t = 0; t < 12; t = t + 1) begin
			ops(nops / 60); settle; v_on = 0; wait (v_done); repeat (600) @(posedge clk); compare(0, 65536);
			// run falls in traffic: a read is zeros or right (this client only reads meanwhile)
			loose = 1;
			fork
				begin
					repeat (cr(400)) @(posedge clk); run = 0; repeat (500 + rnd(400)) @(posedge clk);
					if (!l_idle) `ERR("idle did not rise") st0 = starts; repeat (300) @(posedge clk);
					if (starts != st0) `ERR("started while idle") run = 1;
				end
				begin cyc; for (rr = 0; rr < 120; rr = rr + 1) begin
					a = pbase(cr(4)) + cr(400) * 32; n = 1 + cr(60); c_a = a[31:3]; c_bc = n;
					expect_rd(0); put(1); cyc; c_rd = 0; repeat (cr(30)) cyc;
				end end
			join
			settle; loose = 0; v_on = JOIN;
		end
		"Q": for (t = 0; t < 40; t = t + 1) begin
			ops(nops / 80); c_req = 1; ops(20 + cr(20)); repeat (300) cyc; c_req = 0;
			// a write burst cut by the request: the port completes it with empty beats
			a = pbase(1) + cr(100) * 32; c_a = a[31:3]; c_bc = 40;
			for (x = 0; x < 9; x = x + 1) begin c_wd = {$random(cs), $random(cs)}; c_be = 8'hFF; put(0); model_wr; cyc; end
			c_wr = 0; c_req = 1; repeat (300) cyc; c_req = 0; cyc;
		end
		"O": for (t = 0; t < 6; t = t + 1) begin
			ops(nops / 40); settle; v_on = 0; wait (v_done); repeat (600) @(posedge clk); run = 0; repeat (200) @(posedge clk);
			if (!l_drained) `ERR("not drained")
			if (t & 1) begin @(posedge clk); #0.2 rst = 1; repeat (5) @(posedge clk); #0.2 rst = 0; end
			else begin cyc; crst = 1; repeat (5) cyc; crst = 0; end
			repeat (60) cyc; run = 1; repeat (60) cyc;
			if (l_open || !c_wait) `ERR("open after one side's reset")
			run = 0; repeat (20) @(posedge clk); #0.2 rst = 1; crst = 1; repeat (12) @(posedge clk); #0.2 rst = 0; repeat (cr(30)) cyc; crst = 0;
			repeat (60) cyc; if (!l_open) `ERR("not open after both resets") run = 1; v_on = JOIN;
		end
		"X": for (t = 0; t < 40; t = t + 1) begin
			ops(nops / 100); v_on = 0; wait (v_done); repeat (600) @(posedge clk); cyc;
			for (rr = 0; rr < 20 + cr(30); rr = rr + 1) begin
				a = pbase(cr(4)) + cr(500) * 32; c_a = a[31:3]; c_bc = 1; c_wd = {$random(cs), $random(cs)}; c_be = 8'hFF; put(0); cyc; c_wr = 0;
				if (cr(2)) repeat (cr(9)) cyc;
			end
			crst = 1; run = 0; z = 0;
			while (!l_drained && z < 3000) begin @(posedge clk); z = z + 1; end
			if (!l_drained) `ERR("a client reset in mid-write: drained never rose")
			#0.2 rst = 1; eq_r = eq_w; repeat (12) @(posedge clk); #0.2 rst = 0; cyc; crst = 0;
			for (x = 0; x < 131072; x = x + 1) refm[x] = mem[x];     // the cut writes may or may not have landed
			run = 1; repeat (80) cyc; v_on = JOIN;
		end
		"B": begin
			// 255 lengths by 4 lanes; for each lane the line walks all 128 of a 4 KiB page (steps of 37 + 4, odd)
			cyc; strict = 1;
			for (t = 0; t < 1020; t = t + 1)
				strict_rd(pbase(cr(4)) + cr(2) * 4096 + ((t / 4 * 37 + t) % 128) * 32 + (t % 4) * 8, 1 + t / 4, cr(4));
			strict = 0;
			if (nblk == 0) `ERR("arm B: no word came with a read part still to be issued")
		end
		"W": begin
			for (t = 0; t < 12; t = t + 1) begin
				ops(nops / 40); settle;
				@(posedge clk); #0.2 aw_dead = 1; repeat (4) @(posedge clk); cyc;
				// two lines, two AWs: the first fills the AW register, the second waits at its FIFO's head
				for (rr = 0; rr < 2; rr = rr + 1) begin
					a = pbase(1) + (rr ? 32'h800 : 32'h200); x = 0; c_a = a[31:3]; c_bc = 1; c_be = 8'hFF;
					c_wd = {$random(cs), $random(cs)}; put(0); model_wr; cyc; c_wr = 0;
				end
				repeat (20) cyc;
				fork
					begin repeat (2000) @(posedge clk); #0.2 aw_dead = 0; end
					// one line each, never a written one's place in its page: none waits for a write
					for (rr = 16 + cr(14); rr > 0; rr = rr - 1) begin
						a = pbase(0) + (32 + cr(24)) * 32; n = 1 + cr(4); c_a = a[31:3]; c_bc = n; expect_rd(0); put(1); cyc; c_rd = 0;
					end
				join
				cyc;                         // the join may come at any phase of cclk
				for (rr = 2; rr > 0; rr = rr - 1) begin
					a = pbase(1) + (rr == 2 ? 32'h800 : 32'h200); n = 4; c_a = a[31:3]; c_bc = n; expect_rd(0); put(1); cyc; c_rd = 0;
				end
				settle;
			end
			if (nhold == 0) `ERR("arm W: the reads were never held")
		end
		default: ops(nops);
	endcase
	settle; v_on = 0; wait (v_done); repeat (600) @(posedge clk); repeat (400) @(posedge clk);
	compare(0, JOIN ? 131072 : 65536);
	run = 0; repeat (100) @(posedge clk); if (!l_idle || !l_drained) `ERR("not idle and drained at the end")
	if (l_rerr || a_rerr) `ERR("rerr")
	$display("arm %0s seed %0d: %0d words read (%0d zero), %0d AW, %0d AR, oob %0d, %0d errors", arm, seed0, nrd, zeros, naw, nar, oobn, errors);
	if (errors != 0) $display("FAIL"); else $display("PASS");
	$finish;
end
initial begin #60_000_000; $display("TIMEOUT"); $display("FAIL"); $finish; end
endmodule
