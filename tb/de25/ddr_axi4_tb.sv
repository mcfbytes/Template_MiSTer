//============================================================================
//  ddr_axi4_tb.sv -- part of the DE25 framework
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

// Bench for sys/de25/ddr_axi4.sv. Three Avalon client models (ram1 64-bit, ram2 64-bit, vbuf 128-bit) on unrelated
// clocks against an AXI4 slave memory model with random stalls on all five channels, W ahead of or behind AW,
// read data sampled at AR or at the beat, writes applied at the last W or at B, and protocol assertions (4 KiB,
// AxSIZE 5, INCR, ID 0, WLAST, the window, AxCACHE 2, AxPROT 3, AxUSER 0xE0, WUSER 0, QoS/region/lock 0, valid
// stability, no master stall inside a W burst).
// Memory: three tracked areas of 192 KiB (at the window's low end, its high end and the middle), each split into
// one 64 KiB partition per client, so each client's reads have one right answer: the reference bytes as of the
// read's acceptance. Arms (+arm=):
//   D  run high: random bursts, out-of-window bursts, client resets mid-burst, stopped client clocks; exact data,
//      every in-window byte written exactly as often as the clients wrote it, the oob count
//   R  run storms (random falls, pulses, long lows) then stable phases: during a storm each read word is zero or
//      a value its bytes have held, each landed byte a value a client wrote, a read whose run stayed low returns
//      zeros, idle rises within the stated bound, nothing starts while run is low, clients are not held after
//      idle; each stable phase after a storm is checked exactly, so any desync a storm left shows there
//   E  as D, with SLVERR answered on some 4 KiB pages: rerr rises, those reads return zeros, those writes land not
//   N  the slave stops answering with a transaction in flight: idle stays 0, the other ports keep being served
//   X  (built with DDR_TB_XSTART) every register starts X; after reset none is X, and a D run follows
//   F  force: every state register is deposited with each encoding of its low bits (and edge and random values),
//      then reset: idle returns, the AXI valids are low, and an exact traffic phase follows; 64 trials
//   A  directed: ram1/ram2 word 0x0400_0000 at AxADDR 0xA000_0000, vbuf word 0x01E0_0000 at 0x9E00_0000, and on
//      a 64-bit and the 128-bit port a burst just below, across, at, and just past each end of the window
//   W  warm reboot: the reset rises inside a W burst and inside an R burst; VALIDs low a cycle after its edge,
//      none in reset, the clients held by waitrequest, then served exactly again
//   T  throughput against a fixed-latency slave (prints figures)
// Plusargs: +lw_seed=N, +nb=N (bursts per client), +clkp=PS (clk period, ps).
// Build defines: TB_RD_OUT, TB_WR_OUT, TB_MAXB, TB_DA.

`timescale 1ns/1ps
`default_nettype none

`ifndef TB_RD_OUT
`define TB_RD_OUT 1
`endif
`ifndef TB_WR_OUT
`define TB_WR_OUT 1
`endif
`ifndef TB_MAXB
`define TB_MAXB 16
`endif
`ifndef TB_DA
`define TB_DA 5
`endif

`define ERR(m) begin ddr_axi4_tb.errors = ddr_axi4_tb.errors + 1; if (ddr_axi4_tb.errors <= 30) $display("ERROR t=%0t %s", $time, m); end

module ddr_axi4_tb;

localparam RD_OUT = `TB_RD_OUT;
localparam WR_OUT = `TB_WR_OUT;
localparam MAXB   = `TB_MAXB;
localparam DA     = `TB_DA;
localparam [31:0] LO = 32'h1E00_0000, HI = 32'h4000_0000, OFS = 32'h8000_0000;
localparam integer PS = 32'h1_0000;
localparam integer NB = 9 * PS + 4096;
localparam [31:0] AB0 = LO, AB1 = HI - 3 * PS, AB2 = 32'h2ABC_0000, AB3 = 32'h2000_0000;   // AB3: arm A's page

integer errors = 0;
integer seed = 1;
integer nb_target = 1200;
reg [8*4-1:0] arm = "D";
integer clkp = 10000;

// ---------------------------------------------------------------- memory
reg  [7:0] mem   [0:NB-1];
reg  [7:0] refm  [0:NB-1];
reg [15:0] mcnt  [0:NB-1];
reg [15:0] rwcnt [0:NB-1];
reg  [7:0] hbase [0:NB-1];
reg  [7:0] hv    [0:NB*4-1];
reg  [2:0] hn    [0:NB-1];
integer mode = 0;          // 0 exact, 1 storm
integer poison = 0;        // arm E
integer t_run_hi = 0;      // last time (ns) run was 1

function integer idx_core(input [31:0] a);
	begin
		if (a >= AB0 && a < AB0 + 3 * PS) idx_core = a - AB0;
		else if (a >= AB1 && a < AB1 + 3 * PS) idx_core = 3 * PS + (a - AB1);
		else if (a >= AB2 && a < AB2 + 3 * PS) idx_core = 6 * PS + (a - AB2);
		else if (a >= AB3 && a < AB3 + 4096) idx_core = 9 * PS + (a - AB3);
		else idx_core = -1;
	end
endfunction

function [31:0] part_base(input integer cid, input integer area);
	begin
		case (area)
			0: part_base = AB0 + cid * PS;
			1: part_base = AB1 + ((cid + 2) % 3) * PS;
			default: part_base = AB2 + ((cid + 1) % 3) * PS;
		endcase
	end
endfunction

function integer poisoned(input [31:0] a);
	poisoned = poison && idx_core(a) >= 0 && ((a >> 12) & 7) == 5;
endfunction

function [7:0] nz(input [7:0] v);
	nz = (v == 8'd0) ? 8'h5A : v;
endfunction

function integer in_set(input integer i, input [7:0] v, input integer with_base);
	integer k;
	begin
		in_set = 0;
		if (hn[i] == 3'd7) in_set = 1;
		if (with_base && v == hbase[i]) in_set = 1;
		for (k = 0; k < 4; k = k + 1) if (k < hn[i] && hv[i * 4 + k] == v) in_set = 1;
	end
endfunction

integer trace_idx = -1;
task ref_write(input integer i, input [7:0] v);
	begin
		if (i == trace_idx) $display("trace t=%0t accepted %h (count %0d)", $time, v, rwcnt[i] + 1);
		refm[i]  = v;
		rwcnt[i] = rwcnt[i] + 16'd1;
		if (hn[i] < 3'd4) begin hv[i * 4 + hn[i]] = v; hn[i] = hn[i] + 3'd1; end
		else hn[i] = 3'd7;
	end
endtask

task resync;
	integer i;
	begin
		for (i = 0; i < NB; i = i + 1) begin
			refm[i] = mem[i]; hbase[i] = mem[i]; hn[i] = 3'd0; rwcnt[i] = mcnt[i];
		end
	end
endtask

integer ii;
initial begin
	for (ii = 0; ii < NB; ii = ii + 1) begin
		mem[ii]  = nz((ii * 37 + (ii >> 8) * 11 + 3) & 8'hFF);
		mcnt[ii] = 16'd0;
	end
	resync;
end

// ---------------------------------------------------------------- clocks and resets
reg clk = 1'b0, c1 = 1'b0, c2 = 1'b0;
reg c1_stop = 1'b0, c2_stop = 1'b0;
real P1 = 18.626, P2 = 40.690;
always #(clkp / 2000.0) clk = ~clk;
always begin #(P1 / 2.0); if (!c1_stop || c1) c1 = ~c1; end
always begin #(P2 / 2.0); if (!c2_stop || c2) c2 = ~c2; end

reg rst = 1'b1, rst1 = 1'b1, rst2 = 1'b1;
reg run = 1'b0;

// ---------------------------------------------------------------- DUT
wire [28:0] a1, a2; wire [27:0] a3;
wire  [7:0] bc1, bc2, bc3;
wire        wr1, wr2, wr3, rd1, rd2, rd3, wq1, wq2, wq3, rv1, rv2, rv3, rq1, rq2, rq3;
wire [63:0] wd1, wd2, rdd1, rdd2;
wire [127:0] wd3, rdd3;
wire  [7:0] be1, be2;
wire [15:0] be3;
wire        idle, rerr;
wire [15:0] oob;

wire  [4:0] awid, arid;
wire [39:0] awaddr, araddr;
wire  [7:0] awlen, arlen, awuser, aruser;
wire  [2:0] awsize, arsize, awprot, arprot;
wire  [1:0] awburst, arburst;
wire        awlock, arlock, awvalid, arvalid, wvalid, wlast, bready, rready;
wire  [3:0] awcache, arcache, awqos, arqos, awregion, arregion;
wire  [7:0] wuser;
wire [255:0] wdata;
wire [31:0] wstrb;
reg         awready = 1'b0, wready = 1'b0, arready = 1'b0;
reg         bvalid = 1'b0, rvalid = 1'b0, rlast = 1'b0;
reg   [1:0] bresp = 2'd0, rresp = 2'd0;
reg [255:0] rdata = 256'd0;
reg   [4:0] bid = 5'd0, rid = 5'd0;

ddr_axi4 #(.RD_OUT(RD_OUT), .WR_OUT(WR_OUT), .MAXB(MAXB), .DA(DA)) dut
(
	.clk(clk), .rst(rst), .run(run), .idle(idle), .oob(oob), .rerr(rerr),
	.ram1_clk(c1), .rst_ram1(rst1), .ram1_reset_req(rq1), .ram1_address(a1), .ram1_burstcount(bc1),
	.ram1_waitrequest(wq1), .ram1_readdata(rdd1), .ram1_readdatavalid(rv1), .ram1_read(rd1),
	.ram1_writedata(wd1), .ram1_byteenable(be1), .ram1_write(wr1),
	.ram2_clk(c2), .rst_ram2(rst2), .ram2_reset_req(rq2), .ram2_address(a2), .ram2_burstcount(bc2),
	.ram2_waitrequest(wq2), .ram2_readdata(rdd2), .ram2_readdatavalid(rv2), .ram2_read(rd2),
	.ram2_writedata(wd2), .ram2_byteenable(be2), .ram2_write(wr2),
	.vbuf_reset_req(rq3), .vbuf_address(a3), .vbuf_burstcount(bc3),
	.vbuf_waitrequest(wq3), .vbuf_readdata(rdd3), .vbuf_readdatavalid(rv3), .vbuf_read(rd3),
	.vbuf_writedata(wd3), .vbuf_byteenable(be3), .vbuf_write(wr3),
	.m_awid(awid), .m_awaddr(awaddr), .m_awlen(awlen), .m_awsize(awsize), .m_awburst(awburst), .m_awlock(awlock),
	.m_awcache(awcache), .m_awprot(awprot), .m_awqos(awqos), .m_awuser(awuser), .m_awregion(awregion), .m_awvalid(awvalid),
	.m_awready(awready), .m_wdata(wdata), .m_wstrb(wstrb), .m_wlast(wlast), .m_wuser(wuser), .m_wvalid(wvalid), .m_wready(wready),
	.m_bid(bid), .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
	.m_arid(arid), .m_araddr(araddr), .m_arlen(arlen), .m_arsize(arsize), .m_arburst(arburst), .m_arlock(arlock),
	.m_arcache(arcache), .m_arprot(arprot), .m_arqos(arqos), .m_aruser(aruser), .m_arregion(arregion), .m_arvalid(arvalid),
	.m_arready(arready), .m_rid(rid), .m_rdata(rdata), .m_rresp(rresp), .m_rlast(rlast), .m_rvalid(rvalid),
	.m_rready(rready)
);

// ---------------------------------------------------------------- clients
reg go = 1'b0, pause = 1'b0, stop_all = 1'b0;
wire hard_rst1 = rst1, hard_rst2 = rst2, hard_rst3 = rst;   // the clients see the configuration reset
integer tm_mode [0:2];
integer tm_len  [0:2];
integer tm_words [0:2];
integer rst_ok  [0:2];
reg     idle_seen = 1'b0;      // idle read 1 since run last fell, run still low

ddr_client #(.CW(64),  .AWID(29), .CID(0)) cl1 (.clk(c1), .hrst(hard_rst1), .rst(rq1), .address(a1), .burstcount(bc1),
	.waitrequest(wq1), .readdata(rdd1), .readdatavalid(rv1), .read(rd1), .writedata(wd1), .byteenable(be1), .write(wr1));
ddr_client #(.CW(64),  .AWID(29), .CID(1)) cl2 (.clk(c2), .hrst(hard_rst2), .rst(rq2), .address(a2), .burstcount(bc2),
	.waitrequest(wq2), .readdata(rdd2), .readdatavalid(rv2), .read(rd2), .writedata(wd2), .byteenable(be2), .write(wr2));
ddr_client #(.CW(128), .AWID(28), .CID(2)) cl3 (.clk(clk), .hrst(hard_rst3), .rst(rq3), .address(a3), .burstcount(bc3),
	.waitrequest(wq3), .readdata(rdd3), .readdatavalid(rv3), .read(rd3), .writedata(wd3), .byteenable(be3), .write(wr3));

// ---------------------------------------------------------------- AXI slave model
integer cyc = 0;
integer s_rng = 1;
reg [39:0] last_aw = 0, last_ar = 0;
function integer srnd(input integer n);
	begin
		s_rng = s_rng ^ (s_rng << 13); s_rng = s_rng ^ (s_rng >>> 17); s_rng = s_rng ^ (s_rng << 5);
		srnd = (s_rng & 32'h7FFF_FFFF) % n;
	end
endfunction

integer p_aw = 70, p_w = 70, p_ar = 70, p_b = 80, p_r = 80;
integer lat_b = 12, lat_r = 30, wmode = 0, snap_mode = 2, late_mode = 2;
reg     dead = 1'b0, chk_off = 1'b0, fixed = 1'b0;
integer fix_lat = 16;

reg [39:0] awq_a [$]; integer awq_l [$];
reg [255:0] wbq_d [$]; reg [31:0] wbq_s [$]; integer wbq_l [$];
integer bq_due [$]; integer bq_err [$]; integer bq_late [$]; integer bq_t0 [$];
reg [39:0] bq_a [$]; integer bq_l [$];
reg [255:0] la_d [$]; reg [31:0] la_s [$];
reg [39:0] arq_a [$]; integer arq_l [$]; integer arq_due [$]; integer arq_err [$]; integer arq_snap [$];
integer arq_t0 [$];
reg [255:0] snap_d [$];
integer r_beat = 0, r_last_t = 0;
reg     b_pres = 1'b0, r_pres = 1'b0;
reg     w_in_burst = 1'b0;

// statistics and the observed slave latencies (the idle bound's L)
integer n_aw = 0, n_ar = 0, n_wb = 0, n_rb = 0, n_4k = 0, n_pack = 0, n_wstall = 0, n_lmax = 0;
integer max_rstall = 0, cur_rstall = 0, l_obs = 0, aw_w = 0, w_w = 0, ar_w = 0;
integer n_wcut = 0, n_rcut = 0;
integer max_idle_lat = 0, n_idle_meas = 0, max_hold_run0 = 0;

task lobs(input integer v);
	if (v > l_obs) l_obs = v;
endtask

function integer idle_bound(input integer l);
	idle_bound = 2 + ((WR_OUT > RD_OUT) ? WR_OUT : RD_OUT) * (MAXB * (l + 4) + 2 * l + 2);
endfunction

function [255:0] mem_beat(input [39:0] pa);
	integer j, i0;
	begin
		i0 = idx_core(pa[31:0] - OFS);
		if (i0 < 0) begin `ERR($sformatf("AXI read of an untracked address %h", pa)) mem_beat = 256'd0; end
		else for (j = 0; j < 32; j = j + 1) mem_beat[j * 8 +: 8] = mem[i0 + j];
	end
endfunction

task mem_apply(input [39:0] pa, input [255:0] d, input [31:0] s);
	integer j, i0;
	begin
		i0 = idx_core(pa[31:0] - OFS);
		if (i0 < 0) `ERR($sformatf("AXI write to an untracked address %h", pa))
		else for (j = 0; j < 32; j = j + 1) if (s[j]) begin
			if (i0 + j == trace_idx) $display("trace t=%0t landed %h at %h", $time, d[j * 8 +: 8], pa);
			mem[i0 + j]  = d[j * 8 +: 8];
			mcnt[i0 + j] = mcnt[i0 + j] + 16'd1;
			if (mode == 1 && !in_set(i0 + j, d[j * 8 +: 8], 0))
				`ERR($sformatf("storm: landed byte %h at %h is no value a client wrote", d[j * 8 +: 8], pa + j))
		end
	end
endtask

task chk_ax(input [39:0] a, input [7:0] l, input [2:0] sz, input [1:0] bu, input [4:0] id, input [3:0] ca,
            input [2:0] pr, input [7:0] us, input lk, input [3:0] qo, input [3:0] rg, input w);
	reg [40:0] e;
	begin
		e = {1'b0, a} + ({33'd0, l} + 41'd1) * 41'd32;
		if (a[39:32] != 8'd0) `ERR($sformatf("Ax address bits 39:32 set: %h", a))
		if (a[4:0] != 5'd0) `ERR($sformatf("Ax address not beat aligned: %h", a))
		if (a < 40'h9E00_0000 || e > 41'hC000_0000) `ERR($sformatf("Ax outside the window: %h len %0d", a, l))
		if ({28'd0, a[11:0]} + ({32'd0, l} + 40'd1) * 40'd32 > 40'd4096) `ERR($sformatf("4 KiB crossing: %h len %0d", a, l))
		if (l + 1 > MAXB) `ERR($sformatf("burst longer than MAXB: %0d", l + 1))
		if (sz != 3'd5 || bu != 2'b01 || id != 5'd0 || ca != 4'h2 || pr != 3'b011 || us != 8'hE0 || lk || qo != 4'd0 || rg != 4'd0)
			`ERR($sformatf("%s fields: size %0d burst %0d id %0d cache %h prot %h user %h lock %0d qos %0d region %0d",
			               w ? "AW" : "AR", sz, bu, id, ca, pr, us, lk, qo, rg))
		if (w) last_aw = a; else last_ar = a;
		if (((a + ({32'd0, l} + 40'd1) * 40'd32) & 40'hFFF) == 40'd0) n_4k = n_4k + 1;
	end
endtask

// previous-cycle samples for the stability rules
reg awv_p = 0, awr_p = 0, wv_p = 0, wr_p = 0, arv_p = 0, arr_p = 0;
reg [39:0] awa_p, ara_p; reg [7:0] awl_p, arl_p; reg [255:0] wd_p; reg [31:0] ws_p; reg wl_p;
reg [3:0] run_h = 4'd0;
integer run_low_n = 0, run_fall_cyc = -1;
integer t_rst_rel = 0;

always @(posedge clk) begin : slave
	integer k, e, n, j, cnt;
	reg [255:0] d;
	reg [39:0] pa;
	cyc = cyc + 1;
	run_h = {run_h[2:0], run};
	if (run) t_run_hi = $time;

	if (!rst && !chk_off) begin
		// X on the master's controls after reset
		if (^{awvalid, wvalid, arvalid, bready, rready} === 1'bx) `ERR("X on an AXI control")
		if (awvalid && (^{awaddr, awlen} === 1'bx)) `ERR("X on AW")
		if (arvalid && (^{araddr, arlen} === 1'bx)) `ERR("X on AR")
		if (wvalid && (^{wdata, wstrb, wlast} === 1'bx)) `ERR("X on W")
		// stability
		if (awv_p && !awr_p && (!awvalid || awaddr != awa_p || awlen != awl_p)) `ERR("AW changed before its handshake")
		if (arv_p && !arr_p && (!arvalid || araddr != ara_p || arlen != arl_p)) `ERR("AR changed before its handshake")
		if (wv_p && !wr_p && (!wvalid || wdata != wd_p || wstrb != ws_p || wlast != wl_p)) `ERR("W changed before its handshake")
		// nothing starts while run is low
		if (awvalid && !(awv_p && !awr_p) && !run_h[2]) `ERR("an AW started with run low")
		if (arvalid && !(arv_p && !arr_p) && !run_h[2]) `ERR("an AR started with run low")
		// idle
		if (idle && (awvalid || wvalid || arvalid || awq_a.size() || wbq_d.size() || bq_due.size() || arq_a.size() ||
		             bvalid || rvalid || w_in_burst))
			`ERR($sformatf("idle with AXI outstanding: aw %0d w %0d b %0d ar %0d", awq_a.size(), wbq_d.size(), bq_due.size(), arq_a.size()))
		if (idle && run_h[3:1] == 3'b111) `ERR("idle with run high")
		if (!run && !dead && run_low_n > idle_bound(l_obs) && !idle)
			`ERR($sformatf("idle not up %0d cycles after run fell (bound %0d, L %0d)", run_low_n, idle_bound(l_obs), l_obs))
	end
	if (run || rst) begin run_low_n = 0; idle_seen = 1'b0; end
	else begin
		if (run_low_n == 0) run_fall_cyc = cyc;
		run_low_n = run_low_n + 1;
		if (idle && !idle_seen && !rst) begin
			idle_seen = 1'b1;
			if (cyc - run_fall_cyc > max_idle_lat) max_idle_lat = cyc - run_fall_cyc;
			n_idle_meas = n_idle_meas + 1;
		end
	end

	// AW
	if (awvalid && !(awv_p && !awr_p)) aw_w = 0;
	if (awvalid && !awready) aw_w = aw_w + 1;
	if (awvalid && awready) begin
		lobs(aw_w);
		if (!chk_off) chk_ax(awaddr, awlen, awsize, awburst, awid, awcache, awprot, awuser, awlock, awqos, awregion, 1);
		awq_a.push_back(awaddr); k = awlen; awq_l.push_back(k); n_aw = n_aw + 1;
	end
	// W
	if (wvalid && !wready) w_w = w_w + 1;
	if (wvalid && wready) begin
		lobs(w_w); w_w = 0;
		if (wuser !== 8'h00 && !chk_off) `ERR($sformatf("WUSER %h", wuser))
		wbq_d.push_back(wdata); wbq_s.push_back(wstrb); k = wlast; wbq_l.push_back(k); n_wb = n_wb + 1;
		cnt = 0;
		for (j = 0; j < 4; j = j + 1) if (wstrb[j * 8 +: 8] != 8'd0) cnt = cnt + 1;
		if (cnt > 1) n_pack = n_pack + 1;
		w_in_burst = !wlast;
	end
	else if (w_in_burst && !wvalid && !chk_off) begin
		n_wstall = n_wstall + 1;
		`ERR("the master stalled inside a W burst")
	end
	// B
	if (bvalid && bready) begin
		if (bq_late[0]) for (k = 0; k <= bq_l[0]; k = k + 1) mem_apply(bq_a[0] + k * 32, la_d.pop_front(), la_s.pop_front());
		void'(bq_due.pop_front()); void'(bq_err.pop_front()); void'(bq_late.pop_front()); void'(bq_a.pop_front());
		void'(bq_l.pop_front()); void'(bq_t0.pop_front());
		b_pres = 1'b0;
	end
	// AR
	if (arvalid && !(arv_p && !arr_p)) ar_w = 0;
	if (arvalid && !arready) ar_w = ar_w + 1;
	if (arvalid && arready) begin
		lobs(ar_w);
		if (!chk_off) chk_ax(araddr, arlen, arsize, arburst, arid, arcache, arprot, aruser, arlock, arqos, arregion, 0);
		arq_a.push_back(araddr); k = arlen; arq_l.push_back(k);
		e = cyc + (fixed ? fix_lat : 1 + srnd(lat_r)); arq_due.push_back(e);
		e = poisoned(araddr[31:0] - OFS); arq_err.push_back(e);
		arq_t0.push_back(cyc);
		e = fixed ? 0 : (snap_mode == 2 ? srnd(2) : snap_mode);
		arq_snap.push_back(e);
		if (e) for (k = 0; k <= arlen; k = k + 1) snap_d.push_back(mem_beat(araddr + k * 32));
		n_ar = n_ar + 1;
	end
	// R
	if (rvalid && !rready) begin cur_rstall = cur_rstall + 1; if (cur_rstall > max_rstall) max_rstall = cur_rstall; end
	else cur_rstall = 0;
	if (rvalid && rready) begin
		n_rb = n_rb + 1;
		r_pres = 1'b0;
		r_last_t = cyc;
		if (r_beat == arq_l[0]) begin
			r_beat = 0;
			void'(arq_a.pop_front()); void'(arq_l.pop_front()); void'(arq_due.pop_front()); void'(arq_err.pop_front());
			void'(arq_snap.pop_front()); void'(arq_t0.pop_front());
		end
		else r_beat = r_beat + 1;
	end

	// complete writes whose AW and data are both here
	while (awq_a.size() > 0 && wbq_d.size() > awq_l[0]) begin
		n = awq_l[0];
		pa = awq_a[0];
		e = poisoned(pa[31:0] - OFS);
		k = fixed ? 0 : (late_mode == 2 ? srnd(2) : late_mode);
		for (j = 0; j < bq_late.size(); j = j + 1) if (bq_late[j]) k = 1;   // same ID: never ahead of a held write
		for (j = 0; j <= n; j = j + 1) begin
			if (wbq_l[0] != (j == n) && !chk_off) `ERR($sformatf("WLAST at beat %0d of %0d", j, n + 1))
			if (!e && !k) mem_apply(awq_a[0] + j * 32, wbq_d[0], wbq_s[0]);
			if (!e && k) begin la_d.push_back(wbq_d[0]); la_s.push_back(wbq_s[0]); end
			void'(wbq_d.pop_front()); void'(wbq_s.pop_front()); void'(wbq_l.pop_front());
		end
		j = cyc + (fixed ? fix_lat : srnd(lat_b)); bq_due.push_back(j); bq_err.push_back(e); j = (!e && k) ? 1 : 0; bq_late.push_back(j);
		bq_a.push_back(awq_a[0]); bq_l.push_back(n); bq_t0.push_back(cyc);
		void'(awq_a.pop_front()); void'(awq_l.pop_front());
	end
	// a W beat with no AW to take it, carrying WLAST too early
	if (wbq_d.size() > 0 && awq_a.size() == 0 && wbq_l[wbq_d.size() - 1] && wbq_d.size() > 0 && !chk_off) begin
		// the AW may still come; only a burst longer than MAXB can be told now
		if (wbq_d.size() > MAXB) `ERR("W beats with no AW beyond MAXB")
	end

	// drive B
	if (!(bvalid && !bready)) begin
		if (bq_due.size() > 0 && !b_pres && bq_due[0] <= cyc && !dead && (fixed || srnd(100) < p_b)) begin
			bvalid <= 1'b1; bresp <= bq_err[0] ? 2'b10 : 2'b00; bid <= 5'd0; b_pres = 1'b1;
			lobs(cyc - bq_t0[0]);
		end
		else bvalid <= 1'b0;
	end
	// drive R
	if (!(rvalid && !rready)) begin
		if (arq_a.size() > 0 && !r_pres && arq_due[0] <= cyc && !dead && (fixed || srnd(100) < p_r)) begin
			if (r_beat == 0) lobs(cyc - arq_t0[0]); else lobs(cyc - r_last_t);
			d = arq_snap[0] ? snap_d.pop_front() : mem_beat(arq_a[0] + r_beat * 32);
			rvalid <= 1'b1; rdata <= arq_err[0] ? {8{32'hBAD0BAD0}} : d; rresp <= arq_err[0] ? 2'b10 : 2'b00;
			rlast <= r_beat == arq_l[0]; rid <= 5'd0; r_pres = 1'b1;
		end
		else rvalid <= 1'b0;
	end
	// readies
	awready <= !dead && (fixed || (srnd(100) < p_aw && (wmode != 2 || wbq_d.size() > 0)));
	wready  <= !dead && (fixed || (srnd(100) < p_w && (wmode != 1 || awq_a.size() > 0)));
	arready <= !dead && (fixed || srnd(100) < p_ar);

	awv_p = awvalid; awr_p = awready; wv_p = wvalid; wr_p = wready; arv_p = arvalid; arr_p = arready;
	awa_p = awaddr; awl_p = awlen; ara_p = araddr; arl_p = arlen; wd_p = wdata; ws_p = wstrb; wl_p = wlast;
end

// starvation: grants of a direction that pass over a ready ram1 (at most AGE) or ram2 (at most AGE + 1)
integer pw0 = 0, pw1 = 0, pr0 = 0, pr1 = 0, max_pass1 = 0, max_pass2 = 0;
always @(posedge clk) if (rst) begin pw0 = 0; pw1 = 0; pr0 = 0; pr1 = 0; end
else if (!chk_off) begin
	if (dut.gw_any) begin
		pw0 = dut.gw[0] ? 0 : dut.wcand[0] ? pw0 + 1 : pw0;
		pw1 = dut.gw[1] ? 0 : dut.wcand[1] ? pw1 + 1 : pw1;
	end
	if (dut.gr_any) begin
		pr0 = dut.gr[0] ? 0 : dut.rcand[0] ? pr0 + 1 : pr0;
		pr1 = dut.gr[1] ? 0 : dut.rcand[1] ? pr1 + 1 : pr1;
	end
	if (pw0 > max_pass1) max_pass1 = pw0;
	if (pr0 > max_pass1) max_pass1 = pr0;
	if (pw1 > max_pass2) max_pass2 = pw1;
	if (pr1 > max_pass2) max_pass2 = pr1;
	if (pw0 > 4 || pr0 > 4) `ERR($sformatf("ram1 passed over %0d grants while ready", pw0 > pr0 ? pw0 : pr0))
	if (pw1 > 5 || pr1 > 5) `ERR($sformatf("ram2 passed over %0d grants while ready", pw1 > pr1 ? pw1 : pr1))
end

// slave knobs move every few microseconds; now and then a heavy stall phase
task knobs;
	begin
		p_aw = 10 + srnd(91); p_w = 10 + srnd(91); p_ar = 10 + srnd(91); p_b = 10 + srnd(91); p_r = 10 + srnd(91);
		if (srnd(8) == 0) begin p_w = 1 + srnd(5); p_r = 1 + srnd(5); end
		lat_b = 1 + srnd(40); lat_r = 1 + srnd(80); wmode = srnd(3);
	end
endtask

// ---------------------------------------------------------------- helpers
`define PORT_EMPTY(p) (!p.term && !p.in_b && !p.sp_v && !p.cq_v && p.ws_wp == p.ws_rp && p.rs_wp == p.rs_rp && p.disc == 0 && !p.rq_v)
function integer slave_quiet;
	slave_quiet = !awvalid && !wvalid && !arvalid && awq_a.size() == 0 && wbq_d.size() == 0 && bq_due.size() == 0 &&
	              arq_a.size() == 0 && !bvalid && !rvalid &&
	              `PORT_EMPTY(dut.p_ram1) && `PORT_EMPTY(dut.p_ram2) && `PORT_EMPTY(dut.p_vbuf);
endfunction

task wait_clients_idle;
	integer n;
	begin
		n = 0;
		while (cl1.busy || cl2.busy || cl3.busy || cl1.pend_n() || cl2.pend_n() || cl3.pend_n()) begin
			@(posedge clk); n = n + 1;
			if (n > 400000) begin `ERR("clients did not drain"); disable wait_clients_idle; end
		end
	end
endtask

task wait_quiet(input integer m);
	integer q, n;
	begin
		q = 0; n = 0;
		while (q < m) begin
			@(posedge clk); n = n + 1;
			q = slave_quiet() ? q + 1 : 0;
			if (n > 400000) begin `ERR("AXI did not go quiet"); disable wait_quiet; end
		end
	end
endtask

task final_compare(input [8*16-1:0] what);
	integer i, nbad;
	begin
		nbad = 0;
		for (i = 0; i < NB; i = i + 1) begin
			if (mem[i] !== refm[i] || mcnt[i] !== rwcnt[i]) begin
				nbad = nbad + 1;
				if (nbad <= 5) `ERR($sformatf("%0s: byte %0d (area %0d +%h): mem %h ref %h, landed %0d times, written %0d",
				                     what, i, i / (3 * PS), i % (3 * PS), mem[i], refm[i], mcnt[i], rwcnt[i]))
			end
		end
		if (nbad) begin
			$display("%0s: %0d bytes differ; rst2 %0d c2_stop %0d rq2 %0d c2 %0d sbeat %0d beat %0d", what, nbad, rst2, c2_stop, rq2, c2,
			         dut.p_ram2.s_beat, dut.p_ram2.beat);
			dump1; dump2; dump3;
			repeat (20) @(posedge c2);
			dump2;
		end
	end
endtask

task release_resets;
	fork
		begin @(posedge clk); rst <= 1'b0; end
		begin @(posedge c1); rst1 <= 1'b0; end
		begin @(posedge c2); rst2 <= 1'b0; end
	join
endtask

task hold_resets;
	begin
		rst <= 1'b1; rst1 <= 1'b1; rst2 <= 1'b1;
		#(8 * 60.0 + 8 * clkp / 1000.0);
		c1_stop = 1'b0; c2_stop = 1'b0;
		#(8 * 60.0);
		release_resets;
	end
endtask

// a stopped client clock now and then, mostly in the middle of a write burst
reg clkstops = 1'b0;
integer n_clkstop = 0;
initial begin : stopper
	integer w, which;
	forever begin
		#(2000 + (srnd(40) * 500));
		if (clkstops && !pause) begin
			which = srnd(2);
			w = 0;
			while (w < 2000 && !(which ? cl2.in_wb : cl1.in_wb)) begin #(10); w = w + 1; end
			if (which) c2_stop = 1'b1; else c1_stop = 1'b1;
			n_clkstop = n_clkstop + 1;
			#(200 + srnd(20000));
			c1_stop = 1'b0; c2_stop = 1'b0;
		end
	end
end

// knob mover
reg knobs_on = 1'b1;
initial forever begin #(3000 + srnd(10) * 1000); if (knobs_on && !fixed) knobs; end

// ---------------------------------------------------------------- phases
integer total_bursts;
task traffic(input integer nb);
	begin
		cl1.target = cl1.nbursts + nb; cl2.target = cl2.nbursts + nb; cl3.target = cl3.nbursts + nb;
		pause = 1'b0;
		while (cl1.nbursts < cl1.target || cl2.nbursts < cl2.target || cl3.nbursts < cl3.target) @(posedge clk);
		pause = 1'b1;
		c1_stop = 1'b0; c2_stop = 1'b0;
		wait_clients_idle;
	end
endtask

task check_idle_falls;
	integer n;
	begin
		@(posedge clk) run <= 1'b0;
		n = 0;
		while (!idle) begin @(posedge clk); n = n + 1; if (n > idle_bound(l_obs) + 4) begin `ERR("idle did not rise"); disable check_idle_falls; end end
	end
endtask

// arm R: run storms
task storm(input integer cycles);
	integer t, h;
	begin
		mode = 1;
		t = 0;
		cl1.target = 1 << 30; cl2.target = 1 << 30; cl3.target = 1 << 30;
		pause = 1'b0;
		while (t < cycles) begin
			h = srnd(10);
			h = (h < 3) ? 1 + srnd(5) : (h < 7) ? 10 + srnd(300) : 300 + srnd(3000);
			@(posedge clk) run <= !run;
			repeat (h) @(posedge clk);
			t = t + h;
		end
		pause = 1'b1;
		c1_stop = 1'b0; c2_stop = 1'b0;
		wait_clients_idle;
		@(posedge clk) run <= 1'b0;
		wait_quiet(300);
		repeat (2000) @(posedge clk);     // dropped and zero segments drain
		resync;
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		mode = 0;
	end
endtask

// the port owes this client no discarded words and is completing no burst for a reset request
function integer port_clean(input integer c);
	port_clean = (c == 0) ? (dut.p_ram1.disc == 0 && !dut.p_ram1.term) : (c == 1) ? (dut.p_ram2.disc == 0 && !dut.p_ram2.term) :
	             (dut.p_vbuf.disc == 0 && !dut.p_vbuf.term);
endfunction

task dump_port(input integer c);
	begin
		case (c)
			0: dump1;
			1: dump2;
			default: dump3;
		endcase
	end
endtask
`define DUMP(name, p) \
task name; \
	$display("  port: sp_v %0d sp_w %0d n %0d rdy %0d left %0d wcnt %0d claim %0d rused %0d resv %0d ws %0d/%0d rs %0d/%0d wsb %0d rsb %0d wv %0d rdy_w %0d cq_v %0d inb %0d wbl %0d term %0d wf %0d cf %0d", \
	         p.sp_v, p.sp_w, p.sp_n, p.sp_rdy, p.hd_left, p.w_cnt, p.wclaim, p.r_used, p.rresv, p.ws_wp, p.ws_rp, p.rs_wp, p.rs_rp, \
	         p.ws_b, p.rs_b, p.w_v, p.w_rdy, p.cq_v, p.in_b, p.wb_left, p.term, p.wf_full, p.cf_full); \
endtask
`DUMP(dump1, dut.p_ram1)
`DUMP(dump2, dut.p_ram2)
`DUMP(dump3, dut.p_vbuf)

// arm F: deposit values into every state register
task deposit(input integer k);
	reg [255:0] r;
	begin
		r = {8{srnd(32'h7FFF_FFFF)}};
		dut.run_r = k; dut.idle = k >> 1; dut.oob = r; dut.rerr = k;
		dut.m_awvalid = k; dut.m_awaddr = r; dut.m_awlen = k * 37; dut.m_arvalid = k >> 1; dut.m_araddr = ~r; dut.m_arlen = k * 53;
		dut.wq_c = r; dut.wq_n = r >> 8; dut.wq_wp = k; dut.wq_wr = k >> 1; dut.wq_bp = k * 3; dut.wbeat = (k & 1) ? 8'hFF : k * 7;
		dut.wcnt0 = k; dut.wcnt1 = k + 3; dut.wcnt2 = k + 5; dut.wage0 = k; dut.wage1 = k + 1;
		dut.rq_c = ~r; dut.rq_n = r >> 16; dut.rq_wp = k + 2; dut.rq_rp = k; dut.rbeat = (k & 2) ? 8'hFF : k * 11;
		dut.rcnt0 = k + 1; dut.rcnt1 = k + 2; dut.rcnt2 = k; dut.rage0 = k + 4; dut.rage1 = k;
		dep_port1(k, r); dep_port2(k, ~r); dep_port3(k, r >> 3);
	end
endtask
`define DEP_PORT(name, p) \
task name(input integer k, input [255:0] r); \
	begin \
		p.c_readdata = r; p.c_readdatavalid = k; p.wb_left = (k & 4) ? 8'hFF : k * 13; p.wl = k; p.acc_d = r; p.acc_s = r; \
		p.term = k >> 2; p.pend = r; p.disc = r >> 12; p.rcur_r = k; p.rmid = k >> 1; \
		p.sp_v = k; p.sp_w = k >> 1; p.sp_ok = k >> 2; p.hd_a = r; p.hd_left = k * 29; p.hd_first = k; p.hd_lo = k; p.hd_hi = k >> 1; \
		p.wclaim = k * 5; p.rresv = k * 7; p.ws_n = r; p.ws_r = k; p.ws_wp = k; p.ws_rp = k >> 1; p.ws_b = (k & 8) ? 8'hFF : k; \
		p.rs_n = ~r; p.rs_r = k >> 1; p.rs_lo = r; p.rs_hi = ~r; p.rs_wp = k + 1; p.rs_rp = k; p.rs_b = k * 3; \
		p.f_cmd.wp = k; p.f_cmd.rp = k >> 1; p.f_cmd.r_v = k; p.f_wr.wp = k * 3; p.f_wr.rp = k; p.f_wr.r_v = k >> 1; \
		p.f_rd.wp = k + 7; p.f_rd.rp = k; p.f_rd.r_v = k; \
	end \
endtask
`DEP_PORT(dep_port1, dut.p_ram1)
`DEP_PORT(dep_port2, dut.p_ram2)
`DEP_PORT(dep_port3, dut.p_vbuf)

task deposit_sync(input integer k);
	begin
		dut.p_ram1.f_cmd.g_x.ddrf_w_lwgray = k; dut.p_ram1.f_cmd.g_x.ddrf_r_lwgray = ~k;
		dut.p_ram1.f_wr.g_x.ddrf_w_lwgray = k * 3; dut.p_ram1.f_rd.g_x.ddrf_r_lwgray = k * 5;
		dut.p_ram2.f_wr.g_x.w_sync.lws0_q = k; dut.p_ram2.f_wr.g_x.w_sync.lws1_q = ~k;
		dut.p_ram2.f_rd.g_x.r_sync.lws1_q = k * 7; dut.p_ram1.f_cmd.g_x.w_sync.lws1_q = k;
	end
endtask

task slave_clear;
	begin
		awq_a = {}; awq_l = {}; wbq_d = {}; wbq_s = {}; wbq_l = {};
		bq_due = {}; bq_err = {}; bq_late = {}; bq_a = {}; bq_l = {}; bq_t0 = {}; la_d = {}; la_s = {};
		arq_a = {}; arq_l = {}; arq_due = {}; arq_err = {}; arq_snap = {}; arq_t0 = {}; snap_d = {};
		r_beat = 0; b_pres = 1'b0; r_pres = 1'b0; w_in_burst = 1'b0;
		bvalid <= 1'b0; rvalid <= 1'b0;
	end
endtask

// arm N: the slave stops answering
task dead_case(input integer sub);
	integer n, b1, b2, b3, i, nbad;
	begin
		mode = 0;
		traffic(nb_target / 4);
		wait_quiet(200);
		// one port alone opens a transaction, and the slave dies in it
		cl1.en = 0; cl2.en = 0; cl3.en = 0;
		if (sub == 1) cl3.force_op = 1; else cl1.force_op = 2;
		n = 0;
		while ((sub == 1) ? !(w_in_burst || awq_a.size() > 0) : !(arq_a.size() > 0)) begin
			@(posedge clk); n = n + 1; if (n > 200000) begin `ERR("no transaction to kill"); disable dead_case; end
		end
		dead = 1'b1;
		@(posedge clk) run <= 1'b0;
		repeat (200) @(posedge clk);
		for (i = 0; i < NB; i = i + 1) hbase[i] = mem[i];
		// the other two ports, run low, the slave dead
		mode = 1;
		b1 = cl1.nbursts; b2 = cl2.nbursts; b3 = cl3.nbursts;
		if (sub == 1) begin cl1.en = 1; cl2.en = 1; end else begin cl2.en = 1; cl3.en = 1; end
		cl1.target = 1 << 30; cl2.target = 1 << 30; cl3.target = 1 << 30;
		pause = 1'b0;
		for (n = 0; n < 20000; n = n + 1) begin
			@(posedge clk);
			if (idle) begin `ERR("idle rose with a transaction held by a dead slave"); n = 20000; end
		end
		if (sub == 1 && (cl1.nbursts - b1 < 20 || cl2.nbursts - b2 < 20))
			`ERR($sformatf("ram1/ram2 were not served: %0d %0d bursts", cl1.nbursts - b1, cl2.nbursts - b2))
		if (sub == 2 && (cl2.nbursts - b2 < 20 || cl3.nbursts - b3 < 20))
			`ERR($sformatf("ram2/vbuf were not served: %0d %0d bursts", cl2.nbursts - b2, cl3.nbursts - b3))
		nbad = 0;
		for (i = 0; i < NB; i = i + 1) if (mem[i] !== hbase[i]) nbad = nbad + 1;
		if (nbad) `ERR($sformatf("%0d bytes changed with run low and the slave dead", nbad))
		pause = 1'b1;
		$display("N%0d: held %0s; served while dead: ram1 %0d ram2 %0d vbuf %0d bursts; idle stayed 0", sub,
		         sub == 1 ? "a vbuf write" : "a ram1 read", cl1.nbursts - b1, cl2.nbursts - b2, cl3.nbursts - b3);
		pause = 1'b1;
	end
endtask

// arm A: the address map by value. One burst on port c; issue: whether it reaches AXI, at xa
task dir(input integer c, input integer op, input [31:0] ba, input integer n, input integer issue, input [39:0] xa);
	integer naw0, nar0, oob0, got;
	begin
		naw0 = n_aw; nar0 = n_ar; oob0 = oob;
		case (c)
			0: begin cl1.dir_ba = ba; cl1.dir_n = n; cl1.dir_oob = !issue; cl1.dir_op = op; end
			1: begin cl2.dir_ba = ba; cl2.dir_n = n; cl2.dir_oob = !issue; cl2.dir_op = op; end
			default: begin cl3.dir_ba = ba; cl3.dir_n = n; cl3.dir_oob = !issue; cl3.dir_op = op; end
		endcase
		while (cl1.dir_op || cl2.dir_op || cl3.dir_op) @(posedge clk);
		wait_clients_idle;
		wait_quiet(50);
		got = (op == 1) ? n_aw - naw0 : n_ar - nar0;
		if (got != (issue ? 1 : 0)) `ERR($sformatf("A: port %0d %0s at %h x%0d: %0d AXI bursts, expected %0d", c, op == 1 ? "write" : "read", ba, n, got, issue))
		else if (issue && ((op == 1) ? last_aw : last_ar) !== xa)
			`ERR($sformatf("A: port %0d %0s at %h: AxADDR %h, expected %h", c, op == 1 ? "write" : "read", ba, (op == 1) ? last_aw : last_ar, xa))
		if (oob - oob0 != (issue ? 0 : 1)) `ERR($sformatf("A: port %0d at %h: oob counted %0d", c, ba, oob - oob0))
		if (issue) $display("A: port %0d %0s byte %h (word %h) x%0d: AxADDR %h", c, op == 1 ? "write" : "read", ba,
		                    ba >> (c == 2 ? 4 : 3), n, (op == 1) ? last_aw : last_ar);
		else $display("A: port %0d %0s byte %h (word %h) x%0d: dropped, oob +%0d", c, op == 1 ? "write" : "read", ba,
		              ba >> (c == 2 ? 4 : 3), n, oob - oob0);
	end
endtask

// arm T: throughput against a fixed-latency slave
task tput(input integer c, input integer m, input integer len, input integer lat);
	integer t0, w0;
	real mbs;
	begin
		fix_lat = lat;
		tm_mode[c] = m; tm_len[c] = len; tm_words[c] = 0;
		pause = 1'b0;
		repeat (500) @(posedge clk);
		w0 = tm_words[c]; t0 = $time;
		repeat (4000) @(posedge clk);
		mbs = (tm_words[c] - w0) * (c == 2 ? 16.0 : 8.0) * 1000.0 / ($time - t0);
		pause = 1'b1;
		tm_mode[c] = 0;
		wait_clients_idle;
		wait_quiet(50);
		$display("T: %0s %0s bursts of %0d words, slave latency %0d clk: %0.1f MB/s (%0.2f AXI beats per clk)",
		         c == 2 ? "vbuf" : c == 1 ? "ram2" : "ram1", m == 1 ? "read" : "write", len, lat, mbs,
		         mbs / (32.0 * 1000.0 / (clkp / 1000.0)));
	end
endtask

initial begin : main
	integer nx, k, i, lat;
	if (!$value$plusargs("lw_seed=%d", seed)) seed = 1;
	if (!$value$plusargs("nb=%d", nb_target)) nb_target = 1200;
	if (!$value$plusargs("clkp=%d", clkp)) clkp = 10000;
	if (!$value$plusargs("arm=%s", arm)) arm = "D";
	if (!$value$plusargs("trace=%d", trace_idx)) trace_idx = -1;
	s_rng = seed * 7919 + 17;
	for (k = 0; k < 3; k = k + 1) begin tm_mode[k] = 0; tm_len[k] = 16; tm_words[k] = 0; rst_ok[k] = 1; end
	if (seed > 1) begin P1 = 15.0 + srnd(2500) / 100.0; P2 = 30.0 + srnd(3000) / 100.0; end
	pause = 1'b1;
	hold_resets;
	t_rst_rel = $time;
	repeat (4) @(posedge clk);
`ifdef DDR_TB_XSTART
	if (dut.tb_x !== 1'b0) `ERR("a register is still X after reset")
	else $display("X: no register X after reset");
`endif
	repeat (4) @(posedge clk);
	if (!idle) `ERR("idle not up after reset with run low")
	go = 1'b1;

	if (arm == "D" || arm == "X" || arm == "E") begin
		if (arm == "E") poison = 1;
		clkstops = 1'b1;
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		traffic(nb_target);
		clkstops = 1'b0;
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
		if (arm == "E" && !rerr) `ERR("rerr not raised by SLVERR")
		if (arm != "E" && rerr) `ERR("rerr raised with every response OKAY")
	end
	else if (arm == "R") begin
		clkstops = 1'b1;
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		k = 0;
		while (cl1.nbursts + cl2.nbursts + cl3.nbursts < 3 * nb_target) begin
			storm(20000 + srnd(30000));
			traffic(nb_target / 12);
			wait_quiet(300);
			final_compare("stable");
			resync;
			k = k + 1;
		end
		clkstops = 1'b0;
		check_idle_falls;
		$display("R: %0d storms, %0d run-fall-to-idle measurements, max %0d clk (bound %0d at L %0d)",
		         k, n_idle_meas, max_idle_lat, idle_bound(l_obs), l_obs);
		if (rerr) `ERR("rerr raised with every response OKAY")
	end
	else if (arm == "N") begin
		@(posedge clk) run <= 1'b1;
		dead_case(1);
		// a fresh start for the second case
		dead = 1'b0; chk_off = 1'b1; pause = 1'b1;
		hold_resets;
		cl1.en = 1; cl2.en = 1; cl3.en = 1;
		slave_clear; chk_off = 1'b0;
		repeat (20) @(posedge clk);
		resync;
		@(posedge clk) run <= 1'b1;
		dead_case(2);
	end
	else if (arm == "F") begin
		@(posedge clk) run <= 1'b1;
		for (k = 0; k < 64; k = k + 1) begin
			traffic(nb_target / 64 + 2);
			wait_quiet(200);
			final_compare("before deposit");
			@(posedge clk) run <= 1'b0;
			dead = 1'b1; chk_off = 1'b1;
			repeat (3) @(posedge clk);
			deposit(k); deposit_sync(k);
			repeat (40) @(posedge clk);
			hold_resets;
			for (i = 0; i < 3; i = i + 1) @(posedge clk);
			if (awvalid || wvalid || arvalid) `ERR($sformatf("trial %0d: an AXI valid high after reset", k))
			slave_clear;
			repeat (4) @(posedge clk);
			if (!idle) `ERR($sformatf("trial %0d: idle not up after reset", k))
			if (oob != 16'd0 || rerr) `ERR($sformatf("trial %0d: status not cleared by reset", k))
			dead = 1'b0; chk_off = 1'b0;
			cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
			resync;
			@(posedge clk) run <= 1'b1;
			repeat (4) @(posedge clk);
		end
		traffic(nb_target / 64 + 2);
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
	end
	else if (arm == "A") begin
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		for (k = 1; k <= 2; k = k + 1) begin
			dir(0, k, 32'h2000_0000, 1, 1, 40'h00_A000_0000);       // ram1 word 0x0400_0000
			dir(1, k, 32'h2000_0040, 1, 1, 40'h00_A000_0040);       // ram2, the same rule
			dir(2, k, 32'h1E00_0000, 1, 1, 40'h00_9E00_0000);       // vbuf word 0x01E0_0000
			for (i = 0; i < 3; i = i + 2) begin                      // a 64-bit and the 128-bit port
				nx = (i == 2) ? 16 : 8;
				dir(i, k, LO - nx, 1, 0, 0);                         // just below the low end
				dir(i, k, LO - nx, 2, 0, 0);                         // across it
				dir(i, k, LO, 1, 1, 40'h00_9E00_0000);               // its first word
				dir(i, k, HI - nx, 1, 1, 40'h00_BFFF_FFE0);          // the last word
				dir(i, k, HI, 1, 0, 0);                              // just past the high end
				dir(i, k, HI - nx, 2, 0, 0);                         // across it
			end
		end
		final_compare("final");
		check_idle_falls;
	end
	else if (arm == "W") begin
		// warm reboot: the reset rises inside a write burst or a read burst, clk running
		@(posedge clk) run <= 1'b1;
		for (k = 0; k < 24; k = k + 1) begin
			cl1.target = 1 << 30; cl2.target = 1 << 30; cl3.target = 1 << 30;
			pause = 1'b0;
			nx = 0;
			while (!((k & 1) ? (rvalid && r_beat > 0) : (w_in_burst && wvalid))) begin
				@(posedge clk); nx = nx + 1;
				if (nx > 400000) begin `ERR("W: no burst to cut"); k = 99; end
			end
			rst <= 1'b1; rst1 <= 1'b1; rst2 <= 1'b1; chk_off = 1'b1; dead = 1'b1;
			pause = 1'b1;
			@(posedge clk);   // the reset's edge
			@(posedge clk);
			if (awvalid || wvalid || arvalid) `ERR($sformatf("W%0d: a VALID still high one cycle after the reset edge", k))
			for (i = 0; i < 400; i = i + 1) begin
				@(posedge clk);
				if (awvalid !== 1'b0 || wvalid !== 1'b0 || arvalid !== 1'b0) begin `ERR($sformatf("W%0d: a VALID driven in reset", k)); i = 400; end
				if (wq3 !== 1'b1) begin `ERR($sformatf("W%0d: vbuf waitrequest low in reset", k)); i = 400; end
			end
			n_wcut = n_wcut + ((k & 1) ? 0 : 1); n_rcut = n_rcut + (k & 1);
			slave_clear;                                  // the HPS forgets the abandoned burst
			release_resets;
			repeat (8) @(posedge clk);
			if (awvalid || wvalid || arvalid) `ERR($sformatf("W%0d: a VALID after the reset ended, run low", k))
			chk_off = 1'b0; dead = 1'b0;
			wait_clients_idle;
			cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
			resync;
			@(posedge clk) run <= 1'b1;
			traffic(nb_target / 24 + 2);                  // the clients are served again, exactly
			wait_quiet(300);
			final_compare("after warm reset");
		end
		$display("W: %0d resets inside a W burst, %0d inside an R burst; VALIDs low one cycle after each reset edge", n_wcut, n_rcut);
		check_idle_falls;
	end
	else if (arm == "T") begin
		fixed = 1'b1; knobs_on = 1'b0;
		@(posedge clk) run <= 1'b1;
		for (i = 0; i < 3; i = i + 1) begin
			lat = (i == 0) ? 8 : (i == 1) ? 32 : 64;
			tput(2, 1, 16, lat);
			tput(2, 1, 128, lat);
			tput(2, 2, 16, lat);
			tput(0, 1, 1, lat);
			tput(0, 2, 1, lat);
			tput(0, 1, 128, lat);
			tput(0, 2, 128, lat);
		end
		wait_quiet(100);
		final_compare("final");
	end
	else `ERR($sformatf("unknown arm %0s", arm))

	// the oob count: every out-of-window burst opened, once
	if (arm != "N" && arm != "T" && oob !== cl1.oob_n + cl2.oob_n + cl3.oob_n)
		`ERR($sformatf("oob %0d, clients issued %0d", oob, cl1.oob_n + cl2.oob_n + cl3.oob_n))
	stop_all = 1'b1;
	total_bursts = cl1.nbursts + cl2.nbursts + cl3.nbursts;
	$display("stats: bursts %0d (ram1 %0d ram2 %0d vbuf %0d), oob %0d, client resets %0d (mid-write %0d), clock stops %0d",
	         total_bursts, cl1.nbursts, cl2.nbursts, cl3.nbursts, cl1.oob_n + cl2.oob_n + cl3.oob_n,
	         cl1.n_rst + cl2.n_rst + cl3.n_rst, cl1.n_rst_mid + cl2.n_rst_mid + cl3.n_rst_mid, n_clkstop);
	$display("stats: AW %0d AR %0d W beats %0d R beats %0d, bursts ending on 4 KiB %0d, packed W beats %0d, max RREADY hold %0d, L %0d",
	         n_aw, n_ar, n_wb, n_rb, n_4k, n_pack, max_rstall, l_obs);
	$display("stats: max grants passing a ready ram1 %0d, ram2 %0d", max_pass1, max_pass2);
	$display("stats: max client hold after idle with run low %0d client cycles; storm zero words %0d, value words %0d",
	         max_hold_run0, cl1.n_zero + cl2.n_zero + cl3.n_zero, cl1.n_val + cl2.n_val + cl3.n_val);
	if (errors == 0 && (arm == "T" || arm == "N" || (n_aw > 0 && n_ar > 0)))
		$display("DDR arm %0s seed %0d RD_OUT %0d WR_OUT %0d MAXB %0d: PASS (%0d bursts)", arm, seed, RD_OUT, WR_OUT, MAXB, total_bursts);
	else
		$display("DDR arm %0s seed %0d RD_OUT %0d WR_OUT %0d MAXB %0d: FAIL (%0d errors)", arm, seed, RD_OUT, WR_OUT, MAXB, errors);
	$finish;
end

initial begin
	#(400_000_000.0);
	$display("DDR arm %0s seed %0d: FAIL (timeout)", arm, seed);
	$finish;
end

endmodule

// One Avalon-MM client: random bursts in its own partitions (and out of the window), reset requests mid-burst,
// write beats with gaps and with address/burstcount changing after the first beat; a checker for its read words.
module ddr_client #(parameter CW = 64, parameter AWID = 29, parameter CID = 0)
(
	input wire             clk,
	input wire             hrst,          // the configuration reset of its domain
	output reg             rst = 1'b0,    // its own reset request
	output reg  [AWID-1:0] address = 0,
	output reg       [7:0] burstcount = 0,
	input wire             waitrequest,
	input wire    [CW-1:0] readdata,
	input wire             readdatavalid,
	output reg             read = 1'b0,
	output reg    [CW-1:0] writedata = 0,
	output reg  [CW/8-1:0] byteenable = 0,
	output reg             write = 1'b0
);

localparam B = CW / 8;
localparam LB0 = (B == 8) ? 3 : 4;
localparam [31:0] LO = 32'h1E00_0000, HI = 32'h4000_0000, PS = 32'h1_0000;

integer s = 1;
integer nbursts = 0, target = 0, oob_n = 0, n_rst = 0, n_rst_mid = 0, n_zero = 0, n_val = 0;
integer en = 1, force_op = 0, last_n = 0, dir_op = 0, dir_n = 1, dir_oob = 0;
reg [31:0] dir_ba = 0;
reg [31:0] last_ba = 0, last_pb = 0;
reg     busy = 1'b0, in_wb = 1'b0;

reg [CW-1:0] eq_d [$];
integer      eq_k [$];   // 0 exact, 1 storm
integer      eq_i [$];   // first byte's index, -1 untracked
integer      eq_t [$];   // acceptance time, ns

function integer pend_n;
	pend_n = eq_d.size();
endfunction

function integer rnd(input integer n);
	begin
		s = s ^ (s << 13); s = s ^ (s >>> 17); s = s ^ (s << 5);
		rnd = (s & 32'h7FFF_FFFF) % n;
	end
endfunction

function [CW-1:0] rdata_nz(input integer dummy);
	integer j;
	begin
		for (j = 0; j < B; j = j + 1) rdata_nz[j * 8 +: 8] = ddr_axi4_tb.nz(rnd(256));
	end
endfunction

// read checker
always @(posedge clk) begin : rd_check
	reg [CW-1:0] d;
	integer k, i, t, j, ok;
	if (!hrst && ddr_axi4_tb.go && (readdatavalid === 1'bx || waitrequest === 1'bx)) `ERR($sformatf("client %0d: X on readdatavalid/waitrequest", CID))
	if (readdatavalid === 1'b1 && !hrst && !ddr_axi4_tb.chk_off) begin
		if (eq_d.size() == 0) `ERR($sformatf("client %0d: readdatavalid with no read owed", CID))
		else begin
			d = eq_d.pop_front(); k = eq_k.pop_front(); i = eq_i.pop_front(); t = eq_t.pop_front();
			if (k == 0) begin
				if (readdata !== d) `ERR($sformatf("client %0d: read %h, expected %h (byte %0d)", CID, readdata, d, i))
			end
			else if (readdata == 0) n_zero = n_zero + 1;
			else begin
				n_val = n_val + 1;
				if (ddr_axi4_tb.t_run_hi < t - 20)
					`ERR($sformatf("client %0d: non-zero read %h with run low since its acceptance", CID, readdata))
				ok = 1;
				for (j = 0; j < B; j = j + 1) if (i < 0 || !ddr_axi4_tb.in_set(i + j, readdata[j * 8 +: 8], 1)) ok = 0;
				if (!ok) `ERR($sformatf("client %0d: storm read %h holds a byte no value of its address (byte %0d)", CID, readdata, i))
			end
		end
	end
	if (rst || hrst) begin eq_d = {}; eq_k = {}; eq_i = {}; eq_t = {}; end
end

// hold measure: waitrequest high with run low after idle, nothing owed to this client
integer hold = 0, since_rst = 0;   // client cycles since its own reset request: its completion is not a hold
always @(posedge clk) begin
	since_rst = rst ? 0 : since_rst + 1;
	if ((read || write) && waitrequest && !rst && !hrst && ddr_axi4_tb.idle_seen && eq_d.size() == 0 && since_rst > 300 &&
	    ddr_axi4_tb.port_clean(CID) &&
	    ddr_axi4_tb.tm_mode[CID] == 0) begin
		hold = hold + 1;
		if (hold > ddr_axi4_tb.max_hold_run0) ddr_axi4_tb.max_hold_run0 = hold;
		if (hold == 65 && !ddr_axi4_tb.dead) begin
			`ERR($sformatf("client %0d held %0d cycles with run low after idle", CID, hold))
			ddr_axi4_tb.dump_port(CID);
		end
	end
	else hold = 0;
end

task do_reset(input integer mid);
	integer n;
	begin
		n = 1 + rnd(8);
		rst <= 1'b1;
		write <= rnd(2); read <= rnd(2); address <= {AWID{1'b1}} - rnd(1000); burstcount <= rnd(256);
		repeat (n) @(posedge clk);
		rst <= 1'b0; write <= 1'b0; read <= 1'b0;
		@(posedge clk);
		n_rst = n_rst + 1;
		if (mid) n_rst_mid = n_rst_mid + 1;
	end
endtask

// a burst: its byte address, length, and whether it lies outside the window
task pick(output [31:0] ba, output integer n, output integer oob);
	integer r, area, k, off;
	reg [31:0] pb;
	begin
		r = rnd(100);
		n = (r < 40) ? 1 + rnd(8) : (r < 80) ? 9 + rnd(56) : (r < 98) ? 65 + rnd(64) : 129 + rnd(127);
		oob = 0;
		r = rnd(100);
		if (r < 6 && ddr_axi4_tb.tm_mode[CID] == 0 && force_op == 0) begin
			oob = 1;
			k = 1 + rnd(8);
			if (n < k + 1) n = k + 1;
			case (rnd(5))
				0: ba = LO - k * B;                                  // straddles the low end
				1: ba = HI - k * B;                                  // straddles the high end
				2: ba = (32'h0010_0000 + rnd(32'h100_0000)) & ~(B - 1);
				3: ba = (HI + rnd(32'h1000_0000)) & ~(B - 1);
				default: ba = 32'hFFFF_FFFF - k * B + 1;             // wraps
			endcase
		end
		else if (last_n > 0 && rnd(10) < 3) begin
			// the last burst's bytes again: a read after a write, a write after a read, overlapping
			ba = last_ba + (rnd(2) ? 0 : rnd(last_n) * B);
			pb = last_pb;
			if (ba + n * B > pb + PS) n = (pb + PS - ba) / B;
			if (n < 1) n = 1;
		end
		else begin
			area = rnd(3);
			pb = ddr_axi4_tb.part_base(CID, area);
			r = rnd(10);
			if (r < 5) off = rnd(PS / B) * B;
			else if (r < 8) off = (1 + rnd(PS / 4096 - 1)) * 4096 - (rnd(6) * B) - (rnd(2) ? 0 : (n / 2) * B);
			else if (r < 9) off = rnd(4) * B;
			else off = PS - n * B - rnd(3) * B;
			if (off < 0) off = 0;
			off = off & ~(B - 1);
			ba = pb + off;
			if (ba + n * B > pb + PS) n = (pb + PS - ba) / B;
			if (n < 1) n = 1;
			last_pb = pb;
		end
		if (!oob) begin last_ba = ba; last_n = n; end
	end
endtask

task do_write(input [31:0] ba, input integer n, input integer oob);
	integer i, j, idx;
	reg [CW-1:0] d;
	reg [B-1:0] be;
	reg aborted;
	begin
		aborted = 1'b0;
		in_wb = 1'b1;
		for (i = 0; i < n && !aborted; i = i + 1) begin
			if (i > 0 && rnd(100) < 4) begin write <= 1'b0; repeat (1 + rnd(4)) @(posedge clk); end
			if (i > 0 && rnd(1000) < 4 && ddr_axi4_tb.rst_ok[CID] && ddr_axi4_tb.tm_mode[CID] == 0 && force_op == 0 && dir_op == 0) begin
				do_reset(1);
				aborted = 1'b1;
			end
			else begin
				d = rdata_nz(0);
				be = (rnd(10) < 6) ? {B{1'b1}} : rnd(1 << B);
				if (i == 0 || rnd(10) < 7) begin address <= ba[31:LB0]; burstcount <= n; end
				else begin address <= rnd(1 << 20); burstcount <= rnd(256); end   // ignored after the first beat
				writedata <= d; byteenable <= be; write <= 1'b1;
				@(posedge clk);
				while (waitrequest && !hrst) @(posedge clk);
				if (hrst) aborted = 1'b1;
				else if (!oob) for (j = 0; j < B; j = j + 1) if (be[j]) begin
					idx = ddr_axi4_tb.idx_core(ba + i * B + j);
					if (idx < 0) `ERR($sformatf("client %0d: bench wrote an untracked byte", CID))
					else if (!ddr_axi4_tb.poisoned(ba + i * B + j)) ddr_axi4_tb.ref_write(idx, d[j * 8 +: 8]);
				end
				if (ddr_axi4_tb.tm_mode[CID] != 0 && !aborted) ddr_axi4_tb.tm_words[CID] = ddr_axi4_tb.tm_words[CID] + 1;
			end
		end
		write <= 1'b0;
		in_wb = 1'b0;
	end
endtask

task do_read(input [31:0] ba, input integer n, input integer oob);
	integer i, j, idx, kk, tt;
	reg [CW-1:0] d;
	begin
		address <= ba[31:LB0]; burstcount <= n; read <= 1'b1;
		@(posedge clk);
		while (waitrequest && !hrst) @(posedge clk);
		if (!hrst) for (i = 0; i < n; i = i + 1) begin
			idx = oob ? -1 : ddr_axi4_tb.idx_core(ba + i * B);
			for (j = 0; j < B; j = j + 1)
				d[j * 8 +: 8] = (oob || idx < 0 || ddr_axi4_tb.poisoned(ba + i * B)) ? 8'd0 : ddr_axi4_tb.refm[idx + j];
			eq_d.push_back(d);
			kk = (oob || ddr_axi4_tb.poisoned(ba + i * B)) ? 0 : ddr_axi4_tb.mode;
			eq_k.push_back(kk);
			eq_i.push_back(idx);
			tt = $time;
			eq_t.push_back(tt);
		end
		read <= 1'b0;
	end
endtask

// throughput patterns: back to back, sequential in partition 0
reg [31:0] t_addr = 0;
task tput_op;
	integer n;
	begin
		n = ddr_axi4_tb.tm_len[CID];
		if (t_addr == 0 || t_addr + n * B > ddr_axi4_tb.part_base(CID, 2) + PS) t_addr = ddr_axi4_tb.part_base(CID, 2);
		if (ddr_axi4_tb.tm_mode[CID] == 1) begin do_read(t_addr, n, 0); end
		else do_write(t_addr, n, 0);
		t_addr = t_addr + n * B;
	end
endtask

always @(posedge clk) if (readdatavalid === 1'b1 && ddr_axi4_tb.tm_mode[CID] == 1)
	ddr_axi4_tb.tm_words[CID] = ddr_axi4_tb.tm_words[CID] + 1;

initial begin : main
	reg [31:0] ba;
	integer n, oob, op, g;
	s = ddr_axi4_tb.seed * 104729 + CID * 7717 + 1;
	wait (ddr_axi4_tb.go);
	while (!ddr_axi4_tb.stop_all) begin
		if (hrst || !(force_op != 0 || dir_op != 0 || (en && (ddr_axi4_tb.tm_mode[CID] != 0 || (!ddr_axi4_tb.pause && nbursts < target))))) begin
			busy = 1'b0; read <= 1'b0; write <= 1'b0;
			@(posedge clk);
		end
		else if (ddr_axi4_tb.tm_mode[CID] != 0) begin
			busy = 1'b1;
			tput_op;
			nbursts = nbursts + 1;
			busy = 1'b0;
		end
		else begin
			busy = 1'b1;
			g = rnd(10);
			if (g < 5) begin read <= 1'b0; write <= 1'b0; repeat (rnd(g < 2 ? 4 : 40)) @(posedge clk); end
			if (force_op == 0 && dir_op == 0 && rnd(1000) < 3 && ddr_axi4_tb.rst_ok[CID]) do_reset(0);
			pick(ba, n, oob);
			op = force_op ? force_op : 1 + rnd(2);
			if (force_op) begin ba = ddr_axi4_tb.part_base(CID, 0); oob = 0; n = 128; force_op = 0; end
			if (dir_op) begin op = dir_op; ba = dir_ba; n = dir_n; oob = dir_oob; end
			if (oob) oob_n = oob_n + 1;
			if (op == 1) do_write(ba, n, oob); else do_read(ba, n, oob);
			nbursts = nbursts + 1;
			if (dir_op) dir_op = 0;
			else if (rnd(1000) < 2 && eq_d.size() > 0 && ddr_axi4_tb.rst_ok[CID]) do_reset(0);   // with reads owed
			busy = 1'b0;
		end
	end
end

endmodule

`default_nettype wire
