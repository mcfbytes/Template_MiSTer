//============================================================================
//  ddr_axi4_tb.sv -- part of the DE25 framework
//  SPDX-License-Identifier: GPL-3.0-or-later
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
//   Y, Z  as X, with clk (Y) or ram2's clock (Z) silent from the start until the other side has left reset: the
//      running side's handshake has no X and the port stays closed; once the clock starts, no X and both open
//   F  force: every state register is deposited with each encoding of its low bits (and edge and random values),
//      then reset: idle returns, the AXI valids are low, and an exact traffic phase follows; 64 trials
//   A  directed: ram1/ram2 word 0x0400_0000 at AxADDR 0xA000_0000, vbuf word 0x01E0_0000 at 0x9E00_0000, and on
//      a 64-bit and the 128-bit port a burst just below, across, at, and just past each end of the window
//   W  warm reboot: the reset rises inside a W burst and inside an R burst; VALIDs low a cycle after its edge,
//      none in reset, the clients held by waitrequest, then served exactly again
//   B  a client that takes read words only while waitrequest is low: a write, then a read of 1 to 255 words from every
//      lane, on each port in turn; the write inside the read's words, or apart from them and slow to leave
//   G  strobe holes: every entry of a port's write FIFO filled with strobes, then short writes from every lane whose
//      other lanes must stay unwritten; the last word of each has part of its bytes
//   T  throughput against a fixed-latency slave (prints figures)
// On every arm: `drained` implies idle and, in the cycle it was taken from, every port's queues empty (no segment,
// claim or reservation; while the port reads open, no command, split or read word left).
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
integer poison = 0;        // arms E: bit 0 writes, bit 1 reads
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

function integer poisoned_w(input [31:0] a);
	poisoned_w = poison[0] && idx_core(a) >= 0 && ((a >> 12) & 7) == 5;
endfunction
function integer poisoned_r(input [31:0] a);
	poisoned_r = poison[1] && idx_core(a) >= 0 && ((a >> 12) & 7) == 5;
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
reg clk_stop = 1'b0;           // arm Y: clk silent from the start while the client sides start
reg never1 = 1'b0;             // arm Q: ram1's clock never runs
reg [1:0] khold = 2'b00;       // arm K: client clocks held stopped
reg [1:0] kx = 2'b00;          // arm O: clients whose port is closed by the clk side's lone reset
real P1 = 18.626, P2 = 40.690;
real PMX = 60.0;   // hold_resets' unit: the slowest client period, at least 60 ns
always #(clkp / 2000.0) if (!clk_stop || clk) clk = ~clk;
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
wire  [1:0] popen;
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
	.clk(clk), .rst(rst), .run(run), .idle(idle), .oob(oob), .rerr(rerr), .port_open(popen),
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
integer tm_wwords [0:2];
integer rst_ok  [0:2];
reg     idle_seen = 1'b0;      // idle read 1 since run last fell, run still low

// arm S swaps in the real shapes: ram1 a ddram-pattern client (no reset), ram2 the framework's own ddr_svc; the
// bench drives their reset requests
reg         real_cl = 1'b0, srq1 = 1'b0, srq2 = 1'b0;
wire [28:0] xa1, xa2, ya1, ya2;
wire  [7:0] xbc1, xbc2, ybc1, ybc2, xbe1, xbe2, ybe1, ybe2;
wire        xwr1, xwr2, xrd1, xrd2, xrq1, xrq2, ywr1, ywr2, yrd1, yrd2;
wire [63:0] xwd1, xwd2, ywd1, ywd2;
assign a1 = real_cl ? ya1 : xa1;  assign bc1 = real_cl ? ybc1 : xbc1; assign be1 = real_cl ? ybe1 : xbe1;
assign wr1 = real_cl ? ywr1 : xwr1; assign rd1 = real_cl ? yrd1 : xrd1; assign wd1 = real_cl ? ywd1 : xwd1;
assign rq1 = real_cl ? srq1 : xrq1;
assign a2 = real_cl ? ya2 : xa2;  assign bc2 = real_cl ? ybc2 : xbc2; assign be2 = real_cl ? ybe2 : xbe2;
assign wr2 = real_cl ? ywr2 : xwr2; assign rd2 = real_cl ? yrd2 : xrd2; assign wd2 = real_cl ? ywd2 : xwd2;
assign rq2 = real_cl ? srq2 : xrq2;

ddr_client #(.CW(64),  .AWID(29), .CID(0)) cl1 (.clk(c1), .hrst(hard_rst1), .rst(xrq1), .address(xa1), .burstcount(xbc1),
	.waitrequest(wq1), .readdata(rdd1), .readdatavalid(rv1), .read(xrd1), .writedata(xwd1), .byteenable(xbe1), .write(xwr1));
ddr_client #(.CW(64),  .AWID(29), .CID(1)) cl2 (.clk(c2), .hrst(hard_rst2), .rst(xrq2), .address(xa2), .burstcount(xbc2),
	.waitrequest(wq2), .readdata(rdd2), .readdatavalid(rv2), .read(xrd2), .writedata(xwd2), .byteenable(xbe2), .write(xwr2));
ddram_client dd1 (.clk(c1), .rq(srq1), .waitrequest(wq1), .readdata(rdd1), .readdatavalid(rv1), .address(ya1),
	.burstcount(ybc1), .read(yrd1), .write(ywr1), .writedata(ywd1), .byteenable(ybe1));

// ddr_svc on ram2: two channels of read requests, each a toggle
reg  [31:3] s_addr0 = 0, s_addr1 = 0;
reg   [7:0] s_burst0 = 1, s_burst1 = 1;
reg         s_req0 = 1'b0, s_req1 = 1'b0;
wire [63:0] s_data0, s_data1;
wire        s_rdy0, s_rdy1;
wire  [7:0] s_bcnt;
ddr_svc svc (.clk(c2), .ram_waitrequest(wq2), .ram_burstcnt(ybc2), .ram_addr(ya2), .ram_readdata(rdd2),
	.ram_read_ready(rv2), .ram_read(yrd2), .ram_writedata(ywd2), .ram_byteenable(ybe2), .ram_write(ywr2), .ram_bcnt(s_bcnt),
	.ch0_addr(s_addr0), .ch0_burst(s_burst0), .ch0_data(s_data0), .ch0_req(s_req0), .ch0_ready(s_rdy0),
	.ch1_addr(s_addr1), .ch1_burst(s_burst1), .ch1_data(s_data1), .ch1_req(s_req1), .ch1_ready(s_rdy1));
// ddr_svc leaves these to the FPGA's power-up value, 0
initial begin svc.ram_read = 1'b0; svc.ram_write = 1'b0; svc.ram_burst = 8'd1; svc.ram_address = 0; svc.ram_bcnt = 0; svc.ready = 0; end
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
reg     lfix = 1'b0;           // arm L: every ready exactly fix_lat cycles late, every response fix_lat after
integer inj = 0, n_inj = 0;    // arm J: 1 stray B, 2 stray R, 3 early RLAST, 4 RID 1, 5 BID 1
reg     inj_rerr0 = 1'b0;      // rerr read 0 when the injection went out
// the falsifiable idle rule: AXI quiet, nothing owed, run low
integer o_aw = 0, o_b = 0, o_ar = 0, o_rl = 0, qa = 0, qr = 0, n_idle2 = 0;

reg [39:0] awq_a [$]; integer awq_l [$];
reg [255:0] wbq_d [$]; reg [31:0] wbq_s [$]; integer wbq_l [$];
integer bq_due [$]; integer bq_err [$]; integer bq_late [$]; integer bq_t0 [$];
reg [39:0] bq_a [$]; integer bq_l [$];
reg [255:0] la_d [$]; reg [31:0] la_s [$];
reg [39:0] arq_a [$]; integer arq_l [$]; integer arq_due [$]; integer arq_err [$]; integer arq_snap [$];
integer arq_t0 [$];
reg [255:0] snap_d [$];
integer r_beat = 0, r_last_t = 0, b_last_t = 0;
reg     b_pres = 1'b0, r_pres = 1'b0;
reg     w_in_burst = 1'b0;

// statistics and the observed slave latencies (the idle bound's L)
integer n_aw = 0, n_ar = 0, n_wb = 0, n_rb = 0, n_4k = 0, n_pack = 0, n_wstall = 0, n_lmax = 0;
integer max_rstall = 0, cur_rstall = 0, l_obs = 0, aw_w = 0, w_w = 0, ar_w = 0;
integer n_wcut = 0, n_rcut = 0;
integer max_idle_lat = 0, n_idle_meas = 0, max_hold_run0 = 0;
integer t_prog = 0;            // last AXI handshake, ns: the watchdog's progress mark
integer prog_cyc = 0;          // and its cycle: a wait still open counts toward L up to now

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

	// idle: 1 by the second edge after the last response that leaves nothing owed, the third after run fell
	k = (awvalid || arvalid || wvalid || bvalid || rvalid || o_aw != o_b || o_ar != o_rl) ? 1 : 0;
	if (awvalid && awready) o_aw = o_aw + 1;
	if (bvalid && bready && bq_due.size() > 0) o_b = o_b + 1;
	if (arvalid && arready) o_ar = o_ar + 1;
	if (rvalid && rready && arq_a.size() > 0 && r_beat == arq_l[0]) o_rl = o_rl + 1;
	if ((awvalid && awready) || (wvalid && wready) || (bvalid && bready) || (arvalid && arready) || (rvalid && rready))
		begin t_prog = $time; prog_cyc = cyc; end
	qa = (rst || k) ? 0 : qa + 1;
	qr = (rst || run) ? 0 : qr + 1;
	if (!rst && !chk_off && !dead && qa >= 2 && qr >= 3) begin
		if (!idle) `ERR($sformatf("idle 0 with run low %0d cycles and AXI quiet, nothing owed, %0d cycles", qr, qa))
		else if (qa == 2 || qr == 3) n_idle2 = n_idle2 + 1;
	end
	if (!rst && !chk_off && lfix && !idle && !run && run_low_n > idle_bound(fix_lat))
		`ERR($sformatf("L: idle not up %0d cycles after run fell, bound %0d at L %0d", run_low_n, idle_bound(fix_lat), fix_lat))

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
		if (!run && !dead && run_low_n > idle_bound(l_obs > cyc - prog_cyc ? l_obs : cyc - prog_cyc) && !idle)
			`ERR($sformatf("idle not up %0d cycles after run fell (bound %0d, L %0d)", run_low_n,
			     idle_bound(l_obs > cyc - prog_cyc ? l_obs : cyc - prog_cyc), l_obs > cyc - prog_cyc ? l_obs : cyc - prog_cyc))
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
	if (bvalid && bready) b_last_t = cyc;
	if (bvalid && bready && bq_due.size() == 0) b_pres = 1'b0;   // an injected stray B
	else if (bvalid && bready) begin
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
		e = poisoned_r(araddr[31:0] - OFS); arq_err.push_back(e);
		arq_t0.push_back(cyc);
		e = fixed ? 0 : (snap_mode == 2 ? srnd(2) : snap_mode);
		arq_snap.push_back(e);
		if (e) for (k = 0; k <= arlen; k = k + 1) snap_d.push_back(mem_beat(araddr + k * 32));
		n_ar = n_ar + 1;
	end
	// R
	if (rvalid && !rready) begin cur_rstall = cur_rstall + 1; if (cur_rstall > max_rstall) max_rstall = cur_rstall; end
	else cur_rstall = 0;
	if (rvalid && rready && arq_a.size() == 0) r_pres = 1'b0;    // an injected stray R
	else if (rvalid && rready) begin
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
		e = poisoned_w(pa[31:0] - OFS);
		k = fixed ? 0 : (late_mode == 2 ? srnd(2) : late_mode);
		for (j = 0; j < bq_late.size(); j = j + 1) if (bq_late[j]) k = 1;   // same ID: never ahead of a held write
		for (j = 0; j <= n; j = j + 1) begin
			if (wbq_l[0] != (j == n) && !chk_off) `ERR($sformatf("WLAST at beat %0d of %0d", j, n + 1))
			if (!e && !k) mem_apply(awq_a[0] + j * 32, wbq_d[0], wbq_s[0]);
			if (!e && k) begin la_d.push_back(wbq_d[0]); la_s.push_back(wbq_s[0]); end
			void'(wbq_d.pop_front()); void'(wbq_s.pop_front()); void'(wbq_l.pop_front());
		end
		j = cyc + (fixed ? fix_lat : srnd(lat_b));
		if (lfix && bq_due.size() > 0) begin cnt = bq_due.size(); e = bq_due[cnt - 1]; if (e + fix_lat > j) j = e + fix_lat; end
		e = poisoned_w(pa[31:0] - OFS);
		bq_due.push_back(j); bq_err.push_back(e); j = (!e && k) ? 1 : 0; bq_late.push_back(j);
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
		if (inj == 1 && bq_due.size() == 0 && !b_pres && !awvalid && !wvalid && awq_a.size() == 0 && wbq_d.size() == 0) begin
			bvalid <= 1'b1; bresp <= 2'b00; bid <= 5'd0; b_pres = 1'b1; inj = 0; n_inj = n_inj + 1; inj_rerr0 = !rerr;
		end
		else if (bq_due.size() > 0 && !b_pres && bq_due[0] <= cyc && !dead && (fixed || srnd(100) < p_b)) begin
			bvalid <= 1'b1; bresp <= bq_err[0] ? 2'b10 : 2'b00; bid <= 5'd0; b_pres = 1'b1;
			if (inj == 5) begin bid <= 5'd1; inj = 0; n_inj = n_inj + 1; inj_rerr0 = !rerr; end
			lobs(cyc - ((lfix && b_last_t > bq_t0[0]) ? b_last_t : bq_t0[0]));
		end
		else bvalid <= 1'b0;
	end
	// drive R
	if (!(rvalid && !rready)) begin
		if (inj == 2 && arq_a.size() == 0 && !r_pres && !arvalid) begin
			rvalid <= 1'b1; rdata <= 256'd0; rresp <= 2'b00; rlast <= 1'b1; rid <= 5'd0; r_pres = 1'b1;
			inj = 0; n_inj = n_inj + 1; inj_rerr0 = !rerr;
		end
		else if (arq_a.size() > 0 && !r_pres && arq_due[0] <= cyc && !dead && (fixed || srnd(100) < p_r) &&
		    (!lfix || cyc >= r_last_t + fix_lat)) begin
			if (r_beat == 0 && !(lfix && r_last_t > arq_t0[0])) lobs(cyc - arq_t0[0]); else lobs(cyc - r_last_t);
			d = arq_snap[0] ? snap_d.pop_front() : mem_beat(arq_a[0] + r_beat * 32);
			rvalid <= 1'b1; rdata <= arq_err[0] ? {8{32'hBAD0BAD0}} : d; rresp <= arq_err[0] ? 2'b10 : 2'b00;
			rlast <= r_beat == arq_l[0]; rid <= 5'd0; r_pres = 1'b1;
			if (inj == 3 && r_beat == 0 && arq_l[0] > 0) begin rlast <= 1'b1; inj = 0; n_inj = n_inj + 1; inj_rerr0 = !rerr; end
			if (inj == 4) begin rid <= 5'd1; inj = 0; n_inj = n_inj + 1; inj_rerr0 = !rerr; end
		end
		else rvalid <= 1'b0;
	end
	// readies
	if (lfix) begin
		awready <= awvalid && !awready && aw_w >= fix_lat;
		wready  <= wvalid && !wready && w_w >= fix_lat;
		arready <= arvalid && !arready && ar_w >= fix_lat;
	end
	else begin
		awready <= !dead && (fixed || (srnd(100) < p_aw && (wmode != 2 || wbq_d.size() > 0)));
		wready  <= !dead && (fixed || (srnd(100) < p_w && (wmode != 1 || awq_a.size() > 0)));
		arready <= !dead && (fixed || srnd(100) < p_ar);
	end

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

// the read hazard against the text it replaced (its proof: tb/de25/ddr_hz.sh), at every clock a split is offered
integer hzp, hzk, hze, hz_a, hz_n, hz_s, hz_m, n_hz = 0, n_hzp = 0;
reg     hz_o;
always @(negedge clk) if (!rst && !chk_off) begin
	for (hzp = 0; hzp < 3; hzp = hzp + 1) if (dut.sp_v[hzp]) begin
		hz_o = 1'b0;
		hz_s = dut.sp_a[hzp]; hz_m = dut.sp_n[hzp];
		for (hzk = 0; hzk < dut.wr_out; hzk = hzk + 1) begin
			hze = (dut.wq_bp + hzk) % 4;
			hz_a = dut.wq_a[hze * 27 +: 27]; hz_n = dut.wq_n[hze * 8 +: 8];
			if (dut.wq_c[hze * 2 +: 2] == hzp && hz_a < hz_s + hz_m && hz_s < hz_a + hz_n) hz_o = 1'b1;
		end
		if (hz_o && !dut.sp_w[hzp]) n_hz = n_hz + 1;
		if (dut.hz[hzp] !== hz_o) `ERR($sformatf("hazard: port %0d reads %b, a write in flight overlaps: %b", hzp, dut.hz[hzp], hz_o))
	end
end

// slave knobs move every few microseconds; now and then a heavy stall phase
task knobs;
	begin
		p_aw = 10 + srnd(91); p_w = 10 + srnd(91); p_ar = 10 + srnd(91); p_b = 10 + srnd(91); p_r = 10 + srnd(91);
		if (srnd(8) == 0) begin p_w = 1 + srnd(5); p_r = 1 + srnd(5); end
		lat_b = 1 + srnd(40); lat_r = 1 + srnd(80); wmode = srnd(3);
	end
endtask

// ---------------------------------------------------------------- watchdog
// A hang fails the arm within a few milliseconds of simulated time: a client operation (a burst taken and its
// words back, a ddr_svc request, a ddram request) that has not finished in WD_NS, or a drain that never comes.
integer WD_NS = 2_000_000;      // scaled with the slowest client clock (main)
integer WSC = 1;                // the same scale for the bench's own clk-counted waits
task wd_fail(input string msg);
	begin
		errors = errors + 1;
		$display("ERROR t=%0t watchdog: %0s", $time, msg);
		dump1; dump2; dump3;
		$display("DDR arm %0s seed %0d RD_OUT %0d WR_OUT %0d MAXB %0d: FAIL (watchdog)", arm, seed, RD_OUT, WR_OUT, MAXB);
		$finish;
	end
endtask
initial forever begin : watchdog
	#(20000);
	if (go && !dead && !stop_all) begin
		if (cl1.busy && !c1_stop && !rst1 && !kx[0] && $time - cl1.t_op > WD_NS) wd_fail($sformatf("ram1 client stuck in an operation since %0t", cl1.t_op));
		if (cl2.busy && !c2_stop && !rst2 && !kx[1] && $time - cl2.t_op > WD_NS) wd_fail($sformatf("ram2 client stuck in an operation since %0t", cl2.t_op));
		if (cl3.busy && !rst && $time - cl3.t_op > WD_NS) wd_fail($sformatf("vbuf client stuck in an operation since %0t", cl3.t_op));
	end
end

// ---------------------------------------------------------------- helpers
`define PORT_EMPTY(p) (!p.k_open || (!p.term && !p.in_b && !p.sp_v && !p.cq_v && p.ws_wp == p.ws_rp && p.rs_wp == p.rs_rp && !p.rq_v))
function integer slave_quiet;
	slave_quiet = !awvalid && !wvalid && !arvalid && awq_a.size() == 0 && wbq_d.size() == 0 && bq_due.size() == 0 &&
	              arq_a.size() == 0 && !bvalid && !rvalid &&
	              `PORT_EMPTY(dut.p_ram1) && `PORT_EMPTY(dut.p_ram2) && `PORT_EMPTY(dut.p_vbuf);
endfunction

task wait_clients_idle;
	integer n;
	begin
		n = 0;
		while ((!c1_stop && !kx[0] && (cl1.busy || cl1.pend_n())) || (!c2_stop && !kx[1] && (cl2.busy || cl2.pend_n())) ||
		       cl3.busy || cl3.pend_n()) begin
			@(posedge clk); n = n + 1;
			if (n > 200000 * WSC) wd_fail($sformatf("clients did not drain: owed %0d %0d %0d words", cl1.pend_n(), cl2.pend_n(), cl3.pend_n()));
		end
	end
endtask

task wait_quiet(input integer m);
	integer q, n;
	begin
		q = 0; n = 0;
		// quiet for m clk cycles plus three periods of the slowest client clock (4 * WSC clk is about one): a
		// client's last word reaches the clk side only once its pointer is published, a client cycle after the push
		while (q < m + 12 * WSC) begin
			@(posedge clk); n = n + 1;
			q = slave_quiet() ? q + 1 : 0;
			if (n > 200000 * WSC) wd_fail("AXI did not go quiet");
		end
	end
endtask

task final_compare(input [8*16-1:0] what);
	integer i, nbad;
	begin
		// every word an open cross-clock port accepted is visible to its clk side: else the compare is early
		if ((dut.p_ram1.k_open && dut.p_ram1.c_open && (dut.p_ram1.f_cmd.wp_r != dut.p_ram1.f_cmd.wp ||
		                                                 dut.p_ram1.f_wr.wp_r != dut.p_ram1.f_wr.wp)) ||
		    (dut.p_ram2.k_open && dut.p_ram2.c_open && (dut.p_ram2.f_cmd.wp_r != dut.p_ram2.f_cmd.wp ||
		                                                 dut.p_ram2.f_wr.wp_r != dut.p_ram2.f_wr.wp)))
			`ERR($sformatf("%0s: compared before a cross-clock port's accepted words reached clk", what))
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
		begin if (!never1) begin @(posedge c1); rst1 <= 1'b0; end end
		begin @(posedge c2); rst2 <= 1'b0; end
	join
endtask

task hold_resets;
	begin
		rst <= 1'b1; rst1 <= 1'b1; rst2 <= 1'b1;
		#(8 * PMX + 8 * clkp / 1000.0);
		c1_stop = never1; c2_stop = 1'b0;
		#(8 * PMX);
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
			c1_stop = never1 | khold[0]; c2_stop = khold[1];
		end
	end
end

// knob mover
reg knobs_on = 1'b1;
initial forever begin #(3000 + srnd(10) * 1000); if (knobs_on && !fixed) knobs; end

// ---------------------------------------------------------------- phases
integer total_bursts;
integer tmask = 7;             // the clients traffic() drives
integer reuse10 = 3;           // tenths of a client's bursts that reuse its last burst's bytes
task traffic(input integer nb);
	begin
		cl1.target = cl1.nbursts + (tmask[0] ? nb : 0); cl2.target = cl2.nbursts + (tmask[1] ? nb : 0);
		cl3.target = cl3.nbursts + (tmask[2] ? nb : 0);
		pause = 1'b0;
		while (cl1.nbursts < cl1.target || cl2.nbursts < cl2.target || cl3.nbursts < cl3.target) @(posedge clk);
		pause = 1'b1;
		c1_stop = never1 | khold[0]; c2_stop = khold[1];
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
		c1_stop = never1 | khold[0]; c2_stop = khold[1];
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

// the port has no write burst open, so none to complete for a reset request
function integer port_clean(input integer c);
	port_clean = (c == 0) ? (!dut.p_ram1.in_b && !dut.p_ram1.term) : (c == 1) ? (!dut.p_ram2.in_b && !dut.p_ram2.term) :
	             (!dut.p_vbuf.in_b && !dut.p_vbuf.term);
endfunction

// both sides of the port are open (a closed port holds its client by design)
function integer port_open(input integer c);
	port_open = (c == 0) ? (dut.p_ram1.c_open && dut.p_ram1.k_open) : (c == 1) ? (dut.p_ram2.c_open && dut.p_ram2.k_open) : 1;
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
	$display("  port: sp_v %0d sp_w %0d n %0d rdy %0d left %0d wcnt %0d claim %0d rused %0d resv %0d ws %0d/%0d rs %0d/%0d wsb %0d rsb %0d wv %0d rdy_w %0d cq_v %0d inb %0d wbl %0d term %0d wf %0d cf %0d open %0d/%0d", \
	         p.sp_v, p.sp_w, p.sp_n, p.sp_rdy, p.hd_left, p.w_cnt, p.wclaim, p.r_used, p.rresv, p.ws_wp, p.ws_rp, p.rs_wp, p.rs_rp, \
	         p.ws_b, p.rs_b, p.w_v, p.w_rdy, p.cq_v, p.in_b, p.wb_left, p.term, p.wf_full, p.cf_full, p.c_open, p.k_open); \
endtask
`DUMP(dump1, dut.p_ram1)
`DUMP(dump2, dut.p_ram2)
`DUMP(dump3, dut.p_vbuf)

// arm F: deposit values into every state register
task deposit(input integer k);
	reg [255:0] r;
	begin
		r = {8{srnd(32'h7FFF_FFFF)}};
		dut.run_r = k; dut.idle = k >> 1; dut.drained = k >> 2; dut.oob = r; dut.rerr = k;
		dut.m_awvalid = k; dut.m_awaddr = r; dut.m_awlen = k * 37; dut.m_arvalid = k >> 1; dut.m_araddr = ~r; dut.m_arlen = k * 53;
		dut.wq_c = r; dut.wq_n = r >> 8; dut.wq_wp = k; dut.wq_wr = k >> 1; dut.wq_bp = k * 3; dut.wbeat = (k & 1) ? 8'hFF : k * 7;
		dut.wq_a = ~r; dut.wage0 = k; dut.wage1 = k + 1;
		dut.rq_c = ~r; dut.rq_n = r >> 16; dut.rq_wp = k + 2; dut.rq_rp = k; dut.rbeat = (k & 2) ? 8'hFF : k * 11;
		dut.rcnt0 = k + 1; dut.rcnt1 = k + 2; dut.rcnt2 = k; dut.rage0 = k + 4; dut.rage1 = k;
		dep_port1(k, r); dep_port2(k, ~r); dep_port3(k, r >> 3);
	end
endtask
`define DEP_PORT(name, p) \
task name(input integer k, input [255:0] r); \
	begin \
		p.c_readdata = r; p.c_readdatavalid = k; p.wb_left = (k & 4) ? 8'hFF : k * 13; p.wl = k; p.wmid = k >> 3; \
		p.term = k >> 2; p.rcur_r = k; p.rmid = k >> 1; \
		p.sp_open = k; p.sp_w = k >> 1; p.sp_ok = k >> 2; p.hd_a = r; p.hd_left = k * 29; p.hd_first = k; p.hd_lo = k; p.hd_hi = k >> 1; \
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
		dut.p_ram1.g_hs.ddrh_c_lwx = k; dut.p_ram1.g_hs.ddrh_k_lwx = k >> 1; dut.p_ram1.g_hs.hk_d = k >> 2;
		dut.p_ram1.g_hs.hc_d = k >> 3; dut.p_ram2.g_hs.ddrh_c_lwx = ~k; dut.p_ram2.g_hs.ddrh_k_lwx = k;
		dut.p_ram2.g_hs.hk_d = k; dut.p_ram2.g_hs.hc_d = ~k; dut.p_ram1.g_hs.c2k.lws1_q = k; dut.p_ram2.g_hs.k2c.lws0_q = k;
		dut.p_ram1.g_hs.cp = k; dut.p_ram1.g_hs.kp = k >> 1; dut.p_ram1.g_hs.cdl = k; dut.p_ram1.g_hs.kdl = k >> 2;
		dut.p_ram2.g_hs.cp = ~k; dut.p_ram2.g_hs.kp = k; dut.p_ram2.g_hs.cdl = k >> 1; dut.p_ram2.g_hs.kdl = ~k;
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
		o_aw = 0; o_b = 0; o_ar = 0; o_rl = 0;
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
		tm_mode[c] = m; tm_len[c] = len; tm_words[c] = 0; tm_wwords[c] = 0;
		pause = 1'b0;
		repeat (500) @(posedge clk);
		w0 = (m == 2) ? tm_wwords[c] : tm_words[c]; t0 = $time;
		repeat (4000) @(posedge clk);
		mbs = (((m == 2) ? tm_wwords[c] : tm_words[c]) - w0) * (c == 2 ? 16.0 : 8.0) * 1000.0 / ($time - t0);
		pause = 1'b1;
		tm_mode[c] = 0;
		wait_clients_idle;
		wait_quiet(50);
		$display("T: %0s %0s bursts of %0d words, slave latency %0d clk: %0.1f MB/s (%0.2f AXI beats per clk)",
		         c == 2 ? "vbuf" : c == 1 ? "ram2" : "ram1", m == 1 ? "read" : "write", len, lat, mbs,
		         mbs / (32.0 * 1000.0 / (clkp / 1000.0)));
	end
endtask

// arm K: a warm reboot with client `which`'s clock stopped mid-traffic; its domain's reset takes effect only when
// the clock returns. Meanwhile its port must stay closed and the other two be served exactly.
reg [1:0] kmon = 2'b00;
always @(posedge clk) if (!rst) begin
	if (kmon[0] && (dut.p_ram1.k_open || dut.gw[0] || dut.gr[0])) `ERR("K/O: ram1's port served while it must be closed")
	if (kmon[1] && (dut.p_ram2.k_open || dut.gw[1] || dut.gr[1])) `ERR("K/O: ram2's port served while it must be closed")
end
integer n_kmid = 0;

reg fchk_off = 1'b0;   // arm F: deposited pointers, until the reset

// drained, every arm: a register of the cycle before this negedge's edge, so it is held against drn_q, the queues
// as the previous negedge saw them (the same cycle); idle is a register of that cycle too
`define PORT_QUIET(p) (p.ws_wp == p.ws_rp && p.rs_wp == p.rs_rp && p.wclaim == 0 && p.rresv == 0 && \
                       (!p.k_open || (!p.sp_v && !p.cq_v && p.f_rd.w_used == 0)))
reg drn_q = 1'b0;
always @(negedge clk) begin
	if (!rst && !fchk_off && dut.drained === 1'b1) begin
		if (idle !== 1'b1) `ERR("drained while idle is 0")
		if (!drn_q) `ERR("drained with a port's segment, command or read word left")
	end
	drn_q = `PORT_QUIET(dut.p_ram1) && `PORT_QUIET(dut.p_ram2) && `PORT_QUIET(dut.p_vbuf);
end
// Every cross-clock FIFO: the reader never takes an entry the writer did not write (ddr_fifo_chk). A pointer that
// moved under the reader (a lone reset published through) shows as a take with nothing written.
ddr_fifo_chk #(.NM("ram1 f_cmd")) chk_ram1_f_cmd (
	.w_clk(dut.p_ram1.f_cmd.w_clk), .w_ev(dut.p_ram1.f_cmd.w_push && !dut.p_ram1.f_cmd.w_full && !dut.p_ram1.f_cmd.w_rst),
	.r_clk(dut.p_ram1.f_cmd.r_clk), .r_rst(dut.p_ram1.f_cmd.r_rst), .r_ev(dut.p_ram1.f_cmd.r_pop && dut.p_ram1.f_cmd.r_v));
ddr_fifo_chk #(.NM("ram1 f_wr")) chk_ram1_f_wr (
	.w_clk(dut.p_ram1.f_wr.w_clk), .w_ev(dut.p_ram1.f_wr.w_push && !dut.p_ram1.f_wr.w_full && !dut.p_ram1.f_wr.w_rst),
	.r_clk(dut.p_ram1.f_wr.r_clk), .r_rst(dut.p_ram1.f_wr.r_rst), .r_ev(dut.p_ram1.f_wr.r_pop && dut.p_ram1.f_wr.r_v));
ddr_fifo_chk #(.NM("ram1 f_rd")) chk_ram1_f_rd (
	.w_clk(dut.p_ram1.f_rd.w_clk), .w_ev(dut.p_ram1.f_rd.w_push && !dut.p_ram1.f_rd.w_full && !dut.p_ram1.f_rd.w_rst),
	.r_clk(dut.p_ram1.f_rd.r_clk), .r_rst(dut.p_ram1.f_rd.r_rst), .r_ev(dut.p_ram1.f_rd.r_pop && dut.p_ram1.f_rd.r_v));
ddr_fifo_chk #(.NM("ram2 f_cmd")) chk_ram2_f_cmd (
	.w_clk(dut.p_ram2.f_cmd.w_clk), .w_ev(dut.p_ram2.f_cmd.w_push && !dut.p_ram2.f_cmd.w_full && !dut.p_ram2.f_cmd.w_rst),
	.r_clk(dut.p_ram2.f_cmd.r_clk), .r_rst(dut.p_ram2.f_cmd.r_rst), .r_ev(dut.p_ram2.f_cmd.r_pop && dut.p_ram2.f_cmd.r_v));
ddr_fifo_chk #(.NM("ram2 f_wr")) chk_ram2_f_wr (
	.w_clk(dut.p_ram2.f_wr.w_clk), .w_ev(dut.p_ram2.f_wr.w_push && !dut.p_ram2.f_wr.w_full && !dut.p_ram2.f_wr.w_rst),
	.r_clk(dut.p_ram2.f_wr.r_clk), .r_rst(dut.p_ram2.f_wr.r_rst), .r_ev(dut.p_ram2.f_wr.r_pop && dut.p_ram2.f_wr.r_v));
ddr_fifo_chk #(.NM("ram2 f_rd")) chk_ram2_f_rd (
	.w_clk(dut.p_ram2.f_rd.w_clk), .w_ev(dut.p_ram2.f_rd.w_push && !dut.p_ram2.f_rd.w_full && !dut.p_ram2.f_rd.w_rst),
	.r_clk(dut.p_ram2.f_rd.r_clk), .r_rst(dut.p_ram2.f_rd.r_rst), .r_ev(dut.p_ram2.f_rd.r_pop && dut.p_ram2.f_rd.r_v));

// A closed c side delivers nothing (the contract's ruling): readdatavalid only after a cycle the side read open.
reg c1_open_d = 1'b0, c2_open_d = 1'b0;
always @(posedge c1) begin
	if (!rst1 && rv1 === 1'b1 && !c1_open_d) `ERR("ram1: a word delivered by a closed c side")
	c1_open_d <= dut.p_ram1.c_open;
end
always @(posedge c2) begin
	if (!rst2 && rv2 === 1'b1 && !c2_open_d) `ERR("ram2: a word delivered by a closed c side")
	c2_open_d <= dut.p_ram2.c_open;
end

// arm O: one side of open cross-clock ports reset alone, mid-traffic, every clock running. which 0/1: ram1's or
// ram2's c side; 2: the clk side (both cross ports at once). The port must close and stay closed (after the
// bursts it had granted complete) until its other side's reset; the others stay exact and idle still rises.
integer n_omid = 0;
// dly: the c side's reset code reaches the clk side late, its synchronised value held for longer than a moved
// Gray pointer takes to cross, so the clk side is still open when any pointer the reset moved would arrive: the
// c side's pointer hold through its reset is all that keeps a stale entry from being read.
reg  [1:0] hold_hc;
integer    n_odly = 0;
task code_late(input integer which);
	integer n;
	begin
		if (which == 0) begin hold_hc = dut.p_ram1.g_hs.hc_s; force dut.p_ram1.g_hs.hc_s = hold_hc; end
		else begin hold_hc = dut.p_ram2.g_hs.hc_s; force dut.p_ram2.g_hs.hc_s = hold_hc; end
		if ((which == 0 ? dut.p_ram1.f_cmd.rp : dut.p_ram2.f_cmd.rp) != 0 && (which == 0 ? `PORT_EMPTY(dut.p_ram1) : `PORT_EMPTY(dut.p_ram2)))
			n_odly = n_odly + 1;
		// the moved Gray could reach clk two c periods and three clk cycles after the reset is set
		n = 8 + $rtoi(2.0 * ((which == 0) ? P1 : P2) * 1000.0 / clkp);
		repeat (n) @(posedge clk);
		if (which == 0) release dut.p_ram1.g_hs.hc_s; else release dut.p_ram2.g_hs.hc_s;
	end
endtask

task oside(input integer which, input integer dly);
	integer n;
	begin
		tmask = 7; mode = 0;
		cl1.target = 1 << 30; cl2.target = 1 << 30; cl3.target = 1 << 30; pause = 1'b0;
		repeat (1000 + srnd(10000)) @(posedge clk);
		n = 0;
		while (n < 4000 && !(w_in_burst || arq_a.size() > 0)) begin @(posedge clk); n = n + 1; end
		if (w_in_burst || arq_a.size() > 0) n_omid = n_omid + 1;
		pause = 1'b1;
		// code-late: the port drained first, so its FIFOs are empty with non-zero pointers and only a moved
		// pointer can make an entry visible
		n = 0;
		while (dly && n < 20000 * WSC && (which == 0 ? (cl1.busy || !`PORT_EMPTY(dut.p_ram1)) : (cl2.busy || !`PORT_EMPTY(dut.p_ram2))))
			begin @(posedge clk); n = n + 1; end
		if (which == 0) begin
			@(posedge c1); rst1 <= 1'b1;
			fork
				if (dly) code_late(0);
				begin repeat (1 + srnd(6)) @(posedge c1); rst1 <= 1'b0; end
			join
		end
		else if (which == 1) begin
			@(posedge c2); rst2 <= 1'b1;
			fork
				if (dly) code_late(1);
				begin repeat (1 + srnd(6)) @(posedge c2); rst2 <= 1'b0; end
			join
		end
		else begin
			kx = 2'b11;
			run <= 1'b0;                                 // RUN is the HPS's register: reset with it
			rst <= 1'b1; chk_off = 1'b1; dead = 1'b1;
			repeat (2 + srnd(6)) @(posedge clk);
			slave_clear;
			rst <= 1'b0;
			repeat (2) @(posedge clk);
			chk_off = 1'b0; dead = 1'b0;
			cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
		end
		$display("O t=%0t: %0s reset alone%0s%0s", $time, which == 0 ? "ram1's c side" : which == 1 ? "ram2's c side" : "the clk side",
		         (w_in_burst || arq_a.size() > 0) ? ", a transaction in flight" : "", dly ? ", its code late" : "");
		// the other side closes: at slow client clocks that takes microseconds, and the c side accepts until then
		n = 0;
		while ((which == 0 && dut.p_ram1.k_open) || (which == 1 && dut.p_ram2.k_open) ||
		       (which == 2 && (dut.p_ram1.c_open || dut.p_ram2.c_open))) begin
			@(posedge clk); n = n + 1; if (n > 2000 * WSC) wd_fail("O: the other side did not close after a lone reset");
		end
		if (popen !== ((which == 0) ? 2'b10 : (which == 1) ? 2'b01 : 2'b00)) `ERR($sformatf("O: port_open %b with a port closed", popen))
		tmask = (which == 0) ? 6 : (which == 1) ? 5 : 4;
		wait_clients_idle;
		wait_quiet(200);       // the bursts the closed port had granted complete
		kmon = (which == 0) ? 2'b01 : (which == 1) ? 2'b10 : 2'b11;
		resync;
		@(posedge clk) run <= 1'b1;
		traffic(nb_target / 16 + 2);
		wait_quiet(200);
		final_compare("a port closed by a lone reset");
		check_idle_falls;
		if ((which != 1 && (dut.p_ram1.c_open || dut.p_ram1.k_open)) || (which != 0 && (dut.p_ram2.c_open || dut.p_ram2.k_open)))
			`ERR("O: a side of the closed port reads open")
		kmon = 2'b00;
		// the other side's reset: the clk side for a c side reset alone (and so ram2's c side too, or it closes);
		// both c sides for the clk side's
		chk_off = 1'b1; dead = 1'b1;
		if (which == 2) begin
			fork
				begin @(posedge c1); rst1 <= 1'b1; repeat (3) @(posedge c1); rst1 <= 1'b0; end
				begin @(posedge c2); rst2 <= 1'b1; repeat (3) @(posedge c2); rst2 <= 1'b0; end
			join
		end
		else begin
			rst <= 1'b1;
			if (which == 0) rst2 <= 1'b1; else rst1 <= 1'b1;
			repeat (40) @(posedge clk);
			slave_clear;
			fork
				begin @(posedge clk); rst <= 1'b0; end
				begin if (which == 0) begin @(posedge c2); rst2 <= 1'b0; end else begin @(posedge c1); rst1 <= 1'b0; end end
			join
		end
		kx = 2'b00;
		repeat (4) @(posedge clk);
		chk_off = 1'b0; dead = 1'b0;
		if (which != 2) begin cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0; end
		n = 0;
		while (!(dut.p_ram1.k_open && dut.p_ram1.c_open && dut.p_ram2.k_open && dut.p_ram2.c_open)) begin
			@(posedge clk); n = n + 1; if (n > 2000 * WSC) wd_fail("O: a port did not open after its other side's reset");
		end
		if (popen !== 2'b11) `ERR($sformatf("O: port_open %b with both ports open", popen))
		wait_clients_idle;
		resync;
		tmask = 7;
		@(posedge clk) run <= 1'b1;
		traffic(nb_target / 16 + 2);
		wait_quiet(200);
		final_compare("the port reopened");
	end
endtask

task kstop(input integer which, input integer t);
	integer n;
	begin
		tmask = 7; mode = 0;
		cl1.target = 1 << 30; cl2.target = 1 << 30; cl3.target = 1 << 30; pause = 1'b0;
		repeat (1000 + srnd(10000)) @(posedge clk);
		n = 0;
		while (n < 4000 && t[1] && !(which ? cl2.in_wb : cl1.in_wb)) begin @(posedge clk); n = n + 1; end
		if (which ? cl2.in_wb : cl1.in_wb) n_kmid = n_kmid + 1;
		khold[which] = 1'b1;
		if (which) c2_stop = 1'b1; else c1_stop = 1'b1;
		$display("K%0d t=%0t: ram%0d's clock stopped%0s", t, $time, which + 1, (which ? cl2.in_wb : cl1.in_wb) ? " mid write burst" : "");
		repeat (50 + srnd(2000)) @(posedge clk);
		rst <= 1'b1; rst1 <= 1'b1; rst2 <= 1'b1; chk_off = 1'b1; dead = 1'b1; pause = 1'b1;
		repeat (40) @(posedge clk);
		slave_clear;
		fork
			begin @(posedge clk); rst <= 1'b0; end
			begin if (which) begin @(posedge c1); rst1 <= 1'b0; end else begin @(posedge c2); rst2 <= 1'b0; end end
		join
		cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
		repeat (20) @(posedge clk);
		chk_off = 1'b0; dead = 1'b0;
		wait_clients_idle;
		resync;
		kmon[which] = 1'b1;
		tmask = which ? 5 : 6;
		@(posedge clk) run <= 1'b1;
		traffic(nb_target / 16 + 2);
		wait_quiet(200);
		final_compare("a port closed");
		check_idle_falls;
		kmon = 2'b00;
		$display("K%0d t=%0t: the port stayed closed, the other two served; the clock returns", t, $time);
		// the clock returns; its domain's reset ends a few of its edges later
		khold = 2'b00; c1_stop = never1; c2_stop = 1'b0;
		if (which) begin repeat (2 + srnd(8)) @(posedge c2); rst2 <= 1'b0; end
		else begin repeat (2 + srnd(8)) @(posedge c1); rst1 <= 1'b0; end
		n = 0;
		while (!(which ? dut.p_ram2.k_open && dut.p_ram2.c_open : dut.p_ram1.k_open && dut.p_ram1.c_open)) begin
			@(posedge clk); n = n + 1; if (n > 2000 * WSC) wd_fail("K: the port did not open after its reset");
		end
		wait_clients_idle;
		tmask = 7;
		@(posedge clk) run <= 1'b1;
		traffic(nb_target / 16 + 2);
		wait_quiet(200);
		final_compare("the port reopened");
	end
endtask

// arm H: the order rule by directed pairs. One pair on port c: a write then a read of the bytes given (op 1),
// or a read then a write (op 2), back to back; the client checks every word against the reference.
integer n_pair = 0, n_pask = 0, n_pwok = 0;      // pairs; write beats asked for, and taken by the ports
task hpair(input integer c, input integer op, input [31:0] wba, input integer wn, input [31:0] rba, input integer rn,
           input integer be);
	begin
		case (c)
			0: begin cl1.pr_wba = wba; cl1.pr_wn = wn; cl1.pr_rba = rba; cl1.pr_rn = rn; cl1.pr_be = be; cl1.pr_op = op; end
			1: begin cl2.pr_wba = wba; cl2.pr_wn = wn; cl2.pr_rba = rba; cl2.pr_rn = rn; cl2.pr_be = be; cl2.pr_op = op; end
			default: begin cl3.pr_wba = wba; cl3.pr_wn = wn; cl3.pr_rba = rba; cl3.pr_rn = rn; cl3.pr_be = be; cl3.pr_op = op; end
		endcase
		while (cl1.pr_op || cl2.pr_op || cl3.pr_op) @(posedge clk);
		n_pair = n_pair + 1; n_pask = n_pask + wn;
		if (cl1.pr_wok + cl2.pr_wok + cl3.pr_wok - n_pwok != wn)
			`ERR($sformatf("pair %0d: client %0d wrote %0d of its %0d words", n_pair, c, cl1.pr_wok + cl2.pr_wok + cl3.pr_wok - n_pwok, wn))
		n_pwok = cl1.pr_wok + cl2.pr_wok + cl3.pr_wok;
	end
endtask
// the slave profiles: 0 random knobs; 1 writes land only at their B, late, and reads are sampled at AR (a read
// that overtakes an overlapping write reads the old bytes); 2 reads are sampled at their beats, slowly, and
// writes land at once (a write that overtakes an overlapping read shows its bytes); 3, 4 exactly L = 1, 32 late
task hprof(input integer pf);
	begin
		lfix = 1'b0; fixed = 1'b0;
		knobs;
		case (pf)
			1: begin late_mode = 1; snap_mode = 1; lat_b = 120; p_b = 30; lat_r = 2; p_r = 90; p_ar = 90; end
			2: begin late_mode = 0; snap_mode = 0; lat_r = 120; p_r = 20; lat_b = 2; p_b = 90; p_aw = 90; p_w = 90; end
			3: begin lfix = 1'b1; fixed = 1'b1; fix_lat = 1; end
			4: begin lfix = 1'b1; fixed = 1'b1; fix_lat = 32; end
			default: begin late_mode = 2; snap_mode = 2; end
		endcase
	end
endtask
// one directed shape on port c (word size b): 0 the read starts on the write's last word, 1 it ends on the
// write's first, 2 it starts just after the write, 3 it ends just before, 4 the same words, 5 the write crosses
// 4 KiB and the read covers only its far side, 6 as 0 with one byte of the shared word written
task hshape(input integer c, input integer op, input integer sh);
	integer b, wn, rn, be;
	reg [31:0] a0, pb, kb;
	begin
		b = (c == 2) ? 16 : 8;
		wn = (srnd(3) == 0) ? 1 + srnd(2) : 1 + srnd(40);
		rn = (srnd(3) == 0) ? 1 + srnd(2) : 1 + srnd(40);
		pb = part_base(c, srnd(3));
		a0 = pb + 4096 + srnd(12) * 4096 + srnd(4096 / b) * b;
		be = 0;
		case (sh)
			0: kb = a0 + (wn - 1) * b;
			1: kb = a0 - (rn - 1) * b;
			2: kb = a0 + wn * b;
			3: kb = a0 - rn * b;
			4: begin kb = a0; rn = wn; end
			5: begin
				a0 = (a0 & ~32'hFFF) + 4096 - (1 + srnd(8)) * b;
				if (a0 + wn * b <= (a0 | 32'hFFF) + 1) wn = ((a0 | 32'hFFF) + 1 - a0) / b + 1 + srnd(8);
				kb = (a0 | 32'hFFF) + 1;
				if (kb + rn * b > a0 + wn * b + 64) rn = 1 + srnd(4);
			end
			default: begin kb = a0 + (wn - 1) * b; be = 1 << srnd(b); end
		endcase
		hpair(c, op, a0, wn, kb, rn, be);
	end
endtask

// arm B: with no command up, waitrequest may not hide a word from a client that looks at both
reg     strict = 1'b0;
integer n_strict = 0, n_strictw = 0;      // words that came, and those that came with a write's B still owed
always @(posedge c1)  if (strict && rv1 && !rd1 && !wr1) begin n_strict = n_strict + 1; if (dut.wr_out != 0) n_strictw = n_strictw + 1; if (wq1) `ERR("B: ram1: a read word came while waitrequest was high") end
always @(posedge c2)  if (strict && rv2 && !rd2 && !wr2) begin n_strict = n_strict + 1; if (dut.wr_out != 0) n_strictw = n_strictw + 1; if (wq2) `ERR("B: ram2: a read word came while waitrequest was high") end
always @(posedge clk) if (strict && rv3 && !rd3 && !wr3) begin n_strict = n_strict + 1; if (dut.wr_out != 0) n_strictw = n_strictw + 1; if (wq3) `ERR("B: vbuf: a read word came while waitrequest was high") end
task strict_all;
	integer i, c, b, rn, off;
	reg [31:0] ba;
	begin
		knobs_on = 1'b0;
		strict = 1'b1;
		for (i = 0; i < 1020; i = i + 1) begin           // the port and the lane walk apart: 3 and 4
			c = i % 3; b = (c == 2) ? 16 : 8; rn = 1 + i / 4;
			knobs;
			if (i & 16) begin p_w = 5; p_aw = 100; p_ar = 100; p_r = 100; p_b = 100; lat_r = 2; end
			ba = part_base(c, srnd(3)) + (1 + srnd(8)) * 4096 + srnd(128) * 32 + (i % 4) * 8 / b * b;
			off = srnd(rn) * b;
			if (i & 16) hpair(c, 1, ba + 8192, 1 + srnd(255), ba, rn, 0);
			else hpair(c, 1, ba + off, 1 + srnd(40), ba, rn, 0);
			wait_clients_idle;
		end
		strict = 1'b0;
		knobs_on = 1'b1;
	end
endtask

// arm G: a full-strobe write of 32 entries, then 8 short ones (at most 3 entries each) in the FIFO's used places
integer n_hole = 0;
task holes;
	integer c, b, nl, l, n, m;
	reg [31:0] pb;
	begin
		for (c = 0; c < 3; c = c + 1) begin
			b = (c == 2) ? 16 : 8; nl = 32 / b; pb = part_base(c, c); m = 0;
			for (l = 0; l < nl; l = l + 1)
				for (n = 1; n <= 2 * nl; n = n + 1) begin
					if (m % 8 == 0) hpair(c, 1, pb, 32 * nl, pb, 1, 0);
					hpair(c, 1, pb + 4096 + (m % 32) * 128 + l * b, n, pb + 4096 + (m % 32) * 128, 3 * nl, 1 << srnd(b));
					m = m + 1; n_hole = n_hole + 1;
				end
			wait_clients_idle;
			wait_quiet(100);
			final_compare("strobe holes");
		end
	end
endtask

// arm T, contended: vbuf in the scaler's pattern (one 16-word read outstanding, a 16-word write between reads);
// with ram1 1, single-word reads each waiting for its word (a core's ddram pattern)
task tput_c(input integer lat, input integer vm, input integer with1);
	integer t0, r0, w0, n0;
	real rd, wr, w1, l1, l3;
	begin
		fix_lat = lat;
		cl1.lat_max = 0; cl3.lat_max = 0;
		tm_mode[2] = vm; tm_len[2] = 16; tm_mode[0] = with1 ? 4 : 0; tm_len[0] = 1;
		pause = 1'b0;
		repeat (500) @(posedge clk);
		r0 = tm_words[2]; w0 = tm_wwords[2]; n0 = tm_words[0]; t0 = $time;
		cl1.lat_max = 0; cl3.lat_max = 0;
		repeat (8000) @(posedge clk);
		rd = (tm_words[2] - r0) * 16.0 * 1000.0 / ($time - t0);
		wr = (tm_wwords[2] - w0) * 16.0 * 1000.0 / ($time - t0);
		w1 = (tm_words[0] - n0) * 1000.0 / ($time - t0);
		l3 = cl3.lat_max * 1000.0 / clkp; l1 = cl1.lat_max * 1000.0 / clkp;
		pause = 1'b1;
		tm_mode[2] = 0; tm_mode[0] = 0;
		wait_clients_idle;
		wait_quiet(50);
		if (with1)
			$display("T: %0s, slave latency %0d clk: vbuf reads %0.1f MB/s + writes %0.1f MB/s, worst read %0.0f clk; ram1 %0.2f reads/us, worst %0.0f clk",
			         vm == 3 ? "scaler pattern (read, words, write)" : "scaler reads only (read, words)", lat, rd, wr, l3, w1, l1);
		else
			$display("T: %0s, slave latency %0d clk: vbuf reads %0.1f MB/s + writes %0.1f MB/s, worst read %0.0f clk (ram1 idle)",
			         vm == 3 ? "scaler pattern (read, words, write)" : "scaler reads only (read, words)", lat, rd, wr, l3);
	end
endtask

// arm S: the ddr_svc requester and checker, and the bench's reset requests
integer sv_on = 0, sv_n = 0, sv_words = 0, sv_zero = 0, rq_on = 0;
integer n_srq1w = 0;               // ram1 requests that fell inside the write burst they cut
integer n_srq1 = 0, n_srq1p = 0, n_srq2 = 0, n_srq2p = 0, sv_t1 = 0;
reg [63:0] sv_eq [$];
integer    sv_ch [$];
always @(posedge c2) if (real_cl) begin : svc_mon
	integer j, w, idx, k;
	reg [63:0] d;
	if (yrd2 && !wq2) begin
		w = (ybc2 == 8'd0) ? 1 : ybc2;
		for (j = 0; j < w; j = j + 1) begin
			idx = idx_core({ya2, 3'b000} + j * 8);
			if (srq2) d = 64'd0;
			else if (idx < 0) begin `ERR($sformatf("S: ddr_svc read an untracked address %h", {ya2, 3'b000})) d = 64'd0; end
			else for (k = 0; k < 8; k = k + 1) d[k * 8 +: 8] = refm[idx + k];
			sv_eq.push_back(d); k = svc.ch; sv_ch.push_back(k);
		end
	end
	if (s_rdy0 || s_rdy1) begin
		if (sv_eq.size() == 0) `ERR("S: ddr_svc ready with no word owed")
		else begin
			d = sv_eq.pop_front(); j = sv_ch.pop_front();
			if ((s_rdy1 ? 1 : 0) != j) `ERR("S: ddr_svc ready on the wrong channel")
			if ((s_rdy1 ? s_data1 : s_data0) !== d) `ERR($sformatf("S: ddr_svc word %h, expected %h", s_rdy1 ? s_data1 : s_data0, d))
			sv_words = sv_words + 1;
			if (d == 0) sv_zero = sv_zero + 1;
		end
	end
	if (svc.state == 0) sv_t1 = $time;
	else if ($time - sv_t1 > WD_NS) wd_fail("S: ddr_svc HUNG (state 1, no reset input)");
end
initial begin : svc_req
	integer c, n;
	forever begin
		@(posedge c2);
		if (sv_on && svc.state == 0 && s_req0 == svc.ack[0] && s_req1 == svc.ack[1] && srnd(4) == 0) begin
			c = srnd(2);
			n = 1 + srnd(16);
			if (c) begin s_addr1 <= (part_base(1, srnd(3)) + srnd(PS / 8 - 16) * 8) >> 3; s_burst1 <= n; end
			else begin s_addr0 <= (part_base(1, srnd(3)) + srnd(PS / 8 - 16) * 8) >> 3; s_burst0 <= n; end
			@(posedge c2);
			if (c) s_req1 <= ~s_req1; else s_req0 <= ~s_req0;
			sv_n = sv_n + 1;
			repeat (2) @(posedge c2);
		end
	end
end
// reset requests: random pulses, and pulses aimed at a pending read
initial begin : rq1_drv
	integer h;
	forever begin
		@(posedge c1);
		if (rq_on) begin
			h = srnd(3);
			if (h == 0) begin
				h = 0;
				while (dd1.state != 3 && h < 5000) begin @(posedge c1); h = h + 1; end
				repeat (srnd(4)) @(posedge c1);
				h = 0;
			end
			else if (h == 1) begin                     // a short request inside a long write burst
				h = 0;
				while (!(dd1.state == 1 && dd1.burstcount > 12 && dd1.wi > 0) && h < 5000) begin @(posedge c1); h = h + 1; end
				h = 1;
			end
			else repeat (srnd(300)) @(posedge c1);
			if (dd1.state == 3) n_srq1p = n_srq1p + 1;
			n_srq1 = n_srq1 + 1;
			srq1 <= 1'b1;
			repeat (1 + srnd((h == 1 || srnd(2)) ? 4 : 60)) @(posedge c1);
			srq1 <= 1'b0;
			if (dd1.state == 1) n_srq1w = n_srq1w + 1;
			repeat (50 + srnd(400)) @(posedge c1);
		end
	end
end
initial begin : rq2_drv
	integer h;
	forever begin
		@(posedge c2);
		if (rq_on) begin
			if (srnd(2)) begin
				h = 0;
				while (svc.state != 1 && h < 5000) begin @(posedge c2); h = h + 1; end
				repeat (srnd(4)) @(posedge c2);
			end
			else repeat (srnd(300)) @(posedge c2);
			if (svc.state == 1) n_srq2p = n_srq2p + 1;
			n_srq2 = n_srq2 + 1;
			srq2 <= 1'b1;
			repeat (1 + srnd(srnd(2) ? 4 : 60)) @(posedge c2);
			srq2 <= 1'b0;
			repeat (50 + srnd(400)) @(posedge c2);
		end
	end
end

// arms Y and Z (built with DDR_TB_XSTART): one side of the cross-clock ports has no clock edge from the start until
// well after the other side has left reset. Every reset is asserted by an edge at the start, as the top's
// de25_rst_sync cells preset theirs, and released on its own clock. Z: ram2's clock silent while clk and ram1 run;
// ram2's handshake code reads 00 (its asynchronous reset), the clk side's handshake has no X, the port stays closed
// (port_open, waitrequest) while ram1 and vbuf are clean. Y: clk silent while ram1 and ram2 start; each c side's
// handshake has no X and stays closed. Then the silent clock starts, its reset ends, and the whole module must have
// no X register and both ports open, before the D traffic runs on that same reset.
task late_side(input integer clk_late);
	begin
		if (clk_late) clk_stop = 1'b1; else c2_stop = 1'b1;
		rst = 1'b0; rst1 = 1'b0; rst2 = 1'b0;
		#0.001;
		rst = 1'b1; rst1 = 1'b1; rst2 = 1'b1;
		#(8 * PMX + 8 * clkp / 1000.0);
		if (clk_late) begin
			fork
				begin @(posedge c1); rst1 <= 1'b0; end
				begin @(posedge c2); rst2 <= 1'b0; end
			join
			#(300 * PMX);
			if ((^{dut.p_ram1.g_hs.ddrh_c_lwx, dut.p_ram1.g_hs.hk_d, dut.p_ram1.g_hs.cp, dut.p_ram1.g_hs.cdl,
			       dut.p_ram2.g_hs.ddrh_c_lwx, dut.p_ram2.g_hs.hk_d, dut.p_ram2.g_hs.cp, dut.p_ram2.g_hs.cdl}) === 1'bx)
				`ERR("Y: a client side's handshake is X with clk silent")
			if (dut.p_ram1.g_hs.ddrh_k_lwx !== 2'b00 || dut.p_ram2.g_hs.ddrh_k_lwx !== 2'b00)
				`ERR("Y: the clk side's code is not 00 under its reset with clk silent")
			if (dut.p_ram1.c_open !== 1'b0 || dut.p_ram2.c_open !== 1'b0 || wq1 !== 1'b1 || wq2 !== 1'b1)
				`ERR("Y: a client port opened, or let a client through, with clk silent")
			clk_stop = 1'b0;
			repeat (8) @(posedge clk);
			@(posedge clk) rst <= 1'b0;
		end
		else begin
			fork
				begin @(posedge clk); rst <= 1'b0; end
				begin @(posedge c1); rst1 <= 1'b0; end
			join
			repeat (300 * WSC) @(posedge clk);
			if ((^{dut.p_ram2.g_hs.ddrh_k_lwx, dut.p_ram2.g_hs.hc_d, dut.p_ram2.g_hs.kp, dut.p_ram2.g_hs.kdl}) === 1'bx)
				`ERR("Z: the clk side's ram2 handshake is X with ram2's clock silent")
			if (dut.p_ram2.g_hs.ddrh_c_lwx !== 2'b00) `ERR("Z: ram2's code is not 00 under its reset with its clock silent")
			if (dut.p_ram2.k_open !== 1'b0 || popen[1] !== 1'b0 || wq2 !== 1'b1)
				`ERR("Z: ram2's port opened, or let its client through, with its clock silent")
`ifdef DDR_TB_XSTART
			if (dut.p_ram1.tb_x !== 1'b0 || dut.p_vbuf.tb_x !== 1'b0) `ERR("Z: ram1 or vbuf X with ram2's clock silent")
`endif
			if (popen[0] !== 1'b1) `ERR("Z: ram1 not open with ram2's clock silent")
			c2_stop = 1'b0;
			repeat (8) @(posedge c2);
			@(posedge c2) rst2 <= 1'b0;
		end
		repeat (300 * WSC) @(posedge clk);
`ifdef DDR_TB_XSTART
		if (dut.tb_x !== 1'b0) `ERR($sformatf("%s: a register is X once the silent clock started", clk_late ? "Y" : "Z"))
`endif
		if (popen !== 2'b11) `ERR($sformatf("%s: port_open %b once every side left reset", clk_late ? "Y" : "Z", popen))
		if (clk_late) $display("Y: clk silent from the start: closed with no X on the running side, open once it started");
		else $display("Z: ram2's clock silent from the start: closed with no X on the running side, open once it started");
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
	for (k = 0; k < 3; k = k + 1) begin tm_mode[k] = 0; tm_len[k] = 16; tm_words[k] = 0; tm_wwords[k] = 0; rst_ok[k] = 1; end
	if (arm == "Q") begin never1 = 1'b1; c1_stop = 1'b1; end
	if (seed > 1) begin P1 = 15.0 + srnd(2500) / 100.0; P2 = 30.0 + srnd(3000) / 100.0; end
	// +p1ps/+p2ps: the client clock periods, ps (the slow- and fast-client runs)
	if ($value$plusargs("p1ps=%d", k)) P1 = k / 1000.0;
	if ($value$plusargs("p2ps=%d", k)) P2 = k / 1000.0;
	// waits counted in clk scale with the slowest client against clk; the watchdog with the slowest client
	if (P1 > PMX) PMX = P1;
	if (P2 > PMX) PMX = P2;
	WSC = 1 + $rtoi(((P1 > P2) ? P1 : P2) * 1000.0 / clkp / 4.0);
	WD_NS = 2_000_000 * (1 + $rtoi(((P1 > P2) ? P1 : P2) / 50.0));
	$display("clocks: clk %0d ps, ram1 %0.3f ns, ram2 %0.3f ns; wait scale %0d, watchdog %0d ns", clkp, P1, P2, WSC, WD_NS);
	pause = 1'b1;
	if (arm == "Y" || arm == "Z") late_side(arm == "Y");   // its own resets: the ports open late, then as D
	else hold_resets;
	t_rst_rel = $time;
	repeat (300 * WSC) @(posedge clk);   // the ports' handshakes publish their pointers and open
`ifdef DDR_TB_XSTART
	if (dut.tb_x !== 1'b0) `ERR("a register is still X after reset")
	else $display("X: no register X after reset");
`endif
	repeat (4) @(posedge clk);
	if (!idle) `ERR("idle not up after reset with run low")
	go = 1'b1;

	if (arm == "D" || arm == "X" || arm == "Y" || arm == "Z" || arm == "E" || arm == "EW" || arm == "ER") begin
		poison = (arm == "E") ? 3 : (arm == "EW") ? 1 : (arm == "ER") ? 2 : 0;
		clkstops = 1'b1;
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		traffic(nb_target);
		clkstops = 1'b0;
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
		if (poison && !rerr) `ERR($sformatf("rerr not raised by SLVERR on %0s", poison == 1 ? "writes only" : poison == 2 ? "reads only" : "both"))
		if (!poison && rerr) `ERR("rerr raised with every response OKAY")
	end
	else if (arm == "J") begin
		// each injection from a fresh reset, rerr 0 before it and 1 after
		for (k = 1; k <= 5; k = k + 1) begin
			chk_off = 1'b1; pause = 1'b1;
			hold_resets;
			slave_clear; chk_off = 1'b0;
			repeat (20) @(posedge clk);
			cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
			resync;
			if (rerr) `ERR($sformatf("J%0d: rerr 1 after reset", k))
			@(posedge clk) run <= 1'b1;
			traffic(nb_target / 10 + 2);
			wait_quiet(100);
			if (rerr) `ERR($sformatf("J%0d: rerr 1 with every response OKAY", k))
			inj = k; inj_rerr0 = 1'b0;
			if (k == 1 || k == 2) begin repeat (50) @(posedge clk); end
			else begin
				tmask = 4; cl3.force_op = (k == 5) ? 1 : 2;   // a vbuf burst of 128 words: AW or a 64-beat AR
				traffic(1);
				tmask = 7;
			end
			wait_quiet(100);
			if (inj != 0) `ERR($sformatf("J%0d: the injection never went out", k))
			else if (!inj_rerr0) `ERR($sformatf("J%0d: rerr was already 1 at the injection", k))
			else if (!rerr) `ERR($sformatf("J%0d: rerr not raised by %0s", k, k == 1 ? "a stray B" : k == 2 ? "a stray R" :
			                    k == 3 ? "an early RLAST" : k == 4 ? "RID 1" : "BID 1"))
			else $display("J%0d: rerr 0 -> 1 on %0s", k, k == 1 ? "a stray B" : k == 2 ? "a stray R" : k == 3 ? "an early RLAST" :
			              k == 4 ? "RID 1" : "BID 1");
			final_compare("after injection");
			@(posedge clk) run <= 1'b0;
			repeat (50) @(posedge clk);
		end
		chk_off = 1'b1;
		hold_resets;
		slave_clear; chk_off = 1'b0;
		repeat (20) @(posedge clk);
		cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
		resync;
		@(posedge clk) run <= 1'b1;
		traffic(nb_target / 10 + 2);
		wait_quiet(100);
		final_compare("final");
		if (rerr) `ERR("J: rerr 1 after the last reset with every response OKAY")
		check_idle_falls;
	end
	else if (arm == "L") begin
		// a fixed-latency slave, every ready and response exactly L late: run storms against the closed form
		lfix = 1'b1; fixed = 1'b1; knobs_on = 1'b0;
		if (!$value$plusargs("lat=%d", fix_lat)) fix_lat = 8;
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
		check_idle_falls;
		$display("L: L %0d (observed %0d): %0d storms, %0d run-fall-to-idle, max %0d clk, bound %0d; %0d idle checks at the 2-edge limit",
		         fix_lat, l_obs, k, n_idle_meas, max_idle_lat, idle_bound(fix_lat), n_idle2);
		if (max_idle_lat > idle_bound(fix_lat)) `ERR("L: the closed-form bound broken")
	end
	else if (arm == "K") begin
		// a client clock stopped through a reset (warm reboot mid-traffic) and started later
		@(posedge clk) run <= 1'b1;
		for (k = 0; k < 8; k = k + 1) kstop(k & 1, k);
		$display("K: %0d resets with a client clock stopped (%0d of them mid write burst); the port stayed closed, the others served",
		         k, n_kmid);
		tmask = 7;
		traffic(nb_target / 8);
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
	end
	else if (arm == "H") begin
		// the read-after-write and write-after-read order, directed, then random traffic biased toward reuse
		knobs_on = 1'b0;
		@(posedge clk) run <= 1'b1;
		for (k = 0; k < 5; k = k + 1) begin
			hprof(k);
			for (i = 0; i < 3; i = i + 1)
				for (nx = 0; nx < 7; nx = nx + 1) begin
					hshape(i, 1, nx); hshape(i, 1, nx);
					if (nx == 0 || nx == 1 || nx == 4) hshape(i, 2, nx);
				end
			wait_clients_idle;
			wait_quiet(100);
			final_compare("directed pairs");
		end
		n_hzp = n_hz;
		lfix = 1'b0; fixed = 1'b0; knobs_on = 1'b1; reuse10 = 7;
		traffic(nb_target / 2);
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
		$display("H: %0d directed pairs over 5 slave profiles (RAW at, across and next to the write's ends, WAR), then reuse 70%%", n_pair);
		$display("H: the pairs wrote %0d words of %0d; %0d clocks of them with a read's split that overlaps a write in flight", n_pwok, n_pask, n_hzp);
		if (n_hzp == 0) `ERR("H: no directed read ever met the hazard")
		$display("H: %0d clocks with a read's split that overlaps a write in flight", n_hz);
		if (n_hz == 0) `ERR("H: no read ever met the hazard")
	end
	else if (arm == "B") begin
		@(posedge clk) run <= 1'b1;
		strict_all;
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
		$display("B: %0d read words to a client that looks at waitrequest, %0d with a write in flight; %0d words written", n_strict, n_strictw, n_pwok);
		if (n_strict < 100000) `ERR("B: too few words")
		if (n_strictw == 0) `ERR("B: no word came with a write in flight")
	end
	else if (arm == "G") begin
		@(posedge clk) run <= 1'b1;
		repeat (4) holes;
		check_idle_falls;
		$display("G: %0d short writes over used FIFO entries, %0d words written", n_hole, n_pwok);
	end
	else if (arm == "O") begin
		@(posedge clk) run <= 1'b1;
		for (k = 0; k < 9; k = k + 1) oside(k % 3, k >= 3 && k % 3 != 2);
		$display("O: %0d lone resets of one side of an open port (%0d with a transaction in flight, %0d of 4 code-late on a drained port with a non-zero f_cmd read pointer): closed until the other side's reset",
		         k, n_omid, n_odly);
		if (n_odly == 0) `ERR("O: no code-late case on a drained port with a non-zero f_cmd read pointer")
		tmask = 7;
		traffic(nb_target / 8);
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
	end
	else if (arm == "Q") begin
		// ram1's clock never runs (the Template's DDRAM_CLK = 0): its port never opens
		never1 = 1'b1; tmask = 6; cl1.en = 0;
		for (k = 0; k < 4; k = k + 1) begin
			// the never-clocked side holds whatever it powered up with: try the handshake's codes and pointers
			dut.p_ram1.g_hs.ddrh_c_lwx = k; dut.p_ram1.f_cmd.wp = 3 + k; dut.p_ram1.f_cmd.g_x.ddrf_w_lwgray = 2 + k;
			dut.p_ram1.f_wr.wp = 7 * k + 1; dut.p_ram1.f_wr.g_x.ddrf_w_lwgray = 5 * k + 3; dut.p_ram1.f_rd.rp = k;
			dut.p_ram1.f_rd.g_x.ddrf_r_lwgray = 9 * k + 1;
			if (k > 0) begin
				chk_off = 1'b1; hold_resets; slave_clear; chk_off = 1'b0; resync;
				cl1.oob_n = 0; cl2.oob_n = 0; cl3.oob_n = 0;
			end
			@(posedge clk) run <= 1'b1;
			traffic(nb_target / 4);
			wait_quiet(300);
			final_compare("ram1 never clocked");
			check_idle_falls;
			if (dut.p_ram1.k_open || dut.p_ram1.ld) `ERR($sformatf("Q%0d: ram1's port opened with its clock never running", k))
			if (popen !== 2'b10) `ERR($sformatf("Q%0d: port_open %b, ram1 never clocked", k, popen))
		end
		$display("Q: ram1 never clocked (its c-side handshake 00..11 and pointers deposited); ram2 %0d vbuf %0d bursts; idle rose each time",
		         cl2.nbursts, cl3.nbursts);
	end
	else if (arm == "S") begin
		// the real clients: ddr_svc on ram2, a ddram-pattern client on ram1, neither with a reset; reset requests land
		// on their pending reads and anywhere else
		real_cl = 1'b1; cl1.en = 0; cl2.en = 0; tmask = 4;
		@(posedge clk) run <= 1'b1;
		repeat (5) @(posedge clk);
		dd1.on = 1; sv_on = 1; rq_on = 1;
		cl3.target = 1 << 30; pause = 1'b0;
		while (dd1.n_req < nb_target || sv_n < nb_target) @(posedge clk);
		dd1.on = 0; sv_on = 0; rq_on = 0;
		pause = 1'b1;
		nx = 0;
		while (dd1.state != 0 || svc.state != 0 || sv_eq.size() != 0 || srq1 || srq2) begin
			@(posedge clk); nx = nx + 1; if (nx > 200000 * WSC) wd_fail("S: the real clients did not finish");
		end
		wait_clients_idle;
		wait_quiet(300);
		final_compare("final");
		check_idle_falls;
		$display("S: ddram %0d requests (%0d reads, %0d writes; %0d read words zero, %0d write beats empty, %0d dropped); %0d requests fell inside the burst they cut",
		         dd1.n_req, dd1.n_r, dd1.n_w, dd1.n_zero, dd1.n_wempty, dd1.n_wdrop, n_srq1w);
		if (n_srq1w == 0) `ERR("S: no reset request fell inside a write burst")
		$display("S: ddr_svc %0d requests, %0d words (%0d zero); reset requests ram1 %0d (%0d on a pending read), ram2 %0d (%0d on a pending read)",
		         sv_n, sv_words, sv_zero, n_srq1, n_srq1p, n_srq2, n_srq2p);
		if (n_srq1p == 0 || n_srq2p == 0) `ERR("S: no reset request landed on a pending read")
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
			fchk_off = 1'b1;
			deposit(k); deposit_sync(k);
			repeat (40) @(posedge clk);
			hold_resets;
			fchk_off = 1'b0;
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
		// a corrupted splitter: open with no beats left (never issued, never a 256-beat burst)
		for (k = 0; k < 4; k = k + 1) begin
			nx = n_aw + n_ar;
			@(negedge clk);      // between edges, so the next edge sees the deposited state whole
			if (k < 2) begin
				dut.p_vbuf.sp_open = 1; dut.p_vbuf.sp_w = k; dut.p_vbuf.sp_ok = 1; dut.p_vbuf.hd_left = 0;
				dut.p_vbuf.hd_a = (HI - 64) >> 5; dut.p_vbuf.hd_first = 1;
			end
			else begin
				dut.p_ram1.sp_open = 1; dut.p_ram1.sp_w = k & 1; dut.p_ram1.sp_ok = 1; dut.p_ram1.hd_left = 0;
				dut.p_ram1.hd_a = (HI - 32) >> 5; dut.p_ram1.hd_first = 1;
			end
			repeat (50) @(posedge clk);
			if (n_aw + n_ar != nx) `ERR($sformatf("Z%0d: an AXI burst from a splitter with no beats left", k))
			if (dut.p_vbuf.sp_open || dut.p_ram1.sp_open) `ERR($sformatf("Z%0d: the splitter stayed open with no beats", k))
		end
		$display("A: a splitter deposited open with 0 beats left (vbuf, ram1; read, write): no burst, closed");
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
		for (i = 0; i < 2; i = i + 1) begin
			lat = (i == 0) ? 32 : 64;
			tput_c(lat, 4, 0);
			tput_c(lat, 3, 0);
			tput_c(lat, 3, 1);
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
	$display("stats: reset requests with words owed %0d, reads taken during a request %0d; idle checks at the 2-edge limit %0d",
	         cl1.n_owed + cl2.n_owed + cl3.n_owed, cl1.n_rzero + cl2.n_rzero + cl3.n_rzero, n_idle2);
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
integer nbursts = 0, target = 0, oob_n = 0, n_rst = 0, n_rst_mid = 0, n_zero = 0, n_val = 0, n_rzero = 0, n_owed = 0;
integer en = 1, force_op = 0, last_n = 0, dir_op = 0, dir_n = 1, dir_oob = 0;
integer pr_op = 0, pr_wn = 1, pr_rn = 1, pr_be = 0;   // arm H: 1 a write then a read, 2 a read then a write
integer pr_wok = 0;              // write beats of the directed pairs the port has taken
reg [31:0] pr_wba = 0, pr_rba = 0;
reg [31:0] dir_ba = 0;
reg [31:0] last_ba = 0, last_pb = 0;
reg     busy = 1'b0, in_wb = 1'b0;
integer t_op = 0;                 // the current operation's start, ns
reg     op_hrst = 1'b0;           // the configuration reset came during the current operation: it is abandoned
always @(posedge clk) if (hrst) op_hrst = 1'b1;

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
	// arm O: after the clk side's lone reset the words still delivered must be the owed ones, in order (the
	// rest of what was owed is lost and flushed at the client's own reset)
	if (readdatavalid === 1'b1 && !hrst && (!ddr_axi4_tb.chk_off || (CID < 2 && ddr_axi4_tb.kx[CID % 2])) &&
	    (CID == 2 || !ddr_axi4_tb.real_cl)) begin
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
	if (hrst) begin eq_d = {}; eq_k = {}; eq_i = {}; eq_t = {}; end
	// a read taken during the reset request (do_reset drives garbage): its words are zeros
	if (rst && read && !write && !waitrequest && !hrst) begin
		k = (burstcount == 8'd0) ? 1 : burstcount;
		for (j = 0; j < k; j = j + 1) begin
			d = 0; eq_d.push_back(d); t = 0; eq_k.push_back(t); t = -1; eq_i.push_back(t); t = $time; eq_t.push_back(t);
		end
		n_rzero = n_rzero + 1;
	end
end

// hold measure: waitrequest high with run low after idle, nothing owed to this client
integer hold = 0, since_rst = 0;   // client cycles since its own reset request: its completion is not a hold
always @(posedge clk) begin
	since_rst = rst ? 0 : since_rst + 1;
	if ((read || write) && waitrequest && !rst && !hrst && ddr_axi4_tb.idle_seen && eq_d.size() == 0 && since_rst > 300 &&
	    ddr_axi4_tb.port_clean(CID) && ddr_axi4_tb.port_open(CID) &&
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

// The reset request, with garbage on the bus: whatever the port takes meanwhile is dropped or read as zeros.
// The client resets with it, so it holds the request until the port has completed any open burst (the
// contract's rule for such a client); the words it was owed still arrive and are checked.
task do_reset(input integer mid);
	integer n;
	begin
		n = 1 + rnd(8);
		if (eq_d.size() > 0) n_owed = n_owed + 1;
		rst <= 1'b1;
		write <= rnd(2); read <= rnd(2); address <= {AWID{1'b1}} - rnd(1000); burstcount <= rnd(256);
		repeat (n) @(posedge clk);
		write <= 1'b0; read <= 1'b0;
		@(posedge clk);
		while (!ddr_axi4_tb.port_clean(CID) && !hrst) @(posedge clk);
		rst <= 1'b0;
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
		else if (last_n > 0 && rnd(10) < ddr_axi4_tb.reuse10) begin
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
		for (i = 0; i < n && !aborted && !op_hrst; i = i + 1) begin   // op_hrst: a reset inside a gap
			if (i > 0 && rnd(100) < 4) begin
				write <= 1'b0;
				repeat (1 + rnd(4)) @(posedge clk);
				// read here, not only by the op_hrst block: a reset whose one edge ends the gap races that block
				if (hrst) op_hrst = 1'b1;
			end
			if (op_hrst) aborted = 1'b1;
			else if (i > 0 && rnd(1000) < 4 && ddr_axi4_tb.rst_ok[CID] && ddr_axi4_tb.tm_mode[CID] == 0 && force_op == 0 && dir_op == 0 &&
			    pr_op == 0) begin
				do_reset(1);
				aborted = 1'b1;
			end
			else begin
				d = rdata_nz(0);
				be = (rnd(10) < 6) ? {B{1'b1}} : rnd(1 << B);
				if (pr_op != 0) be = (i == n - 1 && pr_be != 0) ? pr_be : {B{1'b1}};
				if (i == 0 || rnd(10) < 7) begin address <= ba[31:LB0]; burstcount <= n; end
				else begin address <= rnd(1 << 20); burstcount <= rnd(256); end   // ignored after the first beat
				writedata <= d; byteenable <= be; write <= 1'b1;
				@(posedge clk);
				while (waitrequest && !hrst) @(posedge clk);
				if (!hrst && pr_op != 0) pr_wok = pr_wok + 1;
				if (hrst) aborted = 1'b1;
				else if (!oob) for (j = 0; j < B; j = j + 1) if (be[j]) begin
					idx = ddr_axi4_tb.idx_core(ba + i * B + j);
					if (idx < 0) `ERR($sformatf("client %0d: bench wrote an untracked byte", CID))
					else if (!ddr_axi4_tb.poisoned_w(ba + i * B + j)) ddr_axi4_tb.ref_write(idx, d[j * 8 +: 8]);
				end
				if (ddr_axi4_tb.tm_mode[CID] != 0 && !aborted) ddr_axi4_tb.tm_wwords[CID] = ddr_axi4_tb.tm_wwords[CID] + 1;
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
				d[j * 8 +: 8] = (oob || idx < 0 || ddr_axi4_tb.poisoned_r(ba + i * B)) ? 8'd0 : ddr_axi4_tb.refm[idx + j];
			eq_d.push_back(d);
			kk = (oob || ddr_axi4_tb.poisoned_r(ba + i * B)) ? 0 : ddr_axi4_tb.mode;
			eq_k.push_back(kk);
			eq_i.push_back(idx);
			tt = $time;
			eq_t.push_back(tt);
		end
		read <= 1'b0;
	end
endtask

// throughput patterns, sequential in partition 2: 1 reads back to back, 2 writes back to back, 3 the scaler's
// (a read, its words back, a write), 4 a core's (a read, its words back)
reg [31:0] t_addr = 0;
integer lat_max = 0, t_acc = 0;
task tput_op;
	integer n, m;
	begin
		n = ddr_axi4_tb.tm_len[CID];
		m = ddr_axi4_tb.tm_mode[CID];
		if (t_addr == 0 || t_addr + 2 * n * B > ddr_axi4_tb.part_base(CID, 2) + PS) t_addr = ddr_axi4_tb.part_base(CID, 2);
		if (m == 2) do_write(t_addr, n, 0);
		else begin
			do_read(t_addr, n, 0);
			t_acc = $time;
			if (m >= 3) begin
				while (eq_d.size() > 0 && !hrst) @(posedge clk);
				if ($time - t_acc > lat_max) lat_max = $time - t_acc;
			end
			if (m == 3) begin t_addr = t_addr + n * B; do_write(t_addr, n, 0); end
		end
		t_addr = t_addr + n * B;
	end
endtask

always @(posedge clk) if (readdatavalid === 1'b1 && ddr_axi4_tb.tm_mode[CID] != 0 && ddr_axi4_tb.tm_mode[CID] != 2)
	ddr_axi4_tb.tm_words[CID] = ddr_axi4_tb.tm_words[CID] + 1;

initial begin : main
	reg [31:0] ba;
	integer n, oob, op, g;
	s = ddr_axi4_tb.seed * 104729 + CID * 7717 + 1;
	wait (ddr_axi4_tb.go);
	while (!ddr_axi4_tb.stop_all) begin
		if (pr_op != 0 && !hrst) begin
			busy = 1'b1; t_op = $time; op_hrst = 1'b0;
			if (pr_op == 1) begin do_write(pr_wba, pr_wn, 0); do_read(pr_rba, pr_rn, 0); end
			else begin do_read(pr_rba, pr_rn, 0); do_write(pr_wba, pr_wn, 0); end
			nbursts = nbursts + 2;
			pr_op = 0;
			busy = 1'b0;
		end
		else if (hrst || !(force_op != 0 || dir_op != 0 || (en && (ddr_axi4_tb.tm_mode[CID] != 0 || (!ddr_axi4_tb.pause && nbursts < target))))) begin
			busy = 1'b0; read <= 1'b0; write <= 1'b0;
			@(posedge clk);
		end
		else if (ddr_axi4_tb.tm_mode[CID] != 0) begin
			busy = 1'b1; t_op = $time; op_hrst = 1'b0;
			tput_op;
			nbursts = nbursts + 1;
			busy = 1'b0;
		end
		else begin
			busy = 1'b1; t_op = $time; op_hrst = 1'b0;
			g = rnd(10);
			if (g < 5) begin read <= 1'b0; write <= 1'b0; repeat (rnd(g < 2 ? 4 : 40)) @(posedge clk); end
			if (force_op == 0 && dir_op == 0 && rnd(1000) < 3 && ddr_axi4_tb.rst_ok[CID]) do_reset(0);
			pick(ba, n, oob);
			op = force_op ? force_op : 1 + rnd(2);
			if (force_op) begin ba = ddr_axi4_tb.part_base(CID, 0); oob = 0; n = 128; force_op = 0; end
			if (dir_op) begin op = dir_op; ba = dir_ba; n = dir_n; oob = dir_oob; end
			if (oob && !op_hrst) oob_n = oob_n + 1;
			if (op_hrst) ;
			else if (op == 1) do_write(ba, n, oob); else do_read(ba, n, oob);
			nbursts = nbursts + 1;
			if (dir_op) dir_op = 0;
			else if (rnd(1000) < 2 && eq_d.size() > 0 && ddr_axi4_tb.rst_ok[CID]) do_reset(0);   // with reads owed
			busy = 1'b0;
		end
	end
end

endmodule

// The cores' ddram.sv pattern, written for this bench: one FSM with no reset, every step under !waitrequest, and
// readdatavalid sampled only then. Write bursts of 1..4 words (beats back to back), read bursts of 1..8 words
// each waiting for its words, in ram1's partitions. It sees the reset request only to know its answers: a read
// taken during it reads zeros; a write burst meeting it at any edge from its first beat on has its later beats
// made empty by the port (the whole burst, if its first beat met it).
module ddram_client
(
	input wire         clk,
	input wire         rq,
	input wire         waitrequest,
	input wire  [63:0] readdata,
	input wire         readdatavalid,
	output reg  [28:0] address = 0,
	output reg   [7:0] burstcount = 1,
	output reg         read = 1'b0,
	output reg         write = 1'b0,
	output reg  [63:0] writedata = 0,
	output reg   [7:0] byteenable = 0
);

integer s = 1, on = 0, n_req = 0, n_w = 0, n_r = 0, n_zero = 0, n_wdrop = 0, n_wempty = 0;
integer state = 0, left = 0, wi = 0, t_op = 0;
reg [31:0] ba = 0;
reg        wopen = 1'b0, cut = 1'b0;
reg [63:0] eq [$];

function integer rnd(input integer n);
	begin
		s = s ^ (s << 13); s = s ^ (s >>> 17); s = s ^ (s << 5);
		rnd = (s & 32'h7FFF_FFFF) % n;
	end
endfunction

initial s = ddr_axi4_tb.seed * 3571 + 99;

always @(posedge clk) begin : fsm
	integer j, i, idx;
	reg [63:0] d;
	if (wopen && rq) cut = 1'b1;
	if (!waitrequest) begin
		if (write) begin                                  // a beat taken at this edge
			if (wi == 0) begin cut = rq; if (rq) n_wdrop = n_wdrop + 1; end
			if (cut) n_wempty = n_wempty + 1;
			else for (j = 0; j < 8; j = j + 1) if (byteenable[j]) begin
				idx = ddr_axi4_tb.idx_core(ba + wi * 8 + j);
				ddr_axi4_tb.ref_write(idx, writedata[j * 8 +: 8]);
			end
			wi = wi + 1;
			wopen = wi < burstcount;
		end
		if (read) begin                                   // a read taken at this edge
			for (i = 0; i < burstcount; i = i + 1) begin
				idx = ddr_axi4_tb.idx_core(ba + i * 8);
				for (j = 0; j < 8; j = j + 1) d[j * 8 +: 8] = rq ? 8'd0 : ddr_axi4_tb.refm[idx + j];
				eq.push_back(d);
			end
		end
		if (state == 3 && readdatavalid) begin
			d = eq.pop_front();
			if (readdata !== d) `ERR($sformatf("ddram: read %h, expected %h", readdata, d))
			if (d == 0) n_zero = n_zero + 1;
			left = left - 1;
			if (left == 0) state = 0;
		end
		read  <= 1'b0;
		write <= 1'b0;
		case (state)
			0: if (on && rnd(3) == 0) begin
				ba = ddr_axi4_tb.part_base(0, rnd(3)) + rnd(32'h1_0000 / 8 - 64) * 8;
				address <= ba[31:3];
				t_op = $time;
				n_req = n_req + 1;
				if (rnd(2)) begin
					j = rnd(2) ? 64 : 4;                          // long bursts outlast a short request
					burstcount <= 1 + rnd(j); wi = 0; d = {ddr_axi4_tb.nz(rnd(256)), 56'h0} | rnd(32'h7FFF_FFFF) | 64'h0101_0101_0101_0101;
					writedata <= d; byteenable <= (rnd(4) == 0) ? rnd(256) : 8'hFF; write <= 1'b1; state = 1; n_w = n_w + 1;
				end
				else begin
					left = 1 + rnd(8); burstcount <= left; read <= 1'b1; state = 2; n_r = n_r + 1;
				end
			end
			1: if (write && wi >= burstcount) state = 0;    // the last beat was taken at this edge
			   else begin
				d = rnd(32'h7FFF_FFFF) | 64'h0101_0101_0101_0101;
				writedata <= {d[31:0], d[31:0] ^ 32'h5A5A_A5A5} | 64'h0101_0101_0101_0101; write <= 1'b1;
			   end
			2: state = 3;                                   // the read was taken at this edge
			default: ;
		endcase
	end
end

always @(posedge clk) if (state != 0 && $time - t_op > ddr_axi4_tb.WD_NS) ddr_axi4_tb.wd_fail("ddram client HUNG");

endmodule

// Counts a FIFO's entries written and taken; the reader's reset discards what is left unread.
module ddr_fifo_chk #(parameter NM = "")
(
	input wire w_clk, w_ev, r_clk, r_rst, r_ev
);
integer np = 0, nq = 0;
always @(posedge w_clk) if (w_ev) np = np + 1;
always @(posedge r_clk)
	if (r_rst) nq = np;
	else if (r_ev) begin
		if (nq >= np && !ddr_axi4_tb.fchk_off) `ERR($sformatf("%0s: an entry taken that was never written (%0d written, %0d taken)", NM, np, nq))
		nq = nq + 1;
	end
endmodule

`default_nettype wire
