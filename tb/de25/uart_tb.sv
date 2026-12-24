// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  uart_tb.sv -- the bench of sys/de25/de25_uart.sv (tb/de25/uart.sh)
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

`timescale 1ns/1ps
`default_nettype none

// The real firewall (hps_lw_bridge_a5) with an AXI4 master of tasks in front and de25_uart behind; a core on the pins
// that sends and receives by time; and the accesses of Linux's 8250 driver, copied from 8250_port.c of 7.4.
// +test=N runs one test (default 0: all), +seed=N. One "ok" or "FAIL" line a check group, then PASS or FAIL.
module uart_tb;

localparam [28:0] PG = 29'h1_8000;
localparam [28:0] RBR = PG, IER = PG + 'h04, IIR = PG + 'h08, LCR = PG + 'h0C, MCR = PG + 'h10, LSR = PG + 'h14,
                  MSR = PG + 'h18, SCR = PG + 'h1C,
                  ID = PG + 'h800, VERSION = PG + 'h804, LEVELS = PG + 'h808, PINS = PG + 'h80C;

reg clk = 0;
always #10 clk = ~clk;                 // 50 MHz
integer cyc = 0;

integer fails = 0, tfails = 0, seed, only;
string  tname;
task chk(input ok, input string what);
	if (!ok) begin
		tfails = tfails + 1;
		if (tfails <= 10) $display("FAIL %s: %s (cycle %0d)", tname, what, cyc);
	end
endtask
task eq(input string what, input [31:0] got, input [31:0] want);
	if (got !== want) begin
		tfails = tfails + 1;
		if (tfails <= 10) $display("FAIL %s: %s: 0x%0h, expected 0x%0h (cycle %0d)", tname, what, got, want, cyc);
	end
endtask

//////////////////////////////// the shell side ///////////////////////////////

reg         rst = 1, released = 1;
reg  [28:0] awaddr = 0, araddr = 0;
reg   [7:0] awlen = 0, arlen = 0;
reg         awvalid = 0, wvalid = 0, wlast = 0, arvalid = 0;
reg  [31:0] wdata = 0;
reg   [3:0] wstrb = 0;
wire        awready, wready, bvalid, arready, rvalid, rlast;
wire [31:0] rdata;
wire [20:0] lw_raddr, lw_waddr;
wire [31:0] lw_rdata, lw_wdata, u_rdata;
wire  [3:0] lw_be;
wire        lw_write, lw_wburst, rsel, wsel, irq;
reg         core_txd = 1, core_rts = 1, core_dtr = 1;
wire        core_rxd, core_cts, core_dsr;

hps_lw_bridge_a5 fw
(
	.clk(clk), .rst(rst), .hps_rst_n(1'b1), .lw_hrst(), .lw_freed(), .present(), .idle(), .idle_w(),
	.awid(4'd3), .awaddr(awaddr), .awlen(awlen), .awsize(3'd2), .awburst(2'b01), .awlock(1'b0), .awcache(4'd0),
	.awprot(3'd0), .awvalid(awvalid), .awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid),
	.wready(wready), .bid(), .bresp(), .bvalid(bvalid), .bready(1'b1),
	.arid(4'd5), .araddr(araddr), .arlen(arlen), .arsize(3'd2), .arburst(2'b01), .arlock(1'b0), .arcache(4'd0),
	.arprot(3'd0), .arvalid(arvalid), .arready(arready), .rid(), .rdata(rdata), .rresp(), .rlast(rlast),
	.rvalid(rvalid), .rready(1'b1),
	.lw_raddr(lw_raddr), .lw_rdata(lw_rdata), .lw_waddr(lw_waddr), .lw_write(lw_write), .lw_wdata(lw_wdata),
	.lw_be(lw_be), .lw_wburst(lw_wburst)
);
assign lw_rdata = (rsel & released) ? u_rdata : 32'hDEADBEEF;

de25_uart dut
(
	.clk(clk), .rst(rst), .released(released), .ar_hs(arvalid & arready), .arlen(arlen), .araddr(araddr),
	.raddr(lw_raddr), .rsel(rsel), .rdata(u_rdata), .waddr(lw_waddr), .wsel(wsel), .write(lw_write & released),
	.wdata(lw_wdata), .be(lw_be), .irq(irq), .core_txd(core_txd), .core_rts(core_rts), .core_dtr(core_dtr),
	.core_rxd(core_rxd), .core_cts(core_cts), .core_dsr(core_dsr)
);

// LEN + 1 beats; the last beat's word. Back to back the reads are three cycles apart, the closest the bridge allows.
task rdn(input [28:0] a, input [7:0] n, output [31:0] d);
	reg done;
	begin
		araddr <= a; arlen <= n; arvalid <= 1; done = 0;
		while (!done) begin
			@(posedge clk);
			if (arvalid && arready) arvalid <= 0;
			if (rvalid) begin d = rdata; done = rlast; end
		end
	end
endtask
task rd(input [28:0] a, output [31:0] d); rdn(a, 8'd0, d); endtask
task wrn(input [28:0] a, input [31:0] v, input [3:0] be, input [7:0] n);
	integer k; reg done;
	begin
		awaddr <= a; awlen <= n; awvalid <= 1; wdata <= v; wstrb <= be; wvalid <= 1; wlast <= (n == 0); k = 0; done = 0;
		while (!done) begin
			@(posedge clk);
			if (awvalid && awready) awvalid <= 0;
			if (wvalid && wready) begin
				if (k == n) wvalid <= 0; else begin k = k + 1; wlast <= (k == n); end
			end
			if (bvalid) done = 1;
		end
	end
endtask
task wr(input [28:0] a, input [31:0] v); wrn(a, v, 4'hF, 8'd0); endtask
task rdq(input string what, input [28:0] a, input [31:0] want);
	reg [31:0] d;
	begin rd(a, d); eq(what, d, want); end
endtask

// what must hold in every cycle: no byte stored into a full FIFO unless a test says so, no level above 128
integer thr_lost = 0;
reg     thr_ok = 0;
always @(posedge clk) if (!rst) begin
	if (dut.wr_thr && dut.tx_full) begin thr_lost = thr_lost + 1; if (!thr_ok) chk(0, "a byte stored into a full FIFO"); end
	if (dut.tx_cnt > 128 || dut.rx_cnt > 128) chk(0, "a FIFO level above 128");
end
integer rises = 0;                     // of the interrupt line
reg     irq_z = 0;
integer c_push = 0, c_pop = 0, c_rd = 0, c_oe = 0, c_ms = 0;    // the last cycle of each event
always @(posedge clk) begin
	cyc = cyc + 1;
	if (dut.rx_push) c_push = cyc;
	if (dut.tx_pop) c_pop = cyc;
	if (dut.rd_q) c_rd = cyc;
	if (dut.rx_done && dut.rx_full) c_oe = cyc;
	if (dut.md_set != 0) c_ms = cyc;
	if (irq === 1'b1 && !irq_z) rises = rises + 1;
	irq_z = irq;
end

////////////////////////////////// the core ///////////////////////////////////

real        bitns = 160.0;             // one bit; the sender's is this times skew
real        skew = 1.0;
reg   [7:0] mode = 8'h03;              // the core's own idea of the LCR
function fpar(input [7:0] b, input [7:0] m); fpar = m[5] ? ~m[4] : ((^(b & (8'hFF >> (3 - m[1:0])))) ^ ~m[4]); endfunction

// err 1: the wrong parity bit; 2: a low stop bit
task c_send(input [7:0] b, input [1:0] err);
	integer i; real t;
	begin
		t = bitns * skew;
		core_txd = 0; #(t);
		for (i = 0; i < 5 + mode[1:0]; i = i + 1) begin core_txd = b[i]; #(t); end
		if (mode[3]) begin core_txd = fpar(b, mode) ^ err[0]; #(t); end
		core_txd = ~err[1]; #(t);
		core_txd = 1;
		if (err[1]) #(t);
		if (mode[2]) #(mode[1:0] == 0 ? t / 2 : t);
	end
endtask

reg         mon = 0;
reg  [7:0]  crx [0:4095];
integer     crx_n = 0, crx_bad = 0;
initial begin : c_receive
	integer i; reg [7:0] b; real t;
	forever begin
		@(negedge core_rxd);
		if (mon) begin
			t = bitns; b = 0;
			#(t / 2); if (core_rxd !== 0) crx_bad = crx_bad + 1;
			for (i = 0; i < 5 + mode[1:0]; i = i + 1) begin #(t); b[i] = core_rxd; end
			if (mode[3]) begin #(t); if (core_rxd !== fpar(b, mode)) crx_bad = crx_bad + 1; end
			#(t); if (core_rxd !== 1) crx_bad = crx_bad + 1;
			crx[crx_n] = b; crx_n = crx_n + 1;
		end
	end
end

////////////////////////////////// set-up /////////////////////////////////////

task do_reset;
	begin
		core_txd = 1; core_rts = 1; core_dtr = 1; mon = 0; skew = 1.0; thr_ok = 0; released <= 1;
		rst <= 1; repeat (8) @(posedge clk); rst <= 0; repeat (6) @(posedge clk);
		crx_n = 0; crx_bad = 0;
	end
endtask
task set_line(input [15:0] d, input [7:0] l);
	begin
		wr(LCR, {24'd0, l} | 32'h80); wr(RBR, {24'd0, d[7:0]}); wr(IER, {24'd0, d[15:8]}); wr(LCR, {24'd0, l});
		bitns = 160.0 * d; mode = l;
	end
endtask
task automatic cycles(input integer n); repeat (n) @(posedge clk); endtask
task automatic bits(input real n); #(n * bitns); endtask

/////////////////////////////////// tests /////////////////////////////////////

task t_regs;
	reg [31:0] d;
	begin
		rdq("IIR after reset", IIR, 1);        rdq("LSR after reset", LSR, 'h60);   rdq("MSR after reset", MSR, 0);
		rdq("IER after reset", IER, 0);        rdq("LCR after reset", LCR, 0);      rdq("MCR after reset", MCR, 0);
		rdq("SCR after reset", SCR, 0);
		rdq("RBR empty", RBR, 0);              rdq("LEVELS after reset", LEVELS, 0); rdq("PINS idle", PINS, 'h3F);
		rdq("ID", ID, 'h54524155);             rdq("VERSION", VERSION, 'h1_0080);   rdq("an unused word", PG + 'h200, 0);
		wr(LCR, 'h80); rdq("DLL after reset", RBR, 1); rdq("DLM after reset", IER, 0);
		wr(RBR, 'h135); wr(IER, 'h2C7); rdq("DLL", RBR, 'h35); rdq("DLM", IER, 'hC7);
		wr(LCR, 'h1B); rdq("LCR", LCR, 'h1B); rdq("IER untouched by DLM", IER, 0);
		wr(IER, 'hFD); rdq("IER keeps 3:0", IER, 'h0D); wr(IER, 0);
		wr(MCR, 'hEF); rdq("MCR keeps 5:0", MCR, 'h2F); wr(MCR, 0);
		wr(SCR, 'h1A5); rdq("SCR", SCR, 'hA5);
		wrn(SCR, 'h11, 4'h1, 0); rdq("a byte store is dropped", SCR, 'hA5);
		wrn(SCR, 'h22, 4'hF, 1); rdq("a burst store is dropped", SCR, 'hA5);
		wr(SCR + 'h1000, 'h33); wr(SCR - 'h1000, 'h44); wr(SCR + (29'd1 << 21), 'h55);
		rdq("stores to other pages", SCR, 'hA5);
		wr(ID, 0); wr(LSR, 0); wr(MSR, 'hF); rdq("LSR is read only", LSR, 'h60); rdq("MSR is read only", MSR, 0);
	end
endtask

// only a single-beat read of the register itself takes a byte
task t_pure;
	reg [31:0] d;
	begin
		set_line(2, 'h03); wr(IIR, 'h01);
		c_send('hA7, 0); c_send('h3C, 0); cycles(20);
		rdq("two bytes in", LEVELS, 2);
		rdn(RBR, 1, d); rdn(RBR, 7, d); rd(RBR + 'h1000, d); rd(RBR + (29'd1 << 21), d); rd(ID, d); rd(PINS, d); rd(LCR, d);
		rdq("bursts, other pages and other words take nothing", LEVELS, 2);
		released <= 0; cycles(2); rd(RBR, d); eq("not released", d, 32'hDEADBEEF); released <= 1; cycles(2);
		rdq("a read before the release takes nothing", LEVELS, 2);
		rdq("LSR", LSR, 'h61); rdq("the first byte", RBR, 'hA7); rdq("one left", LEVELS, 1);
		rdq("the second byte", RBR, 'h3C); rdq("LSR empty", LSR, 'h60); rdq("RBR empty", RBR, 0); rdq("no underflow", LEVELS, 0);
	end
endtask

// Every clock of N frames on UART_RXD, back to back: each bit is 8 D clocks. With automatic flow control and CTS away
// the bytes are stored first; CTS then starts the frames.
reg exact_armed = 0;
task exact_go(input [15:0] dv, input [7:0] l, input [7:0] b0, input [7:0] b1, input integer n);
	begin
		core_rts = 1; wr(MCR, 'h20); cycles(6);
		fork
			begin wait (exact_armed); cycles(4); core_rts = 0; end
			exact2(dv, l, b0, b1, n);
		join
		core_rts = 1; exact_armed = 0; cycles(8);
	end
endtask
task exact2(input [15:0] dv, input [7:0] l, input [7:0] b0, input [7:0] b1, input integer n);
	integer f, i, k, nb, bad; reg [7:0] b; reg v;
	begin
		set_line(dv, l); wr(IIR, 'h01); wr(RBR, {24'd0, b0});
		if (n > 1) wr(RBR, {24'd0, b1});
		bad = 0; exact_armed = 1;
		while (core_rxd === 1'b1) @(negedge clk);          // sampled in mid-cycle from here on
		for (f = 0; f < n; f = f + 1) begin
			b = f ? b1 : b0;
			nb = 1 + 5 + l[1:0] + l[3] + 1;
			for (i = 0; i < nb; i = i + 1) begin
				v = (i == 0) ? 1'b0 : (i <= 5 + l[1:0]) ? b[i - 1] : (l[3] && i == 6 + l[1:0]) ? fpar(b, l) : 1'b1;
				for (k = 0; k < 8 * dv; k = k + 1) begin if (core_rxd !== v) bad = bad + 1; @(negedge clk); end
			end
			if (l[2]) for (k = 0; k < (l[1:0] ? 8 : 4) * dv; k = k + 1) begin if (core_rxd !== 1'b1) bad = bad + 1; @(negedge clk); end
		end
		for (k = 0; k < 20; k = k + 1) begin if (core_rxd !== 1'b1) bad = bad + 1; @(negedge clk); end
		chk(bad == 0, $sformatf("D %0d LCR %02h: %0d clocks differ from the frame", dv, l, bad));
	end
endtask
task t_exact;
	integer l;
	begin
		for (l = 0; l < 64; l = l + 1) exact_go(2, l[7:0], 'hA6, 'h5B, 2);
		exact_go(1, 'h03, 'h0F, 'hF0, 2);  exact_go(3, 'h1B, 'h81, 'h7E, 2);
		exact_go(54, 'h03, 'h55, 'hAA, 2); exact_go(200, 'h03, 'h90, 'h7F, 2);
		exact_go(56818, 'h00, 'h15, 'h00, 1);              // 110 baud: 3.2 million clocks
		wr(MCR, 0);
		// D = 0 is 65536 on the receiver too: a half bit as long as a whole one meets bit 0, a 1, and drops the start
		set_line(0, 'h00); bitns = 160.0 * 65536; skew = 0.98; wr(IIR, 'h07);
		c_send('h15, 0); cycles(20); rdq("D 0: one byte received", LEVELS, 1); rdq("D 0: the byte", RBR, 'h15); skew = 1.0;
	end
endtask

// every frame format both ways, the core exact, 2 % slow and 2 % fast; a wrong parity bit and a low stop bit
task t_format;
	integer l, s; reg [7:0] b, m; reg [31:0] d;
	begin
		for (l = 0; l < 64; l = l + 1) for (s = 0; s < 3; s = s + 1) begin
			set_line(2, l[7:0]); wr(IIR, 'h07); m = 8'hFF >> (3 - l[1:0]); skew = (s == 0) ? 1.0 : (s == 1) ? 1.02 : 0.98;
			b = $random(seed); c_send(b, 0); c_send(~b, 0); cycles(24);
			rdq("LSR good", LSR, 'h61); rdq("byte", RBR, b & m); rdq("LSR good", LSR, 'h61); rdq("byte", RBR, ~b & m);
			if (l[3]) begin
				c_send(b, 1); cycles(24); rdq("LSR parity", LSR, 'hE5); rdq("byte with PE", RBR, b & m);
			end
			b = b | 1; c_send(b, 2); cycles(24); rdq("LSR frame", LSR, 'hE9); rdq("byte with FE", RBR, b & m);
			rdq("LSR empty", LSR, 'h60);
			crx_n = 0; crx_bad = 0; mon = 1; b = $random(seed);
			wr(RBR, {24'd0, b}); wr(RBR, {24'd0, ~b}); bits(27); mon = 0;
			eq("the core's count", crx_n, 2); eq("the core's byte", crx[0], b & m); eq("the core's byte", crx[1], ~b & m);
			eq("the core's parity and stop bits", crx_bad, 0);
		end
		skew = 1.0;
	end
endtask

task t_glitch;
	begin
		set_line(54, 'h03); wr(IIR, 'h01);
		core_txd = 0; cycles(200); core_txd = 1; bits(12);       // half a bit is 216 clocks
		rdq("a low pulse shorter than half a bit", LEVELS, 0);
		c_send('h69, 0); cycles(20); rdq("the byte after it", RBR, 'h69);
	end
endtask

task t_break;
	begin
		set_line(2, 'h03); wr(IIR, 'h01); wr(IER, 'h04);
		core_txd = 0; bits(35);
		chk(irq === 1, "the line status interrupt in a break"); rdq("IIR", IIR, 'hC6);
		core_txd = 1; bits(12);
		rdq("one entry for a long break", LEVELS, 1); rdq("LSR break", LSR, 'hF9); rdq("BI is read once", LSR, 'h61);
		cycles(3); chk(irq === 0, "the interrupt after the LSR read"); rdq("its byte", RBR, 0);
		c_send('h42, 0); cycles(20); rdq("LSR after a break", LSR, 'h61); rdq("the byte after a break", RBR, 'h42);
		wr(LCR, 'h43); cycles(4); chk(core_rxd === 0, "a break sent"); bits(30); chk(core_rxd === 0, "it lasts");
		wr(LCR, 'h03); cycles(4); chk(core_rxd === 1, "its end"); wr(IER, 0);
	end
endtask

// errors stay with their byte; LSR and RBR read as close together as the bridge allows
reg [1:0] e [0:19];
task t_errors;
	integer i, r, ne; reg [31:0] s, d;
	begin
		set_line(2, 'h1B); wr(IIR, 'h01); wr(IER, 'h04);          // even parity
		for (r = 0; r < 4; r = r + 1) begin
			rises = 0; ne = 0;
			for (i = 0; i < 20; i = i + 1) begin
				e[i] = (i == 0) ? 2'd0 : ($random(seed) & 3);
				if (i == 7) e[i] = 2'd1;
				if (i == 8) e[i] = 2'd0;
				if (e[i] != 0) ne = ne + 1;
				c_send(8'h81 + i[7:0], e[i]);
			end
			cycles(20); chk(irq === 0, "an error behind a good byte raised the interrupt"); rdq("IIR", IIR, 'hC1);
			for (i = 0; i < 20; i = i + 1) begin
				rd(LSR, s); rd(RBR, d);
				eq($sformatf("byte %0d", i), d, 8'h81 + i); eq($sformatf("LSR of byte %0d", i), s, 'h61 | (e[i] ? 'h80 : 0) | (e[i][0] ? 4 : 0) | (e[i][1] ? 8 : 0));
			end
			rdq("LSR empty", LSR, 'h60); cycles(4); eq("one interrupt a bad byte", rises, ne);
		end
		wr(IER, 0);
	end
endtask

task t_overrun;
	integer i;
	begin
		set_line(1, 'h03); wr(IIR, 'h01);
		for (i = 0; i < 130; i = i + 1) c_send(i[7:0] ^ 8'h5A, 0);
		cycles(20);
		rdq("128 kept, 2 lost", LEVELS, 'h02_0080); rdq("LSR with OE", LSR, 'h63); rdq("OE is read once", LSR, 'h61);
		for (i = 0; i < 128; i = i + 1) rdq("byte", RBR, (i[7:0] ^ 8'h5A));
		rdq("LSR empty", LSR, 'h60);
	end
endtask

// LW_TB_CDC moves a pin's edge by a random clock, so one sweep of the distances can step over a race: it is repeated,
// at most this often, until the race was met.
localparam SWEEPS = 8;

// THRE's cause, row by row (docs/DE25-UART.md); CTS away holds the transmitter still
task t_thre;
	integer k, hit; reg [31:0] a, b;
	begin
		core_rts = 1; set_line(1, 'h03); wr(IIR, 'h01); wr(MCR, 'h20); cycles(4);
		rdq("nothing enabled", IIR, 'hC1);
		wr(IER, 2); cycles(3); chk(irq === 1, "enabled while empty"); rdq("enabled while empty", IIR, 'hC2); rdq("the read clears it", IIR, 'hC1);
		wr(IER, 2); rdq("enabled again without an edge", IIR, 'hC1);
		wr(IER, 0); wr(IER, 2); rdq("a new enable", IIR, 'hC2);
		wr(IER, 0); wr(IER, 2); wr(RBR, 5); rdq("a stored byte clears it", IIR, 'hC1); rdq("LSR", LSR, 0);
		wr(IER, 0); wr(IER, 2); rdq("enabled while not empty", IIR, 'hC1);
		wr(IIR, 'h05); rdq("emptied by the FCR", IIR, 'hC2); rdq("LSR", LSR, 'h60);
		wr(RBR, 6); wr(RBR, 7); core_rts = 0; cycles(40); rdq("one left", IIR, 'hC1); rdq("LSR: one left", LSR, 0);
		cycles(80); rdq("the last one has left the FIFO", IIR, 'hC2); rdq("LSR: not the shifter", LSR, 'h20);
		cycles(100); rdq("LSR: all sent", LSR, 'h60); rdq("reported once", IIR, 'hC1);
		// an IIR read at every distance from the byte's leaving: the cause is reported once, never lost
		hit = 0;
		for (k = 0; k < 24 || (hit == 0 && k < SWEEPS * 24); k = k + 1) begin
			core_rts = 1; cycles(100); wr(RBR, 7); core_rts = 0; cycles(k % 24); rd(IIR, a);
			if (c_rd == c_pop + 1) hit = hit + 1;
			cycles(40); rd(IIR, b);
			chk((a == 'hC2 && b == 'hC1) || (a == 'hC1 && b == 'hC2), $sformatf("IIR %0h then %0h around the byte's leaving", a, b));
			cycles(100);
		end
		chk(hit > 0, "no read came in the clock after the byte left");
		wr(IER, 0); wr(MCR, 0);
	end
endtask

task t_trigger;
	integer t, n, i; reg [31:0] d;
	begin
		for (t = 0; t < 4; t = t + 1) begin
			n = (t == 0) ? 1 : (t == 1) ? 32 : (t == 2) ? 64 : 126;
			set_line(1, 'h03); wr(IIR, 'h07 | (t << 6)); wr(IER, 1);
			for (i = 1; i < n; i = i + 1) c_send(i[7:0], 0);
			cycles(8); chk(irq === 0, $sformatf("trigger %0d: early", n));
			c_send(n[7:0], 0); cycles(8); chk(irq === 1, $sformatf("trigger %0d: late", n)); rdq("IIR", IIR, 'hC4);
			rd(RBR, d); cycles(3); chk(irq === 0, $sformatf("trigger %0d: below it again", n)); wr(IER, 0);
		end
	end
endtask

task t_timeout;
	integer l, i, w, n, c0; reg [31:0] d;
	begin
		for (l = 0; l < 3; l = l + 1) begin
			set_line(2, l == 0 ? 'h03 : l == 1 ? 'h00 : 'h1F); wr(IIR, 'h87); wr(IER, 1);
			n = (l == 0) ? 10 : (l == 1) ? 7 : 12;             // bits in a character
			for (i = 0; i < 3; i = i + 1) begin c_send(i[7:0], 0); bits(3 * n); chk(irq === 0, "a timeout between bytes"); end
			c0 = c_push; w = 0;
			while (irq !== 1 && w < 2000) begin @(posedge clk); w = w + 1; end
			chk(cyc - c0 >= 64 * n && cyc - c0 <= 64 * n + 6, $sformatf("the timeout came after %0d clocks, %0d expected", cyc - c0, 64 * n));
			rdq("IIR", IIR, 'hCC); rdq("IIR keeps it", IIR, 'hCC);
			rd(RBR, d); cycles(4); chk(irq === 0, "a read ends the timeout");
			rd(RBR, d); rd(RBR, d); cycles(100 * n); chk(irq === 0, "a timeout with nothing waiting"); wr(IER, 0);
		end
	end
endtask

// a read beside an arrival, at every distance: an RBR read (nothing lost, nothing twice), an LSR read (OE reported
// once), an MSR read (a change reported once)
task t_races;
	integer n, k, hp, ho, hm, hs; reg [31:0] a, b;
	begin
		hp = 0; ho = 0; hm = 0; hs = 0;
		for (n = 0; n < 24 || (!(hp > 0 && ho > 0 && hm > 0 && hs > 0) && n < SWEEPS * 24); n = n + 1) begin
			k = n % 24;
			set_line(1, 'h03); wr(IIR, 'h07);
			c_send('h11, 0); cycles(12);
			fork c_send('h22, 0); begin cycles(66 + k); rd(RBR, a); end join
			if (c_rd == c_push) hp = hp + 1;
			eq("the first byte", a, 'h11); cycles(12);
			rdq("one left, and one byte lost in each round before", LEVELS, {8'd0, n[7:0], 16'd1});
			rdq("LSR", LSR, 'h61); rdq("the second", RBR, 'h22);
			wr(IIR, 0); c_send('h33, 0); cycles(12);
			fork c_send('h44, 0); begin cycles(66 + k); rd(LSR, a); end join
			if (c_rd == c_oe || c_rd == c_oe + 1) ho = ho + 1;
			cycles(12); rd(LSR, b); eq("OE reported once", {30'd0, a[1]} + {30'd0, b[1]}, 1); rdq("the byte kept", RBR, 'h33);
			// into an empty FIFO whose RAM still holds a bad byte: LSR shows the new byte's errors or no byte at all
			wr(IIR, 'h07); c_send('h55, 2); cycles(12); wr(IIR, 'h07);
			fork c_send('h66, 0); begin cycles(66 + k); rd(LSR, a); end join
			if (c_rd == c_push + 2) hs = hs + 1;
			chk(a == 'h60 || a == 'h61, $sformatf("LSR %0h as a byte arrives", a)); cycles(12); rdq("that byte", RBR, 'h66);
			rd(MSR, a);
			fork begin cycles(4); core_dtr = ~core_dtr; end begin cycles(k / 2); rd(MSR, a); end join
			if (c_rd == c_ms || c_rd == c_ms + 1) hm = hm + 1;
			cycles(12); rd(MSR, b); eq("the DSR change reported once", {30'd0, a[1]} + {30'd0, b[1]}, 1);
		end
		core_dtr = 1; cycles(8); rd(MSR, a);
		chk(hp > 0 && ho > 0 && hm > 0 && hs > 0, $sformatf("not every race was met (%0d %0d %0d %0d)", hp, ho, hm, hs));
	end
endtask

task t_modem;
	begin
		wr(IIR, 1); wr(IER, 8);
		core_rts = 0; cycles(8); chk(irq === 1, "a CTS change"); rdq("IIR", IIR, 'hC0); rdq("MSR", MSR, 'h11); rdq("read once", MSR, 'h10);
		core_dtr = 0; cycles(8); rdq("DSR and DCD together", MSR, 'hBA); cycles(3); chk(irq === 0, "the interrupt after the read");
		core_rts = 1; core_dtr = 1; cycles(8); rdq("both away", MSR, 'h0B); rdq("read once", MSR, 0);
		chk(core_cts === 1 && core_dsr === 1, "RTS and DTR off");
		wr(MCR, 2); cycles(3); chk(core_cts === 0 && core_dsr === 1, "RTS on"); wr(MCR, 1); cycles(3); chk(core_cts === 1 && core_dsr === 0, "DTR on");
		rdq("PINS", PINS, 'h1F);
		wr(MCR, 'h10); cycles(6); rd_drop(MSR); chk(core_cts === 1 && core_dsr === 1 && core_rxd === 1, "loopback leaves the pins idle");
		wr(MCR, 'h12); cycles(6); rdq("loop: RTS to CTS", MSR, 'h11); wr(MCR, 'h11); cycles(6); rdq("loop: DTR to DSR", MSR, 'h23);
		wr(MCR, 'h14); cycles(6); rdq("loop: OUT1 to RI", MSR, 'h42); wr(MCR, 'h18); cycles(6); rdq("loop: OUT2 to DCD", MSR, 'h8C);
		set_line(1, 'h1B); core_txd = 0; cycles(200); core_txd = 1; cycles(20);
		rdq("the core's line is not heard in loopback", LEVELS, 0);
		wr(RBR, 'h9D); cycles(120); chk(core_rxd === 1, "nor the host's by the core"); rdq("LSR in loopback", LSR, 'h61); rdq("the byte in loopback", RBR, 'h9D);
		wr(MCR, 0); wr(IER, 0); cycles(8); rd_drop(MSR);
	end
endtask
task rd_drop(input [28:0] a); reg [31:0] d; rd(a, d); endtask

task t_flow;
	integer i, c0;
	begin
		set_line(2, 'h03); wr(IIR, 'h81); wr(MCR, 'h22); cycles(6); chk(core_cts === 0, "RTS on, empty");
		for (i = 1; i <= 100; i = i + 1) begin
			c_send(i[7:0], 0); cycles(8);
			chk(core_cts === (i >= 96), $sformatf("RTS at level %0d", i));
		end
		for (i = 1; i <= 5; i = i + 1) begin rd_drop(RBR); cycles(5); chk(core_cts === (100 - i >= 96), $sformatf("RTS at level %0d", 100 - i)); end
		wr(MCR, 'h02); cycles(4); chk(core_cts === 0, "without bit 5 RTS is MCR's");
		// CTS falls away in the middle of a character: it is finished, the next one waits
		wr(MCR, 'h22); crx_n = 0; crx_bad = 0; mon = 1; core_rts = 0; cycles(6);
		wr(RBR, 'h71); wr(RBR, 'h72); bits(4); core_rts = 1; bits(30);
		eq("bytes with CTS away", crx_n, 1); rdq("one waits", LEVELS, {dut.rx_lost, 8'd1, dut.rx_cnt});
		core_rts = 0; bits(12); eq("bytes with CTS back", crx_n, 2); eq("both whole", crx_bad, 0); eq("the second", crx[1], 'h72);
		mon = 0; core_rts = 1; wr(MCR, 0);
	end
endtask

task t_fifo_off;
	begin
		set_line(1, 'h03); wr(IIR, 0); core_rts = 1; wr(MCR, 'h20); cycles(6); wr(IER, 2);
		rdq("IIR 7:6 are 0", IIR, 'h02); wr(RBR, 'h12); rdq("a stored byte clears the cause", IIR, 'h01); rdq("LSR", LSR, 0);
		thr_ok = 1; wr(RBR, 'h13); thr_ok = 0; rdq("one byte fills it", LEVELS, 'h100);
		core_rts = 0; cycles(120); rdq("empty again", IIR, 'h02); wr(IER, 1);
		c_send('h21, 0); cycles(12); rdq("IIR", IIR, 'h04); c_send('h22, 0); cycles(12);
		rdq("LSR: no bit 7 with the FIFOs off", LSR, 'h63); rdq("the first byte stays", RBR, 'h21); rdq("LSR", LSR, 'h60);
		wr(IER, 0); wr(MCR, 0);
	end
endtask

task t_reset;
	begin
		set_line(54, 'h03); wr(IIR, 1); wr(MCR, 3); wr(IER, 'hF); wr(RBR, 0); wr(RBR, 0); cycles(600);
		chk(core_rxd === 0, "a byte on its way");
		rst <= 1; cycles(3); chk(core_rxd === 1 && core_cts === 1 && core_dsr === 1 && irq === 0, "the pins in reset");
		cycles(5); rst <= 0; cycles(6); t_regs;
	end
endtask

////////////////////////////// Linux's 8250 driver ////////////////////////////

reg  [7:0] ier_s, lcr_s, mcr_s, fcr_s;
reg  [7:0] stx [0:4095], srx [0:4095], csent [0:4095];
integer    stx_h, stx_t, srx_n, srx_err, irqs, spurious, maxgap = 0;
task gap; if (maxgap > 0) cycles($unsigned($random(seed)) % (maxgap + 1)); endtask
task d_in(input [28:0] a, output [31:0] d); begin gap; rd(a, d); end endtask
task d_out(input [28:0] a, input [31:0] d); begin gap; wr(a, d); end endtask
task d_clear_fifos; begin d_out(IIR, 1); d_out(IIR, 7); d_out(IIR, 0); end endtask
task d_clear_irqs; reg [31:0] d; begin d_in(LSR, d); d_in(RBR, d); d_in(IIR, d); d_in(MSR, d); end endtask

// serial8250_do_startup, with the THRE test and the TXEN test
task d_startup;
	reg [31:0] d, e;
	begin
		d_clear_fifos; d_clear_irqs;
		d_in(LSR, d); chk(d != 'hFF, "the LSR safety check");
		d_in(LSR, d); chk(d[5], "THRE before the THRE test");
		d_out(IER, 2); cycles(50); d_in(IIR, d); d_out(IER, 0); d_out(IER, 2); cycles(50); d_in(IIR, e); d_out(IER, 0);
		chk(!d[0] && !e[0], "the THRE test would start the polling timer");
		d_out(LCR, 3); d_out(MCR, 8);
		d_out(IER, 2); d_in(LSR, d); d_in(IIR, e); d_out(IER, 0); chk(!(d[6] && e[0]), "the TXEN test would set UART_BUG_TXEN");
		d_clear_irqs; ier_s = 8'h05; stx_h = 0; stx_t = 0; srx_n = 0; srx_err = 0; irqs = 0; spurious = 0;
	end
endtask
// serial8250_do_set_termios; afe with CRTSCTS
task d_termios(input [15:0] dv, input [7:0] l, input [7:0] f, input afe);
	begin
		lcr_s = l; fcr_s = f; mcr_s = afe ? 8'h20 : 8'h00;
		if (afe) ier_s = ier_s | 8'h08; else ier_s = ier_s & ~8'h08;
		d_out(IER, ier_s); d_out(LCR, l | 8'h80); d_out(RBR, dv[7:0]); d_out(IER, dv[15:8]); d_out(LCR, l);
		d_out(IIR, 1); d_out(IIR, f); d_out(MCR, mcr_s | 8'h0B);
		bitns = 160.0 * dv; mode = l;
	end
endtask
task d_stop_tx; if (ier_s[1]) begin ier_s[1] = 0; d_out(IER, ier_s); end endtask
task d_start_tx; if (!ier_s[1]) begin ier_s[1] = 1; d_out(IER, ier_s); end endtask
task d_tx_chars;
	integer n;
	begin
		if (stx_h != stx_t) begin
			n = 128;                       // tx_loadsz, the fifo-size of the device tree
			while (n > 0 && stx_h != stx_t) begin d_out(RBR, stx[stx_h]); stx_h = stx_h + 1; n = n - 1; end
		end
		if (stx_h == stx_t) d_stop_tx;
	end
endtask
// serial8250_default_handle_irq
task d_irq;
	reg [31:0] i, s, d; integer n; reg more;
	begin
		irqs = irqs + 1;
		d_in(IIR, i);
		if (i[0]) spurious = spurious + 1;
		else begin
			d_in(LSR, s); chk(!(s[7] && !s[0]), "LSR bit 7 without a byte: the driver would empty the FIFOs");
			n = 256; more = s[0] | s[4];
			while (more) begin
				d_in(RBR, d); srx[srx_n] = d[7:0]; srx_n = srx_n + 1; if (s[4:1] != 0) srx_err = srx_err + 1;
				n = n - 1; if (n == 0) more = 0; else begin d_in(LSR, s); more = s[0] | s[4]; end
			end
			d_in(MSR, d);
			if (s[5] && ier_s[1]) d_tx_chars;
		end
		cycles(4);
	end
endtask

task d_run(input integer n, input integer limit);
	integer c0;
	begin
		c0 = cyc;
		while ((srx_n < n || crx_n < n) && cyc - c0 < limit) begin
			if (irq) begin cycles($unsigned($random(seed)) % 200); d_irq; end
			else @(posedge clk);
		end
		chk(srx_n == n, $sformatf("the host has %0d of %0d bytes", srx_n, n));
		chk(crx_n == n, $sformatf("the core has %0d of %0d bytes", crx_n, n));
	end
endtask
task duplex(input [15:0] dv, input [7:0] f, input afe, input integer n, input integer g);
	integer i, bad;
	begin
		do_reset; core_rts = 0; core_dtr = 0; cycles(8);
		maxgap = g; d_startup; d_termios(dv, 8'h03, f, afe); mon = 1;
		for (i = 0; i < n; i = i + 1) begin stx[i] = $random(seed); csent[i] = $random(seed); end
		fork
			begin : host
				// the queue is filled in pieces, so the transmit interrupt stops and starts
				integer p;
				for (p = 0; stx_t < n; p = p + 1) begin
					stx_t = (stx_t + 150 > n) ? n : stx_t + 150; d_start_tx; d_run_tx(dv);
				end
				d_run(n, 4000 * dv + 120 * dv * n);
			end
			begin : core
				integer j;
				for (j = 0; j < n; j = j + 1) begin
					c_send(csent[j], 0); if (($random(seed) & 31) == 0) bits($unsigned($random(seed)) % 60);
				end
			end
		join
		bad = 0;
		for (i = 0; i < n; i = i + 1) if (srx[i] !== csent[i] || crx[i] !== stx[i]) bad = bad + 1;
		chk(bad == 0, $sformatf("D %0d: %0d bytes differ", dv, bad)); eq("errors at the host", srx_err, 0); eq("errors at the core", crx_bad, 0);
		chk(spurious <= 8, $sformatf("%0d of %0d interrupts had no cause", spurious, irqs));
		$display("  D %0d FCR %02h: %0d bytes each way, %0d interrupts, %0d without a cause", dv, f, n, irqs, spurious);
		mon = 0; maxgap = 0; core_rts = 1; core_dtr = 1;
	end
endtask
task d_run_tx(input [15:0] dv);    // until this piece is in the FIFO
	integer c0;
	begin
		c0 = cyc;
		while (stx_h != stx_t && cyc - c0 < 60000 * dv) if (irq) d_irq; else @(posedge clk);
		chk(stx_h == stx_t, "the transmit queue stands still");
	end
endtask
task t_driver;
	begin
		duplex(1, 'h81, 0, 700, 2);    duplex(1, 'h41, 1, 700, 0);   duplex(2, 'h81, 1, 700, 6);
		duplex(3, 'h41, 0, 400, 12);   duplex(54, 'h01, 0, 170, 40); duplex(54, 'hC1, 1, 170, 40);
	end
endtask

/////////////////////////////////// the run ///////////////////////////////////

task run(input integer n);
	begin
		tfails = 0; do_reset;
		case (n)
			1:  begin tname = "regs";     t_regs;     end
			2:  begin tname = "pure";     t_pure;     end
			3:  begin tname = "exact";    t_exact;    end
			4:  begin tname = "format";   t_format;   end
			5:  begin tname = "glitch";   t_glitch;   end
			6:  begin tname = "break";    t_break;    end
			7:  begin tname = "errors";   t_errors;   end
			8:  begin tname = "overrun";  t_overrun;  end
			9:  begin tname = "thre";     t_thre;     end
			10: begin tname = "trigger";  t_trigger;  end
			11: begin tname = "timeout";  t_timeout;  end
			12: begin tname = "races";    t_races;    end
			13: begin tname = "modem";    t_modem;    end
			14: begin tname = "flow";     t_flow;     end
			15: begin tname = "fifo_off"; t_fifo_off; end
			16: begin tname = "reset";    t_reset;    end
			17: begin tname = "driver";   t_driver;   end
		endcase
		if (tfails == 0) $display("ok   %s", tname); else fails = fails + 1;
	end
endtask

integer t;
initial begin
	if (!$value$plusargs("seed=%d", seed)) seed = 1;
	if (!$value$plusargs("test=%d", only)) only = 0;
	for (t = 1; t <= 17; t = t + 1) if (only == 0 || only == t) run(t);
	if (fails == 0) $display("PASS uart_tb"); else $display("FAIL uart_tb: %0d tests", fails);
	$finish;
end
initial begin #400_000_000; $display("FAIL uart_tb: TIMEOUT in %s", tname); $finish; end

endmodule

`default_nettype wire
