// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/hdmi.sh's bench: sys/de25/de25_hdmi_out.sv with the scan-out block's register file (de25_fb_regs) on its
// LW side and tb/de25/adv7513_model.sv on its pins, at the clocks sys_top_de25 gives it (clk_audio 24.576 MHz, clk_lw
// 50 MHz) and a fast I2C (2 MHz asked; QDIV 4, 1.536 MHz, as top_tb's) so a walk takes about 1.1 ms, the first,
// with the fan entries, about 1.33 ms (COMPUTED from the Standard-mode walk's 17.4 and 20.7 ms).
//   default  the first walk's register writes are tb/de25/golden/adv7513_walk.txt, and its SCL/SDA edges, timed from the
//            first, are adv7513_walk_edges.txt: the table captured from the revision before the ADV7513 words; the
//            edges are owed a capture from a revision with the Standard-mode timing (HDMI_BASE_LW, tb/de25/hdmi.sh)
//   ...      HDMI_ST after the walk, a host sweep, BA alone, back-to-back requests during a walk, a re-plug, an INT
//            glitch, an INT held low, the periodic readback, a NACKing chip, HDMI_CTL's byte enables; then HDMI_CTL bits
//            17 (no INT walks) and 18 (no periodic readback), each also set mid-walk and mid-readback, and the
//            state outside the encoding (rows below; rows 11 on run after the default rows, so these are unchanged);
//            rows 16 to 18: the fan controller (a second model at 0x2E) gets its table once per rst, CONF1 last, and
//            a missing one sets STATUS bit 9 alone
// HDMI_BASE builds the bench around a revision's module and writes the two golden files' contents to +wlog= and
// +edges= instead of comparing; with HDMI_BASE_LW that module has the LW side, tied idle (ba 0x60, no request, INT and
// readback enabled). tb/de25/hdmi.sh --golden does it from git. The edges file covers the walk up to init_done.
`timescale 1ns/1ps
`default_nettype none

module hdmi_tb;

localparam integer CLK_HZ = 24_576_000, I2C_HZ = 2_000_000, WAIT_CY = 64;
localparam integer DEB_CY = 50, HOLD_CY = 40_000, RD_CY = 60_000;

reg clk = 0, lw_clk = 0, pclk = 0;
always #20.345 clk = ~clk;
always #10 lw_clk = ~lw_clk;
always #6.734 pclk = ~pclk;
reg rst = 1, lw_rst = 1, prst = 1;

wire scl, sda, int_n;
pullup(scl);
pullup(sda);
pullup(int_n);
adv7513_model adv(.scl(scl), .sda(sda), .int_n(int_n));
wire fan_int_n;
adv7513_model #(.ADDR(7'h2E)) fanc(.scl(scl), .sda(sda), .int_n(fan_int_n));

wire init_done, init_nack, fan_nack;
integer fails = 0;

`ifdef HDMI_BASE_LW
// a revision whose module has the LW side (tb/de25/hdmi.sh --golden picks it): that side idle, as HDMI_CTL's reset
de25_hdmi_out #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .WAIT_CY(WAIT_CY), .DEB_CY(DEB_CY), .HOLD_CY(HOLD_CY),
                .RD_CY(RD_CY)) dut
(
	.clk(clk), .rst(rst), .pclk(pclk), .pclk_tx(pclk), .prst(prst),
	.d(24'd0), .hs(1'b0), .vs(1'b0), .de(1'b0),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(),
	.HDMI_I2C_SCL(scl), .HDMI_I2C_SDA(sda), .int_n(int_n),
	.init_done(init_done), .init_nack(init_nack), .fan_nack(fan_nack),
	.lw_clk(lw_clk), .lw_rst(lw_rst), .lw_ba(8'h60), .lw_rewalk(1'b0), .lw_no_int(1'b0), .lw_no_poll(1'b0),
	.lw_stat()
);
`elsif HDMI_BASE
de25_hdmi_out #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .WAIT_CY(WAIT_CY)) dut
(
	.clk(clk), .rst(rst), .pclk(pclk), .pclk_tx(pclk), .prst(prst),
	.d(24'd0), .hs(1'b0), .vs(1'b0), .de(1'b0),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(),
	.HDMI_I2C_SCL(scl), .HDMI_I2C_SDA(sda),
	.init_done(init_done), .init_nack(init_nack)
);
`else
wire  [7:0] hdmi_ba;
wire        hdmi_rewalk, hdmi_no_int, hdmi_no_poll;
wire [31:0] hdmi_st, rdata;
reg  [20:0] raddr = 21'd0, waddr = 21'd0;
reg         write = 1'b0;
reg  [31:0] wdata = 32'd0;
reg   [3:0] be = 4'd0;
de25_fb_regs regs
(
	.clk(lw_clk), .rst(lw_rst), .raddr(raddr), .rdata(rdata), .waddr(waddr), .write(write), .wdata(wdata), .be(be),
	.fb_show(), .fb_base(), .fb_width(), .fb_height(), .fb_stride(),
	.st_frames(16'd0), .st_fan_nack(fan_nack), .st_nack(init_nack), .st_done(init_done), .st_scale(3'd0), .st_accepted(1'b0), .st_idle(1'b0),
	.ev_rd_err(1'b0), .ev_underrun(1'b0),
	.hdmi_ba(hdmi_ba), .hdmi_rewalk(hdmi_rewalk), .hdmi_no_int(hdmi_no_int), .hdmi_no_poll(hdmi_no_poll),
	.st_hdmi(hdmi_st)
);
de25_hdmi_out #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .WAIT_CY(WAIT_CY), .DEB_CY(DEB_CY), .HOLD_CY(HOLD_CY),
                .RD_CY(RD_CY)) dut
(
	.clk(clk), .rst(rst), .pclk(pclk), .pclk_tx(pclk), .prst(prst),
	.d(24'd0), .hs(1'b0), .vs(1'b0), .de(1'b0),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(),
	.HDMI_I2C_SCL(scl), .HDMI_I2C_SDA(sda), .int_n(int_n),
	.init_done(init_done), .init_nack(init_nack), .fan_nack(fan_nack),
	.lw_clk(lw_clk), .lw_rst(lw_rst), .lw_ba(hdmi_ba), .lw_rewalk(hdmi_rewalk), .lw_no_int(hdmi_no_int),
	.lw_no_poll(hdmi_no_poll), .lw_stat(hdmi_st)
);
`endif

// the bus's edges, timed from its first, until the first walk's last STOP (the default walk's timing)
integer    efd = 0, nedge = 0;
realtime   t0 = -1;
reg        elog = 1'b1;
reg [8*256-1:0] epath, wpath;
initial if ($value$plusargs("edges=%s", epath)) efd = $fopen(epath, "w");
always @(scl or sda) if (elog && efd != 0 && $time > 0) begin
	if (t0 < 0) t0 = $realtime;
	$fdisplay(efd, "%0d %b %b", $rtoi(($realtime - t0) * 1000), scl === 1'b1, sda === 1'b1);
	nedge = nedge + 1;
end

task automatic chk(input [8*120-1:0] what, input ok); begin
	if (ok) $display("  ok %0s", what);
	else begin $display("FAIL %0s", what); fails = fails + 1; end
end endtask

// the golden walk, by entry: the default table, as captured
reg [15:0] gold [0:53];
// the fan controller's table (de25_hdmi_out entries 54 to 63)
reg [15:0] fan_gold [0:9];
initial begin
	fan_gold[0] = 16'h04_88; fan_gold[1] = 16'h01_3F; fan_gold[2] = 16'h20_3D; fan_gold[3] = 16'h1C_00;
	fan_gold[4] = 16'h21_4D; fan_gold[5] = 16'h25_8A; fan_gold[6] = 16'h24_53; fan_gold[7] = 16'h23_D2;
	fan_gold[8] = 16'h1A_64; fan_gold[9] = 16'h00_79;
end
integer    ng = 0;

`ifndef HDMI_BASE
// ---- the register bus, as sys_top_de25 drives the block's port (one lw_clk cycle per store; reads combinational)
task automatic wr(input [3:0] word, input [31:0] d, input [3:0] b); begin
	@(posedge lw_clk) begin waddr <= {9'h012, 6'd0, word, 2'b00}; wdata <= d; be <= b; write <= 1'b1; end
	@(posedge lw_clk) write <= 1'b0;
end endtask
task automatic rd(input [3:0] word, output [31:0] d); begin
	@(negedge lw_clk) raddr = {9'h012, 6'd0, word, 2'b00};
	#1 d = rdata;
end endtask
localparam [3:0] W_CTL = 4'd8, W_ST = 4'd10;
localparam [31:0] REWALK = 32'h0001_0000, NO_INT = 32'h0002_0000, NO_POLL = 32'h0004_0000;

// HDMI_ST fields
function automatic [3:0] walks_of(input [31:0] s); walks_of = s[31:28]; endfunction
function automatic busy_of(input [31:0] s); busy_of = s[27]; endfunction

// every walk's start and end (init_done's fall and rise), in clk cycles, while wmon is set
reg     wmon = 1'b0;
integer wcy = 0, nws = 0, nwe = 0;
integer ws [0:15], we [0:15];
always @(posedge clk) wcy <= wcy + 1;
always @(negedge init_done) if (wmon && nws < 16) begin ws[nws] = wcy; nws = nws + 1; end
always @(posedge init_done) if (wmon && nwe < 16) begin we[nwe] = wcy; nwe = nwe + 1; end

// until no walk or readback is running or due
task automatic wait_not_busy(output [31:0] s); integer t; begin
	t = 0; rd(W_ST, s);
	while (busy_of(s) && t < 3000) begin #1000; rd(W_ST, s); t = t + 1; end
end endtask

// wait until HDMI_ST shows WALKS == n and BUSY 0 (or time out): the host's recipe
task automatic wait_idle(input [3:0] n, input integer limit_us, output [31:0] s); integer t; begin
	t = 0; rd(W_ST, s);
	while (!(walks_of(s) == n && !busy_of(s)) && t < limit_us) begin #1000; rd(W_ST, s); t = t + 1; end
end endtask

// the model's write log from entry k: one walk, compared with the golden table with entry 38 = ba
task automatic check_walk(input [8*120-1:0] what, input integer k, input [7:0] ba); integer i, bad; begin
	bad = 0;
	if (adv.nw < k + 54) bad = 1000;
	else for (i = 0; i < 54; i = i + 1)
		if (adv.wlog[k + i] !== ((i == 38) ? {8'hBA, ba} : gold[i])) begin
			if (bad == 0) $display("  entry %0d: %04h, expected %04h", i, adv.wlog[k + i], (i == 38) ? {8'hBA, ba} : gold[i]);
			bad = bad + 1;
		end
	chk(what, bad == 0);
end endtask

// a walk's own entry 38, wherever it lies in the log
function automatic [7:0] ba_of_walk(input integer k); ba_of_walk = adv.wlog[k + 38][7:0]; endfunction

// the readbacks: every one 0x42, 0x3E, 0x9E in order, from the model's read log
task automatic check_reads(input [8*120-1:0] what); integer i, bad; begin
	bad = 0;
	for (i = 0; i < adv.nr; i = i + 1)
		if (adv.rlog[i][15:8] !== ((i % 3 == 0) ? 8'h42 : (i % 3 == 1) ? 8'h3E : 8'h9E)) bad = bad + 1;
	chk(what, bad == 0 && adv.nr > 0);
end endtask
`endif

integer wfd = 0, i;
initial begin : main
	reg [31:0] s, s2;
	integer k, n0, w0, t, c0;
	if (!$value$plusargs("wlog=%s", wpath)) wpath = 0;
	if (wpath != 0) wfd = $fopen(wpath, "w");
	adv.regs[8'h42] = 8'h60;   // HPD and monitor sense high
	adv.regs[8'h3E] = 8'h40;   // VIC 16, in bits 7:2
	adv.regs[8'h9E] = 8'h10;   // PLL locked (bit 4)
`ifndef HDMI_BASE
	$readmemh("tb/de25/golden/adv7513_walk.txt", gold);
	for (i = 0; i < 54; i = i + 1) if (gold[i] !== 16'bx) ng = ng + 1;
	if (ng != 54) begin $display("FAIL hdmi_tb: the golden walk has %0d entries, not 54", ng); fails = fails + 1; end
`endif
	repeat (5) @(posedge clk);
	rst = 0; prst = 0;
	@(posedge lw_clk) lw_rst = 0;

`ifdef HDMI_BASE
	wait (init_done === 1'b1);
	elog = 1'b0;   // the walk's last STOP is behind; a module with a readback starts it after init_done
	#20000;
	for (i = 0; i < adv.nw; i = i + 1) $fdisplay(wfd, "%04h", adv.wlog[i]);
	$display("hdmi_tb base: %0d writes, %0d edges, nack %b, %0d protocol errors", adv.nw, nedge, init_nack, adv.perr);
	if (adv.nw != 54 || adv.perr != 0 || init_nack !== 1'b0) begin $display("FAIL hdmi_tb base capture"); fails = fails + 1; end
`else
	// ---- 1. the default: today's table, once, then the readback
	rd(W_CTL, s);  chk("HDMI_CTL reads 0x00000060 from reset", s === 32'h0000_0060);
	rd(W_ST, s);   chk("HDMI_ST reads BUSY (the first walk is due) from reset", busy_of(s) === 1'b1 && walks_of(s) == 0);
	wait_idle(1, 3000, s);
	elog = 1'b0;
	check_walk("the default walk is the golden table, 0xBA = 0x60", 0, 8'h60);
	chk("the default walk: exactly 54 register writes, nothing else written", adv.nw == 54);
	chk("HDMI_ST after the first walk: WALKS 1, VALID, no NACK, not BUSY",
	       walks_of(s) == 1 && s[24] && !s[25] && !s[26] && !busy_of(s));
	chk("HDMI_ST bytes: 0x42 = 0x60, 0x3E = 0x40, 0x9E = 0x10 (PLL locked)", s[23:0] === 24'h10_40_60);
	chk("STATUS: init done, not NACKed", init_done === 1'b1 && init_nack === 1'b0);
	chk("one readback of three registers after the walk", adv.nr == 3);
	if (efd != 0) begin $fclose(efd); efd = 0; end

	// ---- 2. a host sweep step: 0x40 and REWALK in one store
	n0 = adv.nw;
	wr(W_CTL, REWALK | 32'h40, 4'b0101);
	rd(W_ST, s);   chk("HDMI_ST BUSY in the cycle after the REWALK store", busy_of(s) === 1'b1);
	rd(W_CTL, s);  chk("HDMI_CTL reads 0x40, REWALK reads 0", s === 32'h0000_0040);
	k = 0; t = 0;
	while (adv.nw < n0 + 2 && t < 100000) begin rd(W_ST, s); if (!busy_of(s)) k = k + 1; t = t + 1; end
	chk("HDMI_ST BUSY in every cycle from the store until the walk is on the bus", k == 0 && t < 100000);
	chk("HDMI_ST during the walk: not VALID (the bytes predate it), WALKS still 1", !s[24] && walks_of(s) == 1);
	wait_idle(2, 3000, s);
	check_walk("a REWALK with 0x40: the same table, only entry 38 (0xBA) changed", n0, 8'h40);
	chk("HDMI_ST after it: WALKS 2, VALID, not BUSY", walks_of(s) == 2 && s[24] && !busy_of(s));
	chk("one more readback after the second walk", adv.nr == 6);

	// ---- 3. BA alone walks nothing; a later REWALK alone takes it
	n0 = adv.nw;
	wr(W_CTL, 32'h80, 4'b0001);
	#200000;
	chk("a store of BA without REWALK starts no walk", adv.nw == n0);
	wr(W_CTL, REWALK, 4'b0100);
	rd(W_CTL, s);  chk("a REWALK-only store (byte 2) leaves BA at 0x80", s === 32'h0000_0080);
	wait_idle(3, 3000, s);
	check_walk("REWALK alone walks with the BA stored before it (0x80)", n0, 8'h80);

	// ---- 4. back to back during a walk: the running walk keeps its value; one more walk, with the last value
	n0 = adv.nw;
	wr(W_CTL, REWALK | 32'h20, 4'b0101);
	t = 0; while (adv.nw < n0 + 10 && t < 100000) begin #100; t = t + 1; end
	wr(W_CTL, REWALK | 32'hA0, 4'b0101);
	wr(W_CTL, REWALK | 32'hC0, 4'b0101);
	wr(W_CTL, 32'h90, 4'b0001);
	wr(W_CTL, REWALK | 32'h30, 4'b0101);
	wait_idle(5, 6000, s);
	check_walk("requests during a walk: the walk keeps 0x20 at entry 38", n0, 8'h20);
	check_walk("then exactly one more walk, with the last value stored (0x30)", n0 + 54, 8'h30);
	#300000;
	rd(W_ST, s);
	chk("and no third walk (WALKS 5, 108 writes since)", walks_of(s) == 5 && adv.nw == n0 + 108);
	chk("no protocol error so far", adv.perr == 0);

	// ---- 5. a re-plug: INT low until the walk's 0x96 = 0xFF clears it: exactly one walk, after the hold
	#((HOLD_CY + 1000) * 40.69);
	n0 = adv.nw; rd(W_ST, s); w0 = walks_of(s);
	adv.irq = 1'b1;
	wait_idle(w0 + 1, 3000, s);
	chk("a re-plug (INT low) walks the table once", adv.nw == n0 + 54 && adv.irq == 1'b0);
	check_walk("the re-plug walk takes the BA in force (0x30)", n0, 8'h30);
	#((HOLD_CY * 3) * 40.69);
	rd(W_ST, s);
	chk("and only once (INT high again after 0x96)", adv.nw == n0 + 54 && walks_of(s) == w0 + 1);

	// ---- 6. an INT glitch shorter than DEB_CY: no walk
	n0 = adv.nw;
	adv.irq = 1'b1; #((DEB_CY - 10) * 40.69); adv.irq = 1'b0;
	#((HOLD_CY + 5000) * 40.69);
	chk("an INT glitch shorter than the debounce walks nothing", adv.nw == n0);

	// ---- 7. INT held low (stuck): at most one walk per HOLD_CY
	n0 = adv.nw; rd(W_ST, s); w0 = walks_of(s);
	adv.int_stuck = 1'b1; adv.irq = 1'b1;
	#((HOLD_CY * 5) * 40.69);
	adv.int_stuck = 1'b0; adv.irq = 1'b0;
	t = 0; rd(W_ST, s);
	while (busy_of(s) && t < 3000) begin #1000; rd(W_ST, s); t = t + 1; end
	k = (walks_of(s) - w0) & 15;
	$display("  INT held low for 5 hold periods: %0d walks", k);
	chk("INT held low: walks rate-limited (1 to 5 in five hold periods), each a whole table",
	       k >= 1 && k <= 5 && adv.nw == n0 + 54 * k);

	// ---- 8. the periodic readback: a change in 0x9E shows within RD_CY, with no walk
	n0 = adv.nw; k = adv.nr;
	adv.regs[8'h9E] = 8'h00;   // PLL unlocked
	#((RD_CY + 5000) * 40.69);
	rd(W_ST, s);
	chk("the periodic readback shows 0x9E bit 4 low within RD_CY, VALID, no walk",
	       s[20] === 1'b0 && s[24] && adv.nw == n0 && adv.nr >= k + 3);
	adv.regs[8'h9E] = 8'h10;

	// ---- 9. a NACKing chip: the walk and readback end, flagged; nothing hangs; then the chip answers again
	rd(W_ST, s); w0 = walks_of(s); s2 = s;
	adv.nack_all = 1'b1;
	wr(W_CTL, REWALK | 32'h60, 4'b0101);
	wait_idle(w0 + 1, 3000, s);
	chk("a NACKing chip: the walk ends (WALKS + 1, not BUSY)", walks_of(s) == w0 + 1 && !busy_of(s));
	chk("  with WALK_NACK, READ_NACK, not VALID, the bytes kept", s[26] && s[25] && !s[24] && s[23:0] === s2[23:0]);
	chk("  and STATUS init NACKed", init_nack === 1'b1);
	adv.nack_all = 1'b0;
	wr(W_CTL, REWALK | 32'h60, 4'b0101);
	wait_idle(w0 + 2, 3000, s);
	chk("the chip back: WALK_NACK and READ_NACK clear, VALID, init NACKed stays (sticky)",
	       !s[26] && !s[25] && s[24] && s[23:0] === 24'h10_40_60 && init_nack === 1'b1);

	// ---- 10. HDMI_CTL's byte enables and HDMI_ST read-only
	n0 = adv.nw;
	wr(W_CTL, 32'h0001_00F0, 4'b1010);   // bytes 1 and 3 only: neither BA nor REWALK
	rd(W_CTL, s);  chk("a store without byte 0 keeps BA", s === 32'h0000_0060);
	wr(W_ST, 32'hFFFF_FFFF, 4'b1111);
	rd(W_ST, s2);  chk("a store to HDMI_ST changes nothing", s2[23:0] === 24'h10_40_60);
	#200000;
	chk("and starts no walk", adv.nw == n0);

	// ---- 11. HDMI_CTL bits 17 and 18 read back; the other bits of byte 2 and bytes 1 and 3 read 0
	n0 = adv.nw;
	wr(W_CTL, 32'hFFFE_FF00, 4'b1110);   // bits 31:17 and 15:8 set, REWALK (16) clear
	rd(W_CTL, s);  chk("HDMI_CTL: bits 17 and 18 read back, reserved bits read 0, BA kept", s === 32'h0006_0060);
	wr(W_CTL, 32'h0, 4'b0100);
	rd(W_CTL, s);  chk("a store of 0 to byte 2 clears bits 17 and 18", s === 32'h0000_0060);
	chk("neither store walks", adv.nw == n0);

	// ---- 12. bit 17 (no INT walks): INT held low walks nothing; cleared, one walk per rate-limit period
	wr(W_CTL, NO_INT, 4'b0100);
	#5000;
	n0 = adv.nw; k = adv.nr;
	adv.int_stuck = 1'b1; adv.irq = 1'b1;
	#((HOLD_CY * 5) * 40.69);
	chk("bit 17 set, INT held low for five hold periods: no walk", adv.nw == n0);
	chk("  and the periodic readback goes on (bit 18 clear)", adv.nr >= k + 6);
	nws = 0; nwe = 0; wmon = 1'b1; c0 = wcy;
	wr(W_CTL, 32'h0, 4'b0100);
	#((HOLD_CY * 3 + 30000) * 40.69);
	adv.int_stuck = 1'b0; adv.irq = 1'b0;
	wait_not_busy(s);
	wmon = 1'b0;
	k = 0;
	for (i = 0; i + 1 < nws && i < nwe; i = i + 1) begin
		$display("  INT low, bit 17 clear: walk %0d ends, the next starts %0d clk cycles later", i, ws[i + 1] - we[i]);
		if (ws[i + 1] - we[i] < HOLD_CY || ws[i + 1] - we[i] > HOLD_CY + 4) k = k + 1;
	end
	chk("bit 17 cleared with INT held low: a walk at once, then one per rate-limit period (HOLD_CY after the last)",
	       nws >= 3 && nwe == nws && ws[0] - c0 < 200 && k == 0 && adv.nw == n0 + 54 * nws);

	// ---- 13. bit 18 (no periodic readback): exactly one readback after a walk, none otherwise
	wr(W_CTL, NO_POLL, 4'b0100);
	#200000;
	k = adv.nr;
	#((RD_CY * 3) * 40.69);
	chk("bit 18 set: no readback in three readback periods", adv.nr == k);
	rd(W_ST, s); w0 = walks_of(s);
	wr(W_CTL, REWALK | NO_POLL, 4'b0100);
	wait_idle(w0 + 1, 3000, s);
	chk("bit 18 set: a walk, then exactly one readback (HDMI_ST VALID, its bytes)",
	       adv.nr == k + 3 && s[24] && s[23:0] === 24'h10_40_60);
	#((RD_CY * 3) * 40.69);
	chk("  and none after it", adv.nr == k + 3);

	// ---- 14. either bit set mid-walk or mid-readback: the transfer in progress completes, well formed
	wr(W_CTL, 32'h0, 4'b0100);   // both clear: a readback is due at once (RD_CY has passed)
	#200000;
	n0 = adv.nw; k = adv.nr; rd(W_ST, s); w0 = walks_of(s);
	wr(W_CTL, REWALK, 4'b0100);
	t = 0; while (adv.nw < n0 + 20 && t < 100000) begin #100; t = t + 1; end
	wr(W_CTL, NO_INT | NO_POLL, 4'b0100);
	chk("bits 17 and 18 stored mid-walk (20 of 54 entries written)", adv.nw > n0 && adv.nw < n0 + 54);
	wait_idle(w0 + 1, 3000, s);
	check_walk("  the walk completes: the golden table, 0xBA = 0x60", n0, 8'h60);
	chk("  then its one readback, VALID", adv.nr == k + 3 && s[24] && s[23:0] === 24'h10_40_60);
	k = adv.nr;
	wr(W_CTL, 32'h0, 4'b0100);   // the next readback RD_CY after that one
	t = 0; while (adv.nr < k + 1 && t < 100000) begin #50; t = t + 1; end
	wr(W_CTL, NO_POLL, 4'b0100);
	chk("bit 18 stored mid-readback (its first register being read)", adv.nr > k && adv.nr < k + 3);
	#200000;
	chk("  the readback completes, all three registers", adv.nr == k + 3);
	#((RD_CY * 2) * 40.69);
	chk("  and no other follows", adv.nr == k + 3);
	chk("no protocol error after rows 11 to 14", adv.perr == 0);

	// ---- 15. the state outside the encoding (7, unreachable; forced here) returns to idle, the bus released
	wait_not_busy(s);
	n0 = adv.nw;
	@(negedge clk) dut.st = 3'd7;
	#(20 * 40.69);
	chk("state 7 returns to idle within a quarter-bit, SCL and SDA released",
	       dut.st === 3'd5 && scl === 1'b1 && sda === 1'b1);
	rd(W_ST, s); w0 = walks_of(s);
	wr(W_CTL, REWALK | NO_POLL, 4'b0100);
	wait_idle(w0 + 1, 3000, s);
	check_walk("  and the next walk is the golden table", n0, 8'h60);
	wr(W_CTL, 32'h0, 4'b0100);

	// ---- 16. the fan controller: its table once, on the first walk after rst, in order, CONF1 last; no NACK
	chk("the fan controller got exactly its 10 writes, all on the first walk", fanc.nw == 10);
	k = 0;
	for (i = 0; i < 10; i = i + 1) if (fanc.wlog[i] !== fan_gold[i]) k = k + 1;
	chk("  the fan table in order, CONF1 (0x00 = 0x79) last", k == 0 && fanc.wlog[9] === 16'h00_79);
	rd(4'd9, s);
	chk("  STATUS bit 9 (fan NACKed) reads 0, fan_nack 0", s[9] === 1'b0 && fan_nack === 1'b0);
	chk("  and the fan model saw no protocol error", fanc.perr == 0);

	// ---- 17. no fan controller: after rst the walk ends, STATUS bit 9 set; the HDMI side unaffected
	fanc.nack_all = 1'b1;
	n0 = adv.nw;
	rst = 1; lw_rst = 1; repeat (5) @(posedge clk); rst = 0; @(posedge lw_clk) lw_rst = 0;
	wait_idle(1, 3000, s);
	check_walk("a missing fan controller: the HDMI table still walked whole, 0xBA = 0x60", n0, 8'h60);
	rd(4'd9, s2);
	chk("  STATUS bit 9 set, init NACKed (8) clear; HDMI_ST WALK NACK clear, VALID",
	       s2[9] === 1'b1 && s2[8] === 1'b0 && !s[26] && s[24] && fan_nack === 1'b1 && init_nack === 1'b0);
	n0 = adv.nw;
	wr(W_CTL, REWALK | 32'h60, 4'b0101);
	wait_idle(2, 3000, s);
	chk("  a later walk writes the ADV7513 alone (54 writes), STATUS bit 9 stays (sticky)",
	       adv.nw == n0 + 54 && fan_nack === 1'b1 && fanc.nw == 10);

	// ---- 18. the fan controller back: the next rst writes its table again and clears bit 9
	fanc.nack_all = 1'b0;
	rst = 1; lw_rst = 1; repeat (5) @(posedge clk); rst = 0; @(posedge lw_clk) lw_rst = 0;
	wait_idle(1, 3000, s);
	k = 0;
	for (i = 0; i < 10; i = i + 1) if (fanc.wlog[10 + i] !== fan_gold[i]) k = k + 1;
	rd(4'd9, s2);
	chk("after rst with the fan controller answering: its table again, STATUS bit 9 clear",
	       fanc.nw == 20 && k == 0 && s2[9] === 1'b0 && fan_nack === 1'b0);
	chk("no protocol error on either model in rows 16 to 18", adv.perr == 0 && fanc.perr == 0);

	// ---- the protocol, all run long
	check_reads("every readback reads 0x42, 0x3E, 0x9E in order");
	chk("the ADV7513 model saw no protocol error (repeated START, NACK of the read byte, whole bytes)",
	       adv.perr == 0);
	if (wfd != 0) begin
		for (i = 0; i < 54; i = i + 1) $fdisplay(wfd, "%04h", adv.wlog[i]);
	end
`endif
	if (wfd != 0) $fclose(wfd);
	if (efd != 0) $fclose(efd);
	if (fails == 0) $display("PASS hdmi_tb (%0d register writes, %0d reads, %0d protocol errors)", adv.nw, adv.nr, adv.perr);
	else $display("FAIL hdmi_tb: %0d", fails);
	$finish;
end

initial begin #200_000_000; $display("FAIL hdmi_tb: timeout"); $finish; end

endmodule
`default_nettype wire
