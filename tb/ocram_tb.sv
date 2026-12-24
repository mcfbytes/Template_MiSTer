//============================================================================
//  ocram_tb.sv -- the OCRAM mailbox floor's and OSD tier's bench (arm O of tb/run.sh)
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

// Standalone: hps_ocram_master (+ hps_ocram_diag, hps_ocram_tsink), hps_ocram_rx (+ hps_ocram_sfeed) and sys/lw_cdc.sv with
// MISTER_OCRAM and MISTER_OCRAM_OSD (and, in the first compile shape, MISTER_OCRAM_DIAG), a small MARK and poll
// period, clk_100m, and a clk_sys of 50 MHz unrelated in phase. The AXI slave models the 64 KB OCRAM (a word
// array) with a seeded latency and ready-delay distribution (or a fast one for the torture cases), and modes
// normal, secure-refused (a non-OKAY response when AxPROT[1] = 0) and never-answer; it can also fail one chosen
// read (or a chosen number of reads, or every read, of one address) and one chosen write once, and hold the write or
// the read channel's readies low. The host model runs on its own 66.7 MHz clock and stores GPO 60-600 ns apart,
// and peeks and pokes the array as the HPS's strongly-ordered accesses.
//
// Two real sys/osd.v instances prove the OSD tier: osd_spi is fed only by the SPI command protocol through its
// io_osd/io_strobe/io_din ports, osd_ocr only by hps_ocram_osd's write port; the case compares the two
// osd_buffer arrays byte for byte by hierarchical reference.
//
// A protocol monitor checks every cycle's AXI constants, valid stability, address bounds (the control page's
// read and write sets, the EVT, OSD and torture ring spans) and the one-transaction-at-a-time rule, and keeps its
// own copy of the DIAG counters and the EVT records. The cases are the design note's M7 bench, §5 of
// M7-BRIEF.md, and the floor's §6 of M3-BRIEF.md. Run: tb/run.sh (arm O), one seed per run and one compile
// shape per pass; the DIAG-only cases do not run in the shipping shape.
//
// With the SECTOR tier the monitor also holds every C_BIND store outside a hello to its BIND record: the next
// record header after the store is that BIND, with C_BIND[7:0] as its arg, and no store falls inside a record.
// With the mount slots (MISTER_OCRAM_MOUNT0_SLOT, _MOUNT1_SLOT) two block-device cores sit on the window's save-slot
// nets: each drops its request at its ack's rise, takes the shared strobes under its own ack, and shows its buffer
// word at the strobe address one clk_sys later in its LBA field while its mux and ack are up (lw_save_mux's). The
// bench sets each request's blk_cnt directly (the window carries none) and gives the walker MISTER_OCRAM_BLKSZ for
// the mount slots (default 2: a block is 128 words, blk_cnt 3 is 512, MISTER_OCRAM_MOUNT_FRAME 512 in the mount
// shape; arm J's lean shape has BLKSZ 3 and a 256-word frame, one block): the longest read fills the frame.
// With MISTER_OCRAM_UIO (arm U, beside the download tier) a twin link stack (an lw_link with no player, a second
// hps_io, two osds) takes each UIO and OSD frame's words over the link, and the cases compare it with the mailbox
// side (fio_link's hps_io and two osds on the player's OSD selects): the UIO strobe streams, hps_io's and the osds'
// registers, the toggles at each frame's end; frames outside the mask or with arg[6:2] set are skipped by length.
// With MISTER_OCRAM_EVT (arm I, MISTER_LW for hps_io's wide bus; beside the SECTOR tier, and in a second shape
// without it) a real hps_io gives the events tier's port through hps_ocram_evt, and a twin hps_io on the same core
// inputs is polled over its own link: each STATUS, INFO, UPLOAD and RUMBLE record against the twin's reply; nothing
// while C_BIND bit 8 is clear; the causes standing at the bind, with a BIND record only beside the SECTOR tier; a
// STATUS torn by a second transfer abandoned; with the SECTOR tier, a REQUEST owed with a STATUS first.
// With MISTER_DISABLE_SPI_EVT (arm Y) the link's replies read 0 and the records are held to the driven values.
// With MISTER_OCRAM_LANE (arm A, beside the download and UIO tiers, with the SECTOR tier and in a second shape
// without it) capture LFRAMEs on the UIO select: each REPLY against the twin hps_io's in-band replies to the same
// words, odd and even frames, the tag echoed; a capture frame held while the EVT ring lacks len + 1 words, the OSD
// ring (and the SECTOR ring, with its tier) served meanwhile.
// With OCRAM_TB_LE (arm LE, the capture lane beside the events tier) the cases LE1-LE12 run, one per +le_case, with a
// reply device on opcode 0x62 for long captures; the osds' video side and, from LE1 on, the twins stand still.
// With OCRAM_TB_TWIN (arm J, plain only) the frozen pair of tb/golden/ runs beside the live one on the same bench
// inputs, and every output of the pair (OCRAM_TB_TWIN_OUTS, near the end) is compared with the gold one on every edge
// (the AXI handshake nets outside the HPS reset's window, where P1-5 changed the live engine); cases 30, 31, 32,
// S18, S19, M8, M9 and M10 (P1-5, 3.1.1, 3.1.2, the feeder's reset fix and requests that move while held, which the frozen
// pair predates) and 22 (the DIAG freeze, whose crossing 3.1.17 moved by clk_sys edges) do not run there.

`timescale 1ns/1ps
`default_nettype none

`ifdef MISTER_OCRAM_MOUNT0_SLOT
`define OCRAM_TB_MNT
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
`ifndef OCRAM_TB_MNT
`define OCRAM_TB_MNT
`endif
`endif

`ifndef MISTER_OCRAM_POLL
`define MISTER_OCRAM_POLL 12
`endif
`ifndef MISTER_OCRAM_MARK
`define MISTER_OCRAM_MARK 20
`endif

module ocram_tb;

localparam integer POLLC = `MISTER_OCRAM_POLL;
localparam integer MARKC = `MISTER_OCRAM_MARK;

// the board's mailbox base (sys/ocram_axi.sv's LW_OCRAM_AXI_HI) and AxPROT's non-secure bit: with MISTER_DE25 the
// Agilex 5's 0x0 and always non-secure, the GPO 27 knob inert; else the Cyclone V's 0xFFFF_0000 and the knob's
`ifdef MISTER_DE25
localparam [15:0] AXI_HI = 16'h0000;
localparam        NS_FIXED = 1;
`else
localparam [15:0] AXI_HI = 16'hFFFF;
localparam        NS_FIXED = 0;
`endif
localparam [15:0] H_HELLO = 16'h0000;
localparam [15:0] H_BIND  = 16'h0004;
localparam [15:0] H_LINE  = 16'h0008;
localparam [15:0] H_SECTOR = 16'h000C;
localparam [15:0] H_IDX2  = 16'h0018;
localparam [15:0] H_IDX3  = 16'h001C;
localparam [15:0] H_IDX4  = 16'h0020;
localparam [15:0] H_IDX1  = 16'h0014;
localparam [15:0] H_MARK1 = 16'h0034;
localparam [15:0] C_IDX1  = 16'h0094;
localparam [15:0] C_RING1 = 16'h00B4;
localparam [15:0] C_K9    = 16'h00F4;
`ifdef MISTER_OCRAM_FIO_RING
localparam [31:0] FRING = `MISTER_OCRAM_FIO_RING;
`else
localparam [31:0] FRING = 32'd10;
`endif
localparam [15:0] FIO_BASE = (FRING == 32'd13) ? 16'h7000 : 16'h1000;
localparam integer FIO_WORDS = 1 << FRING;
localparam [15:0] C_HELLO = 16'h0080;
localparam [15:0] C_VERSION = 16'h0084;
localparam [15:0] C_CAPS  = 16'h0088;
localparam [15:0] C_STATE = 16'h008C;
localparam [15:0] C_IDX2  = 16'h0098;
localparam [15:0] C_IDX3  = 16'h009C;
localparam [15:0] C_IDX4  = 16'h00A0;
localparam [15:0] C_BIND  = 16'h00A4;
localparam [15:0] C_RING2 = 16'h00B8;
localparam [15:0] C_RING3 = 16'h00BC;
localparam [15:0] C_RING4 = 16'h00C0;
localparam [15:0] C_K8    = 16'h00F0;
localparam [15:0] EVT_BASE = 16'h4000;
localparam integer EVT_WORDS = 2048;
localparam [15:0] OSD_BASE = 16'h2000;
localparam integer OSD_WORDS = 2048;
localparam [15:0] TS_BASE = 16'h7000;
localparam integer TS_WORDS = 8192;

localparam [31:0] C_HELLO_ARMED = 32'h4F43_0000;
localparam [31:0] C_HELLO_WAIT  = 32'h5754_0000;
localparam [31:0] C_HELLO_STOP  = 32'h5154_0000;
localparam [31:0] C_VERSION_1_0 = 32'h0001_0000;
localparam [31:0] MARK_HEADER   = 32'h2303_0028;
localparam [31:0] VERDICT_HEADER= 32'h2504_0008;
localparam [31:0] REQ_HEADER    = 32'h2100_0001;   // kind REQUEST, arg 0, len 1
localparam [31:0] C_RING2_OSD   = 32'h182C_0800;
localparam [31:0] C_RING3_EVT   = 32'h212C_1000;
localparam [31:0] C_RING4_TS    = 32'hF834_1C00;
localparam [31:0] C_RING4_SEC   = 32'h1034_1C00;   // kind 2 (SECTOR), no line, 8192 words at 0x7000
localparam [31:0] GPO_IO        = 32'h8000_0000;   // bit 31: the I/O view, RUN 0
localparam [31:0] GPO_RUN       = 32'h9000_0000;   // bit 31 and RUN
localparam [31:0] GPO_FRZ       = 32'h0200_0000;   // bit 25: the DIAG freeze knob

`ifdef MISTER_OCRAM_OSD
localparam OSD_B = 1;
`else
localparam OSD_B = 0;
`endif
`ifdef MISTER_OCRAM_DIAG
localparam TS_B = 1;
`else
localparam TS_B = 0;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
localparam SEC_B = 1;
`else
localparam SEC_B = 0;
`endif
`ifdef MISTER_OCRAM_FIO
localparam FIO_B = 1;
`else
localparam FIO_B = 0;
`endif
`ifdef MISTER_OCRAM_FIO_GAP
localparam integer FGAP = `MISTER_OCRAM_FIO_GAP;
`else
localparam integer FGAP = 4;
`endif
// kind 5 (LANE), line 5, 1024 words at 0x1000 (0x29680400), or 8192 at 0x7000 (0x29741C00)
localparam [31:0] C_RING1_FIO = (FRING == 32'd13) ? 32'h2974_1C00 : 32'h2968_0400;
// the select mask: the FPGA select; with MISTER_OCRAM_UIO also the UIO and OSD selects (no HDMI osd: not select 2)
`ifdef MISTER_OCRAM_FIO_SELS
localparam  [3:0] FSELS       = `MISTER_OCRAM_FIO_SELS;
`elsif MISTER_OCRAM_UIO
`ifdef MISTER_DEBUG_NOHDMI
localparam  [3:0] FSELS       = 4'b1011;
`else
localparam  [3:0] FSELS       = 4'b1111;
`endif
`else
localparam  [3:0] FSELS       = 4'b0010;
`endif
// passed to the master and the walker as sys_top passes OCRAM_FIO_SELS
localparam [31:0] C_K9_EXP    = {12'd0, FSELS, FGAP[15:0]};
`ifdef MISTER_OCRAM_SECTOR_FRAME
localparam integer SFRAME = `MISTER_OCRAM_SECTOR_FRAME;
`else
localparam integer SFRAME = 588;
`endif
`ifdef MISTER_OCRAM_SECTOR_GAP
localparam integer SGAP = `MISTER_OCRAM_SECTOR_GAP;
`else
localparam integer SGAP = 2;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
localparam integer SSLOT = `MISTER_OCRAM_SECTOR_SLOT;
`else
localparam integer SSLOT = 1;
`endif
`ifdef MISTER_OCRAM_MOUNT0_SLOT
localparam MNT0_B = 1;
localparam integer MSLOT0 = `MISTER_OCRAM_MOUNT0_SLOT;
`else
localparam MNT0_B = 0;
localparam integer MSLOT0 = 2;
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
localparam MNT1_B = 1;
localparam integer MSLOT1 = `MISTER_OCRAM_MOUNT1_SLOT;
`else
localparam MNT1_B = 0;
localparam integer MSLOT1 = 3;
`endif
`ifdef MISTER_OCRAM_MOUNT_FRAME
localparam integer MFRAME = `MISTER_OCRAM_MOUNT_FRAME;
`else
localparam integer MFRAME = 128;
`endif
localparam MNT_B = MNT0_B || MNT1_B;
localparam  [1:0] MNT_MASK = {MNT1_B != 0, MNT0_B != 0};
localparam integer MK  = MNT0_B ? 1 : 2;                  // the first declared mount slot's index
localparam integer MK2 = (MNT0_B && MNT1_B) ? 2 : 0;      // the other, 0 if none
`ifdef MISTER_OCRAM_BLKSZ
localparam  [2:0] MBLKSZ = `MISTER_OCRAM_BLKSZ;   // the mount slots' blocks: 128 words at 2, 256 at 3
`else
localparam  [2:0] MBLKSZ = 3'd2;
`endif
localparam integer MBW = 1 << (MBLKSZ + 5);       // a block's words
localparam integer MCN = MFRAME / MBW - 1;        // the longest request within the frame: its blk_cnt
localparam integer MCS = MCN ? MCN : 1;          // M1's blk_cnt step: 0, then the longest
localparam [15:0] H_IDX0  = 16'h0010;
localparam [15:0] C_IDX0  = 16'h0090;
localparam [15:0] C_RING0 = 16'h00B0;
localparam [15:0] C_K10   = 16'h00F8;
localparam [15:0] C_K11   = 16'h00FC;
localparam [15:0] MNT_BASE = 16'h6000;
localparam integer MNT_WORDS = 1024;
localparam [31:0] C_RING0_MNT = 32'h1028_1800;   // kind 2 (SECTOR), no line, 1024 words at 0x6000
localparam [31:0] C_K10_EXP = MNT0_B ? {8'h01, 4'd0, MSLOT0[3:0], 3'd0, MFRAME[12:0]} : 32'd0;
localparam [31:0] C_K11_EXP = MNT1_B ? {8'h01, 4'd0, MSLOT1[3:0], 3'd0, MFRAME[12:0]} : 32'd0;
localparam  [2:0] SBLKSZ = 3'd3;                 // a CD core's: 2,352-byte frames
// the SECTOR tier's C_K words: K0 {0, gap}, K1 {BLKSZ, wide}, K2 one descriptor, K4 {RD, slot, frame}, K5 32
localparam [31:0] C_K0_EXP = SGAP;
localparam [31:0] C_K1_EXP = {21'd0, SBLKSZ, 7'd0, 1'b1};
localparam [31:0] C_K4_EXP = {8'h01, 4'd0, SSLOT[3:0], 3'd0, SFRAME[12:0]};
`ifdef MENU_CORE
localparam integer ROWS = 20;
`else
localparam integer ROWS = 16;
`endif
localparam  [15:0] ROWS16 = ROWS;
// the removals' declared bits: C_CAPS 16 MISTER_DISABLE_SPI_BLK, 17 MISTER_DISABLE_SPI_OSD
`ifdef MISTER_DISABLE_SPI_BLK
localparam RMB_B = 1;
`else
localparam RMB_B = 0;
`endif
`ifdef MISTER_DISABLE_SPI_OSD
localparam RMO_B = 1;
`else
localparam RMO_B = 0;
`endif
// the events tier (MISTER_OCRAM_EVT): C_CAPS bit 11; its removal MISTER_DISABLE_SPI_EVT: bit 18
`ifdef MISTER_OCRAM_EVT
localparam EVT_B = 1;
`else
localparam EVT_B = 0;
`endif
`ifdef MISTER_DISABLE_SPI_EVT
localparam RME_B = 1;
`else
localparam RME_B = 0;
`endif
`ifdef MISTER_OCRAM_LANE
localparam LANE_B = 1;
`else
localparam LANE_B = 0;
`endif
localparam [31:0] C_CAPS_EXP = 32'h0000_0008 | (OSD_B ? 32'h4 : 32'h0) | ((TS_B || SEC_B) ? 32'h10 : 32'h0) |
                               (FIO_B ? 32'h2 : 32'h0) | (SEC_B ? 32'h400 : 32'h0) | (MNT_B ? 32'h1 : 32'h0)
                               | (RMB_B ? 32'h1_0000 : 32'h0) | (RMO_B ? 32'h2_0000 : 32'h0)
                               | (EVT_B ? 32'h800 : 32'h0) | (RME_B ? 32'h4_0000 : 32'h0)
                               | (LANE_B ? 32'h1000 : 32'h0);
localparam [31:0] C_K8_EXP   = {ROWS16, 16'd256};

localparam integer M_NORMAL = 0, M_SECURE_REFUSE = 1, M_NEVER = 2;

integer checks = 0, fails = 0;
integer seed = 1;

task check(input string what, input [31:0] got, input [31:0] exp);
	begin
		checks = checks + 1;
		if (got !== exp) begin
			fails = fails + 1;
			$display("FAIL %s: got %08h exp %08h", what, got, exp);
			if ($test$plusargs("first_fail")) begin        // a planted fault's run: caught
				$display("FAILED: %0d checks, %0d failures", checks, fails);
				$finish;
			end
		end
		else $display("pass %s = %08h", what, got);
	end
endtask

////////////////////////////////  clocks  ///////////////////////////////////

reg clk = 0;                 // clk_100m
always #5.0 clk = ~clk;
reg clk_host = 0;            // the host's own clock: 66.7 MHz, not a multiple of 100 MHz
always #7.5 clk_host = ~clk_host;
// 50 MHz, unrelated in phase to clk_100m; OCRAM_TB_SYS_HP_PS sets the half period in ps (14762: 33.8688 MHz, a CD core's;
// 25000: the Template's 20 MHz)
`ifdef OCRAM_TB_SYS_HP_PS
localparam real SYS_HP = `OCRAM_TB_SYS_HP_PS / 1000.0;
`else
localparam real SYS_HP = 10.0;
`endif
reg clk_sys = 0;
reg sys_run = 1'b1;          // 0 stops clk_sys low (the SECTOR tier's frozen-clock case)
initial begin #3.3; forever begin #(SYS_HP); clk_sys = sys_run ? ~clk_sys : 1'b0; end end
`ifdef OCRAM_TB_LE
// arm LE reads no picture: the osds' video side stands still; +le_case=N runs one of its cases, 0 those before LE1;
// the link twins' clock stops from LE1 on
wire clk_video = 1'b0;
reg     tw_on = 1'b1;
wire    clk_tw = clk_sys & tw_on;
`define OCRAM_TB_TWCLK clk_tw
integer le_case, seed0 = 1;
initial begin void'($value$plusargs("lw_seed=%d", seed0)); end
initial if (!$value$plusargs("le_case=%d", le_case)) le_case = -1;
`else
wire clk_video = clk_sys;
`define OCRAM_TB_TWCLK clk_sys
`endif

//////////////////////////////  the DUT  ////////////////////////////////////

reg  [31:0] gpo_reg = 32'd0;
wire [31:0] gpo = gpo_reg;
reg         hps_rst_n = 0;

wire        present_wire, line_out;
wire  [7:0] awid, wid, bid, arid, rid;
wire [31:0] awaddr, wdata, araddr, rdata;
wire  [3:0] awlen, awcache, wstrb, arlen, arcache;
wire  [2:0] awsize, awprot, arsize, arprot;
wire  [1:0] awburst, awlock, bresp, arburst, arlock, rresp;
wire  [4:0] awuser, aruser;
wire        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
wire        arvalid, arready, rlast, rvalid, rready;

// the consumer port and the OSD writer
wire        ocram_c0_req, ocram_c0_we;
wire [15:0] ocram_c0_off;
wire [31:0] ocram_c0_wdata;
wire        ocram_c0_grant, ocram_c0_done, ocram_c0_ok;
wire [31:0] ocram_c0_rdata;
wire        s_hello, s_live, s_tick, osd_bind;
wire        c0_rest, c0_fault, c0_mid, c0_open;
wire [15:0] osd_rows, osd_deepest;
wire  [2:0] sec_ask, c0_sbind;
wire        evt_stop, c0_sfault, c0_smid, c0_wide, rq_post, rq_start;
wire [31:0] rq_lba;
// the mount slots: the ring's levels and the records to the EVT writer
wire        c0_mfault, c0_mmid, m_post, m_write, m_wv, m_start, m_wtake, m_pub;
wire  [7:0] m_arg;
wire [10:0] m_len;
wire [31:0] m_lba, m_wd;
// the download tier: the ring's tail and levels, the mark line, and the player's side of lw_link
wire [15:0] f_tail;
wire        c0_ffault, c0_fmid, mark_out;
wire        p_own, p_hold, p_strobe;
wire  [3:0] p_sel;
wire [15:0] p_din;
wire        l_busy_m, l_wait_m;
// the events tier's port: the master's ask, hps_ocram_evt's offer (constants without MISTER_OCRAM_EVT)
wire        e_ask, e_v;
wire [41:0] e_d;
`ifndef MISTER_OCRAM_EVT
assign e_v = 1'b0;
assign e_d = 42'd0;
`endif
// the capture lane's REPLY between the walker and the master, and the link's reply word for the player
wire [15:0] e_free;
wire        p_post, p_wv, p_start, p_wtake;
wire  [7:0] p_arg;
wire [10:0] p_n;
wire [31:0] p_wd;
wire [15:0] l_dout_m;
// the SECTOR slot's core side (the window's xsec nets): the bench's consumer model drives the request
reg         x_reset = 1'b0, x_hps_ack = 1'b0, x_req = 1'b0, x_commit = 1'b0;
reg  [31:0] x_lba = 32'd0;
reg         x_wide = 1'b1;
wire        x_en, x_ack, x_wr;
wire [15:0] x_dat;
wire [13:0] x_adr;
// the mount slots' core side (the window's save-slot nets), {k = 2, k = 1}: the slot models drive them
reg   [1:0] mc_rd = 2'd0, mc_wr = 2'd0;
reg  [31:0] mc_lba1 = 32'd0, mc_lba2 = 32'd0;
reg   [5:0] mc_cnt1 = 6'd0, mc_cnt2 = 6'd0;
reg  [15:0] mc_din1 = 16'd0, mc_din2 = 16'd0;
wire  [1:0] xm_en, xm_ack;
wire [63:0] xm_lba = {(xm_en[1] & xm_ack[1]) ? {16'd0, mc_din2} : mc_lba2,
                      (xm_en[0] & xm_ack[0]) ? {16'd0, mc_din1} : mc_lba1};
wire        ocram_we;
wire [12:0] ocram_addr;
wire  [7:0] ocram_byte;
reg   [1:0] sel_m = 2'b00;   // both osd selects low: the quiet guard
reg         view_m = 1'b1;   // the I/O view

hps_ocram_master #(.SEC_SLOT(SSLOT), .SEC_FRAME(SFRAME), .SEC_GAP(SGAP), .SEC_BLKSZ(SBLKSZ), .FIO_GAP(FGAP),
                   .FIO_RING(FRING), .FIO_SELS(FSELS), .MNT0_SLOT(MSLOT0), .MNT1_SLOT(MSLOT1), .MNT_FRAME(MFRAME)) dut
(
	.clk(clk),
	.hps_rst_n(hps_rst_n),
	.gp_out(gpo),
	.present(present_wire),
	.line(line_out),
	.c0_req(ocram_c0_req), .c0_we(ocram_c0_we), .c0_off(ocram_c0_off), .c0_wdata(ocram_c0_wdata),
	.c0_grant(ocram_c0_grant), .c0_done(ocram_c0_done), .c0_ok(ocram_c0_ok), .c0_rdata(ocram_c0_rdata),
	.s_hello(s_hello), .s_live(s_live), .s_tick(s_tick), .osd_bind(osd_bind),
	.c0_rest(c0_rest), .c0_fault(c0_fault), .c0_mid(c0_mid), .c0_open(c0_open),
	.osd_rows(osd_rows), .osd_deepest(osd_deepest),
	.sec_ask(sec_ask), .evt_stop(evt_stop), .c0_sfault(c0_sfault), .c0_smid(c0_smid), .c0_sbind(c0_sbind),
	.c0_wide(c0_wide), .rq_post(rq_post), .rq_lba(rq_lba), .rq_start(rq_start),
	.f_tail(f_tail), .c0_ffault(c0_ffault), .c0_fmid(c0_fmid), .mark_line(mark_out),
	.e_ask(e_ask), .e_v(e_v), .e_d(e_d),
	.e_free(e_free), .p_post(p_post), .p_arg(p_arg), .p_n(p_n), .p_wv(p_wv), .p_wd(p_wd), .p_start(p_start),
	.p_wtake(p_wtake),
	.c0_mfault(c0_mfault), .c0_mmid(c0_mmid), .m_post(m_post), .m_write(m_write), .m_arg(m_arg), .m_len(m_len),
	.m_lba(m_lba), .m_wv(m_wv), .m_wd(m_wd), .m_start(m_start), .m_wtake(m_wtake), .m_pub(m_pub),
	.awid(awid), .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst),
	.awlock(awlock), .awcache(awcache), .awprot(awprot), .awuser(awuser), .awvalid(awvalid),
	.awready(awready),
	.wid(wid), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
	.arid(arid), .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
	.arlock(arlock), .arcache(arcache), .arprot(arprot), .aruser(aruser), .arvalid(arvalid),
	.arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready)
);

hps_ocram_rx #(.ROWS(ROWS), .OSD_EN(OSD_B), .SEC_EN(SEC_B), .FRAME(SFRAME), .GAP(SGAP), .FIO_EN(FIO_B),
               .FIO_GAP(FGAP), .MNT_EN(MNT_MASK), .MFRAME(MFRAME), .BLKSZ(MBLKSZ), .FIO_RING(FRING), .FIO_SELS(FSELS)) u_osd
(
	.clk(clk),
	.clk_sys(clk_sys),
	.gp_out25(gpo[25]),
	.s_hello(s_hello),
	.s_live(s_live),
	.s_tick(s_tick),
	.bind_en(osd_bind),
	.sec_ask(sec_ask),
	.evt_stop(evt_stop),
	.c_sfault(c0_sfault),
	.c_smid(c0_smid),
	.c_sbind(c0_sbind),
	.c_wide(c0_wide),
	.rq_post(rq_post),
	.rq_lba(rq_lba),
	.rq_start(rq_start),
	.c_rest(c0_rest),
	.c_fault(c0_fault),
	.c_mid(c0_mid),
	.c_open(c0_open),
	.osd_rows(osd_rows),
	.osd_deepest(osd_deepest),
	.c_req(ocram_c0_req),
	.c_we(ocram_c0_we),
	.c_off(ocram_c0_off),
	.c_wdata(ocram_c0_wdata),
	.c_grant(ocram_c0_grant),
	.c_done(ocram_c0_done),
	.c_ok(ocram_c0_ok),
	.c_rdata(ocram_c0_rdata),
	.sel(sel_m),
	.view(view_m),
	.we(ocram_we),
	.addr(ocram_addr),
	.dbyte(ocram_byte),
	.x_reset(x_reset), .x_hps_ack(x_hps_ack), .x_req(x_req), .x_lba(x_lba), .x_commit(x_commit), .x_wide(x_wide),
	.x_en(x_en), .x_ack(x_ack), .x_wr(x_wr), .x_dat(x_dat), .x_adr(x_adr),
	.f_tail(f_tail), .c_ffault(c0_ffault), .c_fmid(c0_fmid),
	.c_mfault(c0_mfault), .c_mmid(c0_mmid), .m_post(m_post), .m_write(m_write), .m_arg(m_arg), .m_len(m_len),
	.m_lba(m_lba), .m_wv(m_wv), .m_wd(m_wd), .m_start(m_start), .m_wtake(m_wtake), .m_pub(m_pub),
	.p_post(p_post), .p_arg(p_arg), .p_n(p_n), .p_wv(p_wv), .p_wd(p_wd), .e_free(e_free), .p_start(p_start),
	.p_wtake(p_wtake), .l_dout(l_dout_m),
	.xm_hps_ack(2'd0), .xm_rd(mc_rd), .xm_wr(mc_wr), .xm_lba(xm_lba), .xm_cnt({mc_cnt2, mc_cnt1}),
	.xm_en(xm_en), .xm_ack(xm_ack),
	.l_busy(l_busy_m), .l_wait(l_wait_m),
	.l_own(p_own), .l_hold(p_hold), .l_sel(p_sel), .l_strobe(p_strobe), .l_din(p_din)
);
// the walker's registered tail: out of idle it is the walked ring's, and no ring word or tail store is owed in idle
always @(posedge clk) begin
	if (u_osd.rd.wst != 4'd0 && u_osd.rd.tl_q !== u_osd.rd.tail[{u_osd.rd.ring, 4'd0} +: 16])
		merr("the walker's tl_q is not the walked ring's tail out of idle");
	if (u_osd.rd.wst == 4'd0 && (u_osd.rd.rd_pend || u_osd.rd.st_pend))
		merr("a ring word or tail store is owed while the walker is idle");
end

// The two real osd.v instances: A only over SPI, B only from the OCRAM writer.
reg         io_osd_a = 1'b0, io_strobe_a = 1'b0;
reg  [15:0] io_din_a = 16'd0;
`ifdef MISTER_DISABLE_SPI_OSD
// With MISTER_DISABLE_SPI_OSD osd A builds no SPI row write: each SPI row must change nothing in it, and the bench
// then writes the row into A through its tier port, so A stays the reference B is compared with.
reg         ref_we = 1'b0;
reg  [12:0] ref_addr = 13'd0;
reg   [7:0] ref_byte = 8'd0;
reg   [7:0] ref_row [0:255];
`endif

osd osd_spi
(
	.clk_sys(clk_sys),
	.io_osd(io_osd_a),
	.io_strobe(io_strobe_a),
	.io_din(io_din_a),
	.clk_video(clk_video),
	.din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0),
	.dout(), .de_out(), .vs_out(), .hs_out(),
	.osd_status(),
`ifdef MISTER_DISABLE_SPI_OSD
	.lw_we(ref_we), .lw_addr(ref_addr), .lw_byte(ref_byte)
`else
	.lw_we(1'b0), .lw_addr(13'd0), .lw_byte(8'd0)
`endif
);

osd osd_ocr
(
	.clk_sys(clk_sys),
	.io_osd(1'b0), .io_strobe(1'b0), .io_din(16'd0),
	.clk_video(clk_video),
	.din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0),
	.dout(), .de_out(), .vs_out(), .hs_out(),
	.osd_status(),
	.lw_we(ocram_we), .lw_addr(ocram_addr), .lw_byte(ocram_byte)
);

////////////////////////////////  the slave  ////////////////////////////////

// The 64 KB OCRAM, and the AXI3 slave of the fpga2hps bridge at 32 bits.
reg [31:0] mem [0:16383];
integer mi;
initial for (mi = 0; mi < 16384; mi = mi + 1) mem[mi] = 32'd0;

integer mode = M_NORMAL;
reg     fast_lat = 1'b0;               // the torture cases: a short latency and no ready delays
reg     inj_rd_en = 0, inj_wr_en = 0;
reg [15:0] inj_rd_addr = 0, inj_wr_addr = 0;
integer inj_rd_cnt = 0;       // the read injection fails this many reads of its address (0 or 1: once; -1: every one)
integer inj_wr_cnt = 0;       // the write injection, this many stores of its address (0 or 1: once)
// case 30 (P1-5): the write channel's readies (hold_w) or the read channel's (hold_r) held low, the rest normal
reg     hold_w = 0, hold_r = 0;
// the SECTOR cases' stalls: the next write of the data word stall_wd, or the next read of stall_ra, waits stall_n
reg     stall_w_en = 0, stall_r_en = 0, stall_on = 0;
reg [31:0] stall_wd = 0;
reg [15:0] stall_ra = 0;
integer stall_n = 3000;
// the transaction log: every completed transaction {we, off, data} while tl_on
reg     tl_on = 0;
integer tl_n = 0;
reg        tl_we  [0:4095];
reg [15:0] tl_off [0:4095];
reg [31:0] tl_dat [0:4095];

`ifdef OCRAM_TB_LE
integer lat_mode = 0;         // arm LE: 0 the bench's distribution, 1 near the rig's with a tail, 2 the rig's rate
`endif
function integer lat_pick;
	integer r;
	begin
`ifdef OCRAM_TB_RATE
		if (1) lat_pick = 10; else
`endif
`ifdef OCRAM_TB_LE
		if (lat_mode == 2) lat_pick = 10;              // the rig's rate (OCRAM_TB_RATE)
		else if (lat_mode == 1) begin
			r = ($random(seed) & 32'h7FFF_FFFF) % 1000;
			lat_pick = (r < 5) ? 200 + (($random(seed) & 32'h7FFF_FFFF) % 1801) : 8 + r % 13;
		end
		else
`endif
		if (fast_lat) lat_pick = 1;
		else begin
			r = ($random(seed) & 32'h7FFF_FFFF) % 1000;
			if (r < 50)        lat_pick = 1;
			else if (r < 950)  lat_pick = 20 + (($random(seed) & 32'h7FFF_FFFF) % 41);
			else               lat_pick = 200 + (($random(seed) & 32'h7FFF_FFFF) % 1801);
		end
	end
endfunction
function integer rdy_pick;
	begin
`ifdef OCRAM_TB_RATE
		if (1) rdy_pick = 0; else
`endif
		if (fast_lat) rdy_pick = 0;
		else rdy_pick = ($random(seed) & 32'h7FFF_FFFF) % 4;
	end
endfunction

// write channel
localparam [1:0] WS_IDLE = 0, WS_LAT = 1, WS_RSP = 2;
reg  [1:0]  wst = WS_IDLE;
reg         aw_seen = 0, w_seen = 0;
reg  [1:0]  awdly = 0, wdly = 0;
reg  [15:0] wlat = 0;
reg  [31:0] waddr_q = 0, wdata_q = 0;
reg  [2:0]  wprot_q = 0;
reg         werr_q = 0;
reg         bvalid_r = 0;
reg  [1:0]  bresp_r = 0;

assign awready = (mode != M_NEVER) && !hold_w && (wst == WS_IDLE) && !aw_seen && (awdly == 0);
assign wready  = (mode != M_NEVER) && !hold_w && (wst == WS_IDLE) && !w_seen && (wdly == 0);
assign bid     = 8'd0;
assign bresp   = bresp_r;
assign bvalid  = bvalid_r;

always @(posedge clk) begin
	if (!hps_rst_n) begin                 // the bridge resets with the HPS: its channels go idle
		wst <= WS_IDLE; aw_seen <= 1'b0; w_seen <= 1'b0;
		awdly <= 2'd0; wdly <= 2'd0; bvalid_r <= 1'b0;
	end
	else case (wst)
	WS_IDLE: begin
		bvalid_r <= 1'b0;
		if (awdly != 0) awdly <= awdly - 2'd1;
		if (wdly  != 0) wdly  <= wdly  - 2'd1;
		if (awvalid && awready) begin
			waddr_q <= awaddr;
			wprot_q <= awprot;
			aw_seen <= 1'b1;
			werr_q  <= (mode == M_SECURE_REFUSE && awprot[1] == 1'b0) ||
			           (inj_wr_en && (awaddr[15:0] == inj_wr_addr));
			if (inj_wr_en && (awaddr[15:0] == inj_wr_addr)) begin
				if (inj_wr_cnt > 1) inj_wr_cnt <= inj_wr_cnt - 1;
				else inj_wr_en <= 1'b0;
			end
		end
		if (wvalid && wready) begin wdata_q <= wdata; w_seen <= 1'b1; end
		if ((aw_seen || (awvalid && awready)) && (w_seen || (wvalid && wready))) begin
			wst <= WS_LAT;
			wlat <= lat_pick();
			if (stall_w_en && (w_seen ? wdata_q : wdata) == stall_wd) begin
				wlat <= stall_n; stall_w_en <= 1'b0; stall_on <= 1'b1;
			end
			awdly <= rdy_pick();
			wdly  <= rdy_pick();
			aw_seen <= 1'b0;
			w_seen  <= 1'b0;
		end
	end
	WS_LAT: begin
		if (wlat == 0) begin
			wst <= WS_RSP;
			bvalid_r <= 1'b1;
			bresp_r  <= werr_q ? 2'b10 : 2'b00;
		end
		else begin wlat <= wlat - 16'd1; bvalid_r <= 1'b0; end
	end
	WS_RSP: begin
		if (bready) begin                  // the handshake ends it; a stale valid would be taken
			bvalid_r <= 1'b0;
			if (bresp_r == 2'b00) mem[waddr_q[15:2]] <= wdata_q;
			if (tl_on && tl_n < 4096) begin
				tl_we[tl_n] = 1'b1; tl_off[tl_n] = waddr_q[15:0]; tl_dat[tl_n] = wdata_q; tl_n = tl_n + 1;
			end
			stall_on <= 1'b0;
			wst <= WS_IDLE;
		end
		else bvalid_r <= 1'b1;             // hold with its payload until BREADY
	end
	default: wst <= WS_IDLE;
	endcase
end

// read channel
localparam [1:0] RS_IDLE = 0, RS_LAT = 1, RS_RSP = 2;
reg  [1:0]  rst = RS_IDLE;
reg  [1:0]  ardy = 0;
reg  [15:0] rlat = 0;
reg  [31:0] raddr_q = 0, rdata_r = 0;
reg         rerr_q = 0;
reg         rvalid_r = 0;
reg  [1:0]  rresp_r = 0;

assign arready = (mode != M_NEVER) && !hold_r && (rst == RS_IDLE) && (ardy == 0);
assign rid     = 8'd0;
assign rdata   = rdata_r;
assign rresp   = rresp_r;
assign rlast   = 1'b1;
assign rvalid  = rvalid_r;

always @(posedge clk) begin
	if (!hps_rst_n) begin                 // the bridge resets with the HPS: its channels go idle
		rst <= RS_IDLE; ardy <= 2'd0; rvalid_r <= 1'b0;
	end
	else case (rst)
	RS_IDLE: if (ardy != 0) begin ardy <= ardy - 2'd1; rvalid_r <= 1'b0; end
	else if (arvalid && arready) begin
		raddr_q <= araddr;
		rdata_r <= mem[araddr[15:2]];
		rerr_q  <= (mode == M_SECURE_REFUSE && arprot[1] == 1'b0) ||
		           (inj_rd_en && (araddr[15:0] == inj_rd_addr));
		if (inj_rd_en && (araddr[15:0] == inj_rd_addr)) begin
			if (inj_rd_cnt > 1) inj_rd_cnt <= inj_rd_cnt - 1;
			else if (inj_rd_cnt >= 0) inj_rd_en <= 1'b0;
		end
		rlat <= lat_pick();
		if (stall_r_en && araddr[15:0] == stall_ra) begin rlat <= stall_n; stall_r_en <= 1'b0; stall_on <= 1'b1; end
		ardy <= rdy_pick();
		rst  <= RS_LAT;
	end
	RS_LAT: begin
		if (rlat == 0) begin rst <= RS_RSP; rvalid_r <= 1'b1; rresp_r <= rerr_q ? 2'b10 : 2'b00; end
		else begin rlat <= rlat - 16'd1; rvalid_r <= 1'b0; end
	end
	RS_RSP: begin
		if (rready) begin
			rvalid_r <= 1'b0; rst <= RS_IDLE; stall_on <= 1'b0;
			if (tl_on && tl_n < 4096) begin
				tl_we[tl_n] = 1'b0; tl_off[tl_n] = raddr_q[15:0]; tl_dat[tl_n] = rdata_r; tl_n = tl_n + 1;
			end
		end
		else rvalid_r <= 1'b1;
	end
	default: rst <= RS_IDLE;
	endcase
end

///////////////////////////////  the host  //////////////////////////////////

// The host's strongly-ordered peeks and pokes, and its GPO stores 60-600 ns apart on its own clock.
reg [15:0] host_tail = 16'd0;
integer    exp_ns = 0, exp_flood = 0;

task host_wait;
	begin
		repeat (4 + (($random(seed) & 32'h7FFF_FFFF) % 37)) @(posedge clk_host);
	end
endtask
task gpo_store(input [31:0] v);
	begin host_wait; gpo_reg = v; end
endtask
task poke(input [15:0] off, input [31:0] v);
	begin mem[off >> 2] = v; end
endtask
// The host's own tail store: the array and the monitor's idea of the host's tail move together.
task store_tail(input [15:0] t);
	begin mem[H_IDX3 >> 2] = {16'd0, t}; host_tail = t; end
endtask
task peek(input [15:0] off, output [31:0] v);
	begin v = mem[off >> 2]; end
endtask
function [31:0] evt_word(input [15:0] idx);
	evt_word = mem[(EVT_BASE + ((idx & (EVT_WORDS - 1)) << 2)) >> 2];
endfunction
function [31:0] v_of(input [31:0] g);
	v_of = g ^ {g[15:0], g[31:16]} ^ 32'h9E37_79B9;
endfunction

task zero_page;
	integer i;
	begin
		for (i = 0; i < 64; i = i + 1) mem[i] = 32'd0;
		host_tail = 16'd0;
	end
endtask

`ifdef MISTER_DE25
// lw_gp returns GPO to 0 with the HPS reset; a lost DDR clock lock (lock_loss) reaches hps_rst_n and leaves GPO
reg lock_loss = 1'b0;
always @(negedge hps_rst_n) if (!lock_loss) gpo_reg = 32'd0;
`endif

task reset_floor;
	begin
		mode = M_NORMAL;
		fast_lat = 1'b0;
		inj_rd_en = 0; inj_wr_en = 0; inj_rd_cnt = 0; inj_wr_cnt = 0;
		hold_w = 0; hold_r = 0;
		gpo_reg = GPO_IO;
		repeat (8) @(posedge clk);
		hps_rst_n = 0;
		repeat (12) @(posedge clk);
		hps_rst_n = 1;
		gpo_reg = GPO_IO;
		repeat (16) @(posedge clk);
		zero_page;
		exp_ns = 0; exp_flood = 0;
	end
endtask

task run_edge(input integer ns, input integer flood);
	reg [31:0] b;
	begin
		b = GPO_IO;
		if (ns)    b = b | 32'h0800_0000;
		if (flood) b = b | 32'h0400_0000;
		exp_ns = ns; exp_flood = flood;
		gpo_store(b);
		gpo_store(b | 32'h1000_0000);
	end
endtask

task wait_word(input [15:0] off, input [31:0] want, input integer us, output integer ok);
	integer n;
	reg [31:0] v;
	begin
		ok = 0;
		n = 0;
		while (!ok && n < us * 100) begin       // 1 us = 100 clk_100m cycles
			peek(off, v);
			if (v === want) ok = 1;
			else begin @(posedge clk); n = n + 1; end
		end
	end
endtask

task wait_armed(input integer us, output integer ok);
	begin wait_word(C_HELLO, C_HELLO_ARMED, us, ok); end
endtask
task wait_echo(input [15:0] nonce, input integer us, output integer ok);
	begin wait_word(C_HELLO, {16'h4F43, nonce}, us, ok); end
endtask
task wait_stopped(input integer us, output integer ok);
	begin wait_word(C_HELLO, C_HELLO_STOP, us, ok); end
endtask

task start_session(input integer ns, input integer flood, input integer line_en, input [15:0] nonce,
                   output integer ok);
	integer ok1, ok2;
	begin
		zero_page;
		poke(H_LINE, line_en ? 32'd8 : 32'd0);
		poke(H_IDX3, 32'd0);
		run_edge(ns, flood);
		wait_armed(1000, ok1);
		poke(H_HELLO, {16'h4F43, nonce});
		wait_echo(nonce, 1000, ok2);
		ok = ok1 && ok2;
		check($sformatf("session %04h: ARMED then the echo", nonce), ok, 1);
	end
endtask

////////////////////////////  the OSD models  ///////////////////////////////

reg [7:0] rowdata [0:4095];

task make_row(input integer row);
	integer j;
	begin
		for (j = 0; j < 256; j = j + 1)
			rowdata[row*256 + j] = ($random(seed) & 32'h7FFF_FFFF);
	end
endtask

task spi_word(input [15:0] w);
	begin
		@(negedge clk_sys); io_din_a = w; io_strobe_a = 1'b1;
		@(negedge clk_sys); io_strobe_a = 1'b0;
	end
endtask

// The SPI model's OSDCMDWRITE: 0x20 | row, then the row's 256 bytes, as osd.v's command protocol takes them.
task spi_row(input integer row);
	integer j;
`ifdef MISTER_DISABLE_SPI_OSD
	integer nb;
	reg [21:0] h0;
`endif
	begin
`ifdef MISTER_DISABLE_SPI_OSD
		for (j = 0; j < 256; j = j + 1) ref_row[j] = osd_spi.osd_buffer[row*256 + j];
		h0 = osd_spi.osd_h;
`endif
		@(negedge clk_sys); io_osd_a = 1'b1;
		spi_word(16'h0020 | row[15:0]);
		for (j = 0; j < 256; j = j + 1) spi_word({8'd0, rowdata[row*256 + j]});
		@(negedge clk_sys); io_osd_a = 1'b0;
		@(negedge clk_sys);
`ifdef MISTER_DISABLE_SPI_OSD
		nb = 0;
		for (j = 0; j < 256; j = j + 1) if (osd_spi.osd_buffer[row*256 + j] !== ref_row[j]) nb = nb + 1;
		check("MISTER_DISABLE_SPI_OSD: the 0x20 row write changes no byte of osd A", nb, 0);
		repeat (2) @(negedge clk_sys);
		check("MISTER_DISABLE_SPI_OSD: nor its highres (its box height)", osd_spi.osd_h, h0);
		for (j = 0; j < 256; j = j + 1) begin
			@(negedge clk_sys); ref_we = 1'b1; ref_addr = row*256 + j; ref_byte = rowdata[row*256 + j];
		end
		@(negedge clk_sys); ref_we = 1'b0;
		@(negedge clk_sys);
`endif
	end
endtask

task osd_clear;
	integer j;
	begin
		for (j = 0; j < ROWS*256; j = j + 1) begin
			osd_spi.osd_buffer[j] = 8'd0;
			osd_ocr.osd_buffer[j] = 8'd0;
		end
	end
endtask

task osd_compare(output integer bad);
	integer j;
	begin
		bad = 0;
		for (j = 0; j < ROWS*256; j = j + 1)
			if (osd_spi.osd_buffer[j] !== osd_ocr.osd_buffer[j]) begin
				bad = bad + 1;
				if (bad <= 4)
					$display("FAIL osd compare at %0d: SPI %02h, OCRAM %02h", j,
					         osd_spi.osd_buffer[j], osd_ocr.osd_buffer[j]);
			end
	end
endtask

// The host's OSD ring: records at the free-running word index osd_head, one head store publishes them.
integer osd_head = 0;
task osd_ring_put(input [15:0] wi, input [31:0] v);
	begin poke(OSD_BASE + ((wi & (OSD_WORDS - 1)) << 2), v); end
endtask
task osd_hdr(input [7:0] kind, input [7:0] arg, input [15:0] len);
	begin
		osd_ring_put(osd_head[15:0], {kind, arg, len});
		osd_head = osd_head + 1;
	end
endtask
task osd_word(input [31:0] v);
	begin osd_ring_put(osd_head[15:0], v); osd_head = osd_head + 1; end
endtask
task osd_publish;
	begin poke(H_IDX2, {16'd0, osd_head[15:0]}); end
endtask
task osd_publish_row(input integer row);
	integer j;
	reg [31:0] w;
	begin
		osd_hdr(8'h01, row[7:0], 16'd64);
		for (j = 0; j < 64; j = j + 1) begin
			w = {rowdata[row*256 + 4*j + 3], rowdata[row*256 + 4*j + 2],
			     rowdata[row*256 + 4*j + 1], rowdata[row*256 + 4*j]};
			osd_word(w);
		end
	end
endtask

//////////////////////////////  the monitor  ////////////////////////////////

// Every invariant of §3 on every cycle, and the bench's own copy of the counters and the records.
integer cyc = 0;
integer mon_err = 0;

task merr(input string what);
	begin
		mon_err = mon_err + 1;
		if (mon_err <= 8) $display("   protocol monitor at %0t: %s", $time, what);
	end
endtask

function in_evt(input [15:0] a);
	in_evt = (a >= EVT_BASE) && (a <= EVT_BASE + EVT_WORDS * 4 - 1);
endfunction
function in_osd(input [15:0] a);
	in_osd = (a >= OSD_BASE) && (a <= OSD_BASE + OSD_WORDS * 4 - 1);
endfunction
function in_ts(input [15:0] a);
	in_ts = (a >= TS_BASE) && (a <= TS_BASE + TS_WORDS * 4 - 1);
endfunction
function in_fio(input [15:0] a);
	in_fio = (a >= FIO_BASE) && (a <= FIO_BASE + FIO_WORDS * 4 - 1);
endfunction
function in_mnt(input [15:0] a);
	in_mnt = (a >= MNT_BASE) && (a <= MNT_BASE + MNT_WORDS * 4 - 1);
endfunction

reg [4:0]  rst_grace = 5'd0;
reg        awv_d = 0, wv_d = 0, arv_d = 0, bv_d = 0, rv_d = 0;
reg        awr_d = 1, wr_d = 1, arr_d = 1;
reg [31:0] awaddr_s = 0, wdata_s = 0, araddr_s = 0;
reg  [3:0] awlen_s = 0, awcache_s = 0, wstrb_s = 0, arlen_s = 0, arcache_s = 0;
reg  [2:0] awsize_s = 0, awprot_s = 0, arsize_s = 0, arprot_s = 0;
reg  [1:0] awburst_s = 0, awlock_s = 0, arburst_s = 0, arlock_s = 0;
reg  [4:0] awuser_s = 0, aruser_s = 0;
reg  [7:0] awid_s = 0, wid_s = 0, arid_s = 0;
reg        wlast_s = 0;

reg        w_out = 0, r_out = 0;
reg        w_counted = 0, r_counted = 0;
reg [15:0] w_off_q = 0, r_off_q = 0;
reg [31:0] w_data_q = 0;
integer    w_t0 = 0, r_t0 = 0;

integer txn_starts = 0, txn_done = 0;
// Case 27's bound: the design note's "at most one transaction for each requester above". A step-4 EVT tail
// re-read launched while a consumer waits is a transaction that consumer sits behind; line_yield_q lets at most
// one of those through between two consumer grants. A no-consumer-request cycle clears the yield (and is no
// delay to anyone), so the counter lapses there too. line_rr_all proves the re-reads did happen.
integer rr_wait_since = 0;   // such re-reads since the last grant, in a run of continuously waiting consumers
integer rr_wait_max = 0;     // the longest such run between two consumer grants
integer grants_all = 0;      // the consumer grants seen (either port)
integer line_rr_all = 0;     // every step-4 EVT tail re-read
reg     first_arm = 0, first_seen = 0;
integer first_off = 0;
reg     first_we = 0;

// the monitor's counters (cleared at each hello, as the DIAG module's are)
integer m_rd = 0, m_wr = 0, m_rd_sum = 0, m_wr_sum = 0;
integer m_rd_max = 0, m_wr_max = 0, m_rd_min = 16'hFFFF, m_wr_min = 16'hFFFF;
integer m_rd_err = 0, m_wr_err = 0;
integer m_rd_hist [0:15];
integer m_wr_hist [0:15];
integer m_hello = 0;
integer m_term = 0;
integer m_hidx_reads = 0, m_hello_reads = 0;
integer m_deepest = 0;
integer rq_published = 0;    // REQUEST records whose head store was seen
integer bind_published = 0, mrq_published = 0, wr_published = 0;   // BIND, mount REQUEST and WRITE records
reg     bind_owed = 0;        // a C_BIND store outside a hello whose BIND record has not begun
integer cbind_st = 0;         // C_BIND stores started (3.1.1: a failed one is made again)
// 3.1.1: an EVT header or payload store answered non-OKAY did not land; the next EVT store is that store again
reg        ev_rt = 0;
reg [15:0] ev_rt_off = 0;
reg [31:0] ev_rt_dat = 0;
reg [7:0] bind_val = 0;       // that store's C_BIND[7:0]
reg     wr_ack_at_pub = 0;    // a mount slot's ack was up at the last WRITE's head store
integer wtakes = 0;           // WRITE words the master has taken
integer tail_seen = 0;        // the master's last-read EVT tail, not the host's last store

// the EVT records
integer rec_writes = 0;       // words of the current record, the header included
integer rec_len_m = 0;
integer rec_kind_m = 0;
integer rec_arg_m = 0;
integer pub_words = 0;        // every EVT word published since the hello
integer pub_head = 0;         // the last C_IDX[3] store
integer mark_started = 0, mark_published = 0, verdict_started = 0, verdict_published = 0;
integer last_mark_start = 0, gap_min = 1000000, gap_max = 0, gap_n = 0;

// the hello's stores, in the order the master made them
integer hseq_n = 0;
reg [15:0] hseq_addr [0:31];
reg [31:0] hseq_data [0:31];
reg in_hello = 0;

// the snapshot and the records the host has consumed
reg     snap_arm = 0, snap_taken = 0, snap_done = 0;
integer snap_seq = 0, mark_consumed = 0;
integer s_rd = 0, s_wr = 0, s_rd_sum = 0, s_wr_sum = 0, s_hcnt = 0, s_deepest = 0;
integer s_rd_max = 0, s_wr_max = 0, s_rd_min = 0, s_wr_min = 0, s_rd_err = 0, s_wr_err = 0;
integer s_ns = 0, s_flood = 0;
integer s_rd_hist [0:15];
integer s_wr_hist [0:15];
reg [31:0] vd_last [0:7];
integer    rq_n = 0;              // REQUEST records the host has taken
reg [31:0] rq_lba_log [0:255];
// the SECTOR tier's other records as the host takes them: every record's {kind, arg} in order, the BIND args, the
// mount REQUESTs' {arg, LBA}, the last WRITE's arg, LBA and words
integer    ev_n = 0;
reg [15:0] ev_log [0:1023];
// the events tier's records as the host takes them: {kind, arg} and up to four payload words each
integer    evd_n = 0, evd_published = 0, evd_abandoned = 0;
// the capture lane's REPLY records as the host takes them: the header and the payload words, from rp_at[i]
integer    rp_n = 0, rp_published = 0, rp_wn = 0;
reg [31:0] rp_hdr [0:1023];
integer    rp_at [0:1023];
reg [31:0] rp_w [0:32767];
reg [15:0] evd_ka [0:1023];
reg [31:0] evd_w [0:4095];
integer    bind_n = 0;
reg  [7:0] bind_log [0:255];
integer    mrq_n = 0;
reg  [7:0] mrq_arg [0:255];
reg [31:0] mrq_lba [0:255];
integer    wr_n = 0, wr_len = 0;
reg  [7:0] wr_arg = 0;
reg [31:0] wr_lba = 0;
reg [31:0] wr_w [0:1023];
integer vd_seen = 0;

`ifdef MISTER_OCRAM_LANE
// the capture order (docs/OCRAM_MAILBOX.md, "Capture"): captures ring 1's tail passed with their REPLY's head answered
// OKAY before the tail store began, answered non-OKAY, with none as the EVT ring had stopped, and out of order
integer    ord_ok = 0, ord_fail = 0, ord_stop = 0, ord_bad = 0;
integer    ord_retry = 0;                 // of ord_ok, the REPLYs whose last payload store was made again
reg [15:0] ord_tail = 0, ord_last = 0;    // ring 1's tail as last stored; the open REPLY's last payload word
reg [31:0] ord_h = 0, ord_rh = 0;
reg        ord_open = 0, ord_fly = 0, ord_have = 0, ord_good = 0, ord_rt = 0;
task ord_err(input string what);
	begin ord_bad = ord_bad + 1; merr(what); end
endtask
// a store of ring 1's tail begins: each capture frame it passes, read from the ring, has its REPLY's head behind it
task ord_pass(input [15:0] to);
	begin
		while (ord_tail != to) begin
			ord_h = mem[(FIO_BASE + ((ord_tail & (FIO_WORDS - 1)) << 2)) >> 2];
			if (ord_h[31:24] == 8'h30 && ord_h[18] && FSELS[ord_h[17:16]] && ord_h[15:0] != 0 && ord_h[15:0] <= 1020) begin
				if (!ord_have) begin
					if (dut.stopped_q) ord_stop = ord_stop + 1;
					else ord_err("ring 1's tail passes a capture before its REPLY's head store is answered");
				end
				else if (ord_rh[23:0] !== ord_h[23:0]) ord_err("ring 1's tail passes a capture behind another's REPLY");
				else if (ord_good) begin ord_ok = ord_ok + 1; ord_retry = ord_retry + ord_rt; end
				else ord_fail = ord_fail + 1;
				ord_have = 0;
			end
			ord_h[15:0] = ord_tail + ord_h[15:0] + 16'd1;
			if (((to - ord_h[15:0]) & 16'h8000) != 0) begin ord_err("ring 1's tail inside a frame"); ord_h[15:0] = to; end
			ord_tail = ord_h[15:0];
		end
	end
endtask
`endif

function integer bin_of(input integer lat);
	begin
		if (lat < 64)        bin_of = lat / 8;
		else if (lat < 128)  bin_of = 8;
		else if (lat < 256)  bin_of = 9;
		else if (lat < 512)  bin_of = 10;
		else if (lat < 1024) bin_of = 11;
		else if (lat < 2048) bin_of = 12;
		else if (lat < 4096) bin_of = 13;
		else if (lat < 65536)bin_of = 14;
		else                 bin_of = 15;
	end
endfunction

function [31:0] snap_word(input integer i);
	begin
		snap_word = 32'd0;
		case (i)
		0:  snap_word = (s_hcnt << 24) | (s_flood << 17) | (s_ns << 16) | s_deepest;
		1:  snap_word = s_rd;
		2:  snap_word = s_wr;
		3:  snap_word = (s_rd_max << 16) | s_rd_min;
		4:  snap_word = (s_wr_max << 16) | s_wr_min;
		5:  snap_word = s_rd_sum;
		6:  snap_word = s_wr_sum;
		7:  snap_word = (s_rd_err << 16) | s_wr_err;
		default: begin
			if (i < 24) snap_word = s_rd_hist[i - 8];
			else        snap_word = s_wr_hist[i - 24];
		end
		endcase
	end
endfunction

task mon_stat_clear;
	begin
		gap_min = 1000000; gap_max = 0; gap_n = 0;
	end
endtask

always @(posedge clk) begin
	integer lat, b, gap, hi;
	reg rt_now;
	cyc = cyc + 1;
	if (!hps_rst_n) begin
		rst_grace = 5'd16;
		w_out = 0; r_out = 0;
		ev_rt = 0;
	end
	else if (rst_grace != 0) rst_grace = rst_grace - 1;

	// valid stability: while a valid is held without its ready, it and its payloads hold
	if (rst_grace == 0) begin
		if (awv_d && !awr_d && (!awvalid || awaddr !== awaddr_s || awlen !== awlen_s ||
		    awsize !== awsize_s || awburst !== awburst_s || awlock !== awlock_s ||
		    awcache !== awcache_s || awprot !== awprot_s || awuser !== awuser_s || awid !== awid_s))
			merr("AWVALID or its payload changed before AWREADY");
		if (wv_d && !wr_d && (!wvalid || wdata !== wdata_s || wstrb !== wstrb_s ||
		    wlast !== wlast_s || wid !== wid_s))
			merr("WVALID or its payload changed before WREADY");
		if (arv_d && !arr_d && (!arvalid || araddr !== araddr_s || arlen !== arlen_s ||
		    arsize !== arsize_s || arburst !== arburst_s || arlock !== arlock_s ||
		    arcache !== arcache_s || arprot !== arprot_s || aruser !== aruser_s || arid !== arid_s))
			merr("ARVALID or its payload changed before ARREADY");
		if (bvalid && !bready) merr("BVALID without BREADY");
		if (rvalid && !rready) merr("RVALID without RREADY");
	end
	if (awvalid && !awready) begin
		awaddr_s = awaddr; awlen_s = awlen; awsize_s = awsize; awburst_s = awburst;
		awlock_s = awlock; awcache_s = awcache; awprot_s = awprot; awuser_s = awuser; awid_s = awid;
	end
	if (wvalid && !wready) begin wdata_s = wdata; wstrb_s = wstrb; wlast_s = wlast; wid_s = wid; end
	if (arvalid && !arready) begin
		araddr_s = araddr; arlen_s = arlen; arsize_s = arsize; arburst_s = arburst;
		arlock_s = arlock; arcache_s = arcache; arprot_s = arprot; aruser_s = aruser; arid_s = arid;
	end
	// the constants of §3, on every cycle a valid is asserted
	if (awvalid) begin
		if (awlen !== 4'd0 || awsize !== 3'b010 || awburst !== 2'b01 || awlock !== 2'b00 ||
		    awcache !== 4'b0000 || awuser !== 5'd0 || awid !== 8'd0) merr("a write address constant");
		if (awaddr[31:16] !== AXI_HI) merr("AWADDR's upper half");
		if (!((awaddr[15:0] >= 16'h0080 && awaddr[15:0] <= 16'h00FF) || in_evt(awaddr[15:0])))
			merr("AWADDR outside the fabric half and the EVT span");
		if (awprot !== {1'b0, exp_ns[0] | NS_FIXED[0], 1'b0}) merr("AWPROT");
	end
	if (wvalid) begin
		if (wstrb !== 4'hF || wlast !== 1'b1 || wid !== 8'd0) merr("a write data constant");
	end
	if (arvalid) begin
		if (arlen !== 4'd0 || arsize !== 3'b010 || arburst !== 2'b01 || arlock !== 2'b00 ||
		    arcache !== 4'b0000 || aruser !== 5'd0 || arid !== 8'd0) merr("a read address constant");
		if (araddr[31:16] !== AXI_HI) merr("ARADDR's upper half");
		if (!(araddr[15:0] === H_HELLO || araddr[15:0] === H_BIND || araddr[15:0] === H_LINE ||
		      araddr[15:0] === H_IDX2 || araddr[15:0] === H_IDX3 || araddr[15:0] === H_IDX4 ||
		      (SEC_B && araddr[15:0] === H_SECTOR) ||
		      (MNT_B && (araddr[15:0] === H_IDX0 || in_mnt(araddr[15:0]))) ||
		      (FIO_B && (araddr[15:0] === H_IDX1 || araddr[15:0] === H_MARK1 || in_fio(araddr[15:0]))) ||
		      in_osd(araddr[15:0]) || in_ts(araddr[15:0])))
			merr("ARADDR outside the control page's host half and the ring spans");
		if (arprot !== {1'b0, exp_ns[0] | NS_FIXED[0], 1'b0}) merr("ARPROT");
	end

	// transaction starts and completions
	if (awvalid && !awv_d) begin
		if (w_out || r_out) merr("a write starts while a transaction is in flight");
		txn_starts = txn_starts + 1;
		w_out = 1;
		w_off_q = awaddr[15:0];
		w_data_q = wdata;
		w_t0 = cyc;
		w_counted = !in_evt(awaddr[15:0]) &&
		            !((awaddr[15:0] == C_HELLO) && (wdata == C_HELLO_STOP));
		if (first_arm && !first_seen) begin
			first_off = awaddr[15:0]; first_we = 1; first_seen = 1;
		end
	end
	if (arvalid && !arv_d) begin
		if (w_out || r_out) merr("a read starts while a transaction is in flight");
		txn_starts = txn_starts + 1;
		r_out = 1;
		r_off_q = araddr[15:0];
		r_t0 = cyc;
		r_counted = 1;
		if (first_arm && !first_seen) begin
			first_off = araddr[15:0]; first_we = 0; first_seen = 1;
		end
	end
	if (bvalid && bready && w_out) begin
		w_out = 0;
		txn_done = txn_done + 1;
		if (w_counted) begin
			lat = cyc - w_t0;
			m_wr = m_wr + 1;
			m_wr_sum = m_wr_sum + lat;
			b = (lat > 65535) ? 65535 : lat;
			if (b > m_wr_max) m_wr_max = b;
			if (b < m_wr_min) m_wr_min = b;
			if (bresp != 2'b00 && m_wr_err < 65535) m_wr_err = m_wr_err + 1;
			m_wr_hist[bin_of(lat)] = m_wr_hist[bin_of(lat)] + 1;
		end
		if (w_off_q == C_HELLO && w_data_q == C_HELLO_STOP) m_term = m_term + 1;
		// a store answered non-OKAY did not land (3.1.1): a failed C_BIND store owes no BIND record, and a failed
		// EVT header or payload store leaves its record, to be made again as the next EVT store
		if (bresp != 2'b00 && w_off_q == C_BIND) bind_owed = 0;
		if (bresp != 2'b00 && in_evt(w_off_q)) begin
			ev_rt = 1; ev_rt_off = w_off_q; ev_rt_dat = w_data_q;
			if (rec_writes > 0) rec_writes = rec_writes - 1;
		end
		if (w_off_q == C_HELLO && w_data_q[31:16] == 16'h4F43 && w_data_q[15:0] != 16'd0)
			m_hello = m_hello + 1;
`ifdef MISTER_OCRAM_LANE
		if (ord_open && w_off_q == ord_last && bresp != 2'b00) ord_rt = 1;
		if (ord_fly && w_off_q == C_IDX3) begin
			if (ord_have) ord_err("a second REPLY's head before ring 1's tail passed the first one's frame");
			ord_fly = 0; ord_have = 1; ord_good = bresp == 2'b00;
		end
`endif
	end
	if (rvalid && rready && r_out) begin
		r_out = 0;
		txn_done = txn_done + 1;
		if (r_off_q == H_IDX3) begin
			m_hidx_reads = m_hidx_reads + 1;
			tail_seen = rdata[15:0];
			b = (pub_head - tail_seen) & 16'hFFFF;
			if (b <= EVT_WORDS && b > m_deepest) m_deepest = b;
		end
		if (r_off_q == H_HELLO) m_hello_reads = m_hello_reads + 1;
		if (r_counted) begin
			lat = cyc - r_t0;
			m_rd = m_rd + 1;
			m_rd_sum = m_rd_sum + lat;
			b = (lat > 65535) ? 65535 : lat;
			if (b > m_rd_max) m_rd_max = b;
			if (b < m_rd_min) m_rd_min = b;
			if (rresp != 2'b00 && m_rd_err < 65535) m_rd_err = m_rd_err + 1;
			m_rd_hist[bin_of(lat)] = m_rd_hist[bin_of(lat)] + 1;
		end
	end

	// the hello's stores, in order: from the C_VERSION store to the C_HELLO echo
	if (awvalid && !awv_d && awaddr[15:0] >= 16'h0080 && awaddr[15:0] <= 16'h00FF) begin
		if (!in_hello && awaddr[15:0] == C_VERSION && wdata == C_VERSION_1_0) begin
			in_hello = 1; hseq_n = 0;
		end
		if (in_hello) begin
			hseq_addr[hseq_n] = awaddr[15:0];
			hseq_data[hseq_n] = wdata;
			if (hseq_n < 31) hseq_n = hseq_n + 1;
			if (awaddr[15:0] == C_HELLO) in_hello = 0;
		end
	end

	// the DIAG counters clear at a hello: the C_VERSION store is its first transaction
	if (awvalid && !awv_d && awaddr[15:0] == C_VERSION && wdata == C_VERSION_1_0) begin
		m_rd = 0; m_wr = 0; m_rd_sum = 0; m_wr_sum = 0;
		m_rd_max = 0; m_wr_max = 0; m_rd_min = 16'hFFFF; m_wr_min = 16'hFFFF;
		m_rd_err = 0; m_wr_err = 0;
		for (b = 0; b < 16; b = b + 1) begin m_rd_hist[b] = 0; m_wr_hist[b] = 0; end
		m_deepest = 0; tail_seen = 0;
		pub_words = 0; pub_head = 0; rec_writes = 0; ev_rt = 0;
`ifdef MISTER_OCRAM_LANE
		ord_tail = 0; ord_open = 0; ord_fly = 0; ord_have = 0;
`endif
		mark_started = 0; mark_published = 0; verdict_started = 0; verdict_published = 0;
		mark_consumed = 0;
		bind_owed = 0;
	end
	if (dut.stopped_q) bind_owed = 0;            // a stopped EVT ring owes no record
	if (dut.m_wtake) wtakes = wtakes + 1;

	if (awvalid && !awv_d && awaddr[15:0] == C_BIND) cbind_st = cbind_st + 1;
	// every C_BIND store outside a hello is followed by its BIND record before any other record
	if (SEC_B && awvalid && !awv_d && awaddr[15:0] == C_BIND && !in_hello) begin
		// (a record the EVT ring's fault abandoned stays half-written in the monitor's count)
		if (rec_writes != 0 && !dut.stopped_q) merr("a C_BIND store inside an EVT record");
		if (bind_owed) merr("a C_BIND store before the last one's BIND record");
		bind_owed = !dut.stopped_q;
		bind_val = wdata[7:0];
	end

`ifdef MISTER_OCRAM_EVT
	// a STATUS record the master abandoned (its head never stored): its words are forgotten
	if (dut.ev_abandon) begin rec_writes = 0; evd_abandoned = evd_abandoned + 1; end
`endif
	// the event-ring accounting from the stores the master makes
	if (awvalid && !awv_d) begin
		if (in_evt(awaddr[15:0])) begin
			// a store made again after a non-OKAY answer is that store: same place, same word, no new header
			rt_now = ev_rt;
			if (ev_rt && (awaddr[15:0] !== ev_rt_off || wdata !== ev_rt_dat))
				merr("the EVT store after a failed one is not that store again");
			ev_rt = 0;
			// this record's next 16-bit index; every EVT write is in the record being written, in its place,
			// and never over a word the host has not consumed
			b = (pub_words + rec_writes) & 16'hFFFF;
			if (rec_writes == 0 && !rt_now) begin
				rec_len_m = wdata[15:0];
				rec_kind_m = wdata[31:24];
				rec_arg_m = wdata[23:16];
				if (rec_kind_m == 8'h23) begin
					if (wdata !== MARK_HEADER) merr("a MARK header word");
					if (mark_started > 0) begin
						gap = cyc - last_mark_start;
						if (gap < gap_min) gap_min = gap;
						if (gap > gap_max) gap_max = gap;
						gap_n = gap_n + 1;
					end
					last_mark_start = cyc;
					if (snap_arm) begin
						s_rd = m_rd; s_wr = m_wr; s_rd_sum = m_rd_sum; s_wr_sum = m_wr_sum;
						s_rd_max = m_rd_max; s_wr_max = m_wr_max;
						s_rd_min = m_rd_min; s_wr_min = m_wr_min;
						s_rd_err = m_rd_err; s_wr_err = m_wr_err;
						for (hi = 0; hi < 16; hi = hi + 1) begin
							s_rd_hist[hi] = m_rd_hist[hi]; s_wr_hist[hi] = m_wr_hist[hi];
						end
						s_hcnt = m_hello; s_deepest = m_deepest;
						s_ns = exp_ns[0]; s_flood = exp_flood[0];
						snap_seq = mark_started;
						snap_taken = 1;
						snap_arm = 0;
					end
					mark_started = mark_started + 1;
				end else if (rec_kind_m == 8'h25) begin
					if (wdata !== VERDICT_HEADER) merr("a VERDICT header word");
					verdict_started = verdict_started + 1;
				end else if (SEC_B && rec_kind_m == 8'h21) begin
					if (wdata[15:0] !== 16'd1 || (wdata[17:16] == 2'd0 && wdata[23:16] !== 8'd0) ||
					    (wdata[17:16] == 2'd1 && !MNT0_B) || (wdata[17:16] == 2'd2 && !MNT1_B) || wdata[17:16] == 2'd3)
						merr("a REQUEST header word");
				end else if (MNT_B && rec_kind_m == 8'h26) begin
					if (wdata[15:0] !== ((wdata[23:18] + 16'd1) << (MBLKSZ + 5)) + 16'd1 ||
					    !(wdata[17:16] == 2'd1 || wdata[17:16] == 2'd2))
						merr("a WRITE header word");
				end else if (SEC_B && rec_kind_m == 8'h27) begin
					if (wdata[15:0] !== 16'd0) merr("a BIND header's length");
				end else if (EVT_B && rec_kind_m == 8'h20) begin
					if (wdata !== 32'h2000_0004) merr("a STATUS header word");
				end else if (EVT_B && (rec_kind_m == 8'h28 || rec_kind_m == 8'h29)) begin
					if (wdata[15:0] !== 16'd0) merr("an INFO or UPLOAD header's length");
				end else if (EVT_B && rec_kind_m == 8'h2A) begin
					if (wdata[15:0] !== 16'd1 || wdata[23:16] > 8'd5) merr("a RUMBLE header word");
				end else if (LANE_B && rec_kind_m == 8'h22) begin
					if (wdata[15:0] == 16'd0 || wdata[15:0] > 16'd1020 || !wdata[18]) merr("a REPLY header word");
`ifdef MISTER_OCRAM_LANE
					ord_rh = wdata; ord_open = 1; ord_rt = 0;
					ord_last = EVT_BASE + (((pub_words + wdata[15:0]) & (EVT_WORDS - 1)) << 2);
`endif
				end else merr("an EVT header of an unknown kind");
				if (SEC_B && bind_owed) begin
					if (rec_kind_m != 8'h27) merr("a record between a C_BIND store and its BIND");
					else if (wdata[23:16] !== bind_val) merr("the BIND record's arg is not the stored C_BIND[7:0]");
					bind_owed = 0;
				end
				else if (SEC_B && rec_kind_m == 8'h27) merr("a BIND record with no C_BIND store before it");
			end else if (rec_writes > rec_len_m) begin
				merr("an EVT record longer than its header's length");
			end
			if (((awaddr[15:2] - (EVT_BASE >> 2)) & (EVT_WORDS - 1)) !== (b & (EVT_WORDS - 1)))
				merr("an EVT word outside its record's place");
			if (((b - host_tail) & 16'hFFFF) < ((pub_words - host_tail) & 16'hFFFF) &&
			    ((pub_words - host_tail) & 16'hFFFF) <= EVT_WORDS)
				merr("an EVT word stored over one the host has not consumed");
			rec_writes = rec_writes + 1;
		end
		if (awaddr[15:0] == C_IDX3) begin
			if (ev_rt) merr("the head stored while a failed EVT store is owed again");
			if (rec_writes > 0) begin
				if (rec_writes !== 1 + rec_len_m) merr("the head stored before the record's last word");
				if (wdata[15:0] !== ((pub_words + rec_writes) & 16'hFFFF)) merr("the published head");
				pub_head = wdata[15:0];
				pub_words = pub_words + rec_writes;
				if (rec_kind_m == 8'h23) mark_published = mark_published + 1;
				else if (rec_kind_m == 8'h21 && rec_arg_m == 0) rq_published = rq_published + 1;
				else if (rec_kind_m == 8'h21) mrq_published = mrq_published + 1;
				else if (rec_kind_m == 8'h26) begin
					wr_published = wr_published + 1;
					wr_ack_at_pub = |xm_ack;
				end
				else if (rec_kind_m == 8'h27) bind_published = bind_published + 1;
				else if (EVT_B && (rec_kind_m == 8'h20 || rec_kind_m == 8'h28 || rec_kind_m == 8'h29 ||
				                   rec_kind_m == 8'h2A)) evd_published = evd_published + 1;
`ifdef MISTER_OCRAM_LANE
				else if (rec_kind_m == 8'h22) begin rp_published = rp_published + 1; ord_open = 0; ord_fly = 1; end
`endif
				else verdict_published = verdict_published + 1;
				b = (pub_head - (tail_seen & 16'hFFFF)) & 16'hFFFF;
				if (b <= EVT_WORDS && b > m_deepest) m_deepest = b;
				rec_writes = 0;
			end else if (wdata == 32'd0) begin
				pub_words = 0; pub_head = 0;       // the hello's C_IDX[3] = 0
			end else merr("a C_IDX3 store with a half-written record");
		end
	end

`ifdef MISTER_OCRAM_LANE
	if (awvalid && !awv_d && awaddr[15:0] == C_IDX1 && !in_hello) ord_pass(wdata[15:0]);
`endif

	// the line's back-to-back tail re-read and the consumers' turns: between two turns at most one step-4
	// re-read is launched (line_yield_q), so a consumer waits at most one transaction for the line
	if (arvalid && !arv_d && (araddr[15:0] === H_IDX3) && (dut.poll_step == 3'd4)) begin
		line_rr_all = line_rr_all + 1;
		if (dut.consumer_req) rr_wait_since = rr_wait_since + 1;
	end
	if (dut.gnt[5] || dut.gnt[6]) begin          // a record's store or the C_BIND store is a turn too
		if (grants_all > 0 && rr_wait_since > rr_wait_max) rr_wait_max = rr_wait_since;
		rr_wait_since = 0;
	end
	if (dut.c0_go || dut.c1_go) begin
		if (grants_all > 0 && rr_wait_since > rr_wait_max) rr_wait_max = rr_wait_since;
		rr_wait_since = 0;
		grants_all = grants_all + 1;
	end
	else if (!dut.consumer_req) rr_wait_since = 0;

	// the edge detectors, for the next cycle's rise and stability checks
	awv_d = awvalid; awr_d = awready; wv_d = wvalid; wr_d = wready;
	arv_d = arvalid; arr_d = arready; bv_d = bvalid; rv_d = rvalid;
end

// The lines' re-reads (poll steps 4 and 7) against the stores they yield to, both ways round, in every shape
integer lt_rw = 0, lt_rw_max = 0;        // re-reads launched while a record's store or the C_BIND store waits
integer lt_turns = 0, lt_turns_max = 0;  // turns granted since the last re-read, a line being re-read
integer lt_cyc = 0, lt_cyc_max = 0, lt_tx = 0, lt_tx_max = 0;     // how long such a store waits: cycles, transactions
integer lt_ig = 0, lt_igc = 0, lt_ig_max = 0, lt_igc_max = 0;     // between two H_IDX[3] reads, the EVT line high
integer lt_mg = 0, lt_mgc = 0, lt_mg_max = 0, lt_mgc_max = 0;     // between two H_MARK[1] reads, the mark line high
integer lt_st = 0;                       // record stores granted while a line is re-read
wire    lt_line = dut.poll_step == 3'd4 || dut.poll_step == 3'd7;
wire    lt_want = dut.w_req || (dut.bind_pend && !dut.bind_hold);
always @(posedge clk) begin
	if (dut.gnt[2] && lt_line && dut.poll_rd_kind != dut.R_HELLO) begin
		lt_turns = 0;
		if (lt_want) lt_rw = lt_rw + 1;
	end
	if (!lt_line) lt_turns = 0;
	else if (dut.gnt[5] || dut.gnt[6] || dut.gnt[7] || dut.gnt[8]) lt_turns = lt_turns + 1;
	if (lt_line && dut.gnt[6]) lt_st = lt_st + 1;
	if (lt_turns > lt_turns_max) lt_turns_max = lt_turns;
	if (lt_rw > lt_rw_max) lt_rw_max = lt_rw;
	if (!lt_want || dut.gnt[5] || dut.gnt[6]) begin lt_rw = 0; lt_cyc = 0; lt_tx = 0; end
	else begin
		lt_cyc = lt_cyc + 1; if (dut.t_go) lt_tx = lt_tx + 1;
		if (lt_cyc > lt_cyc_max) lt_cyc_max = lt_cyc;
		if (lt_tx > lt_tx_max) lt_tx_max = lt_tx;
	end
	if (dut.t_go) begin lt_ig = lt_ig + 1; lt_mg = lt_mg + 1; end
	lt_igc = lt_igc + 1; lt_mgc = lt_mgc + 1;
	if (!line_out || dut.poll_step == 3'd0) begin lt_ig = 0; lt_igc = 0; end
	if (lt_ig > lt_ig_max) lt_ig_max = lt_ig;
	if (lt_igc > lt_igc_max) lt_igc_max = lt_igc;
	if (dut.gnt[2] && dut.poll_rd_kind == dut.R_IDX) begin lt_ig = 0; lt_igc = 0; end
`ifdef MISTER_OCRAM_FIO
	if (!mark_out || dut.poll_step == 3'd0) begin lt_mg = 0; lt_mgc = 0; end
	if (lt_mg > lt_mg_max) lt_mg_max = lt_mg;
	if (lt_mgc > lt_mgc_max) lt_mgc_max = lt_mgc;
	if (dut.gnt[2] && dut.poll_rd_kind == dut.R_MARK) begin lt_mg = 0; lt_mgc = 0; end
`endif
end

// The host's EVT drain: one whole record if one is published, its header checked, a VERDICT's payload kept in
// vd_last, a MARK's snapshot compared against the monitor's numbers.
task evt_take(output integer got);
	integer i, h, len, kind;
	reg [31:0] v, hdr;
	begin
		got = 0;
		peek(C_IDX3, v);
		h = v[15:0];
		if (((h - host_tail) & 16'hFFFF) >= 1) begin
			hdr = evt_word(host_tail);
			len = hdr[15:0];
			kind = hdr[31:24];
			if (((h - host_tail) & 16'hFFFF) >= 1 + len) begin
				if (kind == 8'h23) begin
					check("MARK record: header", hdr, MARK_HEADER);
					if (snap_taken && (mark_consumed == snap_seq)) begin
						for (i = 1; i <= 40; i = i + 1)
							check($sformatf("MARK record: payload word %0d against the monitor", i - 1),
							      evt_word(host_tail + i[15:0]), snap_word(i - 1));
						snap_taken = 0; snap_done = 1;
					end
					mark_consumed = mark_consumed + 1;
				end else if (kind == 8'h25) begin
					check("VERDICT record: header", hdr, VERDICT_HEADER);
					for (i = 0; i < 8; i = i + 1)
						vd_last[i] = evt_word(host_tail + 1 + i[15:0]);
					vd_seen = vd_seen + 1;
				end else if (SEC_B && kind == 8'h21 && hdr[23:16] == 8'd0) begin
					check("REQUEST record: header", hdr, REQ_HEADER);
					if (rq_n < 256) rq_lba_log[rq_n] = evt_word(host_tail + 16'd1);
					rq_n = rq_n + 1;
				end else if (MNT_B && kind == 8'h21) begin
					check("a mount REQUEST record: its length", hdr[15:0], 16'd1);
					if (mrq_n < 256) begin mrq_arg[mrq_n] = hdr[23:16]; mrq_lba[mrq_n] = evt_word(host_tail + 16'd1); end
					mrq_n = mrq_n + 1;
				end else if (MNT_B && kind == 8'h26) begin
					wr_arg = hdr[23:16]; wr_lba = evt_word(host_tail + 16'd1); wr_len = len - 1;
					for (i = 0; i < len - 1 && i < 1024; i = i + 1) wr_w[i] = evt_word(host_tail + 16'd2 + i[15:0]);
					wr_n = wr_n + 1;
				end else if (SEC_B && kind == 8'h27) begin
					check("a BIND record: its length", hdr[15:0], 16'd0);
					if (bind_n < 256) bind_log[bind_n] = hdr[23:16];
					bind_n = bind_n + 1;
				end else if (LANE_B && kind == 8'h22) begin
					if (rp_n < 1024) begin
						rp_hdr[rp_n] = hdr; rp_at[rp_n] = rp_wn;
						for (i = 0; i < len; i = i + 1) begin
							if (rp_wn < 32768) rp_w[rp_wn] = evt_word(host_tail + 1 + i[15:0]);
							rp_wn = rp_wn + 1;
						end
					end
					rp_n = rp_n + 1;
				end else if (EVT_B && (kind == 8'h20 || kind == 8'h28 || kind == 8'h29 || kind == 8'h2A)) begin
					if (evd_n < 1024) begin
						evd_ka[evd_n] = hdr[31:16];
						for (i = 0; i < 4; i = i + 1)
							evd_w[evd_n * 4 + i] = (i < len) ? evt_word(host_tail + 1 + i[15:0]) : 32'd0;
					end
					evd_n = evd_n + 1;
				end else begin
					check("EVT record: a known kind", kind, 8'h23);
				end
				if (ev_n < 1024) ev_log[ev_n] = hdr[31:16];
				ev_n = ev_n + 1;
				host_tail = host_tail + 1 + len;
				poke(H_IDX3, {16'd0, host_tail});
				got = 1;
			end
		end
	end
endtask

task consume_record(output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < 200) begin
			evt_take(ok);
			if (!ok) begin repeat (5) @(posedge clk); t = t + 1; end
		end
	end
endtask

task wait_verdict(input integer recs, input integer orows, input integer us, output integer ok);
	integer t, v0, got;
	begin
		ok = 0; t = 0; v0 = vd_seen;
		while (!ok && t < us * 100) begin
			evt_take(got);
			if (got) begin
				if (vd_seen != v0 && vd_last[0] == recs && vd_last[7][31:16] == orows) ok = 1;
				v0 = vd_seen;
			end else begin @(posedge clk); t = t + 1; end
		end
	end
endtask

///////////////////////////  the torture model  /////////////////////////////

// The host's torture ring: records at the free-running word index ts_head. The expected counters are the host's
// own, advanced as it stores; the verdict's snapshot must match them once the traffic and the drain settle.
integer    ts_head = 0;
integer    ts_g = 0;
integer    ts_recs = 0;
integer    ts_words_exp = 0;
reg [31:0] ts_sum_exp = 32'd0;

task ts_reset;
	begin
		ts_head = 0; ts_g = 0; ts_recs = 0; ts_words_exp = 0; ts_sum_exp = 32'd0;
	end
endtask
task ts_put(input [31:0] v);
	begin
		poke(TS_BASE + ((ts_head & (TS_WORDS - 1)) << 2), v);
		ts_head = ts_head + 1;
	end
endtask

// One TSEQ record: {0x50, seq, len}, then len words v(g); bad_idx selects a word to store as bad_val (or -1),
// wrong_seq stores the next record number (the check still advances the expected one).
task ts_record(input integer len, input integer bad_idx, input [31:0] bad_val, input integer wrong_seq);
	integer j;
	reg [31:0] w;
	reg  [7:0] seq;
	begin
		seq = ts_recs[7:0];
		if (wrong_seq) seq = seq + 8'd1;
		ts_put({8'h50, seq, len[15:0]});
		for (j = 0; j < len; j = j + 1) begin
			if (j == bad_idx) w = bad_val;
			else              w = v_of(ts_g[31:0]);
			ts_put(w);
			ts_sum_exp = ts_sum_exp + w;
			ts_words_exp = ts_words_exp + 1;
			ts_g = ts_g + 1;
		end
		ts_recs = ts_recs + 1;
		poke(H_IDX4, {16'd0, ts_head & 16'hFFFF});
	end
endtask

task ts_wait_room(input integer need);
	integer t, got;
	reg [31:0] v;
	begin
		t = 0;
		peek(C_IDX4, v);
		while ((((ts_head - v[15:0]) & 16'hFFFF) > (TS_WORDS - need)) && t < 2000000) begin
			evt_take(got);                       // keep the MARK and VERDICT records drained
			@(posedge clk); t = t + 1;
			peek(C_IDX4, v);
		end
	end
endtask

task wait_ts_drain(input integer us, output integer ok);
	integer t, got;
	reg [31:0] v;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			peek(C_IDX4, v);
			if (v[15:0] == (ts_head & 16'hFFFF)) ok = 1;
			else begin
				evt_take(got);                   // the host keeps its EVT ring drained
				@(posedge clk); t = t + 1;
			end
		end
	end
endtask

// Case 27's host leaves the EVT ring undrained: these wait on the torture ring only.
task ts_wait_room_nd(input integer need);
	integer t;
	reg [31:0] v;
	begin
		t = 0;
		peek(C_IDX4, v);
		while ((((ts_head - v[15:0]) & 16'hFFFF) > (TS_WORDS - need)) && t < 2000000) begin
			@(posedge clk); t = t + 1;
			peek(C_IDX4, v);
		end
	end
endtask

task wait_ts_drain_nd(input integer us, output integer ok);
	integer t;
	reg [31:0] v;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			peek(C_IDX4, v);
			if (v[15:0] == (ts_head & 16'hFFFF)) ok = 1;
			else begin @(posedge clk); t = t + 1; end
		end
	end
endtask

///////////////////////////////  the cases  /////////////////////////////////

integer txn0, term0, w0, p0, h0, v0, ok, ok1, ok2, i, n, bad;
integer r, j, len, recs0;
reg [31:0] v;

task wait_until_pub(input integer n, output integer ok);
	integer c;
	begin
		ok = 0; c = 0;
		while (!ok && c < 500000) begin          // 5 ms
			if ((mark_published - p0) >= n) ok = 1;
			else begin @(posedge clk); c = c + 1; end
		end
	end
endtask
task wait_until_start(input integer n, output integer ok);
	integer c;
	begin
		ok = 0; c = 0;
		while (!ok && c < 500000) begin          // 5 ms
			if ((mark_started - h0) >= n) ok = 1;
			else begin @(posedge clk); c = c + 1; end
		end
	end
endtask

// 1. stock host
task case1;
	begin
		$display("-- stock host: random GPO traffic on every bit but 28, long: zero transactions");
		reset_floor;
		txn0 = txn_starts;
		for (i = 0; i < 200; i = i + 1) gpo_store(($random(seed) & 32'h7FFF_FFFF) & 32'hEFFF_FFFF);
		repeat (200) @(posedge clk);
		check("stock host: transactions", txn_starts - txn0, 0);
		check("stock host: present stays 1", present_wire, 1);
	end
endtask

// 2. the hello
task case2;
	begin
		$display("-- the hello: ARMED, the echo and every C_ word; the count is 1, then 2 in a new run");
		reset_floor;
		first_arm = 1; first_seen = 0;
		run_edge(0, 0);
		wait_armed(1000, ok);
		check("ARMED within 1 ms of the edge", ok, 1);
		check("the run's first transaction reads H_HELLO", (first_seen && first_off == H_HELLO && !first_we), 1);
		first_arm = 0;
		peek(C_HELLO, v);   check("C_HELLO ARMED", v, C_HELLO_ARMED);
		peek(C_VERSION, v); check("no C_VERSION before the hello", v, 32'd0);
		peek(C_CAPS, v);    check("no C_CAPS before the hello", v, 32'd0);
		poke(H_HELLO, {16'h4F43, 16'h1234});
		wait_echo(16'h1234, 1000, ok);
		check("the echo within 1 ms", ok, 1);
		peek(C_HELLO, v);   check("C_HELLO is the echo", v, {16'h4F43, 16'h1234});
		peek(C_VERSION, v); check("C_VERSION 1.0", v, C_VERSION_1_0);
		peek(C_CAPS, v);    check("C_CAPS: the built rings", v, C_CAPS_EXP);
		peek(C_STATE, v);   check("C_STATE: one hello, no fault", v, 32'd1);
		peek(C_IDX3, v);    check("C_IDX[3] = 0", v, 32'd0);
		peek(C_BIND, v);    check("C_BIND = 0", v, 32'd0);
		peek(C_RING3, v);   check("C_RING[3] descriptor", v, C_RING3_EVT);
`ifdef MISTER_OCRAM_OSD
		peek(C_IDX2, v);    check("C_IDX[2] = 0", v, 32'd0);
		peek(C_RING2, v);   check("C_RING[2] descriptor", v, C_RING2_OSD);
		peek(C_K8, v);      check("C_K[8] descriptor", v, C_K8_EXP);
`endif
`ifdef MISTER_OCRAM_DIAG
		peek(C_IDX4, v);    check("C_IDX[4] = 0", v, 32'd0);
		peek(C_RING4, v);   check("C_RING[4] descriptor", v, C_RING4_TS);
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
		peek(C_IDX4, v);    check("C_IDX[4] = 0", v, 32'd0);
		peek(C_RING4, v);   check("C_RING[4] descriptor (SECTOR)", v, C_RING4_SEC);
		peek(16'h00D0, v);  check("C_K[0] {0, gap}", v, C_K0_EXP);
		peek(16'h00D4, v);  check("C_K[1] {BLKSZ, wide}", v, C_K1_EXP);
		peek(16'h00D8, v);  check("C_K[2] one descriptor", v, 32'd1);
		peek(16'h00E0, v);  check("C_K[4] {RD, slot, frame}", v, C_K4_EXP);
		peek(16'h00E4, v);  check("C_K[5] 32 LBA bits", v, 32'd32);
		peek(16'h00E8, v);  check("C_K[6] not stored", v, 32'd0);
`else
		peek(16'h00D0, v);  check("C_K[0] not stored", v, 32'd0);
		peek(16'h00E4, v);  check("the other C_RING words not stored", v, 32'd0);
`endif
		gpo_store(GPO_IO);
		wait_stopped(1000, ok);
		check("a stop stores the terminal value", ok, 1);
		reset_floor;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		run_edge(0, 0); wait_armed(1000, ok);
		poke(H_HELLO, {16'h4F43, 16'h2345});
		wait_echo(16'h2345, 1000, ok);
		check("a second hello in a new run", ok, 1);
		peek(C_STATE, v); check("C_STATE: two hellos", v, 32'd2);
	end
endtask

// 3. a stale page
task case3;
	begin
		$display("-- a stale hello on the page: WAITING, never an echo, until H_HELLO reads 0");
		reset_floor;
		poke(H_HELLO, {16'h4F43, 16'h0077});
		run_edge(0, 0);
		wait_word(C_HELLO, C_HELLO_WAIT, 1000, ok);
		check("a stale page stores WAITING", ok, 1);
		repeat (3 << POLLC) @(posedge clk);
		peek(C_HELLO, v);   check("never an echo: C_HELLO", v, C_HELLO_WAIT);
		peek(C_VERSION, v); check("never a hello: C_VERSION", v, 32'd0);
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		check("H_HELLO = 0 then ARMED", ok, 1);
	end
endtask

// 4. an edge, not a level
task case4;
	begin
		$display("-- edge, not level: RUN held across a bit-31 fall and return; a core-reset store");
		reset_floor;
		start_session(0, 0, 0, 16'h0101, ok);
		gpo_store(32'h1000_0000);                 // bit 31 low, RUN still 1
		wait_stopped(1000, ok);
		check("the bit-31 fall stores the terminal value", ok, 1);
		txn0 = txn_starts;
		gpo_store(GPO_RUN);                       // bit 31 back, RUN still 1
		repeat (4000) @(posedge clk);
		check("bit 31's return starts no transaction", txn_starts - txn0, 0);
		peek(C_HELLO, v); check("C_HELLO stays stopped", v, C_HELLO_STOP);
		reset_floor;
		start_session(0, 0, 0, 16'h0102, ok);
		gpo_store(32'h0000_0000);                 // a core-reset store: bits 31 and 28 both 0
		wait_stopped(1000, ok);
		check("the core-reset store stores the terminal value", ok, 1);
	end
endtask

`ifdef MISTER_OCRAM_DIAG
// 5. the stop
task case5;
	integer mid;
	begin
		$display("-- the stop: the in-flight transaction completes, one terminal store, no head, bit 19 next");
		reset_floor;
		start_session(0, 1, 8, 16'h0201, ok);
		p0 = pub_words;  h0 = mark_published;
		term0 = m_term;
		// stop with a record part-written
		mid = 0;
		i = 0;
		while (!mid && i < 40000) begin
			@(posedge clk); i = i + 1;
			if (rec_writes > 0 && rec_writes < 1 + rec_len_m) mid = 1;
		end
		check("a record is part-written when RUN falls", mid, 1);
		gpo_store(GPO_IO);
		wait_stopped(1000, ok);
		check("the stop stores the terminal value", ok, 1);
		check("exactly one terminal store", m_term - term0, 1);
		peek(C_IDX3, v);
		check("the abandoned record's head was not stored", v[15:0], (pub_head & 16'hFFFF));
		check("the published head is the complete records'", pub_head & 16'hFFFF, (pub_words & 16'hFFFF));
		txn0 = txn_starts;
		repeat (4000) @(posedge clk);
		check("nothing after the terminal store", txn_starts - txn0, 0);
		reset_floor;
		start_session(0, 0, 0, 16'h0202, ok);
		peek(C_STATE, v);
		check("the next session's C_STATE bit 19", v[19], 1);
	end
endtask
`endif

// 6. the HPS reset
task case6;
	begin
		$display("-- HPS reset: no terminal, no start while it is seen, an unanswered transaction dropped");
		reset_floor;
		start_session(0, 1, 0, 16'h0301, ok);
		term0 = m_term;
		repeat (30) @(posedge clk);
		hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (8) @(posedge clk);
		txn0 = txn_starts;
		repeat (60) @(posedge clk);
		check("nothing starts while the HPS reset is seen", txn_starts - txn0, 0);
		check("no terminal store while it is high", m_term - term0, 0);
		hps_rst_n = 1;
		repeat (16) @(posedge clk);
		check("no terminal store after it", m_term - term0, 0);
		reset_floor;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		run_edge(0, 0); wait_armed(1000, ok);
		check("a new RUN edge after the reset works", ok, 1);
		$display("-- HPS reset with a transaction never answered: it is dropped at the reset's fall");
		reset_floor;
		mode = M_NEVER;
		zero_page;
		run_edge(0, 0);
		ok = 0; i = 0;
		while (!ok && i < 10000) begin @(posedge clk); i = i + 1; if (dut.arvalid === 1'b1) ok = 1; end
		check("the first read hangs", ok, 1);
		term0 = m_term;
		hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (8) @(posedge clk);
		hps_rst_n = 1;
		repeat (16) @(posedge clk);
		check("the reset drops the unanswered read", dut.arvalid, 0);
		check("no terminal store after the reset", m_term - term0, 0);
		mode = M_NORMAL;
	end
endtask

// 7. a 60 ns 0 store
task case7;
	begin
		$display("-- a 0 lasting one host store (60 ns): the latch sets");
		reset_floor;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		run_edge(0, 0); wait_armed(1000, ok);
		term0 = m_term;
		#60; gpo_reg = GPO_IO;       // RUN 0 for 60 ns
		#60; gpo_reg = GPO_RUN;      // RUN 1: the edge
		ok = 0; i = 0;
		while (!ok && i < 100000) begin            // 1 ms
			@(posedge clk); i = i + 1;
			if ((m_term - term0) == 1) ok = 1;
		end
		check("the 60 ns 0 store was seen: the terminal store", ok, 1);
		wait_armed(1000, ok);
		check("the new RUN edge arms again", ok, 1);
	end
endtask

`ifdef MISTER_OCRAM_DIAG
// 8. the EVT ring: flood off, then flood on
task case8;
	integer wraps0, t0;
	begin
		$display("-- EVT: well-formed MARK records, published after their payload, never over the tail");
		$display("   flood off: one MARK per period");
		reset_floor;
		start_session(0, 0, 0, 16'h0401, ok);
		h0 = mark_started;
		mon_stat_clear;
		wait_until_start(3, ok);
		check("three MARK records start", ok, 1);
		check("flood off: MARK start-to-start gaps at least 2^MARK cycles",
		      (gap_n >= 2 && gap_min >= (1 << MARKC) - 2), 1);
		$display("-- EVT: flood on, the host drains; two wraps of the 2,048-word ring");
		reset_floor;
		start_session(0, 1, 0, 16'h0402, ok);
		wraps0 = pub_words;
		mon_stat_clear;
		ok = 0; i = 0;
		while (!ok && i < 500000) begin          // 5 ms
			consume_record(ok1);
			i = i + 1;
			if ((pub_words - wraps0) >= 2 * EVT_WORDS) ok = 1;
		end
		check("the ring wraps at least twice", ok, 1);
		check("flood on: the MARK records run back to back", (gap_n > 3 && gap_min < (1 << MARKC)), 1);
		h0 = mark_started;                        // every MARK started up to this instant is published
		ok = 0; i = 0;
		while (!ok && i < 200000) begin
			consume_record(ok1);
			i = i + 1;
			if (mark_published >= h0) ok = 1;
		end
		check("every started MARK is published", ok, 1);
		check("no word was stored over an unconsumed one", mon_err, 0);
	end
endtask

// 9. the line
task case9;
	integer c0, b;
	begin
		$display("-- the line: H_LINE bit 3 high, records unread: the tail is re-read back to back");
		reset_floor;
		start_session(0, 0, 8, 16'h0501, ok);
		p0 = mark_published;
		wait_until_pub(1, ok);
		ok1 = 0; i = 0;
		while (!ok1 && i < 100000) begin @(posedge clk); i = i + 1; if (line_out === 1'b1) ok1 = 1; end
		check("the line rises with records unread", ok1, 1);
		// 16 poll periods: one 200-2000-cycle transaction of the model's 5 % tail is not enough to stall the count
		h0 = m_hidx_reads; v0 = m_hello_reads;
		repeat (16 << POLLC) @(posedge clk);
		check("the tail is re-read more often than it is polled", (m_hidx_reads - h0) > (m_hello_reads - v0), 1);
		repeat (40) @(posedge clk);
		peek(C_IDX3, v);
		c0 = txn_done;
		store_tail(v[15:0]);
		@(negedge clk); c0 = txn_starts;          // transactions issued after the store
		b = 0;
		while (line_out === 1'b1 && b < 200) begin @(negedge clk); b = txn_starts - c0; end
		// a slow answer here outlasts a poll period, so a poll pass or two can come first
		check("the line falls within 10 transactions of the tail store", (line_out === 1'b0 && b <= 10), 1);
		$display("-- the line: H_LINE 0: never high");
		reset_floor;
		start_session(0, 1, 0, 16'h0502, ok);
		p0 = mark_published;
		wait_until_pub(1, ok);
		bad = 0;
		for (i = 0; i < 2000; i = i + 1) begin @(posedge clk); if (line_out === 1'b1) bad = bad + 1; end
		check("H_LINE 0: cycles with the line high", bad, 0);
	end
endtask

// 10. a host tail beyond the ring
task case10;
	begin
		$display("-- a tail beyond the ring: C_STATE bit 11, no further record, the line low, until a hello");
		reset_floor;
		start_session(0, 1, 8, 16'h0601, ok);
		p0 = mark_published;
		wait_until_pub(2, ok);
		repeat (40) @(posedge clk);
		peek(C_IDX3, v);
		store_tail(v[15:0] - 16'd2049);
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk); i = i + 1;
			peek(C_STATE, v);
			if (v[11] === 1'b1) ok = 1;
		end
		check("C_STATE bit 11 is stored", ok, 1);
		check("the line is low", line_out, 0);
		w0 = pub_words;
		repeat (4 << POLLC) @(posedge clk);
		check("no further record is published", pub_words - w0, 0);
		// a new hello clears the fault
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		store_tail(16'd0);
		poke(H_LINE, 32'd8);
		poke(H_HELLO, {16'h4F43, 16'h0602});
		wait_echo(16'h0602, 1000, ok);
		peek(C_STATE, v);
		check("the new hello clears the fault bit", v[11], 0);
		p0 = mark_published;
		wait_until_pub(1, ok);
		check("records resume after the new hello", ok, 1);
	end
endtask

// 12. the counters against the monitor
task case12;
	integer snap_seen, t0;
	begin
		$display("-- the counters: the next MARK's 40 words equal the monitor's numbers exactly");
		reset_floor;
		zero_page;
		poke(H_LINE, 32'd8); poke(H_IDX3, 32'd0);
		inj_wr_addr = C_CAPS; inj_wr_en = 1;
		inj_rd_addr = H_LINE; inj_rd_en = 1;
		run_edge(1, 0);
		wait_armed(1000, ok);
		poke(H_HELLO, {16'h4F43, 16'h0801});
		wait_echo(16'h0801, 1000, ok);
		ok = 0; i = 0;
		while (!ok && i < 200000) begin
			@(posedge clk); i = i + 1;
			if (m_rd_err >= 1 && m_wr_err >= 1) ok = 1;
		end
		check("the injected read and write errors are counted", ok, 1);
		snap_arm = 1; snap_taken = 0; snap_done = 0;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			consume_record(ok1);
			i = i + 1;
			if (snap_done) ok = 1;
		end
		check("the snapshot record is published and its 40 words compared", ok, 1);
	end
endtask

// 13. AxPROT and the test knob
task case13;
	integer d0, mr0;
	begin
`ifdef MISTER_DE25
		$display("-- AxPROT (MISTER_DE25): always non-secure; GPO 27 = 0 arms with secure refused");
		reset_floor;
		mode = M_SECURE_REFUSE;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		mr0 = m_rd_err; d0 = 0;
		run_edge(0, 0);
		wait_armed(1000, ok);
		check("GPO 27 = 0: still non-secure, and it arms", ok, 1);
		check("no read error", m_rd_err - mr0 + d0, 0);
		check("every AxPROT was 3'b010", mon_err, 0);
		mode = M_NORMAL;
`else
		$display("-- AxPROT: GPO 27 = 0 is secure; with secure refused it never arms, and the errors count");
		reset_floor;
		mode = M_SECURE_REFUSE;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		d0 = dut.diag.rd_err; mr0 = m_rd_err;
		run_edge(0, 0);
		repeat (4 << POLLC) @(posedge clk);
		peek(C_HELLO, v); check("secure refused: never ARMED", v, 32'd0);
		check("secure refused: the monitor saw read errors", m_rd_err - mr0 > 0, 1);
		check("secure refused: the diag's read errors match", dut.diag.rd_err - d0, m_rd_err - mr0);
		mode = M_NORMAL;
		reset_floor;
		mode = M_SECURE_REFUSE;
		zero_page;
		poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
		run_edge(1, 0);
		wait_armed(1000, ok);
		check("GPO 27 = 1: non-secure, and it arms", ok, 1);
		check("every AxPROT was 3'b010", mon_err, 0);
		mode = M_NORMAL;
`endif
	end
endtask
`endif

// 11. the session ends when H_HELLO changes
task case11;
	integer cnt0;
	begin
		$display("-- the session's end by H_HELLO: 0 then ARMED, another value then WAITING");
		reset_floor;
		start_session(0, 0, 0, 16'h0701, ok);
		peek(C_STATE, v); cnt0 = v[7:0];
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		check("H_HELLO = 0: ARMED", ok, 1);
		poke(H_HELLO, {16'h4F43, 16'h0702});
		wait_echo(16'h0702, 1000, ok);
		check("a new nonce after 0: a new session", ok, 1);
		peek(C_STATE, v); check("the hello count advanced by one", v[7:0], (cnt0 + 1) & 8'hFF);
		cnt0 = v[7:0];
		poke(H_HELLO, 32'h1234_5678);
		wait_word(C_HELLO, C_HELLO_WAIT, 1000, ok);
		check("any other value: WAITING", ok, 1);
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		check("0 then ARMED again", ok, 1);
		poke(H_HELLO, {16'h4F43, 16'h0703});
		wait_echo(16'h0703, 1000, ok);
		check("a third session", ok, 1);
		peek(C_STATE, v); check("the hello count advanced again", v[7:0], (cnt0 + 1) & 8'hFF);
	end
endtask

// 14. never answered
task case14;
	begin
		$display("-- never answered: the hung read holds its valid until an HPS reset drops it");
		reset_floor;
		mode = M_NEVER;
		zero_page;
		run_edge(0, 0);
		ok = 0; i = 0;
		while (!ok && i < 20000) begin @(posedge clk); i = i + 1; if (dut.arvalid === 1'b1) ok = 1; end
		repeat (2) @(posedge clk);
		check("the first read hangs", ok, 1);
		term0 = m_term; txn0 = txn_starts;
		gpo_store(GPO_IO);
		repeat (2000) @(posedge clk);
		check("the hung read keeps ARVALID", dut.arvalid, 1);
		check("no terminal store can complete", m_term - term0, 0);
		check("the master issues nothing new", txn_starts - txn0, 0);
		hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (8) @(posedge clk);
		hps_rst_n = 1;
		repeat (16) @(posedge clk);
		check("the HPS reset drops the hung read", dut.arvalid, 0);
		check("no terminal store after the reset", m_term - term0, 0);
		mode = M_NORMAL;
	end
endtask

// 30. P1-5: the bridge (the slave model) leaves its reset before the master's hrst_fall, while a write (then a read)
// waits with no part of it taken. The engine holds it off the bus while hrst_q (and in hrst_fall's cycle), drops it
// at hrst_fall, and no B or R is left for it; the next transaction completes. Before the fix the slave took the
// AW and W (the AR) while hrst_q, the master dropped the transaction at hrst_fall, and its B (R) was orphaned: the
// slave held it with no ready, and the next write (read) never started.
integer hs_rst = 0, drops = 0;
always @(posedge clk) begin
	if ((dut.hrst_q === 1'b1 || dut.hrst_fall === 1'b1) &&
	    ((awvalid && awready) || (wvalid && wready) || (arvalid && arready))) hs_rst = hs_rst + 1;
	if (dut.drop_q === 1'b1) drops = drops + 1;
end
task case30;
	integer ph, h0, d0;
	begin
		for (ph = 0; ph < 2; ph = ph + 1) begin
			$display("-- P1-5: the slave out of reset before hrst_fall, a %s waiting with nothing taken: held, dropped",
			         ph ? "read" : "write");
			reset_floor;
			zero_page;
			poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
			if (ph) begin
				run_edge(0, 0); wait_armed(1000, ok);
				check("P1-5 read: the RUN edge arms", ok, 1);
				hold_r = 1;                              // the next poll read waits for ARREADY
			end
			else begin
				hold_w = 1;                              // the store after the boot read waits for AWREADY, WREADY
				run_edge(0, 0);
			end
			ok = 0; i = 0;
			while (!ok && i < 20000) begin
				@(posedge clk); i = i + 1;
				if ((ph ? dut.arvalid : dut.awvalid) === 1'b1) ok = 1;
			end
			check($sformatf("P1-5 %s: it waits with no part taken", ph ? "read" : "write"),
			      ok && (ph ? dut.axi.ar_pend : (dut.axi.aw_pend && dut.axi.w_pend)), 1);
			// its response, if the slave takes it, comes 64 cycles later: after hrst_fall, as an orphan would
			if (ph) begin stall_ra = araddr[15:0]; stall_n = 64; stall_r_en = 1; end
			else begin stall_wd = wdata; stall_n = 64; stall_w_en = 1; end
			h0 = hs_rst; d0 = drops;
			@(negedge clk); hps_rst_n = 0;
			wait (dut.hrst_q === 1'b1);
			repeat (8) @(negedge clk);
			hps_rst_n = 1; hold_w = 0; hold_r = 0;      // the slave leaves its reset, ready, while hrst_q is high
			wait (dut.hrst_q === 1'b0);
			repeat (200) @(negedge clk);
			check("P1-5: no AW, W or AR handshake while the master sees the HPS reset", hs_rst - h0, 0);
			check("P1-5: the waiting transaction is dropped at hrst_fall", drops - d0, 1);
			check("P1-5: the engine is idle after it", dut.axi.est, 0);
			check("P1-5: no B or R is owed to the master (the slave holds none)",
			      {bvalid, rvalid, wst != WS_IDLE, rst != RS_IDLE}, 4'b0000);
			stall_w_en = 0; stall_r_en = 0; stall_n = 3000;
			zero_page;
			poke(H_LINE, 32'd0); poke(H_IDX3, 32'd0);
			run_edge(0, 0); wait_armed(1000, ok);
			check("P1-5: the next transactions complete: a new RUN edge arms", ok, 1);
		end
	end
endtask

`ifdef MISTER_DE25
// 33. the DE25's lock loss: hps_rst_n falls and rises with RUN still 1. The run ends, and one terminal store tells
// the host; an HPS reset, which clears GPO, is followed by no store.
task hrst_pulse(input integer n);
	begin
		@(negedge clk); hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (n) @(negedge clk);
		hps_rst_n = 1;
		wait (dut.hrst_q === 1'b0);
	end
endtask
task case33;
	begin
		$display("-- lock loss (MISTER_DE25): RUN outlives the reset: one terminal store after it, and none after an HPS reset");
		reset_floor;
		start_session(0, 0, 0, 16'h0C21, ok);
		lock_loss = 1'b1; term0 = m_term;
		@(negedge clk); hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (4) @(posedge clk);
		txn0 = txn_starts;
		repeat (60) @(posedge clk);
		check("lock loss: nothing starts while it lasts", txn_starts - txn0, 0);
		hps_rst_n = 1;
		wait_stopped(1000, ok);
		check("lock loss: C_HELLO reads stopped after it", ok, 1);
		repeat (4000) @(posedge clk);
		check("lock loss: exactly one terminal store", m_term - term0, 1);
		check("lock loss: nothing else starts", txn_starts - txn0, 1);
		hrst_pulse(8);
		repeat (4000) @(posedge clk);
		check("lock loss again with the run over: no store", txn_starts - txn0, 1);
		zero_page;
		run_edge(0, 0); wait_armed(1000, ok);
		check("lock loss: a new RUN edge arms", ok, 1);

		term0 = m_term;
		hold_w = 1;                                  // the terminal store waits, untaken, when the lock is lost again
		hrst_pulse(8);
		ok = 0; i = 0;
		while (!ok && i < 2000) begin @(posedge clk); i = i + 1; if (awvalid === 1'b1) ok = 1; end
		check("lock loss: the terminal store is offered", ok && awaddr[15:0] == C_HELLO && wdata == C_HELLO_STOP, 1);
		hrst_pulse(8);
		hold_w = 0;
		repeat (4000) @(posedge clk);
		check("lock lost again under the terminal store: it is made once", m_term - term0, 1);
		lock_loss = 1'b0;

		reset_floor;
		start_session(0, 0, 0, 16'h0C22, ok);
		hrst_pulse(60);
		txn0 = txn_starts;
		repeat (4000) @(posedge clk);
		check("an HPS reset (GPO cleared): no store after it", txn_starts - txn0, 0);
	end
endtask
`endif

////////////////////////////  the OSD tier cases  ///////////////////////////

task check_hello_word(input integer i, input [15:0] a, input [31:0] d);
	begin
		check($sformatf("hello store %0d: the address", i), hseq_addr[i], a);
		check($sformatf("hello store %0d: the word", i), hseq_data[i], d);
	end
endtask

task osd_bind_now(input [15:0] nonce, output integer ok);
	begin
		poke(H_BIND, 32'h0000_0800);              // bit 11: the OSD bind
		ok = 0; i = 0;
		while (!ok && i < 100000) begin
			@(posedge clk); i = i + 1;
			peek(C_BIND, v);
			if (v === 32'h0000_0800) ok = 1;
		end
		check("C_BIND bit 11 is stored after H_BIND bit 11", ok, 1);
	end
endtask

task osd_wait_tail(input [15:0] want, input integer us, output integer ok);
	begin wait_word(C_IDX2, {16'd0, want}, us, ok); end
endtask

// 15. the hello with the OSD tier
task case15;
	integer k, cnt0;
	reg [31:0] state_exp;
	begin
		$display("-- hello with the OSD tier: every store of §2.2 in order, the values, C_BIND 0");
		reset_floor;
		cnt0 = dut.hello_cnt;                  // the hello count is cumulative since configuration
		state_exp = (cnt0 + 8'd1) & 8'hFF;
		if (dut.prev_mid_q)     state_exp = state_exp | 32'h0008_0000;
		if (dut.prev_mid_osd_q) state_exp = state_exp | 32'h0004_0000;
		if (dut.prev_mid_ts_q)  state_exp = state_exp | 32'h0010_0000;
		if (dut.prev_mid_fio_q) state_exp = state_exp | 32'h0002_0000;
		if (dut.prev_mid_mnt_q) state_exp = state_exp | 32'h0001_0000;
		start_session(0, 0, 0, 16'h0A01, ok);
		k = 0;
		check_hello_word(k, C_VERSION, C_VERSION_1_0); k = k + 1;
		check_hello_word(k, C_CAPS, C_CAPS_EXP); k = k + 1;
		check_hello_word(k, C_STATE, state_exp); k = k + 1;
`ifdef MISTER_OCRAM_OSD
		check_hello_word(k, C_IDX2, 32'd0); k = k + 1;
`endif
		check_hello_word(k, C_IDX3, 32'd0); k = k + 1;
`ifdef MISTER_OCRAM_DIAG
		check_hello_word(k, C_IDX4, 32'd0); k = k + 1;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
		check_hello_word(k, C_IDX4, 32'd0); k = k + 1;
`endif
		check_hello_word(k, C_BIND, 32'd0); k = k + 1;
`ifdef MISTER_OCRAM_OSD
		check_hello_word(k, C_RING2, C_RING2_OSD); k = k + 1;
`endif
		check_hello_word(k, C_RING3, C_RING3_EVT); k = k + 1;
`ifdef MISTER_OCRAM_DIAG
		check_hello_word(k, C_RING4, C_RING4_TS); k = k + 1;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
		check_hello_word(k, C_RING4, C_RING4_SEC); k = k + 1;
`endif
`ifdef MISTER_OCRAM_OSD
		check_hello_word(k, C_K8, C_K8_EXP); k = k + 1;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
		check_hello_word(k, 16'h00D0, C_K0_EXP); k = k + 1;
		check_hello_word(k, 16'h00D4, C_K1_EXP); k = k + 1;
		check_hello_word(k, 16'h00D8, 32'd1); k = k + 1;
		check_hello_word(k, 16'h00E0, C_K4_EXP); k = k + 1;
		check_hello_word(k, 16'h00E4, 32'd32); k = k + 1;
`endif
`ifdef MISTER_OCRAM_FIO
		check_hello_word(k, C_IDX1, 32'd0); k = k + 1;
		check_hello_word(k, C_RING1, C_RING1_FIO); k = k + 1;
		check_hello_word(k, C_K9, C_K9_EXP); k = k + 1;
`endif
		if (MNT_B) begin
			check_hello_word(k, C_IDX0, 32'd0); k = k + 1;
			check_hello_word(k, C_RING0, C_RING0_MNT); k = k + 1;
			check_hello_word(k, C_K10, C_K10_EXP); k = k + 1;
			check_hello_word(k, C_K11, C_K11_EXP); k = k + 1;
		end
		check_hello_word(k, C_HELLO, {16'h4F43, 16'h0A01}); k = k + 1;
		check("the hello's store count", hseq_n, k);
		peek(C_BIND, v); check("C_BIND is 0 at the hello", v, 32'd0);
	end
endtask

// 16. the bind
task case16;
	begin
		$display("-- bind: rows published before H_BIND[11] are not drawn; after it C_BIND[11] = 1, then they draw");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A02, ok);
		make_row(0);
		spi_row(0);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		repeat (6 << POLLC) @(posedge clk);
		peek(C_IDX2, v); check("no row is drawn before the bind", v, 32'd0);
		peek(C_BIND, v); check("C_BIND stays 0 before the bind", v, 32'd0);
		poke(H_BIND, 32'h0000_0800);
		ok = 0; i = 0;
		while (!ok && i < 100000) begin
			@(posedge clk); i = i + 1;
			peek(C_BIND, v);
			if (v === 32'h0000_0800) ok = 1;
		end
		check("C_BIND bit 11 is stored", ok, 1);
		osd_wait_tail(65, 1000, ok);
		check("the row published before the bind draws after it", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);
	end
endtask

// 17. twenty (or sixteen) random rows, one head store
task case17;
	integer r;
	begin
		$display("-- %0d random rows in one head store: osd B equals osd A byte for byte; C_IDX[2] ends at the head",
		         ROWS);
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A03, ok);
		osd_bind_now(16'h0A03, ok);
		osd_head = 0;
		for (r = 0; r < ROWS; r = r + 1) begin
			make_row(r);
			spi_row(r);
			osd_publish_row(r);
		end
		osd_publish;
		osd_wait_tail(ROWS*65, 10000, ok);
		check("C_IDX[2] ends at the head", ok, 1);
		peek(C_IDX2, v); check("C_IDX[2] = the head", v[15:0], (ROWS*65) & 16'hFFFF);
		osd_compare(bad);
		check("osd B's buffer equals osd A's, byte for byte", bad, 0);
		check("highres set by rows 8-15 in osd A", osd_spi.osd_h, 22'd128);
		check("highres set by rows 8-15 in osd B", osd_ocr.osd_h, 22'd128);
		peek(C_STATE, v); check("no OSD fault bit", {v[10], v[18]}, 2'b00);
	end
endtask

// 28. non-OKAY responses on the walker's reads and its tail store
task case28;
	integer r, b, n3, mr0, mw0;
	begin
		$display("-- SLVERR on the head read, a payload word, a header and the tail store: each is retried, the rows land");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A1C, ok);
		osd_bind_now(16'h0A1C, ok);
		osd_head = 0; n3 = ROWS / 3; mr0 = m_rd_err; mw0 = m_wr_err;
		for (r = 0; r < ROWS; r = r + 1) begin make_row(r); spi_row(r); end
		for (b = 0; b < 3; b = b + 1) begin
			case (b)
			0: begin inj_rd_addr = H_IDX2; inj_rd_en = 1; inj_wr_addr = C_IDX2; inj_wr_en = 1; end
			1: begin inj_rd_addr = OSD_BASE + (((osd_head + 5) & (OSD_WORDS - 1)) << 2); inj_rd_en = 1; end
			default: begin inj_rd_addr = OSD_BASE + (((osd_head + 65) & (OSD_WORDS - 1)) << 2); inj_rd_en = 1; end
			endcase
			for (r = b * n3; r < ((b == 2) ? ROWS : (b + 1) * n3); r = r + 1) osd_publish_row(r);
			osd_publish;
			osd_wait_tail(osd_head[15:0], 10000, ok);
			check($sformatf("batch %0d: C_IDX[2] reaches the head past the error", b), ok, 1);
			check($sformatf("batch %0d: every injected error was answered", b), {inj_rd_en, inj_wr_en}, 2'b00);
		end
		check("the monitor saw the three read errors", m_rd_err - mr0, 3);
		check("the monitor saw the write error", m_wr_err - mw0, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's, byte for byte", bad, 0);
		peek(C_STATE, v); check("an error response is not a fault", {v[10], v[18]}, 2'b00);
	end
endtask

// 31. 3.1.1: a store answered SLVERR is made again, not committed. A C_BIND store is owed again and lands (with
// the SECTOR tier, its one BIND record follows the store that lands); a REQUEST's header store (SECTOR) is made again
// before the record's other stores, the record is published once, and the head never points at a header that did
// not land (the header's place holds a word of no known kind until the store lands). Before the fix the failed
// C_BIND store was not made again, and the REQUEST was published over its unwritten header.
task case31;
	integer s0, b0, p0, n0, a0, k;
	reg [15:0] ha;
	begin
		$display("-- 3.1.1: a C_BIND store answered SLVERR is made again and lands");
		reset_floor;
		start_session(0, 0, 0, 16'h0A31, ok);
		s0 = cbind_st; b0 = bind_published;
		inj_wr_addr = C_BIND; inj_wr_en = 1;
		poke(H_BIND, 32'h0000_0800);
		wait_word(C_BIND, 32'h0000_0800, 2000, ok);
		check("3.1.1: C_BIND bit 11 is stored past the SLVERR", ok, 1);
		check("3.1.1: the injected SLVERR was answered", inj_wr_en, 0);
		check("3.1.1: the failed C_BIND store is made again", cbind_st - s0 >= 2, 1);
		if (SEC_B) begin
			repeat (8 << POLLC) @(posedge clk);
			check("3.1.1: one BIND record, after the store that landed", bind_published - b0, 1);
		end
`ifdef MISTER_OCRAM_SECTOR_SLOT
		$display("-- 3.1.1: a REQUEST's header store answered SLVERR: made again, published once, never unwritten");
		sec_session(16'h0A32, 0);
		ok = 0; i = 0;
		while (!ok && i < 200000) begin                 // the bind's BIND record written and taken
			rq_drain; @(posedge clk); i = i + 1;
			if (!dut.w_act && !dut.brec_pend && !dut.bind_pend) ok = 1;
		end
		check("3.1.1: the EVT ring is idle before the request", ok, 1);
		ha = EVT_BASE + ((dut.w_head & (EVT_WORDS - 1)) << 2);
		poke(ha, 32'hDEAD_BEEF);                        // the next header's place: no known kind until it lands
		p0 = rq_published; n0 = rq_n;
		tl_n = 0; tl_on = 1;
		inj_wr_addr = ha; inj_wr_en = 1;
		core_ask(32'd3111);
		rq_wait(n0, 2000, ok);
		tl_on = 0;
		check("3.1.1: the REQUEST is taken, its header as written", ok, 1);
		check("3.1.1: its LBA", rq_lba_log[n0], 32'd3111);
		check("3.1.1: the injected SLVERR was answered", inj_wr_en, 0);
		check("3.1.1: the REQUEST is published once", rq_published - p0, 1);
		a0 = 0;
		for (k = 0; k < tl_n; k = k + 1) if (tl_we[k] && tl_off[k] == ha) a0 = a0 + 1;
		check("3.1.1: its header is stored twice, the failed store and the one made again", a0, 2);
		core_drop;
`endif
	end
endtask

// 32. 3.1.2: a ring word whose reads keep failing. Seven SLVERRs in a row on one payload word are each tried again
// and the row lands with no fault; a word that fails every read stops the OSD ring at its eighth SLVERR in a row,
// C_STATE bit 10 is stored, the row's tail is not, and the next hello clears it. Before the fix the walker read the
// word again forever: no fault, and no other ring served.
task case32;
	integer e0;
	begin
		$display("-- 3.1.2: seven SLVERRs in a row are tried again; a word that always fails faults its ring");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A32, ok);
		osd_bind_now(16'h0A32, ok);
		make_row(0); make_row(1);
		spi_row(0);
		osd_head = 0;
		e0 = m_rd_err;
		inj_rd_addr = OSD_BASE + ((5 & (OSD_WORDS - 1)) << 2); inj_rd_cnt = 7; inj_rd_en = 1;
		osd_publish_row(0);
		osd_publish;
		osd_wait_tail(65, 10000, ok);
		check("3.1.2: the row lands past seven SLVERRs in a row", ok, 1);
		check("3.1.2: the injection is spent", inj_rd_en, 0);
		check("3.1.2: the monitor saw the seven read errors", m_rd_err - e0, 7);
		peek(C_STATE, v); check("3.1.2: seven in a row is not a fault", v[10], 0);
		// row 1's fifth payload word fails every read
		e0 = m_rd_err;
		inj_rd_addr = OSD_BASE + (((osd_head + 5) & (OSD_WORDS - 1)) << 2); inj_rd_cnt = -1; inj_rd_en = 1;
		osd_publish_row(1);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 100000) begin
			@(posedge clk); i = i + 1;
			peek(C_STATE, v);
			if (v[10] === 1'b1) ok = 1;
		end
		check("3.1.2: C_STATE bit 10 is stored", ok, 1);
		repeat (2000) @(posedge clk);
		check("3.1.2: the ring faulted at the eighth SLVERR in a row, and read the word no more", m_rd_err - e0, 8);
		peek(C_IDX2, v); check("3.1.2: the failing row's tail is not stored", v[15:0], 16'd65);
		inj_rd_en = 0; inj_rd_cnt = 0;
		// the next hello clears it and rows draw again
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		osd_clear;
		osd_head = 0;
		poke(H_IDX2, 32'd0);
		poke(H_BIND, 32'h0000_0800);
		poke(H_HELLO, {16'h4F43, 16'h0A33});
		wait_echo(16'h0A33, 1000, ok);
		peek(C_STATE, v); check("3.1.2: the new hello clears the fault bit", v[10], 0);
		spi_row(1);
		osd_publish_row(1);
		osd_publish;
		osd_wait_tail(65, 10000, ok);
		check("3.1.2: a row draws after the new hello", ok, 1);
		osd_compare(bad);
		check("3.1.2: osd B's buffer equals osd A's after the fault", bad, 0);
	end
endtask

// 29. a full ring: the head exactly the ring's size ahead of the tail is served, not a fault
task case29;
	integer r;
	begin
		$display("-- a full OSD ring (%0d words) in one head store: served, C_IDX[2] = the head, no fault", OSD_WORDS);
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A1D, ok);
		osd_bind_now(16'h0A1D, ok);
		osd_head = 0;
		for (r = 0; r < ROWS; r = r + 1) begin make_row(r); spi_row(r); end
		for (r = 0; r < OSD_WORDS / 65; r = r + 1) osd_publish_row(r % ROWS);
		osd_hdr(8'h77, 8'd0, OSD_WORDS - 1 - 65 * (OSD_WORDS / 65));   // an unknown kind fills the rest
		while (osd_head < OSD_WORDS) osd_word(32'h5A5A_5A5A);
		check("the records fill the ring exactly", osd_head, OSD_WORDS);
		osd_publish;
		osd_wait_tail(OSD_WORDS, 20000, ok);
		check("C_IDX[2] reaches the head", ok, 1);
		peek(C_STATE, v); check("a full ring is not a fault", {v[10], v[18]}, 2'b00);
		osd_compare(bad);
		check("osd B's buffer equals osd A's, byte for byte", bad, 0);
	end
endtask

// 18. the guard
task case18;
	integer wc;
	begin
		$display("-- the guard: an SPI select held high, and the ID view, each hold the writer, and the two cycles after");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A04, ok);
		osd_bind_now(16'h0A04, ok);
		make_row(0); make_row(1);
		spi_row(0);  spi_row(1);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		// wait until a byte of the row has landed, then hold one osd selected mid-row
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the writer starts the row", ok, 1);
		sel_m = 2'b01;                        // one osd selected: not quiet
		wc = 0;
		repeat (20) begin @(posedge clk_sys); #1; if (ocram_we === 1'b1) wc = wc + 1; end
		check("no byte lands while a select is high", wc, 0);
		@(negedge clk_sys); sel_m = 2'b00;
		#1; check("the release cycle: no byte", ocram_we, 0);
		@(posedge clk_sys); #1; check("the cycle after the release: no byte", ocram_we, 0);
		ok = 0; i = 0;
		while (!ok && i < 20) begin @(posedge clk_sys); #1; i = i + 1; if (ocram_we === 1'b1) ok = 1; end
		check("the writer resumes on the third quiet cycle", ok, 1);
		// now the ID view, on the next row
		osd_wait_tail(65, 1000, ok);
		osd_head = 65;
		osd_publish_row(1);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the writer starts the second row", ok, 1);
		view_m = 1'b0;                        // the ID view: not quiet
		wc = 0;
		repeat (20) begin @(posedge clk_sys); #1; if (ocram_we === 1'b1) wc = wc + 1; end
		check("no byte lands in the ID view", wc, 0);
		@(negedge clk_sys); view_m = 1'b1;
		#1; check("the view's return cycle: no byte", ocram_we, 0);
		@(posedge clk_sys); #1; check("the cycle after the view returns: no byte", ocram_we, 0);
		ok = 0; i = 0;
		while (!ok && i < 20) begin @(posedge clk_sys); #1; i = i + 1; if (ocram_we === 1'b1) ok = 1; end
		check("the writer resumes on the third quiet cycle after the view returns", ok, 1);
		osd_wait_tail(130, 10000, ok);
		check("both rows finish after the guard returns", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);
	end
endtask

// 19. skip
task case19;
	begin
		$display("-- skip: an unknown kind, a ROW of len 63 and a ROW with arg >= ROWS are skipped by length");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A05, ok);
		osd_bind_now(16'h0A05, ok);
		make_row(0); make_row(1);
		spi_row(0);  spi_row(1);
		osd_head = 0;
		osd_publish_row(0);
		osd_hdr(8'h77, 8'd5, 16'd3);  osd_word(32'h1111_1111); osd_word(32'h2222_2222);
		osd_word(32'h3333_3333);                     // an unknown kind: 1 + 3 words
		osd_hdr(8'h01, 8'd2, 16'd63);                // a ROW of another length: 1 + 63 words
		for (j = 0; j < 63; j = j + 1) osd_word(32'd0);
		osd_hdr(8'h01, ROWS16, 16'd64);              // a row outside the OSD: 1 + 64 words
		for (j = 0; j < 64; j = j + 1) osd_word(32'd0);
		osd_publish_row(1);
		osd_publish;
		osd_wait_tail(65 + 4 + 64 + 65 + 65, 10000, ok);
		check("the rows around the skipped records land", ok, 1);
		peek(C_IDX2, v); check("C_IDX[2] = the head after the skips", v[15:0], (65+4+64+65+65) & 16'hFFFF);
		peek(C_STATE, v); check("a skip is not a fault", {v[10], v[18]}, 2'b00);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);
	end
endtask

// 20. fault
task case20;
	begin
		$display("-- fault: a len past the head stops the ring, C_STATE bit 10 is stored at once, no more rows draw");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A06, ok);
		osd_bind_now(16'h0A06, ok);
		make_row(0); make_row(1);
		spi_row(0);  spi_row(1);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		osd_wait_tail(65, 1000, ok);
		check("the first row lands", ok, 1);
		// a header whose len runs past the head: one payload word behind it
		osd_hdr(8'h01, 8'd1, 16'd64);
		osd_word(32'd0);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 100000) begin
			@(posedge clk); i = i + 1;
			peek(C_STATE, v);
			if (v[10] === 1'b1) ok = 1;
		end
		check("C_STATE bit 10 is stored", ok, 1);
		repeat (2000) @(posedge clk);
		peek(C_IDX2, v); check("the bad row's tail is not stored", v[15:0], 16'd65);
		// the next hello clears it and rows draw again
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		osd_clear;
		osd_head = 0;
		poke(H_IDX2, 32'd0);
		poke(H_BIND, 32'h0000_0800);
		poke(H_HELLO, {16'h4F43, 16'h0A07});
		wait_echo(16'h0A07, 1000, ok);
		peek(C_STATE, v); check("the new hello clears the fault bit", v[10], 0);
		peek(C_IDX2, v); check("the new hello's C_IDX[2] = 0", v, 32'd0);
		spi_row(1);
		osd_publish_row(1);
		osd_publish;
		osd_wait_tail(65, 10000, ok);
		check("a row draws after the new hello", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's after the fault", bad, 0);
	end
endtask

// 21. the session ends mid-row
task case21;
	begin
		$display("-- the session ends mid-row (RUN falls): the rest is not drawn, C_IDX[2] not stored, bit 18 next");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A08, ok);
		osd_bind_now(16'h0A08, ok);
		make_row(0);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the row is being drawn when RUN falls", ok, 1);
		gpo_store(GPO_IO);
		wait_stopped(1000, ok);
		check("the terminal store lands", ok, 1);
		repeat (1000) @(posedge clk_sys);
		peek(C_IDX2, v); check("the row's tail is not stored", v, 32'd0);
		bad = 0;
		repeat (200) begin @(posedge clk_sys); #1; if (ocram_we === 1'b1) bad = bad + 1; end
		check("no byte lands after the link drains", bad, 0);
		reset_floor;
		zero_page;
		poke(H_IDX2, 32'd0);
		osd_head = 0;
		run_edge(0, 0); wait_armed(1000, ok);
		poke(H_BIND, 32'h0000_0800);
		poke(H_HELLO, {16'h4F43, 16'h0A09});
		wait_echo(16'h0A09, 1000, ok);
		peek(C_STATE, v); check("the next hello's C_STATE bit 18", v[18], 1);
		$display("-- the session ends mid-row (H_HELLO changes): the rest is not drawn, C_IDX[2] not stored, bit 18 next");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A0A, ok);
		osd_bind_now(16'h0A0A, ok);
		make_row(1);
		osd_head = 0;
		osd_publish_row(1);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the row is being drawn when H_HELLO changes", ok, 1);
		poke(H_HELLO, 32'd0);
		wait_armed(1000, ok);
		check("H_HELLO = 0 ends the session: ARMED", ok, 1);
		repeat (1000) @(posedge clk_sys);
		peek(C_IDX2, v); check("the row's tail is not stored", v, 32'd0);
		zero_page;
		poke(H_IDX2, 32'd0);
		osd_head = 0;
		poke(H_BIND, 32'h0000_0800);
		poke(H_HELLO, {16'h4F43, 16'h0A0B});
		wait_echo(16'h0A0B, 1000, ok);
		check("a new session after the change", ok, 1);
		peek(C_STATE, v); check("the next hello's C_STATE bit 18", v[18], 1);
	end
endtask

// 22. a frozen clk_sys
`ifdef MISTER_OCRAM_DIAG
task case22;
	begin
		$display("-- frozen clk_sys (GPO 25 = 1 mid-row): the walker waits, polls and the stop run, no echo until thaw");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0A0C, ok);
		osd_bind_now(16'h0A0C, ok);
		make_row(0); make_row(1);
		spi_row(0);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the row is being drawn when GPO 25 rises", ok, 1);
		gpo_store(GPO_RUN | GPO_FRZ);          // RUN held, the freeze knob set
		repeat (300) @(posedge clk_sys);
		bad = 0;
		repeat (200) begin @(posedge clk_sys); #1; if (ocram_we === 1'b1) bad = bad + 1; end
		check("no byte lands while frozen", bad, 0);
		peek(C_IDX2, v); check("the row's tail is not stored while frozen", v, 32'd0);
		h0 = m_hello_reads;
		repeat (4 << POLLC) @(posedge clk);
		check("the master still polls while frozen", m_hello_reads - h0 > 0, 1);
		// the stop proof lands while frozen
		gpo_store(GPO_IO | GPO_FRZ);           // RUN 0, the freeze held
		wait_stopped(1000, ok);
		check("the stop proof lands while frozen", ok, 1);
		// a new RUN edge and hello get ARMED but no echo while frozen
		reset_floor;
		osd_clear;
		zero_page;
		osd_head = 0;
		poke(H_IDX2, 32'd0);
		gpo_store(GPO_IO | GPO_FRZ);
		gpo_store(GPO_RUN | GPO_FRZ);          // the new RUN edge, still frozen
		wait_armed(1000, ok);
		check("a new RUN edge arms while frozen", ok, 1);
		repeat (200) @(posedge clk_sys);      // let the freeze cross to clk_sys
		check("the frozen half reports not at rest", c0_rest, 0);
		poke(H_HELLO, {16'h4F43, 16'h0A0D});
		wait_echo(16'h0A0D, 1200, ok);
		check("no echo while frozen (the hello waits for rest)", ok, 0);
		peek(C_VERSION, v); check("no hello store while frozen", v, 32'd0);
		gpo_store(GPO_RUN);                    // thaw
		wait_echo(16'h0A0D, 1000, ok);
		check("the echo comes on thaw", ok, 1);
		osd_clear;
		make_row(1);
		spi_row(1);
		osd_head = 0;
		poke(H_BIND, 32'h0000_0800);
		poke(H_IDX2, 32'd0);
		poke(H_HELLO, {16'h4F43, 16'h0A0D});
		osd_publish_row(1);
		osd_publish;
		osd_wait_tail(65, 10000, ok);
		check("a fresh row draws after the thaw", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's after the thaw", bad, 0);
	end
endtask
`endif

// 23. the torture sink
`ifdef MISTER_OCRAM_DIAG
task case23;
	begin
		$display("-- the torture sink: 2,000 records of random lengths 1..1,500, crossing the ring's end many times");
		reset_floor;
		fast_lat = 1;
		ts_reset;
		start_session(0, 0, 0, 16'h0B01, ok);
		for (r = 0; r < 2000; r = r + 1) begin
			j = ($random(seed) & 32'h7FFF_FFFF);
			if (j % 16 == 0) len = 201 + (j % 1300);  // one in sixteen is long, up to 1,500
			else             len = 1 + (j % 100);
			ts_wait_room(1 + len);
			ts_record(len, -1, 32'd0, 0);
			evt_take(ok1);
			if (r % 64 == 0) check($sformatf("torture record %0d stored", r), ts_recs, r + 1);
		end
		wait_ts_drain(20000, ok);
		check("the sink drains the ring", ok, 1);
		wait_verdict(2000, 0, 20000, ok);
		check("a VERDICT with 2,000 records is posted", ok, 1);
		check("VERDICT: records", vd_last[0], 2000);
		check("VERDICT: words", vd_last[1], ts_words_exp);
		check("VERDICT: errors", vd_last[2], 0);
		check("VERDICT: first_g", vd_last[3], 0);
		check("VERDICT: first_got", vd_last[4], 0);
		check("VERDICT: sum", vd_last[5], ts_sum_exp);
		check("VERDICT: skipped", vd_last[6][31:16], 0);
		check("VERDICT: deepest is at most the ring", vd_last[6][15:0] <= TS_WORDS, 1);
		check("VERDICT: the OSD statistics are 0 with no rows", vd_last[7], 0);
		check("no protocol error over the torture traffic", mon_err, 0);
	end
endtask

// 24. torture errors
task case24;
	reg [31:0] badv;
	begin
		$display("-- torture errors: one corrupted payload word and one wrong seq are each counted");
		reset_floor;
		fast_lat = 1;
		ts_reset;
		start_session(0, 0, 0, 16'h0B02, ok);
		badv = 32'hDEAD_BEEF;
		ts_record(10, 3, badv, 0);             // the bad word is global g = 3
		ts_record(5, -1, 32'd0, 1);            // a wrong seq
		wait_ts_drain(20000, ok);
		check("the sink drains the ring", ok, 1);
		wait_verdict(2, 0, 20000, ok);
		check("a VERDICT with 2 records is posted", ok, 1);
		check("VERDICT: records", vd_last[0], 2);
		check("VERDICT: words", vd_last[1], 15);
		check("VERDICT: errors (a bad word and a bad seq)", vd_last[2], 2);
		check("VERDICT: first_g", vd_last[3], 3);
		check("VERDICT: first_got", vd_last[4], badv);
		check("VERDICT: sum", vd_last[5], ts_sum_exp);
	end
endtask

// 25. concurrency
task case25;
	integer rows_done;
	begin
		$display("-- concurrency: OSD rows, torture records and MARKs at once");
		reset_floor;
		fast_lat = 1;
		osd_clear;
		ts_reset;
		start_session(0, 0, 8, 16'h0B03, ok);
		osd_bind_now(16'h0B03, ok);
		make_row(0); make_row(1);
		spi_row(0);  spi_row(1);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		for (r = 0; r < 40; r = r + 1) begin
			len = 1 + (($random(seed) & 32'h7FFF_FFFF) % 200);
			ts_wait_room(1 + len);
			ts_record(len, -1, 32'd0, 0);
			evt_take(ok1);
		end
		// the second row follows the first in the ring: osd_head is already the head the first published
		osd_publish_row(1);
		osd_publish;
		wait_ts_drain(20000, ok);
		check("the sink drains the ring", ok, 1);
		osd_wait_tail(130, 20000, ok);
		check("every OSD row lands", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);
		wait_verdict(40, 2, 20000, ok);
		check("a VERDICT with 40 records is posted", ok, 1);
		check("VERDICT: records", vd_last[0], 40);
		check("VERDICT: words", vd_last[1], ts_words_exp);
		check("VERDICT: errors", vd_last[2], 0);
		check("VERDICT: sum", vd_last[5], ts_sum_exp);
		check("VERDICT: the OSD row count", vd_last[7][31:16], 2);
		check("no protocol error with every consumer busy", mon_err, 0);
		check("MARKs were posted beside the consumers", mark_published > 0, 1);
	end
endtask
`endif

// 27. the line held high with the EVT ring undrained
`ifdef MISTER_OCRAM_DIAG
task case27;
	integer r, jj, l;
	begin
		$display("-- the line held high, EVT undrained: 8 OSD rows and 200 torture records still land, one re-read per turn");
		reset_floor;
		fast_lat = 1;
		osd_clear;
		ts_reset;
		start_session(0, 0, 8, 16'h0D01, ok);       // H_LINE bit 3; the host never stores the EVT tail
		osd_bind_now(16'h0D01, ok);
		ok = 0; i = 0;
		while (!ok && i < 200000) begin @(posedge clk); i = i + 1; if (line_out === 1'b1) ok = 1; end
		check("the line is high before the traffic", ok, 1);
		// the bound is between consumer grants, so the counters start with the traffic
		rr_wait_since = 0; rr_wait_max = 0; grants_all = 0;
		// a torture backlog first, so the sink keeps a request pending through the OSD rows
		for (r = 0; r < 200; r = r + 1) begin
			jj = ($random(seed) & 32'h7FFF_FFFF);
			l = 1 + (jj % 200);
			ts_wait_room_nd(1 + l);
			ts_record(l, -1, 32'd0, 0);
		end
		// then the 8 rows through the OCRAM writer, their twins over SPI, in one head store
		osd_head = 0;
		for (r = 0; r < 8; r = r + 1) begin
			make_row(r);
			spi_row(r);
			osd_publish_row(r);
		end
		osd_publish;
		osd_wait_tail(8*65, 20000, ok);
		check("every row lands while the line is high", ok, 1);
		wait_ts_drain_nd(20000, ok);
		check("the sink drains its ring while the line is high", ok, 1);
		check("the line is still high when the traffic ends", line_out, 1);
		osd_compare(bad);
		check("every row is byte-equal to osd A", bad, 0);
		// the host drains now: the verdict with both counters, then the arbitration bound
		wait_verdict(200, 8, 20000, ok);
		check("a VERDICT with 200 records and 8 rows is posted", ok, 1);
		check("VERDICT: records", vd_last[0], 200);
		check("VERDICT: words", vd_last[1], ts_words_exp);
		check("VERDICT: errors", vd_last[2], 0);
		check("VERDICT: sum", vd_last[5], ts_sum_exp);
		check("VERDICT: the OSD row count", vd_last[7][31:16], 8);
		$display("   %0d tail re-reads; the longest a waiting consumer sat behind between two grants: %0d",
		         line_rr_all, rr_wait_max);
		check("at most one EVT tail re-read a waiting consumer sits behind, between two grants", rr_wait_max <= 1, 1);
		check("the consumers were granted repeatedly", grants_all > 2000, 1);
		check("re-reads occurred during the traffic", line_rr_all > 100, 1);
	end
endtask
`endif

// The SECTOR tier (MISTER_OCRAM_SECTOR_SLOT): the core's block reader on clk_sys, the host's SECTOR ring.
`ifdef MISTER_OCRAM_SECTOR_SLOT
localparam [15:0] SEC_BASE  = 16'h7000;
localparam integer SEC_WORDS = 8192;
localparam integer SREC = SFRAME + 2;       // a FRAME record's words: header, LBA, payload

// the core: one request at a time; it falls with the ack's rise; the strobes land in cbuf; a frame ends at the fall
reg  [15:0] cbuf [0:8191];
integer     c_strobes = 0, c_frames = 0;
reg         c_ack_d = 1'b0;
always @(posedge clk_sys) begin
	c_ack_d <= x_ack;
	if (x_ack && !c_ack_d) x_req <= 1'b0;
	if (x_wr && x_ack) begin cbuf[x_adr] <= x_dat; c_strobes = c_strobes + 1; end   // lw_blk_mux's gate
	if (!x_ack && c_ack_d) c_frames = c_frames + 1;
end
task core_ask(input [31:0] lba);
	integer j;
	begin
		for (j = 0; j < 2 * SFRAME; j = j + 1) cbuf[j] = 16'hDEAD;
		@(negedge clk_sys); x_lba = lba; x_req = 1'b1;
	end
endtask
task core_drop;
	begin @(negedge clk_sys); x_req = 1'b0; end
endtask
task core_wait(input integer f0, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			if (c_frames > f0) ok = 1;
			else begin @(posedge clk); t = t + 1; end
		end
	end
endtask
// a frame's payload word j: the LBA, a disc generation and the index
function [31:0] sword(input [31:0] lba, input integer gen, input integer j);
	sword = v_of({lba[11:0], gen[3:0], j[15:0]});
endfunction
// the frame as the core holds it: zeros from word z on (z = SFRAME: none)
task core_check(input string what, input [31:0] lba, input integer gen, input integer z);
	integer j, bad;
	reg [31:0] w;
	begin
		bad = 0;
		for (j = 0; j < SFRAME; j = j + 1) begin
			w = (j >= z) ? 32'd0 : sword(lba, gen, j);
			if ({cbuf[2 * j + 1], cbuf[2 * j]} !== w) begin
				if (bad < 4) $display("   %s: word %0d: got %04h%04h exp %08h", what, j, cbuf[2*j+1], cbuf[2*j], w);
				bad = bad + 1;
			end
		end
		check(what, bad, 0);
	end
endtask

// the host's SECTOR ring: records at the free-running word index sec_head, one H_IDX[4] store publishes them
integer sec_head = 0;
task sec_put(input [31:0] v);
	begin poke(SEC_BASE + ((sec_head[15:0] & (SEC_WORDS - 1)) << 2), v); sec_head = sec_head + 1; end
endtask
task sec_frame(input [31:0] lba, input integer gen);
	integer j;
	begin
		sec_put({8'h10, 8'd0, SFRAME[15:0] + 16'd1});
		sec_put(lba);
		for (j = 0; j < SFRAME; j = j + 1) sec_put(sword(lba, gen, j));
	end
endtask
task sec_publish;
	begin poke(H_IDX4, {16'd0, sec_head[15:0]}); end
endtask
function [15:0] sec_tail(input dummy);
	sec_tail = mem[C_IDX4 >> 2][15:0];
endfunction
task rq_drain;
	integer got;
	begin got = 1; while (got) evt_take(got); end
endtask
task rq_wait(input integer n0, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 20) begin
			rq_drain;
			if (rq_n > n0) ok = 1;
			else begin repeat (5) @(posedge clk); t = t + 1; end
		end
	end
endtask
task sec_session(input [15:0] nonce, input integer osd);
	begin
		reset_floor;
		sec_head = 0; rq_n = 0; rq_published = 0; osd_head = 0;
		x_req = 1'b0; x_reset = 1'b0;
		start_session(0, 0, 0, nonce, ok);        // its zero_page clears H_SECTOR and H_IDX[4]
		poke(H_SECTOR, 32'd1);
		if (osd) poke(H_BIND, 32'h0000_0800);
		wait_word(C_BIND, osd ? 32'h0000_0801 : 32'h0000_0001, 2000, ok);
		check("C_BIND bit 0 is stored once the slot's mux is on the mailbox", ok, 1);
		check("the slot's mux is on the mailbox (en_sys)", x_en, 1);
	end
endtask
task wait_bind0(input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			if (mem[C_BIND >> 2][0] === 1'b0) ok = 1;
			else begin @(posedge clk); t = t + 1; end
		end
	end
endtask
// the index of the first log entry that writes off (with data d if dm), from k on; -1 if none
function integer tl_find(input integer k, input [15:0] off, input [31:0] d, input dm, input we);
	integer q;
	begin
		tl_find = -1;
		for (q = tl_n - 1; q >= k; q = q - 1)
			if (tl_we[q] == we && tl_off[q] == off && (!dm || tl_dat[q] == d)) tl_find = q;
	end
endfunction

// S1. the bind and its transitions
task sec_case1;
	begin
		$display("-- SECTOR: H_SECTOR bit 0 binds the slot: C_BIND bit 0 follows en_sys, 1, 0, 1; bit 11 apart");
		sec_session(16'h0C01, 0);
		poke(H_SECTOR, 32'd0);
		wait_word(C_BIND, 32'd0, 2000, ok);
		check("H_SECTOR bit 0 cleared: C_BIND bit 0 = 0", ok, 1);
		check("the mux is back on SPI", x_en, 0);
		poke(H_SECTOR, 32'd1);
		wait_word(C_BIND, 32'd1, 2000, ok);
		check("set again: C_BIND bit 0 = 1", ok, 1);
		poke(H_BIND, 32'h0000_0800);
		wait_word(C_BIND, 32'h0000_0801, 2000, ok);
		check("the OSD bind beside it: C_BIND = 0x801", ok, 1);
		check("C_CAPS has bit 4 (ring 4)", mem[C_CAPS >> 2][4], 1);
	end
endtask

// S2. play, REQUEST post and re-post
task sec_case2;
	integer f0, n0;
	begin
		$display("-- SECTOR: a request with the ring empty posts one REQUEST; the frame plays; a new request re-posts");
		sec_session(16'h0C02, 0);
		n0 = rq_n;
		core_ask(32'd1000);
		rq_wait(n0, 2000, ok);
		check("a REQUEST is posted", ok, 1);
		check("its LBA", rq_lba_log[n0], 32'd1000);
		repeat (40 << POLLC) @(posedge clk);
		rq_drain;
		check("one REQUEST while the request stands unanswered", rq_n - n0, 1);
		f0 = c_frames;
		sec_frame(32'd1000, 0); sec_publish;
		core_wait(f0, 5000, ok);
		check("the frame plays", ok, 1);
		core_check("the frame's payload, as the core holds it", 32'd1000, 0, SFRAME);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 1000, ok);
		check("C_IDX[4] moves past the record", ok, 1);
		n0 = rq_n;
		core_ask(32'd1001);
		rq_wait(n0, 2000, ok);
		check("the next request posts its own REQUEST", ok && rq_lba_log[n0] == 32'd1001, 1);
		f0 = c_frames;
		sec_frame(32'd1001, 0); sec_publish;
		core_wait(f0, 5000, ok);
		core_check("the second frame's payload", 32'd1001, 0, SFRAME);
		check("REQUEST records seen by the monitor", rq_published, rq_n);
	end
endtask

// S3. prefetch several frames ahead
task sec_case3;
	integer f0, n0, k;
	begin
		$display("-- SECTOR: six frames prefetched ahead of the requests play in turn, with no REQUEST");
		sec_session(16'h0C03, 0);
		for (k = 0; k < 6; k = k + 1) sec_frame(32'd2000 + k, 0);
		sec_publish;
		n0 = rq_n;
		for (k = 0; k < 6; k = k + 1) begin
			f0 = c_frames;
			core_ask(32'd2000 + k);
			core_wait(f0, 5000, ok);
			core_check($sformatf("prefetched frame %0d", k), 32'd2000 + k, 0, SFRAME);
		end
		rq_drain;
		check("no REQUEST for a prefetched frame", rq_n - n0, 0);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 200, ok);
		check("C_IDX[4] at the head once the last word's done is back", ok, 1);
	end
endtask

// S4. mismatch discard, S5. no request keeps the frame
task sec_case4;
	integer f0, n0;
	begin
		$display("-- SECTOR: frames for other LBAs are discarded up to the requested one; with no request a frame waits");
		sec_session(16'h0C04, 0);
		sec_frame(32'd3000, 0); sec_frame(32'd3001, 0); sec_frame(32'd3002, 0); sec_publish;
		repeat (20 << POLLC) @(posedge clk);
		check("no request: the frames wait, C_IDX[4] = 0", sec_tail(1'b0), 16'd0);
		check("no request: no strobe", c_strobes > 0 && x_ack, 0);
		f0 = c_frames;
		core_ask(32'd3002);
		core_wait(f0, 5000, ok);
		check("the requested frame plays", ok, 1);
		core_check("its payload (3000 and 3001 discarded)", 32'd3002, 0, SFRAME);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 200, ok);
		check("C_IDX[4] at the head once the last word's done is back", ok, 1);
		n0 = rq_n;
		core_ask(32'd3000);
		rq_wait(n0, 2000, ok);
		check("the discarded LBA is asked for again", ok && rq_lba_log[n0] == 32'd3000, 1);
		f0 = c_frames;
		sec_frame(32'd3000, 1); sec_publish;
		core_wait(f0, 5000, ok);
		core_check("the re-sent frame plays", 32'd3000, 1, SFRAME);
	end
endtask

// S6. a disc swap: H_SECTOR bit 0 falls with 12 frames queued; none of them plays after the rebind
task sec_case6;
	integer f0, k, a, b;
	begin
		$display("-- SECTOR: a disc swap with 12 frames queued: the tail jumps to the head before C_BIND bit 0 = 0");
		sec_session(16'h0C06, 0);
		for (k = 0; k < 12; k = k + 1) sec_frame(32'd6000 + k, 0);
		sec_publish;
		repeat (8 << POLLC) @(posedge clk);
		check("queued, unplayed: C_IDX[4] = 0", sec_tail(1'b0), 16'd0);
		tl_n = 0; tl_on = 1;
		poke(H_SECTOR, 32'd0);
		wait_bind0(3000, ok);
		tl_on = 0;
		check("C_BIND bit 0 = 0", ok, 1);
		check("every queued frame discarded: C_IDX[4] = the head", sec_tail(1'b0), sec_head[15:0]);
		a = tl_find(0, C_IDX4, {16'd0, sec_head[15:0]}, 1, 1);
		b = tl_find(0, C_BIND, 32'd0, 1, 1);
		check("the C_IDX[4] store precedes the C_BIND bit-0 store", a >= 0 && b > a, 1);
		check("the head was read for it (H_IDX[4] before the store)", tl_find(0, H_IDX4, 0, 0, 0) >= 0 &&
		      tl_find(0, H_IDX4, 0, 0, 0) < a, 1);
		for (k = 0; k < 12; k = k + 1) sec_frame(32'd6000 + k, 1);
		sec_publish;
		poke(H_SECTOR, 32'd1);
		wait_word(C_BIND, 32'd1, 3000, ok);
		check("the rebind", ok, 1);
		for (k = 0; k < 12; k = k + 1) begin
			f0 = c_frames;
			core_ask(32'd6000 + k);
			core_wait(f0, 5000, ok);
			core_check($sformatf("after the swap, LBA %0d is the new disc's", 6000 + k), 32'd6000 + k, 1, SFRAME);
		end
	end
endtask

// S7. H_SECTOR dropped mid-frame: the frame finishes, the frame behind it is discarded
task sec_case7;
	integer f0, s0;
	begin
		$display("-- SECTOR: H_SECTOR bit 0 cleared mid-frame: that frame plays out whole, the next is discarded");
		sec_session(16'h0C07, 0);
		sec_frame(32'd8000, 0); sec_frame(32'd8001, 0); sec_publish;
		f0 = c_frames; s0 = c_strobes;
		core_ask(32'd8000);
		i = 0; while (c_strobes < s0 + 40 && i < 400000) begin @(posedge clk); i = i + 1; end
		poke(H_SECTOR, 32'd0);
		core_wait(f0, 5000, ok);
		check("the frame completes", ok, 1);
		core_check("its payload is whole", 32'd8000, 0, SFRAME);
		wait_bind0(3000, ok);
		check("C_BIND bit 0 = 0 after it", ok, 1);
		check("the frame behind it discarded: C_IDX[4] = the head", sec_tail(1'b0), sec_head[15:0]);
		repeat (100) @(posedge clk_sys);
		check("the mux is back on SPI", x_en, 0);
	end
endtask

// S8. unbind while a REQUEST is part-written: the header and LBA stored, the head store pending
task sec_case8;
	integer n0, b, c, d, q, late;
	begin
		$display("-- SECTOR: H_SECTOR cleared while a REQUEST's head store is owed: the record completes first");
		sec_session(16'h0C08, 0);
		n0 = rq_n;
		tl_n = 0; tl_on = 1;
		stall_wd = 32'd7000; stall_n = 3000; stall_w_en = 1;    // the LBA's store: longer than a poll period
		core_ask(32'd7000);
		i = 0; while (!stall_on && i < 200000) begin @(posedge clk); i = i + 1; end
		check("the REQUEST's LBA store is in flight", stall_on, 1);
		poke(H_SECTOR, 32'd0);
		wait_bind0(3000, ok);
		repeat (20 << POLLC) @(posedge clk);
		tl_on = 0;
		check("C_BIND bit 0 = 0", ok, 1);
		b = -1;
		for (q = 0; q < tl_n; q = q + 1) if (b < 0 && tl_we[q] && tl_dat[q] == 32'd7000) b = q;
		c = tl_find(b < 0 ? 0 : b, H_SECTOR, 32'd0, 1, 0);
		d = tl_find(b < 0 ? 0 : b, C_IDX3, 0, 0, 1);
		check("the LBA stored, then H_SECTOR read as 0, then the head stored", b >= 0 && c > b && d > c, 1);
		check("C_BIND bit 0 = 0 only after the head store", tl_find(0, C_BIND, 32'd0, 1, 1) > d, 1);
		late = 0;
		for (q = tl_find(0, C_BIND, 32'd0, 1, 1); q >= 0 && q < tl_n; q = q + 1)
			if (tl_we[q] && tl_dat[q] == REQ_HEADER) late = late + 1;
		check("no REQUEST header after the C_BIND bit-0 store", late, 0);
		rq_drain;
		check("the one REQUEST is whole, for LBA 7000", rq_n - n0 == 1 && rq_lba_log[n0] == 32'd7000, 1);
		core_drop;
	end
endtask

// S9. RUN falls mid-frame; S10. the consumer's reset mid-frame
task sec_case9;
	integer f0, s0, z;
	begin
		$display("-- SECTOR: RUN falls mid-frame: the feeder zero-fills, the ack completes; C_STATE bit 20 next");
		sec_session(16'h0C09, 0);
		sec_frame(32'd8100, 0); sec_publish;
		f0 = c_frames; s0 = c_strobes;
		core_ask(32'd8100);
		i = 0; while (c_strobes < s0 + 100 && i < 400000) begin @(posedge clk); i = i + 1; end
		gpo_store(GPO_IO);
		core_wait(f0, 5000, ok);
		check("the core's ack completes", ok, 1);
		z = 0; while (z < SFRAME && {cbuf[2*z+1], cbuf[2*z]} === sword(32'd8100, 0, z)) z = z + 1;
		check("the words before the cut are the frame's", z >= 40, 1);
		core_check("then zeros to the end", 32'd8100, 0, z);
		wait_stopped(1000, ok);
		reset_floor;
		poke(H_SECTOR, 32'd1);
		run_edge(0, 0); wait_armed(1000, ok);
		poke(H_HELLO, {16'h4F43, 16'h0C0A});
		wait_echo(16'h0C0A, 1000, ok);
		peek(C_STATE, v); check("the next hello's C_STATE bit 20 (a SECTOR record abandoned)", v[20], 1);

		$display("-- SECTOR: the consumer's reset mid-frame zero-fills it; the rest is consumed; the next frame plays");
		sec_session(16'h0C0B, 0);
		sec_frame(32'd8200, 0); sec_frame(32'd8201, 0); sec_publish;
		f0 = c_frames; s0 = c_strobes;
		core_ask(32'd8200);
		i = 0; while (c_strobes < s0 + 60 && i < 400000) begin @(posedge clk); i = i + 1; end
		@(negedge clk_sys); x_reset = 1'b1; @(negedge clk_sys); x_reset = 1'b0;
		core_wait(f0, 5000, ok);
		check("the ack completes", ok, 1);
		z = 0; while (z < SFRAME && {cbuf[2*z+1], cbuf[2*z]} === sword(32'd8200, 0, z)) z = z + 1;
		core_check("zeros from the next word", 32'd8200, 0, z);
		f0 = c_frames;
		core_ask(32'd8201);
		core_wait(f0, 5000, ok);
		core_check("the frame after it plays whole", 32'd8201, 0, SFRAME);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 200, ok);
		check("C_IDX[4] at the head once the last word's done is back", ok, 1);
	end
endtask

// S11. a frozen clk_sys mid-frame; S12. the request withdrawn while SEC_HEAD crosses
task sec_case11;
	integer f0, s0, h1;
	begin
		$display("-- SECTOR: clk_sys stopped mid-frame: the master keeps polling; on thaw the frame completes whole");
		sec_session(16'h0C0C, 0);
		sec_frame(32'd8300, 0); sec_publish;
		f0 = c_frames; s0 = c_strobes;
		core_ask(32'd8300);
		i = 0; while (c_strobes < s0 + 80 && i < 400000) begin @(posedge clk); i = i + 1; end
		sys_run = 1'b0;
		h1 = m_hello_reads;
		repeat (20 << POLLC) @(posedge clk);
		check("the master polls while clk_sys is stopped", m_hello_reads - h1 > 4, 1);
		check("C_IDX[4] not stored while frozen", sec_tail(1'b0), 16'd0);
		sys_run = 1'b1;
		core_wait(f0, 5000, ok);
		check("on thaw the frame completes", ok, 1);
		core_check("its payload is whole", 32'd8300, 0, SFRAME);

		$display("-- SECTOR: the request withdrawn while the frame's head crosses: answered 'no request', the frame waits");
		sec_session(16'h0C0D, 0);
		f0 = c_frames;
		sec_frame(32'd8400, 0);
		stall_ra = SEC_BASE + 16'd4; stall_n = 2000; stall_r_en = 1;   // the frame's LBA word
		core_ask(32'd8400);
		repeat (4) @(posedge clk_sys);
		sec_publish;
		i = 0; while (!stall_on && i < 400000) begin @(posedge clk); i = i + 1; end
		check("the walker reads the frame's LBA for a standing request", stall_on, 1);
		core_drop;
		repeat (60 << POLLC) @(posedge clk);
		check("no strobe for the withdrawn request", c_frames, f0);
		check("the frame waits: C_IDX[4] = 0", sec_tail(1'b0), 16'd0);
		core_ask(32'd8400);
		core_wait(f0, 5000, ok);
		check("asked again, it plays", ok, 1);
		core_check("its payload", 32'd8400, 0, SFRAME);
	end
endtask

// S13. OSD and SECTOR rings interleaved; S14. faults on rings 3 and 4 drop the bind
task sec_case13;
	integer f0, k, r0;
	begin
		$display("-- SECTOR: OSD rows and SECTOR frames interleaved: both rings drain, each payload whole");
		sec_session(16'h0C0E, 1);
		osd_clear;
		for (r0 = 0; r0 < 8; r0 = r0 + 1) begin make_row(r0); spi_row(r0); end
		for (k = 0; k < 4; k = k + 1) sec_frame(32'd8500 + k, 0);
		sec_publish;
		for (r0 = 0; r0 < 8; r0 = r0 + 1) osd_publish_row(r0);
		osd_publish;
		for (k = 0; k < 4; k = k + 1) begin
			f0 = c_frames;
			core_ask(32'd8500 + k);
			core_wait(f0, 5000, ok);
			core_check($sformatf("frame %0d among the rows", k), 32'd8500 + k, 0, SFRAME);
		end
		osd_wait_tail(8 * 65, 10000, ok);
		check("every row drawn", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);

		$display("-- SECTOR: a FRAME length past the head stops ring 4 (C_STATE bit 12) and drops the bind");
		sec_session(16'h0C0F, 0);
		sec_put({8'h10, 8'd0, SFRAME[15:0] + 16'd1}); sec_put(32'd8600);
		sec_publish;                               // two words published of a 590-word record
		core_ask(32'd8600);
		wait_bind0(3000, ok);
		check("C_BIND bit 0 = 0", ok, 1);
		peek(C_STATE, v); check("C_STATE bit 12", v[12], 1);
		repeat (100) @(posedge clk_sys);
		check("the mux is back on SPI", x_en, 0);
		core_drop;

		$display("-- SECTOR: a host EVT tail beyond the ring stops ring 3 (C_STATE bit 11) and drops the bind");
		sec_session(16'h0C10, 0);
		poke(H_IDX3, 32'h0000_7000);
		wait_bind0(3000, ok);
		check("C_BIND bit 0 = 0", ok, 1);
		peek(C_STATE, v); check("C_STATE bit 11", v[11], 1);
	end
endtask

// S15. the ring held part-full (never full) for many records, order and payload per record
task sec_case15;
	integer f0, k, nxt, ahead, bad15, lim;
	begin
		$display("-- SECTOR: 24 frames through a ring kept 3-10 frames ahead, never full: order and payload each");
		sec_session(16'h0C11, 0);
		nxt = 0; bad15 = 0;
		for (k = 0; k < 24; k = k + 1) begin
			lim = 3 + (($random(seed) & 32'h7FFF_FFFF) % 8);
			while (nxt < 24 && (nxt - k) < lim) begin
				ahead = ((sec_head - sec_tail(1'b0)) & 16'hFFFF);
				if (ahead + SREC > SEC_WORDS - SREC) bad15 = bad15 + 1;    // would fill: never let it
				sec_frame(32'd9000 + nxt, 2); nxt = nxt + 1;
			end
			sec_publish;
			f0 = c_frames;
			core_ask(32'd9000 + k);
			core_wait(f0, 5000, ok);
			core_check($sformatf("record %0d, in order", k), 32'd9000 + k, 2, SFRAME);
		end
		check("the ring never held more than 12 records", bad15, 0);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 200, ok);
		check("C_IDX[4] at the head once the last word's done is back", ok, 1);
		check("no REQUEST: every frame was ahead", rq_n, 0);
	end
endtask

// B1. a C_BIND store made while a REQUEST is part-written waits for the record's head; its BIND follows at once
task sec_case16;
	integer b0, b, d, e, q;
	begin
		$display("-- SECTOR B1: a C_BIND store owed while a REQUEST is part-written follows its head; its BIND next");
		sec_session(16'h0C12, 0);
		repeat (4 << POLLC) @(posedge clk);
		rq_drain;
		tl_n = 0; tl_on = 1;
		stall_wd = 32'd7100; stall_n = 3000; stall_w_en = 1;    // the LBA's store: longer than a poll period
		core_ask(32'd7100);
		i = 0; while (!stall_on && i < 200000) begin @(posedge clk); i = i + 1; end
		check("the REQUEST's LBA store is in flight", stall_on, 1);
		poke(H_BIND, 32'h0000_0800);
		wait_word(C_BIND, 32'h0000_0801, 3000, ok);
		repeat (10 << POLLC) @(posedge clk);
		tl_on = 0;
		check("C_BIND = 0x801", ok, 1);
		b0 = -1;
		for (q = 0; q < tl_n; q = q + 1) if (b0 < 0 && tl_we[q] && tl_dat[q] == 32'd7100) b0 = q;
		d = tl_find(b0 < 0 ? 0 : b0, C_IDX3, 0, 0, 1);
		b = tl_find(0, C_BIND, 32'h0000_0801, 1, 1);
		e = -1;
		for (q = (b < 0 ? 0 : b); q < tl_n; q = q + 1)
			if (e < 0 && tl_we[q] && in_evt(tl_off[q]) && tl_dat[q][31:24] == 8'h27) e = q;
		check("the REQUEST's head, then the C_BIND store, then the BIND header", b0 >= 0 && d > b0 && b > d && e > b, 1);
		if (e >= 0) check("the BIND's arg is C_BIND[7:0]", tl_dat[e][23:16], 8'h01);
		rq_drain;
		check("the host takes that BIND last", bind_n > 0 && bind_log[bind_n - 1] == 8'h01, 1);
		core_drop;
	end
endtask

// B2. a bind change learnt from the EVT line and the BIND record behind it, with no read of C_BIND
task sec_case17;
	reg [31:0] ask1, ask2;
	integer b0, t;
	begin
		$display("-- SECTOR B2: a dropped bind is learnt from the line and its BIND record, with no timed C_BIND read");
		reset_floor;
		sec_head = 0; rq_n = 0; bind_n = 0; ev_n = 0;
		x_req = 1'b0; x_reset = 1'b0;
		start_session(0, 0, 1, 16'h0C13, ok);           // H_LINE bit 3: the EVT line
		ask1 = {29'd0, MNT_MASK, 1'b1};
		ask2 = MNT_B ? {29'd0, MNT_MASK & ~((MK == 1) ? 2'b01 : 2'b10), 1'b1} : 32'd0;
		poke(H_SECTOR, ask1);
		wait_word(C_BIND, ask1, 3000, ok);
		check("every slot bound", ok, 1);
		repeat (4 << POLLC) @(posedge clk);
		rq_drain;
		repeat (8 << POLLC) @(posedge clk);
		check("the line is low with the ring drained", line_out, 0);
		b0 = bind_n;
		poke(H_SECTOR, ask2);
		t = 0; while (!line_out && t < 300000) begin @(posedge clk); t = t + 1; end
		check("the line rises", line_out, 1);
		rq_drain;
		check("a BIND record is behind it", bind_n - b0 >= 1, 1);
		check("the last BIND shows the dropped bit", bind_n > 0 ? bind_log[bind_n - 1] : 8'hFF, ask2[7:0]);
		repeat (8 << POLLC) @(posedge clk);
		check("the line falls once the ring is drained", line_out, 0);
	end
endtask

// S18. the consumer's reset at every phase of a word, from the cycle the feeder takes it, mid-frame and at the last
// word: a word popped in the reset's cycle is answered, and a frame that ends in it strobes nothing after its ack.
integer xw_low = 0;
always @(posedge clk_sys) if (x_wr && !x_ack && xm_ack == 2'd0) xw_low = xw_low + 1;
task sec_reset_at(input integer w, input integer ph, output integer good);
	integer f0, s0, z, t, j, wl;
	reg [31:0] lba;
	begin
		lba = 32'd8700 + 32 * (w > 100) + ph;
		sec_frame(lba, 1); sec_publish;
		f0 = c_frames; s0 = c_strobes; wl = xw_low;
		core_ask(lba);
		t = 0; while (c_strobes < s0 + 2 * w && t < 400000) begin @(posedge clk); t = t + 1; end
		t = 0; @(negedge clk_sys);
		while (!(u_osd.s_v && !u_osd.s_head) && t < 20000) begin @(negedge clk_sys); t = t + 1; end
		repeat (ph) @(negedge clk_sys);
		x_reset = 1'b1; @(negedge clk_sys); x_reset = 1'b0;
		core_wait(f0, 5000, good);
		check($sformatf("reset at word %0d, phase %0d: the ack completes", w, ph), good, 1);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 3000, good);
		check($sformatf("reset at word %0d, phase %0d: every word answered, C_IDX[4] at the head", w, ph), good, 1);
		z = 0; while (z < SFRAME && {cbuf[2*z+1], cbuf[2*z]} === sword(lba, 1, z)) z = z + 1;
		t = 0; for (j = z; j < SFRAME; j = j + 1) if ({cbuf[2*j+1], cbuf[2*j]} !== 32'd0) t = t + 1;
		check($sformatf("reset at word %0d, phase %0d: the frame's words, then zeros", w, ph), z >= w && t == 0, 1);
		repeat (20) @(posedge clk_sys);
		check($sformatf("reset at word %0d, phase %0d: no strobe with the ack low", w, ph), xw_low - wl, 0);
		if (xw_low != wl) good = 0;
		rq_drain;
	end
endtask
task sec_case18;
	integer ph, f0, good;
	begin
		$display("-- SECTOR: the consumer's reset at every phase of a word: each word answered, the ring and the OSD go on");
		sec_session(16'h0C14, 1);
		osd_clear;
		good = 1;
		for (ph = 0; ph < 16 && good; ph = ph + 1) sec_reset_at(30, ph, good);
		for (ph = 0; ph < 10 && good; ph = ph + 1) sec_reset_at(SFRAME - 1, ph, good);
		sec_frame(32'd8790, 1); sec_publish;
		f0 = c_frames;
		core_ask(32'd8790);
		core_wait(f0, 5000, ok);
		check("the frame after them plays", ok, 1);
		core_check("its payload", 32'd8790, 1, SFRAME);
		make_row(2); spi_row(2);
		osd_publish_row(2); osd_publish;
		osd_wait_tail(65, 2000, ok);
		check("an OSD row after them is taken", ok, 1);
		osd_compare(bad);
		check("osd B's buffer equals osd A's", bad, 0);
	end
endtask

// S19. a request held from its first cycle to its ack whose LBA moves meanwhile: the new one is asked for, once, and
// a request that does not move is never asked for twice; one that moves for a single cycle is served all the same.
task sec_case19;
	integer f0, n0, n1, ph, refd, try;
	begin
		$display("-- SECTOR: the LBA changed under a held request, wrong frames queued ahead: one REQUEST for the new one");
		sec_session(16'h0C15, 0);
		n0 = rq_n; f0 = c_frames;
		core_ask(32'd8900);
		rq_wait(n0, 3000, ok);
		check("the first REQUEST", ok && rq_lba_log[n0] == 32'd8900, 1);
		@(negedge clk_sys); x_lba = 32'd8902;
		sec_frame(32'd8900, 3); sec_frame(32'd8901, 3); sec_publish;
		rq_wait(n0 + 1, 5000, ok);
		check("the changed LBA is asked for", ok && rq_lba_log[n0 + 1] == 32'd8902, 1);
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 3000, ok);
		check("the wrong frames are skipped", ok, 1);
		repeat (20 << POLLC) @(posedge clk);
		rq_drain;
		check("two REQUESTs in all", rq_n - n0, 2);
		check("no frame played", c_frames - f0, 0);
		sec_frame(32'd8902, 3); sec_publish;
		core_wait(f0, 5000, ok);
		check("the frame for the changed LBA plays", ok, 1);
		core_check("its payload", 32'd8902, 3, SFRAME);

		$display("-- SECTOR: the LBA gone for one cycle and back, at each phase of its frame's head: the request is served");
		refd = 0;
		for (ph = 0; ph < 4; ph = ph + 1) begin
			n0 = rq_n; f0 = c_frames; n1 = n0 + 1;
			core_ask(32'd8940 + ph);
			rq_wait(n0, 3000, ok);
			check($sformatf("one-cycle move, phase %0d: the first REQUEST", ph), ok, 1);
			sec_frame(32'd8940 + ph, 3); sec_publish;
			i = 0; @(negedge clk_sys);
			while (!(u_osd.s_v && u_osd.s_head && u_osd.w_d == 32'd8940 + ph) && i < 20000) begin
				@(negedge clk_sys); i = i + 1;
			end
			repeat (ph) @(negedge clk_sys);
			x_lba = 32'd8950; @(negedge clk_sys); x_lba = 32'd8940 + ph;
			ok = 0;
			for (try = 0; !ok && try < 6; try = try + 1) begin
				core_wait(f0, 600, ok);
				rq_drain;
				if (!ok && rq_n > n1) begin sec_frame(32'd8940 + ph, 3); sec_publish; n1 = rq_n; end
			end
			check($sformatf("one-cycle move, phase %0d: the frame plays", ph), ok, 1);
			core_check("its payload", 32'd8940 + ph, 3, SFRAME);
			check($sformatf("one-cycle move, phase %0d: at most one more REQUEST", ph), rq_n - n0 <= 2, 1);
			if (rq_n - n0 == 2) refd = refd + 1;
		end
		check("a phase had its frame refused and asked for again", refd > 0, 1);

		$display("-- SECTOR: a request that does not move, answered by a wrong frame: no second REQUEST");
		n0 = rq_n; f0 = c_frames;
		core_ask(32'd8910);
		rq_wait(n0, 3000, ok);
		sec_frame(32'd8911, 3); sec_publish;
		wait_word(C_IDX4, {16'd0, sec_head[15:0]}, 3000, ok);
		check("the wrong frame is skipped", ok, 1);
		repeat (20 << POLLC) @(posedge clk);
		rq_drain;
		check("one REQUEST in all", rq_n - n0, 1);
		sec_frame(32'd8910, 3); sec_publish;
		core_wait(f0, 5000, ok);
		check("its frame plays", ok, 1);

		$display("-- SECTOR: the LBA changed while its REQUEST is being written: that REQUEST keeps its own, one more follows");
		n0 = rq_n; f0 = c_frames;
		stall_wd = REQ_HEADER; stall_n = 3000; stall_w_en = 1;
		core_ask(32'd8920);
		i = 0; while (!stall_on && i < 200000) begin @(posedge clk); i = i + 1; end
		check("the REQUEST's header store is in flight", stall_on, 1);
		@(negedge clk_sys); x_lba = 32'd8921;
		rq_wait(n0 + 1, 5000, ok);
		check("a second REQUEST", ok, 1);
		check("the first names the LBA it was opened for", rq_lba_log[n0], 32'd8920);
		check("the second the changed one", rq_lba_log[n0 + 1], 32'd8921);
		repeat (20 << POLLC) @(posedge clk);
		rq_drain;
		check("two REQUESTs in all", rq_n - n0, 2);
		sec_frame(32'd8921, 3); sec_publish;
		core_wait(f0, 5000, ok);
		check("the changed LBA's frame plays", ok, 1);
	end
endtask
`endif

`ifdef MISTER_OCRAM_EVT
////////////////////////  the events tier's cases (arm I)  ////////////////////////

// A real hps_io (the wide bus: MISTER_LW) on the event port through hps_ocram_evt, and a twin hps_io on the same
// core inputs that the bench polls over its own link: each record is compared with the twin's link reply (the
// 0x29 words, the 0x36 byte, the 0x3C index, the 0x?3F level). With MISTER_DISABLE_SPI_EVT the twin's replies read
// 0, and the records are compared with the values the core drove.
reg [127:0] e_sin = 128'd0;
reg         e_sset = 1'b0, e_ireq = 1'b0, e_ureq = 1'b0;
reg   [7:0] e_info = 8'd0, e_uidx = 8'd0;
reg  [15:0] e_r0 = 16'd0, e_r1 = 16'd0, e_r2 = 16'd0, e_r3 = 16'd0, e_r4 = 16'd0, e_r5 = 16'd0;
reg         e_uio = 1'b0, e_stb = 1'b0, t_uio = 1'b0, t_stb = 1'b0;
reg  [15:0] e_din = 16'd0, t_din = 16'd0;
wire        e_take;
wire [383:0] ebus, tbus2;
assign (weak0, weak1) ebus[383:46] = 338'd0;
assign (weak0, weak1) tbus2[383:46] = 338'd0;
assign ebus[45:38] = 8'd0;
assign tbus2[45:38] = 8'd0;
assign ebus[35:33] = {1'b0, e_uio, e_stb};
assign tbus2[35:33] = {1'b0, t_uio, t_stb};
assign ebus[31:16] = e_din;
assign tbus2[31:16] = t_din;
assign ebus[382] = e_take;
hps_io #(.CONF_STR("EVT;;"), .WIDE(1)) ev_io
(
	.clk_sys(clk_sys), .HPS_BUS(ebus), .ioctl_wait(1'b0), .ioctl_din(16'd0), .sd_rd(1'b0), .sd_wr(1'b0),
	.status_in(e_sin), .status_set(e_sset), .info_req(e_ireq), .info(e_info),
	.ioctl_upload_req(e_ureq), .ioctl_upload_index(e_uidx),
	.joystick_0_rumble(e_r0), .joystick_1_rumble(e_r1), .joystick_2_rumble(e_r2),
	.joystick_3_rumble(e_r3), .joystick_4_rumble(e_r4), .joystick_5_rumble(e_r5)
);
hps_io #(.CONF_STR("EVT;;"), .WIDE(1)) tw_eio
(
	.clk_sys(`OCRAM_TB_TWCLK), .HPS_BUS(tbus2), .ioctl_wait(1'b0), .ioctl_din(16'd0), .sd_rd(1'b0), .sd_wr(1'b0),
	.status_in(e_sin), .status_set(e_sset), .info_req(e_ireq), .info(e_info),
	.ioctl_upload_req(e_ureq), .ioctl_upload_index(e_uidx),
	.joystick_0_rumble(e_r0), .joystick_1_rumble(e_r1), .joystick_2_rumble(e_r2),
	.joystick_3_rumble(e_r3), .joystick_4_rumble(e_r4), .joystick_5_rumble(e_r5)
);
hps_ocram_evt u_evt
(
	.clk(clk), .ask(e_ask), .e_v(e_v), .e_d(e_d), .clk_sys(clk_sys), .o_d(ebus[374:333]), .take(e_take)
);

// the core's causes: a status transfer, a notice, an upload request
task e_status(input [127:0] v);
	begin
		@(negedge clk_sys); e_sin = v; e_sset = 1'b1;
		repeat (3) @(negedge clk_sys); e_sset = 1'b0;
		repeat (3) @(negedge clk_sys);
	end
endtask
task e_info_edge(input [7:0] v);
	begin
		@(negedge clk_sys); e_info = v; e_ireq = 1'b1;
		repeat (3) @(negedge clk_sys); e_ireq = 1'b0;
		repeat (3) @(negedge clk_sys);
	end
endtask
task e_upload_edge(input [7:0] v);
	begin
		@(negedge clk_sys); e_uidx = v; e_ureq = 1'b1;
		repeat (3) @(negedge clk_sys); e_ureq = 1'b0;
		repeat (3) @(negedge clk_sys);
	end
endtask

// a link transaction on one hps_io's UIO select (tw 1: the twin): the opcode word, then n words of 0; e_rep[m] is
// io_dout after word m's strobe, as the HPS reads it at the word's acknowledge
reg  [15:0] e_rep [0:15];
task e_txn(input tw, input [15:0] op, input integer n);
	integer m;
	begin
		@(negedge clk_sys); if (tw) t_uio = 1'b1; else e_uio = 1'b1;
		repeat (2) @(negedge clk_sys);
		for (m = 0; m <= n; m = m + 1) begin
			if (tw) begin t_din = (m == 0) ? op : 16'd0; t_stb = 1'b1; end
			else begin e_din = (m == 0) ? op : 16'd0; e_stb = 1'b1; end
			@(negedge clk_sys); t_stb = 1'b0; e_stb = 1'b0;
			repeat (3) @(negedge clk_sys);
			e_rep[m] = tw ? tw_eio.io_dout : ev_io.io_dout;
		end
		@(negedge clk_sys); t_uio = 1'b0; e_uio = 1'b0;
		repeat (3) @(negedge clk_sys);
	end
endtask

// the host: take every published record; wait for n more of the events tier's, at most us microseconds
task e_drain;
	integer got;
	begin got = 1; while (got) evt_take(got); end
endtask
task e_wait(input integer n, input integer us, output integer ok1);
	integer t, got;
	begin
		t = 0;
		while (evd_n < n && t < us * 20) begin
			evt_take(got);
			if (!got) begin repeat (5) @(posedge clk); t = t + 1; end
		end
		ok1 = evd_n >= n;
	end
endtask
// the record i the host took: its kind's index from the first, or -1
function integer e_find(input integer from, input [7:0] kind, input [7:0] arg, input integer use_arg);
	integer i;
	begin
		e_find = -1;
		for (i = evd_n - 1; i >= from; i = i - 1)
			if (evd_ka[i][15:8] == kind && (!use_arg || evd_ka[i][7:0] == arg)) e_find = i;
	end
endfunction
function [31:0] e_word(input integer i, input integer w);
	e_word = (i >= 0) ? evd_w[i * 4 + w] : 32'hDEAD_BEEF;
endfunction
// the twin's 0x29 status words, as the link reads them: {A, stflg}, then eight halves
reg [127:0] tw_st;
reg   [3:0] tw_flg;
task tw_status;
	integer j;
	begin
		e_txn(1, 16'h0029, 8);
		tw_flg = e_rep[0][3:0];
		for (j = 0; j < 8; j = j + 1) tw_st[j * 16 +: 16] = e_rep[1 + j];
	end
endtask

// C_BIND bound: the events bind, beside the SECTOR slot's when the SECTOR tier is built
localparam [31:0] EVT_BOUND = SEC_B ? 32'h0000_0101 : 32'h0000_0100;
task evt_session(input [15:0] nonce, input do_bind);
	begin
`ifdef MISTER_OCRAM_SECTOR_SLOT
		sec_session(nonce, 0);
`else
		reset_floor;
		osd_head = 0;
		start_session(0, 0, 0, nonce, ok);
`endif
		e_drain;
		if (do_bind) begin
			poke(H_BIND, 32'h0000_0100);
			wait_word(C_BIND, EVT_BOUND, 2000, ok);
			check("C_BIND bit 8 is stored once H_BIND bit 8 is read", ok, 1);
		end
	end
endtask

// I1. nothing posted while bit 8 is clear; at the bind, the causes standing are posted, each against its link poll
task evt_case1;
	integer n0, i, ok1, b0;
	reg [127:0] s1;
	begin
		$display("-- I1: C_BIND bit 8; nothing posted unbound; the causes standing at the bind, each against its link poll");
		e_r0 = 16'd0; e_r1 = 16'd0; e_r2 = 16'd0; e_r3 = 16'd0; e_r4 = 16'd0; e_r5 = 16'd0;
		evt_session(16'h0E01, 0);
		n0 = evd_n;
		s1 = {$random(seed), $random(seed), $random(seed), $random(seed)};
		e_status(s1);
		e_info_edge(8'h5A);
		e_upload_edge(8'h07);
		e_r2 = 16'hA55A;
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
		check("I1: no record of the events tier with C_BIND bit 8 clear", evd_n - n0, 0);
		check("I1: C_BIND bit 8 clear", mem[C_BIND >> 2][8], 0);
		// the twin's link polls of the same causes
		tw_status;
		if (!RME_B) begin
			check("I1: the twin's 0x29 flag word", {16'd0, e_rep[0]}, {24'd0, 4'hA, tw_flg});
			check("I1: the twin's status words are the transfer", tw_st !== s1, 0);
		end
		else check("I1: 0x29 reads 0 with MISTER_DISABLE_SPI_EVT", {16'd0, e_rep[0]} | (tw_st !== 128'd0), 0);
		e_txn(1, 16'h0036, 0);
		check("I1: the twin's 0x36 byte", e_rep[0], RME_B ? 16'd0 : 16'h005A);
		e_txn(1, 16'h003C, 0);
		check("I1: the twin's 0x3C word", e_rep[0], RME_B ? 16'd0 : 16'h0701);
		e_txn(1, 16'h023F, 0);
		check("I1: the twin's 0x23F level", e_rep[0], RME_B ? 16'd0 : 16'hA55A);
		// the bind
		b0 = bind_n;
		poke(H_BIND, 32'h0000_0100);
		wait_word(C_BIND, EVT_BOUND, 2000, ok1);
		check("I1: C_BIND bit 8 is stored", ok1, 1);
		e_wait(n0 + 4, 2000, ok1);
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
		// the BIND record is the SECTOR tier's (C_CAPS bit 10): without it none is posted
		if (SEC_B) check("I1: a BIND record follows the store", bind_n - b0 >= 1, 1);
		else check("I1: no BIND record without the SECTOR tier", bind_n - b0, 0);
		check("I1: four records: STATUS, INFO, UPLOAD, RUMBLE pad 2", evd_n - n0, 4);
		i = e_find(n0, 8'h20, 8'd0, 0);
		check("I1: the STATUS standing at the bind is its first", i >= 0, 1);
		check("I1: STATUS word 0", e_word(i, 0), s1[31:0]);
		check("I1: STATUS word 1", e_word(i, 1), s1[63:32]);
		check("I1: STATUS word 2", e_word(i, 2), s1[95:64]);
		check("I1: STATUS word 3", e_word(i, 3), s1[127:96]);
		if (!RME_B) check("I1: STATUS against the link's 0x29 words",
		                  {e_word(i, 3), e_word(i, 2), e_word(i, 1), e_word(i, 0)} !== tw_st, 0);
		check("I1: INFO's byte (the 0x36 reply)", e_find(n0, 8'h28, 8'h5A, 1) >= 0, 1);
		check("I1: UPLOAD's index (the 0x3C reply)", e_find(n0, 8'h29, 8'h07, 1) >= 0, 1);
		i = e_find(n0, 8'h2A, 8'd2, 1);
		check("I1: RUMBLE pad 2", i >= 0, 1);
		check("I1: RUMBLE pad 2's level (the 0x23F reply)", e_word(i, 0), 32'h0000_A55A);
		check("I1: no RUMBLE for a pad at level 0", e_find(n0, 8'h2A, 8'd0, 1), -1);
		if (RME_B) begin
			// the removal: the link's event replies read 0 on the tier's own hps_io too
			e_txn(0, 16'h0029, 2);
			check("I1: ev_io's 0x29 reads 0 (MISTER_DISABLE_SPI_EVT)", {e_rep[0], e_rep[1]}, 32'd0);
			e_txn(0, 16'h003F, 0);
			check("I1: ev_io's 0x3F reads 0 (MISTER_DISABLE_SPI_EVT)", e_rep[0], 16'd0);
		end
	end
endtask

// I2. while bound: each change once, against the twin's link poll; a level back to 0 is a record too
task evt_case2;
	integer n0, i, ok1;
	reg [127:0] s2;
	begin
		$display("-- I2: changes while bound, each against its link poll");
		n0 = evd_n;
		s2 = {$random(seed), $random(seed), $random(seed), $random(seed)};
		e_status(s2);
		e_wait(n0 + 1, 2000, ok1);
		i = e_find(n0, 8'h20, 8'd0, 0);
		check("I2: a STATUS for the transfer", i >= 0, 1);
		tw_status;
		check("I2: STATUS words, the transfer", {e_word(i, 3), e_word(i, 2), e_word(i, 1), e_word(i, 0)} !== s2, 0);
		if (!RME_B) check("I2: STATUS against the link's 0x29 words",
		                  {e_word(i, 3), e_word(i, 2), e_word(i, 1), e_word(i, 0)} !== tw_st, 0);
		n0 = evd_n;
		e_r0 = 16'h1234;
		e_wait(n0 + 1, 2000, ok1);
		e_txn(1, 16'h003F, 0);
		i = e_find(n0, 8'h2A, 8'd0, 1);
		check("I2: RUMBLE pad 0 set", e_word(i, 0), 32'h0000_1234);
		if (!RME_B) check("I2: RUMBLE pad 0 against the link's 0x3F", e_word(i, 0), {16'd0, e_rep[0]});
		n0 = evd_n;
		e_r0 = 16'h0000;
		e_wait(n0 + 1, 2000, ok1);
		i = e_find(n0, 8'h2A, 8'd0, 1);
		check("I2: RUMBLE pad 0 back to 0", (i >= 0) ? e_word(i, 0) : 32'hFFFF_FFFF, 32'd0);
		n0 = evd_n;
		e_info_edge(8'hC3);
		e_wait(n0 + 1, 2000, ok1);
		e_txn(1, 16'h0036, 0);
		check("I2: INFO's byte", e_find(n0, 8'h28, 8'hC3, 1) >= 0, 1);
		check("I2: the twin's 0x36 byte", e_rep[0], RME_B ? 16'd0 : 16'h00C3);
		n0 = evd_n;
		e_upload_edge(8'h3E);
		e_wait(n0 + 1, 2000, ok1);
		check("I2: UPLOAD's index", e_find(n0, 8'h29, 8'h3E, 1) >= 0, 1);
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
		check("I2: nothing more (the levels and the flag unchanged)", evd_n - n0, 1);
	end
endtask

// I3. a STATUS torn by a second transfer while it is written is not published; the second is, whole
task evt_case3;
	integer n0, a0, i, t, ok1;
	reg [127:0] s3, s4;
	begin
		$display("-- I3: a STATUS whose flag moves while it is written is abandoned");
		n0 = evd_n; a0 = evd_abandoned;
		s3 = {$random(seed), $random(seed), $random(seed), $random(seed)};
		s4 = ~s3;
		e_status(s3);
		t = 0;
		while (!(dut.st_wait && dut.rec_k == 11'd2) && t < 200000) begin @(posedge clk); t = t + 1; end
		check("I3: the first STATUS is open, word 0 written", t < 200000, 1);
		e_status(s4);
		e_wait(n0 + 1, 2000, ok1);
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
		check("I3: one STATUS published", evd_n - n0, 1);
		check("I3: the torn one was abandoned", evd_abandoned - a0, 1);
		i = e_find(n0, 8'h20, 8'd0, 0);
		check("I3: the one published is the second transfer, whole",
		      {e_word(i, 3), e_word(i, 2), e_word(i, 1), e_word(i, 0)} !== s4, 0);
	end
endtask

// I4. a new session: the levels last published are 0 again, and the status standing is its first STATUS
task evt_case4;
	integer n0, ok1;
	begin
		$display("-- I4: each hello: the last published level 0, the standing transfer its first STATUS");
		evt_session(16'h0E02, 1);
		n0 = evd_n;
		e_wait(n0 + 2, 2000, ok1);
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
		check("I4: STATUS and RUMBLE pad 2 again, nothing else", evd_n - n0, 2);
		check("I4: STATUS", e_find(n0, 8'h20, 8'd0, 0) >= 0, 1);
		check("I4: RUMBLE pad 2 at its level", e_word(e_find(n0, 8'h2A, 8'd2, 1), 0), 32'h0000_A55A);
	end
endtask

`ifdef MISTER_OCRAM_SECTOR_SLOT
// I5. order: a REQUEST owed with a STATUS goes first. The host's tail is shown one word short of a full ring while
// both become owed, then the real tail: both fit in the same cycle.
task evt_case5;
	integer t, e0, ok1, h;
	reg [127:0] s5;
	begin
		$display("-- I5: a REQUEST and a STATUS owed together: the REQUEST first");
		e_drain;
		h = mem[C_IDX3 >> 2];
		mem[H_IDX3 >> 2] = {16'd0, h[15:0] - 16'd2047};
		repeat (8 << POLLC) @(posedge clk);
		s5 = {$random(seed), $random(seed), $random(seed), $random(seed)};
		core_ask(32'h0000_0E05);
		e_status(s5);
		t = 0;
		while (!(dut.rq_post && dut.ev_have && dut.ev_rec) && t < 400000) begin @(posedge clk); t = t + 1; end
		check("I5: a REQUEST and a STATUS are owed, neither fits", t < 400000, 1);
		e0 = ev_n;
		mem[H_IDX3 >> 2] = {16'd0, host_tail};
		t = 0;
		while (ev_n < e0 + 2 && t < 200000) begin evt_take(ok1); if (!ok1) @(posedge clk); t = t + 1; end
		check("I5: the first record is the REQUEST", {16'd0, ev_log[e0]}, 32'h0000_2100);
		check("I5: then the STATUS", {16'd0, ev_log[e0 + 1]}, 32'h0000_2000);
		core_drop;
		repeat (40 << POLLC) @(posedge clk);
		e_drain;
	end
endtask
`endif
`endif

`ifdef OCRAM_TB_MNT
// The mount slots: two block-device cores on the window's save-slot nets, the host's mount ring
reg  [15:0] mbuf1 [0:2047];
reg  [15:0] mbuf2 [0:2047];
reg   [1:0] mack_d = 2'd0;
integer     mc_strobes1 = 0, mc_strobes2 = 0, mc_frames1 = 0, mc_frames2 = 0;
// The core's view of each slot's ack and strobe. With MISTER_LW (OCRAM_TB_SMUX) the core sits behind lw_save_mux,
// as a core does; without it, on the feeder's nets directly.
wire  [1:0] cack, cwr;
`ifdef MISTER_LW
`define OCRAM_TB_SMUX
wire [383:0] smb;
assign smb[36] = clk_sys;
assign smb[97] = x_wr;
assign smb[113:98] = x_dat;
assign smb[127:114] = x_adr;
assign smb[131:128] = {xm_ack[1], xm_en[1], xm_ack[0], xm_en[0]};
lw_save_mux #(.SAVE(0)) u_smux0 (.HPS_BUS(smb), .core_rd(mc_rd[0]), .core_wr(mc_wr[0]), .core_lba(mc_lba1),
	.core_din(mc_din1), .core_ack(cack[0]), .core_write(cwr[0]), .core_addr(), .core_data(), .hps_rd(), .hps_wr(),
	.hps_ack(1'b0), .hps_write(1'b0), .hps_addr(14'd0), .hps_data(16'd0));
lw_save_mux #(.SAVE(1)) u_smux1 (.HPS_BUS(smb), .core_rd(mc_rd[1]), .core_wr(mc_wr[1]), .core_lba(mc_lba2),
	.core_din(mc_din2), .core_ack(cack[1]), .core_write(cwr[1]), .core_addr(), .core_data(), .hps_rd(), .hps_wr(),
	.hps_ack(1'b0), .hps_write(1'b0), .hps_addr(14'd0), .hps_data(16'd0));
`else
assign cack = xm_ack;
assign cwr  = {x_wr & xm_ack[1], x_wr & xm_ack[0]};
`endif
always @(posedge clk_sys) begin
	mack_d <= cack;
	if (cack[0] && !mack_d[0]) begin mc_rd[0] <= 1'b0; mc_wr[0] <= 1'b0; end
	if (cack[1] && !mack_d[1]) begin mc_rd[1] <= 1'b0; mc_wr[1] <= 1'b0; end
	if (cwr[0]) begin mbuf1[x_adr[10:0]] <= x_dat; mc_strobes1 = mc_strobes1 + 1; end
	if (cwr[1]) begin mbuf2[x_adr[10:0]] <= x_dat; mc_strobes2 = mc_strobes2 + 1; end
	mc_din1 <= mbuf1[x_adr[10:0]];
	mc_din2 <= mbuf2[x_adr[10:0]];
	if (!cack[0] && mack_d[0]) mc_frames1 = mc_frames1 + 1;
	if (!cack[1] && mack_d[1]) mc_frames2 = mc_frames2 + 1;
end
function integer mwords(input integer cnt);
	mwords = (cnt + 1) << (MBLKSZ + 5);
endfunction
// a blk_cnt other than c's, for a frame a read of c skips by its length: 0, the longest, or 1 when that is 0
function integer mc_alt(input integer c);
	mc_alt = (c != 0) ? 0 : (MCN != 0) ? MCN : 1;
endfunction
function [31:0] mword(input integer k, input [31:0] lba, input integer gen, input integer j);
	mword = v_of({k[1:0], lba[9:0], gen[3:0], j[15:0]});
endfunction
function integer mc_frames(input integer k);
	mc_frames = (k == 1) ? mc_frames1 : mc_frames2;
endfunction
function integer mc_strobes(input integer k);
	mc_strobes = (k == 1) ? mc_strobes1 : mc_strobes2;
endfunction
function [15:0] mb(input integer k, input integer a);
	mb = (k == 1) ? mbuf1[a] : mbuf2[a];
endfunction
function [7:0] mbl(input integer k, input integer a);
	reg [15:0] h;
	begin h = mb(k, a); mbl = h[7:0]; end
endfunction
// word j of slot k's buffer, as the core's strobes lay it: two halfwords wide, four bytes narrow
function [31:0] mc_word(input integer k, input integer j);
	mc_word = x_wide ? {mb(k, 2 * j + 1), mb(k, 2 * j)} :
	                   {mbl(k, 4 * j + 3), mbl(k, 4 * j + 2), mbl(k, 4 * j + 1), mbl(k, 4 * j)};
endfunction
task mc_clear(input integer k);
	integer j;
	begin for (j = 0; j < 2048; j = j + 1) if (k == 1) mbuf1[j] = 16'hDEAD; else mbuf2[j] = 16'hDEAD; end
endtask
task mc_pattern(input integer k);
	integer j;
	reg [15:0] r;
	begin
		for (j = 0; j < 2048; j = j + 1) begin
			r = $random(seed);
			if (!x_wide) r[15:8] = 8'd0;
			if (k == 1) mbuf1[j] = r; else mbuf2[j] = r;
		end
	end
endtask
task mc_ask(input integer k, input integer wr, input [31:0] lba, input integer cnt);
	begin
		@(negedge clk_sys);
		if (k == 1) begin mc_lba1 = lba; mc_cnt1 = cnt; if (wr) mc_wr[0] = 1'b1; else mc_rd[0] = 1'b1; end
		else begin mc_lba2 = lba; mc_cnt2 = cnt; if (wr) mc_wr[1] = 1'b1; else mc_rd[1] = 1'b1; end
	end
endtask
task mc_wait(input integer k, input integer f0, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			if (mc_frames(k) > f0) ok = 1;
			else begin @(posedge clk); t = t + 1; end
		end
	end
endtask
// slot k's block as the core holds it: zeros from word z on
task mc_check(input string what, input integer k, input [31:0] lba, input integer gen, input integer n,
              input integer z);
	integer j, bad;
	reg [31:0] w;
	begin
		bad = 0;
		for (j = 0; j < n; j = j + 1) begin
			w = (j >= z) ? 32'd0 : mword(k, lba, gen, j);
			if (mc_word(k, j) !== w) begin
				if (bad < 4) $display("   %s: word %0d: got %08h exp %08h", what, j, mc_word(k, j), w);
				bad = bad + 1;
			end
		end
		check(what, bad, 0);
	end
endtask

// the host's mount ring: records at the free-running word index mnt_head, one H_IDX[0] store publishes them
integer mnt_head = 0;
task mnt_put(input [31:0] v);
	begin poke(MNT_BASE + ((mnt_head[15:0] & (MNT_WORDS - 1)) << 2), v); mnt_head = mnt_head + 1; end
endtask
task mnt_frame(input integer k, input integer cnt, input [31:0] lba, input integer gen);
	integer j, n;
	begin
		n = mwords(cnt);
		mnt_put({8'h10, cnt[5:0], k[1:0], n[15:0] + 16'd1});
		mnt_put(lba);
		for (j = 0; j < n; j = j + 1) mnt_put(mword(k, lba, gen, j));
	end
endtask
task mnt_publish;
	begin poke(H_IDX0, {16'd0, mnt_head[15:0]}); end
endtask
function [15:0] mnt_tail(input dummy);
	mnt_tail = mem[C_IDX0 >> 2][15:0];
endfunction
task mnt_room(input integer need, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 100) begin
			if (MNT_WORDS - ((mnt_head - mnt_tail(1'b0)) & 16'hFFFF) >= need) ok = 1;
			else begin @(posedge clk); t = t + 1; end
		end
	end
endtask
task mrq_wait(input integer n0, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 20) begin
			rq_drain;
			if (mrq_n > n0) ok = 1;
			else begin repeat (5) @(posedge clk); t = t + 1; end
		end
	end
endtask
task wr_wait(input integer n0, input integer us, output integer ok);
	integer t;
	begin
		ok = 0; t = 0;
		while (!ok && t < us * 20) begin
			rq_drain;
			if (wr_n > n0) ok = 1;
			else begin repeat (5) @(posedge clk); t = t + 1; end
		end
	end
endtask
// a SECTOR session with the mount slots in mask bound beside the disc slot
task mnt_session(input [15:0] nonce, input [1:0] mask);
	reg [31:0] want;
	begin
		mnt_head = 0; mrq_n = 0; wr_n = 0; bind_n = 0; ev_n = 0;
		mc_rd = 2'd0; mc_wr = 2'd0; x_commit = 1'b0;
		sec_session(nonce, 0);
		want = {29'd0, mask & MNT_MASK, 1'b1};
		poke(H_SECTOR, want);
		wait_word(C_BIND, want, 3000, ok);
		check("the asked mount slots are bound", ok, 1);
	end
endtask

// M1. mount reads, k = 1, 2, wide and byte, blk_cnt 0 and the longest (MCN), each behind a stale frame
task mnt_case1;
	integer w, kk, c, n, n0, f0;
	reg [31:0] lba;
	begin
		$display("-- mount M1: a read of one block and of four, each slot, wide and byte: the core holds the block");
		for (w = 1; w >= 0; w = w - 1) begin
			mnt_session(16'h0D01 + w[15:0], 2'b11);
			x_wide = w[0];
			for (kk = 1; kk <= 2; kk = kk + 1) if (MNT_MASK[kk - 1]) for (c = 0; c <= MCN; c = c + MCS) begin
				lba = 100 * kk + 10 * w + c;
				n = mwords(c);
				mc_clear(kk);
				n0 = mrq_n; f0 = mc_frames(kk);
				mc_ask(kk, 0, lba, c);
				mrq_wait(n0, 3000, ok);
				check($sformatf("k %0d blk_cnt %0d wide %0d: a mount REQUEST is posted", kk, c, w), ok, 1);
				check("its arg {blk_cnt, k}", mrq_arg[n0], {c[5:0], kk[1:0]});
				check("its LBA", mrq_lba[n0], lba);
				mnt_room(mwords(mc_alt(c)) + n + 4, 3000, ok);
				mnt_frame(kk, mc_alt(c), lba, 1);   // another blk_cnt: skipped by its length
				mnt_frame(kk, c, lba, 0);
				mnt_publish;
				mc_wait(kk, f0, 20000, ok);
				check("the block plays", ok, 1);
				mc_check("the block, as the core holds it", kk, lba, 0, n, n);
				wait_word(C_IDX0, {16'd0, mnt_head[15:0]}, 1000, ok);
				check("C_IDX[0] moves past both records", ok, 1);
			end
			x_wide = 1'b1;
		end
		$display("-- mount M1: a request longer than MISTER_OCRAM_MOUNT_FRAME is never offered");
		mnt_session(16'h0D03, 2'b11);
		n0 = mrq_n;
		mc_ask(MK, 0, 32'd150, MCN + 1);
		repeat (40 << POLLC) @(posedge clk);
		rq_drain;
		check("no REQUEST for it", mrq_n - n0, 0);
		@(negedge clk_sys); mc_rd = 2'd0;
	end
endtask

// M2. WRITEs: the words, the ack's fall at the publish, the room check and the wrap: MWN of the longest fill the
// EVT ring short of one more
localparam integer MWN = EVT_WORDS / (MFRAME / MBW * MBW + 2);
task mnt_case2;
	integer w, n, n0, f0, b, j;
	begin
		$display("-- mount M2: a WRITE's words are the core's buffer; the ack falls at the publish");
		mnt_session(16'h0D10, 2'b11);
		for (w = 1; w >= 0; w = w - 1) begin
			x_wide = w[0];
			n = mwords(0);
			mc_pattern(MK);
			n0 = wr_n; f0 = mc_frames(MK);
			mc_ask(MK, 1, 32'd200 + w, 0);
			wr_wait(n0, 5000, ok);
			check($sformatf("wide %0d: a WRITE record is published", w), ok, 1);
			check("its arg {blk_cnt, k}", wr_arg, {6'd0, MK[1:0]});
			check("its LBA", wr_lba, 32'd200 + w);
			check("its length", wr_len, n);
			bad = 0;
			for (j = 0; j < n; j = j + 1) if (wr_w[j] !== mc_word(MK, j)) bad = bad + 1;
			check("its words are the buffer's", bad, 0);
			check("the slot's ack was up at the head store", wr_ack_at_pub, 1);
			mc_wait(MK, f0, 2000, ok);
			check("then the ack falls", ok, 1);
		end
		x_wide = 1'b1;

		$display("-- mount M2: %0d %0d-word WRITEs left in the ring: the next waits for room, then wraps it", MWN,
		         mwords(MCN) + 2);
		for (b = 0; b < MWN; b = b + 1) begin
			mc_pattern(MK); f0 = mc_frames(MK);
			mc_ask(MK, 1, 32'd300 + b, MCN);
			mc_wait(MK, f0, 20000, ok);
			check($sformatf("WRITE %0d completes with room", b), ok, 1);
		end
		n0 = wr_published;
		mc_pattern(MK); f0 = mc_frames(MK);
		mc_ask(MK, 1, 32'd300 + MWN, MCN);
		repeat (40 << POLLC) @(posedge clk);
		check("with no room for its words the next is not published", wr_published, n0);
		check("its ack stays up: the core waits for the ring, not the host", xm_ack[MK - 1], 1'b1);
		n0 = wr_n;
		rq_drain;
		check("the earlier ones are taken", wr_n - n0, MWN);
		wr_wait(n0 + MWN, 20000, ok);
		check("after the drain the next is published", ok, 1);
		check("its LBA", wr_lba, 32'd300 + MWN);
		bad = 0;
		for (j = 0; j < mwords(MCN); j = j + 1) if (wr_w[j] !== mc_word(MK, j)) bad = bad + 1;
		check("its words are the buffer's", bad, 0);
		check("the EVT ring wrapped under them", pub_words > EVT_WORDS, 1);
		mc_wait(MK, f0, 2000, ok);
		check("its ack falls at the publish", ok, 1);
	end
endtask

// M3. the session ends after word p, both directions
task mnt_case3;
	integer pi, p, n, n0, f0, s0, z, w0, pub0;
	begin
		$display("-- mount M3: the session ends inside a read and inside a WRITE: the ack falls, a cut WRITE publishes nothing");
		n = mwords(0);
		for (pi = 0; pi < 4; pi = pi + 1) begin
			p = (pi == 0) ? 0 : (pi == 1) ? 1 : (pi == 2) ? n / 2 : n - 1;
			mnt_session(16'h0D20 + pi[15:0], 2'b11);
			mc_clear(MK); n0 = mrq_n; f0 = mc_frames(MK);
			mc_ask(MK, 0, 32'd400 + pi, 0);
			mrq_wait(n0, 3000, ok);
			s0 = mc_strobes(MK);
			mnt_frame(MK, 0, 32'd400 + pi, 0); mnt_publish;
			i = 0; while (mc_strobes(MK) < s0 + 2 * p + 1 && i < 400000) begin @(posedge clk); i = i + 1; end
			gpo_store(GPO_IO);
			mc_wait(MK, f0, 5000, ok);
			check($sformatf("a read cut after word %0d: the ack falls", p), ok, 1);
			z = 0; while (z < n && mc_word(MK, z) === mword(MK, 32'd400 + pi, 0, z)) z = z + 1;
			check("the words before the cut are the block's", z >= p, 1);
			mc_check("then zeros to the end", MK, 32'd400 + pi, 0, n, z);
			wait_stopped(1000, ok);
			if (p < n - 1) begin
				start_session(0, 0, 0, 16'h0D30 + pi[15:0], ok);
				peek(C_STATE, v); check("the next hello's C_STATE bit 16 (a mount record abandoned)", v[16], 1);
			end

			p = (pi == 0) ? 0 : (pi == 1) ? 1 : (pi == 2) ? n / 2 : n;
			mnt_session(16'h0D28 + pi[15:0], 2'b11);
			mc_pattern(MK); f0 = mc_frames(MK); w0 = wtakes; pub0 = wr_published;
			if (p == n) begin stall_wd = mc_word(MK, n - 1); stall_n = 3000; stall_w_en = 1; end
			mc_ask(MK, 1, 32'd410 + pi, 0);
			i = 0;
			while (!(p == n ? stall_on : p == 0 ? xm_ack[MK - 1] : (wtakes >= w0 + p)) && i < 400000) begin
				@(posedge clk); i = i + 1;
			end
			gpo_store(GPO_IO);
			mc_wait(MK, f0, 5000, ok);
			check($sformatf("a WRITE cut after word %0d: the ack falls", p), ok, 1);
			repeat (200) @(posedge clk);
			check("the cut WRITE publishes nothing", wr_published, pub0);
			check("C_IDX[3] holds the last whole record's head", mem[C_IDX3 >> 2][15:0], pub_head[15:0]);
			wait_stopped(1000, ok);
			stall_w_en = 0;
		end
	end
endtask

// M4. a disc read and both mount slots contending; the commit mark per slot
task mnt_case4;
	integer n0, m0, w0, f0, g0, h0, j;
	begin
		$display("-- mount M4: with the commit mark at 1 no mount mux moves; then a disc read and both mount slots together");
		mnt_session(16'h0D40, 2'b00);
		x_commit = 1'b1;
		poke(H_SECTOR, {29'd0, MNT_MASK, 1'b1});
		repeat (20 << POLLC) @(posedge clk);
		check("no mount mux moves while the mark reads 1", xm_en, 2'b00);
		check("C_BIND shows no mount bit", mem[C_BIND >> 2][2:1], 2'b00);
		check("the disc slot's mux, already here, stays", x_en, 1);
		x_commit = 1'b0;
		wait_word(C_BIND, {29'd0, MNT_MASK, 1'b1}, 3000, ok);
		check("with the mark at 0 the mount bits rise", ok, 1);
		n0 = rq_n; m0 = mrq_n; w0 = wr_n;
		f0 = c_frames; g0 = mc_frames(MK); h0 = MK2 ? mc_frames(MK2) : 0;
		mc_clear(MK);
		if (MK2) mc_pattern(MK2);
		core_ask(32'd500);
		mc_ask(MK, 0, 32'd501, 0);
		if (MK2) mc_ask(MK2, 1, 32'd502, 0);
		rq_wait(n0, 3000, ok);
		check("the disc's REQUEST", ok && rq_lba_log[n0] == 32'd500, 1);
		mrq_wait(m0, 3000, ok);
		check("the mount slot's REQUEST", ok && mrq_lba[m0] == 32'd501, 1);
		sec_frame(32'd500, 0); sec_publish;
		mnt_frame(MK, 0, 32'd501, 0); mnt_publish;
		core_wait(f0, 5000, ok);
		check("the disc frame plays", ok, 1);
		core_check("its payload", 32'd500, 0, SFRAME);
		mc_wait(MK, g0, 5000, ok);
		check("the mount slot's block plays", ok, 1);
		mc_check("its payload", MK, 32'd501, 0, mwords(0), mwords(0));
		if (MK2) begin
			wr_wait(w0, 5000, ok);
			check("the other mount slot's WRITE is published", ok && wr_lba == 32'd502 && wr_arg == {6'd0, MK2[1:0]}, 1);
			bad = 0;
			for (j = 0; j < mwords(0); j = j + 1) if (wr_w[j] !== mc_word(MK2, j)) bad = bad + 1;
			check("its words are its buffer's", bad, 0);
			mc_wait(MK2, h0, 2000, ok);
			check("its ack falls", ok, 1);
		end
	end
endtask

// M6. E48: the core resets mid-block and asks again (a read of LBA 0, then a WRITE) while the old block's ack is
// still up. Behind lw_save_mux it sees neither that ack nor its strobes; the new request crosses after the ack
// falls and is served by its own LBA. Without the mux (no MISTER_LW) the case is skipped.
task mnt_case6;
	integer n, n0, f0, f1, s0, wr0, k, ph;
	reg [31:0] lba;
	begin
`ifdef OCRAM_TB_SMUX
		k = MK; n = mwords(0);
		for (ph = 0; ph < 2; ph = ph + 1) begin
			$display("-- mount M6: a request raised again under a stale ack (%s) waits for the ack's fall",
			         ph ? "a WRITE" : "a read of LBA 0");
			mnt_session(16'h0D60 + ph[15:0], 2'b11);
			mc_clear(k);
			lba = 32'd90 + ph;
			n0 = mrq_n; f0 = mc_frames(k);
			mc_ask(k, 0, lba, 0);
			mrq_wait(n0, 3000, ok);
			check("the old block's REQUEST is posted", ok && mrq_lba[n0] == lba, 1);
			mnt_room(n + 4, 3000, ok);
			mnt_frame(k, 0, lba, 2);
			mnt_publish;
			ok = 0;
			while (!ok) begin @(posedge clk_sys); if (xm_ack[k - 1]) ok = 1; end
			// the core's reset: its request falls for one clk_sys edge, then the restart raises another
			@(negedge clk_sys); mc_rd[k - 1] = 1'b0;
			@(negedge clk_sys);
			if (k == 1) mc_lba1 = ph ? 32'd7 : 32'd0; else mc_lba2 = ph ? 32'd7 : 32'd0;
			if (ph) begin mc_pattern(k); mc_wr[k - 1] = 1'b1; end else mc_rd[k - 1] = 1'b1;
			s0 = mc_strobes(k); wr0 = wr_n; n0 = mrq_n; ok = 1;
			while (xm_ack[k - 1]) begin @(posedge clk_sys); if (cack[k - 1]) ok = 0; end
			check("the core sees no ack while the old block plays", ok, 1);
			check("and no strobe", mc_strobes(k) - s0, 0);
			f1 = mc_frames(k);
			check("the old block is the one frame the core took before its reset", f1 - f0, 1);
			if (!ph) begin
				mrq_wait(n0, 3000, ok);
				check("after the fall the new read crosses: a REQUEST for LBA 0", ok && mrq_lba[n0] == 32'd0, 1);
				mnt_room(n + 4, 3000, ok);
				mnt_frame(k, 0, 32'd0, 3);
				mnt_publish;
				mc_wait(k, f1, 20000, ok);
				check("block 0 plays", ok, 1);
				mc_check("the core holds block 0, not the old block", k, 32'd0, 3, n, n);
			end else begin
				wr_wait(wr0, 5000, ok);
				check("after the fall the WRITE crosses, LBA 7", ok && wr_lba == 32'd7, 1);
				bad = 0;
				for (n0 = 0; n0 < n; n0 = n0 + 1) if (wr_w[n0] !== mc_word(k, n0)) bad = bad + 1;
				check("its words are the buffer's", bad, 0);
				mc_wait(k, f1, 2000, ok);
				check("then its ack falls", ok, 1);
			end
			check("two frames in all", mc_frames(k) - f0, 2);
		end
`endif
	end
endtask

// M5. requests standing while their bits are 0 are posted as each bind's first REQUEST, after a BIND showing it
task mnt_case5;
	integer e0, q, k, bad5, nk;
	reg [7:0] lastb;
	begin
		$display("-- mount M5: requests raised while H_SECTOR is 0 are each bind's first REQUEST, after its BIND");
		reset_floor;
		sec_head = 0; rq_n = 0; mnt_head = 0; mrq_n = 0; wr_n = 0; bind_n = 0; ev_n = 0;
		x_req = 1'b0; x_reset = 1'b0; mc_rd = 2'd0; mc_wr = 2'd0;
		start_session(0, 0, 0, 16'h0D50, ok);
		core_ask(32'd800);
		mc_ask(MK, 0, 32'd801, 0);
		if (MK2) mc_ask(MK2, 0, 32'd802, 0);
		repeat (40 << POLLC) @(posedge clk);
		rq_drain;
		check("no REQUEST while every bit is 0", rq_n + mrq_n, 0);
		e0 = ev_n;
		poke(H_SECTOR, {29'd0, MNT_MASK, 1'b1});
		nk = MK2 ? 2 : 1;
		rq_wait(0, 3000, ok);
		check("the disc slot's REQUEST, for its standing request", ok && rq_lba_log[0] == 32'd800, 1);
		mrq_wait(nk - 1, 3000, ok);
		check("each mount slot's REQUEST", ok, 1);
		for (q = 0; q < mrq_n && q < 2; q = q + 1)
			check($sformatf("mount REQUEST %0d: the slot's standing LBA", q), mrq_lba[q],
			      (mrq_arg[q][1:0] == 2'd1) ? 32'd801 : 32'd802);
		// each REQUEST is read under the last BIND before it, which shows its slot's bit
		bad5 = 0; lastb = 8'd0;
		for (q = e0; q < ev_n && q < 1024; q = q + 1) begin
			if (ev_log[q][15:8] == 8'h27) lastb = ev_log[q][7:0];
			else if (ev_log[q][15:8] == 8'h21) begin
				k = ev_log[q][1:0];
				if (!lastb[k]) bad5 = bad5 + 1;
			end
		end
		check("every REQUEST follows a BIND that shows its bit", bad5, 0);
		core_drop;
	end
endtask

// M8. a mount request that moves while it is held: LBA and length, direction, and a WRITE's LBA while its head crosses
task mnt_case8;
	integer n0, m0, f0, ph, j;
	begin
		$display("-- mount M8: a held read's LBA and block count change, a wrong frame queued: one REQUEST for the new one");
		mnt_session(16'h0D80, 2'b11);
		mc_clear(MK); n0 = mrq_n; f0 = mc_frames(MK);
		mc_ask(MK, 0, 32'd600, 0);
		mrq_wait(n0, 3000, ok);
		check("the first REQUEST", ok && mrq_lba[n0] == 32'd600, 1);
		@(negedge clk_sys);
		if (MK == 1) begin mc_lba1 = 32'd601; mc_cnt1 = MCN; end else begin mc_lba2 = 32'd601; mc_cnt2 = MCN; end
		mnt_frame(MK, 0, 32'd600, 0); mnt_publish;
		mrq_wait(n0 + 1, 5000, ok);
		check("the changed read is asked for", ok && mrq_lba[n0 + 1] == 32'd601, 1);
		check("with its block count", mrq_arg[n0 + 1], {MCN[5:0], MK[1:0]});
		repeat (20 << POLLC) @(posedge clk);
		rq_drain;
		check("two REQUESTs in all", mrq_n - n0, 2);
		mnt_room(mwords(MCN) + 2, 3000, ok);
		mnt_frame(MK, MCN, 32'd601, 0); mnt_publish;
		mc_wait(MK, f0, 20000, ok);
		check("its block plays", ok, 1);
		mc_check("the block, as the core holds it", MK, 32'd601, 0, mwords(MCN), mwords(MCN));

		$display("-- mount M8: a held read becomes a WRITE with no gap: the WRITE is served");
		mc_pattern(MK); n0 = wr_n; m0 = mrq_n; f0 = mc_frames(MK);
		mc_ask(MK, 0, 32'd610, 0);
		mrq_wait(m0, 3000, ok);
		check("the read's REQUEST", ok, 1);
		@(negedge clk_sys); mc_rd[MK - 1] = 1'b0; mc_wr[MK - 1] = 1'b1;
		wr_wait(n0, 5000, ok);
		check("the WRITE is published", ok && wr_lba == 32'd610, 1);
		mc_wait(MK, f0, 2000, ok);
		check("its ack falls", ok, 1);

		$display("-- mount M8: a WRITE's LBA changes while its head crosses: the refused WRITE is tried again, published once");
		for (ph = 0; ph < 3; ph = ph + 1) begin
			mc_pattern(MK); n0 = wr_n; f0 = mc_frames(MK);
			mc_ask(MK, 1, 32'd620 + ph, 0);
			i = 0; @(negedge clk);
			while (!u_osd.rd.mw_take && i < 200000) begin @(negedge clk); i = i + 1; end
			repeat (ph + 1) @(negedge clk_sys);
			check($sformatf("phase %0d: the WRITE is not accepted yet", ph), xm_ack[MK - 1], 1'b0);
			if (MK == 1) mc_lba1 = 32'd640 + ph; else mc_lba2 = 32'd640 + ph;
			wr_wait(n0, 5000, ok);
			check($sformatf("phase %0d: a WRITE is published", ph), ok, 1);
			check($sformatf("phase %0d: for the changed LBA", ph), wr_lba, 32'd640 + ph);
			bad = 0;
			for (j = 0; j < mwords(0); j = j + 1) if (wr_w[j] !== mc_word(MK, j)) bad = bad + 1;
			check($sformatf("phase %0d: its words are the buffer's", ph), bad, 0);
			mc_wait(MK, f0, 2000, ok);
			check($sformatf("phase %0d: its ack falls", ph), ok, 1);
			repeat (20 << POLLC) @(posedge clk);
			rq_drain;
			check($sformatf("phase %0d: one WRITE in all", ph), wr_n - n0, 1);
		end
	end
endtask

// M9. a mount WRITE whose LBA or block count moves for 1 to 3 clk_sys cycles and comes back, at every phase of its
// head's crossing: what is published is the request accepted, never a record that landed meanwhile.
reg  [31:0] lba_e1 = 32'd0, lba_e2 = 32'd0;      // each slot's LBA at the last edge, and at the edge its ack rose
reg  [31:0] lba_a1 = 32'd0, lba_a2 = 32'd0;
reg   [1:0] xm_ack_d = 2'd0;
integer     mw_stale = 0;                        // WRITEs begun with another LBA in the slot's record
always @(posedge clk_sys) begin
	lba_e1 <= mc_lba1; lba_e2 <= mc_lba2; xm_ack_d <= xm_ack;
	if (xm_ack[0] && !xm_ack_d[0]) lba_a1 <= lba_e1;
	if (xm_ack[1] && !xm_ack_d[1]) lba_a2 <= lba_e2;
end
always @(posedge clk) if (m_start && m_write &&
	((MK == 1) ? u_osd.rd.mr1[31:0] !== lba_a1 : u_osd.rd.mr2[31:0] !== lba_a2)) mw_stale = mw_stale + 1;
task mnt_move(input integer cnt, input integer ph, input integer w);
	integer n0, f0, j;
	reg [31:0] a;
	begin
		a = 32'd700 + 32 * w + ph;
		mc_pattern(MK); n0 = wr_n; f0 = mc_frames(MK);
		mc_ask(MK, 1, a, 0);
		i = 0; @(negedge clk);
		while (!u_osd.rd.mw_take && i < 200000) begin @(negedge clk); i = i + 1; end
		repeat (ph + 1) @(negedge clk_sys);
		if (cnt) begin if (MK == 1) mc_cnt1 = 6'd1; else mc_cnt2 = 6'd1; end
		else     begin if (MK == 1) mc_lba1 = a + 32'd256; else mc_lba2 = a + 32'd256; end
		repeat (w) @(negedge clk_sys);
		if (MK == 1) begin mc_lba1 = a; mc_cnt1 = 6'd0; end else begin mc_lba2 = a; mc_cnt2 = 6'd0; end
		wr_wait(n0, 5000, ok);
		check($sformatf("moved %0d cycles at phase %0d: a WRITE is published", w, ph), ok, 1);
		check($sformatf("moved %0d cycles at phase %0d: for the LBA at the ack's rise", w, ph), wr_lba,
		      (MK == 1) ? lba_a1 : lba_a2);
		check($sformatf("moved %0d cycles at phase %0d: one block long", w, ph), wr_len, mwords(0));
		check($sformatf("moved %0d cycles at phase %0d: its arg", w, ph), wr_arg, {6'd0, MK[1:0]});
		bad = 0;
		for (j = 0; j < mwords(0); j = j + 1) if (wr_w[j] !== mc_word(MK, j)) bad = bad + 1;
		check($sformatf("moved %0d cycles at phase %0d: its words are the buffer's", w, ph), bad, 0);
		mc_wait(MK, f0, 2000, ok);
		check($sformatf("moved %0d cycles at phase %0d: its ack falls", w, ph), ok, 1);
		repeat (2000) @(posedge clk);
		rq_drain;
		check($sformatf("moved %0d cycles at phase %0d: one WRITE in all", w, ph), wr_n - n0, 1);
	end
endtask
task mnt_case9;
	integer ph, w;
	begin
		$display("-- mount M9: a WRITE's LBA or block count moves and comes back while its head crosses: the accepted one is published");
		mnt_session(16'h0D90, 2'b11);
		mw_stale = 0;
		for (w = 1; w <= 3; w = w + 1) for (ph = 0; ph < 9; ph = ph + 1) mnt_move(0, ph, w);
		check("the sweep had a WRITE accepted with another LBA in the record", mw_stale > 0, 1);
		if (MCN != 0) for (w = 1; w <= 3; w = w + 1) for (ph = 0; ph < 9; ph = ph + 1) mnt_move(1, ph, w);
	end
endtask

// M10. the same for one cycle while the other mount slot's record has the channel: the refused WRITE is tried again
task mnt_case10;
	integer ph, n0, m0, f0, g0;
	begin
		$display("-- mount M10: a WRITE's LBA gone for one cycle, the other slot's record in the channel: the WRITE is published");
		mnt_session(16'h0DA0, 2'b11);
		for (ph = 0; ph < 9; ph = ph + 1) begin
			mc_pattern(MK); n0 = wr_n; m0 = mrq_n; f0 = mc_frames(MK); g0 = mc_frames(MK2);
			mc_ask(MK, 1, 32'd800 + ph, 0);
			i = 0; @(negedge clk);
			while (!u_osd.rd.mw_take && i < 200000) begin @(negedge clk); i = i + 1; end
			repeat (ph) @(negedge clk_sys);
			mc_ask(MK2, 0, 32'd820 + ph, 0);
			@(negedge clk_sys);
			if (MK == 1) mc_lba1 = 32'd840; else mc_lba2 = 32'd840;
			@(negedge clk_sys);
			if (MK == 1) mc_lba1 = 32'd800 + ph; else mc_lba2 = 32'd800 + ph;
			wr_wait(n0, 5000, ok);
			check($sformatf("one-cycle move, phase %0d: the WRITE is published", ph), ok && wr_lba == 32'd800 + ph, 1);
			mc_wait(MK, f0, 2000, ok);
			check($sformatf("one-cycle move, phase %0d: its ack falls", ph), ok, 1);
			mrq_wait(m0, 3000, ok);
			check($sformatf("one-cycle move, phase %0d: the other slot's REQUEST", ph), ok, 1);
			mnt_room(mwords(0) + 2, 3000, ok);
			mnt_frame(MK2, 0, 32'd820 + ph, 0); mnt_publish;
			mc_wait(MK2, g0, 5000, ok);
			check($sformatf("one-cycle move, phase %0d: the other slot's block plays", ph), ok, 1);
			repeat (2000) @(posedge clk);
			rq_drain;
			check($sformatf("one-cycle move, phase %0d: one WRITE in all", ph), wr_n - n0, 1);
		end
	end
endtask

// M7 (3.1.4). A second ocram_mnt_wr, driven by the bench alone: the full bench cannot put the two lw_xfer arrivals in
// one cycle. A request landing (land) in the cycle of its slot's WRITE done (the refusal answer, the end token's
// answer) wins: the slot's WRITE is not over (w_done 0), so the WRITE of the record that landed is not masked.
reg        mt_hello = 1'b0, mt_live = 1'b0, mt_go = 1'b0, mt_dv = 1'b0, mt_stop = 1'b0;
reg  [1:0] mt_slot = 2'd1, mt_dc = 2'd0, mt_land = 2'd0;
wire [1:0] mt_done;
ocram_mnt_wr mw_t
(
	.clk(clk), .s_hello(mt_hello), .s_live(mt_live), .go(mt_go), .slot(mt_slot), .lba(32'h0000_0D70), .mn(11'd128),
	.k(14'd0), .fwd_busy(1'b0), .done_v(mt_dv), .done_c(mt_dc), .evt_stop(mt_stop), .m_start(1'b0), .m_wtake(1'b0),
	.m_pub(1'b0), .land(mt_land),
	.x_go(), .x_d(), .x_out(), .k_zero(), .k_step(), .fin(), .job(), .post(), .have(), .w_done(mt_done)
);
task mnt_case7;
	begin
		$display("-- mount M7: a record landing in the cycle of its slot's WRITE done wins: that WRITE is not masked");
		@(negedge clk); mt_hello = 1'b1; mt_live = 1'b1;
		@(negedge clk); mt_hello = 1'b0;
		// the refusal answer: slot 1's head refused (no request) in the cycle slot 1's next record lands
		mt_slot = 2'd1; mt_go = 1'b1;
		@(negedge clk); mt_go = 1'b0;                              // M_HGO; the cell is free
		@(negedge clk);
		check("M7: slot 1's head is out (M_ANS)", mw_t.ms, 2);
		mt_dv = 1'b1; mt_dc = 2'd3; mt_land = 2'b01;
		@(negedge clk); mt_dv = 1'b0; mt_land = 2'b00;
		check("M7: the refusal answer ends the WRITE", mw_t.ms, 0);
		check("M7: slot 1's record landed with the refusal: its WRITE is not over", mt_done, 2'b00);
		// the same answer with no record landing: over until one lands
		mt_go = 1'b1;
		@(negedge clk); mt_go = 1'b0;
		@(negedge clk);
		mt_dv = 1'b1; mt_dc = 2'd3;
		@(negedge clk); mt_dv = 1'b0;
		check("M7: a refusal with no record landing: slot 1's WRITE is over", mt_done, 2'b01);
		mt_land = 2'b01;
		@(negedge clk); mt_land = 2'b00;
		check("M7: then a record landing clears it", mt_done, 2'b00);
		// the end token's answer: slot 2's head accepted, the EVT ring's stop at the first word's answer, then the end
		// token's answer in the cycle slot 2's next record lands
		mt_slot = 2'd2; mt_go = 1'b1;
		@(negedge clk); mt_go = 1'b0;
		@(negedge clk);
		mt_dv = 1'b1; mt_dc = 2'd1;                                // A_ACCEPT: M_TOK
		@(negedge clk); mt_dv = 1'b0;
		@(negedge clk);                                            // the token launched: M_WD
		check("M7: slot 2's first token is out (M_WD)", mw_t.ms, 4);
		mt_dv = 1'b1; mt_dc = 2'd0; mt_stop = 1'b1;               // its answer with the stop: the end token next
		@(negedge clk); mt_dv = 1'b0; mt_stop = 1'b0;
		@(negedge clk);
		check("M7: slot 2's end token is out", {mw_t.ms, mw_t.m_end}, {3'd4, 1'b1});
		mt_dv = 1'b1; mt_land = 2'b10;
		@(negedge clk); mt_dv = 1'b0; mt_land = 2'b00;
		check("M7: the end token's answer ends the WRITE", mw_t.ms, 0);
		check("M7: slot 2's record landed with the end token's answer: its WRITE is not over", mt_done, 2'b00);
		mt_live = 1'b0;
	end
endtask
`endif

// 26. an HPS reset in the middle of a row
task case26;
	begin
		$display("-- an HPS reset in the middle of a row: no store after it, the next hello works, no old byte after it");
		reset_floor;
		osd_clear;
		start_session(0, 0, 0, 16'h0C01, ok);
		osd_bind_now(16'h0C01, ok);
		make_row(0); make_row(1);
		spi_row(0);  spi_row(1);
		osd_head = 0;
		osd_publish_row(0);
		osd_publish;
		ok = 0; i = 0;
		while (!ok && i < 20000) begin
			@(posedge clk_sys); #1; i = i + 1;
			if (ocram_we === 1'b1) ok = 1;
		end
		check("the row is being drawn when the HPS reset rises", ok, 1);
		term0 = m_term;
		hps_rst_n = 0;
		wait (dut.hrst_q === 1'b1);
		repeat (8) @(posedge clk);
		txn0 = txn_starts;
		repeat (60) @(posedge clk);
		check("nothing starts while the HPS reset is seen", txn_starts - txn0, 0);
		hps_rst_n = 1;
		repeat (16) @(posedge clk);
		check("no terminal store after the reset", m_term - term0, 0);
		repeat (500) @(posedge clk_sys);
		peek(C_IDX2, v); check("the row's tail is not stored", v, 32'd0);
		// the next run's hello works, and nothing of the old row lands after its echo
		zero_page;
		osd_head = 0;
		poke(H_IDX2, 32'd0);
		run_edge(0, 0); wait_armed(1000, ok);
		poke(H_BIND, 32'h0000_0800);
		poke(H_HELLO, {16'h4F43, 16'h0C02});
		wait_echo(16'h0C02, 1000, ok);
		check("the next run's hello works", ok, 1);
		peek(C_STATE, v); check("the next hello's C_STATE bit 18", v[18], 1);
		bad = 0;
		repeat (500) begin @(posedge clk_sys); #1; if (ocram_we === 1'b1) bad = bad + 1; end
		check("no byte from the old row lands after the next echo", bad, 0);
	end
endtask

///////////////////////////////  the run  ///////////////////////////////////

// OCRAM_TB_RATE: a rate run, not a check. The bridge model answers at a fixed 10 cycles, which reproduces the rig's
// torture-sink and OSD rates; each consumer's words/s is timed from the head store to C_IDX = head, ring pre-filled.
`ifdef OCRAM_TB_RATE
real rt0, rt1, rto0, rto1, rts0, rts1;
task rate_ts;
	integer k, ok;
	begin
`ifdef MISTER_OCRAM_DIAG
		reset_floor; fast_lat = 1'b0;
		start_session(0, 0, 0, 16'h0E01, ok);
		ts_reset;
		rt0 = $realtime;
		for (k = 0; k < 16; k = k + 1) begin ts_wait_room(1001); ts_record(1000, -1, 32'd0, 0); end
		wait_ts_drain(20000, ok);
		rt1 = $realtime;
		$display("RATE tsink: %0d words in %0.1f us: %0.2f M words/s (ok %0d)", 16000, (rt1 - rt0) / 1000.0,
		         16000.0 * 1000.0 / (rt1 - rt0), ok);
`endif
	end
endtask
task rate_osd_fill;
	integer r;
	begin osd_head = 0; for (r = 0; r < 16; r = r + 1) begin make_row(r); osd_publish_row(r); end end
endtask
task rate_osd;
	integer ok;
	begin
		reset_floor; fast_lat = 1'b0;
		start_session(0, 0, 0, 16'h0E02, ok);
		osd_bind_now(16'h0E02, ok);
		rate_osd_fill;
		rto0 = $realtime; osd_publish;
		osd_wait_tail(16 * 65, 20000, ok);
		rto1 = $realtime;
		$display("RATE osd alone: 16 rows (1,024 payload words) in %0.1f us: %0.2f us a row, %0.0f ns a word, %0.2f M words/s (ok %0d)",
		         (rto1 - rto0) / 1000.0, (rto1 - rto0) / 16000.0, (rto1 - rto0) / 1024.0, 1024.0 * 1000.0 / (rto1 - rto0), ok);
	end
endtask
`ifdef MISTER_OCRAM_SECTOR_SLOT
localparam integer RNF = 8192 / (SFRAME + 2);
task rate_sec_core;
	integer k, f0, ok;
	begin
		for (k = 0; k < RNF; k = k + 1) begin f0 = c_frames; core_ask(32'd3000 + k); core_wait(f0, 20000, ok); end
		rts1 = $realtime;
	end
endtask
task rate_sec(input integer both);
	integer k, ok;
	begin
		sec_session(both ? 16'h0E04 : 16'h0E03, both);
		for (k = 0; k < RNF; k = k + 1) sec_frame(32'd3000 + k, 0);
		sec_publish;
		if (both) rate_osd_fill;
		rts0 = $realtime; rto0 = rts0;
		fork
			rate_sec_core;
			if (both) begin osd_publish; osd_wait_tail(16 * 65, 20000, ok); rto1 = $realtime; end
		join
		$display("RATE sector %0s: %0d frames (%0d payload words) in %0.1f us: %0.0f ns a word, %0.2f M words/s",
		         both ? "beside osd" : "alone", RNF, RNF * SFRAME, (rts1 - rts0) / 1000.0, (rts1 - rts0) / (RNF * SFRAME),
		         RNF * SFRAME * 1000.0 / (rts1 - rts0));
		if (both) begin
			$display("RATE osd beside sector: 1,024 payload words in %0.1f us: %0.2f us a row, %0.2f M words/s",
			         (rto1 - rto0) / 1000.0, (rto1 - rto0) / 16000.0, 1024.0 * 1000.0 / (rto1 - rto0));
			$display("RATE aggregate while both ran: %0.2f M words/s over the osd's %0.1f us",
			         (1024.0 + SFRAME * (rto1 - rto0) * 1.0 * RNF / (rts1 - rts0)) * 1000.0 / (rto1 - rto0), (rto1 - rto0) / 1000.0);
		end
	end
endtask
`endif
task rate_run;
	begin
		$display("RATE clk_sys half period %0.3f ns", SYS_HP);
		rate_ts;
`ifdef MISTER_OCRAM_OSD
		rate_osd;
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
		rate_sec(0);
		rate_sec(1);
`endif
		$finish;
	end
endtask
`endif

`ifndef MISTER_OCRAM_FIO
assign l_busy_m = 1'b0;
assign l_wait_m = 1'b0;
assign l_dout_m = 16'd0;
`else
////////////////////////  the download tier's cases  ////////////////////////

// The link front as sys_top wires it: lw_link between the HPS's link (the bench's lk_* nets, the HPS's handshake on
// io_clk/io_ack) and the download player, a real hps_io (WIDE) behind it, and a core that logs every write and
// raises ioctl_wait the cycle after a write the table picks. l_busy is the link's selects or the ID view (GPO 31
// through two clk_sys stages, as sys_top's gp_outr).
reg         lk_fpga = 0, lk_uio = 0, lk_clk = 0;
reg  [15:0] lk_din = 16'd0;
reg   [1:0] v31 = 2'b00;
always @(posedge clk_sys) v31 <= {v31[0], gpo[31]};
reg         f_wait = 1'b0;
assign l_busy_m = lk_fpga | lk_uio | ~v31[1];
assign l_wait_m = f_wait;
wire  [3:0] m_sel;
wire        m_strobe, m_ack;
wire [15:0] m_din;
lw_link fio_link
(
	.clk_sys(clk_sys), .l_sel({2'b00, lk_fpga, lk_uio}), .l_clk(lk_clk), .l_din(lk_din), .l_wait(f_wait),
	.p_own(p_own), .p_hold(p_hold), .p_sel(p_sel), .p_strobe(p_strobe), .p_din(p_din),
	.io_sel(m_sel), .io_strobe(m_strobe), .io_din(m_din), .io_ack(m_ack)
);
wire [45:0] fbus;
assign fbus[45:38] = 8'd0;
assign fbus[35:33] = {m_sel[1], m_sel[0], m_strobe};
assign fbus[31:16] = m_din;
assign l_dout_m = fbus[15:0];             // io_dout, as sys_top's io_dout | io_dout_sys with no sys_top reply
wire        io_dl, io_wr;
wire [15:0] io_ix, io_do;
wire [26:0] io_ad;
`ifdef MISTER_OCRAM_UIO
reg   [3:0] tw_l = 4'd0;                 // the twin link's selects {vga, hdmi, fpga, uio}
reg         tw_clk = 1'b0;
reg  [15:0] tw_d = 16'd0;
wire  [3:0] tw_sel;
wire        tw_stb, tw_ack;
wire [15:0] tw_din;
`endif
`ifdef MISTER_OCRAM_LANE
// arm A: the replies the capture frames read, the same on the twin
reg [127:0] a_st = 128'd0;
reg         a_ss = 1'b0;
reg  [15:0] a_r2 = 16'd0;
// EXT_BUS[32] low on both, so each hps_io's reply word (HPS_BUS[15:0]) is its own io_dout, not z merged with it
wire [35:0] a_ext_m, a_ext_t;
`ifdef MISTER_OCRAM_EVT
// arm LE: a core's ext block on both: opcode 0x62 is answered on every word, three clk_sys after its strobe
wire        x62_en_m, x62_en_t;
wire [15:0] x62_q_m, x62_q_t;
ocram_tb_x62 x62_m(.clk(clk_sys), .uio(m_sel[0]), .strobe(m_strobe), .din(m_din), .en(x62_en_m), .q(x62_q_m));
ocram_tb_x62 x62_t(.clk(clk_sys), .uio(tw_sel[0]), .strobe(tw_stb), .din(tw_din), .en(x62_en_t), .q(x62_q_t));
assign a_ext_m[32] = x62_en_m;
assign a_ext_t[32] = x62_en_t;
assign a_ext_m[15:0] = x62_en_m ? x62_q_m : 16'hzzzz;
assign a_ext_t[15:0] = x62_en_t ? x62_q_t : 16'hzzzz;
`else
assign a_ext_m[32] = 1'b0;
assign a_ext_t[32] = 1'b0;
`endif
`define A_IO_PORTS , .status_in(a_st), .status_set(a_ss), .joystick_2_rumble(a_r2)
`else
`define A_IO_PORTS
`endif
// the block tiers' BLKSZ; with MISTER_DISABLE_SPI_BLK also slots up to the highest tier slot (the rest named unused)
function integer top_slot(input dummy);
	begin
		top_slot = SEC_B ? SSLOT : 0;
		if (MNT0_B && MSLOT0 > top_slot) top_slot = MSLOT0;
		if (MNT1_B && MSLOT1 > top_slot) top_slot = MSLOT1;
	end
endfunction
localparam integer FVD = RMB_B ? top_slot(1'b0) + 1 : 1;
localparam integer MBLKSZ_N = MBLKSZ;             // unsized, as a core passes BLKSZ
hps_io #(.CONF_STR("FIO;;"), .WIDE(1), .VDNUM(FVD), .BLKSZ(MBLKSZ_N)) fio_io
(
	.clk_sys(clk_sys), .HPS_BUS(fbus), .ioctl_wait(f_wait), .ioctl_din(16'd0),
	.sd_rd(1'b0), .sd_wr(1'b0) `A_IO_PORTS
`ifdef MISTER_OCRAM_LANE
	, .EXT_BUS(a_ext_m)
`endif
	,
	.ioctl_download(io_dl), .ioctl_index(io_ix), .ioctl_wr(io_wr), .ioctl_addr(io_ad), .ioctl_dout(io_do)
);

// the core: every write logged; the wait for write n is f_hold[n & 4095] cycles (0: none) from the next cycle;
// f_rst holds the wait up as a core in reset does
integer f_hold [0:4095];
integer fw_n = 0, fw_h = 0, fw_bad = 0;
reg  [15:0] fw_d [0:32767];
reg  [26:0] fw_a [0:32767];
reg         f_rst = 1'b0;
always @(posedge clk_sys) begin
	if (fw_h > 0) fw_h = fw_h - 1;
	if (io_wr) begin
		if (fw_h > 0) fw_bad = fw_bad + 1;     // a write the core could not take
		if (fw_n < 32768) begin fw_d[fw_n] = io_do; fw_a[fw_n] = io_ad; end
		fw_h = f_hold[fw_n & 4095];
		fw_n = fw_n + 1;
	end
	f_wait <= f_rst || fw_h > 0;
end
task fio_holds(input integer kind);
	// 0: none; 2: every second write (a 32-bit word complete), 8-40 cycles
	integer j;
	begin
		for (j = 0; j < 4096; j = j + 1)
			f_hold[j] = (kind == 0 || !j[0]) ? 0 : 8 + (($random(seed) & 32'h7FFF_FFFF) % 33);
	end
endtask

// the UIO words the link front passed to the decoders, and any link strobe while the player owned the nets
integer uio_n = 0, own_strobes = 0, mk_rises = 0, dry = 0, hello_reads = 0;
reg  [31:0] uio_h = 0;
reg         mk_d = 0, fio_streaming = 0;
always @(posedge clk_sys) begin
	if (m_strobe && m_sel[0]) begin uio_n = uio_n + 1; uio_h = {uio_h[26:0], uio_h[31:27]} ^ {16'd0, m_din}; end
	if (m_strobe && m_sel[0] && (p_own || p_hold)) own_strobes = own_strobes + 1;
end
always @(posedge clk) begin
	mk_d <= mark_out;
	if (mark_out && !mk_d) mk_rises = mk_rises + 1;
	// a head read of the download ring that finds it empty while the host still has words to send
	if (fio_streaming && u_osd.rd.wst == 4'd1 && u_osd.rd.ring == 2'd2 && ocram_c0_done && u_osd.rd.c_ok &&
	    u_osd.rd.new_gap == 16'd0)
		dry = dry + 1;
	if (arvalid && arready && araddr[15:0] == H_HELLO) hello_reads = hello_reads + 1;
end

// The HPS's link word: data, io_clk up, spin on ack, io_clk down, spin on ack low.
task lk_word(input [15:0] w);
	integer t;
	begin
		@(negedge clk_sys); lk_din = w; lk_clk = 1;
		t = 0; while (m_ack !== 1'b1 && t < 200000) begin @(negedge clk_sys); t = t + 1; end
		lk_clk = 0;
		t = 0; while (m_ack !== 1'b0 && t < 200000) begin @(negedge clk_sys); t = t + 1; end
	end
endtask
// one UIO transaction: an opcode no decoder acts on, then three words
reg  [31:0] uio_exp = 0;
integer     uio_sent = 0;
task lk_uio_txn(input [15:0] base);
	integer m;
	reg [15:0] w;
	begin
		@(negedge clk_sys); lk_uio = 1;
		repeat (2) @(negedge clk_sys);
		for (m = 0; m < 4; m = m + 1) begin
			w = (m == 0) ? 16'h00FE : base + m;
			lk_word(w);
			uio_exp = {uio_exp[26:0], uio_exp[31:27]} ^ {16'd0, w}; uio_sent = uio_sent + 1;
		end
		@(negedge clk_sys); lk_uio = 0;
		repeat (3) @(negedge clk_sys);
	end
endtask

// a window's link words, frame by frame (as tb/fio_tb.sv builds them), and its data words
reg  [15:0] flw [0:16383];
integer     ffs [0:511];
integer     fnf = 0, fnw = 0, fnd = 0;
reg  [15:0] fdat [0:16383];
task ff_open; begin ffs[fnf] = fnw; fnf = fnf + 1; end endtask
task ff_word(input [15:0] w); begin flw[fnw] = w; fnw = fnw + 1; end endtask
task fio_window(input [15:0] idx, input integer nb, input integer lmin, input integer lmax);
	integer b, j, l;
	reg [15:0] d;
	begin
		fnf = 0; fnw = 0; fnd = 0;
		ff_open; ff_word(16'h0055); ff_word(idx);
		ff_open; ff_word(16'h0053); ff_word(16'h00FF);
		for (b = 0; b < nb; b = b + 1) begin
			l = lmin + (($random(seed) & 32'h7FFF_FFFF) % (lmax - lmin + 1));
			ff_open; ff_word(16'h0054);
			for (j = 0; j < l; j = j + 1) begin d = $random(seed); ff_word(d); fdat[fnd] = d; fnd = fnd + 1; end
		end
		ff_open; ff_word(16'h0053); ff_word(16'h0000);
		ffs[fnf] = fnw;
	end
endtask

// the host's download ring: records at the free-running index fio_head, one H_IDX[1] store publishes them
integer fio_head = 0;
task fio_put(input [31:0] v);
	begin poke(FIO_BASE + ((fio_head[15:0] & (FIO_WORDS - 1)) << 2), v); fio_head = fio_head + 1; end
endtask
task fio_publish; begin poke(H_IDX1, {16'd0, fio_head[15:0]}); end endtask
function integer fio_room(input dummy);
	fio_room = FIO_WORDS - ((fio_head - mem[C_IDX1 >> 2]) & 16'hFFFF);
endfunction
// frame k as an LFRAME: two link words a ring word, low half first; odd drops the last high half
task fio_frame(input integer k);
	integer j, n, len;
	begin
		n = ffs[k + 1] - ffs[k]; len = (n + 1) / 2;
		fio_put({8'h30, n[0], 5'd0, 2'd1, len[15:0]});
		for (j = 0; j < len; j = j + 1)
			fio_put({(2 * j + 1 < n) ? flw[ffs[k] + 2 * j + 1] : 16'd0, flw[ffs[k] + 2 * j]});
	end
endtask
function integer fio_need(input integer k);
	fio_need = 1 + (ffs[k + 1] - ffs[k] + 1) / 2;
endfunction
task fio_mark(input arm, input [15:0] idx); begin poke(H_MARK1, {arm, 15'd0, idx}); end endtask
task fio_wait_played(input integer us, output integer ok);
	begin wait_word(C_IDX1, {16'd0, fio_head[15:0]}, us, ok); end
endtask
// every data word of the window once, in order, from write w0
task fio_check_writes(input string what, input integer w0);
	integer j, n;
	begin
		check({what, ": the core's writes"}, fw_n - w0, fnd);
		n = 0;
		for (j = 0; j < fnd; j = j + 1)
			if (fw_d[w0 + j] !== fdat[j] || fw_a[w0 + j] !== j * 2) begin
				if (n < 4) $display("   %s write %0d: addr %h data %h, exp %h %h", what, j, fw_a[w0 + j], fw_d[w0 + j],
				                    j * 2, fdat[j]);
				n = n + 1;
			end
		check({what, ": every word once, in order, at its address"}, n, 0);
		check({what, ": the core could take every write"}, fw_bad, 0);
	end
endtask
task fio_session(input [15:0] nonce);
	begin
		reset_floor;
		fio_head = 0;
		f_rst = 0; lk_uio = 0; lk_fpga = 0; lk_clk = 0;
		start_session(0, 0, 0, nonce, ok);
	end
endtask
// the whole window, published frame by frame while it fits
task fio_send_all;
	integer k;
	begin
		for (k = 0; k < fnf; k = k + 1) begin
			while (fio_room(0) < fio_need(k)) @(posedge clk);
			fio_frame(k); fio_publish;
		end
	end
endtask

// The mark line's fall after a store to H_MARK[1], counted as case 9 counts the EVT line's: transactions the master
// starts after the store (a slow one of the model's latency tail is one transaction, however long).
task fio_fall(output integer b);
	integer c0, t;
	begin
		@(negedge clk); c0 = txn_starts;
		b = 0; t = 0;
		while (mark_out === 1'b1 && b < 200 && t < 1000000) begin @(negedge clk); b = txn_starts - c0; t = t + 1; end
		if (b > 4) $display("   the mark line fell %0d transactions, %0d cycles after the store", b, t);
	end
endtask

// F1/K1. the hello's words; a window over the ring into hps_io; the mark line rises at its index and never unarmed
task fio_case1;
	integer w0, r0, t, tl0, b;
	begin
		$display("-- download: C_CAPS bit 1, C_RING[1], C_K[9]; a window over ring 1 into hps_io");
		fio_session(16'h0F01);
		fio_holds(2);
		check("C_CAPS bit 1 (ring 1)", mem[C_CAPS >> 2][1], 1);
		check("C_RING[1]: LANE, line 5, 1,024 words at 0x1000", mem[C_RING1 >> 2], C_RING1_FIO);
		check("C_K[9]: {sel mask 0x0002, gap}", mem[C_K9 >> 2], C_K9_EXP);
		w0 = fw_n;
		fio_window(16'h0003, 6, 1, 40);
		r0 = mk_rises;
		fio_mark(1'b0, 16'd0);                    // unarmed at the tail: never high
		fio_send_all;
		fio_wait_played(20000, ok);
		check("PLAYED: C_IDX[1] reaches the head", ok, 1);
		repeat (300) @(posedge clk_sys);
		fio_check_writes("the window", w0);
		check("ioctl_index", io_ix, 16'h0003);
		check("the download ended", io_dl, 0);
		$display("-- K1: unarmed, and armed with the bit clear: the mark line never rises");
		fio_mark(1'b0, fio_head[15:0]);
		repeat (4 << POLLC) @(posedge clk);
		check("mark line rises while unarmed", mk_rises - r0, 0);

		$display("-- K1: armed at an index the tail has reached: the line rises; an unarmed store drops it in a few transactions");
		fio_mark(1'b1, fio_head[15:0]);
		ok = 0; t = 0;
		while (!ok && t < (4 << POLLC)) begin @(posedge clk); t = t + 1; if (mark_out) ok = 1; end
		check("the line rises within a poll period", ok, 1);
		fio_mark(1'b0, fio_head[15:0]);
		fio_fall(b);
		check("it falls after the unarmed store", mark_out, 0);
		check("within 4 transactions of the store (5 beside the SECTOR tier's H_SECTOR read)", b <= (SEC_B ? 5 : 4), 1);
		fio_mark(1'b1, fio_head[15:0] - 16'd7);           // past: the tail is beyond it
		ok = 0; t = 0;
		while (!ok && t < (4 << POLLC)) begin @(posedge clk); t = t + 1; if (mark_out) ok = 1; end
		check("armed at an index the tail is past: the line rises", ok, 1);
		fio_mark(1'b1, fio_head[15:0] + 16'd40);          // a new index ahead of the tail
		fio_fall(b);
		check("a new index ahead drops it within 4 transactions of the store (5 beside the SECTOR tier)",
		      (mark_out === 1'b0 && b <= (SEC_B ? 5 : 4)), 1);

		$display("-- K1: armed ahead: low until the tail reaches the index, then high with C_IDX[1] at it");
		fio_window(16'h0004, 4, 20, 40);
		w0 = fw_n;
		tl0 = fio_head;
		fio_mark(1'b0, 16'd0);
		repeat (4 << POLLC) @(posedge clk);
		begin : armed_ahead
			integer k, endi;
			endi = tl0;
			for (k = 0; k < fnf; k = k + 1) endi = endi + fio_need(k);
			fio_mark(1'b1, endi[15:0]);
			repeat (4 << POLLC) @(posedge clk);           // the master has read it
			r0 = mk_rises;
			check("no line before the frames are published", mark_out, 0);
			fio_send_all;
			ok = 0; t = 0;
			while (!ok && t < 3000000) begin
				@(posedge clk); t = t + 1;
				if (mark_out) ok = 1;
			end
			check("the line rises once the tail reaches the index", ok, 1);
			check("C_IDX[1] is at the index when it does", mem[C_IDX1 >> 2], {16'd0, endi[15:0]});
			check("one rise", mk_rises - r0, 1);
		end
		fio_mark(1'b0, 16'd0);
		repeat (300) @(posedge clk_sys);
		fio_check_writes("the second window", w0);
	end
endtask

// K2. a download with the mark half a ring behind the head: the ring never runs dry, PLAYED rises once
task fio_case2;
	integer w0, k, t, wakes, r0;
	begin
		$display("-- K2: a 6,000-word window, the host parked on the mark half a ring behind: never dry, PLAYED once");
		fio_session(16'h0F02);
		fio_holds(2);
		fio_window(16'h0001, 24, 200, 300);
		w0 = fw_n; wakes = 0; dry = 0;
		for (k = 0; k < fnf; k = k + 1) begin
			while (fio_room(0) < fio_need(k)) begin
				fio_mark(1'b1, fio_head[15:0] - FIO_WORDS / 2);
				t = 0; while (!mark_out && t < 10000000) begin @(posedge clk); t = t + 1; end
				fio_mark(1'b0, 16'd0);
				t = 0; while (mark_out && t < 100000) begin @(posedge clk); t = t + 1; end
				wakes = wakes + 1;
			end
			fio_frame(k); fio_publish;
			if (k == 0) begin repeat (200) @(posedge clk); fio_streaming = 1; end
		end
		fio_streaming = 0;
		check("the host parked on the line", wakes >= 3, 1);
		check("head reads that found the ring empty while words were owed", dry, 0);
		r0 = mk_rises;
		fio_mark(1'b1, fio_head[15:0]);
		t = 0; while (!mark_out && t < 10000000) begin @(posedge clk); t = t + 1; end
		check("PLAYED: the mark at the head rises", mark_out, 1);
		check("C_IDX[1] is the head", mem[C_IDX1 >> 2], {16'd0, fio_head[15:0]});
		repeat (2000) @(posedge clk);
		check("PLAYED rose once", mk_rises - r0, 1);
		fio_mark(1'b0, 16'd0);
		repeat (300) @(posedge clk_sys);
		fio_check_writes("K2", w0);
		check("the download ended", io_dl, 0);
	end
endtask

// F3. a link transaction at every frame edge: delayed, never lost, never strobed while the player owns the nets
task fio_case3;
	integer w0, d, n0, ok2;
	begin
		$display("-- F3: a UIO link transaction started 0-400 clk_sys cycles after each window's publish");
		fio_session(16'h0F03);
		fio_holds(0);
		uio_n = 0; uio_h = 0; uio_exp = 0; uio_sent = 0; own_strobes = 0;
		for (d = 0; d < 400; d = d + 7) begin
			w0 = fw_n;
			fio_window(16'h0010 + d, 2, 1, 6);
			fork
				fio_send_all;
				begin repeat (d) @(posedge clk_sys); lk_uio_txn(d[15:0]); end
			join
			fio_wait_played(5000, ok);
			repeat (40) @(posedge clk_sys);
			fio_check_writes($sformatf("window at %0d", d), w0);
		end
		check("PLAYED each time", ok, 1);
		check("UIO words passed", uio_n, uio_sent);
		check("UIO stream, in order", uio_h, uio_exp);
		check("link strobes while the player owned the nets", own_strobes, 0);
	end
endtask

// F3. RUN falling, the ID view, a core reset through GPO, mid-frame: the frame ends short, the session ends, the
// next session's window plays whole
task fio_cut(input string what, input [31:0] gv, input integer rst);
	integer w0, t;
	begin
		$display("-- F3: %s mid-frame", what);
		fio_session(16'h0F04);
		fio_holds(0);
		fio_window(16'h0020, 1, 600, 600);
		w0 = fw_n;
		fio_send_all;                                 // one 302-word record: it fits at once
		t = 0; while (fw_n - w0 < 50 && t < 2000000) begin @(posedge clk); t = t + 1; end
		if (rst) f_rst = 1;
		gpo_store(gv);
		if (rst) begin
			repeat (3000) @(posedge clk_sys);
			check({what, ": the wait holds the strobe in hand"}, p_own, 1);
			f_rst = 0;
		end
		t = 0; while ((p_own || p_hold) && t < 200000) begin @(posedge clk); t = t + 1; end
		check({what, ": the player let the nets go"}, {p_own, p_hold}, 2'b00);
		check({what, ": the frame ended short"}, fw_n - w0 < 600, 1);
		t = fw_n; repeat (500) @(posedge clk_sys);
		check({what, ": no write after"}, fw_n, t);
		wait_stopped(1000, ok);
		check({what, ": the master stopped"}, ok, 1);
		gpo_store(GPO_IO);
		repeat (50) @(posedge clk);
		fio_head = 0;
		start_session(0, 0, 0, 16'h0F05, ok);
		check({what, ": the next hello reports ring 1 cut mid-record"}, mem[C_STATE >> 2][17], 1);
		w0 = fw_n;
		fio_window(16'h0021, 3, 10, 30);
		fio_send_all;
		fio_wait_played(20000, ok);
		repeat (300) @(posedge clk_sys);
		fio_check_writes({what, ": the next window"}, w0);
	end
endtask

// F3. a frozen clk_sys mid-frame: the master keeps polling; on the clock's return the frame completes, every word once
task fio_case5;
	integer w0, t, h0;
	begin
		$display("-- F3: clk_sys stopped for 60 us mid-frame");
		fio_session(16'h0F06);
		fio_holds(2);
		fio_window(16'h0030, 3, 100, 120);
		w0 = fw_n;
		fio_send_all;                                 // about 180 words: they fit at once
		t = 0; while (fw_n - w0 < 40 && t < 2000000) begin @(posedge clk); t = t + 1; end
		sys_run = 1'b0;
		h0 = hello_reads;
		repeat (6000) @(posedge clk);
		check("the master polls on while clk_sys is stopped", hello_reads - h0 >= 3, 1);
		check("the session holds", mem[C_HELLO >> 2], {16'h4F43, 16'h0F06});
		sys_run = 1'b1;
		fio_wait_played(20000, ok);
		check("PLAYED after the clock's return", ok, 1);
		repeat (300) @(posedge clk_sys);
		fio_check_writes("the frozen frame's window", w0);
	end
endtask

`ifdef MISTER_OCRAM_UIO
////////////////////////  the UIO and OSD frames (MISTER_OCRAM_UIO)  ////////////////////////

// Arm U. The twin: the same link words sent by the HPS over the link, through an lw_link of its own with no player,
// into a second real hps_io and two real osds; the mailbox side has its two osds on the player's OSD selects, behind
// fio_link. Every strobe either side passes on the UIO select is logged as {sel, din}, with a mark at each select
// fall: that stream is all sys_top's UIO write arms read, so equal streams are equal registers there; hps_io's and
// the osds' registers are compared directly. A link OSD transaction raises both OSD selects; the mailbox sends it as
// two frames, sel 2 then sel 3 (sel 2 only with an HDMI osd).
localparam [3:0] U_SELS = FSELS;
lw_link tw_link
(
	.clk_sys(`OCRAM_TB_TWCLK), .l_sel(tw_l), .l_clk(tw_clk), .l_din(tw_d), .l_wait(1'b0),
	.p_own(1'b0), .p_hold(1'b0), .p_sel(4'd0), .p_strobe(1'b0), .p_din(16'd0),
	.io_sel(tw_sel), .io_strobe(tw_stb), .io_din(tw_din), .io_ack(tw_ack)
);
wire [45:0] tbus;
assign tbus[45:38] = 8'd0;
assign tbus[35:33] = {tw_sel[1], tw_sel[0], tw_stb};
assign tbus[31:16] = tw_din;
hps_io #(.CONF_STR("FIO;;"), .WIDE(1), .VDNUM(FVD), .BLKSZ(MBLKSZ_N)) tw_io
(
	.clk_sys(`OCRAM_TB_TWCLK), .HPS_BUS(tbus), .ioctl_wait(1'b0), .ioctl_din(16'd0), .sd_rd(1'b0), .sd_wr(1'b0)
	`A_IO_PORTS
`ifdef MISTER_OCRAM_LANE
	, .EXT_BUS(a_ext_t)
`endif
);
`undef A_IO_PORTS
`ifdef MISTER_OCRAM_OSD
`define U_OSD_PORT , .lw_we(1'b0), .lw_addr(13'd0), .lw_byte(8'd0)
`else
`define U_OSD_PORT
`endif
osd u_mh(.clk_sys(`OCRAM_TB_TWCLK), .io_osd(m_sel[2]), .io_strobe(m_strobe), .io_din(m_din), .clk_video(clk_video),
         .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0), .dout(), .de_out(), .vs_out(), .hs_out(),
         .osd_status() `U_OSD_PORT);
osd u_mv(.clk_sys(`OCRAM_TB_TWCLK), .io_osd(m_sel[3]), .io_strobe(m_strobe), .io_din(m_din), .clk_video(clk_video),
         .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0), .dout(), .de_out(), .vs_out(), .hs_out(),
         .osd_status() `U_OSD_PORT);
osd u_th(.clk_sys(`OCRAM_TB_TWCLK), .io_osd(tw_sel[2]), .io_strobe(tw_stb), .io_din(tw_din), .clk_video(clk_video),
         .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0), .dout(), .de_out(), .vs_out(), .hs_out(),
         .osd_status() `U_OSD_PORT);
osd u_tv(.clk_sys(`OCRAM_TB_TWCLK), .io_osd(tw_sel[3]), .io_strobe(tw_stb), .io_din(tw_din), .clk_video(clk_video),
         .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0), .dout(), .de_out(), .vs_out(), .hs_out(),
         .osd_status() `U_OSD_PORT);
`undef U_OSD_PORT
// the registers that are X until first written start at 0 on both sides, so a toggle can be counted
initial begin
	#1;
	fio_io.RTC = 65'd0; tw_io.RTC = 65'd0; fio_io.TIMESTAMP = 33'd0; tw_io.TIMESTAMP = 33'd0;
	fio_io.status = 128'd0; tw_io.status = 128'd0; fio_io.cfg = 16'd0; tw_io.cfg = 16'd0;
end

// the UIO streams, {sel, din} per strobe and 20'hE0000 at each select fall; the pulses and toggles of each side
reg  [19:0] us_m [0:4095];
reg  [19:0] us_t [0:4095];
integer     usn_m = 0, usn_t = 0;
reg         u0_m = 1'b0, u0_t = 1'b0;
integer     om_h = 0, om_v = 0;          // strobes the mailbox side passed on each OSD select
integer     mnt_m = 0, mnt_t = 0, gw_m = 0, gw_t = 0, rtc_m = 0, rtc_t = 0, ts_m = 0, ts_t = 0;
reg         mnt_md = 1'b0, mnt_td = 1'b0, rtc_md = 1'b0, rtc_td = 1'b0, ts_md = 1'b0, ts_td = 1'b0;
always @(posedge clk_sys) begin
	if (m_strobe && m_sel[0] && usn_m < 4096) begin us_m[usn_m] = {m_sel, m_din}; usn_m = usn_m + 1; end
	if (u0_m && !m_sel[0] && usn_m < 4096) begin us_m[usn_m] = 20'hE0000; usn_m = usn_m + 1; end
	u0_m = m_sel[0];
	if (tw_stb && tw_sel[0] && usn_t < 4096) begin us_t[usn_t] = {tw_sel, tw_din}; usn_t = usn_t + 1; end
	if (u0_t && !tw_sel[0] && usn_t < 4096) begin us_t[usn_t] = 20'hE0000; usn_t = usn_t + 1; end
	u0_t = tw_sel[0];
	if (m_strobe && m_sel[2]) om_h = om_h + 1;
	if (m_strobe && m_sel[3]) om_v = om_v + 1;
	if (fio_io.img_mounted === 1'b1 && !mnt_md) mnt_m = mnt_m + 1;
	if (tw_io.img_mounted === 1'b1 && !mnt_td) mnt_t = mnt_t + 1;
	mnt_md = fio_io.img_mounted === 1'b1; mnt_td = tw_io.img_mounted === 1'b1;
	if (fio_io.gamma_wr === 1'b1) gw_m = gw_m + 1;
	if (tw_io.gamma_wr === 1'b1) gw_t = gw_t + 1;
	if (fio_io.RTC[64] !== rtc_md) rtc_m = rtc_m + 1;
	if (tw_io.RTC[64] !== rtc_td) rtc_t = rtc_t + 1;
	if (fio_io.TIMESTAMP[32] !== ts_md) ts_m = ts_m + 1;
	if (tw_io.TIMESTAMP[32] !== ts_td) ts_t = ts_t + 1;
	rtc_md = fio_io.RTC[64]; rtc_td = tw_io.RTC[64]; ts_md = fio_io.TIMESTAMP[32]; ts_td = tw_io.TIMESTAMP[32];
end

// The twin's link word and transaction: the HPS's handshake on io_clk/io_ack, as lk_word
task tw_word(input [15:0] w);
	integer t;
	begin
		@(negedge clk_sys); tw_d = w; tw_clk = 1;
		t = 0; while (tw_ack !== 1'b1 && t < 200000) begin @(negedge clk_sys); t = t + 1; end
		tw_clk = 0;
		t = 0; while (tw_ack !== 1'b0 && t < 200000) begin @(negedge clk_sys); t = t + 1; end
	end
endtask
reg  [15:0] uw [0:63];                   // the transaction's link words: the opcode, then its data words
integer     un = 0;
task tw_txn(input [3:0] s);
	integer m;
	begin
		@(negedge clk_sys); tw_l = s;
		repeat (2) @(negedge clk_sys);
		for (m = 0; m < un; m = m + 1) tw_word(uw[m]);
		@(negedge clk_sys); tw_l = 4'd0;
		repeat (3) @(negedge clk_sys);
	end
endtask
// The same words as one LFRAME on ring 1, arg = {odd, tag, capture, sel}; published alone, played to its tail store
task u_frame(input [1:0] s, input [3:0] tag, input cap, input string what);
	integer j, len, ok1;
	begin
		len = (un + 1) / 2;
		fio_put({8'h30, un[0], tag, cap, s, len[15:0]});
		for (j = 0; j < len; j = j + 1) fio_put({(2 * j + 1 < un) ? uw[2 * j + 1] : 16'd0, uw[2 * j]});
		fio_publish;
		fio_wait_played(5000, ok1);
		check({what, ": C_IDX[1] reaches the frame's end"}, ok1, 1);
		repeat (20) @(posedge clk_sys);
	end
endtask
// opcode op with n random data words
task u_words(input [7:0] op, input integer n);
	integer j;
	begin
		uw[0] = {8'h00, op}; un = 1 + n;
		for (j = 1; j <= n; j = j + 1) uw[j] = $random(seed);
	end
endtask

task u_same(input string what);
	integer j, bad;
	begin
		bad = 0;
		for (j = 0; j < usn_m || j < usn_t; j = j + 1)
			if (j >= usn_m || j >= usn_t || us_m[j] !== us_t[j]) begin
				if (bad < 4) $display("   %s: UIO strobe %0d mailbox %h link %h", what, j, us_m[j], us_t[j]);
				bad = bad + 1;
			end
		check({what, ": the UIO strobe stream, mailbox and link (sys_top's arms read it)"}, bad, 0);
		check({what, ": status"}, fio_io.status !== tw_io.status, 0);
		check({what, ": the buttons and switches word (0x01)"}, {16'd0, fio_io.cfg}, {16'd0, tw_io.cfg});
		check({what, ": RTC[31:0]"}, fio_io.RTC[31:0], tw_io.RTC[31:0]);
		check({what, ": RTC[64:32]"}, fio_io.RTC[64:32], tw_io.RTC[64:32]);
		check({what, ": TIMESTAMP"}, fio_io.TIMESTAMP[31:0], tw_io.TIMESTAMP[31:0]);
		check({what, ": TIMESTAMP's toggle"}, fio_io.TIMESTAMP[32], tw_io.TIMESTAMP[32]);
		check({what, ": img_size, img_readonly"}, {fio_io.img_size !== tw_io.img_size,
		                                          fio_io.img_readonly !== tw_io.img_readonly}, 0);
		check({what, ": sdram_sz"}, fio_io.sdram_sz, tw_io.sdram_sz);
		check({what, ": the gamma words"}, {fio_io.gamma_en, fio_io.gamma_wr_addr, fio_io.gamma_value},
		      {tw_io.gamma_en, tw_io.gamma_wr_addr, tw_io.gamma_value});
		check({what, ": uart_mode, uart_speed"}, {fio_io.uart_mode !== tw_io.uart_mode,
		                                         fio_io.uart_speed !== tw_io.uart_speed}, 0);
		check({what, ": mount strobes, gamma writes"}, {mnt_m[15:0], gw_m[15:0]}, {mnt_t[15:0], gw_t[15:0]});
	end
endtask
task u_osd_same(input string what);
	begin
		check({what, ": osd VGA enable, status, info"}, {u_mv.osd_enable, u_mv.osd_status, u_mv.info, u_mv.rot},
		      {u_tv.osd_enable, u_tv.osd_status, u_tv.info, u_tv.rot});
		check({what, ": osd VGA infox, infoy"}, {u_mv.infox[15:0], u_mv.infoy[15:0]},
		      {u_tv.infox[15:0], u_tv.infoy[15:0]});
		check({what, ": osd VGA infow, infoh"}, {7'd0, u_mv.infow, 7'd0, u_mv.infoh},
		      {7'd0, u_tv.infow, 7'd0, u_tv.infoh});
		if (U_SELS[2]) begin
			check({what, ": osd HDMI enable, status, info"}, {u_mh.osd_enable, u_mh.osd_status, u_mh.info, u_mh.rot},
			      {u_th.osd_enable, u_th.osd_status, u_th.info, u_th.rot});
			check({what, ": osd HDMI infox, infoy"}, {u_mh.infox[15:0], u_mh.infoy[15:0]},
			      {u_th.infox[15:0], u_th.infoy[15:0]});
			check({what, ": osd HDMI infow, infoh"}, {7'd0, u_mh.infow, 7'd0, u_mh.infoh},
			      {7'd0, u_th.infow, 7'd0, u_th.infoh});
		end
	end
endtask

// U1. C_K[9] exact; each frame of the UIO set against its link twin, odd and even, the stock steps at each end
task uio_case1;
	integer i, k, r0, t0;
	reg [7:0] op;
	begin
		$display("-- U1: C_K[9] declares the UIO and OSD selects; each UIO frame against its link twin");
		fio_session(16'h0F10);
		fio_holds(0);
		usn_m = 0; usn_t = 0;
		check("C_K[9]: {sel mask, gap}", mem[C_K9 >> 2], {12'd0, U_SELS, FGAP[15:0]});
		check("C_CAPS: no bit for the UIO frames", mem[C_CAPS >> 2], C_CAPS_EXP);
		r0 = rtc_m; t0 = ts_m;
		// hps_io's write arms (the LW lane's ten) and sys_top's, each with its own data length; twice, new data
		for (k = 0; k < 2; k = k + 1)
			for (i = 0; i < 24; i = i + 1) begin
				case (i)
					0: begin op = 8'h01; u_words(op, 1); end
					1: begin op = 8'h1C; u_words(op, 1); uw[1][6:1] = 6'd0; end   // slot 0 (VDNUM 1), bit 7 read-only
					2: begin op = 8'h1D; u_words(op, 4); end
					3: begin op = 8'h1E; u_words(op, 8); end
					4: begin op = 8'h22; u_words(op, 4); end
					5: begin op = 8'h24; u_words(op, 2); end
					6: begin op = 8'h31; u_words(op, 1); end
					7: begin op = 8'h32; u_words(op, 1); end
					8: begin op = 8'h33; u_words(op, 6); end                      // two gamma triplets
					9: begin op = 8'h3B; u_words(op, 3); end
					10: begin op = 8'h20; u_words(op, 9 + k * 3); end
					11: begin op = 8'h25; u_words(op, 1); end
					12: begin op = 8'h26; u_words(op, 1); end
					13: begin op = 8'h27; u_words(op, 1); end
					14: begin op = 8'h2A; u_words(op, 4 + k); end
					15: begin op = 8'h2B; u_words(op, 1); end
					16: begin op = 8'h2F; u_words(op, 10); end
					17: begin op = 8'h37; u_words(op, 1); end
					18: begin op = 8'h38; u_words(op, 1); end
					19: begin op = 8'h39; u_words(op, 15); end
					20: begin op = 8'h3A; u_words(op, 4 + k); end
					21: begin op = 8'h3E; u_words(op, 1); end
					22: begin op = 8'h41; u_words(op, 2 + k); end
					default: begin op = 8'h1E; u_words(op, 7); end                // a short status frame, odd
				endcase
				tw_txn(4'b0001);
				u_frame(2'd0, 4'd0, 1'b0, $sformatf("U1 0x%02h (%0d words)", op, un));
				u_same($sformatf("U1 0x%02h (%0d words)", op, un));
			end
		check("U1: RTC's toggle, once a 0x22 frame (mailbox)", rtc_m - r0, 2);
		check("U1: TIMESTAMP's toggle, once a 0x24 frame (mailbox)", ts_m - t0, 2);
		check("U1: the toggles, mailbox and link", {rtc_m[15:0], ts_m[15:0]}, {rtc_t[15:0], ts_t[15:0]});
		check("U1: mount strobes (mailbox)", mnt_m >= 2, 1);
		check("U1: the walker took no fault", {u_osd.rd.stop[2], mem[C_STATE >> 2][9]}, 2'b00);
	end
endtask

// U2. the OSD control words as sel 2 then sel 3; frames the mask or the arg refuses are skipped by length
task uio_case2;
	integer i, h0, v0, n0;
	begin
		$display("-- U2: an OSD control word as two frames, sel 2 then 3; refused frames skipped by length");
		fio_session(16'h0F11);
		fio_holds(0);
		usn_m = 0; usn_t = 0;
		for (i = 0; i < 4; i = i + 1) begin
			h0 = om_h; v0 = om_v;
			case (i)
				0: begin u_words(8'h41, 5); uw[5] = 16'd1; end   // enable, x, y, w, h, rotation
				1: begin u_words(8'h45, 4); end                  // enable with info
				2: begin u_words(8'h40, 0); end                  // disable
				default: begin u_words(8'h43, 3); end            // enable, info, no rotation word
			endcase
			tw_txn(4'b1100);
			u_frame(2'd2, 4'd0, 1'b0, $sformatf("U2 OSD 0x%02h, sel 2", uw[0][7:0]));
			u_frame(2'd3, 4'd0, 1'b0, $sformatf("U2 OSD 0x%02h, sel 3", uw[0][7:0]));
			check($sformatf("U2 OSD 0x%02h: strobes on the HDMI select", uw[0][7:0]), om_h - h0, U_SELS[2] ? un : 0);
			check($sformatf("U2 OSD 0x%02h: strobes on the VGA select", uw[0][7:0]), om_v - v0, un);
			u_osd_same($sformatf("U2 OSD 0x%02h", uw[0][7:0]));
		end
		// a capture frame, a tag without capture: skipped whole, nothing on the link, no fault; the next frame plays
		n0 = usn_m;
		u_words(8'h1E, 8);
`ifndef MISTER_OCRAM_LANE
		u_frame(2'd0, 4'd0, 1'b1, "U2 a capture frame (no MISTER_OCRAM_LANE)");
`endif
		u_frame(2'd0, 4'd5, 1'b0, "U2 a tag without capture");
		check("U2: refused frames: no UIO strobe", usn_m, n0);
		u_words(8'h1E, 8);
		tw_txn(4'b0001);
		u_frame(2'd0, 4'd0, 1'b0, "U2 the frame after them");
		u_same("U2 the frame after the refused ones");
		check("U2: the walker took no fault", {u_osd.rd.stop[2], mem[C_STATE >> 2][9]}, 2'b00);
	end
endtask
`ifdef MISTER_OCRAM_LANE
////////////////////////  the capture lane (MISTER_OCRAM_LANE, arm A)  ////////////////////////

// The twin's transaction with each word's reply as the HPS reads it at the word's acknowledge (io_dout)
reg  [15:0] ur [0:63];
task a_txn;
	integer m;
	begin
		@(negedge clk_sys); tw_l = 4'b0001;
		repeat (2) @(negedge clk_sys);
		for (m = 0; m < un; m = m + 1) begin tw_word(uw[m]); ur[m] = tbus[15:0]; end
		@(negedge clk_sys); tw_l = 4'd0;
		repeat (3) @(negedge clk_sys);
	end
endtask
// the words uw[0..un-1] as one capture LFRAME on the UIO select with tag t, published
task a_put(input [3:0] t);
	integer j, len;
	begin
		len = (un + 1) / 2;
		fio_put({8'h30, un[0], t, 1'b1, 2'd0, len[15:0]});
		for (j = 0; j < len; j = j + 1) fio_put({(2 * j + 1 < un) ? uw[2 * j + 1] : 16'd0, uw[2 * j]});
		fio_publish;
	end
endtask
// the next REPLY, at most us microseconds away: its header and words against the twin's replies ur[]
task a_check(input integer r0, input [3:0] t, input integer us, input string what);
	integer j, len, bad, tt, got;
	reg [31:0] w;
	begin
		len = (un + 1) / 2;
		tt = 0;
		while (rp_n <= r0 && tt < us * 20) begin evt_take(got); if (!got) begin repeat (5) @(posedge clk); tt = tt + 1; end end
		check({what, ": a REPLY record"}, rp_n > r0, 1);
		check({what, ": its header {0x22, the frame's arg, len}"}, rp_hdr[r0], {8'h22, un[0], t, 1'b1, 2'd0, len[15:0]});
		bad = 0;
		for (j = 0; j < len; j = j + 1) begin
			w = {(2 * j + 1 < un) ? ur[2 * j + 1] : 16'd0, ur[2 * j]};
			if (rp_w[rp_at[r0] + j] !== w || ^w === 1'bx) begin
				if (bad < 4) $display("   %s: word %0d got %h, the link's replies %h", what, j, rp_w[rp_at[r0] + j], w);
				bad = bad + 1;
			end
		end
		check({what, ": each word the in-band replies, low half first"}, bad, 0);
	end
endtask
task a_status(input [127:0] v);
	begin
		@(negedge clk_sys); a_st = v; a_ss = 1'b1;
		repeat (3) @(negedge clk_sys); a_ss = 1'b0;
		repeat (3) @(negedge clk_sys);
	end
endtask
// 0x29 with n words of 0: the flag, then the status halves
task a_words29(input integer n);
	integer j;
	begin uw[0] = 16'h0029; un = 1 + n; for (j = 1; j <= n; j = j + 1) uw[j] = 16'd0; end
endtask

// A1. capture frames: odd and even, the tag echoed, each REPLY word the in-band replies
task lane_case1;
	integer r0, ok1;
	begin
		$display("-- A1: capture frames on the UIO select: each REPLY against the link's in-band replies");
		fio_session(16'h0A01);
		e_drain_a;
		a_status({$random(seed), $random(seed), $random(seed), $random(seed)});
		check("A1: C_CAPS bit 12", mem[C_CAPS >> 2][12], 1);
		// odd: 0x29 and eight words (nine link words, five ring words)
		a_words29(8); r0 = rp_n;
		a_put(4'h9);
		fio_wait_played(5000, ok1);
		check("A1 odd: C_IDX[1] reaches the frame's end", ok1, 1);
		a_txn;
		a_check(r0, 4'h9, 2000, "A1 odd (0x29, 9 link words)");
		// even: 0x29 and seven words
		a_status({$random(seed), $random(seed), $random(seed), $random(seed)});
		a_words29(7); r0 = rp_n;
		a_put(4'h3);
		fio_wait_played(5000, ok1);
		a_txn;
		a_check(r0, 4'h3, 2000, "A1 even (0x29, 8 link words)");
		// one word: pad 2's rumble level
		@(negedge clk_sys); a_r2 = $random(seed);
		uw[0] = 16'h023F; un = 1; r0 = rp_n;
		a_put(4'hF);
		fio_wait_played(5000, ok1);
		a_txn;
		a_check(r0, 4'hF, 2000, "A1 one word (0x23F)");
		check("A1: the level read", rp_w[rp_at[r0]], {16'd0, a_r2});
		check("A1: the 0x29 frames' replies are driven", ^{ur[0], ur[1], ur[2]} === 1'bx, 0);
		// a write frame between captures plays as before and posts nothing
		u_words(8'h1E, 8); r0 = rp_n;
		tw_txn(4'b0001);
		u_frame(2'd0, 4'd0, 1'b0, "A1 a write frame");
		u_same("A1 the write frame");
		repeat (40 << POLLC) @(posedge clk);
		e_drain_a;
		check("A1: no REPLY for a frame without capture", rp_n, r0);
		check("A1: REPLY records the monitor saw", rp_published, rp_n);
	end
endtask
task e_drain_a;
	integer got;
	begin got = 1; while (got) evt_take(got); end
endtask

// A2. a capture frame is held while the EVT ring lacks len + 1 words; the OSD ring (and the SECTOR ring, with its
// tier) is served meanwhile
task lane_case2;
	integer r0, n0, f0, ok1, h, t0;
	begin
`ifdef MISTER_OCRAM_SECTOR_SLOT
		$display("-- A2: a capture frame held for room in the EVT ring; rings 2 and 4 still served");
		sec_session(16'h0A02, 1);
`else
		$display("-- A2: a capture frame held for room in the EVT ring; ring 2 still served");
		reset_floor;
		osd_head = 0;
		start_session(0, 0, 0, 16'h0A02, ok);
		osd_bind_now(16'h0A02, ok);
`endif
		fio_head = 0;
		e_drain_a;
		a_words29(8); r0 = rp_n; n0 = usn_m;
		// the host's tail shown 2,045 words behind the head: 3 words free, the frame needs 6
		h = mem[C_IDX3 >> 2];
		mem[H_IDX3 >> 2] = {16'd0, h[15:0] - 16'd2045};
		repeat (8 << POLLC) @(posedge clk);
		a_put(4'h6);
		repeat (40 << POLLC) @(posedge clk);
		check("A2: the held frame is not consumed (C_IDX[1])", mem[C_IDX1 >> 2], 32'd0);
		check("A2: nothing played on the UIO select", usn_m, n0);
		check("A2: no REPLY", rp_n, r0);
		check("A2: no fault on ring 1", {u_osd.rd.stop[2], mem[C_STATE >> 2][9]}, 2'b00);
		// ring 2: an OSD row
		t0 = osd_head;
		osd_publish_row(3); osd_publish;
		osd_wait_tail(osd_head[15:0], 2000, ok1);
		check("A2: the OSD ring is served while the frame is held", ok1, 1);
`ifdef MISTER_OCRAM_SECTOR_SLOT
		// ring 4: a request (its REQUEST fits in the 3 words, and is left in the ring: a take stores the real tail)
		// and its frame
		f0 = c_frames; n0 = rq_published;
		core_ask(32'd2200);
		t0 = 0;
		while (rq_published == n0 && t0 < 200000) begin @(posedge clk); t0 = t0 + 1; end
		check("A2: a REQUEST fits beside the held frame", rq_published - n0, 1);
		sec_frame(32'd2200, 0); sec_publish;
		core_wait(f0, 5000, ok1);
		check("A2: the SECTOR ring is served while the frame is held", ok1, 1);
`endif
		check("A2: still held", mem[C_IDX1 >> 2], 32'd0);
		// the real tail: room, the frame plays, its REPLY against the twin
		mem[H_IDX3 >> 2] = {16'd0, host_tail};
		e_drain_a;
		fio_wait_played(5000, ok1);
		check("A2: with room the frame plays", ok1, 1);
		a_txn;
		a_check(r0, 4'h6, 2000, "A2 the held frame");
`ifdef MISTER_OCRAM_SECTOR_SLOT
		core_drop;
`endif
		repeat (40 << POLLC) @(posedge clk);
		e_drain_a;
	end
endtask
`ifdef OCRAM_TB_LE
////////////////////////  the capture lane beside the events tier (arm LE)  ////////////////////////

// Capture frames of opcode 0x62 (the reply device answers f(salt, m)) and plain frames of opcode 0xFE, among the events
// tier's records. le_w is link word m of a frame; the mailbox side's UIO transactions are logged and held to it.
function [15:0] le_w(input cap, input [15:0] salt, input integer m);
	le_w = (m == 0) ? (cap ? 16'h0062 : 16'h00FE) : (m == 1) ? salt : cap ? 16'd0 : (salt * 16'd3) + m[15:0] * 16'h1D3B;
endfunction
function [15:0] x62_f(input [15:0] salt, input integer m);
	reg [15:0] j;
	begin
		j = m;
		x62_f = (m == 0) ? 16'hA062 : (m == 1) ? salt ^ 16'h5A5A :
		        (salt * 16'h9E37) ^ (j * 16'h6A09) ^ {j[7:0], salt[7:0]};
	end
endfunction
integer    lg_n = 0, lg_m = 0, lg_b = 0;     // UIO transactions ended; the open one's words, and its wrong ones
reg        lg_u = 1'b0, lg_c = 1'b0;
reg [15:0] lg_s = 16'd0;
reg        lg_cap [0:1023];
reg [15:0] lg_salt [0:1023];
integer    lg_cnt [0:1023];
integer    lg_bad [0:1023];
// a REPLY that could open and did not go first; the REPLYs that opened with an event owed; an event owed with no room
integer    pr_bad = 0, pr_both = 0, ev_noroom = 0, rp_takes = 0, free_min = EVT_WORDS;
always @(posedge clk_sys) begin
	if (m_strobe && m_sel[0]) begin
		if (lg_m == 0) lg_c = m_din == 16'h0062;
		if (lg_m == 1) lg_s = m_din;
		if (m_din !== le_w(lg_c, lg_s, lg_m)) lg_b = lg_b + 1;
		lg_m = lg_m + 1;
	end
	if (lg_u && !m_sel[0]) begin
		if (lg_n < 1024) begin lg_cap[lg_n] = lg_c; lg_salt[lg_n] = lg_s; lg_cnt[lg_n] = lg_m; lg_bad[lg_n] = lg_b; end
		lg_n = lg_n + 1; lg_m = 0; lg_b = 0;
	end
	lg_u = m_sel[0];
end
always @(posedge clk) begin
	if (dut.w_start[dut.S_EV] && dut.r_post && dut.w_free > {5'd0, p_n}) pr_bad = pr_bad + 1;
	if (dut.w_start[dut.S_REP] && dut.e_post) pr_both = pr_both + 1;
	if (dut.w_wtake[dut.S_REP]) rp_takes = rp_takes + 1;
	if (dut.e_post && !dut.w_act && dut.w_free <= dut.e_hdr[15:0]) ev_noroom = ev_noroom + 1;
	if (dut.w_free < free_min) free_min = dut.w_free;
end

always #100000 begin                      // a long run's log can be read while it runs
	if ($test$plusargs("lw_progress")) $display("   at %0.0f us: %0d REPLYs, %0d events, %0d frames, %0d words free", $realtime / 1000.0,
	                                            rp_published, evd_published, lg_n, dut.w_free);
	$fflush;
end
// the host's reader, beside the case: a record, then up to hd_gap cycles
reg     hd_on = 1'b0;
integer hd_gap = 300, hd_got;
initial forever begin
	@(posedge clk);
	if (hd_on) begin evt_take(hd_got); repeat (($random(seed) & 32'h7FFF_FFFF) % hd_gap) @(posedge clk); end
end

function integer le_len(input integer n); le_len = (n + 1) / 2; endfunction
// one LFRAME of n link words on the UIO select, published once the ring has room for it
task le_frame(input cap, input [15:0] salt, input integer n, input [3:0] tag);
	integer j, len;
	begin
		len = le_len(n);
		while (fio_room(0) < len + 1) @(posedge clk);
		fio_put({8'h30, n[0], tag, cap, 2'd0, len[15:0]});
		for (j = 0; j < len; j = j + 1)
			fio_put({(2 * j + 1 < n) ? le_w(cap, salt, 2 * j + 1) : 16'd0, le_w(cap, salt, 2 * j)});
		fio_publish;
	end
endtask
// REPLY r of the ones the host took: its header, and each word the device's replies, low half first
task le_reply(input integer r, input [15:0] salt, input integer n, input [3:0] tag, input string what);
	integer j, len, bad;
	reg [31:0] w;
	begin
		len = le_len(n); bad = 0;
		check({what, ": the REPLY's header"}, (r < rp_n) ? rp_hdr[r] : 32'hDEAD_BEEF, {8'h22, n[0], tag, 1'b1, 2'd0, len[15:0]});
		if (r < rp_n) for (j = 0; j < len; j = j + 1) begin
			w = {(2 * j + 1 < n) ? x62_f(salt, 2 * j + 1) : 16'd0, x62_f(salt, 2 * j)};
			if (rp_w[rp_at[r] + j] !== w) begin
				if (bad < 3) $display("   %s: word %0d got %h exp %h", what, j, rp_w[rp_at[r] + j], w);
				bad = bad + 1;
			end
		end
		check({what, ": its words"}, bad, 0);
	end
endtask
task le_log(input integer q, input cap, input [15:0] salt, input integer n, input string what);
	begin
		check({what, ": played in its turn, every word"}, q < lg_n && lg_cap[q] === cap && (n < 2 || lg_salt[q] === salt) &&
		      lg_cnt[q] == n && lg_bad[q] == 0, 1);
	end
endtask
function integer le_cnt(input [7:0] kind);
	integer i;
	begin le_cnt = 0; for (i = 0; i < evd_n; i = i + 1) if (evd_ka[i][15:8] == kind) le_cnt = le_cnt + 1; end
endfunction
function integer le_nth(input [7:0] kind, input [7:0] arg, input integer use_arg, input integer nth);
	integer i, c;
	begin
		le_nth = -1; c = 0;
		for (i = 0; i < evd_n; i = i + 1) if (evd_ka[i][15:8] == kind && (!use_arg || evd_ka[i][7:0] == arg)) begin
			if (c == nth) le_nth = i;
			c = c + 1;
		end
	end
endfunction
// nothing more can pass once ring 1 stands still: the run ends here with its count
task le_stuck(input string what);
	begin
		check({what, ": ring 1 stands still"}, 1, 0);
		$display("FAILED: %0d checks, %0d failures", checks, fails);
		$finish;
	end
endtask
task le_zero;
	begin
		evd_n = 0; ev_n = 0; rp_n = 0; rp_wn = 0; lg_n = 0; lg_m = 0; lg_b = 0;
		rp_published = 0; evd_published = 0; rp_takes = 0; ev_noroom = 0; free_min = EVT_WORDS;
	end
endtask
// events and OSD bound (and, with their tiers, the disc and mount slots); the causes standing taken, the counts at 0
task le_bind;
	reg [31:0] want;
	begin
		want = 32'h0000_0900 | (SEC_B ? {29'd0, MNT_MASK, 1'b1} : 32'd0);
		if (SEC_B) poke(H_SECTOR, {29'd0, MNT_MASK, 1'b1});
		poke(H_BIND, 32'h0000_0900);
		wait_word(C_BIND, want, 3000, ok);
		check("the events, the OSD and the built slots are bound", ok, 1);
	end
endtask
task le_session(input [15:0] nonce, input integer lm);
	begin
		hd_on = 1'b0; lat_mode = lm;
		e_r0 = 0; e_r1 = 0; e_r2 = 0; e_r3 = 0; e_r4 = 0; e_r5 = 0;
		reset_floor;
		fio_holds(0); f_rst = 0; lk_uio = 0; lk_fpga = 0; lk_clk = 0; tw_l = 4'd0;
		fio_head = 0; osd_head = 0;
`ifdef MISTER_OCRAM_SECTOR_SLOT
		sec_head = 0; x_req = 1'b0; x_reset = 1'b0;
`endif
`ifdef OCRAM_TB_MNT
		mnt_head = 0; mc_rd = 2'd0; mc_wr = 2'd0;
`endif
		start_session(0, 0, 0, nonce, ok);
		le_bind;
		repeat (60 << POLLC) @(posedge clk);
		e_drain;
		repeat (8 << POLLC) @(posedge clk);
		le_zero;
	end
endtask
task automatic le_until_rp(input integer n, input integer us, output integer ok1);   // n REPLYs published
	integer t;
	begin t = 0; while (rp_published < n && t < us * 100) begin @(posedge clk); t = t + 1; end ok1 = rp_published >= n; end
endtask
task automatic le_until_ev(input integer n, input integer us, output integer ok1);   // n events published
	integer t;
	begin t = 0; while (evd_published < n && t < us * 100) begin @(posedge clk); t = t + 1; end ok1 = evd_published >= n; end
endtask
task automatic le_until_taken(input integer nr, input integer ne, input integer us, output integer ok1);
	integer t;
	begin
		t = 0; while ((rp_n < nr || evd_n < ne) && t < us * 100) begin @(posedge clk); t = t + 1; end
		ok1 = rp_n >= nr && evd_n >= ne;
	end
endtask

// The other rings while ring 1 waits: an OSD row; with their tiers a disc frame and a mount block published ahead of
// their request, so that neither needs a REQUEST's room
integer le_k = 0;
task le_others(input string what);
	integer ok1, f0;
	begin
		le_k = le_k + 1;
		make_row(3); osd_publish_row(3); osd_publish;
		osd_wait_tail(osd_head[15:0], 2000, ok1);
		check({what, ": the OSD ring is served"}, ok1, 1);
`ifdef MISTER_OCRAM_SECTOR_SLOT
		sec_frame(32'd2200 + le_k, 0); sec_publish; f0 = c_frames;
		core_ask(32'd2200 + le_k);
		core_wait(f0, 5000, ok1);
		core_drop;
		check({what, ": the SECTOR ring is served"}, ok1, 1);
`endif
`ifdef OCRAM_TB_MNT
		mnt_frame(MK, 0, 32'd3300 + le_k, 0); mnt_publish; f0 = mc_frames(MK);
		mc_ask(MK, 0, 32'd3300 + le_k, 0);
		mc_wait(MK, f0, 5000, ok1);
		check({what, ": the mount ring is served"}, ok1, 1);
`endif
	end
endtask

// LE1. captures of 1-259 link words and plain frames back to back, among one of each event at a time
localparam integer LE_NF = 48;
reg  [15:0] pl_salt [0:LE_NF-1];
integer     pl_n [0:LE_NF-1];
reg         pl_cap [0:LE_NF-1];
reg   [3:0] pl_tag [0:LE_NF-1];
reg [127:0] es_v [0:255];
reg   [7:0] ei_v [0:255], eu_v [0:255], er_p [0:255];
reg  [15:0] er_v [0:255];
integer     es_n = 0, ei_n = 0, eu_n = 0, er_n = 0;
reg         le_done = 1'b0;
task le_rumble(input [2:0] pad, input [15:0] lv);
	begin
		@(negedge clk_sys);
		case (pad) 0: e_r0 = lv; 1: e_r1 = lv; 2: e_r2 = lv; 3: e_r3 = lv; 4: e_r4 = lv; default: e_r5 = lv; endcase
	end
endtask
function [15:0] le_level(input [2:0] pad);
	case (pad) 0: le_level = e_r0; 1: le_level = e_r1; 2: le_level = e_r2; 3: le_level = e_r3; 4: le_level = e_r4;
		default: le_level = e_r5; endcase
endfunction
task automatic le_wait_kind(input [7:0] kind, input integer n);
	integer t;
	begin t = 0; while (le_cnt(kind) < n && t < 40000) begin repeat (10) @(posedge clk); t = t + 1; end end
endtask
task le_case1;
	integer i, j, q, nc, bad, ok1, z, z6, k6, m;
	begin
		$display("-- LE1: %0d frames back to back, captures and plain, among STATUS, INFO, UPLOAD and RUMBLE causes", LE_NF);
		le_session(16'h0B01, seed0 & 1);
		pr_bad = 0; pr_both = 0;
		es_n = 0; ei_n = 0; eu_n = 0; er_n = 0; le_done = 0; nc = 0;
		for (i = 0; i < LE_NF; i = i + 1) begin
			pl_salt[i] = $random(seed); pl_tag[i] = $random(seed);
			pl_cap[i] = (i % 4) != 3;
			z = $random(seed) & 32'h7FFF_FFFF;
			pl_n[i] = !pl_cap[i] ? 2 + z % 39 : (i % 3 == 0) ? 259 : (i % 3 == 1) ? 1 + z % 12 : 2 + z % 258;
			if (!pl_cap[i]) pl_tag[i] = 4'd0;
			if (pl_cap[i]) nc = nc + 1;
		end
		hd_gap = 2000; hd_on = 1'b1;
		fork
			begin : frames
				integer a;
				for (a = 0; a < LE_NF; a = a + 1) le_frame(pl_cap[a], pl_salt[a], pl_n[a], pl_tag[a]);
				le_until_rp(nc, 20000, ok1);
				le_done = 1'b1;
			end
			while (!le_done && es_n < 256) begin
				es_v[es_n] = {$random(seed), $random(seed), $random(seed), $random(seed)};
				es_n = es_n + 1; e_status(es_v[es_n - 1]); le_wait_kind(8'h20, es_n);
			end
			while (!le_done && ei_n < 256) begin
				ei_v[ei_n] = ($random(seed) & 8'h7F) + 8'd1;
				ei_n = ei_n + 1; e_info_edge(ei_v[ei_n - 1]); le_wait_kind(8'h28, ei_n);
			end
			while (!le_done && eu_n < 256) begin
				eu_v[eu_n] = $random(seed);
				eu_n = eu_n + 1; e_upload_edge(eu_v[eu_n - 1]); le_wait_kind(8'h29, eu_n);
			end
			while (!le_done && er_n < 250) begin
				z6 = $random(seed) & 32'h7FFF_FFFF;             // one to six pads at once
				for (k6 = 0; k6 <= z6 % 6; k6 = k6 + 1) begin
					er_p[er_n] = (z6 / 6 + k6) % 6;
					er_v[er_n] = le_level(er_p[er_n][2:0]) ^ (16'd1 + ($random(seed) & 16'h7FFF));
					er_n = er_n + 1; le_rumble(er_p[er_n - 1][2:0], er_v[er_n - 1]);
				end
				le_wait_kind(8'h2A, er_n);
			end
		join
		le_until_taken(nc, es_n + ei_n + eu_n + er_n, 5000, ok1);
		repeat (60 << POLLC) @(posedge clk);
		check("LE1: one REPLY a capture frame", rp_n, nc);
		check("LE1: one record a cause", evd_n, es_n + ei_n + eu_n + er_n);
		$display("MEASURE LE1: %0d REPLYs, %0d STATUS, %0d INFO, %0d UPLOAD, %0d RUMBLE; %0d REPLYs opened with an event owed",
		         rp_n, es_n, ei_n, eu_n, er_n, pr_both);
		q = 0;
		for (i = 0; i < LE_NF; i = i + 1) begin
			le_log(i, pl_cap[i], pl_salt[i], pl_n[i], $sformatf("LE1 frame %0d", i));
			if (pl_cap[i]) begin le_reply(q, pl_salt[i], pl_n[i], pl_tag[i], $sformatf("LE1 capture %0d", q)); q = q + 1; end
		end
		bad = 0;
		for (i = 0; i < es_n; i = i + 1) begin
			j = le_nth(8'h20, 0, 0, i);
			if ({e_word(j, 3), e_word(j, 2), e_word(j, 1), e_word(j, 0)} !== es_v[i]) bad = bad + 1;
		end
		check("LE1: each STATUS whole, in order", bad, 0);
		bad = 0;
		for (i = 0; i < ei_n; i = i + 1) begin
			j = le_nth(8'h28, 0, 0, i); if (j < 0 || evd_ka[j][7:0] !== ei_v[i]) bad = bad + 1;
		end
		check("LE1: each INFO, in order", bad, 0);
		bad = 0;
		for (i = 0; i < eu_n; i = i + 1) begin
			j = le_nth(8'h29, 0, 0, i); if (j < 0 || evd_ka[j][7:0] !== eu_v[i]) bad = bad + 1;
		end
		check("LE1: each UPLOAD, in order", bad, 0);
		bad = 0;
		for (k6 = 0; k6 < 6; k6 = k6 + 1) begin
			m = 0;
			for (i = 0; i < er_n; i = i + 1) if (er_p[i] == k6) begin
				j = le_nth(8'h2A, k6[7:0], 1, m); m = m + 1;
				if (j < 0 || e_word(j, 0) !== {16'd0, er_v[i]}) bad = bad + 1;
			end
		end
		check("LE1: each RUMBLE, in its pad's order", bad, 0);
		check("LE1: a REPLY that could open went before the events", pr_bad, 0);
`ifndef LW_TB_CDC
		check("LE1: REPLYs and events contended", pr_both >= 1, 1);     // seldom, and not under every crossing delay
`endif
		hd_on = 1'b0;
	end
endtask

// LE2. the host stops reading: 15 captures of 259 link words fill 1,965 words; the 16th waits, the frames behind it too
localparam integer LE_BIG = 259;
localparam integer LE_FIT = EVT_WORDS / (1 + (LE_BIG + 1) / 2);
task le_case2;
	integer i, ok1, tg, e0, l0, np;
	reg [15:0] lv;
	begin
		$display("-- LE2: the host stops reading: %0d captures of %0d link words fit, the next waits", LE_FIT, LE_BIG);
		le_session(16'h0B02, 1);
		fork
			begin : feed
				integer a;
				for (a = 0; a < LE_FIT + 3; a = a + 1) le_frame(1'b1, 16'h2000 + a, LE_BIG, a[3:0]);
				le_frame(1'b0, 16'h2100, 40, 4'd0);
				le_frame(1'b1, 16'h2101, 9, 4'd5);
			end
		join_none
		le_until_rp(LE_FIT, 20000, ok1);
		check("LE2: the captures that fit are published", ok1, 1);
		repeat (60 << POLLC) @(posedge clk);
		check("LE2: the next is held: no REPLY", rp_published, LE_FIT);
		check("LE2: nor is it played, nor a frame behind it", lg_n, LE_FIT);
		check("LE2: ring 1's tail is at it", mem[C_IDX1 >> 2], LE_FIT * (1 + le_len(LE_BIG)));
		check("LE2: the EVT ring's free words", dut.w_free, EVT_WORDS - LE_FIT * (1 + le_len(LE_BIG)));
		le_others("LE2 held");
		// the nine causes at once, 19 words, beside the held frame
		e0 = evd_published; np = 0;
		e_status({$random(seed), $random(seed), $random(seed), $random(seed)});
		e_info_edge(8'h11); e_upload_edge(8'h22);
		for (i = 0; i < 6; i = i + 1) le_rumble(i[2:0], 16'h0100 + i[15:0]);
		le_until_ev(e0 + 9, 3000, ok1);
		check("LE2: STATUS, INFO, UPLOAD and six RUMBLEs are posted beside it", ok1, 1);
		np = 9;
		// levels until nothing fits
		tg = 0;
		while (dut.w_free >= 16'd2 && tg < 100) begin
			tg = tg + 1; e0 = evd_published; lv = 16'h1000 + tg[15:0];
			le_rumble(3'd0, lv); le_until_ev(e0 + 1, 3000, ok1);
			repeat (2 << POLLC) @(posedge clk);             // the head's store is done, the free words follow
			if (!ok1) tg = 1000;
		end
		check("LE2: RUMBLEs are posted until no word is free", tg < 100, 1);
		if (dut.w_free == 16'd1) begin e_info_edge(8'h33); le_until_ev(evd_published + 1, 3000, ok1); np = np + 1; end
		check("LE2: the EVT ring is full", dut.w_free, 0);
		e0 = evd_published; l0 = lg_n;
		e_info_edge(8'h44); le_rumble(3'd1, 16'h7777);
		repeat (60 << POLLC) @(posedge clk);
		check("LE2: full: no event is posted", evd_published, e0);
		check("LE2: full: no frame plays", {rp_published[15:0], lg_n[15:0]}, {LE_FIT[15:0], l0[15:0]});
		le_others("LE2 full");
		check("LE2: no ring has stopped", {mem[C_STATE >> 2][15:8]}, 0);
		check("LE2: the host's tail is where it was", mem[H_IDX3 >> 2][15:0], host_tail);
		// the host reads again
		hd_gap = 300; hd_on = 1'b1;
		le_until_taken(LE_FIT + 4, np + tg + 2, 20000, ok1);
		repeat (60 << POLLC) @(posedge clk);
		check("LE2: then every REPLY comes", rp_n, LE_FIT + 4);
		check("LE2: and every event", evd_n, np + tg + 2);
		for (i = 0; i < LE_FIT + 3; i = i + 1) begin
			le_log(i, 1'b1, 16'h2000 + i, LE_BIG, $sformatf("LE2 capture %0d", i));
			le_reply(i, 16'h2000 + i, LE_BIG, i[3:0], $sformatf("LE2 capture %0d", i));
		end
		le_log(LE_FIT + 3, 1'b0, 16'h2100, 40, "LE2 the plain frame behind");
		le_log(LE_FIT + 4, 1'b1, 16'h2101, 9, "LE2 the capture behind it");
		le_reply(LE_FIT + 3, 16'h2101, 9, 4'd5, "LE2 the capture behind it");
		bad = 0;
		for (i = 0; i < tg; i = i + 1) if (e_word(le_nth(8'h2A, 8'd0, 1, i + 1), 0) !== 32'h1001 + i) bad = bad + 1;
		check("LE2: pad 0's levels, in order", bad, 0);
		check("LE2: the RUMBLE that waited", e_word(le_nth(8'h2A, 8'd1, 1, 1), 0), 32'h0000_7777);
		check("LE2: the INFO that waited", e_find(0, 8'h28, 8'h44, 1) >= 0, 1);
		hd_on = 1'b0;
	end
endtask

// LE3. w captures outstanding, published or unread; the host takes everything at once, now and then, and one of each
// cause is raised between two takes. A capture that does not fit waits, so the ring never holds more than LE_FIT.
task le_window(input [15:0] nonce, input integer w, input integer total);
	integer sent, t, i, lim, np;
	begin
		le_session(nonce, 1);
		sent = 0; np = 0;
		while (rp_n < total) begin
			while (sent < total && sent - rp_n < w && fio_room(0) >= 1 + le_len(LE_BIG)) begin
				le_frame(1'b1, 16'h3000 + sent, LE_BIG, sent[3:0]); sent = sent + 1;
			end
			np = np + 1;
			e_status({$random(seed), $random(seed), $random(seed), np[31:0]});
			e_info_edge(8'h01 + np[6:0]); e_upload_edge(np[7:0]);
			for (i = 0; i < 6; i = i + 1) le_rumble(i[2:0], le_level(i[2:0]) + 16'd1);
			// to the end of what fits, or a random part of it
			lim = (np % 2) ? 400000 : 20000 + ($random(seed) & 32'h7FFF_FFFF) % 60000;
			t = 0;
			while (t < lim && !(rp_published == total) && !(u_osd.rd.cap_held || rp_published == sent)) begin @(posedge clk); t = t + 1; end
			le_until_ev(np * 9, 5000, ok);
			repeat (4 << POLLC) @(posedge clk);
			e_drain;
			repeat (4 << POLLC) @(posedge clk);
		end
		$display("MEASURE LE3: %0d outstanding: at least %0d words free for events", w, free_min);
		check($sformatf("LE3: %0d outstanding: every REPLY", w), rp_n, total);
		check($sformatf("LE3: %0d outstanding: every event", w), evd_n, 9 * np);
		check($sformatf("LE3: %0d outstanding: no event lacked room", w), ev_noroom, 0);
		check($sformatf("LE3: %0d outstanding: the captures leave 83 words, one set of causes takes 19", w), free_min >= 64, 1);
		for (i = 0; i < total; i = i + 1) le_reply(i, 16'h3000 + i, LE_BIG, i[3:0], $sformatf("LE3 capture %0d", i));
	end
endtask
integer    le_inf_r = 0, le_bur_r = 0;
real       le_inf_t = 0.0, le_bur_t = 0.0;
task le_case3;
	begin
		$display("-- LE3: %0d, then %0d captures of %0d link words outstanding", LE_FIT, LE_FIT + 5, LE_BIG);
		le_window(16'h0B03, LE_FIT, 2 * LE_FIT);
		le_window(16'h0B04, LE_FIT + 5, 2 * LE_FIT + 10);
	end
endtask

// LE6. the hold-off: one event, then nine at once, raised into back-to-back captures
task le_case6;
	integer k, r0, e0, ok1;
	real t0, tc;
	begin
		$display("-- LE6: an INFO, then nine causes at once, into back-to-back captures of %0d link words", LE_BIG);
		le_session(16'h0B05, 2);
		hd_gap = 40; hd_on = 1'b1; le_done = 1'b0;
		le_inf_r = 0; le_bur_r = 0; le_inf_t = 0.0; le_bur_t = 0.0;
		fork
			begin : stream
				integer a;
				a = 0;
				while (!le_done) begin le_frame(1'b1, 16'h4000 + a, LE_BIG, 4'd0); a = a + 1; while (a - rp_n > 4) @(posedge clk); end
			end
			begin
				le_until_rp(2, 5000, ok1); r0 = rp_published; t0 = $realtime;
				le_until_rp(r0 + 1, 5000, ok1); t0 = $realtime;
				le_until_rp(r0 + 9, 5000, ok1); tc = ($realtime - t0) / 8000.0;
				for (k = 0; k < 12 && le_inf_r < 1000; k = k + 1) begin
					repeat (($random(seed) & 32'h7FFF_FFFF) % 12000) @(posedge clk);
					r0 = rp_published; e0 = evd_published; t0 = $realtime;
					e_info_edge(8'h01 + k[7:0]);
					le_until_ev(e0 + 1, 5000, ok1);
					if (!ok1) le_inf_r = 1000;
					if (rp_published - r0 > le_inf_r) le_inf_r = rp_published - r0;
					if ($realtime - t0 > le_inf_t) le_inf_t = $realtime - t0;
				end
				for (k = 0; k < 4 && le_inf_r < 1000 && le_bur_r < 1000; k = k + 1) begin
					repeat (($random(seed) & 32'h7FFF_FFFF) % 12000) @(posedge clk);
					r0 = rp_published; e0 = evd_published; t0 = $realtime;
					@(negedge clk_sys);
					e_info = 8'h70 + k[7:0]; e_ireq = 1'b1; e_uidx = k[7:0]; e_ureq = 1'b1; e_sin = {4{$random(seed)}}; e_sset = 1'b1;
					e_r0 = e_r0 + 1; e_r1 = e_r1 + 1; e_r2 = e_r2 + 1; e_r3 = e_r3 + 1; e_r4 = e_r4 + 1; e_r5 = e_r5 + 1;
					repeat (3) @(negedge clk_sys); e_ireq = 1'b0; e_ureq = 1'b0; e_sset = 1'b0;
					le_until_ev(e0 + 9, 5000, ok1);
					if (!ok1) le_bur_r = 1000;
					if (rp_published - r0 > le_bur_r) le_bur_r = rp_published - r0;
					if ($realtime - t0 > le_bur_t) le_bur_t = $realtime - t0;
				end
				le_done = 1'b1;
			end
		join
		$display("MEASURE LE6: a capture of %0d link words every %0.1f us (clk_sys half period %0.3f ns, gap %0d)", LE_BIG, tc, SYS_HP, FGAP);
		$display("MEASURE LE6: one INFO held off by at most %0d REPLYs, %0.1f us", le_inf_r, le_inf_t / 1000.0);
		$display("MEASURE LE6: nine records (STATUS, INFO, UPLOAD, six RUMBLEs) raised together: the last behind at most %0d REPLYs, %0.1f us",
		         le_bur_r, le_bur_t / 1000.0);
		check("LE6: one event waits for at most two REPLYs", le_inf_r <= 2, 1);
		check("LE6: nine for at most ten", le_bur_r <= 10, 1);
		repeat (200 << POLLC) @(posedge clk);
		hd_on = 1'b0;
	end
endtask

// LE7. room for exactly the REPLY, taken by an event record already open: the walker gives the frame back and serves
// the other rings; the REPLY comes once there is room again
integer cap_back = 0;
always @(posedge clk) if (u_osd.rd.wst == 4'd15 && !p_start && !u_osd.rd.cap_room) cap_back = cap_back + 1;
task le_case7;
	integer i, j, h, need, ok1;
	begin
		$display("-- LE7: an event takes the room a waiting capture had just been given");
		le_session(16'h0B40, 1);
		need = 1 + le_len(LE_BIG);
		cap_back = 0;
		for (i = 0; i < 6; i = i + 1) begin
			le_zero;
			h = mem[C_IDX3 >> 2];
			mem[H_IDX3 >> 2] = {16'd0, h[15:0] - EVT_WORDS[15:0]};              // no word free
			repeat (4 << POLLC) @(posedge clk);
			le_frame(1'b1, 16'h7000 + i, LE_BIG, i[3:0]);
			e_status({$random(seed), $random(seed), $random(seed), $random(seed)});
			repeat ((4 << POLLC) + ($random(seed) & 32'h3FF)) @(posedge clk);
			check("LE7: nothing is posted with no word free", rp_published + evd_published, 0);
			mem[H_IDX3 >> 2] = {16'd0, h[15:0] - EVT_WORDS[15:0] + need[15:0]};  // exactly the REPLY's words
			le_until_ev(1, 3000, ok1);                       // the STATUS, open while the frame's header is read
			for (j = 0; j < 6; j = j + 1) le_rumble(j[2:0], le_level(j[2:0]) + 16'd1);
			le_until_ev(7, 3000, ok1);
			repeat (8 << POLLC) @(posedge clk);
			check("LE7: the events are posted", evd_published, 7);
			check("LE7: the capture waits", {rp_published[15:0], lg_n[15:0]}, 0);
			le_others("LE7");
			mem[H_IDX3 >> 2] = {16'd0, host_tail};
			hd_gap = 300; hd_on = 1'b1;
			le_until_taken(1, 7, 5000, ok1);
			hd_on = 1'b0;
			repeat (4 << POLLC) @(posedge clk);
			check("LE7: then its REPLY comes", rp_n, 1);
			le_reply(0, 16'h7000 + i, LE_BIG, i[3:0], "LE7");
		end
		// beside the SECTOR tier the walker reads two more heads first, and the STATUS may be over by then
		if (!SEC_B) check("LE7: the walker gave a frame back", cap_back >= 1, 1);
	end
endtask

// A poll of H_HELLO held on the bus until a reply word waits behind it: the session ends with that word in the walker
task le_word_waits(output integer ok1);
	integer t, w;
	begin
		ok1 = 0; t = 0; w = 0; hold_r = 1;
		while (!ok1 && t < 200000) begin
			@(posedge clk); t = t + 1;
			if (arvalid && araddr[15:0] == H_HELLO && w < 600) begin
				w = w + 1; ok1 = u_osd.rd.p_have && u_osd.rd.cap_q;
			end
			else if (arvalid) begin hold_r = 0; while (arvalid) @(posedge clk); hold_r = 1; w = 0; end
		end
	end
endtask

// LE4. RUN falling, an HPS reset and H_HELLO = 0 while a capture is held (st 0) and while one plays (st 1)
task le_case4;
	integer kd, st, i, t, ok1, hx, rpub, need, r0;
	reg [31:0] v1;
	reg [127:0] s1;
	string nm;
	begin
		for (kd = 0; kd < 3; kd = kd + 1) for (st = 0; st < 2; st = st + 1) begin
			case (kd) 0: nm = "LE4 RUN falls"; 1: nm = "LE4 an HPS reset"; default: nm = "LE4 H_HELLO = 0"; endcase
			if (st) nm = {nm, ", a capture playing"}; else nm = {nm, ", a capture held"};
			$display("-- %s", nm);
			le_session(16'h0B10 + kd * 2 + st, 1);
			le_frame(1'b1, 16'h5000, 21, 4'd1);              // a whole one before it
			le_until_rp(1, 3000, ok1);
			repeat (8 << POLLC) @(posedge clk); e_drain; repeat (2 << POLLC) @(posedge clk);
			le_zero;
			hx = mem[C_IDX3 >> 2];
			if (st == 0) begin
				mem[H_IDX3 >> 2] = {16'd0, hx[15:0] - 16'd2040};   // 8 words free
				repeat (8 << POLLC) @(posedge clk);
				le_frame(1'b1, 16'h5001, LE_BIG, 4'd2);
				t = 0; while (!u_osd.rd.cap_held && t < 400000) begin @(posedge clk); t = t + 1; end
				check({nm, ": it is held"}, t < 400000, 1);
				repeat (($random(seed) & 32'h7FFF_FFFF) % 3000) @(posedge clk);
			end
			else begin
				need = 1 + ($random(seed) & 32'h7FFF_FFFF) % 90;
				le_frame(1'b1, 16'h5001, LE_BIG, 4'd2);
				t = 0; while (rp_takes < need && t < 2000000) begin @(posedge clk); t = t + 1; end
				check({nm, ": it is playing"}, t < 2000000 && dut.w_act, 1);
				repeat (($random(seed) & 32'h7FFF_FFFF) % 60) @(posedge clk);
			end
			if (st && kd != 1) begin
				le_word_waits(ok1);
				check({nm, ": a reply word waits for the EVT ring"}, ok1, 1);
			end
			rpub = rp_published;
			case (kd)
				0: begin gpo_store(GPO_IO); repeat (20) @(posedge clk); hold_r = 0; wait_stopped(2000, ok1); end
				1: begin
					hps_rst_n = 0; wait (dut.hrst_q === 1'b1); repeat (60) @(posedge clk); hps_rst_n = 1; ok1 = 1;
				end
				default: begin poke(H_HELLO, 32'd0); hold_r = 0; wait_armed(2000, ok1); end
			endcase
			check({nm, ": the session ends"}, ok1, 1);
			t = 0; while ((p_own || p_hold) && t < 200000) begin @(posedge clk); t = t + 1; end
			repeat (3000) @(posedge clk);
			check({nm, ": the player let the link go"}, {p_own, p_hold, m_sel}, 6'd0);
			check({nm, ": no REPLY is published"}, rp_published, rpub);
			check({nm, ": C_IDX[3] is the last whole record's head"}, mem[C_IDX3 >> 2], hx);
			// the next session, the ring's words left as they are
			e_r0 = 16'd0; e_r3 = 16'h3333;
			s1 = {$random(seed), $random(seed), $random(seed), $random(seed)};
			e_status(s1);
			fio_head = 0; osd_head = 0; le_zero;
			if (kd == 2) begin
				poke(H_BIND, 32'd0); poke(H_SECTOR, 32'd0); poke(H_IDX1, 32'd0); poke(H_IDX2, 32'd0); store_tail(16'd0);
				poke(H_HELLO, {16'h4F43, 16'h0B20});
				wait_echo(16'h0B20, 2000, ok1);
				check({nm, ": the next hello"}, ok1, 1);
			end
			else start_session(0, 0, 0, 16'h0B20 + kd, ok);
			peek(C_STATE, v1);
			check({nm, ": C_STATE bits 17 (ring 1 cut) and 19 (EVT cut)"}, {v1[19], v1[17]}, st ? 2'b11 : 2'b00);
			le_bind;
			r0 = LE_BIG;
			le_frame(1'b0, 16'h5010, 11, 4'd0);
			le_frame(1'b1, 16'h5011, r0, 4'd9);
			le_frame(1'b1, 16'h5012, 6, 4'd10);
			hd_gap = 200; hd_on = 1'b1;
			le_until_taken(2, 2, 5000, ok1);
			if (!ok1) le_stuck(nm);
			repeat (60 << POLLC) @(posedge clk);
			hd_on = 1'b0;
			check({nm, ": the next session's REPLYs, no more"}, rp_n, 2);
			le_log(0, 1'b0, 16'h5010, 11, {nm, ": its first frame"});
			le_reply(0, 16'h5011, r0, 4'd9, {nm, ": its first capture"});
			le_reply(1, 16'h5012, 6, 4'd10, {nm, ": its second"});
			check({nm, ": its events: STATUS and pad 3"}, evd_n, 2);
			i = le_nth(8'h20, 0, 0, 0);
			check({nm, ": the STATUS standing"}, {e_word(i, 3), e_word(i, 2), e_word(i, 1), e_word(i, 0)} !== s1, 0);
			check({nm, ": pad 3's level"}, e_word(le_nth(8'h2A, 8'd3, 1, 0), 0), 32'h0000_3333);
		end
	end
endtask

// LE5. the longest frames: a CD sector's 1,180 link words, the ring less one word, a capture's 1,020 ring words
task le_case5;
	integer i, n, ok1, l0, r0, t0;
	begin
		$display("-- LE5: frame lengths: 1,180 link words; a plain frame to the ring less its header; a capture to 1,020 ring words");
		le_session(16'h0B30, 1);
		hd_gap = 200; hd_on = 1'b1;
		for (i = 0; i < 3; i = i + 1) begin
			n = (i == 0) ? 1180 : (i == 1) ? 1179 : 2 * (FIO_WORDS - 1) - (seed0 & 1);     // the longest, odd or even
			l0 = lg_n;
			le_frame(1'b0, 16'h6000 + i, n, 4'd0);
			fio_wait_played(9000, ok1);
			if (!ok1) le_stuck("LE5");
			repeat (40) @(posedge clk_sys);
			check($sformatf("LE5: a plain frame of %0d link words (%0d ring words): C_IDX[1]", n, le_len(n)), ok1, 1);
			le_log(l0, 1'b0, 16'h6000 + i, n, $sformatf("LE5: a plain frame of %0d", n));
		end
		for (i = 0; i < 4; i = i + 1) begin
			n = (i == 0) ? 1180 : (i == 1) ? 1179 : (i == 2) ? 2040 : 2039;
			l0 = lg_n; r0 = rp_n;
			le_frame(1'b1, 16'h6100 + i, n, 4'd3);
			le_until_taken(r0 + 1, 0, 20000, ok1);
			le_log(l0, 1'b1, 16'h6100 + i, n, $sformatf("LE5: a capture of %0d", n));
			le_reply(r0, 16'h6100 + i, n, 4'd3, $sformatf("LE5: a capture of %0d", n));
		end
		l0 = lg_n; r0 = rp_n;
		le_frame(1'b1, 16'h6200, 2041, 4'd3);
		le_frame(1'b1, 16'h6201, 2042, 4'd3);
		le_frame(1'b0, 16'h6202, 5, 4'd0);
		fio_wait_played(20000, ok1);
		repeat (60 << POLLC) @(posedge clk);
		check("LE5: captures of 1,021 ring words are passed over", ok1, 1);
		check("LE5: with no REPLY", rp_n, r0);
		check("LE5: only the frame behind them plays", lg_n, l0 + 1);
		le_log(l0, 1'b0, 16'h6202, 5, "LE5: the frame behind them");
		check("LE5: and no fault", mem[C_STATE >> 2][9], 0);
		// a record the size of the ring needs a head one word past it: a host defect
		poke(H_IDX1, {16'd0, fio_head[15:0] + FIO_WORDS[15:0] + 16'd1});
		t0 = 0; while (mem[C_STATE >> 2][9] !== 1'b1 && t0 < 400000) begin @(posedge clk); t0 = t0 + 1; end
		check("LE5: a head past the ring's size stops ring 1 (C_STATE bit 9)", mem[C_STATE >> 2][9], 1);
		hd_on = 1'b0;
	end
endtask

// LE8. C_IDX[1] past a capture means its REPLY is published: under three bus latencies, with the EVT line's re-reads and
// events between, and with the last payload store answered SLVERR once or three times
integer hv_n = 0, hv_bad = 0;             // the host's view: C_IDX[1] past a frame, C_IDX[3] at its REPLY's end
task le_case8;
	integer i, j, n, r0, ok1, want, inj, evs;
	begin
		$display("-- LE8: the REPLY's head store before ring 1's tail store, a failed last payload store included");
		for (j = 0; j < 3; j = j + 1) begin
			le_session(16'h0B50 + j, j);
			if (j != 1) poke(H_LINE, 32'd8);
			repeat (4 << POLLC) @(posedge clk);
			evs = 0;
			for (i = 0; i < 16; i = i + 1) begin
				n = (i < 2) ? 1 + i : 1 + ($random(seed) & 32'h7FFF_FFFF) % ((i % 5 == 4) ? 259 : 40);
				inj = (i % 4 == 1) ? 1 : (i % 4 == 3) ? 3 : 0;
				r0 = rp_n; want = (pub_words + 1 + le_len(n)) & 16'hFFFF;
				if (inj != 0) begin
					inj_wr_addr = EVT_BASE + (((pub_words + le_len(n)) & (EVT_WORDS - 1)) << 2);
					inj_wr_cnt = inj; inj_wr_en = 1;
				end
				ok1 = rp_takes;
				le_frame(1'b1, 16'h8000 + 256 * j + i, n, i[3:0]);
				if (i % 3 == 0) begin                       // an event raised while the REPLY is open waits behind it
					while (rp_takes == ok1) @(posedge clk);
					le_rumble(3'd2, le_level(3'd2) + 16'd1); evs = evs + 1;
				end
				fio_wait_played(3000, ok1);
				if (ord_bad != 0) check("LE8: a tail store before its REPLY's head store", ord_bad, 0);
				if (!ok1) le_stuck("LE8");
				hv_n = hv_n + 1;
				if (!ok1 || ((mem[C_IDX3 >> 2] - want) & 16'h8000) != 0) hv_bad = hv_bad + 1;
				le_until_ev(evs, 3000, ok1);
				check($sformatf("LE8: capture %0d.%0d, %0d SLVERRs on its last payload word: all answered", j, i, inj), inj_wr_en, 0);
				repeat (2 << POLLC) @(posedge clk);
				e_drain;
				le_reply(r0, 16'h8000 + 256 * j + i, n, i[3:0], $sformatf("LE8 capture %0d.%0d", j, i));
			end
			check("LE8: the events between them", evd_n, evs);
			poke(H_LINE, 32'd0);
		end
		check("LE8: C_IDX[3] had the REPLY whenever C_IDX[1] had passed its frame", hv_bad, 0);
		check("LE8: no tail store before its REPLY's head store", ord_bad, 0);
		check("LE8: REPLYs whose last payload store was made again", ord_retry, 24);
	end
endtask

// LE9. the head store answered SLVERR: the REPLY shows with the next head store (kd 0 a capture's, 1 an event's, 2 after
// two failures), or a hello drops it (3)
task le_case9;
	integer kd, ok1, hx, f0, len;
	string nm;
	begin
		$display("-- LE9: a REPLY's head store answered SLVERR: late, behind the next head store, or never");
		for (kd = 0; kd < 4; kd = kd + 1) begin
			nm = $sformatf("LE9.%0d", kd); len = le_len(21);
			le_session(16'h0B60 + kd, 1);
			hx = mem[C_IDX3 >> 2][15:0]; f0 = ord_fail;
			inj_wr_addr = C_IDX3; inj_wr_cnt = (kd == 2) ? 2 : 1; inj_wr_en = 1;
			le_frame(1'b1, 16'h9000 + kd, 21, 4'd3);
			fio_wait_played(5000, ok1);
			if (!ok1) le_stuck({nm, ": the head store failed"});
			check({nm, ": the head store was answered SLVERR and passed"}, ord_fail - f0, 1);
			repeat (60 << POLLC) @(posedge clk);
			check({nm, ": C_IDX[3] stays old, nothing retries it"}, mem[C_IDX3 >> 2][15:0], hx);
			check({nm, ": the fabric's own head has moved"}, dut.w_head, hx + 1 + len);
			e_drain;
			check({nm, ": the host finds no REPLY"}, rp_n, 0);
			if (kd == 2) begin
				le_frame(1'b1, 16'h9100, 8, 4'd4); fio_wait_played(5000, ok1);
				repeat (8 << POLLC) @(posedge clk);
				check({nm, ": a second failure hides that REPLY too"}, {mem[C_IDX3 >> 2][15:0], inj_wr_en}, {hx[15:0], 1'b0});
				check({nm, ": both passed"}, ord_fail - f0, 2);
			end
			if (kd == 0 || kd == 2) begin
				le_frame(1'b1, 16'h9200, 33, 4'd5); fio_wait_played(5000, ok1);
				e_drain;
				check({nm, ": the next REPLY brings the late ones"}, rp_n, 2 + (kd == 2));
				le_reply(0, 16'h9000 + kd, 21, 4'd3, {nm, ": the late one, first and whole"});
				if (kd == 2) le_reply(1, 16'h9100, 8, 4'd4, {nm, ": the second late one"});
				le_reply(1 + (kd == 2), 16'h9200, 33, 4'd5, {nm, ": then its own"});
			end
			else if (kd == 1) begin
				le_rumble(3'd4, 16'h4444); le_until_ev(1, 3000, ok1);
				repeat (4 << POLLC) @(posedge clk);
				e_drain;
				check({nm, ": an event's head store brings it"}, {rp_n[15:0], evd_n[15:0]}, {16'd1, 16'd1});
				le_reply(0, 16'h9000 + kd, 21, 4'd3, {nm, ": the late one"});
			end
			else begin
				poke(H_HELLO, 32'd0); wait_armed(2000, ok1);
				poke(H_BIND, 32'd0); poke(H_SECTOR, 32'd0);
				poke(H_IDX1, 32'd0); poke(H_IDX2, 32'd0); store_tail(16'd0);
				fio_head = 0; osd_head = 0; le_zero;
				poke(H_HELLO, {16'h4F43, 16'h0B6F}); wait_echo(16'h0B6F, 2000, ok1);
				check({nm, ": the next hello"}, ok1, 1);
				le_frame(1'b1, 16'h9300, 12, 4'd6); fio_wait_played(5000, ok1);
				e_drain;
				check({nm, ": the ended session's REPLY never shows"}, rp_n, 1);
				le_reply(0, 16'h9300, 12, 4'd6, {nm, ": the new session's own"});
			end
		end
	end
endtask

// LE10. the EVT ring stops on a fault with a capture playing (kd 0-2: at a random word, in its first words, before its
// head's store), before one is published (3), and with one held for room (4)
task le_case10;
	integer kd, n, t, r0, l0, a0, b0, s0, ok1, need, hx;
	string nm;
	begin
		$display("-- LE10: the EVT ring stopped by a fault: a playing capture ends with no REPLY, a later one holds ring 1");
		for (kd = 0; kd < 5; kd = kd + 1) begin
			nm = $sformatf("LE10.%0d", kd);
			le_session(16'h0B70 + kd, 1);
			hx = mem[C_IDX3 >> 2][15:0]; r0 = rp_published; s0 = ord_stop; l0 = lg_n; a0 = fio_head; n = LE_BIG;
			if (kd == 2) begin                          // the last word's store outlasts a poll period: the polls go next
				stall_wd = {16'd0, x62_f(16'hA000 + kd, n - 1)}; stall_n = 3000; stall_w_en = 1'b1;
			end
			if (kd < 3) begin
				le_frame(1'b1, 16'hA000 + kd, n, 4'd1);
				need = (kd == 0) ? 20 + ($random(seed) & 32'h7FFF_FFFF) % 80 : (kd == 1) ? 1 : le_len(n);
				t = 0; while (rp_takes < need && t < 2000000) begin @(posedge clk); t = t + 1; end
				check({nm, ": the capture is playing"}, t < 2000000, 1);
			end
			else if (kd == 4) begin
				mem[H_IDX3 >> 2] = {16'd0, hx[15:0] - 16'd2040};
				repeat (8 << POLLC) @(posedge clk);
				le_frame(1'b1, 16'hA000 + kd, n, 4'd1);
				t = 0; while (!u_osd.rd.cap_held && t < 400000) begin @(posedge clk); t = t + 1; end
				check({nm, ": the capture is held for room"}, t < 400000, 1);
			end
			mem[H_IDX3 >> 2] = {16'd0, hx[15:0] + 16'd900};
			t = 0; while (mem[C_STATE >> 2][11] !== 1'b1 && t < 400000) begin @(posedge clk); t = t + 1; end
			check({nm, ": C_STATE bit 11"}, t < 400000, 1);
			if (kd < 3) begin
				fio_wait_played(3000, ok1);
				if (!ok1) le_stuck(nm);
				check({nm, ": C_IDX[1] passes the frame"}, ok1, 1);
				repeat (40) @(posedge clk_sys);
				le_log(l0, 1'b1, 16'hA000 + kd, n, {nm, ": the frame"});
				check({nm, ": no REPLY"}, rp_published, r0);
				if (kd == 2) check({nm, ": every payload word was stored, not the head"}, rp_takes, le_len(n));
				check({nm, ": the monitor passed it as stopped"}, ord_stop - s0, 1);
				l0 = l0 + 1;
			end
			if (kd == 3) begin                          // a plain frame ahead of the capture still plays
				le_frame(1'b0, 16'hA100, 12, 4'd0); fio_wait_played(5000, ok1);
				repeat (40) @(posedge clk_sys);
				le_log(l0, 1'b0, 16'hA100, 12, {nm, ": a plain frame ahead"}); l0 = l0 + 1;
			end
			b0 = mem[C_IDX1 >> 2];
			if (kd != 4) le_frame(1'b1, 16'hA200, 9, 4'd2);
			le_frame(1'b0, 16'hA300, 8, 4'd0);
			mem[H_IDX3 >> 2] = {16'd0, host_tail};      // the host's tail made good changes nothing
			repeat (100 << POLLC) @(posedge clk);
			check({nm, ": the next capture is held, and the plain frame behind it"}, {mem[C_IDX1 >> 2][15:0], lg_n[15:0]}, {b0[15:0], l0[15:0]});
			check({nm, ": ring 1 itself has no fault"}, mem[C_STATE >> 2][9], 0);
			check({nm, ": C_IDX[3] stands"}, mem[C_IDX3 >> 2][15:0], hx);
			make_row(3); osd_publish_row(3); osd_publish;
			osd_wait_tail(osd_head[15:0], 2000, ok1);
			if (!ok1) le_stuck({nm, ", the OSD ring too"});
			check({nm, ": the OSD ring is served"}, ok1, 1);
			// a new hello: ring 1 and the EVT ring serve again
			le_session(16'h0B78 + kd, 1);
			check({nm, ": the hello clears the fault"}, mem[C_STATE >> 2][15:8], 0);
			le_frame(1'b1, 16'hA400, 30, 4'd7); fio_wait_played(5000, ok1);
			e_drain;
			check({nm, ": the next session's capture"}, {ok1[15:0], rp_n[15:0]}, {16'd1, 16'd1});
			le_reply(0, 16'hA400, 30, 4'd7, {nm, ": the next session's"});
		end
	end
endtask

// LE11. the re-read lines against the record writer: a record starts and ends with the EVT line up over an unread one,
// or the mark line up, although no consumer asks for a turn while a capture waits
task le_hold(input string what, output integer held);  // is the link still the player's, for 1 ms on end
	integer t;
	begin
		t = 0; while (!p_own && t < 20000) begin @(posedge clk); t = t + 1; end
		t = 0; while (t < 100000 && p_own) begin @(posedge clk); t = t + 1; end
		held = t >= 100000;
	end
endtask
task le_case11;
	integer kd, ok1, held, m0, t;
	real t0;
	string nm;
	begin
		$display("-- LE11: the record writer behind the re-reads of the EVT and mark lines");
		for (kd = 0; kd < 6; kd = kd + 1) begin
			nm = $sformatf("LE11.%0d", kd);
			le_session(16'h0B80 + kd, 1);
			if (kd != 3) poke(H_LINE, 32'd8);
			repeat (4 << POLLC) @(posedge clk);
			case (kd)
				0: begin                                    // an event unread, then a capture
					le_rumble(3'd5, 16'h5555); le_until_ev(1, 1000, ok1);
					repeat (4 << POLLC) @(posedge clk);
					le_frame(1'b1, 16'hB000, LE_BIG, 4'd1);
					le_until_rp(1, 1000, ok1);
					check({nm, ": a capture plays beside an unread event"}, ok1, 1);
				end
				1: begin                                    // two captures back to back, the first REPLY unread
					le_frame(1'b1, 16'hB100, LE_BIG, 4'd1); le_frame(1'b1, 16'hB101, LE_BIG, 4'd2);
					le_until_rp(1, 1000, ok1);
					check({nm, ": the first REPLY"}, ok1, 1);
					le_hold(nm, held); m0 = lg_m;
					$display("MEASURE %s: the second capture: %0d of %0d link words strobed, the link held %0d", nm, m0, LE_BIG, held);
					check({nm, ": the player does not keep the link while the REPLY is unread"}, held, 0);
					le_until_rp(2, 100, ok1);
					check({nm, ": the second REPLY"}, ok1, 1);
				end
				2: begin                                    // a head store answered SLVERR: nothing the host can read
					inj_wr_addr = C_IDX3; inj_wr_cnt = 1; inj_wr_en = 1;
					le_frame(1'b1, 16'hB200, 21, 4'd1); fio_wait_played(1000, ok1);
					repeat (4 << POLLC) @(posedge clk);
					e_drain;
					check({nm, ": the ring reads empty"}, rp_n, 0);
					$display("MEASURE %s: the EVT line is %0d over it", nm, line_out);
					le_frame(1'b1, 16'hB201, 21, 4'd2); fio_wait_played(1000, ok1);
					e_drain;
					check({nm, ": the next capture plays and brings both REPLYs"}, {ok1[15:0], rp_n[15:0]}, {16'd1, 16'd2});
				end
				3: begin                                    // the mark line up, the EVT line off
					fio_mark(1'b1, fio_head[15:0]);
					repeat (4 << POLLC) @(posedge clk);
					check({nm, ": the mark line is up"}, mark_out, 1);
					fio_mark(1'b1, fio_head[15:0] - 16'd1);
					le_frame(1'b1, 16'hB300, 21, 4'd1);
					le_until_rp(1, 1000, ok1);
					check({nm, ": a capture plays while a reached mark stays armed"}, ok1, 1);
					fio_mark(1'b0, 16'd0);
				end
				5: begin                                    // the OSD's C_BIND store beside the EVT line's re-reads
					reset_floor; start_session(0, 0, 0, 16'h0B8F, ok);
					poke(H_BIND, 32'h0000_0100); wait_word(C_BIND, 32'h0000_0100, 3000, ok1);
					check({nm, ": the events are bound"}, ok1, 1);
					poke(H_LINE, 32'd8);
					le_rumble(3'd5, 16'h5555); le_until_ev(1, 1000, ok1);
					repeat (4 << POLLC) @(posedge clk);
					check({nm, ": the EVT line is up"}, line_out, 1);
					inj_wr_addr = C_BIND; inj_wr_cnt = 12; inj_wr_en = 1;     // and its retries
					poke(H_BIND, 32'h0000_0900); wait_word(C_BIND, 32'h0000_0900, 1000, ok1);
					check({nm, ": after 12 SLVERRs"}, inj_wr_en, 0);
					check({nm, ": the OSD binds beside an unread event"}, ok1, 1);
					// a slot lets go on clk_sys, which stands while H_SECTOR is read: the C_BIND store is then
					// owed between two polls, where no consumer asks for a turn
					if (SEC_B) for (t = 0; t < 2; t = t + 1) begin
						sys_run = 1'b0; poke(H_SECTOR, t ? 32'd0 : {29'd0, MNT_MASK, 1'b1});
						repeat (3 << POLLC) @(posedge clk);
						held = 0; while (!(dut.poll_step == 3'd4 && !dut.consumer_req) && held < 100000) begin @(posedge clk); held = held + 1; end
						lt_rw_max = 0; sys_run = 1'b1;
						wait_word(C_BIND, 32'h0000_0900 | (t ? 32'd0 : {29'd0, MNT_MASK, 1'b1}), 1000, ok1);
						check($sformatf("%s: the slots %s beside it", nm, t ? "let go" : "bind"), ok1, 1);
						check($sformatf("%s: with at most one re-read ahead of the C_BIND store", nm), lt_rw_max <= 1, 1);
					end
				end
				default: begin                              // events alone
					t0 = $realtime; le_rumble(3'd5, 16'h5555); le_until_ev(1, 1000, ok1);
					$display("MEASURE %s: a RUMBLE into an empty ring: %0.1f us", nm, ($realtime - t0) / 1000.0);
					repeat (4 << POLLC) @(posedge clk);
					t0 = $realtime;
					e_status({$random(seed), $random(seed), $random(seed), $random(seed)}); le_until_ev(2, 1000, ok1);
					$display("MEASURE %s: a STATUS behind it, unread, the line up: %0.1f us", nm, ($realtime - t0) / 1000.0);
					check({nm, ": a STATUS is posted beside an unread event"}, ok1, 1);
				end
			endcase
			hd_gap = 300; hd_on = 1'b1;                     // the host reads: does it all come
			le_until_taken((kd == 1 || kd == 2) ? 2 : (kd >= 4) ? 0 : 1, (kd == 0 || kd == 5) ? 1 : (kd == 4) ? 2 : 0, 1000, ok1);
			hd_on = 1'b0;
			check({nm, ": once the host reads on, every record has come"}, ok1, 1);
			poke(H_LINE, 32'd0);
		end
	end
endtask

// LE12. both lines up under record traffic without a pause, the host reading, at the rig's rate (kd 1) and with a tail
// of slow answers (kd 0): a store waits for a bounded time, and so does each line's own next re-read
task le_case12;
	integer kd, i, e, ok1, ok2, c0;
	string nm;
	begin
		$display("-- LE12: both lines' re-reads and the records, each bounded by the other");
		for (kd = 0; kd < 2; kd = kd + 1) begin
			nm = $sformatf("LE12.%0d", kd);
			le_session(16'h0C00 + kd, 1 + kd);
			poke(H_LINE, 32'd8); fio_mark(1'b1, fio_head[15:0]);
			repeat (4 << POLLC) @(posedge clk);
			check({nm, ": the mark line is up"}, mark_out, 1);
			le_rumble(3'd1, 16'h7000 + kd); le_until_ev(1, 1000, ok1);
			repeat (4 << POLLC) @(posedge clk);
			check({nm, ": and the EVT line"}, line_out, 1);
			lt_st = 0; lt_rw_max = 0; lt_turns_max = 0; lt_cyc_max = 0; lt_tx_max = 0;
			lt_ig_max = 0; lt_igc_max = 0; lt_mg_max = 0; lt_mgc_max = 0;
			le_done = 1'b0; hd_gap = 40; hd_on = 1'b1;
			fork
				for (i = 0; i < 24; i = i + 1) le_frame(1'b1, 16'hC000 + i, LE_BIG, i[3:0]);
				for (e = 0; e < 60; e = e + 1) begin
					le_rumble(3'd1, 16'h7100 + e); le_until_ev(e + 2, 1000, ok2);
					if (!ok2) e = 60;
				end
			join
			le_until_taken(24, 61, 4000, ok1);
			check({nm, ": 24 captures and 61 RUMBLEs have come"}, {rp_n[15:0], evd_n[15:0]}, {16'd24, 16'd61});
			for (i = 0; i < 24; i = i + 1) le_reply(i, 16'hC000 + i, LE_BIG, i[3:0], $sformatf("%s capture %0d", nm, i));
			$display("MEASURE %s: %0d record stores; one waited at most %0d cycles, %0d transactions, %0d re-reads", nm, lt_st,
			         lt_cyc_max, lt_tx_max, lt_rw_max);
			$display("MEASURE %s: between two H_IDX[3] reads %0d transactions, %0d cycles; two H_MARK[1] reads %0d, %0d; %0d turns", nm,
			         lt_ig_max, lt_igc_max, lt_mg_max, lt_mgc_max, lt_turns_max);
			check({nm, ": the lines were re-read through the records"}, lt_st > 1000, 1);
			check({nm, ": at most one re-read ahead of a waiting store"}, lt_rw_max <= 1, 1);
			check({nm, ": at most one turn between two re-reads"}, lt_turns_max <= 1, 1);
			if (kd == 1) begin                          // each poll pass ends within its period
				check({nm, ": a store waits at most 8 transactions"}, lt_tx_max <= 8, 1);
				check({nm, ": H_IDX[3] is read within 10 transactions"}, lt_ig_max <= 10, 1);
				check({nm, ": H_MARK[1] is read within 10 transactions"}, lt_mg_max <= 10, 1);
			end
			hd_on = 1'b0;
			// the mark disarmed: its line falls
			@(negedge clk); fio_mark(1'b0, 16'd0); c0 = txn_starts;
			i = 0; while (mark_out && i < 100000) begin @(negedge clk); i = i + 1; end
			$display("MEASURE %s: the mark line fell %0d transactions, %0d cycles after its disarm", nm, txn_starts - c0, i);
			check({nm, ": the mark line falls within 10 transactions of its disarm"}, !mark_out && txn_starts - c0 <= 10, 1);
			poke(H_LINE, 32'd0);
		end
	end
endtask
`endif
`endif
`endif
`endif

initial begin
	if (!$value$plusargs("lw_seed=%d", seed)) seed = 1;
	$display("ocram_tb: seed %0d, POLL %0d, MARK %0d, DIAG %0d, OSD %0d, ROWS %0d",
	         seed, POLLC, MARKC, TS_B, OSD_B, ROWS);
	hps_rst_n = 0;
	gpo_reg = 32'd0;
	mode = M_NORMAL;
	repeat (20) @(posedge clk);
	hps_rst_n = 1;
	repeat (20) @(posedge clk);
	gpo_reg = GPO_IO;

	$display("-- present: the floor drives GPI bit 26");
	check("present is the constant 1", present_wire, 1);
`ifdef OCRAM_TB_RATE
	rate_run;
`endif

`ifdef OCRAM_TB_LE
	case2;               // arm LE: the hello, then the events, UIO, capture and combined cases alone
`else
	case1;
	case2;
	case3;
	case4;
`ifdef MISTER_OCRAM_DIAG
	case5;
`endif
	case6;
	case7;
`ifdef MISTER_OCRAM_DIAG
	case8;
	case9;
	case10;
`endif
	case11;
`ifdef MISTER_OCRAM_DIAG
	case12;
	case13;
`endif
	case14;
`ifndef OCRAM_TB_TWIN
	case30;
`ifdef MISTER_DE25
	case33;
`endif
`endif
	case15;
	case16;
	case17;
	case28;
	case29;
`ifndef OCRAM_TB_TWIN
	case31;
	case32;
`endif
	case18;
	case19;
	case20;
	case21;
`ifdef MISTER_OCRAM_DIAG
`ifndef OCRAM_TB_TWIN
	case22;
`endif
	case23;
	case24;
	case25;
	case27;
`endif
	case26;
`ifdef MISTER_OCRAM_SECTOR_SLOT
	sec_case1;
	sec_case2;
	sec_case3;
	sec_case4;
	sec_case6;
	sec_case7;
	sec_case8;
	sec_case9;
	sec_case11;
	sec_case13;
	sec_case15;
	sec_case16;
	sec_case17;
`ifndef OCRAM_TB_TWIN
	sec_case18;
	sec_case19;
`endif
`endif
`endif
`ifdef OCRAM_TB_LE
	if (le_case <= 0) begin
`endif
`ifdef MISTER_OCRAM_EVT
	evt_case1;
	evt_case2;
	evt_case3;
	evt_case4;
`ifdef MISTER_OCRAM_SECTOR_SLOT
	evt_case5;
`endif
`endif
`ifndef OCRAM_TB_LE
`ifdef OCRAM_TB_MNT
	mnt_case1;
	mnt_case2;
	mnt_case3;
	mnt_case4;
	mnt_case5;
	mnt_case6;
	mnt_case7;
`ifndef OCRAM_TB_TWIN
	mnt_case8;
	mnt_case9;
	if (MK2 != 0) mnt_case10;
`endif
`endif
`endif
`ifdef MISTER_OCRAM_FIO
`ifndef OCRAM_TB_LE
	fio_case1;
	fio_case2;
	fio_case3;
	fio_cut("RUN falling", GPO_IO, 0);
	fio_cut("the ID view", 32'h0000_0000, 0);
	fio_cut("a core reset through GPO, the core's wait up", 32'h4000_0000, 1);
	fio_case5;
`endif
`ifdef MISTER_OCRAM_UIO
	uio_case1;
	uio_case2;
`ifdef MISTER_OCRAM_LANE
	lane_case1;
	lane_case2;
`ifdef OCRAM_TB_LE
	end
	tw_on = 1'b0;
	if (le_case < 0 || le_case == 1) le_case1;
	if (le_case < 0 || le_case == 2) le_case2;
	if (le_case < 0 || le_case == 3) le_case3;
	if (le_case < 0 || le_case == 4) le_case4;
	if (le_case < 0 || le_case == 5) le_case5;
	if (le_case < 0 || le_case == 6) le_case6;
	if (le_case < 0 || le_case == 7) le_case7;
	if (le_case < 0 || le_case == 8) le_case8;
	if (le_case < 0 || le_case == 9) le_case9;
	if (le_case < 0 || le_case == 10) le_case10;
	if (le_case < 0 || le_case == 11) le_case11;
	if (le_case < 0 || le_case == 12) le_case12;
`endif
`endif
`endif
`endif

	$display("-- the protocol monitor over the whole suite");
	check("protocol invariant failures", mon_err, 0);
	$display("MEASURE lines: %0d record stores with a line re-read; at most %0d re-reads ahead of a waiting one, %0d turns between two re-reads",
	         lt_st, lt_rw_max, lt_turns_max);
	check("at most one line re-read goes ahead of a waiting record or C_BIND store", lt_rw_max <= 1, 1);
	check("at most one turn between two of the lines' re-reads", lt_turns_max <= 1, 1);
`ifdef MISTER_OCRAM_LANE
	$display("MEASURE order: %0d captures passed by ring 1's tail behind their REPLY's head store (%0d with a retried last word), %0d with that store failed, %0d with the EVT ring stopped, %0d out of order",
	         ord_ok, ord_retry, ord_fail, ord_stop, ord_bad);
	check("the capture order was checked", ord_ok >= 1 && ord_bad == 0, 1);
`endif
	check("present at the end", present_wire, 1);

	if (fails) begin
		$display("FAILED: %0d checks, %0d failures", checks, fails);
		$fatal(1, "ocram_tb: failures");
	end
	else begin
		$display("PASSED: %0d checks, 0 failures", checks);
		$finish;
	end
end

`ifdef OCRAM_TB_TWIN
//////////////////////////////  the gold twin (arm J)  //////////////////////////////

// The frozen pair (tb/golden/, sh tb/golden/freeze.sh) on exactly the live pair's bench inputs: the host model, the
// GPO and reset, the slave's responses, the core models' requests, the link stack's replies and hps_io's offer all
// react to the live pair, so the bench's own cases still judge the live pair, and while every output matches the
// two pairs see the same inputs. The nets between the gold master and the gold rx (and hps_ocram_evt) are the twin's
// own: the live pair may change its internal ports freely. OCRAM_TB_TWIN_OUTS below is the pair's boundary: every
// output toward the bench, {live, gold}, compared x-aware 100 ps after every edge of clk and clk_sys. The first
// TW_MAX mismatches print as FAIL lines; the count prints last, as "TWIN: <edges> edges compared, <n> mismatches".
// Plain runs only: under LW_TB_CDC each crossing cell draws its own delays, so two pairs cannot agree cycle for cycle.
wire        tw_present, tw_line, tw_mark;
wire  [7:0] tw_awid, tw_wid, tw_arid;
wire [31:0] tw_awaddr, tw_wdata, tw_araddr;
wire  [3:0] tw_awlen, tw_awcache, tw_wstrb, tw_arlen, tw_arcache;
wire  [2:0] tw_awsize, tw_awprot, tw_arsize, tw_arprot;
wire  [1:0] tw_awburst, tw_awlock, tw_arburst, tw_arlock;
wire  [4:0] tw_awuser, tw_aruser;
wire        tw_awvalid, tw_wlast, tw_wvalid, tw_bready, tw_arvalid, tw_rready;
wire        tw_we;
wire [12:0] tw_addr;
wire  [7:0] tw_dbyte;
wire        tw_x_en, tw_x_ack, tw_x_wr;
wire [15:0] tw_x_dat;
wire [13:0] tw_x_adr;
wire  [1:0] tw_xm_en, tw_xm_ack;
wire        tw_l_own, tw_l_hold, tw_l_strobe;
wire  [3:0] tw_l_sel;
wire [15:0] tw_l_din;
wire        tw_take;
// the gold side's own master <-> rx (and evt) nets
wire        tw_c0_req, tw_c0_we, tw_c0_grant, tw_c0_done, tw_c0_ok;
wire [15:0] tw_c0_off;
wire [31:0] tw_c0_wdata, tw_c0_rdata;
wire        tw_s_hello, tw_s_live, tw_s_tick, tw_osd_bind, tw_c0_rest, tw_c0_fault, tw_c0_mid, tw_c0_open;
wire [15:0] tw_osd_rows, tw_osd_deepest;
wire  [2:0] tw_sec_ask, tw_c0_sbind;
wire        tw_evt_stop, tw_c0_sfault, tw_c0_smid, tw_c0_wide, tw_rq_post, tw_rq_start;
wire [31:0] tw_rq_lba;
wire        tw_c0_mfault, tw_c0_mmid, tw_m_post, tw_m_write, tw_m_wv, tw_m_start, tw_m_wtake, tw_m_pub;
wire  [7:0] tw_m_arg;
wire [10:0] tw_m_n;
wire [31:0] tw_m_lba, tw_m_wd;
wire [15:0] tw_f_tail;
wire        tw_c0_ffault, tw_c0_fmid;
wire        tw_e_ask, tw_e_v;
wire [41:0] tw_e_d;
wire [15:0] tw_e_free;
wire        tw_p_post, tw_p_wv, tw_p_start, tw_p_wtake;
wire  [7:0] tw_p_arg;
wire [10:0] tw_p_n;
wire [31:0] tw_p_wd;

gold_hps_ocram_master #(.SEC_SLOT(SSLOT), .SEC_FRAME(SFRAME), .SEC_GAP(SGAP), .SEC_BLKSZ(SBLKSZ), .FIO_GAP(FGAP),
                        .FIO_SELS(FSELS), .MNT0_SLOT(MSLOT0), .MNT1_SLOT(MSLOT1), .MNT_FRAME(MFRAME)) tw_dut
(
	.clk(clk), .hps_rst_n(hps_rst_n), .gp_out(gpo), .present(tw_present), .line(tw_line),
	.c0_req(tw_c0_req), .c0_we(tw_c0_we), .c0_off(tw_c0_off), .c0_wdata(tw_c0_wdata),
	.c0_grant(tw_c0_grant), .c0_done(tw_c0_done), .c0_ok(tw_c0_ok), .c0_rdata(tw_c0_rdata),
	.s_hello(tw_s_hello), .s_live(tw_s_live), .s_tick(tw_s_tick), .osd_bind(tw_osd_bind),
	.c0_rest(tw_c0_rest), .c0_fault(tw_c0_fault), .c0_mid(tw_c0_mid), .c0_open(tw_c0_open),
	.osd_rows(tw_osd_rows), .osd_deepest(tw_osd_deepest),
	.sec_ask(tw_sec_ask), .evt_stop(tw_evt_stop), .c0_sfault(tw_c0_sfault), .c0_smid(tw_c0_smid),
	.c0_sbind(tw_c0_sbind), .c0_wide(tw_c0_wide), .rq_post(tw_rq_post), .rq_lba(tw_rq_lba), .rq_start(tw_rq_start),
	.f_tail(tw_f_tail), .c0_ffault(tw_c0_ffault), .c0_fmid(tw_c0_fmid), .mark_line(tw_mark),
	.e_ask(tw_e_ask), .e_v(tw_e_v), .e_d(tw_e_d),
	.e_free(tw_e_free), .p_post(tw_p_post), .p_arg(tw_p_arg), .p_n(tw_p_n), .p_wv(tw_p_wv), .p_wd(tw_p_wd),
	.p_start(tw_p_start), .p_wtake(tw_p_wtake),
	.c0_mfault(tw_c0_mfault), .c0_mmid(tw_c0_mmid), .m_post(tw_m_post), .m_write(tw_m_write), .m_arg(tw_m_arg),
	.m_n(tw_m_n), .m_lba(tw_m_lba), .m_wv(tw_m_wv), .m_wd(tw_m_wd), .m_start(tw_m_start), .m_wtake(tw_m_wtake),
	.m_pub(tw_m_pub),
	.awid(tw_awid), .awaddr(tw_awaddr), .awlen(tw_awlen), .awsize(tw_awsize), .awburst(tw_awburst),
	.awlock(tw_awlock), .awcache(tw_awcache), .awprot(tw_awprot), .awuser(tw_awuser), .awvalid(tw_awvalid),
	.awready(awready),
	.wid(tw_wid), .wdata(tw_wdata), .wstrb(tw_wstrb), .wlast(tw_wlast), .wvalid(tw_wvalid), .wready(wready),
	.bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(tw_bready),
	.arid(tw_arid), .araddr(tw_araddr), .arlen(tw_arlen), .arsize(tw_arsize), .arburst(tw_arburst),
	.arlock(tw_arlock), .arcache(tw_arcache), .arprot(tw_arprot), .aruser(tw_aruser), .arvalid(tw_arvalid),
	.arready(arready),
	.rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(tw_rready)
);

gold_hps_ocram_rx #(.ROWS(ROWS), .OSD_EN(OSD_B), .SEC_EN(SEC_B), .FRAME(SFRAME), .GAP(SGAP), .FIO_EN(FIO_B),
                    .FIO_GAP(FGAP), .MNT_EN(MNT_MASK), .MFRAME(MFRAME), .BLKSZ(MBLKSZ), .FIO_SELS(FSELS)) tw_osd
(
	.clk(clk), .clk_sys(clk_sys), .gp_out25(gpo[25]),
	.s_hello(tw_s_hello), .s_live(tw_s_live), .s_tick(tw_s_tick), .bind_en(tw_osd_bind),
	.sec_ask(tw_sec_ask), .evt_stop(tw_evt_stop), .c_sfault(tw_c0_sfault), .c_smid(tw_c0_smid),
	.c_sbind(tw_c0_sbind), .c_wide(tw_c0_wide), .rq_post(tw_rq_post), .rq_lba(tw_rq_lba), .rq_start(tw_rq_start),
	.c_rest(tw_c0_rest), .c_fault(tw_c0_fault), .c_mid(tw_c0_mid), .c_open(tw_c0_open),
	.osd_rows(tw_osd_rows), .osd_deepest(tw_osd_deepest),
	.c_req(tw_c0_req), .c_we(tw_c0_we), .c_off(tw_c0_off), .c_wdata(tw_c0_wdata),
	.c_grant(tw_c0_grant), .c_done(tw_c0_done), .c_ok(tw_c0_ok), .c_rdata(tw_c0_rdata),
	.sel(sel_m), .view(view_m), .we(tw_we), .addr(tw_addr), .dbyte(tw_dbyte),
	.x_reset(x_reset), .x_hps_ack(x_hps_ack), .x_req(x_req), .x_lba(x_lba), .x_commit(x_commit), .x_wide(x_wide),
	.x_en(tw_x_en), .x_ack(tw_x_ack), .x_wr(tw_x_wr), .x_dat(tw_x_dat), .x_adr(tw_x_adr),
	.f_tail(tw_f_tail), .c_ffault(tw_c0_ffault), .c_fmid(tw_c0_fmid),
	.c_mfault(tw_c0_mfault), .c_mmid(tw_c0_mmid), .m_post(tw_m_post), .m_write(tw_m_write), .m_arg(tw_m_arg),
	.m_n(tw_m_n), .m_lba(tw_m_lba), .m_wv(tw_m_wv), .m_wd(tw_m_wd), .m_start(tw_m_start), .m_wtake(tw_m_wtake),
	.m_pub(tw_m_pub),
	.p_post(tw_p_post), .p_arg(tw_p_arg), .p_n(tw_p_n), .p_wv(tw_p_wv), .p_wd(tw_p_wd), .e_free(tw_e_free),
	.p_start(tw_p_start), .p_wtake(tw_p_wtake), .l_dout(l_dout_m),
	.xm_hps_ack(2'd0), .xm_rd(mc_rd), .xm_wr(mc_wr), .xm_lba(xm_lba), .xm_cnt({mc_cnt2, mc_cnt1}),
	.xm_en(tw_xm_en), .xm_ack(tw_xm_ack),
	.l_busy(l_busy_m), .l_wait(l_wait_m),
	.l_own(tw_l_own), .l_hold(tw_l_hold), .l_sel(tw_l_sel), .l_strobe(tw_l_strobe), .l_din(tw_l_din)
);

`ifdef MISTER_OCRAM_EVT
gold_hps_ocram_evt tw_evt
(
	.clk(clk), .ask(tw_e_ask), .e_v(tw_e_v), .e_d(tw_e_d), .clk_sys(clk_sys), .o_d(ebus[374:333]), .take(tw_take)
);
`define OCRAM_TB_TW_EVT `OCRAM_TB_TW("the events port's take", e_take, tw_take)
`else
assign tw_e_v = 1'b0;
assign tw_e_d = 42'd0;
assign tw_take = 1'b0;
`define OCRAM_TB_TW_EVT
`endif

localparam integer TW_MAX = 10;
integer tw_edges = 0, tw_bad = 0;
task tw_report(input string n, input [63:0] l, input [63:0] g);
	begin
		tw_bad = tw_bad + 1;
		if (tw_bad <= TW_MAX) $display("FAIL twin: at %0.3f ns, %s: live %h, gold %h", $realtime, n, l, g);
		if (tw_bad == TW_MAX) $display("   twin: further mismatches are counted, not printed");
	end
endtask
`define OCRAM_TB_TW(N, L, G) if ((L) !== (G)) tw_report(N, L, G);
// P1-5 (after the freeze): while the HPS reset is seen (the live engine's hold: hrst_q, or hrst_fall's cycle) the
// live engine holds a transaction no part of which was taken off the bus, and the frozen one does not, so the two
// may differ there in the valids and in which response state they wait; both drop it at hrst_fall. The handshake
// nets are compared outside that window (tw_hs), every other output on every edge.
wire tw_hs = !dut.axi.hold;
// The pair's boundary, {name, live, gold}: the AXI master's outputs, present, the EVT line and the mark line; the OSD
// writer; the SECTOR feeder's and the mount slots' nets; the download player's link nets; the events port's take.
`define OCRAM_TB_TWIN_OUTS \
	`OCRAM_TB_TW("present", present_wire, tw_present) `OCRAM_TB_TW("line", line_out, tw_line) \
	`OCRAM_TB_TW("mark_line", mark_out, tw_mark) \
	`OCRAM_TB_TW("awid", awid, tw_awid) `OCRAM_TB_TW("awaddr", awaddr, tw_awaddr) \
	`OCRAM_TB_TW("awlen", awlen, tw_awlen) `OCRAM_TB_TW("awsize", awsize, tw_awsize) \
	`OCRAM_TB_TW("awburst", awburst, tw_awburst) `OCRAM_TB_TW("awlock", awlock, tw_awlock) \
	`OCRAM_TB_TW("awcache", awcache, tw_awcache) `OCRAM_TB_TW("awprot", awprot, tw_awprot) \
	`OCRAM_TB_TW("awuser", awuser, tw_awuser) `OCRAM_TB_TW("awvalid", awvalid & tw_hs, tw_awvalid & tw_hs) \
	`OCRAM_TB_TW("wid", wid, tw_wid) `OCRAM_TB_TW("wdata", wdata, tw_wdata) `OCRAM_TB_TW("wstrb", wstrb, tw_wstrb) \
	`OCRAM_TB_TW("wlast", wlast, tw_wlast) `OCRAM_TB_TW("wvalid", wvalid & tw_hs, tw_wvalid & tw_hs) \
	`OCRAM_TB_TW("bready", bready & tw_hs, tw_bready & tw_hs) \
	`OCRAM_TB_TW("arid", arid, tw_arid) `OCRAM_TB_TW("araddr", araddr, tw_araddr) \
	`OCRAM_TB_TW("arlen", arlen, tw_arlen) `OCRAM_TB_TW("arsize", arsize, tw_arsize) \
	`OCRAM_TB_TW("arburst", arburst, tw_arburst) `OCRAM_TB_TW("arlock", arlock, tw_arlock) \
	`OCRAM_TB_TW("arcache", arcache, tw_arcache) `OCRAM_TB_TW("arprot", arprot, tw_arprot) \
	`OCRAM_TB_TW("aruser", aruser, tw_aruser) `OCRAM_TB_TW("arvalid", arvalid & tw_hs, tw_arvalid & tw_hs) \
	`OCRAM_TB_TW("rready", rready & tw_hs, tw_rready & tw_hs) \
	`OCRAM_TB_TW("the OSD writer's we", ocram_we, tw_we) `OCRAM_TB_TW("the OSD writer's addr", ocram_addr, tw_addr) \
	`OCRAM_TB_TW("the OSD writer's dbyte", ocram_byte, tw_dbyte) \
	`OCRAM_TB_TW("x_en", x_en, tw_x_en) `OCRAM_TB_TW("x_ack", x_ack, tw_x_ack) `OCRAM_TB_TW("x_wr", x_wr, tw_x_wr) \
	`OCRAM_TB_TW("x_dat", x_dat, tw_x_dat) `OCRAM_TB_TW("x_adr", x_adr, tw_x_adr) \
	`OCRAM_TB_TW("xm_en", xm_en, tw_xm_en) `OCRAM_TB_TW("xm_ack", xm_ack, tw_xm_ack) \
	`OCRAM_TB_TW("l_own", p_own, tw_l_own) `OCRAM_TB_TW("l_hold", p_hold, tw_l_hold) \
	`OCRAM_TB_TW("l_sel", p_sel, tw_l_sel) `OCRAM_TB_TW("l_strobe", p_strobe, tw_l_strobe) \
	`OCRAM_TB_TW("l_din", p_din, tw_l_din) \
	`OCRAM_TB_TW_EVT

always @(clk) begin #0.1; tw_edges = tw_edges + 1; `OCRAM_TB_TWIN_OUTS end
always @(clk_sys) begin #0.1; tw_edges = tw_edges + 1; `OCRAM_TB_TWIN_OUTS end
final $display("TWIN: %0d edges compared, %0d mismatches", tw_edges, tw_bad);
`endif

`ifdef OCRAM_TB_MNT
initial begin #300000000 $display("FAILED: timeout"); $finish; end
`elsif MISTER_OCRAM_LANE
initial begin #400000000 $display("FAILED: timeout"); $finish; end   // every SECTOR, download and UIO case too
`else
initial begin #150000000 $display("FAILED: timeout"); $finish; end
`endif

endmodule

// The reply device of arm LE: word m of an opcode-0x62 transaction is answered f(word 1, m), q three clocks after its
// strobe; no other opcode is answered. ocram_tb's x62_f is the same function.
module ocram_tb_x62
(
	input  wire        clk,
	input  wire        uio,
	input  wire        strobe,
	input  wire [15:0] din,
	output reg         en = 1'b0,
	output reg  [15:0] q = 16'd0
);
reg [15:0] salt = 16'd0, m = 16'd0, q1 = 16'd0, q2 = 16'd0;
always @(posedge clk) begin
	q2 <= q1;
	q  <= q2;
	if (!uio) begin en <= 1'b0; m <= 16'd0; end
	else if (strobe) begin
		m <= m + 16'd1;
		if (m == 16'd0) begin en <= din == 16'h0062; q1 <= 16'hA062; end
		else if (m == 16'd1) begin salt <= din; q1 <= din ^ 16'h5A5A; end
		else q1 <= (salt * 16'h9E37) ^ (m * 16'h6A09) ^ {m[7:0], salt[7:0]};
	end
end
endmodule

`default_nettype wire
`undef OCRAM_TB_TWCLK
`ifdef OCRAM_TB_MNT
`undef OCRAM_TB_MNT
`endif
`ifdef OCRAM_TB_TWIN
`undef OCRAM_TB_TW
`undef OCRAM_TB_TW_EVT
`undef OCRAM_TB_TWIN_OUTS
`endif
