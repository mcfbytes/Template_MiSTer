<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: the disk lane (`MISTER_OCRAM_DISK`)

What it is: [docs/DE25-DISK.md](../../docs/DE25-DISK.md).

**No simulator, lint, elaboration, docker, Quartus or board run has been made.** The RTL and the bench were only read and
traced by hand; neither has ever been compiled. Expect the first compile to find mistakes, in the bench too.

Run on the host (text checks only), 2026-12-24:

| check | result |
|---|---|
| `tb/de25/disk.sh ports`: the patch applies, each fault changes its files | passes |
| `tb/de25/static.sh`, `de25/tools/lint-a5.sh --allow-missing`, without and with the patch | pass. Neither builds with this macro |
| `sys/hps_io.sv` with the macro off, against 152b982, token by token, for 377 sets of its other macros | equal |
| the patched files, the same way, before the review | equal; the patch's text for them is unchanged but for one line less in `de25.qip` |

## 1. The patch, to apply first

Until it is applied the three files of the lane are not connected and not in `de25.qip`: **a build with the macro fails**
(`de25_disk_sys` is missing). It is kept apart because other branches edit these files.

    sed -n '/^```diff/,/^```/p' tb/de25/OWED-disk.md | sed '1d;$d' | git apply

- It applies on 2026-12-24 to de25-fix-ocram, -shared, -tools, -ddr, -adc, -lane-rates and -lane-uart as they stand, and the uart lane's
  and the adc branch's own patches apply after it. The rates lane's own patch was not tried with it. If a merge refuses it, apply the
  hunks one file at a time.
- It holds the numbers this lane takes in `docs/OCRAM_MAILBOX.md`. **Apply that hunk first of all**, before another lane takes them.
- The list in the header comment of `tb/de25/all.sh` is not in it, since several branches change those lines.

```diff
diff --git a/de25/de25.qip b/de25/de25.qip
index cfaec7b..e15559c 100644
--- a/de25/de25.qip
+++ b/de25/de25.qip
@@ -60,6 +60,10 @@ set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) .
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_mnt_wr.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_osd_wr.sv ]
 set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/ocram_blk_req.sv ]
+# the disk lane (MISTER_OCRAM_DISK; each is empty without it)
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk.sv ]
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk_ring.sv ]
+set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) ../sys/de25/de25_disk_sys.sv ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/ocram_cfg.vh ]
 set_global_assignment -name SOURCE_FILE        [file join $::quartus(qip_path) ../sys/emu_ports.vh ]
 set_global_assignment -name VHDL_FILE          [file join $::quartus(qip_path) ../sys/ascal.vhd ]
diff --git a/docs/OCRAM_MAILBOX.md b/docs/OCRAM_MAILBOX.md
index 23bd1a6..478f0eb 100644
--- a/docs/OCRAM_MAILBOX.md
+++ b/docs/OCRAM_MAILBOX.md
@@ -70,6 +70,7 @@ The two floors share the crossing cells of `sys/lw_cdc.sv` and the HPS reset tha
 | `MISTER_OCRAM_FIO` (PROVISIONAL), `MISTER_OCRAM_FIO_GAP` (4-7, default 4), `MISTER_OCRAM_FIO_RING` (log2 words, 2-10 or 13, default 10) | file downloads: link frames from ring 1 into `hps_io`'s download block through `lw_link`, and ring 1's mark line | the floor (`ocram_tier_needs_MISTER_OCRAM`); not `MISTER_LW_LANE` (`link_on_two_players`) | 110-150 ALMs (ESTIMATED) |
 | `MISTER_OCRAM_UIO` (PROVISIONAL) | write-only link frames on the UIO select (0) and both OSD selects (2 HDMI, 3 VGA) from ring 1, played by the download tier's player into `hps_io`'s, `sys_top`'s and each `osd`'s own decoders; declared by C_K[9]'s select mask, no C_CAPS bit | `MISTER_OCRAM_FIO` (`ocram_uio_needs_MISTER_OCRAM_FIO`) | about 10 ALMs (ESTIMATED) |
 | `MISTER_OCRAM_MOUNT0_SLOT`, `MISTER_OCRAM_MOUNT1_SLOT`, `MISTER_OCRAM_MOUNT_FRAME` (one block, `32 << BLKSZ` words, to 1,020; default 128) (PROVISIONAL) | two mount slots (block slot index 1, 2) through `lw_save_mux`: reads from ring 0, writes as WRITE records; one block a request, `sd_blk_cnt` 0 (checked in simulation, PROVISIONAL) | `MISTER_OCRAM_SECTOR_SLOT` (`ocram_mount_needs_MISTER_OCRAM_SECTOR_SLOT`), so `MISTER_LW`; not `MISTER_LW_SECTOR_SLOT`; `MISTER_OCRAM_BLKSZ` (default 2) equal to `hps_io`'s `BLKSZ` (`ocram_blksz_differs_from_hps_io`, PROVISIONAL); each slot 0-9 (`ocram_slot_outside_0_to_9`); the mount slots also take the floor (`ocram_tier_needs_MISTER_OCRAM`) | 195-205 ALMs (ESTIMATED) |
+| `MISTER_OCRAM_DISK`, `MISTER_OCRAM_DISK_GAP`, `MISTER_OCRAM_DISK_WGAP` (PROVISIONAL, DE25 only) | the disk lane: every `sd_*` slot of `hps_io`, up to 16 KB a request, both ways; reads from ring 4, requests and writes as EVT records ([DE25-DISK.md](DE25-DISK.md)) | the floor and `MISTER_LW`; no other tier on ring 4's span or on a block slot; not `MISTER_DISABLE_SPI_BLK` | 700 ALMs (ESTIMATED) |
 | `MISTER_DISABLE_SPI_OSD` (PROVISIONAL, test-only) | removes `osd.v`'s SPI row writes (`0x20`); declared by C_CAPS bit 17 | `MISTER_OCRAM_OSD` or `MISTER_LW_OSD` (`spi_osd_off_needs_an_osd_tier`) | -36 ALMs (ESTIMATED) |
 | `MISTER_DISABLE_SPI_BLK` (PROVISIONAL, test-only), `MISTER_DISABLE_SPI_BLK_UNUSED` (a slot mask, default 0) | removes `hps_io`'s block arms (`0x16`-`0x18`) and ties the commit mark to 0; declared by C_CAPS bit 16 | every slot below VDNUM on the SECTOR or a mount slot, or in the mask, never both (`spi_blk_off_needs_a_block_tier`, `spi_blk_off_slot_without_a_tier`, `spi_blk_off_unused_slot_on_a_tier`), and no tier slot at or above VDNUM (`spi_blk_off_tier_slot_outside_vdnum`); the LW SECTOR family is not counted | -60 ALMs (ESTIMATED) |
 | `MISTER_OCRAM_EVT` (PROVISIONAL) | `hps_io`'s core->host flags as STATUS, INFO, UPLOAD and RUMBLE records on the EVT ring, bound by H_BIND bit 8; declared by C_CAPS bit 11 | the floor (`ocram_evt_needs_MISTER_OCRAM`), `MISTER_LW` (`ocram_evt_needs_MISTER_LW`), never `MISTER_LW_EVT` (`evt_on_two_tiers`) | 90-110 ALMs (ESTIMATED) |
@@ -214,7 +215,7 @@ later layout needs no host change.
 | `0x2000` | `0x2000` | OSD | 2 | host to core | image rows, 65 words each |
 | `0x4000` | `0x2000` | EVT | 3 | core to host | status, block requests, writes, binds, replies |
 | `0x6000` | `0x1000` | mount | 0 | host to core | the mount slots' block frames, 1,024 words (PROVISIONAL) |
-| `0x7000` | `0x8000` | SECTOR | 4 | host to core | block read frames: thirteen of 2,352 bytes |
+| `0x7000` | `0x8000` | SECTOR | 4 | host to core | block read frames: thirteen of 2,352 bytes. With `MISTER_OCRAM_DISK` the disk lane's answers instead (PROVISIONAL) |
 | `0xF000` | `0x1000` | never touched | - | - | the boot ROM's workspace |
 
 *r* is the ring's fixed number in every per-ring word of the control page. A ring whose tier is not built has no
@@ -246,16 +247,16 @@ replaces the firewall").
 | `0x00` | H_HELLO | host | `{0x4F43, nonce[15:0]}`, the nonce never 0; 0 = no session. Stored last |
 | `0x04` | H_BIND | host | the functions the host takes from SPI for the whole session: EVT `[8]`, LANE `[9]`, PAD `[10]`, OSD `[11]` |
 | `0x08` | H_LINE | host | bit *r*: ring *r*'s interrupt line may rise |
-| `0x0C` | H_SECTOR | host | bit 0: the SECTOR slot is served here; bits 1, 2: the mount slots k = 1, 2 are (PROVISIONAL). Each may change within a session ("Records") |
+| `0x0C` | H_SECTOR | host | bit 0: the SECTOR slot is served here; bits 1, 2: the mount slots k = 1, 2 are (PROVISIONAL); bit 3: every block slot is, by the disk lane (PROVISIONAL). Each may change within a session ("Records") |
 | `0x10` + 4*r* | H_IDX[*r*] | host | its head of a host-to-core ring, its tail of a core-to-host ring |
 | `0x30` + 4*r* | H_MARK[*r*] | host | a host-to-core ring's mark, where its descriptor declares a line: `[31]` armed, `[15:0]` an index. Only H_MARK[1] (`0x34`) is built (PROVISIONAL) |
 | `0x80` | C_HELLO | fabric | the master's state, below; in a session, the echo of H_HELLO, stored last |
 | `0x84` | C_VERSION | fabric | `{major, minor}` of the layout |
-| `0x88` | C_CAPS | fabric | `[4:0]` ring *r* is built; `[8]` the bell register; `[9]` a configuration-string record follows the hello; `[10]` the master posts a BIND record after every C_BIND store (PROVISIONAL); `[11]` the events tier's records (`MISTER_OCRAM_EVT`, PROVISIONAL); `[12]` capture LFRAMEs and REPLY (`MISTER_OCRAM_LANE`, PROVISIONAL); `[16]` the link's block arms are not built (`MISTER_DISABLE_SPI_BLK`), `[17]` nor its OSD row writes (`MISTER_DISABLE_SPI_OSD`), `[18]` nor its event replies (`MISTER_DISABLE_SPI_EVT`) (PROVISIONAL); the rest 0 |
+| `0x88` | C_CAPS | fabric | `[4:0]` ring *r* is built; `[8]` the bell register; `[9]` a configuration-string record follows the hello; `[10]` the master posts a BIND record after every C_BIND store (PROVISIONAL); `[11]` the events tier's records (`MISTER_OCRAM_EVT`, PROVISIONAL); `[12]` capture LFRAMEs and REPLY (`MISTER_OCRAM_LANE`, PROVISIONAL); `[13]` the disk lane (`MISTER_OCRAM_DISK`, PROVISIONAL); `[16]` the link's block arms are not built (`MISTER_DISABLE_SPI_BLK`), `[17]` nor its OSD row writes (`MISTER_DISABLE_SPI_OSD`), `[18]` nor its event replies (`MISTER_DISABLE_SPI_EVT`) (PROVISIONAL); the rest 0 |
 | `0x8C` | C_STATE | fabric | `[7:0]` hellos taken since configuration; `[12:8]` ring *r* is stopped on a fault; `[20:16]` ring *r* ended the session before this one mid-record |
 | `0x90` + 4*r* | C_IDX[*r*] | fabric | its tail of a host-to-core ring, its head of a core-to-host ring |
-| `0xA4` | C_BIND | fabric | the binds in effect: H_BIND's bits, bit 0 = the SECTOR slot's mux is on the mailbox side, bits 1, 2 = each mount slot's is (PROVISIONAL). Stored at every change; a bind or its drop has taken effect when this word shows it |
-| `0xB0` + 4*r* | C_RING[*r*] | fabric | `{kind[31:27], line ordinal[26:22], log2 words[21:18], 0[17:14], offset in words[13:0]}`; kind is the function's kind in the LW directory (PAD 1, SECTOR 2, OSD 3, EVT 4, LANE 5); 0 = absent |
+| `0xA4` | C_BIND | fabric | the binds in effect: H_BIND's bits, bit 0 = the SECTOR slot's mux is on the mailbox side, bits 1, 2 = each mount slot's is, bit 3 = the disk lane has every block slot (PROVISIONAL). Stored at every change; a bind or its drop has taken effect when this word shows it |
+| `0xB0` + 4*r* | C_RING[*r*] | fabric | `{kind[31:27], line ordinal[26:22], log2 words[21:18], 0[17:14], offset in words[13:0]}`; kind is the function's kind in the LW directory (PAD 1, SECTOR 2, OSD 3, EVT 4, LANE 5), or 7, the disk lane (PROVISIONAL); 0 = absent |
 | `0xD0` + 4*n* | C_K[*n*], *n* 0-11 | fabric | `[0..7]` SECTOR: the SECTOR block's K0-K7 for its one slot, with K0's FIFO field 0 and K2 = 1. `[8]` OSD: OSDBUF's K0, `{rows, row bytes}`. `[9]` the download tier: `{select mask[31:16], gap[15:0]}`, mask bit *s* set when an LFRAME may name `sel` *s*: `0x0002` (select 1, the file-I/O block), or with `MISTER_OCRAM_UIO` `0x000F` (also 0 UIO, 2 OSD on HDMI, 3 OSD on VGA; `0x000B` with `MISTER_DEBUG_NOHDMI`) (PROVISIONAL). `[10..11]` the mount slots k = 1, 2: `{RD 0x01[31:24], slot[19:16], frame words[12:0]}`, 0 for an undeclared slot (PROVISIONAL) |
 
 | C_HELLO | the master is | stored by |
@@ -373,6 +374,9 @@ The mirrored danger is **a fabric transaction in flight while the bridge is rese
 | OSD | `0x01` ROW, `arg` = row | 64 words: the row's 256 bytes | written into `osd_buffer` as the LW OSDBUF writer does, under the same guard |
 | SECTOR | `0x10` FRAME, `arg` = `{blk_cnt[5:0], k[1:0]}`, 0 | the LBA, then the frame's words | played into the slot if it answers the core's standing request |
 | mount | `0x10` FRAME, `arg` = `{blk_cnt[5:0], k[1:0]}`, k 1 or 2 | the LBA, then the block's `(blk_cnt + 1) << (BLKSZ + 5)` words | played into slot k if it answers its standing read with that LBA and length (PROVISIONAL) |
+| disk (4) | `0x12` DSEG, `arg` = `{last[7], 0, tag[3:0]}`, `len` 1-8,191 | words, first byte in `[7:0]` | the next words of a read's answer (PROVISIONAL) |
+| disk (4) | `0x13` DSKIP, `arg` = tag, `len` 0 | none | no answer now: the lane goes on to the other slots (PROVISIONAL) |
+| disk (4) | `0x14` DTAKE, `arg` = tag, `len` 0 | none | the host takes this write (PROVISIONAL) |
 | EVT | `0x20` STATUS, `arg` 0, `len` 4 | `status_req`, `[31:0]` first | a status transfer landed, whole (PROVISIONAL) |
 | EVT | `0x28` INFO, `arg` = the info byte, `len` 0 | none | the core raised `info_req` (PROVISIONAL) |
 | EVT | `0x29` UPLOAD, `arg` = `ioctl_upload_index`, `len` 0 | none | the core raised `ioctl_upload_req` (PROVISIONAL) |
@@ -380,6 +384,8 @@ The mirrored danger is **a fabric transaction in flight while the bridge is rese
 | EVT | `0x21` REQUEST, `arg` = `{blk_cnt[5:0], k[1:0]}` | the LBA | the bound slot's request stands and the ring holds no answer, including a request that already stood when the bind arrived |
 | EVT | `0x26` WRITE, `arg` = `{blk_cnt[5:0], k[1:0]}`, `len` = 1 + n | the LBA, then the block's n words | mount slot k's write, read from the core's buffer; its head store is the publish (PROVISIONAL) |
 | EVT | `0x27` BIND, `arg` = C_BIND[7:0], `len` 0 | none | posted after every C_BIND store (PROVISIONAL) |
+| EVT | `0x2B` DREQ, `arg` = tag, `len` 2 | the `GET_SDSTAT` word, then the LBA | the disk lane's request (PROVISIONAL) |
+| EVT | `0x2C` DWSEG, `arg` = `{last[7], 0, tag[3:0]}`, `len` 0 or 32-128 | words, first byte in `[7:0]` | the next words of a write the host took (PROVISIONAL) |
 | EVT | `0x22` REPLY, `arg` = the capture frame's `arg`, echoed whole, `len` = its `len` | word *i* = `{reply[2i+1], reply[2i]}`, low half first; past an odd frame's end the high half is 0 | one capture frame played; `reply[j]` is `io_dout \| io_dout_sys` at link word *j*'s acknowledge, *j* = 0 the opcode's (PROVISIONAL) |
 | EVT | `0x23` MARK, `arg` = ring | its deepest fill | a ring's high-water mark, for sizing |
 | EVT | `0x24` CONFSTR | the string, four bytes a word | the configuration string, once after the hello |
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
diff --git a/tb/de25/all.sh b/tb/de25/all.sh
index b9b2a1a..5e6c499 100755
--- a/tb/de25/all.sh
+++ b/tb/de25/all.sh
@@ -43,6 +43,7 @@ one() {   # label script [args]: the script's verdict line
 }
 
 one top tb/de25/top.sh
+one disk tb/de25/disk.sh run
 one run tb/de25/run.sh
 one lp4b tb/de25/lp4b.sh S L D G
 one ddr_ll tb/de25/ddr_ll.sh T
@@ -59,6 +60,7 @@ one parity tb/de25/parity.sh
 one static tb/de25/static.sh
 if [ "$MODE" = full ]; then
 	one run_ddr tb/de25/run_ddr.sh
+	one disk_F tb/de25/disk.sh F
 	one pclk_vadj tb/de25/pclk.sh vadj vadj_SLOW
 	one ascal_ddr tb/de25/ascal_ddr.sh
 	one top_F tb/de25/top.sh F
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
   Look first at: the macro `LW_SD` in `hps_io.sv`, arrays through ports, HPS_BUS bits with two drivers.
2. `tb/de25/disk.sh run`, all arms. Judge the bench first: it has never run either. New since the review: case 2 has a host that keeps
   a write's tails (the write must stand at 15 segments, then end once the tail is stored); case 7 has a new host after a cut read
   and a cut write (no bind over a cut transfer, the link shows it, one acknowledge).
3. `tb/de25/disk.sh F`: 16 faults. Not planted: the settle time, which only saves records.
4. `de10_same.sh`, `de10_same_faults.sh`, `parity.sh`, `tb/static.sh`, `tb/offstate.sh`, `tb/run.sh`, `tb/de25/all.sh`, with the patch
   applied and the macro off. `tb/static.sh` needs a configuration with this macro (its check of the lwx names and of the addresses).
5. A Quartus build of one core, with and without the macro: ALMs, and timing of the three crossings.
   Then a core whose `.sdc` names `hps_io|` registers (Jaguar or CoCo3): the same collections, none empty, in both builds.
   `de25_lw.sdc` finds the crossing cells by name patterns that these cells follow; check in the report that no crossing path is untimed or missed.
6. The board, before Main's code is written:

| | measure | what it decides |
|---|---|---|
| M1 | one fabric read and one store of the on-chip RAM | above 500 ns a read, it sets the pace, not the gap |
| M2 | a CPU copy of 16 KB to and from it | above 1 ms, the gain on short transfers shrinks |
| M3 | one acknowledged link word | below 0.6 us, only cores with a deadline need the lane |
| M4 | the longest gap between two passes of Main's loop, menu open and closed | Main may need a thread |

7. PET2001 as the pilot, with Main's side for the common service. C16 or VIC20 only after Main's GCR handler is ported; there also a write
   of 8,192 bytes and a G64 track of odd length. Then: kill Main in a read and in a write, change images during a transfer, leave a drive empty,
   change the core's clock (PAL and NTSC), a cold start.

What the bench does not cover: downloads and the OSD at the same time as a disk transfer, `clk_sys` changing its rate in a
transfer, a real core's buffer, and the EVT ring full from other sources.

## 3. Risks

- The estimate of 700 ALMs may be far off.
- Rule 3 for Main (answer every DREQ) is new. A handler that forgets it stops all of the core's drives until the unbind.
- `hps_io.sv` is a shared file. Its block signals now go through the macro `LW_SD`, so an upstream change to those lines needs a merge by hand.
- No record was found of the mailbox's rings carrying traffic on this board. That comes before this lane.
