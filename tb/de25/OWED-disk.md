<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: the disk lane (`MISTER_OCRAM_DISK`)

What it is: [docs/DE25-DISK.md](../../docs/DE25-DISK.md).

**No simulator, lint, elaboration, docker, Quartus or board run has been made.** The RTL and the bench were only read and
traced by hand; neither has ever been compiled. Expect the first compile to find mistakes, in the bench too.

Run on the host (text checks only), 2026-12-24:

| check | result |
|---|---|
| `tb/de25/disk.sh ports`: port list against `sys/hps_io.sv`, patch applies, each fault changes its files | passes; a planted width change was caught |
| `tb/de25/static.sh`, `de25/tools/lint-a5.sh --allow-missing`, without and with the patch | pass. Neither builds with this macro |
| `sys/hps_io.sv` and the patched files with the macro off, against 152b982, token by token, for sets of tier macros | equal |

## 1. The patch, to apply first

Until it is applied the four files of the lane are not connected and not in `de25.qip`: **a build with the macro fails**
(`hps_io` is missing). It is kept apart because other branches edit these files.

    sed -n '/^```diff/,/^```/p' tb/de25/OWED-disk.md | sed '1d;$d' | git apply

- `git apply --check` passed on 2026-12-24 on de25-fix-ocram, -shared, -tools, -ddr, -adc, -lane-rates and -lane-uart, and
  after the uart lane's own patch. If a merge refuses it, apply the hunks one file at a time.
- `docs/OCRAM_MAILBOX.md` is edited by others: add the kinds `0x12`-`0x14`, `0x2B`, `0x2C`, ring kind 7, C_CAPS bit 13 and bit 3 of
  H_SECTOR and C_BIND to its tables, with a link to `docs/DE25-DISK.md`.
- `tb/de25/all.sh`: add `one disk tb/de25/disk.sh run` to "quick" and `one disk_F tb/de25/disk.sh F` to "full".

```diff
diff --git a/de25/de25.qip b/de25/de25.qip
index cfaec7b..f9cdba4 100644
--- a/de25/de25.qip
+++ b/de25/de25.qip
@@ -60,6 +60,11 @@ set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) .
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_mnt_wr.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_osd_wr.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_blk_req.sv ]
+# the disk lane (MISTER_OCRAM_DISK; each is empty without it)
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk.sv ]
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk_ring.sv ]
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk_sys.sv ]
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk_hps.sv ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/ocram_cfg.vh ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/emu_ports.vh ]
 set_global_assignment -name VHDL_FILE          [file join $::quartus(qip_path) ../sys/ascal.vhd ]
diff --git a/sys/de25/sys_top_de25.sv b/sys/de25/sys_top_de25.sv
index 616d434..bed7772 100644
--- a/sys/de25/sys_top_de25.sv
+++ b/sys/de25/sys_top_de25.sv
@@ -469,6 +469,10 @@ wire [31:0] xsec_lba;
 wire  [1:0] xmnt_en, xmnt_ack, xmnt_hps_ack, xmnt_rd, xmnt_wr;
 wire [63:0] xmnt_lba;
 `endif
+`ifdef MISTER_OCRAM_DISK
+// the disk lane's lines to hps_io (HPS_BUS[131:95], through the window's xsec and xmnt inputs)
+wire [36:0] dk_lane;
+`endif
 `ifdef MISTER_OCRAM_OSD
 wire        ocram_osd_we;
 wire [12:0] ocram_osd_addr;
@@ -1571,6 +1575,9 @@ localparam        LW_OSD_EN    = 0;
 `ifdef DE25_SEC_XNETS
 localparam        LW_SEC_EXT   = 1;
 localparam  [1:0] LW_MNT_EXT   = OCRAM_MNT_EN;
+`elsif MISTER_OCRAM_DISK
+localparam        LW_SEC_EXT   = 1;
+localparam  [1:0] LW_MNT_EXT   = 2'b11;
 `else
 localparam        LW_SEC_EXT   = 0;
 localparam  [1:0] LW_MNT_EXT   = 2'd0;
@@ -1757,6 +1764,23 @@ lw_sys_window #(
 	.xmnt_rd(xmnt_rd),
 	.xmnt_wr(xmnt_wr),
 	.xmnt_lba(xmnt_lba)
+`elsif MISTER_OCRAM_DISK
+	.xsec_en(dk_lane[0]),                      // the lane's bits in HPS_BUS's order
+	.xsec_ack(dk_lane[1]),
+	.xsec_wr(dk_lane[2]),
+	.xsec_dat(dk_lane[18:3]),
+	.xsec_adr(dk_lane[32:19]),
+	.xsec_reset(),
+	.xsec_hps_ack(),
+	.xsec_req(),
+	.xsec_lba(),
+	.xsec_commit(),
+	.xmnt_en({dk_lane[35], dk_lane[33]}),
+	.xmnt_ack({dk_lane[36], dk_lane[34]}),
+	.xmnt_hps_ack(),
+	.xmnt_rd(),
+	.xmnt_wr(),
+	.xmnt_lba()
 `else
 	.xsec_en(1'b0),
 	.xsec_ack(1'b0),
@@ -1824,6 +1848,12 @@ lw_link lw_link
 // GPO reaches them as lw_gp's clk_br word, a register: the master's own lw_arst cells and hps_ocram_rx's
 // ocram_xing take its bits as they take the Cyclone V's GPO.
 `ifdef MISTER_OCRAM
+`ifdef MISTER_OCRAM_DISK
+wire        dk_rest, dk_fault, dk_mid, dk_bound, dk_req, dk_we, dk_grant, dk_done;
+wire [15:0] dk_off, dk_etail, dk_ehead;
+wire [31:0] dk_wdata, dk_hdr, dk_wd;
+wire        dk_post, dk_wv, dk_start, dk_wtake, dk_pub;
+`endif
 hps_ocram_master #(.SEC_SLOT(OCRAM_SEC_SLOT), .SEC_FRAME(OCRAM_SEC_FRAME), .SEC_GAP(OCRAM_SEC_GAP),
                    .SEC_BLKSZ(OCRAM_BLKSZ), .FIO_RING(OCRAM_FIO_RING), .FIO_GAP(OCRAM_FIO_GAP),
                    .FIO_SELS(OCRAM_FIO_SELS),
@@ -1907,6 +1937,27 @@ hps_ocram_master #(.SEC_SLOT(OCRAM_SEC_SLOT), .SEC_FRAME(OCRAM_SEC_FRAME), .SEC_
 	.p_start(),
 	.p_wtake(),
 `endif
+`ifdef MISTER_OCRAM_DISK
+	.dk_rest(dk_rest),
+	.dk_fault(dk_fault),
+	.dk_mid(dk_mid),
+	.dk_bound(dk_bound),
+	.dk_req(dk_req),
+	.dk_we(dk_we),
+	.dk_off(dk_off),
+	.dk_wdata(dk_wdata),
+	.dk_grant(dk_grant),
+	.dk_done(dk_done),
+	.dk_post(dk_post),
+	.dk_hdr(dk_hdr),
+	.dk_wv(dk_wv),
+	.dk_wd(dk_wd),
+	.dk_start(dk_start),
+	.dk_wtake(dk_wtake),
+	.dk_pub(dk_pub),
+	.dk_etail(dk_etail),
+	.dk_ehead(dk_ehead),
+`endif
 
 	.awid(ocram_awid),
 	.awaddr(ocram_awaddr),
@@ -1948,6 +1999,43 @@ hps_ocram_master #(.SEC_SLOT(OCRAM_SEC_SLOT), .SEC_FRAME(OCRAM_SEC_FRAME), .SEC_
 	.rready(ocram_rready)
 );
 
+`ifdef MISTER_OCRAM_DISK
+// The disk lane (docs/DE25-DISK.md): every sd_* slot of the core over ring 4 and the EVT ring.
+de25_disk disk
+(
+	.clk(clk_ddr),
+	.s_live(ocram_s_live),
+	.s_tick(ocram_s_tick),
+	.evt_stop(ocram_evt_stop),
+	.c_bound(dk_bound),
+	.c_rest(dk_rest),
+	.c_fault(dk_fault),
+	.c_mid(dk_mid),
+	.c_req(dk_req),
+	.c_we(dk_we),
+	.c_off(dk_off),
+	.c_wdata(dk_wdata),
+	.c_grant(dk_grant),
+	.c_done(dk_done),
+	.c_ok(ocram_c0_ok),
+	.c_rdata(ocram_c0_rdata),
+	.r_post(dk_post),
+	.r_hdr(dk_hdr),
+	.r_wv(dk_wv),
+	.r_wd(dk_wd),
+	.r_start(dk_start),
+	.r_wtake(dk_wtake),
+	.r_pub(dk_pub),
+	.e_tail(dk_etail),
+	.e_head_nx(dk_ehead),
+	.gp_view(gp_out[31]),
+	.gp_run(gp_out[28]),
+	.clk_sys(clk_sys),
+	.f_lane(lw_bus[218:132]),
+	.t_lane(dk_lane)
+);
+`endif
+
 `ifdef DE25_OCRAM_RX_PORTS
 // The host-to-core rings' consumer (hps_ocram_rx.sv): ROW records into the HDMI osd's osd_buffer (the one osd on
 // this board), and with the SECTOR tier the FRAME records into one hps_io slot through the window's xsec nets.
diff --git a/sys/hps_ocram_master.sv b/sys/hps_ocram_master.sv
index 2aa215f..85ffcb4 100644
--- a/sys/hps_ocram_master.sv
+++ b/sys/hps_ocram_master.sv
@@ -191,6 +191,28 @@ module hps_ocram_master #(
 	/* verilator lint_on UNUSEDSIGNAL */
 	output wire        p_start,      // one cycle: the REPLY's header is written; the frame may play
 	output wire        p_wtake,      // one cycle: the master takes p_wd
+`ifdef MISTER_OCRAM_DISK
+	// the disk lane (sys/de25/de25_disk.sv): consumer port 1, C_BIND bit 3 and its records
+	input  wire        dk_rest,
+	input  wire        dk_fault,
+	input  wire        dk_mid,
+	input  wire        dk_bound,
+	input  wire        dk_req,
+	input  wire        dk_we,
+	input  wire [15:0] dk_off,
+	input  wire [31:0] dk_wdata,
+	output wire        dk_grant,
+	output wire        dk_done,
+	input  wire        dk_post,
+	input  wire [31:0] dk_hdr,
+	input  wire        dk_wv,
+	input  wire [31:0] dk_wd,
+	output wire        dk_start,
+	output wire        dk_wtake,
+	output wire        dk_pub,
+	output wire [15:0] dk_etail,
+	output wire [15:0] dk_ehead,
+`endif
 
 	// fpga2hps AXI3 master, 32-bit data
 	output wire  [7:0] awid,
@@ -286,6 +308,9 @@ localparam [31:0] C_RING2_OSD   = {5'd3, 5'd0, 4'd11, 4'd0, 14'h0800};    // OSD
 localparam [31:0] C_RING3_EVT   = {5'd4, 5'd4, 4'd11, 4'd0, 14'h1000};    // EVT, line 4, 2048 words, 0x4000
 /* verilator lint_off UNUSEDPARAM */   // a DIAG build's words or a SECTOR build's, never both
 localparam [31:0] C_RING4_TS    = {5'd31, 5'd0, 4'd13, 4'd0, 14'h1C00};   // DIAG, no line, 8192 words, 0x7000
+`ifdef MISTER_OCRAM_DISK
+localparam [31:0] C_RING4_DSK   = {5'd7, 5'd0, 4'd13, 4'd0, 14'h1C00};    // DISK, no line, 8192 words, 0x7000
+`endif
 localparam [31:0] C_RING4_SEC   = {5'd2, 5'd0, 4'd13, 4'd0, 14'h1C00};    // SECTOR, no line, 8192 words, 0x7000
 // LANE, line 5, 2^FIO_RING words at 0x1000 (8,192 at 0x7000); the select mask (the FIO_SELS parameter, the one
 // hps_ocram_rx plays by) and the gap.
@@ -568,9 +593,11 @@ function hj_has(input [4:0] k);
 `endif
 `ifndef MISTER_OCRAM_DIAG
 `ifndef MISTER_OCRAM_SECTOR_SLOT
+`ifndef MISTER_OCRAM_DISK
 		if (k == 5'd5 || k == 5'd9) hj_has = 1'b0;
 `endif
 `endif
+`endif
 `ifndef MISTER_OCRAM_SECTOR_SLOT
 		if (k >= 5'd11 && k <= 5'd15) hj_has = 1'b0;
 `endif
@@ -646,6 +673,8 @@ function [31:0] hello_data(input [4:0] k, input [31:0] state, input [31:0] echo,
 		5'd8: hello_data = C_RING3_EVT;
 `ifdef MISTER_OCRAM_SECTOR_SLOT
 		5'd9: hello_data = C_RING4_SEC;
+`elsif MISTER_OCRAM_DISK
+		5'd9: hello_data = C_RING4_DSK;
 `else
 		5'd9: hello_data = C_RING4_TS;
 `endif
@@ -699,6 +728,14 @@ wire [31:0] c1_rdata;
 wire [31:0] ts_records, ts_words, ts_errors, ts_first_g, ts_first_got, ts_sum;
 wire [15:0] ts_skipped, ts_deepest;
 wire c1_req_v = c1_req;
+`elsif MISTER_OCRAM_DISK
+wire        c1_we = dk_we;
+wire [15:0] c1_off = dk_off;
+wire [31:0] c1_wdata = dk_wdata;
+wire c1_req_v = dk_req;
+assign c1_rest = dk_rest;
+assign c1_fault = dk_fault;
+assign c1_mid = dk_mid;
 `else
 wire        c1_we = 1'b0;
 wire [15:0] c1_off = 16'd0;
@@ -825,6 +862,9 @@ hps_ocram_tsink tsink
 	.v_skipped (ts_skipped),
 	.v_deepest (ts_deepest)
 );
+`elsif MISTER_OCRAM_DISK
+assign dk_grant = c1_go;
+assign dk_done  = a_cdone[1];          // its ok and data are port 0's: c0_ok, c0_rdata
 `else
 /* verilator lint_off UNUSEDSIGNAL */   // port 1 is built with DIAG
 wire a_c1done = a_cdone[1];
@@ -875,6 +915,27 @@ assign rq_start = w_start[S_DISC];
 assign m_start  = w_start[S_MNT];
 assign m_wtake  = w_wtake[S_MNT] && rec_mw_q && !w_first;
 assign m_pub    = w_pub[S_MNT] && rec_mw_q;
+`elsif MISTER_OCRAM_DISK
+// The disk lane's records take the mount slots' place. None starts unless C_BIND bit 3 is stored 1.
+reg         dk_bst_q = 1'b0;           // C_BIND bit 3 as last stored
+always @(posedge clk)
+	if (phase != P_SESSION) dk_bst_q <= 1'b0;
+	else if (t_job == J_BIND) dk_bst_q <= dk_bound;
+wire        brec_owed = 1'b0;
+wire        b_post = 1'b0, d_post = 1'b0;
+wire [31:0] b_hdr = 32'd0, d_hdr = 32'd0, d_wd = 32'd0;
+wire        n_post = dk_post && dk_bst_q && !bind_pend;
+wire [31:0] n_hdr  = dk_hdr;
+wire        n_wv   = dk_wv;
+wire [31:0] n_wd   = dk_wd;
+wire        bind_hold = 1'b0;
+assign rq_start = 1'b0;
+assign m_start = 1'b0, m_wtake = 1'b0, m_pub = 1'b0;
+assign dk_start = w_start[S_MNT];
+assign dk_wtake = w_wtake[S_MNT];
+assign dk_pub   = w_pub[S_MNT];
+assign dk_etail = w_tail;
+assign dk_ehead = w_head_nx;
 `else
 /* verilator lint_off UNUSEDSIGNAL */   // the REPLY's and the events tier's
 wire        brec_owed = 1'b0;
@@ -1020,7 +1081,13 @@ ocram_evt_wr #(.N(NS)) evt_wr
 	.req(w_req), .off(w_off), .wdata(w_wdata), .counted(w_counted), .grant(gnt[6]), .done(t_done), .ok(t_ok)
 );
 
+`ifdef MISTER_OCRAM_DISK
 `ifdef MISTER_OCRAM_EVT
+wire [31:0] bind_word = {20'd0, c0_open, 2'd0, evt_bind_q, 4'd0, dk_bound, c0_sbind};
+`else
+wire [31:0] bind_word = {20'd0, c0_open, 7'd0, dk_bound, c0_sbind};
+`endif
+`elsif MISTER_OCRAM_EVT
 wire [31:0] bind_word = {20'd0, c0_open, 2'd0, evt_bind_q, 5'd0, c0_sbind};
 `else
 wire [31:0] bind_word = {20'd0, c0_open, 8'd0, c0_sbind};
@@ -1095,6 +1162,9 @@ always @(posedge clk) begin
 `ifdef MISTER_OCRAM_EVT
 	if (phase == P_SESSION && evt_bind_q != evt_bound_q) bind_pend <= 1'b1;
 `endif
+`ifdef MISTER_OCRAM_DISK
+	if (phase == P_SESSION && dk_bound != dk_bst_q) bind_pend <= 1'b1;
+`endif
 
 	// the hello clears the session's state when its first store is about to run (the writer its ring's)
 	if (hello_start) begin
diff --git a/sys/ocram_cfg.vh b/sys/ocram_cfg.vh
index 419daba..d6f7c21 100644
--- a/sys/ocram_cfg.vh
+++ b/sys/ocram_cfg.vh
@@ -31,6 +31,8 @@ localparam        OCRAM_OSD_EN    = 0;
 `endif
 `ifdef MISTER_OCRAM_DIAG
 localparam        OCRAM_TS_EN     = 1;
+`elsif MISTER_OCRAM_DISK
+localparam        OCRAM_TS_EN     = 1;     // consumer port 1 and ring 4 are the disk lane's (sys/de25/de25_disk.sv)
 `else
 localparam        OCRAM_TS_EN     = 0;
 `endif
@@ -126,7 +128,7 @@ localparam integer OCRAM_OSD_ROWS = 16;
 `endif
 
 // C_CAPS: bit 3 the EVT ring, always; 2 the OSD ring, 4 ring 4 (the torture sink or the SECTOR ring), 10 the BIND
-// record (SECTOR), 0 the mount ring, 1 the download ring, 11 the events tier, 12 the capture lane; the removals
+// record (SECTOR), 0 the mount ring, 1 the download ring, 11 the events tier, 12 the capture lane, 13 the disk lane; the removals
 // declared: 16 the link's block arms, 17 its OSD row writes, 18 its event replies.
 localparam [31:0] OCRAM_C_CAPS    = 32'h0000_0008
 `ifdef MISTER_OCRAM_OSD
@@ -153,6 +155,9 @@ localparam [31:0] OCRAM_C_CAPS    = 32'h0000_0008
 `ifdef MISTER_OCRAM_LANE
                                   | 32'h0000_1000
 `endif
+`ifdef MISTER_OCRAM_DISK
+                                  | 32'h0000_2010
+`endif
 `ifdef MISTER_DISABLE_SPI_BLK
                                   | 32'h0001_0000
 `endif
diff --git a/tb/de25/parity.allow b/tb/de25/parity.allow
index dc118aa..9db0cee 100644
--- a/tb/de25/parity.allow
+++ b/tb/de25/parity.allow
@@ -22,6 +22,7 @@
 # 0x40's word 2 reports the scan-out block's enable where the DE10 reports LFB_EN, as fb_crc does on each top
 0x40|2|word|{scan_en, FB_EN, FB_FMT}: the scan-out block's enable in LFB_EN's place, matching the DE25's fb_crc
 # macros one top tests and the other does not
+-|MISTER_OCRAM_DISK|macro|DE25 only: the disk lane, every sd_* slot over ring 4 and the EVT ring (docs/DE25-DISK.md)
 -|MISTER_DEBUG_NOHDMI|macro|no analog output on the DE25; leaving out MISTER_DE25_VIDEO is the nearest (not equal) shape
 -|MISTER_DISABLE_YC|macro|no YC output on the DE25 (0x41 above)
 -|MISTER_DISABLE_ALSA|macro|no ALSA path on the DE25 (docs/DE25.md), so nothing to disable
```

## 2. Runs owed, in this order

1. Lint and elaboration with the macro on (Verilator with `-Wall`, slang, then Quartus analysis), with VDNUM 1, 2 and 10, WIDE 0 and 1.
   Look first at: `.*` in `de25_disk_hps.sv`, arrays through ports, HPS_BUS bits with two drivers.
2. `tb/de25/disk.sh run`, all arms. Judge the bench first: it has never run either.
3. `tb/de25/disk.sh F`: 16 faults. Not planted: the settle time, which only saves records.
4. `de10_same.sh`, `de10_same_faults.sh`, `parity.sh`, `tb/static.sh`, `tb/offstate.sh`, `tb/run.sh`, `tb/de25/all.sh`, with the patch
   applied and the macro off. `tb/static.sh` needs a configuration with this macro (its check of the lwx names and of the addresses).
5. A Quartus build of one core, with and without the macro: ALMs, and timing of the three crossings.
   `de25_lw.sdc` finds the crossing cells by name patterns that these cells follow; check in the report that no crossing path is untimed or missed.
6. The board, before Main's code is written:

| | measure | what it decides |
|---|---|---|
| M1 | one fabric read and one store of the on-chip RAM | above 500 ns a read, it sets the pace, not the gap |
| M2 | a CPU copy of 16 KB to and from it | above 1 ms, the gain on short transfers shrinks |
| M3 | one acknowledged link word | below 0.6 us, only cores with a deadline need the lane |
| M4 | the longest gap between two passes of Main's loop, menu open and closed | Main may need a thread |

7. A pilot core with Main's side, then: kill Main in a read and in a write, change images during a transfer, leave a drive empty,
   change the core's clock (PAL and NTSC), a cold start.

What the bench does not cover: downloads and the OSD at the same time as a disk transfer, `clk_sys` changing its rate in a
transfer, a real core's buffer, and the EVT ring full from other sources.

## 3. Risks

- The estimate of 700 ALMs may be far off.
- Rule 3 for Main (answer every DREQ) is new. A handler that forgets it stops all of the core's drives until the unbind.
- No record was found of the mailbox's rings carrying traffic on this board. That comes before this lane.
