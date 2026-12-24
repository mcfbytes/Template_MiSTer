# Owed: the serial port (`MISTER_DE25_UART`, `docs/DE25-UART.md`)

Written without a simulator, Quartus or a board. **Nothing here has been compiled or run**, except where a line says so.
On a shared machine put each command behind its job limiter. The simulations need Icarus Verilog 12 or later, or docker
and `DE25_TB_IMAGE`.

New files, complete: `sys/de25/de25_uart.sv`, `tb/de25/uart_tb.sv`, `uart.sh`, `uart_faults.txt`, `docs/DE25-UART.md`.
Two patches wait: the shell's below, and `tb/de25/OWED-uart-linux.patch` for Buildroot_MiSTer. No file the DE10 build reads
is changed, so `tb/de25/de10_same.allow` needs no entry.

## 1. The patch to the shell

`git apply tb/de25/OWED-uart.md` takes it from this file (checked at 152b982). Until then the module is in no file list. On
`de25-ddr-start` only the comment hunk of `tb/de25/top.sh` conflicts: use `--3way`, or add `u50` to the list there by hand.

**Numbers it takes:** LW page `0x1_8000`, `SHELL_CAPS` bit **10** and `f2h_irq[22]`. The design said bit 9; the clock-rate
lane's design proposes bit 9 and page `0x1_5000` too, so this one moved. Whoever merges settles it: `de25_map.vh`,
`top_tb.sv`, the Linux patch and `docs/DE25-UART.md` name it.

It also ties `UART_CTS` and `UART_DSR` to 1 without the macro. That is the framework audit's item C24, right for every core.
If C24 has landed by itself, keep this patch's three `emu` lines.

```diff
diff --git a/de25/de25.qip b/de25/de25.qip
index cfaec7b..b3f2734 100644
--- a/de25/de25.qip
+++ b/de25/de25.qip
@@ -30,6 +30,8 @@ set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) .
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_i2c_guard.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_i2c_tguard.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_fcount.sv ]
+# the core's serial port: instantiated only under MISTER_DE25_UART
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_uart.sv ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/de25/de25_map.vh ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/de25/de25_si5332.vh ]
 # sys/de25's files include "de25_map.vh" and "de25_si5332.vh" by their bare names
diff --git a/sys/de25/de25_map.vh b/sys/de25/de25_map.vh
index a1b8337..6a0a063 100644
--- a/sys/de25/de25_map.vh
+++ b/sys/de25/de25_map.vh
@@ -85,6 +85,8 @@
 // PCLK: the page DE25_PCLK_PAGE (route A's pll_pix, vsync_adjust=2); SI5332: its Si5332 words (docs/DE25-VIDEO-INTERFACE.md)
 `define DE25_CAP_PCLK           7
 `define DE25_CAP_SI5332         8
+// UART: the page DE25_UART_PAGE is de25_uart's (MISTER_DE25_UART, docs/DE25-UART.md)
+`define DE25_CAP_UART           10
 
 // SHELL_STAT bits: {27'd0, cram_fail, cram_ready, released, ddr_idle, 1'b0}; released is RELEASE as stage 2 sees
 // it, never the gate enable. CRAM_READY: the fabric-side memory serves (calibrated, the fabric released). CRAM_FAIL:
@@ -125,6 +127,9 @@
 `endif
 // bench (MISTER_DE25_LP4B_PROBE): de25_lp4b_probe's page
 `define DE25_LP4B_PAGE          9'h014
+// the core's serial port (MISTER_DE25_UART), LW 0x1_8000: reads below offset 0x800 change its state
+`define DE25_UART_BASE          21'h01_8000
+`define DE25_UART_PAGE          9'h018
 
 // The scan-out block's two ADV7513 words (with SHELL_CAPS bit DE25_CAP_HDMI_CTL; byte offsets in its page).
 // HDMI_CTL, R/W, reset 0x00000060: 7:0 the value written to the ADV7513's register 0xBA (input clock delay) by every
diff --git a/sys/de25/sys_top_de25.sv b/sys/de25/sys_top_de25.sv
index 616d434..d6e0239 100644
--- a/sys/de25/sys_top_de25.sv
+++ b/sys/de25/sys_top_de25.sv
@@ -1269,6 +1269,18 @@ wire [31:0] win_rdata;
 wire        win_write, win_wburst;   // lw_gp: the firewall's stores outside the shell page, while released
 wire [31:0] sysw_rdata;              // lw_sys_window's word
 wire        sysw_write, sysw_wburst; // the stores lw_sys_window takes
+// MISTER_DE25_UART: page 0x1_8000 is de25_uart's (docs/DE25-UART.md), in front of every other page's word
+wire        uart_rsel, uart_wsel, uart_irq;
+wire [31:0] uart_rdata;
+`ifdef MISTER_DE25_UART
+localparam [31:0] DE25_CAP_SER = 32'd1 << `DE25_CAP_UART;
+`else
+localparam [31:0] DE25_CAP_SER = 32'd0;
+assign uart_rsel  = 1'b0;
+assign uart_wsel  = 1'b0;
+assign uart_irq   = 1'b0;
+assign uart_rdata = 32'd0;
+`endif
 
 // Stage 2's side of lw_gp's port (DESIGN.md 2.4, "Who decodes what"): page 0x1_2000 (DE25_FB_PAGE) is the scan-out
 // block, under MISTER_DE25_VIDEO; everything else is lw_sys_window's. Without the macro the page is the window's,
@@ -1510,14 +1522,14 @@ hps_lw_bridge_a5 hps_lw_bridge
 	.lw_wburst(lw_wburst)
 );
 
-lw_gp #(.CAPS(DE25_CAPS)) lw_gp
+lw_gp #(.CAPS(DE25_CAPS | DE25_CAP_SER)) lw_gp
 (
 	.clk(clk_br),
 	.rst(rst_br),
 	.lw_hrst(lw_hrst),
 	.lw_raddr(lw_raddr),
 	.bus_rdata(lw_rdata),
-	.win_rdata(win_rdata),
+	.win_rdata(uart_rsel ? uart_rdata : win_rdata),
 	.lw_waddr(lw_waddr),
 	.lw_write(lw_write),
 	.lw_wburst(lw_wburst),
@@ -1696,10 +1708,10 @@ lw_sys_window #(
 	.lw_raddr(lw_raddr),
 	.lw_rdata(sysw_rdata),
 	.lw_waddr(lw_waddr),
-	.lw_write(sysw_write),
+	.lw_write(sysw_write & ~uart_wsel),
 	.lw_wdata(lw_wdata),
 	.lw_be(lw_be),
-	.lw_wburst(sysw_wburst),
+	.lw_wburst(sysw_wburst & ~uart_wsel),
 	.lw_hrst(lw_hrst | rst_lw),          // the HPS's reset, or stage 2's: the window starts from its reset state
 	.lw_freed(lw_freed),
 	.lw_idv(lw_idv),
@@ -2147,10 +2159,11 @@ assign osd_byte = lw_osd_byte;
 // [0] the HDMI vsync, as on the DE10. With MISTER_OCRAM, [11] the OCRAM EVT ring's line (framework ordinal 4) and
 // [12] the download ring's mark line (ordinal 5; 0 without MISTER_OCRAM_FIO), the DE10's bits. f2h_irq[N] is GIC
 // SPI 17+N on this board by the DTS (unverified on a board): 28 and 29 here, where the DE10's are 51 and 52.
+// [22], ordinal 15: de25_uart's line (0 without MISTER_DE25_UART).
 `ifdef MISTER_OCRAM
-assign f2h_irq = {51'd0, ocram_mline, ocram_line, lw_lines, 6'd0, video_sync, hdmi_tx_vs};
+assign f2h_irq = {51'd0, ocram_mline, ocram_line, lw_lines, 6'd0, video_sync, hdmi_tx_vs} | {41'd0, uart_irq, 22'd0};
 `else
-assign f2h_irq = {53'd0, lw_lines, 6'd0, video_sync, hdmi_tx_vs};
+assign f2h_irq = {53'd0, lw_lines, 6'd0, video_sync, hdmi_tx_vs} | {41'd0, uart_irq, 22'd0};
 `endif
 
 ///////////////////////////  VIDEO: the sync fix and video_sync, both builds  ///////////////////////////
@@ -3297,6 +3310,37 @@ wire        VGA_DISABLE;
 wire  [3:0] adc_bus;             // no ADC on this board: the core's ADC_BUS reaches no pin
 wire        SD_CS, SD_CLK, SD_MOSI;
 wire        uart_rts, uart_txd, uart_dsr;
+wire        uart_cts_n, uart_rxd, uart_dsr_n;   // to the core; without the lane idle: no modem, no data
+`ifdef MISTER_DE25_UART
+de25_uart #(.PAGE(`DE25_UART_PAGE)) uart
+(
+	.clk(clk_lw),
+	.rst(rst_lw),
+	.released(released),
+	.ar_hs(h2f_lw_arvalid & h2f_lw_arready),
+	.arlen(h2f_lw_arlen),
+	.araddr(h2f_lw_araddr),
+	.raddr(lw_raddr),
+	.rsel(uart_rsel),
+	.rdata(uart_rdata),
+	.waddr(lw_waddr),
+	.wsel(uart_wsel),
+	.write(win_write),
+	.wdata(lw_wdata),
+	.be(lw_be),
+	.irq(uart_irq),
+	.core_txd(uart_txd),
+	.core_rts(uart_rts),
+	.core_dtr(uart_dsr),
+	.core_rxd(uart_rxd),
+	.core_cts(uart_cts_n),
+	.core_dsr(uart_dsr_n)
+);
+`else
+assign uart_cts_n = 1'b1;
+assign uart_rxd   = 1'b1;
+assign uart_dsr_n = 1'b1;
+`endif
 wire  [6:0] user_out;
 // the on-board SDRAM: the core's ports are the pins; chip 1's select is the complement of chip 0's
 assign SDRAM_nCS2 = ~SDRAM_nCS;
@@ -3440,13 +3484,13 @@ emu emu
 	.SD_CS(SD_CS),
 	.SD_CD(1'b1),
 
-	// no HPS UART to the core on this board: the lines idle
-	.UART_CTS(1'b0),
+	// the serial lane (MISTER_DE25_UART), else idle lines: RTS and DTR of the host not asserted
+	.UART_CTS(uart_cts_n),
 	.UART_RTS(uart_rts),
-	.UART_RXD(1'b1),
+	.UART_RXD(uart_rxd),
 	.UART_TXD(uart_txd),
 	.UART_DTR(uart_dsr),
-	.UART_DSR(1'b0),
+	.UART_DSR(uart_dsr_n),
 
 	// no user port on this board: every line reads released (high)
 	.USER_OUT(user_out),
diff --git a/tb/de25/parity.allow b/tb/de25/parity.allow
index dc118aa..cd765fe 100644
--- a/tb/de25/parity.allow
+++ b/tb/de25/parity.allow
@@ -40,3 +40,4 @@
 -|MISTER_DE25_DDRAM2_AP|macro|DE25 only: the LPDDR4B closes the row after a one-line read
 -|MISTER_DE25_DDRAM_LL|macro|DE25 only: ddr_ll on the HPS's DDR
 -|MISTER_DE25_LP4B_PROBE|macro|DE25 only: the LPDDR4B probe
+-|MISTER_DE25_UART|macro|DE25 only: the UART_* pins on a soft 16550; the DE10 has the HPS's UART there
diff --git a/tb/de25/top.sh b/tb/de25/top.sh
index 1546fc9..baeebfd 100755
--- a/tb/de25/top.sh
+++ b/tb/de25/top.sh
@@ -3,6 +3,7 @@
 # The DE25-Nano top-level arm (tb/de25/top_tb.sv): de25_top with the Template's emu against a bench HPS.
 #   x50   the bridge clock at 50 MHz, the shell's registers and every reset cell starting at X (DE25_TB_XSTART)
 #   x100  the same at 100 MHz (the clocks are 50 MHz by the board manual; Altera's baseline says 100)
+#   u50   x50 with MISTER_DE25_UART: the page, CAPS bit 10, f2h_irq[22] and a byte in loopback (docs/DE25-UART.md)
 #   z50   50 MHz with the reset cells and the stage-2 gate's enable starting at 0 (DE25_TB_RS0), the rest at X:
 #         with x50, no reset rests on a flop's power-up value while its clock is stopped
 #   i50   50 MHz with the declaration initial values, as Quartus builds it
@@ -44,7 +45,7 @@
 # usage: tb/de25/top.sh [F]
 # env:   DE25_TB_OUT    logs and build products (default tb/out/de25), relative to the repository or absolute; a
 #                       directory outside the repository is mounted into the container as itself
-#        DE25_TB_RUNS   which top_tb runs (default: x50 x100 z50 i50 v50 v100 o50 o100). It selects top_tb runs
+#        DE25_TB_RUNS   which top_tb runs (default: x50 x100 z50 i50 u50 v50 v100 o50 o100). It selects top_tb runs
 #                       only: the hdmi, same16754, lint and legacy steps still run, and need iverilog and verilator
 #        DE25_TB_SEED   the seed of the bench HPS's random waits (+bfm_seed, default 1)
 #        DE25_TB_IMAGE  an image with Icarus Verilog >= 12 and verilator, when the host has none (docker run)
@@ -198,7 +199,7 @@ PYEOF
 SRC="tb/de25/top_tb.sv tb/de25/hps_subsys_bfm.sv tb/de25/de25_stubs.sv de25/de25_top.sv sys/de25/sys_top_de25.sv
  sys/de25/de25_rst_sync.sv sys/de25/de25_fb_regs.sv
  sys/de25/hps_lw_bridge_a5.sv sys/de25/axi4_answer_all.sv sys/de25/lw_gp.sv sys/lw_cdc.sv sys/lw_sys_window.sv
- sys/lw_pad.sv sys/lw_evt.sv sys/lw_sector.sv sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv sys/hps_io.sv
+ sys/de25/de25_uart.sv sys/lw_pad.sv sys/lw_evt.sv sys/lw_sector.sv sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv sys/hps_io.sv
  Template.sv rtl/lfsr.v rtl/mycore.v de25/rtl/pll.sv tb/de25/adv7513_model.sv"
 # HDMI_TX_CLK's phase as de25/ip/make-ip.sh makes pll_pix: the stub delays its outclk_1 by it, the v arms expect it
 TXPS=$(sed -n 's/^PIX_TX_PS=\([0-9][0-9]*\)$/\1/p' de25/ip/make-ip.sh)
@@ -303,6 +304,7 @@ arg() {   # the run of a name: half_ps defines
 	case $1 in
 		x50) echo "10000 -DDE25_TB_XSTART";;
 		x100) echo "5000 -DDE25_TB_XSTART";;
+		u50) echo "10000 -DDE25_TB_XSTART -DMISTER_DE25_UART=1";;
 		z50) echo "10000 -DDE25_TB_XSTART -DDE25_TB_RS0";;
 		i50) echo "10000";;
 		v50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO";;
@@ -401,7 +403,7 @@ if [ "$ARM" = F ]; then
 	exit 0
 fi
 
-for rn in ${DE25_TB_RUNS:-x50 x100 z50 i50 v50 v100 o50 o100}; do
+for rn in ${DE25_TB_RUNS:-x50 x100 z50 i50 u50 v50 v100 o50 o100}; do
 	set -- $(arg "$rn")
 	hp=$1; shift
 	XSRC=; case $rn in v*) XSRC=$VSRC;; o*) XSRC="$VSRC $OSRC";; esac
@@ -415,9 +417,10 @@ LSRC="sys/de25/de25_lp4b.sv sys/de25/de25_vbuf_route.sv sys/de25/de25_h2f_ram.sv
  tb/de25/lp4b_emif_stub.sv"
 if command -v verilator >/dev/null; then
 	vsl=$(echo "$VSRC" | sed "s|$O/osd_tb.v|sys/osd.v|")
-	for v in plain video ocram up ddram2 ddram2cpu ddram2fb ddrll ddrllfb ddrllfast lp4bprobe fb fullhres; do
+	for v in plain uart video ocram up ddram2 ddram2cpu ddram2fb ddrll ddrllfb ddrllfast lp4bprobe fb fullhres; do
 		case $v in
 			plain) vd=; vs=;;
+			uart) vd=-DMISTER_DE25_UART=1; vs=sys/de25/de25_uart.sv;;
 			video) vd=$VIDEO; vs=$vsl;;
 			up) vd="$VIDEO -DMISTER_DE25_UP=1"; vs=$vsl;;
 			ocram) vd="$VIDEO $OCRAM_ALL"; vs="$vsl $OSRC";;
diff --git a/tb/de25/top_tb.sv b/tb/de25/top_tb.sv
index fd34ab0..47bab20 100644
--- a/tb/de25/top_tb.sv
+++ b/tb/de25/top_tb.sv
@@ -934,12 +934,45 @@ always @(posedge dut.clk_br) if (dut.rst_br === 1'b0) begin
 	if (dut.sys_top.lw_idle_w === 1'b0) gpi24_busy = gpi24_busy + 1;
 end
 
+// the serial page (docs/DE25-UART.md): present or absent, the core's idle pins, and with the macro a byte in loopback
+localparam [28:0] SER = 29'h1_8000;
+task automatic uart_page;
+	reg [31:0] d;
+	begin
+		rd(CAPS, d);
+		expect1("the core's UART_RXD, CTS and DSR idle high", &{dut.sys_top.uart_rxd, dut.sys_top.uart_cts_n, dut.sys_top.uart_dsr_n}, 1'b1);
+`ifdef MISTER_DE25_UART
+		expect1("SHELL_CAPS bit 10 (the serial port)", d[10], 1'b1);
+		rd(SER + 'h800, d); expect32("the serial page's ID", d, 32'h5452_4155);
+		wr(SER + 'h01C, 32'h5A); rd(SER + 'h01C, d); expect32("SCR", d, 32'h5A);
+		wr(SER + 'h00C, 32'h83); wr(SER + 'h000, 32'd1); wr(SER + 'h004, 32'd0); wr(SER + 'h00C, 32'h03);   // D 1, 8N1
+		wr(SER + 'h008, 32'h07); wr(SER + 'h010, 32'h10); wr(SER + 'h004, 32'h01);   // FIFOs on, loopback, receive interrupt
+		rd(SER + 'h018, d);
+		expect1("f2h_irq[22] before the byte", dut.f2h_irq[22], 1'b0);
+		wr(SER + 'h000, 32'hC5);
+		repeat (120) @(posedge CLOCK2_50);
+		expect1("f2h_irq[22] with the byte received", dut.f2h_irq[22], 1'b1);
+		rd(SER + 'h000, d); expect32("the byte in loopback", d, 32'hC5);
+		rd(SER + 'h014, d); expect32("LSR after it", d, 32'h60);
+		expect1("f2h_irq[22] after the read", dut.f2h_irq[22], 1'b0);
+		rd(SER + 'h800 + (29'd1 << 21), d); expect32("2 MiB above the page", d, 32'hDEADBEEF);
+`else
+		expect1("SHELL_CAPS bit 10 (no serial port)", d[10], 1'b0);
+		rd(SER + 'h800, d); expect32("the serial page, not built", d, 32'hDEADBEEF);
+`endif
+	end
+endtask
+
 // the f2h_irq map, the DE10's: bit 0 the HDMI vsync, bit 1 video_sync, bits 8..10 the LW lines
 task irq_map;   // static: a procedural force may not name an automatic variable
 	begin
 		force dut.sys_top.hdmi_tx_vs = 1'b0;
 		force dut.sys_top.video_sync = 1'b0;
 		force dut.sys_top.lw_lines = 3'd0;
+`ifdef MISTER_DE25_UART
+		force dut.sys_top.uart_irq = 1'b1; #1; irq_is("the serial port", 64'h40_0000);
+		force dut.sys_top.uart_irq = 1'b0;
+`endif
 `ifdef MISTER_OCRAM
 		force dut.sys_top.ocram_line = 1'b0;
 		force dut.sys_top.ocram_mline = 1'b0;
@@ -959,6 +992,9 @@ task irq_map;   // static: a procedural force may not name an automatic variable
 		force dut.sys_top.ocram_mline = 1'b1; #1; irq_is("the OCRAM mark line", 64'h1000);
 		release dut.sys_top.ocram_line;
 		release dut.sys_top.ocram_mline;
+`endif
+`ifdef MISTER_DE25_UART
+		release dut.sys_top.uart_irq;
 `endif
 		release dut.sys_top.hdmi_tx_vs;
 		release dut.sys_top.video_sync;
@@ -1220,6 +1256,8 @@ initial begin
 	wait (xdone === 1'b1);
 	if (xbad) fails = fails + xbad; else $display("  ok every shell register (%0d) left X at its reset", xn);
 
+	uart_page;
+
 	// 5, 7
 	io_view_and_conf_str("");
 
```

After it, by hand, in files that change a lot now:

| File | Change |
|---|---|
| `docs/DE25.md` | the macro in the table ("`MISTER_DE25_UART`: the core's `UART_*` pins as `/dev/ttyS1`; sets `SHELL_CAPS` bit 10; [DE25-UART.md](DE25-UART.md)"); bit 10 in SHELL_CAPS; page `0x1_8000` in the map, with "reads change its state"; the HPS UART out of "What a core does not get" when the macro is set |
| `docs/LW_BRIDGE.md` | ordinal 15, `f2h_irq[22]`: the DE25's serial port |
| `tb/de25/all.sh` | `one uart tb/de25/uart.sh` in quick, `one uart_F tb/de25/uart.sh F` in full |
| `de25/tools/port-check.py --pre` | an info line when `emu`'s `CONF_STR` has `UART` or `MIDI` in its first field and the qsf lacks the macro, and the reverse |

## 2. Runs owed

| Command | Expected |
|---|---|
| `sh tb/de25/uart.sh T` | 6 lines `ok ... 17 tests` (plain and with the synchronisers' delay model, 3 seeds each), then `PASS`. "exact" has a frame at 110 baud, 3.2 million clocks, and one received at D = 0, 3.6 million. The whole run is estimated at 190 ms of the bench's limit of 400 |
| `sh tb/de25/uart.sh F` | `ok`, red, for each of the 33 faults |
| `sh tb/de25/static.sh` | `PASS`. Run here with the patch in: 10,712 checks, 0 failures |
| `sh tb/de25/top.sh` | the new run `u50` and lint `uart` pass; the others as before, with "no serial port" lines |
| `sh tb/de25/top.sh F`, `sh tb/de25/parity.sh`, `sh tb/de25/de10_same.sh`, `sh tb/static.sh` | as before |
| `de25/tools/lint-a5.sh --strict` | as before: no initial value sits inside an always block |

**Quartus**, one core with the macro and without: the real size (estimate 200 to 280 ALMs, 2 M20K); both RAMs as M20K; the
LW read path, which has one more multiplexer; `pin_sync` among the cells `de25_lw.sdc` finds. No new SDC line is expected.

**Linux**: apply the second patch, build the kernel module and the device tree, `make check` of the repository. Then on the
board attach and detach 1,000 times with a reader and a writer open, and load a core while `pppd` holds the port.

**The detach with output unsent** (the module's `de25_serial_stop_drain`, traced in 7.4, not compiled). A core that keeps
`UART_RTS` off; `stty -F /dev/ttyS1 2400 crtscts`; a program writes 4 KiB and is killed with KILL; at once write `0` to
`serial`, and in a second run a core's name to `load`. Expected: the `0` returns within 0.5 s, and the load takes as long as
without the program. Again without `crtscts` at 1200 baud, and with the program alive. Then attach and read
`/sys/class/tty/ttyS1/closing_wait`: 3000 as before.
The test must fail (up to 30 s) with the call of `de25_serial_stop_drain` taken out.

**Board, in this order:**

1. A core with the macro; `echo 1 > /sys/class/misc/de25-fpga-load/serial`; set loopback with `TIOCMSET` (`TIOCM_LOOP`);
   send; the line's count in `/proc/interrupts` rises. This confirms SPI 39.
2. Loopback at each rate of the cores (110 to 3125000), 10 MB at the fast ones: no error, no byte lost.
3. The time of one LW read and one LW write. They replace the assumed figures in the document.
4. 1,000,000 pairs of an SCR store and an SCR read: each read returns its store. Needs a test program that maps the page,
   with the port detached.
5. **One way only, host to core, 20 MB at 3.125 Mbaud**: no "nobody cared" or "Disabling IRQ" in the kernel's log.
6. Twenty core loads with MidiLink, PPP and a console running.
7. NES or Minimig with MIDI into FluidSynth; then modem mode; then PPP with ao486.
8. 3.125 Mbaud both ways (StudioII, or ao486's turbo mode): bytes lost and CPU load.

## 3. What differs from the design, and why

| Design | Now | Reason |
|---|---|---|
| `altr,16550-FIFO128`, transmit watermark registers AFR and TX_LOW | `ns16550a` with `fifo-size` 128, no watermark | that type's interrupt handler reports every transmit-only interrupt as unhandled; the kernel would disable the line after 100,000. Read in 7.4: `serial8250_tx_threshold_handle_irq`, `serial8250_interrupt`, `note_interrupt` |
| status reads clear their bits | they clear only what they returned | the read word is one clock old: an overrun or a line change in that clock would have been lost |
| RTS falls away at the trigger | at 96 bytes | at trigger 1 (MIDI, and every rate below 2400) the core would stop after each byte |
| LSR bit 7 with any error | only with the FIFOs on | LSR can then not read `0xFF` at an open, where the driver takes it for "no UART" |
| DTR returns as DSR and DCD in loopback, MCR 3:2 stored only | OUT1 as RI, OUT2 as DCD | a 16550's own loopback |
| 16-bit count of lost bytes | 8 bits, stops at 255 | smaller |
| `tb/static.sh` needs a rule for line 22 | it does not | that script reads the DE10's top. `top_tb` checks this board's lines, and the patch adds this one |
| `SHELL_CAPS` bit 9 | bit 10 | proposed twice |
| the detach is a plain removal of the device | it drops unsent output first | the last close waits up to 30 s with the lock the hangup needs, and the load would wait with it |
| `rx_trig_bytes` 1 and 64 | `1` and `8` | the names of a plain 16550A for the same two codes |

## 4. Traces by hand

- **Bit length.** `tx_tmr` is loaded with 8D - 1 and the next bit is taken at 0: 8D clocks. The next character is loaded in
  the last clock of the stop bit, so frames follow each other without a gap.
- **D = 0.** `bit_n` wraps to 524287, 8 x 65536 clocks; `half_n` is its upper 18 bits, 262143, 4 x 65536. For every other D
  that is (8D - 1) / 2 rounded down, 4D - 1.
- **Sampling.** The start edge is seen in clock t, checked at t + 4D, bit k sampled at t + 4D + 8D(k + 1): its middle.
- **RBR.** `rd_q` in clock t takes the word and the FIFO steps. `rx_q` has the next byte at t + 2 and LSR shows it at t + 3,
  the earliest clock of the next read.
- **A byte into an empty FIFO.** Written in clock t, in `rx_q` and counted at t + 2, in LSR and RBR at t + 3, together.
- **A byte stored.** `tx_cnt` counts it at t + 1, LSR and IIR show it at t + 2; a read after the store's answer is at t + 3.
- **THRE test of the driver.** IER 0 to 2 with an empty FIFO sets the cause; IIR reports and clears it; IER 0, then 2, sets
  it again. Both reads say "pending", so the driver does not start its timer.
- **A detach during a close** (7.4). The closer holds `tty_lock` in `tty_wait_until_sent`: first for the buffer, which
  `tty_driver_flush_buffer` empties, waking it; then in `uart_wait_until_sent` for the chip, which returns when the tty
  has `TTY_IO_ERROR`. With `CRTSCTS` that second wait has the full 30 s too, so the flush alone is not enough. Only the last
  close waits, so no other writer can refill the buffer. A close that starts later finds `closing_wait` at "none". The
  hangup then gets the lock. The next open clears `TTY_IO_ERROR`, and the detach puts `closing_wait` back.
- **Overfill.** The driver writes 128 bytes only when LSR.THRE is 1, which is "FIFO empty". So no byte can be dropped.

A text check of this branch counted `begin`/`end`, `case` and brackets, and showed that each of the 33 faults changes one line.
