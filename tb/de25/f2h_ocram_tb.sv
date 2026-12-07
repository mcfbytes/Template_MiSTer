// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  f2h_ocram_tb.sv -- sys/ocram_axi.sv (MISTER_DE25) through sys/de25/de25_f2h_ocram.sv onto an ACE5-Lite OCRAM
//  model (tb/de25/f2h_ocram.sh)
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

// The engine's command port is driven directly (no master): word stores and loads at random offsets, then directed
// ones (every lane of one line, the first and last words of the 64 KiB reach). The slave models the Agilex 5 OCRAM
// as 512 KiB of 256-bit lines (random contents, BL31's 16 bytes at 0x7EFF0 among them) behind a 256-bit ACE5-Lite
// port with random AWREADY, WREADY and ARREADY delays and response latencies, AW and W taken in either order, and
// an occasional SLVERR. A reference keeps every 32-bit word. Checked:
//  * on every cycle a valid is high: the IDs 0, LEN 0, SIZE a word, INCR, no lock, the CACHE, DOMAIN and USER
//    parameters, SNOOP, QOS, REGION, ATOP and the stash fields 0, AxPROT 3'b010 (non-secure whatever ns is);
//    the address word aligned and below 0x10000; WSTRB exactly the four bytes of the address's lane, WDATA the
//    word on all eight lanes, WLAST 1; every payload held while its valid waits for its ready;
//  * every load returns the reference's word (the lane the address picks), and the engine's OK is the response's;
//  * at the end the whole model equals the reference: no store touched a byte outside its word, nothing above
//    0xFFFF changed (BL31's words included).

`timescale 1ns/1ps
`default_nettype none

module f2h_ocram_tb;

`ifndef F2H_TB_TXNS
`define F2H_TB_TXNS 20000
`endif
localparam [3:0] CACHE  = 4'b0000;
localparam [1:0] DOMAIN = 2'b11;
localparam [7:0] USER   = 8'd0;
localparam integer LINES = 16384;            // 512 KiB

reg clk = 1'b0;
always #5 clk = ~clk;

integer seed = 1;
integer checks = 0, fails = 0;
task fail(input [8*96-1:0] what);
	begin
		fails = fails + 1;
		if (fails <= 20) $display("FAIL at %0t: %0s", $time, what);
	end
endtask

// the command port
reg         t_go = 1'b0, t_we = 1'b0;
reg  [15:0] t_off = 16'd0;
reg  [31:0] t_wdata = 32'd0;
wire        engine_idle, t_done, t_ok, t_counted_q, t_drop;

// the AXI3 bundle
wire  [7:0] awid, wid, arid;
wire [31:0] awaddr, wdata, araddr, rdata;
wire  [3:0] awlen, awcache, wstrb, arlen, arcache;
wire  [2:0] awsize, awprot, arsize, arprot;
wire  [1:0] awburst, awlock, bresp, arburst, arlock, rresp;
wire  [4:0] awuser, aruser;
wire        awvalid, awready, wlast, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;

ocram_axi axi
(
	.clk(clk), .hrst_q(1'b0), .hrst_fall(1'b0), .ns(1'b0),
	.t_go(t_go), .t_we(t_we), .t_off(t_off), .t_wdata(t_wdata), .t_counted(1'b0),
	.engine_idle(engine_idle), .t_done(t_done), .t_ok(t_ok), .t_counted_q(t_counted_q), .t_drop(t_drop),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(awlock),
	.awcache(awcache), .awprot(awprot), .awuser(awuser), .awvalid(awvalid), .awready(awready),
	.wid(wid), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(arlock),
	.arcache(arcache), .arprot(arprot), .aruser(aruser), .arvalid(arvalid), .arready(arready),
	.rresp(rresp), .rvalid(rvalid), .rready(rready)
);

// the ACE5-Lite side
wire  [4:0] f_awid, f_arid;
wire [37:0] f_awaddr, f_araddr;
wire  [1:0] f_awdomain, f_ardomain, f_awburst, f_arburst;
wire  [3:0] f_awsnoop, f_arsnoop, f_awcache, f_arcache, f_awqos, f_arqos, f_awregion, f_arregion;
wire  [7:0] f_awlen, f_arlen, f_awuser, f_aruser, f_wuser;
wire  [2:0] f_awsize, f_arsize, f_awprot, f_arprot;
wire        f_awlock, f_arlock, f_awvalid, f_arvalid, f_wlast, f_wvalid, f_bready, f_rready;
wire [10:0] f_awstashnid;
wire        f_awstashniden, f_awstashlpiden;
wire  [4:0] f_awstashlpid;
wire  [5:0] f_awatop;
wire [255:0] f_wdata;
wire [31:0] f_wstrb;
reg         f_awready = 1'b0, f_wready = 1'b0, f_arready = 1'b0, f_bvalid = 1'b0, f_rvalid = 1'b0;
reg   [1:0] f_bresp = 2'b00, f_rresp = 2'b00;
reg [255:0] f_rdata = 256'd0;

de25_f2h_ocram #(.CACHE(CACHE), .DOMAIN(DOMAIN), .USER(USER)) dut
(
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awlock(awlock),
	.awcache(awcache), .awprot(awprot), .awuser(awuser), .awvalid(awvalid), .awready(awready),
	.wid(wid), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arlock(arlock),
	.arcache(arcache), .arprot(arprot), .aruser(aruser), .arvalid(arvalid), .arready(arready),
	.rdata(rdata), .rresp(rresp), .rvalid(rvalid), .rready(rready),
	.f2h_awid(f_awid), .f2h_awaddr(f_awaddr), .f2h_awdomain(f_awdomain), .f2h_awsnoop(f_awsnoop),
	.f2h_awlen(f_awlen), .f2h_awsize(f_awsize), .f2h_awburst(f_awburst), .f2h_awlock(f_awlock),
	.f2h_awcache(f_awcache), .f2h_awprot(f_awprot), .f2h_awqos(f_awqos), .f2h_awregion(f_awregion),
	.f2h_awuser(f_awuser), .f2h_awstashnid(f_awstashnid), .f2h_awstashniden(f_awstashniden),
	.f2h_awstashlpid(f_awstashlpid), .f2h_awstashlpiden(f_awstashlpiden), .f2h_awatop(f_awatop),
	.f2h_awvalid(f_awvalid), .f2h_awready(f_awready),
	.f2h_wdata(f_wdata), .f2h_wstrb(f_wstrb), .f2h_wuser(f_wuser), .f2h_wlast(f_wlast),
	.f2h_wvalid(f_wvalid), .f2h_wready(f_wready),
	.f2h_bresp(f_bresp), .f2h_bvalid(f_bvalid), .f2h_bready(f_bready),
	.f2h_arid(f_arid), .f2h_araddr(f_araddr), .f2h_ardomain(f_ardomain), .f2h_arsnoop(f_arsnoop),
	.f2h_arlen(f_arlen), .f2h_arsize(f_arsize), .f2h_arburst(f_arburst), .f2h_arlock(f_arlock),
	.f2h_arcache(f_arcache), .f2h_arprot(f_arprot), .f2h_arqos(f_arqos), .f2h_arregion(f_arregion),
	.f2h_aruser(f_aruser), .f2h_arvalid(f_arvalid), .f2h_arready(f_arready),
	.f2h_rdata(f_rdata), .f2h_rresp(f_rresp), .f2h_rvalid(f_rvalid), .f2h_rready(f_rready)
);

// the OCRAM model and the reference
reg [255:0] mem [0:LINES-1];
reg  [31:0] refw [0:LINES*8-1];
integer i, j;
initial begin
	if ($value$plusargs("seed=%d", seed)) ;
	for (i = 0; i < LINES; i = i + 1) begin
		for (j = 0; j < 8; j = j + 1) begin
			refw[i*8 + j] = $random(seed);
			mem[i][j*32 +: 32] = refw[i*8 + j];
		end
	end
end

// the protocol checks, every cycle
reg  [37:0] aw_s, ar_s;
reg [255:0] wd_s;
reg  [31:0] ws_s;
reg         awv_d = 1'b0, awr_d = 1'b0, wv_d = 1'b0, wr_d = 1'b0, arv_d = 1'b0, arr_d = 1'b0;
always @(posedge clk) begin
	if (f_awvalid) begin
		checks = checks + 1;
		if (f_awid !== 5'd0 || f_awlen !== 8'd0 || f_awsize !== 3'b010 || f_awburst !== 2'b01 || f_awlock !== 1'b0 ||
		    f_awcache !== CACHE || f_awdomain !== DOMAIN || f_awuser !== USER || f_awsnoop !== 4'd0 ||
		    f_awqos !== 4'd0 || f_awregion !== 4'd0 || f_awatop !== 6'd0 || f_awstashnid !== 11'd0 ||
		    f_awstashniden !== 1'b0 || f_awstashlpid !== 5'd0 || f_awstashlpiden !== 1'b0)
			fail("a write address attribute");
		if (f_awprot !== 3'b010) fail("AWPROT is not non-secure privileged data");
		if (f_awaddr >= 38'h10000 || f_awaddr[1:0] !== 2'b00) fail("AWADDR at or above 0x10000, or unaligned");
		if (awv_d && !awr_d && f_awaddr !== aw_s) fail("AWADDR changed before AWREADY");
	end
	if (f_wvalid) begin
		checks = checks + 1;
		if (f_wlast !== 1'b1 || f_wuser !== USER) fail("WLAST or WUSER");
		if (f_wdata !== {8{f_wdata[31:0]}}) fail("WDATA is not the word on every lane");
		if (wv_d && !wr_d && (f_wdata !== wd_s || f_wstrb !== ws_s)) fail("WDATA or WSTRB changed before WREADY");
		// AWVALID and WVALID rise together and AWADDR holds until the response: the strobe's lane is the address's
		if (f_wstrb !== (32'hF << {f_awaddr[4:2], 2'b00})) fail("WSTRB is not the address's lane");
	end
	if (f_arvalid) begin
		checks = checks + 1;
		if (f_arid !== 5'd0 || f_arlen !== 8'd0 || f_arsize !== 3'b010 || f_arburst !== 2'b01 || f_arlock !== 1'b0 ||
		    f_arcache !== CACHE || f_ardomain !== DOMAIN || f_aruser !== USER || f_arsnoop !== 4'd0 ||
		    f_arqos !== 4'd0 || f_arregion !== 4'd0)
			fail("a read address attribute");
		if (f_arprot !== 3'b010) fail("ARPROT is not non-secure privileged data");
		if (f_araddr >= 38'h10000 || f_araddr[1:0] !== 2'b00) fail("ARADDR at or above 0x10000, or unaligned");
		if (arv_d && !arr_d && f_araddr !== ar_s) fail("ARADDR changed before ARREADY");
	end
	if (f_bvalid && !f_bready) fail("BVALID without BREADY");   // the engine is always ready in its response state
	if (f_rvalid && !f_rready) fail("RVALID without RREADY");
	aw_s <= f_awaddr; wd_s <= f_wdata; ws_s <= f_wstrb; ar_s <= f_araddr;
	awv_d <= f_awvalid; awr_d <= f_awready; wv_d <= f_wvalid; wr_d <= f_wready; arv_d <= f_arvalid; arr_d <= f_arready;
end

// the slave: AW and W each taken after a random delay, B after both and a random latency; AR likewise
integer aw_wait = 0, w_wait = 0, ar_wait = 0, b_wait = 0, r_wait = 0;
reg     aw_got = 1'b0, w_got = 1'b0, ar_got = 1'b0;
reg  [37:0] wa_q, ra_q;
reg [255:0] wd_q;
reg  [31:0] wsb_q;
integer k;
function integer pick(input integer max);
	pick = ($random(seed) & 32'h7FFF_FFFF) % (max + 1);
endfunction
always @(posedge clk) begin
	// write address
	if (f_awvalid && !aw_got) begin
		if (f_awready) begin f_awready <= 1'b0; aw_got <= 1'b1; wa_q <= f_awaddr; end
		else if (aw_wait == 0) begin f_awready <= 1'b1; aw_wait <= pick(6); end
		else aw_wait <= aw_wait - 1;
	end
	else f_awready <= 1'b0;
	// write data
	if (f_wvalid && !w_got) begin
		if (f_wready) begin f_wready <= 1'b0; w_got <= 1'b1; wd_q <= f_wdata; wsb_q <= f_wstrb; end
		else if (w_wait == 0) begin f_wready <= 1'b1; w_wait <= pick(6); end
		else w_wait <= w_wait - 1;
	end
	else f_wready <= 1'b0;
	// the write and its response
	if (aw_got && w_got && !f_bvalid) begin
		if (b_wait == 0) begin
			for (k = 0; k < 32; k = k + 1)
				if (wsb_q[k]) mem[wa_q[18:5]][k*8 +: 8] = wd_q[k*8 +: 8];
			f_bresp  <= (pick(49) == 0) ? 2'b10 : 2'b00;
			f_bvalid <= 1'b1;
			b_wait   <= pick(20);
		end
		else b_wait <= b_wait - 1;
	end
	if (f_bvalid && f_bready) begin f_bvalid <= 1'b0; aw_got <= 1'b0; w_got <= 1'b0; end
	// read address and data
	if (f_arvalid && !ar_got) begin
		if (f_arready) begin f_arready <= 1'b0; ar_got <= 1'b1; ra_q <= f_araddr; end
		else if (ar_wait == 0) begin f_arready <= 1'b1; ar_wait <= pick(6); end
		else ar_wait <= ar_wait - 1;
	end
	else f_arready <= 1'b0;
	if (ar_got && !f_rvalid) begin
		if (r_wait == 0) begin
			f_rdata  <= mem[ra_q[18:5]];
			f_rresp  <= (pick(49) == 0) ? 2'b10 : 2'b00;
			f_rvalid <= 1'b1;
			r_wait   <= pick(20);
		end
		else r_wait <= r_wait - 1;
	end
	if (f_rvalid && f_rready) begin f_rvalid <= 1'b0; ar_got <= 1'b0; end
end

// the driver: one transaction at a time, each response checked against the reference
integer n, reads = 0, writes = 0, errs = 0;
reg [15:0] off;
reg [31:0] d;
reg        we, ok_exp;
reg [31:0] got;
task txn(input reg w, input [15:0] o, input [31:0] v);
	begin
		while (!engine_idle) @(posedge clk);
		t_go <= 1'b1; t_we <= w; t_off <= o; t_wdata <= v;
		@(posedge clk);
		t_go <= 1'b0;
		while (!t_done) @(posedge clk);
		checks = checks + 1;
		if (w) begin
			ok_exp = (f_bresp == 2'b00);
			if (t_ok !== ok_exp) fail("the engine's OK is not BRESP's");
			refw[o[15:2]] = v;                 // a refused store is still taken by the model: the lane is what counts
			writes = writes + 1;
		end
		else begin
			ok_exp = (f_rresp == 2'b00);
			if (t_ok !== ok_exp) fail("the engine's OK is not RRESP's");
			if (rdata !== refw[o[15:2]]) begin
				fail("a load returned another lane or word");
				$display("   off %04h got %08h exp %08h", o, rdata, refw[o[15:2]]);
			end
			reads = reads + 1;
		end
		if (!ok_exp) errs = errs + 1;
		@(posedge clk);
	end
endtask

integer lane;
initial begin
	repeat (4) @(posedge clk);
	for (n = 0; n < `F2H_TB_TXNS; n = n + 1) begin
		off = {$random(seed)} & 16'hFFFC;
		if (pick(3) == 0) off = {off[15:5], 5'd0} | (pick(7) << 2);   // clustered: lanes of few lines
		txn(pick(1), off, $random(seed));
	end
	// directed: every lane of one line stored, then each loaded; the first and last words of the reach
	for (lane = 0; lane < 8; lane = lane + 1) txn(1'b1, 16'h0120 + lane * 4, 32'hA5000000 | lane);
	for (lane = 0; lane < 8; lane = lane + 1) txn(1'b0, 16'h0120 + lane * 4, 32'd0);
	txn(1'b1, 16'h0000, 32'h0BADF00D); txn(1'b0, 16'h0000, 32'd0);
	txn(1'b1, 16'hFFFC, 32'hFEEDFACE); txn(1'b0, 16'hFFFC, 32'd0);
	repeat (8) @(posedge clk);
	// the whole model against the reference
	for (i = 0; i < LINES; i = i + 1)
		for (j = 0; j < 8; j = j + 1) begin
			checks = checks + 1;
			if (mem[i][j*32 +: 32] !== refw[i*8 + j]) begin
				fail("the model's word differs from the reference");
				$display("   byte address %05h", i * 32 + j * 4);
			end
		end
	$display("f2h_ocram_tb: %0d stores, %0d loads, %0d refused; BL31's words at 0x7EFF0: %08h %08h %08h %08h",
	         writes, reads, errs, mem[19'h7EFF0 >> 5][4*32 +: 32], mem[19'h7EFF0 >> 5][5*32 +: 32],
	         mem[19'h7EFF0 >> 5][6*32 +: 32], mem[19'h7EFF0 >> 5][7*32 +: 32]);
	if (fails == 0) $display("PASSED: f2h_ocram_tb %0d checks", checks);
	else $display("FAILED: f2h_ocram_tb %0d checks, %0d failures", checks, fails);
	$finish;
end

endmodule

`default_nettype wire
