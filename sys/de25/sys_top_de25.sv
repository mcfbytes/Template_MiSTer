// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  sys_top_de25.sv -- the DE25-Nano's sys_top (de25/README.md)
//
//  Derived from sys/sys_top.v: MiSTer hardware abstraction module,
//  (c)2017-2020 Alexey Melnikov, with the LW bridge framework's changes to it.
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

`default_nettype none
`include "de25_map.vh"

// CONTRACT. sys_top's job on the Agilex 5 DE25-Nano: the core is the DE10's `emu`, unchanged, and every net it and
// the HPS see keeps sys_top.v's meaning (the link front and its acknowledge, GPI's bits, the reset latch on
// GPO[31:30], the command arms, HPS_BUS, the LW window and its lines on f2h_irq). What differs is where the nets
// come from: GPO and GPI are lw_gp's register pair behind the LW bridge (this device has no hard GPO/GPI), the LW
// AXI4 port is answered at every address by hps_lw_bridge_a5, clk_br is a board clock pin with no PLL, and the
// core's reset is held after the fabric's release for INIT_HOLD clk_lw cycles (at least 20 ms with BF23 at 50 MHz,
// longer on a faster one: the count only lengthens a hold that has no upper bound), as sysmem holds it on the DE10.
// Video, audio and DDR are built under MISTER_DE25_VIDEO (SHELL_CAPS bits 1-4 and 7 with it; 5-6 with DDRAM2, 8
// with MISTER_DE25_SI5332): ascal on ddr_axi4's vbuf,
// the scan-out block as its framebuffer source, de25_hdmi_out, audio_out's I2S, ddr_axi4 onto F2SDRAM, and the
// three PLLs of ours. Without it (compile 1's shape) the HDMI vsync the link's 0x30 command waits for is the core's
// own vsync, the core's DDRAM port answers every read with zeros, the F2SDRAM master is idle, the HDMI pins idle.
// The on-board SDRAM (128 MB, two chips) is the core's SDRAM_* ports, wired as MiSTer's 128 MB module: nCS selects
// chip 0 low and chip 1 high (SDRAM_nCS2 = ~SDRAM_nCS), so a 32 or 64 MB controller holding nCS low sees chip 0.
// Two stages (DESIGN.md 2.2). Stage 1, the shell: the firewall and lw_gp's bridge side, on clk_br, reset by rst_br
// (rst_shell). Stage 2, everything else here: the LW window's bridge side (clk_lw), the scan-out block, the keys
// (clk50, the core's CLK_50M), the core's clk_sys, clk_vid and DDRAM_CLK (which derive from clk50). Its clocks have
// no edge until the first FABRIC_CTRL.RELEASE (de25_top's second gate, which stays open until reconfiguration); its
// resets come from ninit_done | h2f_reset | ~RELEASE, so a warm reboot of the HPS resets ALL of stage 2 with its
// clocks running, and the core is HELD IN RESET (the latch below starts over) until a host releases it again.
// While not released every LW address outside the shell page reads 0xDEADBEEF and drops its store: the window is
// never consulted. clk_br, clk_lw and clk50 come from the one pin BF23; no logic here assumes their frequency.
// Resets: one per domain, each a de25_rst_sync cell asserted asynchronously by its sources (its clock may be
// stopped) and released synchronously; every register in this file is reset by its domain's, and its
// declaration initialiser (the same value) only makes simulation agree with the board. Crossings: those inside
// lw_gp, lw_sys_window and hps_io, all from sys/lw_cdc.sv, and this file's resets. Nothing here waits on clk_sys.
// No register in this file is declared inside an always block (Agilex 5 ignores such an initialiser).

`ifndef DE25_I
`ifdef DE25_TB_XSTART
`define DE25_I(v)
`else
`define DE25_I(v) = v
`endif
`endif

// The fabric-side LPDDR4 (bank B). MISTER_DE25_DDRAM2: the core's DDRAM2 port is on it (and the core is held in
// reset until it serves). MISTER_DE25_DDRAM2_CPU: the HPS-to-FPGA bridge window is it. Either one builds it.
// MISTER_DE25_DDRAM2_FB (with DDRAM2): the core's FB_BASE is a DDRAM2 address. The bench probe brings its own.
// MISTER_DE25_DDRAM2_SELF_HOLD (with DDRAM2): RESET does not wait for calibration; the core holds what uses DDRAM2.
// MISTER_DE25_DDRAM2_LL, MISTER_DE25_DDRAM_LL: that port's core client is ddr_ll (docs/DE25-DDR-LATENCY.md).
// MISTER_DE25_DDRAM2_FAST (with DDRAM2_LL): the fabric EMIF's port on pll_ddr's second output (de25/ddr_fast_mhz).
// MISTER_DE25_RATES: a core that reconfigures a PLL of its own; _BENCH: its page can force a row (docs/DE25-RATES.md).
// MISTER_DE25_DDRAM2_AP (with DDRAM2_LL): the memory closes the row after each read of one line.
`ifdef MISTER_DE25_DDRAM2
`define DE25_LP4B
`endif
`ifdef MISTER_DE25_DDRAM2_CPU
`define DE25_LP4B
`define DE25_LP4B_H2F
`endif
`ifdef DE25_LP4B
`define DE25_LP4B_PINS
`endif
`ifdef MISTER_DE25_LP4B_PROBE
`define DE25_LP4B_PINS
`define DE25_LP4B_H2F
`endif

module sys_top_de25
#(
	parameter [20:0] INIT_HOLD = 21'd1999999,  // clk_lw cycles of core reset after the release, less one
`ifdef MENU_CORE
	parameter        ASCAL_BURST = 2048       // ascal's N_BURST, as upstream's text sets it (DESIGN.md 2.5)
`elsif MISTER_DE25_FB_LONG_BURST
	parameter        ASCAL_BURST = 2048       // for a 1920x1080 host framebuffer (docs/DE25.md)
`else
	parameter        ASCAL_BURST = 256
`endif
)
(
	input  wire         clk_br,       // stage 1: the bridge clock, BF23 through a gate from ~ninit_done; pll_ddr's reference
	input  wire         rst_br,       // rst_shell: clk_br's reset (de25_top's de25_rst_sync on ninit_done | h2f_reset)
	input  wire         ninit_done,   // the reset-release IP: high until the whole fabric is in user mode
	output wire         fabric_release, // lw_gp's FABRIC_CTRL.RELEASE (clk_br): de25_top opens stage 2's gate on it
	input  wire         clk_lw,       // stage 2: the LW window's bridge side, BF23 through de25_top's second gate
	input  wire         clk50,        // stage 2: CLK_50M, the key debouncer, pll_audio's reference
	input  wire         clk_pixref,   // V16's pad, ungated: pll_pix's reference and nothing else's (route A)
	input  wire         hps_rst_n,    // the HPS's fabric reset (hps_subsys h2f_reset, inverted), asynchronous
	input  wire         pll_rst,      // ~fab_clk_en | ninit_done: pll_pix's, pll_audio's reset source; gate_ddr's ~enable
	output wire         clk_f2s,      // the F2SDRAM port's clock: clk_ddr_f with the video macro, else clk_br
	output wire         rst_f2s,      // its reset, synchronous to it

	// the lightweight HPS-to-FPGA bridge (hps_subsys lwhps2fpga_*), AXI4 slave, clk_br
	input  wire [3:0]     h2f_lw_awid,
	input  wire [28:0]    h2f_lw_awaddr,
	input  wire [7:0]     h2f_lw_awlen,
	input  wire [2:0]     h2f_lw_awsize,
	input  wire [1:0]     h2f_lw_awburst,
	input  wire           h2f_lw_awlock,
	input  wire [3:0]     h2f_lw_awcache,
	input  wire [2:0]     h2f_lw_awprot,
	input  wire           h2f_lw_awvalid,
	output wire           h2f_lw_awready,
	input  wire [31:0]    h2f_lw_wdata,
	input  wire [3:0]     h2f_lw_wstrb,
	input  wire           h2f_lw_wlast,
	input  wire           h2f_lw_wvalid,
	output wire           h2f_lw_wready,
	output wire [3:0]     h2f_lw_bid,
	output wire [1:0]     h2f_lw_bresp,
	output wire           h2f_lw_bvalid,
	input  wire           h2f_lw_bready,
	input  wire [3:0]     h2f_lw_arid,
	input  wire [28:0]    h2f_lw_araddr,
	input  wire [7:0]     h2f_lw_arlen,
	input  wire [2:0]     h2f_lw_arsize,
	input  wire [1:0]     h2f_lw_arburst,
	input  wire           h2f_lw_arlock,
	input  wire [3:0]     h2f_lw_arcache,
	input  wire [2:0]     h2f_lw_arprot,
	input  wire           h2f_lw_arvalid,
	output wire           h2f_lw_arready,
	output wire [3:0]     h2f_lw_rid,
	output wire [31:0]    h2f_lw_rdata,
	output wire [1:0]     h2f_lw_rresp,
	output wire           h2f_lw_rlast,
	output wire           h2f_lw_rvalid,
	input  wire           h2f_lw_rready,
	// the FPGA-to-SDRAM port (hps_subsys f2sdram_*), AXI4 master on clk_f2s: ddr_axi4 with the video macro, else idle
	output wire [39:0]    f2s_araddr,
	output wire [1:0]     f2s_arburst,
	output wire [3:0]     f2s_arcache,
	output wire [4:0]     f2s_arid,
	output wire [7:0]     f2s_arlen,
	output wire           f2s_arlock,
	output wire [2:0]     f2s_arprot,
	output wire [3:0]     f2s_arqos,
	input  wire           f2s_arready,
	output wire [2:0]     f2s_arsize,
	output wire           f2s_arvalid,
	output wire [39:0]    f2s_awaddr,
	output wire [1:0]     f2s_awburst,
	output wire [3:0]     f2s_awcache,
	output wire [4:0]     f2s_awid,
	output wire [7:0]     f2s_awlen,
	output wire           f2s_awlock,
	output wire [2:0]     f2s_awprot,
	output wire [3:0]     f2s_awqos,
	input  wire           f2s_awready,
	output wire [2:0]     f2s_awsize,
	output wire           f2s_awvalid,
	input  wire [4:0]     f2s_bid,
	output wire           f2s_bready,
	input  wire [1:0]     f2s_bresp,
	input  wire           f2s_bvalid,
	input  wire [255:0]   f2s_rdata,
	input  wire [4:0]     f2s_rid,
	input  wire           f2s_rlast,
	output wire           f2s_rready,
	input  wire [1:0]     f2s_rresp,
	input  wire           f2s_rvalid,
	output wire [255:0]   f2s_wdata,
	output wire           f2s_wlast,
	input  wire           f2s_wready,
	output wire [31:0]    f2s_wstrb,
	output wire           f2s_wvalid,
	output wire [7:0]     f2s_aruser,
	output wire [7:0]     f2s_awuser,
	output wire [7:0]     f2s_wuser,
	input  wire [7:0]     f2s_buser,
	output wire [3:0]     f2s_arregion,
	input  wire [7:0]     f2s_ruser,
	output wire [3:0]     f2s_awregion,
`ifdef MISTER_OCRAM
	// the OCRAM mailbox's master (sys/ocram_axi.sv's AXI3 bundle, 32-bit data) on clk_f2s (clk_ddr_f): de25_top
	// puts it on the fpga2hps port through de25_f2h_ocram
	output wire  [7:0]    ocram_awid,
	output wire [31:0]    ocram_awaddr,
	output wire  [3:0]    ocram_awlen,
	output wire  [2:0]    ocram_awsize,
	output wire  [1:0]    ocram_awburst,
	output wire  [1:0]    ocram_awlock,
	output wire  [3:0]    ocram_awcache,
	output wire  [2:0]    ocram_awprot,
	output wire  [4:0]    ocram_awuser,
	output wire           ocram_awvalid,
	input  wire           ocram_awready,
	output wire  [7:0]    ocram_wid,
	output wire [31:0]    ocram_wdata,
	output wire  [3:0]    ocram_wstrb,
	output wire           ocram_wlast,
	output wire           ocram_wvalid,
	input  wire           ocram_wready,
	input  wire  [1:0]    ocram_bresp,
	input  wire           ocram_bvalid,
	output wire           ocram_bready,
	output wire  [7:0]    ocram_arid,
	output wire [31:0]    ocram_araddr,
	output wire  [3:0]    ocram_arlen,
	output wire  [2:0]    ocram_arsize,
	output wire  [1:0]    ocram_arburst,
	output wire  [1:0]    ocram_arlock,
	output wire  [3:0]    ocram_arcache,
	output wire  [2:0]    ocram_arprot,
	output wire  [4:0]    ocram_aruser,
	output wire           ocram_arvalid,
	input  wire           ocram_arready,
	input  wire [31:0]    ocram_rdata,
	input  wire  [1:0]    ocram_rresp,
	input  wire           ocram_rvalid,
	output wire           ocram_rready,
`endif
	// the 64 FPGA-to-HPS interrupt lines: [31:0] to f2h_irq0, [63:32] to f2h_irq1
	output wire  [63:0] f2h_irq,

	// board
	input  wire   [1:0] KEY,          // active low: KEY[0] the OSD button, KEY[1] the user button
	input  wire   [3:0] SW,
	output wire   [7:0] LED,

	// the on-board SDRAM (two 64 MB 1.8 V chips; banks 6G and 6H): the core's SDRAM_* ports; nCS2 is ~nCS, as on MiSTer's 128 MB module
	output wire  [12:0] SDRAM_A,
	inout  wire  [15:0] SDRAM_DQ,
	output wire   [1:0] SDRAM_BA,
	output wire         SDRAM_DQML,
	output wire         SDRAM_DQMH,
	output wire         SDRAM_nWE,
	output wire         SDRAM_nCAS,
	output wire         SDRAM_nRAS,
	output wire         SDRAM_nCS,
	output wire         SDRAM_nCS2,
	output wire         SDRAM_CLK,
	output wire         SDRAM_CKE,

`ifdef MISTER_DUAL_SDRAM
	// MiSTer's 3.3 V SDRAM module on the GPIO 1 header (JP2; banks 6A and 6B): the core's SDRAM2_* ports. The module makes its
	// second select itself (~nCS); its DQM are A[12:11] and its CKE is tied high. Every pin is Z while SDRAM2_EN is 0
	output wire  [12:0] SDRAM2_A,
	inout  wire  [15:0] SDRAM2_DQ,
	output wire   [1:0] SDRAM2_BA,
	output wire         SDRAM2_nWE,
	output wire         SDRAM2_nCAS,
	output wire         SDRAM2_nRAS,
	output wire         SDRAM2_nCS,
	output wire         SDRAM2_CLK,
`endif

	// the ADV7513 (manual table 3-14; 3.3 V pins): driven with the video macro, else idle (low, the I2C released)
	output wire         HDMI_TX_CLK,
	output wire  [23:0] HDMI_TX_D,
	output wire         HDMI_TX_DE,
	output wire         HDMI_TX_HS,
	output wire         HDMI_TX_VS,
	input  wire         HDMI_TX_INT,  // low = interrupt
	inout  wire         HDMI_I2C_SCL,
	inout  wire         HDMI_I2C_SDA,
	output wire         HDMI_MCLK,
	output wire         HDMI_SCLK,
	output wire         HDMI_LRCLK,
	output wire         HDMI_I2S,
	inout  wire         CAM_I2C_SCL,  // the Si5332's I2C (MISTER_DE25_SI5332), open drain
	inout  wire         CAM_I2C_SDA,
	inout  wire   [3:0] ADC_BUS       // the core's ADC_BUS: sys/ltc2308.sv speaks to the board's TLA2518
`ifdef DE25_LP4B_PINS
	// the fabric-side LPDDR4 (bank B, I/O bank 2A): de25_lp4b's, or the bench's de25_lp4b_probe's
	,
	input  wire         LPDDR4B_REFCLK_p,
	output wire         LPDDR4B_CS_n,
	output wire   [5:0] LPDDR4B_CA,
	output wire         LPDDR4B_CK,
	output wire         LPDDR4B_CK_n,
	output wire         LPDDR4B_CKE,
	inout  wire   [3:0] LPDDR4B_DM,
	inout  wire  [31:0] LPDDR4B_DQ,
	inout  wire   [3:0] LPDDR4B_DQS,
	inout  wire   [3:0] LPDDR4B_DQS_n,
	output wire         LPDDR4B_RESET_n,
	input  wire         LPDDR4B_RZQ
`endif
`ifdef DE25_LP4B_H2F
	// the bridge's memory port (de25_top's de25_h2f_ram), on clk_br
	,
	output wire         h2f_ram_en,
	input  wire  [26:0] h2f_ram_address,
	input  wire   [7:0] h2f_ram_burstcount,
	output wire         h2f_ram_waitrequest,
	output wire  [63:0] h2f_ram_readdata,
	output wire         h2f_ram_readdatavalid,
	input  wire         h2f_ram_read,
	input  wire  [63:0] h2f_ram_writedata,
	input  wire   [7:0] h2f_ram_byteenable,
	input  wire         h2f_ram_write
`endif
`ifdef MISTER_DE25_DDRAM2_CPU
	,
	input  wire         h2f_ram_nr_ev    // clk_br, one cycle: the bridge answered an access without the memory
`endif
);

// ascal's scratch and ddr_axi4's window (core byte addresses; CPU = core + DDR_WIN_OFS): ascal uses three buffers
// of ASCAL_RAMSIZE from ASCAL_RAMBASE; the scan-out block accepts a framebuffer only between the scratch's end and
// the window's top, every byte ascal reads for it inside the window (de25_fb_scan's contract).
localparam [31:0] ASCAL_RAMBASE = 32'h1E00_0000;
localparam [31:0] ASCAL_RAMSIZE = 32'h0080_0000;
localparam [31:0] DDR_WIN_HI    = 32'h4000_0000;
localparam [31:0] DDR_WIN_OFS   = 32'h8000_0000;

// The DE25 build always defines MISTER_LW (the link is the LW pair); the DE10's board variants are not built on this
// board. The OCRAM tiers need the video macro: the mailbox's master runs on pll_ddr's clock, which only it builds.
`ifndef MISTER_LW
de25_needs_MISTER_LW de25_lw_guard();
`endif
`ifdef MISTER_OCRAM
`ifndef MISTER_DE25_VIDEO
de25_OCRAM_needs_MISTER_DE25_VIDEO de25_ocram_guard();
`endif
`endif
// The module's bus without its pin script, or the script without the bus (the script sets DE25_SDRAM2_PINS; docs/DE25.md).
`ifdef MISTER_DUAL_SDRAM
`ifndef DE25_SDRAM2_PINS
de25_DUAL_SDRAM_needs_de25_sdram2_pins_tcl de25_sdram2_guard();
`endif
`elsif DE25_SDRAM2_PINS
de25_sdram2_pins_tcl_needs_MISTER_DUAL_SDRAM de25_sdram2_guard();
`endif

// The link front's local macros, as sys_top.v derives them; undefined at the end of this file.
// DE25_LANE_LINK: lw_link is the link front, its player the LW lane (MISTER_LW_LANE) or the OCRAM download player
// (MISTER_OCRAM_FIO, DE25_OCRAM_FIO_LINK; hps_io stops a build that names both). DE25_OSD_PORTS: the LW OSDBUF
// writer; DE25_OCRAM_OSD_PORTS: the OCRAM OSD writer; DE25_OSD_WPORTS: either, so the osd has its write port.
// DE25_OCRAM_RX_PORTS: hps_ocram_rx is built (the OSD, SECTOR or download ring). DE25_SEC_XNETS: the OCRAM SECTOR
// feeder drives the window's primary-slot and save-slot bits.
`ifdef MISTER_LW
`ifdef MISTER_LW_LANE
`define DE25_LANE_LINK
`endif
`ifdef MISTER_LW_OSD
`define DE25_OSD_PORTS
`define DE25_OSD_WPORTS
`endif
`endif
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_FIO
`define DE25_OCRAM_FIO_LINK
`ifndef DE25_LANE_LINK
`define DE25_LANE_LINK
`endif
`endif
`ifdef MISTER_OCRAM_OSD
`define DE25_OCRAM_OSD_PORTS
`ifndef DE25_OSD_WPORTS
`define DE25_OSD_WPORTS
`endif
`define DE25_OCRAM_RX_PORTS
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
`define DE25_SEC_XNETS
`ifndef DE25_OCRAM_RX_PORTS
`define DE25_OCRAM_RX_PORTS
`endif
`endif
`ifdef MISTER_OCRAM_FIO
`ifndef DE25_OCRAM_RX_PORTS
`define DE25_OCRAM_RX_PORTS
`endif
`endif
`endif

/////////////////////////  Declarations  ////////////////////////////////
// Every net is declared before its first use (Quartus Prime Pro binds a forward reference to an implicit net).

wire        clk_sys;
wire        clk_vid, ce_pix;
wire  [7:0] r_out, g_out, b_out;
wire        vs_emu, hs_emu, de_emu, f1;
wire        vs_fix, hs_fix;
wire        clk_ihdmi, ce_hpix, hde_emu, hhs_fix, hvs_fix;
wire        vga_force_scaler;
wire  [1:0] scanlines;
wire [12:0] ARX, ARY;
wire        freeze, hdmi_blackout, bob_deint;
wire [15:0] audio_l, audio_r;
wire        audio_s;
wire  [1:0] audio_mix;
wire        led_user;
wire  [1:0] led_power, led_disk;
wire  [1:0] btn;
wire        osd_status;
wire        reset;
wire        ram_clk;
// HPS_BUS's clk_100 slot (HPS_BUS[43]): hps_io counts its video timing (vid_htime, vid_vtime, vid_pix,
// vid_vtime_hdmi) in this clock's cycles and the host divides them as 100 MHz ticks. It is clk_ddr, pll_ddr's
// 100 MHz through gate_ddr. No board clock is 100 MHz, so none goes here: a build without the video macro
// (no pll_ddr) ties the slot to 0, the counts stay 0, and the host reads "no video" from a build that has none.
`ifdef MISTER_DE25_VIDEO
wire        clk_ddr_f;           // pll_ddr, running from user mode: the F2SDRAM port, ddr_axi4, our blocks beside it
wire        clk_ddr;             // clk_ddr_f through gate_ddr (the stage-2 gate's enable): ascal's Avalon side
wire        clk_100_bus = clk_ddr;
`else
wire        clk_100_bus = 1'b0;
`endif

wire        released;            // RELEASE as stage 2 sees it: lw_gp's register, once rst_lw and INIT_HOLD have ended
wire        rst_lw, rst_50, rst_sys, rst_vid, rst_ram;   // each stage-2 domain's reset (rst_fab)

wire [31:0] gp_out;              // GPO as lw_gp holds it on clk_br: the last stored word
wire [31:0] gp_out_sys;          // GPO as presented on clk_sys: the word the link front reads
wire [31:0] gp_in;               // GPI's clk_sys bits
wire [31:0] gp_in_lw;            // GPI's clk_br bits (the firewall's and the window's)

wire  [1:0] io_ver = 1;          // 0 - obsolete. 1 - optimized HPS I/O. 2,3 - reserved for future.
wire        io_wait;
wire        io_wide;
wire [15:0] io_dout;
reg  [15:0] io_dout_sys `DE25_I(16'd0);
reg         vs_wait `DE25_I(1'b0);

wire        lw_present, lw_idle, lw_idle_w, lw_held;
wire  [2:0] lw_lines;

`ifdef MISTER_OCRAM
// The OCRAM mailbox (docs/OCRAM_MAILBOX.md), as sys_top.v declares it: gp_in[26] = 1, the floor is built and its master
// runs (hps_ocram_master.sv drives it); f2h_irq[11] its EVT line, [12] the download ring's mark line.
wire        ocram_present, ocram_line;
// The master's consumer port 0 (hps_ocram_rx's walker) and its session interface. With neither ring the port is
// tied off and the OSD statistics are the constant 0; without the SECTOR tier its nets are constants.
wire        ocram_c0_req, ocram_c0_we;
wire [15:0] ocram_c0_off;
wire [31:0] ocram_c0_wdata;
wire        ocram_c0_grant, ocram_c0_done, ocram_c0_ok;
wire [31:0] ocram_c0_rdata;
wire        ocram_s_hello, ocram_s_live, ocram_s_tick, ocram_osd_bind;
wire        ocram_c0_rest, ocram_c0_fault, ocram_c0_mid, ocram_c0_open;
wire [15:0] ocram_osd_rows, ocram_osd_deepest;
wire  [2:0] ocram_sec_ask, ocram_c0_sbind;
wire        ocram_evt_stop, ocram_c0_sfault, ocram_c0_smid, ocram_c0_wide;
// The mount slots: their ring's fault and mid levels and their records to the EVT writer; constants without them.
wire        ocram_c0_mfault, ocram_c0_mmid, ocram_m_post, ocram_m_write, ocram_m_wv;
wire        ocram_m_start, ocram_m_wtake, ocram_m_pub;
wire  [7:0] ocram_m_arg;
wire [10:0] ocram_m_len;
wire [31:0] ocram_m_lba, ocram_m_wd;
wire        ocram_rq_post, ocram_rq_start;
wire [31:0] ocram_rq_lba;
`ifdef MISTER_OCRAM_EVT
// The events tier (MISTER_OCRAM_EVT): the master's ask and hps_ocram_evt's offer.
wire        ocram_e_ask, ocram_e_v;
wire [41:0] ocram_e_d;
`endif
`ifdef MISTER_OCRAM_LANE
// The capture lane (MISTER_OCRAM_LANE): the walker's capture frame, its replies, and the master's REPLY record.
wire [15:0] ocram_e_free;
wire        ocram_p_post, ocram_p_wv, ocram_p_start, ocram_p_wtake;
wire  [7:0] ocram_p_arg;
wire [10:0] ocram_p_n;
wire [31:0] ocram_p_wd;
`endif
// The download tier: the mark line (f2h_irq[12]), the ring's tail and its fault and mid levels; constants without it.
wire        ocram_mline, ocram_c0_ffault, ocram_c0_fmid;
wire [15:0] ocram_fio_tail;
// The tiers' .qsf macros as localparams (OCRAM_*_EN, the geometry, OCRAM_FIO_SELS), declared once.
`include "sys/ocram_cfg.vh"
`ifdef DE25_OCRAM_FIO_LINK
// the download player's side of lw_link
wire        ocram_fio_own, ocram_fio_hold, ocram_fio_strobe;
wire  [3:0] ocram_fio_sel;
wire [15:0] ocram_fio_din;
`endif
`ifdef DE25_SEC_XNETS
// the feeder's nets to the window's primary-slot bits (lw_sys_window's xsec_*), and to the save-slot bits
// (xmnt_*) for the mount slots
wire        xsec_en, xsec_ack, xsec_wr, xsec_reset, xsec_hps_ack, xsec_req, xsec_commit;
wire [15:0] xsec_dat;
wire [13:0] xsec_adr;
wire [31:0] xsec_lba;
wire  [1:0] xmnt_en, xmnt_ack, xmnt_hps_ack, xmnt_rd, xmnt_wr;
wire [63:0] xmnt_lba;
`endif
`ifdef MISTER_OCRAM_DISK
// the disk lane's lines to hps_io (HPS_BUS[131:95], through the window's xsec and xmnt inputs)
wire [36:0] dk_lane;
`endif
`ifdef MISTER_OCRAM_OSD
wire        ocram_osd_we;
wire [12:0] ocram_osd_addr;
wire  [7:0] ocram_osd_byte;
`endif
`ifndef DE25_OCRAM_RX_PORTS
assign ocram_c0_ffault = 1'b0;
assign ocram_c0_fmid   = 1'b0;
assign ocram_fio_tail  = 16'd0;
assign ocram_c0_sfault = 1'b0;
assign ocram_c0_smid   = 1'b0;
assign ocram_c0_sbind  = 3'd0;
assign ocram_c0_mfault = 1'b0;
assign ocram_c0_mmid   = 1'b0;
assign ocram_m_post    = 1'b0;
assign ocram_m_write   = 1'b0;
assign ocram_m_arg     = 8'd0;
assign ocram_m_len     = 11'd0;
assign ocram_m_lba     = 32'd0;
assign ocram_m_wv      = 1'b0;
assign ocram_m_wd      = 32'd0;
assign ocram_c0_wide   = 1'b0;
assign ocram_rq_post   = 1'b0;
assign ocram_rq_lba    = 32'd0;
assign ocram_c0_req   = 1'b0;
assign ocram_c0_we    = 1'b0;
assign ocram_c0_off   = 16'd0;
assign ocram_c0_wdata = 32'd0;
assign ocram_c0_rest  = 1'b1;
assign ocram_c0_fault = 1'b0;
assign ocram_c0_mid   = 1'b0;
assign ocram_c0_open  = 1'b0;
assign ocram_osd_rows = 16'd0;
assign ocram_osd_deepest = 16'd0;
`endif
`endif

wire        hdmi_tx_vs;          // the HDMI vsync: the output's with the video macro, else the core's own
`ifdef MISTER_DE25_VIDEO
wire        hdmi_tx_int_n = HDMI_TX_INT;
`else
wire        hdmi_tx_int_n = 1'b1;
`endif
reg         video_sync `DE25_I(1'b0);

wire        fb_en;
wire  [4:0] fb_fmt;
wire [11:0] fb_width;
wire [11:0] fb_height;
wire [31:0] fb_base;
wire [13:0] fb_stride;

`ifdef MISTER_DE25_VIDEO
// the video, audio and DDR path (DESIGN.md 2.5, 2.6): declared here, used from the command arms on
wire        clk_hdmi, clk_hdmi_tx, clk_audio;   // clk_hdmi_tx: pll_pix's outclk1 (PIX_TX_PS), HDMI_TX_CLK
wire        ddr_lock, pix_locked, aud_locked;
wire        ddr_recal;           // de25_pll_guard (clk_br): pll_ddr is being recalibrated, or is given up
wire        ddr_locked = ddr_lock & ~ddr_recal;   // pll_ddr's lock as every reset below sees it
wire        ddr_dead;            // clk_br: pll_ddr will not lock in this configuration
wire        ddr_ran_s;           // clk_br: the DDR master has been out of reset with RUN since configuration
wire        rst_ddr, rst_hdmi, rst_aud;
wire        scan_en;             // the scan-out block's framebuffer, as clk_sys holds it
wire [31:0] scan_base;
wire [11:0] scan_width, scan_height;
wire [13:0] scan_stride;
wire  [27:0] vbuf_address;
wire   [7:0] vbuf_burstcount;
wire         vbuf_waitrequest, vbuf_readdatavalid, vbuf_read, vbuf_write;
wire [127:0] vbuf_readdata, vbuf_writedata;
wire  [15:0] vbuf_byteenable;
wire        ddr_rerr;
wire [15:0] ddr_oob;
wire  [1:0] ddr_port_open;       // ddr_axi4's port_open (clk_ddr_f): {ram2, ram1}
wire        hdmi_init_done, hdmi_init_nack, hdmi_fan_nack;
wire  [7:0] hdmi_ba;             // scan-out HDMI_CTL 7:0 (clk_lw): the ADV7513's 0xBA for every later walk
wire        hdmi_rewalk;         // a store of 1 to HDMI_CTL bit 16, or pll_pix's new setting (clk_lw, one cycle)
wire        hdmi_rewalk_regs, pclk_rewalk, pclk_led;
assign      hdmi_rewalk = hdmi_rewalk_regs | pclk_rewalk;
wire        hdmi_no_int;         // HDMI_CTL bit 17 (clk_lw): HDMI_TX_INT starts no walk
wire        hdmi_no_poll;        // HDMI_CTL bit 18 (clk_lw): a readback only after a walk
wire [31:0] hdmi_st;             // scan-out HDMI_ST (clk_lw): de25_hdmi_out's readback and walk status
reg  [15:0] shadowmask_data `DE25_I(16'd0);
reg         shadowmask_wr   `DE25_I(1'b0);
reg   [7:0] fb_crc          `DE25_I(8'd0);
reg  [11:0] arx  `DE25_I(12'd0);
reg  [11:0] ary  `DE25_I(12'd0);
reg         arxy `DE25_I(1'b0);
`endif

/////////////////////////  Resets  ////////////////////////////////
// clk_br's reset (rst_shell) comes from de25_top. Stage 2's (rst_fab) are made here, one de25_rst_sync per
// domain, each asserted asynchronously by ninit_done | h2f_reset | ~RELEASE and released on its clock's third edge.
// Stage 2's clocks keep running after a warm reboot, so these resets take effect at once. `released` (below, behind
// init_done) comes after them and after the core's start-up hold, on clk_br's own pin: one clock for timing.

wire fab_src = ninit_done | ~hps_rst_n | ~fabric_release;

de25_rst_sync rstlw_sync(.clk(clk_lw), .src(fab_src), .q(rst_lw));
de25_rst_sync rst50_sync(.clk(clk50), .src(fab_src), .q(rst_50));
de25_rst_sync rstsys_sync(.clk(clk_sys), .src(fab_src), .q(rst_sys));
de25_rst_sync rstvid_sync(.clk(clk_vid), .src(fab_src), .q(rst_vid));
de25_rst_sync rstram_sync(.clk(ram_clk), .src(fab_src), .q(rst_ram));
// The reset of every IOPLL whose reference is clk_br: pll_ddr, and a core PLL on emu's PLL_REFCLK.
wire rst_pllddr;
de25_rst_sync rstpllddr_sync(.clk(clk_br), .src(ninit_done), .q(rst_pllddr));
`ifdef MISTER_DE25_VIDEO
// Each IOPLL's reset is synchronized on its own reference (a de25_rst_sync clocked by it) and released on that
// reference's third edge, so it leaves reset with its reference running, as the core's pll does by its por count.
// pll_up and pll_audio take clk50 (stage 2's gated BF23, from the release): rst_pllref, pll_rst (the stage-2 gate's
// own enable) on clk50 (pll_audio with DE25_LP4B_PINS: clk_br, rst_pllaud). pll_pix takes clk_pixref (V16, ungated):
// rst_pllpix, the same pll_rst on clk_pixref, so it too leaves reset at the release. pll_ddr runs from user mode
// (the F2SDRAM port needs its clock for the boot firmware's handshake after every load): its reference is clk_br
// (stage 1's gated BF23, open from user mode and through every warm reboot), its reset (rst_pllddr) ninit_done on
// clk_br, never h2f_reset, so the port's clock runs through a warm reboot. The port's reset ends at user mode and
// lock, ddr_axi4's and our blocks' beside it (rst_ddr, on the same free clock) only at the release. A warm reboot
// resets every domain with its clock running, and each domain's reset also holds until its PLL has locked.
wire rst_port, rst_pllref, rst_pllpix;
de25_rst_sync rstpll_sync(.clk(clk50), .src(pll_rst), .q(rst_pllref));
de25_rst_sync rstpix_sync(.clk(clk_pixref), .src(pll_rst), .q(rst_pllpix));
de25_rst_sync rstport_sync(.clk(clk_ddr_f), .src(ninit_done | ~hps_rst_n | ~ddr_locked), .q(rst_port));
// rst_ddr also holds while rst_lw does: the clients' reset requests (reset_req, on clk_lw) are established, so
// ddr_axi4 never leaves reset reading reset_req's power-up value through rrv_sync
de25_rst_sync rstddr_sync(.clk(clk_ddr_f), .src(fab_src | rst_lw | ~ddr_locked), .q(rst_ddr));
de25_rst_sync rsthdmi_sync(.clk(clk_hdmi), .src(fab_src | ~pix_locked), .q(rst_hdmi));
de25_rst_sync rstaud_sync(.clk(clk_audio), .src(fab_src | ~aud_locked), .q(rst_aud));
assign clk_f2s = clk_ddr_f;
assign rst_f2s = rst_port;
`ifdef MISTER_OCRAM
// The OCRAM master's HPS reset (its hps_rst_n, the DE10's h2f_rst_n): ninit_done | h2f_reset, on clk_ddr, its clock.
// Never RELEASE: no fabric reset holds the master on the DE10 either; the master starts nothing while it is seen and
// drops a transaction still unanswered when it falls. Its port's reset is rst_f2s (de25_top).
wire rst_ocram;
de25_rst_sync rstocram_sync(.clk(clk_ddr), .src(ninit_done | ~hps_rst_n | ~ddr_locked), .q(rst_ocram));
`endif
`else
assign clk_f2s = clk_br;
assign rst_f2s = rst_br;
`endif

//////////////////////  LEDs/Buttons  ///////////////////////////////////

reg [7:0] led_overtake `DE25_I(8'd0);
reg [7:0] led_state    `DE25_I(8'd0);
`ifdef MISTER_DE25_VIDEO
wire      led_locked   = pclk_led;   // pll_pix locked; while vsync_adjust=2 runs, its loop locked (as the DE10's)
`else
wire      led_locked   = 1'b0;   // no pixel PLL without the video macro
`endif

wire led_p =  led_power[1] ? ~led_power[0] : 1'b0;
wire led_d =  led_disk[1]  ? ~led_disk[0]  : ~(led_disk[0] | gp_out[29]);
wire led_u = ~led_user;

// DE10's board LED map; the DE25 LEDs' polarity is unmeasured.
`ifndef MISTER_DUAL_SDRAM
assign LED = (led_overtake & led_state) | (~led_overtake & {1'b0,led_locked,1'b0, ~led_p, 1'b0, ~led_d, 1'b0, ~led_u});

`else
wire      sdr2_blink;                // LED[7] blinks while this build's second SDRAM bus is off
assign LED = (led_overtake & led_state) | (~led_overtake & {sdr2_blink,led_locked,1'b0, ~led_p, 1'b0, ~led_d, 1'b0, ~led_u});
`endif

// No I/O board on this board: the digital-I/O flag is SW[3], as on a DE10 without one.
wire io_dig = SW[3];

`ifdef MISTER_DUAL_SDRAM
// SDRAM2_EN: SW[3], as sys_top.v's io_dig. No pin tells that a module is fitted, so the owner says so with the switch.
// Taken as it stands when the fabric is released; later a rise waits for 21 ms of it, a fall does not.
reg  [2:0] sdr2_sw  `DE25_I(3'd0);
reg  [2:0] sdr2_por `DE25_I(3'd0);
reg [24:0] sdr2_cnt `DE25_I(25'd0);
reg [19:0] sdr2_deb `DE25_I(20'd0);
reg        sdr2_en  `DE25_I(1'b0);
always @(posedge clk50) begin
	sdr2_sw  <= {sdr2_sw[1:0], io_dig};
	sdr2_cnt <= sdr2_cnt + 25'd1;
	if (~&sdr2_por) sdr2_por <= sdr2_por + 3'd1;
	sdr2_deb <= sdr2_sw[2] ? sdr2_deb + {19'd0, ~&sdr2_deb} : 20'd0;
	sdr2_en  <= sdr2_sw[2] & (sdr2_en | sdr2_por == 3'd5 | &sdr2_deb);
	if (rst_50) begin
		sdr2_sw <= 3'd0; sdr2_por <= 3'd0; sdr2_deb <= 20'd0; sdr2_en <= 1'b0; sdr2_cnt <= 25'd0;
	end
end
assign sdr2_blink = ~sdr2_en & sdr2_cnt[24];
`endif

// The keys, debounced as sys_top.v does it (a sample every 100,001 clk50 cycles, eight equal samples). The board
// debounces them too (manual §3.7.1).
reg        btn_user `DE25_I(1'b0);
reg        btn_osd  `DE25_I(1'b0);
reg [16:0] btn_div  `DE25_I(17'd0);
reg  [7:0] deb_user `DE25_I(8'd0);
reg  [7:0] deb_osd  `DE25_I(8'd0);
always @(posedge clk50) begin
	if(rst_50) begin
		btn_div  <= 0;
		deb_user <= 0;
		deb_osd  <= 0;
		btn_user <= 0;
		btn_osd  <= 0;
	end
	else begin
		btn_div <= btn_div + 1'd1;
		if(btn_div > 100000) btn_div <= 0;

		if(!btn_div) begin
			deb_user <= {deb_user[6:0], ~KEY[1]};
			if(&deb_user) btn_user <= 1;
			if(!deb_user) btn_user <= 0;

			deb_osd <= {deb_osd[6:0], ~KEY[0]};
			if(&deb_osd) btn_osd <= 1;
			if(!deb_osd) btn_osd <= 0;
		end
	end
end

/////////////////////////  HPS I/O  /////////////////////////////////////

// gp_in[31] = 0 - quick flag that FPGA is initialized (HPS reads 1 when FPGA is not in user mode)
// gp_in[26]     - the OCRAM floor is built (gp_in_lw: hps_ocram_master's present, the constant 1, with MISTER_OCRAM)
// gp_in[25] = 1 - the LW firewall answers every LW address (gp_in_lw, from hps_lw_bridge_a5)
// gp_in[24]     - the firewall's write machine holds no transaction (gp_in_lw; a read sees its own read machine busy)
// gp_in[22]     - the LW host enable is set (gp_in_lw, from lw_sys_window)
// The keys' bits are clk50 registers sampled on clk_sys, as the DE10's are (its keys are on FPGA_CLK2_50).
// (gp_in and gp_in_lw are assigned below, after io_ack's declaration)

`ifdef DE25_LANE_LINK
wire [15:0] io_din;
`else
wire [15:0] io_din = gp_out_sys[15:0];
`endif
wire        io_clk = gp_out_sys[17];
wire        io_ss0 = gp_out_sys[18];
wire        io_ss1 = gp_out_sys[19];
wire        io_ss2 = gp_out_sys[20];

`ifdef DE25_LANE_LINK
wire  [3:0] io_sel;     // {osd_vga, osd_hdmi, fpga, uio}
wire        io_strobe;
wire        io_ack;
wire  [3:0] link_sel = {io_ss1 & ~io_ss2, io_ss1 & ~io_ss0, ~io_ss1 & io_ss0, ~io_ss1 & io_ss2};   // the link's own

wire io_osd_hdmi = io_sel[2];
wire io_fpga     = io_sel[1];
wire io_uio      = io_sel[0];
wire io_osd_vga  = io_sel[3];
`else
wire io_osd_hdmi = io_ss1 & ~io_ss0;
wire io_fpga     = ~io_ss1 & io_ss0;
wire io_uio      = ~io_ss1 & io_ss2;
wire io_osd_vga  = io_ss1 & ~io_ss2;

reg  io_ack `DE25_I(1'b0);
reg  rack   `DE25_I(1'b0);
wire io_strobe = ~rack & io_clk;

always @(posedge clk_sys) begin
	if(rst_sys) begin
		rack   <= 0;
		io_ack <= 0;
	end
	else if(~(io_wait | vs_wait) | io_strobe) begin
		rack <= io_clk;
		io_ack <= rack;
	end
end
`endif

// the core's "a menu is open": the analog osd's bit, as on the DE10 (that osd itself is not on this board)
de25_osd_status osd_state
(
	.clk_sys(clk_sys),
	.io_osd(io_osd_vga),
	.io_strobe(io_strobe),
	.io_din(io_din),
	.osd_status(osd_status)
);

assign gp_in    = {1'b0, btn_user | btn[1], btn_osd | btn[0], io_dig, 2'b00, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, ~hdmi_tx_int_n, io_ver, io_ack, io_wide, io_dout | io_dout_sys};
`ifdef MISTER_OCRAM
assign gp_in_lw = {5'd0, ocram_present, lw_present, lw_idle_w, 1'b0, lw_held, 22'd0};
`else
assign gp_in_lw = {6'd0, lw_present, lw_idle_w, 1'b0, lw_held, 22'd0};
`endif

wire  [7:0] core_type  = 'hA4; // generic core.

// HPS will not communicate to core if magic is different
wire [31:0] core_magic = {24'h5CA623, core_type};

////////////////////  The command arms (sys_top.v's)  ////////////////////
// Every command a stock Main sends is decoded. Without MISTER_DE25_VIDEO the replies are the DE10's MISTER_DEBUG_NOHDMI
// ones; with it 0x40 answers words 0-7 as the DE10 does, word 2's top bit scan_en for LFB_EN (the scan-out block is
// the framebuffer's one writer). Words not answered read 0. The YC/composite command (0x41) has no target here.

reg [15:0] cfg     `DE25_I(16'd0);
reg        cfg_set `DE25_I(1'b0);
wire       vga_fb       = 0;     // no analog output on this board
`ifdef MISTER_DE25_VIDEO
wire       direct_video = 0;     // the pixel clock is pll_pix's, set per 0x20 frame: the HDMI picture is always the scaler's
`else
wire       direct_video = 1;     // no scaler
`endif
`ifdef MISTER_DE25_VIDEO
wire       audio_96k    = 1'b0;  // de25_hdmi_out's fixed ADV7513 table is 48 kHz (N 6144): no 96 kHz (README)
`else
wire       audio_96k    = cfg[6];
`endif
wire       csync_en     = cfg[3];
wire       lowlat;               // vsync_adjust=2 in effect: de25_pclk's (MISTER_DE25_SI5332), else 0

// UIO_SET_VIDEO (0x20) reply: bit 0 pixel repetition, bit 1 VRR, bits 2+ a scaler feature compiled out.
`ifdef MISTER_DISABLE_DOWNSCALE
	wire scaler_no_downscale = 1;
	wire scaler_no_vga = 0;      // no analog output on this board
`elsif MISTER_DISABLE_VGA_SCALER
	wire scaler_no_downscale = 0;
	wire scaler_no_vga = 0;
`endif

reg  [4:0] vol_att   `DE25_I(5'b11111);
reg  [1:0] vol_boost `DE25_I(2'd0);

reg [11:0] coef_addr `DE25_I(12'd0);
reg  [9:0] coef_data `DE25_I(10'd0);
reg        coef_wr   `DE25_I(1'b0);

reg [11:0] VSET       `DE25_I(12'd0);
reg [11:0] HSET       `DE25_I(12'd0);
reg        FREESCALE  `DE25_I(1'b0);
reg  [2:0] scaler_flt `DE25_I(3'd0);

reg [11:0] vs_line `DE25_I(12'd0);

// The menu's scaler drives HDMI from reset, before any host: U-Boot shows its picture through it.
`ifdef MENU_CORE
localparam SCALER_RST = 1'b1;
`else
localparam SCALER_RST = 1'b0;
`endif
reg        scaler_out `DE25_I(SCALER_RST);
reg        vrr_mode   `DE25_I(1'b0);

reg [31:0] aflt_rate `DE25_I(32'd7056000);
reg [39:0] acx       `DE25_I(40'd4258969);
reg  [7:0] acx0      `DE25_I(8'd3);
reg  [7:0] acx1      `DE25_I(8'd3);
reg  [7:0] acx2      `DE25_I(8'd1);
reg [23:0] acy0      `DE25_I(-24'd6216759);
reg [23:0] acy1      `DE25_I(24'd6143386);
reg [23:0] acy2      `DE25_I(-24'd2023767);
reg        areset    `DE25_I(1'b0);
reg [12:0] arc1x     `DE25_I(13'd0);
reg [12:0] arc1y     `DE25_I(13'd0);
reg [12:0] arc2x     `DE25_I(13'd0);
reg [12:0] arc2y     `DE25_I(13'd0);

//1920x1080@60 PCLK=148.5MHz CEA
reg  [11:0] WIDTH   `DE25_I(12'd1920);
reg  [11:0] HFP     `DE25_I(12'd88);
reg  [12:0] HS      `DE25_I(13'd48);
reg  [11:0] HBP     `DE25_I(12'd148);
reg  [11:0] HEIGHT  `DE25_I(12'd1080);
reg  [11:0] VFP     `DE25_I(12'd4);
reg  [12:0] VS      `DE25_I(13'd5);
reg  [11:0] VBP     `DE25_I(12'd36);
reg         HDMI_PR `DE25_I(1'b0);

reg        LFB_EN     `DE25_I(1'b0);
reg        LFB_FLT    `DE25_I(1'b0);
reg  [5:0] LFB_FMT    `DE25_I(6'd0);
reg [11:0] LFB_WIDTH  `DE25_I(12'd0);
reg [11:0] LFB_HEIGHT `DE25_I(12'd0);
reg [11:0] LFB_HMIN   `DE25_I(12'd0);
reg [11:0] LFB_HMAX   `DE25_I(12'd0);
reg [11:0] LFB_VMIN   `DE25_I(12'd0);
reg [11:0] LFB_VMAX   `DE25_I(12'd0);
reg [31:0] LFB_BASE   `DE25_I(32'd0);
reg [13:0] LFB_STRIDE `DE25_I(14'd0);

reg        FB_EN     `DE25_I(1'b0);
reg  [5:0] FB_FMT    `DE25_I(6'd0);
reg [11:0] FB_WIDTH  `DE25_I(12'd0);
reg [11:0] FB_HEIGHT `DE25_I(12'd0);
reg [31:0] FB_BASE   `DE25_I(32'd0);
reg [13:0] FB_STRIDE `DE25_I(14'd0);

reg  [7:0] frame_cnt `DE25_I(8'd0);

// sys_top.v's block-local registers of the command arms, at module scope
reg  [7:0] cmd     `DE25_I(8'd0);
reg        has_cmd `DE25_I(1'b0);
reg  [7:0] cnt     `DE25_I(8'd0);
reg        vs_d0   `DE25_I(1'b0);
reg        vs_d1   `DE25_I(1'b0);
reg        vs_d2   `DE25_I(1'b0);
reg  [4:0] acx_att `DE25_I(5'd0);
reg  [1:0] sl_r    `DE25_I(2'd0);
`ifdef MISTER_DE25_VIDEO
// command 0x20's PLL words (sys_top.v's pairs): M, N, C and word 9 bit 15, handed to de25_pclk at the frame's end
reg  [5:0] pw_a   `DE25_I(6'd0);
reg [15:0] pw_lo  `DE25_I(16'd0);
reg [17:0] pf_m   `DE25_I(18'd0);
reg [17:0] pf_n   `DE25_I(18'd0);
reg [17:0] pf_c   `DE25_I(18'd0);
reg        pf_adj `DE25_I(1'b0);
reg        pf_got `DE25_I(1'b0);
reg        pf_go  `DE25_I(1'b0);
wire       pf_busy;
`endif

always@(posedge clk_sys) begin
	if(rst_sys) begin
		coef_wr <= 0;
		coef_addr <= 0;
		coef_data <= 0;
		sl_r <= 0;
		has_cmd <= 0;
		cmd <= 0;
		cnt <= 0;
		areset <= 0;
		acx_att <= 0;
		io_dout_sys <= 0;
		vs_wait <= 0;
		vs_d0 <= 0;
		vs_d1 <= 0;
		vs_d2 <= 0;
		cfg <= 0;
		cfg_set <= 0;
		scaler_out <= SCALER_RST;
		{HDMI_PR,vrr_mode} <= 0;
		WIDTH <= 1920; HFP <= 88; HS <= 48; HBP <= 148;
		HEIGHT <= 1080; VFP <= 4; VS <= 5; VBP <= 36;
		{LFB_EN,LFB_FLT,LFB_FMT} <= 0;
		LFB_BASE <= 0;
		LFB_WIDTH <= 0;
		LFB_HEIGHT <= 0;
		LFB_HMIN <= 0;
		LFB_HMAX <= 0;
		LFB_VMIN <= 0;
		LFB_VMAX <= 0;
		LFB_STRIDE <= 0;
		{led_overtake, led_state} <= 0;
		vol_att <= 5'b11111;
		vol_boost <= 0;
		VSET <= 0;
		{FREESCALE,HSET} <= 0;
		scaler_flt <= 0;
		vs_line <= 0;
		aflt_rate <= 7056000;
		acx  <= 4258969;
		acx0 <= 3;
		acx1 <= 3;
		acx2 <= 1;
		acy0 <= -24'd6216759;
		acy1 <=  24'd6143386;
		acy2 <= -24'd2023767;
		arc1x <= 0;
		arc1y <= 0;
		arc2x <= 0;
		arc2y <= 0;
`ifdef MISTER_DE25_VIDEO
		shadowmask_wr <= 0;
		shadowmask_data <= 0;
		fb_crc <= 0;
		{pw_a, pw_lo, pf_m, pf_n, pf_c, pf_adj, pf_got, pf_go} <= 0;
`endif
	end
	else begin
		coef_wr <= 0;
`ifdef MISTER_DE25_VIDEO
		if(pf_go & ~pf_busy) pf_go <= 0;
		shadowmask_wr <= 0;
		fb_crc <= {scan_en, FB_EN, FB_FMT}
				^ FB_WIDTH[7:0]  ^ FB_WIDTH[11:8]
				^ FB_HEIGHT[7:0] ^ FB_HEIGHT[11:8]
				^ arx[7:0] ^ arx[11:8] ^ arxy
				^ ary[7:0] ^ ary[11:8];
`endif
		sl_r <= FB_EN ? 2'b00 : scanlines;

		if(~io_uio) begin
`ifdef MISTER_DE25_VIDEO
			if(has_cmd && cmd == 'h20 && pf_got) {pf_go, pf_got} <= 2'b10;
`endif
			has_cmd <= 0;
			cmd <= 0;
			areset <= 0;
			acx_att <= 0;
			acx <= acx >> acx_att;
			io_dout_sys <= 0;
		end
		else
		if(io_strobe) begin
			io_dout_sys <= 0;
			if(!has_cmd) begin
				has_cmd <= 1;
				cmd <= io_din[7:0];
				cnt <= 0;
				if(io_din[7:0] == 'h30) vs_wait <= 1;
				if(io_din[7:0] == 'h39) begin
					aflt_rate <= 7056000;
					acx  <= 4258969;
					acx0 <= 3;
					acx1 <= 3;
					acx2 <= 1;
					acy0 <= -24'd6216759;
					acy1 <=  24'd6143386;
					acy2 <= -24'd2023767;
					areset <= 1;
					io_dout_sys <= 'b11;
				end
`ifdef MISTER_DISABLE_DOWNSCALE
				if(io_din[7:0] == 'h20) io_dout_sys <= {12'd0, scaler_no_vga, scaler_no_downscale, 2'b11};
`elsif MISTER_DISABLE_VGA_SCALER
				if(io_din[7:0] == 'h20) io_dout_sys <= {12'd0, scaler_no_vga, scaler_no_downscale, 2'b11};
`else
				if(io_din[7:0] == 'h20) io_dout_sys <= 'b11;
`endif
`ifdef MISTER_DISABLE_ADAPTIVE
				if(io_din[7:0] == 'h2B) io_dout_sys <= {fb_en, sl_r, 4'b0110};
`else
				if(io_din[7:0] == 'h2B) io_dout_sys <= {fb_en, sl_r, 4'b0111};
`endif
				if(io_din[7:0] == 'h2F) io_dout_sys <= 1;
				if(io_din[7:0] == 'h3E) io_dout_sys <= 1;
`ifdef MISTER_DE25_VIDEO
				if(io_din[7:0] == 'h40) io_dout_sys <= fb_crc;
`endif
				if(io_din[7:0] == 'h42) io_dout_sys <= {1'b1, frame_cnt};
				if(io_din[7:0] == 'h44) io_dout_sys <= 1;
			end
			else begin
				cnt <= cnt + 1'd1;
				if(cmd == 1) begin
					cfg <= io_din;
					cfg_set <= 1;
					scaler_out <= 1;
				end
				if(cmd == 'h20) begin
					cfg_set <= 0;
					if(cnt<8) begin
						case(cnt[2:0])
							0: {HDMI_PR,vrr_mode,WIDTH} <= {io_din[15:14], io_din[11:0]};
							1: HFP    <= io_din[11:0];
							2: HS     <= {io_din[15], io_din[11:0]};
							3: HBP    <= io_din[11:0];
							4: HEIGHT <= io_din[11:0];
							5: VFP    <= io_din[11:0];
							6: VS     <= {io_din[15],io_din[11:0]};
							7: VBP    <= io_din[11:0];
						endcase
					end
`ifdef MISTER_DE25_VIDEO
					else begin
						if(cnt[1:0]==0) pw_a <= io_din[5:0];
						if(cnt == 8) pf_adj <= io_din[15];
						if(cnt[1:0]==1) pw_lo <= io_din;
						if(cnt[1:0]==2) begin
							case(pw_a)
								4: pf_m <= {io_din[1:0], pw_lo};
								3: pf_n <= {io_din[1:0], pw_lo};
								5: pf_c <= {io_din[1:0], pw_lo};
								default: ;
							endcase
							pf_got <= 1;
							cnt[2:0] <= 3'b100;
						end
					end
`endif
				end
				if(cmd == 'h2F) begin
					case(cnt[3:0])
						0: {LFB_EN,LFB_FLT,LFB_FMT} <= {io_din[15], io_din[14], io_din[5:0]};
						1: LFB_BASE[15:0]  <= io_din[15:0];
						2: LFB_BASE[31:16] <= io_din[15:0];
						3: LFB_WIDTH       <= io_din[11:0];
						4: LFB_HEIGHT      <= io_din[11:0];
						5: LFB_HMIN        <= io_din[11:0];
						6: LFB_HMAX        <= io_din[11:0];
						7: LFB_VMIN        <= io_din[11:0];
						8: LFB_VMAX        <= io_din[11:0];
						9: LFB_STRIDE      <= io_din[13:0];
					endcase
				end
				if(cmd == 'h25) {led_overtake, led_state} <= io_din;
				if(cmd == 'h26) vol_att <= io_din[4:0];
				if(cmd == 'h27) VSET <= io_din[11:0];
				if(cmd == 'h2A) begin
					if(cnt[0]) {coef_wr,coef_data} <= {1'b1,io_din[9:0]};
					else coef_addr <= io_din[11:0];
				end
				if(cmd == 'h2B) scaler_flt <= io_din[2:0];
				if(cmd == 'h37) {FREESCALE,HSET} <= {io_din[15],io_din[11:0]};
				if(cmd == 'h38) vs_line <= io_din[11:0];
				if(cmd == 'h39) begin
					case(cnt[3:0])
						 0: {vol_boost,acx_att} <= io_din[6:0];
						 1: aflt_rate[15:0]  <= io_din;
						 2: aflt_rate[31:16] <= io_din;
						 3: acx[15:0]        <= io_din;
						 4: acx[31:16]       <= io_din;
						 5: acx[39:32]       <= io_din[7:0];
						 6: acx0             <= io_din[7:0];
						 7: acx1             <= io_din[7:0];
						 8: acx2             <= io_din[7:0];
						 9: acy0[15:0]       <= io_din;
						10: acy0[23:16]      <= io_din[7:0];
						11: acy1[15:0]       <= io_din;
						12: acy1[23:16]      <= io_din[7:0];
						13: acy2[15:0]       <= io_din;
						14: acy2[23:16]      <= io_din[7:0];
					endcase
				end
				if(cmd == 'h3A) begin
					case(cnt[3:0])
						 0: arc1x <= io_din[12:0];
						 1: arc1y <= io_din[12:0];
						 2: arc2x <= io_din[12:0];
						 3: arc2y <= io_din[12:0];
					endcase
				end
`ifdef MISTER_DE25_VIDEO
				if(cmd == 'h3E) {shadowmask_wr,shadowmask_data} <= {1'b1, io_din};
				if(cmd == 'h40) begin
					case(cnt[3:0])
						0: io_dout_sys <= {arxy, arx};
						1: io_dout_sys <= {arxy, ary};
						2: io_dout_sys <= {scan_en, FB_EN, FB_FMT};  // the DE10's LFB_EN: scan_en, as fb_crc has it
						3: io_dout_sys <= FB_WIDTH;
						4: io_dout_sys <= FB_HEIGHT;
						5: io_dout_sys <= FB_BASE[15:0];
						6: io_dout_sys <= FB_BASE[31:16];
						7: io_dout_sys <= FB_STRIDE;
					endcase
				end
`endif
			end
		end

		vs_d0 <= hdmi_tx_vs;
		if(vs_d0 == hdmi_tx_vs) vs_d1 <= vs_d0;

		vs_d2 <= vs_d1;
		if(~vs_d2 & vs_d1) vs_wait <= 0;
	end
end

reg vs_r   `DE25_I(1'b0);
reg vs_old `DE25_I(1'b0);
always @(posedge clk_sys) begin
	if(rst_sys) begin
		vs_r      <= 0;
		vs_old    <= 0;
		frame_cnt <= 0;
	end
	else begin
		vs_r <= vs_fix;
		if(vs_r == vs_fix) vs_old <= vs_r;
		if(~vs_old & vs_r) frame_cnt <= frame_cnt + 1'd1;
	end
end

always @(posedge clk_sys) begin
	if(rst_sys) begin
		FB_EN     <= 0;
		FB_FMT    <= 0;
		FB_WIDTH  <= 0;
		FB_HEIGHT <= 0;
		FB_BASE   <= 0;
		FB_STRIDE <= 0;
	end
	else begin
`ifdef MISTER_DE25_VIDEO
		// the scan-out block is the one writer (DESIGN.md 2.6): 0x2F's LFB_* reach emu, never ascal
		FB_EN <= scan_en | fb_en;
		if(scan_en) begin
			FB_FMT    <= 6'b010110;  // XRGB8888: 32 bpp, R in bits 23:16 (ascal's R/B swap)
			FB_WIDTH  <= scan_width;
			FB_HEIGHT <= scan_height;
			FB_BASE   <= scan_base;
			FB_STRIDE <= scan_stride;
		end
`else
		FB_EN <= LFB_EN | fb_en;
		if(LFB_EN) begin
			FB_FMT    <= LFB_FMT;
			FB_WIDTH  <= LFB_WIDTH;
			FB_HEIGHT <= LFB_HEIGHT;
			FB_BASE   <= LFB_BASE;
			FB_STRIDE <= LFB_STRIDE;
		end
`endif
		else begin
			FB_FMT    <= fb_fmt;
			FB_WIDTH  <= fb_width;
			FB_HEIGHT <= fb_height;
			FB_BASE   <= fb_base;
			FB_STRIDE <= fb_stride;
		end
	end
end

///////////////////////////  RESET  ///////////////////////////////////
// sysmem's reset on the DE10: the fabric's start (here the release, then INIT_HOLD+1 clk_lw cycles), the HPS's
// fabric reset, and the latch below, which rst_lw sets.

wire hps_hold;
de25_rst_sync hps_sync(.clk(clk_lw), .src(~hps_rst_n), .q(hps_hold));

reg [20:0] init_cnt  `DE25_I(21'd0);
reg        init_done `DE25_I(1'b0);
always @(posedge clk_lw) begin
	if(rst_lw) begin
		init_cnt  <= 0;
		init_done <= 0;
	end
	else if(~init_done) begin
		init_cnt <= init_cnt + 1'd1;
		if(init_cnt == INIT_HOLD) init_done <= 1;
	end
end
// SHELL_STAT.released and the window's mask: a host that waits for it cannot mount into RESET. Not ~reset: the
// latch below opens on GPO, which the host stores only after this bit.
assign released = fabric_release & ~rst_lw & init_done;

// The fabric-side memory's status for the shell page (clk_br): SHELL_STAT's two bits and CRAM_STAT.
wire        cram_clr;
`ifdef MISTER_DE25_DDRAM2_FB
`ifndef MISTER_DE25_DDRAM2
MISTER_DE25_DDRAM2_FB_needs_MISTER_DE25_DDRAM2 de25_ddram2_fb_guard();
`endif
`endif
`ifdef MISTER_DE25_DDRAM2_SELF_HOLD
`ifndef MISTER_DE25_DDRAM2
MISTER_DE25_DDRAM2_SELF_HOLD_needs_MISTER_DE25_DDRAM2 de25_ddram2_self_hold_guard();
`endif
`endif
`ifdef MISTER_DE25_RATES
`ifndef MISTER_DE25_VIDEO
MISTER_DE25_RATES_needs_MISTER_DE25_VIDEO de25_rates_guard();
`endif
`endif
`ifdef MISTER_DE25_DDRAM2_LL
`ifndef MISTER_DE25_DDRAM2
MISTER_DE25_DDRAM2_LL_needs_MISTER_DE25_DDRAM2 de25_ddram2_ll_guard();
`endif
`endif
`ifdef MISTER_DE25_DDRAM2_AP
`ifndef MISTER_DE25_DDRAM2_LL
MISTER_DE25_DDRAM2_AP_needs_MISTER_DE25_DDRAM2_LL de25_ddram2_ap_guard();
`endif
`endif
`ifdef MISTER_DE25_DDRAM2_FAST
`ifndef MISTER_DE25_DDRAM2_LL
MISTER_DE25_DDRAM2_FAST_needs_MISTER_DE25_DDRAM2_LL de25_ddram2_fast_guard();
`endif
// ddr_axi4 does not close at the fast clock, and the scaler's reads are on clk_ddr
`ifdef MISTER_DE25_DDRAM2_CPU
MISTER_DE25_DDRAM2_FAST_excludes_MISTER_DE25_DDRAM2_CPU de25_ddram2_fast_cpu_guard();
`endif
`ifdef MISTER_DE25_DDRAM2_FB
MISTER_DE25_DDRAM2_FAST_excludes_MISTER_DE25_DDRAM2_FB de25_ddram2_fast_fb_guard();
`endif
`endif
`ifdef DE25_LP4B
`ifndef MISTER_DE25_VIDEO
MISTER_DE25_DDRAM2_needs_MISTER_DE25_VIDEO de25_lp4b_guard();
`endif
`ifdef MISTER_DE25_DDRAM2_CPU
wire        cram_nr_ev = h2f_ram_nr_ev;
`else
wire        cram_nr_ev = 1'b0;
`endif
wire        cram_ready, cram_fail, cram_rerr, cram_core_open;
wire [15:0] cram_tcal;
wire [12:0] cram_diag;
reg         cram_nr_q      `DE25_I(1'b0);   // CRAM_STAT bit 0
reg         cram_ready_lwx `DE25_I(1'b0);   // cram_ready, registered for its crossing to clk_lw
always @(posedge clk_br) begin
	if(rst_br) begin
		cram_nr_q      <= 1'b0;
		cram_ready_lwx <= 1'b0;
	end
	else begin
		cram_nr_q      <= (cram_nr_q & ~cram_clr) | cram_nr_ev;
		cram_ready_lwx <= cram_ready;
	end
end
wire  [1:0] cram_st   = {cram_fail, cram_ready};
wire [31:0] cram_stat = {cram_tcal, cram_diag, cram_core_open, cram_rerr, cram_nr_q};
`else
wire  [1:0] cram_st   = 2'd0;
wire [31:0] cram_stat = 32'd0;
`endif

reg       reset_req `DE25_I(1'b1);
reg [1:0] resetd    `DE25_I(2'd0);
reg [1:0] resetd2   `DE25_I(2'd0);
reg       old_reset `DE25_I(1'b1);
`ifdef MISTER_DE25_DDRAM2_SELF_HOLD
// the core holds its own DDRAM2 users until DDRAM2_BUSY first falls: the link and the rest run during calibration
assign reset = ~init_done | hps_hold | reset_req;
`elsif MISTER_DE25_DDRAM2
// the core is held until its DDRAM2 serves (and again for good if the memory fails)
wire        cram_ok_lw;
lw_sync #(.W(1)) cram_ok_sync(.clk(clk_lw), .d(cram_ready_lwx), .q(cram_ok_lw));
assign reset = ~init_done | hps_hold | reset_req | ~cram_ok_lw;
`else
assign reset = ~init_done | hps_hold | reset_req;
`endif

always @(posedge clk_lw) begin
	if(rst_lw) begin
		reset_req <= 1;
		old_reset <= 1;
		resetd    <= 0;
		resetd2   <= 0;
	end
	else begin
		//latch the reset
		old_reset <= reset;
		if(~old_reset & reset) reset_req <= 1;

		//special combination to set/clear the reset
		//preventing of accidental reset control
		if(resetd==1) reset_req <= 1;
		if(resetd==2 && resetd2==0) reset_req <= 0;

		resetd  <= gp_out[31:30];
		resetd2 <= resetd;
	end
end

////////////////////  LW BRIDGE  ///////////////////////////////////
// The LW bridge (512 MB at 0x2000_0000, 2 MiB of it Buildroot's mister_lw_bridge node): hps_lw_bridge_a5 answers
// every address and puts the low 2 MiB on the register bus. lw_gp holds the shell block and the link pair at
// 0x1_0000 (outside the window: the bootstrap), lw_sys_window the `SYS_LW_CAPS window at 0x4_0000. The read word
// is lw_gp's on its page, else the window's (0xDEADBEEF outside every block); lw_gp owns that mux, and while not
// `released` it reads 0xDEADBEEF outside the page and drops the store. Both modules answer in fixed cycles: a GPO
// store is posted (lw_gp queues it for clk_sys, which stops before the release), so no access waits on the core.

wire [20:0] lw_raddr, lw_waddr;
wire        lw_write;
wire [31:0] lw_rdata, lw_wdata;
wire  [3:0] lw_be;
wire [383:46] lw_bus;
wire        lw_wburst, lw_hrst, lw_idv;
wire  [1:0] lw_freed;
wire [31:0] win_rdata;
wire        win_write, win_wburst;   // lw_gp: the firewall's stores outside the shell page, while released
wire [31:0] sysw_rdata;              // lw_sys_window's word
wire        sysw_write, sysw_wburst; // the stores lw_sys_window takes
// MISTER_DE25_UART: page 0x1_8000 is de25_uart's (docs/DE25-UART.md), in front of every other page's word
wire        uart_rsel, uart_wsel, uart_irq;
wire [31:0] uart_rdata;
`ifdef MISTER_DE25_UART
localparam [31:0] DE25_CAP_SER = 32'd1 << `DE25_CAP_UART;
`else
localparam [31:0] DE25_CAP_SER = 32'd0;
assign uart_rsel  = 1'b0;
assign uart_wsel  = 1'b0;
assign uart_irq   = 1'b0;
assign uart_rdata = 32'd0;
`endif

// Stage 2's side of lw_gp's port (DESIGN.md 2.4, "Who decodes what"): page 0x1_2000 (DE25_FB_PAGE) is the scan-out
// block, under MISTER_DE25_VIDEO; everything else is lw_sys_window's. Without the macro the page is the window's,
// which answers 0xDEADBEEF there, and SHELL_CAPS bit 2 is 0.
`ifdef MISTER_DE25_VIDEO
`ifdef DE25_LP4B
`ifdef MISTER_DE25_DDRAM2_CPU
localparam [31:0] DE25_CAP_CRAM = (32'd1 << `DE25_CAP_CORE_RAM) | (32'd1 << `DE25_CAP_CORE_RAM_CPU);
`else
localparam [31:0] DE25_CAP_CRAM = 32'd1 << `DE25_CAP_CORE_RAM;
`endif
`else
localparam [31:0] DE25_CAP_CRAM = 32'd0;
`endif
`ifdef MISTER_DE25_SI5332
localparam [31:0] DE25_CAP_SI = 32'd1 << `DE25_CAP_SI5332;
`else
localparam [31:0] DE25_CAP_SI = 32'd0;
`endif
// page 0x1_5000 (DE25_RATE_PAGE): a core with several clock rates (de25_rate_shell, docs/DE25-RATES.md)
`ifdef MISTER_DE25_RATES
localparam [31:0] DE25_CAP_RT = 32'd1 << `DE25_CAP_RATES;
wire        rate_rsel = (lw_raddr[20:12] == `DE25_RATE_PAGE);
wire        rate_wsel = (lw_waddr[20:12] == `DE25_RATE_PAGE);
wire [31:0] rate_rdata;
wire [31:0] sysr_rdata = rate_rsel ? rate_rdata : sysw_rdata;
`else
localparam [31:0] DE25_CAP_RT = 32'd0;
wire        rate_wsel = 1'b0;
wire [31:0] sysr_rdata = sysw_rdata;
`endif
`ifdef MISTER_DE25_STREAM
localparam [31:0] DE25_CAP_ST = 32'd1 << `DE25_CAP_STREAM;
`else
localparam [31:0] DE25_CAP_ST = 32'd0;
`endif
localparam [31:0] DE25_CAPS = (32'd1 << `DE25_CAP_PAIR) | (32'd1 << `DE25_CAP_DDR) | (32'd1 << `DE25_CAP_HDMI) |
                              (32'd1 << `DE25_CAP_AUDIO) | (32'd1 << `DE25_CAP_HDMI_CTL) | DE25_CAP_CRAM |
                              (32'd1 << `DE25_CAP_PCLK) | DE25_CAP_SI | DE25_CAP_RT | DE25_CAP_ST |
                              (32'd1 << `DE25_CAP_SAVE);
// page 0x1_3000 (DE25_PCLK_PAGE): de25_pclk's, read in place of the scan-out block's page
wire        pclk_rsel = (lw_raddr[20:12] == `DE25_PCLK_PAGE);
wire        pclk_wsel = (lw_waddr[20:12] == `DE25_PCLK_PAGE);
wire [31:0] pclk_rdata;
wire        fbr_rsel = (lw_raddr[20:12] == `DE25_FB_PAGE) | pclk_rsel;
wire        fbr_wsel = (lw_waddr[20:12] == `DE25_FB_PAGE) | pclk_wsel;
wire [31:0] fbr_rdata, fbr_rdata_fb;
assign fbr_rdata = pclk_rsel ? pclk_rdata : fbr_rdata_fb;
wire        fbr_show;
wire [39:0] fbr_base;
wire [11:0] fbr_width, fbr_height;
wire [15:0] fbr_stride;
`ifdef MISTER_DE25_LP4B_PROBE
// bench: page 0x1_4000 (DE25_LP4B_PAGE) is de25_lp4b_probe's
wire        lp4b_rsel = (lw_raddr[20:12] == `DE25_LP4B_PAGE);
wire        lp4b_wsel = (lw_waddr[20:12] == `DE25_LP4B_PAGE);
wire [31:0] lp4b_rdata;
assign win_rdata   = fbr_rsel ? fbr_rdata : lp4b_rsel ? lp4b_rdata : sysr_rdata;
assign sysw_write  = win_write  & ~fbr_wsel & ~lp4b_wsel & ~rate_wsel;
assign sysw_wburst = win_wburst & ~fbr_wsel & ~lp4b_wsel & ~rate_wsel;
`else
assign win_rdata   = fbr_rsel ? fbr_rdata : sysr_rdata;
assign sysw_write  = win_write  & ~fbr_wsel & ~rate_wsel;
assign sysw_wburst = win_wburst & ~fbr_wsel & ~rate_wsel;
`endif

wire [15:0] scan_frames;
wire        scan_accepted, scan_idle, scan_black, scan_rd_err, hdmi_done_lw, hdmi_nack_lw, hdmi_fan_nack_lw;
lw_sync #(.W(3)) hdmi_st_sync(.clk(clk_lw), .d({hdmi_init_done, hdmi_init_nack, hdmi_fan_nack}),
                              .q({hdmi_done_lw, hdmi_nack_lw, hdmi_fan_nack_lw}));

de25_fb_scan #(.SCR_LO(ASCAL_RAMBASE), .SCR_HI(ASCAL_RAMBASE + 3 * ASCAL_RAMSIZE), .TOP(DDR_WIN_HI), .OFS(DDR_WIN_OFS),
               .BURST(ASCAL_BURST)) fb_scan
(
	.clk(clk_lw),
	.rst(rst_lw),
	.wr(win_write & fbr_wsel & ~pclk_wsel),
	.fb_show(fbr_show),
	.fb_base(fbr_base),
	.fb_width(fbr_width),
	.fb_height(fbr_height),
	.fb_stride(fbr_stride),
	.vs(hdmi_tx_vs),
	.frames(scan_frames),
	.accepted(scan_accepted),
	.idle(scan_idle),
	.black(scan_black),
	.rd_err(scan_rd_err),
	.clk_sys(clk_sys),
	.rst_sys(rst_sys),
	.sys_en(scan_en),
	.sys_base(scan_base),
	.sys_width(scan_width),
	.sys_height(scan_height),
	.sys_stride(scan_stride),
	.clk_ddr(clk_ddr_f),
	.rst_ddr(rst_ddr),
	.vbuf_address(vbuf_address),
	.vbuf_read(vbuf_read),
	.vbuf_waitrequest(vbuf_waitrequest),
	.rerr(ddr_rerr),
	.oob(ddr_oob)
);

de25_fb_regs fb_regs
(
	.clk(clk_lw),
	.rst(rst_lw),
	.raddr(lw_raddr),
	.rdata(fbr_rdata_fb),
	.waddr(lw_waddr),
	.write(win_write & fbr_wsel & ~pclk_wsel),
	.wdata(lw_wdata),
	.be(lw_be),
	.fb_show(fbr_show),
	.fb_base(fbr_base),
	.fb_width(fbr_width),
	.fb_height(fbr_height),
	.fb_stride(fbr_stride),
	.st_frames(scan_frames),
	.st_fan_nack(hdmi_fan_nack_lw),
	.st_nack(hdmi_nack_lw),
	.st_done(hdmi_done_lw),
	.st_scale(3'd0),             // the scaler scales
	.st_accepted(scan_accepted),
	.st_idle(scan_idle),
	.ev_rd_err(scan_rd_err),
	.ev_underrun(1'b0),          // never set here (ascal has no underrun output)
	.hdmi_ba(hdmi_ba),
	.hdmi_rewalk(hdmi_rewalk_regs),
	.hdmi_no_int(hdmi_no_int),
	.hdmi_no_poll(hdmi_no_poll),
	.st_hdmi(hdmi_st)
);
`ifdef MISTER_DE25_LP4B_PROBE
// Bench: the fabric-side LPDDR4 behind its own EMIF, its calibration timer and a memory test (clk_ddr_f, clk_br).
de25_lp4b_probe lp4b
(
	.clk_br(clk_br),
	.ninit_done(ninit_done),
	.clk_axi(clk_ddr_f),
	.axi_locked(ddr_locked),
	.clk_lw(clk_lw),
	.rst_lw(rst_lw),
	.raddr(lw_raddr),
	.rdata(lp4b_rdata),
	.waddr(lw_waddr),
	.write(win_write & lp4b_wsel),
	.wdata(lw_wdata),
	.rst_br(rst_br),
	.h2f_en(h2f_ram_en),
	.h2f_address(h2f_ram_address),
	.h2f_burstcount(h2f_ram_burstcount),
	.h2f_waitrequest(h2f_ram_waitrequest),
	.h2f_readdata(h2f_ram_readdata),
	.h2f_readdatavalid(h2f_ram_readdatavalid),
	.h2f_read(h2f_ram_read),
	.h2f_writedata(h2f_ram_writedata),
	.h2f_byteenable(h2f_ram_byteenable),
	.h2f_write(h2f_ram_write),
	.LPDDR4B_REFCLK_p(LPDDR4B_REFCLK_p),
	.LPDDR4B_CS_n(LPDDR4B_CS_n),
	.LPDDR4B_CA(LPDDR4B_CA),
	.LPDDR4B_CK(LPDDR4B_CK),
	.LPDDR4B_CK_n(LPDDR4B_CK_n),
	.LPDDR4B_CKE(LPDDR4B_CKE),
	.LPDDR4B_DM(LPDDR4B_DM),
	.LPDDR4B_DQ(LPDDR4B_DQ),
	.LPDDR4B_DQS(LPDDR4B_DQS),
	.LPDDR4B_DQS_n(LPDDR4B_DQS_n),
	.LPDDR4B_RESET_n(LPDDR4B_RESET_n),
	.LPDDR4B_RZQ(LPDDR4B_RZQ)
);
`endif
`else
localparam [31:0] DE25_CAPS = (32'd1 << `DE25_CAP_PAIR) | (32'd1 << `DE25_CAP_SAVE);
assign win_rdata   = sysw_rdata;
assign sysw_write  = win_write;
assign sysw_wburst = win_wburst;
`endif
wire  [1:0] save_stat;               // lw_gp's SAVE_STAT word and its clear, on clk_br
wire        save_clr;
wire        ddr_run;
`ifdef MISTER_DE25_VIDEO
wire        ddr_run_d, ddr_idle_d;   // ddr_axi4's run and idle (clk_ddr_f) and their clk_br crossings
wire        ddr_idle_s;
lw_sync #(.W(1)) ddr_run_sync(.clk(clk_ddr_f), .d(ddr_run), .q(ddr_run_d));
lw_sync #(.W(1)) ddr_idle_sync(.clk(clk_br), .d(ddr_idle_d), .q(ddr_idle_s));
// Idle too: a master never out of reset with RUN issued nothing, and with RUN 0 for 64 cycles it cannot start
// (ddr_idle_d is 0 in its reset, which does not end without pll_ddr's lock; docs/DE25.md, "Run and idle").
reg   [6:0] run0_n    `DE25_I(7'd0);
wire        ddr_idle  = ddr_idle_s | (run0_n[6] & ~ddr_ran_s);
always @(posedge clk_br) begin
	if (rst_br | ddr_run) run0_n <= 7'd0;
	else if (~run0_n[6])  run0_n <= run0_n + 1'd1;
end
// DDR_STAT (shell word 0x01C, from shell version 2) on clk_br: the three bits cross from their clk_ddr_f register
// dstat_lwx through lw_sync, the oob count through one lw_xfer (its hold register lwsrc_d), so its 16 bits arrive
// together. Before the release rst_ddr holds them at 0. Bits 31:19, the PLLs' (pll_st), need no clock but clk_br.
reg   [2:0] dstat_lwx `DE25_I(3'd0);   // {ram2 open, ram1 open, rerr}: clk_ddr_f
wire  [2:0] dstat_br;
wire [15:0] doob_br;
always @(posedge clk_ddr_f) dstat_lwx <= rst_ddr ? 3'd0 : {ddr_port_open, ddr_rerr};
lw_sync #(.W(3)) dstat_sync(.clk(clk_br), .d(dstat_lwx), .q(dstat_br));
lw_xfer #(.W(16)) doob_xfer(.s_clk(clk_ddr_f), .s_go(1'b1), .s_d(ddr_oob), .s_busy(), .d_clk(clk_br), .d_q(doob_br),
                            .d_v());
wire [12:0] pll_st;
wire [31:0] ddr_stat = {pll_st, dstat_br, doob_br};
`else
wire        ddr_idle = 1'b1;     // no DDR master without the video macro
wire [31:0] ddr_stat = 32'd0;    // nor its status
`endif


hps_lw_bridge_a5 hps_lw_bridge
(
	.clk(clk_br),
	.rst(rst_br),
	.hps_rst_n(hps_rst_n),
	.lw_hrst(lw_hrst),
	.lw_freed(lw_freed),
	.present(lw_present),
	.idle(lw_idle),
	.idle_w(lw_idle_w),

	.awid(h2f_lw_awid),
	.awaddr(h2f_lw_awaddr),
	.awlen(h2f_lw_awlen),
	.awsize(h2f_lw_awsize),
	.awburst(h2f_lw_awburst),
	.awlock(h2f_lw_awlock),
	.awcache(h2f_lw_awcache),
	.awprot(h2f_lw_awprot),
	.awvalid(h2f_lw_awvalid),
	.awready(h2f_lw_awready),
	.wdata(h2f_lw_wdata),
	.wstrb(h2f_lw_wstrb),
	.wlast(h2f_lw_wlast),
	.wvalid(h2f_lw_wvalid),
	.wready(h2f_lw_wready),
	.bid(h2f_lw_bid),
	.bresp(h2f_lw_bresp),
	.bvalid(h2f_lw_bvalid),
	.bready(h2f_lw_bready),
	.arid(h2f_lw_arid),
	.araddr(h2f_lw_araddr),
	.arlen(h2f_lw_arlen),
	.arsize(h2f_lw_arsize),
	.arburst(h2f_lw_arburst),
	.arlock(h2f_lw_arlock),
	.arcache(h2f_lw_arcache),
	.arprot(h2f_lw_arprot),
	.arvalid(h2f_lw_arvalid),
	.arready(h2f_lw_arready),
	.rid(h2f_lw_rid),
	.rdata(h2f_lw_rdata),
	.rresp(h2f_lw_rresp),
	.rlast(h2f_lw_rlast),
	.rvalid(h2f_lw_rvalid),
	.rready(h2f_lw_rready),

	.lw_raddr(lw_raddr),
	.lw_rdata(lw_rdata),
	.lw_waddr(lw_waddr),
	.lw_write(lw_write),
	.lw_wdata(lw_wdata),
	.lw_be(lw_be),
	.lw_wburst(lw_wburst)
);

lw_gp #(.CAPS(DE25_CAPS | DE25_CAP_SER)) lw_gp
(
	.clk(clk_br),
	.rst(rst_br),
	.lw_hrst(lw_hrst),
	.lw_raddr(lw_raddr),
	.bus_rdata(lw_rdata),
	.win_rdata(uart_rsel ? uart_rdata : win_rdata),
	.lw_waddr(lw_waddr),
	.lw_write(lw_write),
	.lw_wburst(lw_wburst),
	.lw_wdata(lw_wdata),
	.lw_be(lw_be),
	.win_write(win_write),
	.win_wburst(win_wburst),
	.released(released),
	.fabric_release(fabric_release),
	.gp_out(gp_out),
	.clk_sys(clk_sys),
	.rst_sys(rst_sys),
	.gp_out_sys(gp_out_sys),
	.gp_in(gp_in),
	.gp_in_lw(gp_in_lw),
	.core_magic(core_magic),
	.ddr_run(ddr_run),
	.ddr_idle(ddr_idle | ~released),   // no host sets RUN before `released` (docs/DE25.md, step 5): nothing outstanding
	.ddr_stat(ddr_stat),
	.cram(cram_st),
	.cram_stat(cram_stat),
	.cram_clr(cram_clr),
	.save_stat(save_stat),
	.save_clr(save_clr)
);

// SAVE_STAT: hps_io's "no write to the save memory in this cycle" on HPS_BUS[383], 0 from an hps_io without it
de25_save_dirty save_dirty
(
	.clk_sys(clk_sys),
	.rst_sys(rst_sys),
	.quiet(lw_bus[383]),
	.clk(clk_br),
	.rst(rst_br),
	.clr(save_clr),
	.stat(save_stat)
);

// GPO[31] = 0, the ID view or the core reset through GPO, as a clk_lw level: it clears the LW host enable and
// refuses it. gp_out is the last stored word, so the level does not lag the store.
de25_rst_sync lw_idv_sync
(
	.clk(clk_lw),
	.src(~gp_out[31]),
	.q(lw_idv)
);

// The tiers the core builds (its .qsf macros), mapped to lw_sys_window's parameters as sys_top.v maps them.
`ifdef MISTER_LW_PAD
localparam        LW_PAD_EN    = 1;
`else
localparam        LW_PAD_EN    = 0;
`endif
`ifdef MISTER_LW_EVT
localparam        LW_EVT_EN    = 1;
`else
localparam        LW_EVT_EN    = 0;
`endif
`ifdef DE25_OSD_PORTS
localparam        LW_OSD_EN    = 1;
`else
localparam        LW_OSD_EN    = 0;
`endif
// The OCRAM SECTOR feeder drives the primary slot's bits through the window (MISTER_OCRAM_SECTOR_SLOT).
`ifdef DE25_SEC_XNETS
localparam        LW_SEC_EXT   = 1;
localparam  [1:0] LW_MNT_EXT   = OCRAM_MNT_EN;
`elsif MISTER_OCRAM_DISK
localparam        LW_SEC_EXT   = 1;
localparam  [1:0] LW_MNT_EXT   = 2'b11;
`else
localparam        LW_SEC_EXT   = 0;
localparam  [1:0] LW_MNT_EXT   = 2'd0;
`endif
`ifdef MISTER_LW_SECTOR_SLOT
localparam        LW_SEC_EN    = 1;
localparam [31:0] LW_SEC_SLOT  = `MISTER_LW_SECTOR_SLOT;
`else
localparam        LW_SEC_EN    = 0;
localparam [31:0] LW_SEC_SLOT  = 32'd1;
`endif
`ifdef MISTER_LW_SECTOR_FRAME
localparam [31:0] LW_SEC_FRAME = `MISTER_LW_SECTOR_FRAME;
`else
localparam [31:0] LW_SEC_FRAME = 32'd128;
`endif
`ifdef MISTER_LW_SECTOR_GAP
localparam [31:0] LW_SEC_GAP   = `MISTER_LW_SECTOR_GAP;
`else
localparam [31:0] LW_SEC_GAP   = 32'd2;
`endif
`ifdef MISTER_LW_BLKSZ
localparam  [2:0] LW_BLKSZ     = `MISTER_LW_BLKSZ;
`else
localparam  [2:0] LW_BLKSZ     = 3'd2;
`endif
`ifdef MISTER_LW_SAVE0_SLOT
localparam        LW_SAVE0_EN    = 1;
localparam [31:0] LW_SAVE0_SLOT  = `MISTER_LW_SAVE0_SLOT;
`else
localparam        LW_SAVE0_EN    = 0;
localparam [31:0] LW_SAVE0_SLOT  = 32'hE;
`endif
`ifdef MISTER_LW_SAVE0_WSRC
localparam [31:0] LW_SAVE0_WSRC  = `MISTER_LW_SAVE0_WSRC;
`else
localparam [31:0] LW_SAVE0_WSRC  = 32'd0;
`endif
`ifdef MISTER_LW_SAVE0_EXTENT
localparam [31:0] LW_SAVE0_EXT   = `MISTER_LW_SAVE0_EXTENT;
`else
localparam [31:0] LW_SAVE0_EXT   = 32'd0;
`endif
`ifdef MISTER_LW_SAVE0_FRAME
localparam [31:0] LW_SAVE0_FRAME = `MISTER_LW_SAVE0_FRAME;
`else
localparam [31:0] LW_SAVE0_FRAME = 32'd256;
`endif
`ifdef MISTER_LW_SAVE0_LBA_BITS
localparam [31:0] LW_SAVE0_LBAB  = `MISTER_LW_SAVE0_LBA_BITS;
`else
localparam [31:0] LW_SAVE0_LBAB  = 32'd32;
`endif
`ifdef MISTER_LW_SAVE1_SLOT
localparam        LW_SAVE1_EN    = 1;
localparam [31:0] LW_SAVE1_SLOT  = `MISTER_LW_SAVE1_SLOT;
`else
localparam        LW_SAVE1_EN    = 0;
localparam [31:0] LW_SAVE1_SLOT  = 32'hF;
`endif
`ifdef MISTER_LW_SAVE1_WSRC
localparam [31:0] LW_SAVE1_WSRC  = `MISTER_LW_SAVE1_WSRC;
`else
localparam [31:0] LW_SAVE1_WSRC  = 32'd0;
`endif
`ifdef MISTER_LW_SAVE1_EXTENT
localparam [31:0] LW_SAVE1_EXT   = `MISTER_LW_SAVE1_EXTENT;
`else
localparam [31:0] LW_SAVE1_EXT   = 32'd0;
`endif
`ifdef MISTER_LW_SAVE1_FRAME
localparam [31:0] LW_SAVE1_FRAME = `MISTER_LW_SAVE1_FRAME;
`else
localparam [31:0] LW_SAVE1_FRAME = 32'd256;
`endif
`ifdef MISTER_LW_SAVE1_LBA_BITS
localparam [31:0] LW_SAVE1_LBAB  = `MISTER_LW_SAVE1_LBA_BITS;
`else
localparam [31:0] LW_SAVE1_LBAB  = 32'd32;
`endif

`ifdef MISTER_LW_LANE
localparam        LW_LANE_EN   = 1;
wire        lane_own, lane_hold, lane_strobe;
wire  [3:0] lane_sel;
wire [15:0] lane_din;
`else
localparam        LW_LANE_EN   = 0;
`endif

`ifdef DE25_OSD_PORTS
// the OSDBUF writer's bytes to the HDMI osd's osd_buffer port (with the video macro; else no osd takes them)
wire        lw_osd_we;
wire [12:0] lw_osd_addr;
wire  [7:0] lw_osd_byte;
`endif

// The WORDS block (MISTER_LW_WORDS = the core's role count): its role table and words, to and from emu.
`ifdef MISTER_LW_WORDS
wire [32*`MISTER_LW_WORDS-1:0] lw_words_role, lw_words_rd;
wire        lw_words_we;
wire  [3:0] lw_words_wi;
wire [31:0] lw_words_wd;
wire        lw_words_tick;
`endif

lw_sys_window #(
	.PAD_EN(LW_PAD_EN), .EVT_EN(LW_EVT_EN), .OSD_EN(LW_OSD_EN),
	.SEC_EN(LW_SEC_EN), .SEC_SLOT(LW_SEC_SLOT), .SEC_FRAME(LW_SEC_FRAME), .SEC_GAP(LW_SEC_GAP), .BLKSZ(LW_BLKSZ),
	.SAVE0_EN(LW_SAVE0_EN), .SAVE0_SLOT(LW_SAVE0_SLOT), .SAVE0_WSRC(LW_SAVE0_WSRC), .SAVE0_EXT(LW_SAVE0_EXT),
	.SAVE0_FRAME(LW_SAVE0_FRAME), .SAVE0_LBA_BITS(LW_SAVE0_LBAB),
	.SAVE1_EN(LW_SAVE1_EN), .SAVE1_SLOT(LW_SAVE1_SLOT), .SAVE1_WSRC(LW_SAVE1_WSRC), .SAVE1_EXT(LW_SAVE1_EXT),
	.SAVE1_FRAME(LW_SAVE1_FRAME), .SAVE1_LBA_BITS(LW_SAVE1_LBAB),
	.LANE_EN(LW_LANE_EN),
	.SEC_EXT(LW_SEC_EXT),
	.MNT_EXT(LW_MNT_EXT)
`ifdef MISTER_LW_WORDS
	, .WORDS_N(`MISTER_LW_WORDS)
`endif
) lw_sys_window
(
	.clk(clk_lw),
	.lw_raddr(lw_raddr),
	.lw_rdata(sysw_rdata),
	.lw_waddr(lw_waddr),
	.lw_write(sysw_write & ~uart_wsel),
	.lw_wdata(lw_wdata),
	.lw_be(lw_be),
	.lw_wburst(sysw_wburst & ~uart_wsel),
	.lw_hrst(lw_hrst | rst_lw),          // the HPS's reset, or stage 2's: the window starts from its reset state
	.lw_freed(lw_freed),
	.lw_idv(lw_idv),
	.held(lw_held),
	.lines(lw_lines),
	.clk_sys(clk_sys),
	.hps_lw(lw_bus),
	.io_wide(io_wide),
`ifdef DE25_OSD_PORTS
	.osd_sel({1'b0, io_osd_hdmi}),           // one osd on this board, the HDMI one
	.osd_view(gp_out_sys[31]),
	.osd_we(lw_osd_we),
	.osd_addr(lw_osd_addr),
	.osd_byte(lw_osd_byte),
`else
	.osd_sel(2'b00),
	.osd_view(1'b0),
	.osd_we(),
	.osd_addr(),
	.osd_byte(),
`endif
`ifdef MISTER_LW_LANE
	.lane_busy(|link_sel | ~gp_out_sys[31]),   // a select, or the ID view: no lane frame starts
	.lane_wait(io_wait | vs_wait),
	.lane_dout(io_dout | io_dout_sys),
	.lane_own(lane_own),
	.lane_hold(lane_hold),
	.lane_sel(lane_sel),
	.lane_strobe(lane_strobe),
	.lane_din(lane_din),
`else
	.lane_busy(1'b0),
	.lane_wait(1'b0),
	.lane_dout(16'd0),
	.lane_own(),
	.lane_hold(),
	.lane_sel(),
	.lane_strobe(),
	.lane_din(),
`endif
`ifdef DE25_SEC_XNETS
	.xsec_en(xsec_en),
	.xsec_ack(xsec_ack),
	.xsec_wr(xsec_wr),
	.xsec_dat(xsec_dat),
	.xsec_adr(xsec_adr),
	.xsec_reset(xsec_reset),
	.xsec_hps_ack(xsec_hps_ack),
	.xsec_req(xsec_req),
	.xsec_lba(xsec_lba),
	.xsec_commit(xsec_commit),
	.xmnt_en(xmnt_en),
	.xmnt_ack(xmnt_ack),
	.xmnt_hps_ack(xmnt_hps_ack),
	.xmnt_rd(xmnt_rd),
	.xmnt_wr(xmnt_wr),
	.xmnt_lba(xmnt_lba)
`elsif MISTER_OCRAM_DISK
	.xsec_en(dk_lane[0]),                      // the lane's bits in HPS_BUS's order
	.xsec_ack(dk_lane[1]),
	.xsec_wr(dk_lane[2]),
	.xsec_dat(dk_lane[18:3]),
	.xsec_adr(dk_lane[32:19]),
	.xsec_reset(),
	.xsec_hps_ack(),
	.xsec_req(),
	.xsec_lba(),
	.xsec_commit(),
	.xmnt_en({dk_lane[35], dk_lane[33]}),
	.xmnt_ack({dk_lane[36], dk_lane[34]}),
	.xmnt_hps_ack(),
	.xmnt_rd(),
	.xmnt_wr(),
	.xmnt_lba()
`else
	.xsec_en(1'b0),
	.xsec_ack(1'b0),
	.xsec_wr(1'b0),
	.xsec_dat(16'd0),
	.xsec_adr(14'd0),
	.xsec_reset(),
	.xsec_hps_ack(),
	.xsec_req(),
	.xsec_lba(),
	.xsec_commit(),
	.xmnt_en(2'd0),
	.xmnt_ack(2'd0),
	.xmnt_hps_ack(),
	.xmnt_rd(),
	.xmnt_wr(),
	.xmnt_lba()
`endif
`ifdef MISTER_LW_WORDS
	,
	.words_role(lw_words_role),
	.words_rd(lw_words_rd),
	.words_we(lw_words_we),
	.words_wi(lw_words_wi),
	.words_wd(lw_words_wd),
	.words_tick(lw_words_tick)
`endif
);

// The link front (lw_link, sys/lw_lane.sv): the link's own selects, strobe and ack, or the player's while it plays a
// frame, the LW lane's (MISTER_LW_LANE) or the OCRAM download player's (MISTER_OCRAM_FIO).
`ifdef DE25_LANE_LINK
lw_link lw_link
(
	.clk_sys(clk_sys),
	.l_sel(link_sel),
	.l_clk(io_clk),
	.l_din(gp_out_sys[15:0]),
	.l_wait(io_wait | vs_wait),
`ifdef DE25_OCRAM_FIO_LINK
	.p_own(ocram_fio_own),
	.p_hold(ocram_fio_hold),
	.p_sel(ocram_fio_sel),
	.p_strobe(ocram_fio_strobe),
	.p_din(ocram_fio_din),
`else
	.p_own(lane_own),
	.p_hold(lane_hold),
	.p_sel(lane_sel),
	.p_strobe(lane_strobe),
	.p_din(lane_din),
`endif
	.io_sel(io_sel),
	.io_strobe(io_strobe),
	.io_din(io_din),
	.io_ack(io_ack)
);
`endif

////////////////////////////  OCRAM MAILBOX (MISTER_OCRAM)  ////////////////////////////
// sys_top.v's OCRAM floor and tiers (docs/OCRAM_MAILBOX.md), the shared modules unchanged. The master and the rings'
// consumer run on clk_ddr (pll_ddr's 100 MHz through gate_ddr: no edge before the first release), the DE10's clk_100m
// slot, so MISTER_OCRAM_POLL keeps its period. Their bus, registered on clk_ddr, leaves as the ocram_* ports for
// de25_top's de25_f2h_ocram on the port's clock, clk_ddr_f: the same pll_ddr output ungated, so the path is timed.
// GPO reaches them as lw_gp's clk_br word, a register: the master's own lw_arst cells and hps_ocram_rx's
// ocram_xing take its bits as they take the Cyclone V's GPO.
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_DISK
wire        dk_rest, dk_fault, dk_mid, dk_bound, dk_req, dk_we, dk_grant, dk_done;
wire [15:0] dk_off, dk_etail, dk_ehead;
wire [31:0] dk_wdata, dk_hdr, dk_wd;
wire        dk_post, dk_wv, dk_start, dk_wtake, dk_pub;
`endif
hps_ocram_master #(.SEC_SLOT(OCRAM_SEC_SLOT), .SEC_FRAME(OCRAM_SEC_FRAME), .SEC_GAP(OCRAM_SEC_GAP),
                   .SEC_BLKSZ(OCRAM_BLKSZ), .FIO_RING(OCRAM_FIO_RING), .FIO_GAP(OCRAM_FIO_GAP),
                   .FIO_SELS(OCRAM_FIO_SELS),
                   .MNT0_SLOT(OCRAM_MNT0_SLOT), .MNT1_SLOT(OCRAM_MNT1_SLOT), .MNT_FRAME(OCRAM_MNT_FRAME)) ocram_master
(
	.clk(clk_ddr),
	.hps_rst_n(~rst_ocram),
	.gp_out(gp_out),                     // lw_gp's clk_br word: bits 31 and 28 (DIAG 27, 26) enter through lw_arst cells

	.present(ocram_present),
	.line(ocram_line),

	.c0_req(ocram_c0_req),
	.c0_we(ocram_c0_we),
	.c0_off(ocram_c0_off),
	.c0_wdata(ocram_c0_wdata),
	.c0_grant(ocram_c0_grant),
	.c0_done(ocram_c0_done),
	.c0_ok(ocram_c0_ok),
	.c0_rdata(ocram_c0_rdata),
	.s_hello(ocram_s_hello),
	.s_live(ocram_s_live),
	.s_tick(ocram_s_tick),
	.osd_bind(ocram_osd_bind),
	.c0_rest(ocram_c0_rest),
	.c0_fault(ocram_c0_fault),
	.c0_mid(ocram_c0_mid),
	.c0_open(ocram_c0_open),
	.osd_rows(ocram_osd_rows),
	.osd_deepest(ocram_osd_deepest),
	.sec_ask(ocram_sec_ask),
	.evt_stop(ocram_evt_stop),
	.c0_sfault(ocram_c0_sfault),
	.c0_smid(ocram_c0_smid),
	.c0_sbind(ocram_c0_sbind),
	.c0_wide(ocram_c0_wide),
	.rq_post(ocram_rq_post),
	.rq_lba(ocram_rq_lba),
	.rq_start(ocram_rq_start),
	.c0_mfault(ocram_c0_mfault),
	.c0_mmid(ocram_c0_mmid),
	.m_post(ocram_m_post),
	.m_write(ocram_m_write),
	.m_arg(ocram_m_arg),
	.m_len(ocram_m_len),
	.m_lba(ocram_m_lba),
	.m_wv(ocram_m_wv),
	.m_wd(ocram_m_wd),
	.m_start(ocram_m_start),
	.m_wtake(ocram_m_wtake),
	.m_pub(ocram_m_pub),
	.f_tail(ocram_fio_tail),
	.c0_ffault(ocram_c0_ffault),
	.c0_fmid(ocram_c0_fmid),
	.mark_line(ocram_mline),
`ifdef MISTER_OCRAM_EVT
	.e_ask(ocram_e_ask),
	.e_v(ocram_e_v),
	.e_d(ocram_e_d),
`else
	.e_ask(),
	.e_v(1'b0),
	.e_d(42'd0),
`endif
`ifdef MISTER_OCRAM_LANE
	.e_free(ocram_e_free),
	.p_post(ocram_p_post),
	.p_arg(ocram_p_arg),
	.p_n(ocram_p_n),
	.p_wv(ocram_p_wv),
	.p_wd(ocram_p_wd),
	.p_start(ocram_p_start),
	.p_wtake(ocram_p_wtake),
`else
	.e_free(),
	.p_post(1'b0),
	.p_arg(8'd0),
	.p_n(11'd0),
	.p_wv(1'b0),
	.p_wd(32'd0),
	.p_start(),
	.p_wtake(),
`endif
`ifdef MISTER_OCRAM_DISK
	.dk_rest(dk_rest),
	.dk_fault(dk_fault),
	.dk_mid(dk_mid),
	.dk_bound(dk_bound),
	.dk_req(dk_req),
	.dk_we(dk_we),
	.dk_off(dk_off),
	.dk_wdata(dk_wdata),
	.dk_grant(dk_grant),
	.dk_done(dk_done),
	.dk_post(dk_post),
	.dk_hdr(dk_hdr),
	.dk_wv(dk_wv),
	.dk_wd(dk_wd),
	.dk_start(dk_start),
	.dk_wtake(dk_wtake),
	.dk_pub(dk_pub),
	.dk_etail(dk_etail),
	.dk_ehead(dk_ehead),
`endif

	.awid(ocram_awid),
	.awaddr(ocram_awaddr),
	.awlen(ocram_awlen),
	.awsize(ocram_awsize),
	.awburst(ocram_awburst),
	.awlock(ocram_awlock),
	.awcache(ocram_awcache),
	.awprot(ocram_awprot),
	.awuser(ocram_awuser),
	.awvalid(ocram_awvalid),
	.awready(ocram_awready),
	.wid(ocram_wid),
	.wdata(ocram_wdata),
	.wstrb(ocram_wstrb),
	.wlast(ocram_wlast),
	.wvalid(ocram_wvalid),
	.wready(ocram_wready),
	.bid(8'd0),                          // de25_f2h_ocram's IDs are 0: the response IDs are not read
	.bresp(ocram_bresp),
	.bvalid(ocram_bvalid),
	.bready(ocram_bready),
	.arid(ocram_arid),
	.araddr(ocram_araddr),
	.arlen(ocram_arlen),
	.arsize(ocram_arsize),
	.arburst(ocram_arburst),
	.arlock(ocram_arlock),
	.arcache(ocram_arcache),
	.arprot(ocram_arprot),
	.aruser(ocram_aruser),
	.arvalid(ocram_arvalid),
	.arready(ocram_arready),
	.rid(8'd0),
	.rdata(ocram_rdata),
	.rresp(ocram_rresp),
	.rlast(1'b1),                        // one beat a read
	.rvalid(ocram_rvalid),
	.rready(ocram_rready)
);

`ifdef MISTER_OCRAM_DISK
// The disk lane (docs/DE25-DISK.md): every sd_* slot of the core over ring 4 and the EVT ring.
de25_disk disk
(
	.clk(clk_ddr),
	.s_live(ocram_s_live),
	.s_tick(ocram_s_tick),
	.evt_stop(ocram_evt_stop),
	.c_bound(dk_bound),
	.c_rest(dk_rest),
	.c_fault(dk_fault),
	.c_mid(dk_mid),
	.c_req(dk_req),
	.c_we(dk_we),
	.c_off(dk_off),
	.c_wdata(dk_wdata),
	.c_grant(dk_grant),
	.c_done(dk_done),
	.c_ok(ocram_c0_ok),
	.c_rdata(ocram_c0_rdata),
	.r_post(dk_post),
	.r_hdr(dk_hdr),
	.r_wv(dk_wv),
	.r_wd(dk_wd),
	.r_start(dk_start),
	.r_wtake(dk_wtake),
	.r_pub(dk_pub),
	.e_tail(dk_etail),
	.e_head_nx(dk_ehead),
	.gp_view(gp_out[31]),
	.gp_run(gp_out[28]),
	.clk_sys(clk_sys),
	.f_lane(lw_bus[218:132]),
	.t_lane(dk_lane)
);
`endif

`ifdef DE25_OCRAM_RX_PORTS
// The host-to-core rings' consumer (hps_ocram_rx.sv): ROW records into the HDMI osd's osd_buffer (the one osd on
// this board), and with the SECTOR tier the FRAME records into one hps_io slot through the window's xsec nets.
`ifdef MISTER_OCRAM_OSD
wire [1:0] ocram_osd_sel = {1'b0, io_osd_hdmi};
`endif
hps_ocram_rx #(.ROWS(OCRAM_OSD_ROWS), .OSD_EN(OCRAM_OSD_EN), .SEC_EN(OCRAM_SEC_EN), .FRAME(OCRAM_SEC_FRAME),
               .GAP(OCRAM_SEC_GAP), .FIO_EN(OCRAM_FIO_EN), .FIO_RING(OCRAM_FIO_RING), .FIO_GAP(OCRAM_FIO_GAP),
               .MNT_EN(OCRAM_MNT_EN), .MFRAME(OCRAM_MNT_FRAME), .BLKSZ(OCRAM_BLKSZ), .FIO_SELS(OCRAM_FIO_SELS)
`ifdef MISTER_LW_WORDS
               , .WORDS_N(`MISTER_LW_WORDS)
`endif
               ) ocram_rx
(
	.clk(clk_ddr),
	.clk_sys(clk_sys),
	.gp_out25(gp_out[25]),

	.s_hello(ocram_s_hello),
	.s_live(ocram_s_live),
	.s_tick(ocram_s_tick),
	.bind_en(ocram_osd_bind),
	.sec_ask(ocram_sec_ask),
	.evt_stop(ocram_evt_stop),
	.c_sfault(ocram_c0_sfault),
	.c_smid(ocram_c0_smid),
	.c_sbind(ocram_c0_sbind),
	.c_wide(ocram_c0_wide),
	.rq_post(ocram_rq_post),
	.rq_lba(ocram_rq_lba),
	.rq_start(ocram_rq_start),
	.c_rest(ocram_c0_rest),
	.c_fault(ocram_c0_fault),
	.c_mid(ocram_c0_mid),
	.c_open(ocram_c0_open),
	.osd_rows(ocram_osd_rows),
	.osd_deepest(ocram_osd_deepest),
	.f_tail(ocram_fio_tail),
	.c_ffault(ocram_c0_ffault),
	.c_fmid(ocram_c0_fmid),
	.c_mfault(ocram_c0_mfault),
	.c_mmid(ocram_c0_mmid),
	.m_post(ocram_m_post),
	.m_write(ocram_m_write),
	.m_arg(ocram_m_arg),
	.m_len(ocram_m_len),
	.m_lba(ocram_m_lba),
	.m_wv(ocram_m_wv),
	.m_wd(ocram_m_wd),
	.m_start(ocram_m_start),
	.m_wtake(ocram_m_wtake),
	.m_pub(ocram_m_pub),
`ifdef MISTER_OCRAM_LANE
	.p_post(ocram_p_post),
	.p_arg(ocram_p_arg),
	.p_n(ocram_p_n),
	.p_wv(ocram_p_wv),
	.p_wd(ocram_p_wd),
	.e_free(ocram_e_free),
	.p_start(ocram_p_start),
	.p_wtake(ocram_p_wtake),
	.l_dout(io_dout | io_dout_sys),           // the link's reply word, as gp_in carries it to the HPS
`else
	.p_post(),
	.p_arg(),
	.p_n(),
	.p_wv(),
	.p_wd(),
	.e_free(16'd0),
	.p_start(1'b0),
	.p_wtake(1'b0),
	.l_dout(16'd0),
`endif

	.c_req(ocram_c0_req),
	.c_we(ocram_c0_we),
	.c_off(ocram_c0_off),
	.c_wdata(ocram_c0_wdata),
	.c_grant(ocram_c0_grant),
	.c_done(ocram_c0_done),
	.c_ok(ocram_c0_ok),
	.c_rdata(ocram_c0_rdata),

`ifdef MISTER_OCRAM_OSD
	.sel(ocram_osd_sel),
	.view(gp_out_sys[31]),
	.we(ocram_osd_we),
	.addr(ocram_osd_addr),
	.dbyte(ocram_osd_byte),
`else
	.sel(2'b00),
	.view(1'b0),
	.we(),
	.addr(),
	.dbyte(),
`endif
`ifdef DE25_SEC_XNETS
	.x_reset(xsec_reset),
	.x_hps_ack(xsec_hps_ack),
	.x_req(xsec_req),
	.x_lba(xsec_lba),
	.x_commit(xsec_commit),
	.x_wide(io_wide),
	.x_en(xsec_en),
	.x_ack(xsec_ack),
	.x_wr(xsec_wr),
	.x_dat(xsec_dat),
	.x_adr(xsec_adr),
	.xm_hps_ack(xmnt_hps_ack),
	.xm_rd(xmnt_rd),
	.xm_wr(xmnt_wr),
	.xm_lba(xmnt_lba),
	.xm_cnt(12'd0),                        // the save-slot bits carry no blk_cnt: one block a request
	.xm_en(xmnt_en),
	.xm_ack(xmnt_ack),
`else
	.x_reset(1'b0),
	.x_hps_ack(1'b0),
	.x_req(1'b0),
	.x_lba(32'd0),
	.x_commit(1'b0),
	.x_wide(1'b0),
	.x_en(),
	.x_ack(),
	.x_wr(),
	.x_dat(),
	.x_adr(),
	.xm_hps_ack(2'd0),
	.xm_rd(2'd0),
	.xm_wr(2'd0),
	.xm_lba(64'd0),
	.xm_cnt(12'd0),
	.xm_en(),
	.xm_ack(),
`endif
`ifdef DE25_OCRAM_FIO_LINK
	.l_busy(|link_sel | ~gp_out_sys[31]),       // a select, or the ID view: no download frame starts
	.l_wait(io_wait | vs_wait),
	.l_own(ocram_fio_own),
	.l_hold(ocram_fio_hold),
	.l_sel(ocram_fio_sel),
	.l_strobe(ocram_fio_strobe),
	.l_din(ocram_fio_din)
`else
	.l_busy(1'b0),
	.l_wait(1'b0),
	.l_own(),
	.l_hold(),
	.l_sel(),
	.l_strobe(),
	.l_din()
`endif
`ifdef MISTER_LW_WORDS
	,
	.w_tick(lw_words_tick)                    // the WORDS sweep: C_IDX[1] waits a full one after a record
`endif
);
`endif

`ifdef MISTER_OCRAM_EVT
// The OCRAM events tier's port (MISTER_OCRAM_EVT): hps_io's offer on HPS_BUS[374:333] to the master, and the take
// on HPS_BUS[382], which nothing else drives.
wire        ocram_e_take;
hps_ocram_evt ocram_evt
(
	.clk(clk_ddr), .ask(ocram_e_ask), .e_v(ocram_e_v), .e_d(ocram_e_d),
	.clk_sys(clk_sys), .o_d(lw_bus[374:333]), .take(ocram_e_take)
);
assign lw_bus[382] = ocram_e_take;
`endif
`endif

// The osd write port's bytes (osd.v's lw_we/lw_addr/lw_byte): the OCRAM writer's when it writes, else the LW
// writer's. The host binds one writer, so the two never meet in a legal session.
`ifdef DE25_OSD_WPORTS
wire        osd_we;
wire [12:0] osd_addr;
wire  [7:0] osd_byte;
`ifdef DE25_OCRAM_OSD_PORTS
`ifdef DE25_OSD_PORTS
assign osd_we   = ocram_osd_we | lw_osd_we;
assign osd_addr = ocram_osd_we ? ocram_osd_addr : lw_osd_addr;
assign osd_byte = ocram_osd_we ? ocram_osd_byte : lw_osd_byte;
`else
assign osd_we   = ocram_osd_we;
assign osd_addr = ocram_osd_addr;
assign osd_byte = ocram_osd_byte;
`endif
`else
assign osd_we   = lw_osd_we;
assign osd_addr = lw_osd_addr;
assign osd_byte = lw_osd_byte;
`endif
`endif

// f2h_irq[7+k] = LW line ordinal k, level-high (the LW directory's LINE words); [1] the core's video_sync line,
// [0] the HDMI vsync, as on the DE10. With MISTER_OCRAM, [11] the OCRAM EVT ring's line (framework ordinal 4) and
// [12] the download ring's mark line (ordinal 5; 0 without MISTER_OCRAM_FIO), the DE10's bits. f2h_irq[N] is GIC
// SPI 17+N on this board by the DTS (unverified on a board): 28 and 29 here, where the DE10's are 51 and 52.
// [22], ordinal 15: de25_uart's line (0 without MISTER_DE25_UART).
`ifdef MISTER_OCRAM
assign f2h_irq = {51'd0, ocram_mline, ocram_line, lw_lines, 6'd0, video_sync, hdmi_tx_vs} | {41'd0, uart_irq, 22'd0};
`else
assign f2h_irq = {53'd0, lw_lines, 6'd0, video_sync, hdmi_tx_vs} | {41'd0, uart_irq, 22'd0};
`endif

///////////////////////////  VIDEO: the sync fix and video_sync, both builds  ///////////////////////////
// Without the video macro there is no scaler: the HDMI vsync is the core's own, so the link's 0x30 (wait for
// vsync) completes, and the HPS_BUS video lines carry the core's raw picture.

de25_sync_fix sync_v(.clk(clk_vid), .rst(rst_vid), .sync_in(vs_emu), .sync_out(vs_fix));
de25_sync_fix sync_h(.clk(clk_vid), .rst(rst_vid), .sync_in(hs_emu), .sync_out(hs_fix));

`ifndef MISTER_DE25_VIDEO
assign lowlat      = 1'b0;
assign CAM_I2C_SCL = 1'bz;
assign CAM_I2C_SDA = 1'bz;
assign hdmi_tx_vs = vs_fix;
assign clk_ihdmi  = clk_vid;
assign ce_hpix    = ce_pix;
assign hde_emu    = de_emu;
assign hhs_fix    = hs_fix;
assign hvs_fix    = vs_fix;
`endif

reg [11:0] line_cnt  `DE25_I(12'd0);
reg [11:0] sync_line `DE25_I(12'd0);
reg  [1:0] hs_cnt    `DE25_I(2'd0);
reg        old_hs    `DE25_I(1'b0);
always @(posedge clk_vid) begin
	if(rst_vid) begin
		old_hs     <= 0;
		video_sync <= 0;
		line_cnt   <= 0;
		sync_line  <= 0;
		hs_cnt     <= 0;
	end
	else begin
		old_hs <= hs_fix;
		if(~old_hs & hs_fix) begin

			video_sync <= (sync_line == line_cnt);

			line_cnt <= line_cnt + 1'd1;
			if(~hs_cnt[1]) begin
				hs_cnt <= hs_cnt + 1'd1;
				if(hs_cnt[0]) begin
					sync_line <= (line_cnt - vs_line);
					line_cnt <= 0;
				end
			end
		end

		if(de_emu) hs_cnt <= 0;
	end
end

`ifdef MISTER_DE25_VIDEO

///////////////////////////  VIDEO, AUDIO, DDR (MISTER_DE25_VIDEO)  ///////////////////////////
// sys_top.v's HDMI path with the DE10's command arms: the core's picture through scanlines into ascal, ascal's
// output through the shadow mask and the osd to de25_hdmi_out, on pll_pix, which de25_pclk reconfigures from each
// 0x20 frame's M/N/C (docs/DE25-VIDEO-INTERFACE.md; no direct video). ascal's Avalon side is ddr_axi4's vbuf; the core's
// DDRAM is ram1, ddr_svc (the framebuffer palette) is ram2 on clk_audio. No ALSA (the DE10's ALSA rides the HPS's
// SPI master, which this HPS subsystem does not export), no analog or S/PDIF output, no YC.

`ifdef MISTER_FB
	`ifdef MISTER_FB_PALETTE
		wire        fb_pal_clk;
		wire  [7:0] fb_pal_a;
		wire [23:0] fb_pal_d;
		wire [23:0] fb_pal_q;
		wire        fb_pal_wr;
	`endif
	wire   fb_force_blank;
	wire   hdmi_vbl_v;              // ascal's o_vbl (clk_hdmi), read on clk_vid as sys_top.v reads it
	reg    fb_vbl `DE25_I(1'b0);
	always @(posedge clk_vid) begin
		if(rst_vid) fb_vbl <= 0;
		else fb_vbl <= hdmi_vbl_v;
	end
`else
	assign fb_en = 0;
	assign fb_fmt = 0;
	assign fb_width = 0;
	assign fb_height = 0;
	assign fb_base = 0;
	assign fb_stride = 0;
`endif

// pll_ddr, pll_pix, pll_audio: our IOPLLs (de25/ip/make-ip.sh). Route A: pll_ddr on clk_br (BF23, open from user
// mode, so the F2SDRAM port runs before the release), pll_audio on clk50 (BF23, gated), pll_pix alone on V16's pad.
// gate_ddr (de25_clkgate) gives the shared text clk_ddr with no edge before the release, as gate_fab does for stage 2.

// de25_pll_guard watches pll_ddr's lock and recalibrates it when it does not come (docs/DE25_PLL.md, 2.6); only
// with DE25_LP4B_PINS, where make-ip.sh gives the IP its reconfiguration port
wire        ddr_prst, avl_hold_lwx, pix_own;
`ifdef MISTER_DE25_RATES
wire        rate_own;                // a core's de25_rate_seq is at work on its PLL
`endif
wire  [8:0] ddr_avl_address;
wire        ddr_avl_read, ddr_avl_write;
wire  [7:0] ddr_avl_writedata;
`ifdef DE25_LP4B_PINS
localparam integer DDR_RECAL = 1;
wire  [7:0] ddr_avl_readdata;
`else
localparam integer DDR_RECAL = 0;
wire  [7:0] ddr_avl_readdata = 8'd0;
`endif
wire        rst_dini;                // clk_ddr_f, from ninit_done alone
de25_rst_sync  rstdini_sync(.clk(clk_ddr_f), .src(ninit_done), .q(rst_dini));
reg         ddr_ran_lwx;             // set in the cycle the master could first see RUN out of its reset
always @(posedge clk_ddr_f or posedge rst_dini)
	if (rst_dini) ddr_ran_lwx <= 1'b0;
	else if (~rst_ddr & ddr_run_d) ddr_ran_lwx <= 1'b1;
lw_sync        ddr_ran_sync(.clk(clk_br), .d(ddr_ran_lwx), .q(ddr_ran_s));
reg         pix_own_lwx;             // de25_pll_seq at work on pll_pix; 0 while its domain is in reset
always @(posedge clk_lw or posedge rst_lw)
	if (rst_lw) pix_own_lwx <= 1'b0;
	else pix_own_lwx <= pix_own;
`ifdef MISTER_DE25_RATES
// a core's sequencer runs on through a warm reboot, so its claim has no reset, and a synchroniser of its own
reg         rate_own_lwx = 1'b0;
always @(posedge clk_lw) rate_own_lwx <= rate_own;
wire  [1:0] own_br;
lw_sync #(.W(2)) own_br_sync(.clk(clk_br), .d({rate_own_lwx, pix_own_lwx}), .q(own_br));
reg         guard_own = 1'b0;
always @(posedge clk_br) guard_own <= |own_br;
`else
wire        guard_own = pix_own_lwx;
`endif
wire        ddr_lock_s, ddr_lost, avl_hold;
wire  [1:0] ddr_tries;
wire  [4:0] ddr_tlock;
wire  [1:0] oth_lock_s;
lw_sync        avl_hold_sync(.clk(clk_lw), .d(avl_hold_lwx), .q(avl_hold));
lw_sync #(.W(2)) oth_lock_sync(.clk(clk_br), .d({aud_locked, pix_locked}), .q(oth_lock_s));
de25_pll_guard #(.RECAL(DDR_RECAL)) ddr_guard
(
	.clk(clk_br), .rst(rst_pllddr), .locked(ddr_lock), .ran(ddr_ran_lwx), .hold_lwx(avl_hold_lwx), .own(guard_own),
	.recal(ddr_recal), .dead(ddr_dead), .pll_rst(ddr_prst), .lock_s(ddr_lock_s), .lost(ddr_lost), .tries(ddr_tries),
	.t_lock(ddr_tlock), .core_avl_address(ddr_avl_address), .core_avl_read(ddr_avl_read),
	.core_avl_write(ddr_avl_write), .core_avl_writedata(ddr_avl_writedata), .core_avl_readdata(ddr_avl_readdata)
);
assign pll_st = {ddr_tlock, ddr_ran_s, oth_lock_s, ddr_tries, ddr_dead, ddr_lost, ddr_lock_s};   // DDR_STAT 31:19
`ifdef MISTER_DE25_DDRAM2_FAST
wire        clk_dd2x, rst_dd2x;      // the fabric EMIF's port alone, and the shell's DDR reset on it
de25_rst_sync  rstdd2x_sync(.clk(clk_dd2x), .src(fab_src | rst_lw | ~ddr_locked), .q(rst_dd2x));
`endif
de25_pll_ddr   pll_ddr  (.refclk(clk_br), .rst(rst_pllddr | ddr_prst), .outclk_0(clk_ddr_f),
`ifdef MISTER_DE25_DDRAM2_FAST
                         .outclk_1(clk_dd2x),
`endif
`ifdef DE25_LP4B_PINS
                         .core_avl_clk(clk_br), .core_avl_address(ddr_avl_address), .core_avl_read(ddr_avl_read),
                         .core_avl_write(ddr_avl_write), .core_avl_writedata(ddr_avl_writedata),
                         .core_avl_readdata(ddr_avl_readdata),
`endif
                         .locked(ddr_lock));
de25_clkgate   gate_ddr (.inclk(clk_ddr_f), .ena(~pll_rst), .outclk(clk_ddr));
`ifdef MISTER_DE25_CASC
// a core clock cascaded from pll_pix would move with every mode change and Si5332 trim (docs/DE25-VIDEO-INTERFACE.md)
generate if (1) begin : g_casc_refused
	initial $error("MISTER_DE25_CASC: no core clock may come from pll_pix on route A (de25/core_casc is refused)");
end endgenerate
wire clk_casc = 1'b0;
`endif
`ifdef MISTER_DE25_UP
// de25/core_up: the upstream of a core's cascaded pll, on clk50 (BF23) at an IO96B site; nothing of pll_pix or V16
wire clk_up, up_locked;
de25_pll_up    pll_up   (.refclk(clk50), .rst(rst_pllref), .outclk_0(clk_up), .locked(up_locked));
`endif
// pll_pix on V16 (ungated: its HVIO site needs a reference from user mode), reconfigured per 0x20 frame by de25_pclk
wire [8:0] pix_avl_address;
wire       pix_avl_read, pix_avl_write;
wire [7:0] pix_avl_writedata, pix_avl_readdata;
de25_pll_pix   pll_pix  (.refclk(clk_pixref), .rst(rst_pllpix), .outclk_0(clk_hdmi), .outclk_1(clk_hdmi_tx),
                         .locked(pix_locked), .core_avl_clk(clk_lw), .core_avl_address(pix_avl_address),
                         .core_avl_read(pix_avl_read), .core_avl_write(pix_avl_write),
                         .core_avl_writedata(pix_avl_writedata), .core_avl_readdata(pix_avl_readdata));

// the frame's PLL words cross from clk_sys; de25_pclk runs on clk_lw (docs/DE25-VIDEO-INTERFACE.md)
wire [54:0] pf_lw;
wire        pf_v;
lw_xfer #(.W(55)) pf_xfer(.s_clk(clk_sys), .s_go(pf_go), .s_d({pf_adj, pf_c, pf_n, pf_m}), .s_busy(pf_busy),
                          .d_clk(clk_lw), .d_q(pf_lw), .d_v(pf_v));
wire [15:0] lltune;
wire        lowlat_lw;
wire        cam_scl_oe, cam_sda_oe;
`ifdef MISTER_DE25_SI5332
localparam integer PCLK_SI = 1;
`else
localparam integer PCLK_SI = 0;
`endif
// one HVIO IOPLL is reconfigured at a time: the guard's, pll_pix, or a core's (docs/DE25-RATES.md)
wire        pix_hold;
`ifdef MISTER_DE25_RATES
wire         rate_req, rate_gnt;
wire [223:0] rate_stat;
wire  [31:0] rate_ctl;
`ifdef MISTER_DE25_RATES_BENCH
localparam integer RATE_BENCH = 1;
`else
localparam integer RATE_BENCH = 0;
`endif
de25_rate_shell #(.BENCH(RATE_BENCH)) rate_shell
(
	.clk(clk_lw), .rst(rst_lw), .req(rate_req), .gnt(rate_gnt), .stat(rate_stat), .ctl(rate_ctl),
	.guard_hold(avl_hold), .pix_own(pix_own), .pix_hold(pix_hold), .own(rate_own),
	.rword(lw_raddr[11:2]), .rdata(rate_rdata), .wr(win_write & rate_wsel), .wword(lw_waddr[11:2]), .wdata(lw_wdata),
	.be(lw_be)
);
`else
assign pix_hold = avl_hold;
`endif
de25_pclk #(.SI(PCLK_SI), .TX_PS(`DE25_PIX_TX_PS)) pclk
(
	.clk(clk_lw), .rst(rst_lw),
	.f_v(pf_v), .f_m(pf_lw[17:0]), .f_n(pf_lw[35:18]), .f_c(pf_lw[53:36]), .f_adj(pf_lw[54]),
	.rword(lw_raddr[11:2]), .rdata(pclk_rdata), .wr(win_write & pclk_wsel), .wword(lw_waddr[11:2]), .wdata(lw_wdata),
	.be(lw_be),
	.core_avl_address(pix_avl_address), .core_avl_read(pix_avl_read), .core_avl_write(pix_avl_write),
	.core_avl_writedata(pix_avl_writedata), .core_avl_readdata(pix_avl_readdata), .pix_locked(pix_locked),
	.pll_hold(pix_hold), .pll_own(pix_own),
	.clk_pix(clk_hdmi), .locks({ddr_locked, aud_locked, pix_locked}), .i_clk(clk_ihdmi), .lltune(lltune),
	.scl_pin(CAM_I2C_SCL), .sda_pin(CAM_I2C_SDA), .scl_oe(cam_scl_oe), .sda_oe(cam_sda_oe),
	.lowlat(lowlat_lw), .rewalk(pclk_rewalk), .led_locked(pclk_led)
);
assign CAM_I2C_SCL = cam_scl_oe ? 1'b0 : 1'bz;
assign CAM_I2C_SDA = cam_sda_oe ? 1'b0 : 1'bz;
lw_sync lowlat_sync(.clk(clk_sys), .d(lowlat_lw), .q(lowlat));
`ifdef DE25_LP4B_PINS
// The memory's controller takes IOPLL_X63_Y0_N84 (it fits nowhere else), and pll_audio goes to an HVIO IOPLL. An
// IOPLL there locks only on a reference that runs from user mode (de25/CLAUDE.md, Clocks and resets): clk_br. Its
// reset holds it until the release, pll_rst synchronized on that reference (every IOPLL's rule); a clock gate after
// it would take the one a core's PLL in bank 6F can reach (the PSX core's gate_vid then has no site).
wire rst_pllaud;
de25_rst_sync rstpllaud_sync(.clk(clk_br), .src(pll_rst), .q(rst_pllaud));
de25_pll_audio pll_audio(.refclk(clk_br), .rst(rst_pllaud), .outclk_0(clk_audio), .locked(aud_locked));
`else
de25_pll_audio pll_audio(.refclk(clk50), .rst(rst_pllref), .outclk_0(clk_audio), .locked(aud_locked));
`endif

wire [23:0] vga_data_sl;
wire        vga_de_sl, vga_ce_sl, vga_vs_sl, vga_hs_sl;
scanlines #(0) VGA_scanlines
(
	.clk(clk_vid),
	.scanlines(scanlines),
	.din(de_emu ? {r_out, g_out, b_out} : 24'd0),
	.hs_in(hs_fix),
	.vs_in(vs_fix),
	.de_in(de_emu),
	.ce_in(ce_pix),
	.dout(vga_data_sl),
	.hs_out(vga_hs_sl),
	.vs_out(vga_vs_sl),
	.de_out(vga_de_sl),
	.ce_out(vga_ce_sl)
);

assign clk_ihdmi = clk_vid;
assign ce_hpix   = vga_ce_sl;
assign hde_emu   = vga_de_sl;
assign hhs_fix   = vga_hs_sl;
assign hvs_fix   = vga_vs_sl;

// ram2: ddr_svc's palette channel (sys_top.v's pal loader); its ALSA channel is idle
wire [28:0] ram2_address;
wire  [7:0] ram2_burstcount;
wire  [7:0] ram2_byteenable;
wire        ram2_waitrequest;
wire [63:0] ram2_readdata;
wire [63:0] ram2_writedata;
wire        ram2_readdatavalid;
wire        ram2_read;
wire        ram2_write;
wire  [7:0] ram2_bcnt;
// ddr_svc's side of ram2: the port itself, or through de25_stream's mux (MISTER_DE25_STREAM)
wire [28:0] svc_address;
wire  [7:0] svc_burstcount;
wire        svc_waitrequest;
wire        svc_read;
`ifndef MISTER_DE25_STREAM
assign ram2_address    = svc_address;
assign ram2_burstcount = svc_burstcount;
assign ram2_read       = svc_read;
assign svc_waitrequest = ram2_waitrequest;
`endif
wire [63:0] pal_data;
wire [47:0] pal_d = {pal_data[55:32], pal_data[23:0]};
wire  [6:0] pal_a = ram2_bcnt[6:0];
wire        pal_wr;
reg  [28:0] pal_addr  `DE25_I(29'd0);
reg         pal_req   `DE25_I(1'b0);
reg         pal_vs1   `DE25_I(1'b0);
reg         pal_vs2   `DE25_I(1'b0);

ddr_svc ddr_svc
(
	.clk(clk_audio),
	.ram_waitrequest(svc_waitrequest),
	.ram_burstcnt(svc_burstcount),
	.ram_addr(svc_address),
	.ram_readdata(ram2_readdata),
	.ram_read_ready(ram2_readdatavalid),
	.ram_read(svc_read),
`ifdef MISTER_DE25_STREAM
	.ram_writedata(),
	.ram_byteenable(),
	.ram_write(),                            // never: both channels only read
`else
	.ram_writedata(ram2_writedata),
	.ram_byteenable(ram2_byteenable),
	.ram_write(ram2_write),
`endif
	.ram_bcnt(ram2_bcnt),
	.ch0_addr(29'd0),
	.ch0_burst(8'd1),
	.ch0_data(),
	.ch0_req(1'b0),
	.ch0_ready(),
	.ch1_addr(pal_addr),
	.ch1_burst(8'd128),
	.ch1_data(pal_data),
	.ch1_req(pal_req),
	.ch1_ready(pal_wr)
);

wire [23:0] hdmi_data;
wire        hdmi_vs, hdmi_hs, hdmi_de, hdmi_vbl, hdmi_brd;
`ifdef MISTER_FB
assign hdmi_vbl_v = hdmi_vbl;
`endif

always @(posedge clk_audio) begin
	if(rst_aud) begin
		pal_addr <= 0;
		pal_req  <= 0;
		pal_vs1  <= 0;
		pal_vs2  <= 0;
	end
	else begin
		pal_addr <= LFB_BASE[31:3] - 29'd512;
		pal_vs1 <= hdmi_vs;
		pal_vs2 <= pal_vs1;
		if(~pal_vs2 & pal_vs1 & ~FB_FMT[2] & FB_FMT[1] & FB_FMT[0] & FB_EN) pal_req <= ~pal_req;
	end
end

// the output window (sys_top.v's): with the scan-out block's framebuffer shown, the largest window of the
// framebuffer's own aspect, centred; else the core's aspect, as on the DE10
reg [11:0] hmin `DE25_I(12'd0);
reg [11:0] hmax `DE25_I(12'd0);
reg [11:0] vmin `DE25_I(12'd0);
reg [11:0] vmax `DE25_I(12'd0);
reg [11:0] hdmi_height `DE25_I(12'd0);
reg [11:0] hdmi_width  `DE25_I(12'd0);
reg [11:0] hmini  `DE25_I(12'd0);
reg [11:0] hmaxi  `DE25_I(12'd0);
reg [11:0] vmini  `DE25_I(12'd0);
reg [11:0] vmaxi  `DE25_I(12'd0);
reg [11:0] wcalc  `DE25_I(12'd0);
reg [11:0] videow `DE25_I(12'd0);
reg [11:0] hcalc  `DE25_I(12'd0);
reg [11:0] videoh `DE25_I(12'd0);
reg  [2:0] ar_state `DE25_I(3'd0);
reg        ar_md_start `DE25_I(1'b0);
reg [11:0] ar_md_mul1  `DE25_I(12'd0);
reg [11:0] ar_md_mul2  `DE25_I(12'd0);
reg [11:0] ar_md_div   `DE25_I(12'd0);
wire       ar_md_busy;
wire [11:0] ar_md_res;

sys_umuldiv #(12,12,12) ar_muldiv
(
	.clk(clk_vid),
	.start(ar_md_start),
	.busy(ar_md_busy),
	.mul1(ar_md_mul1),
	.mul2(ar_md_mul2),
	.div(ar_md_div),
	.result(ar_md_res)
);

always @(posedge clk_vid) begin
	if(rst_vid) begin
		{hmin, hmax, vmin, vmax, hdmi_height, hdmi_width} <= 0;
		{hmini, hmaxi, vmini, vmaxi, wcalc, videow, hcalc, videoh} <= 0;
		{arx, ary, arxy} <= 0;
		ar_state <= 0;
		{ar_md_start, ar_md_mul1, ar_md_mul2, ar_md_div} <= 0;
	end
	else begin
		hdmi_height <= (VSET && (VSET < HEIGHT)) ? VSET : HEIGHT;
		hdmi_width  <= (HSET && (HSET < WIDTH))  ? HSET << HDMI_PR : WIDTH << HDMI_PR;

		if(scan_en) begin
			arx  <= FB_WIDTH;
			ary  <= FB_HEIGHT;
			arxy <= 0;
		end
		else if(!ARY) begin
			if(ARX == 1) begin
				arx  <= arc1x[11:0];
				ary  <= arc1y[11:0];
				arxy <= arc1x[12] | arc1y[12];
			end
			else if(ARX == 2) begin
				arx  <= arc2x[11:0];
				ary  <= arc2y[11:0];
				arxy <= arc2x[12] | arc2y[12];
			end
			else begin
				arx  <= 0;
				ary  <= 0;
				arxy <= 0;
			end
		end
		else begin
			arx  <= ARX[11:0];
			ary  <= ARY[11:0];
			arxy <= ARX[12] | ARY[12];
		end

		ar_md_start <= 0;
		ar_state <= ar_state + 1'd1;
		case(ar_state)
			0: if((FREESCALE & ~scan_en) || !arx || !ary) begin
					wcalc <= hdmi_width;
					hcalc <= hdmi_height;
					ar_state <= 6;
				end
				else if(arxy) begin
					wcalc <= arx;
					hcalc <= ary;
					ar_state <= 6;
				end
			1: begin
					ar_md_mul1 <= hdmi_height;
					ar_md_mul2 <= arx;
					ar_md_div  <= ary;
					ar_md_start<= 1;
				end
			2: begin
					wcalc <= ar_md_res;
					if(ar_md_start | ar_md_busy) ar_state <= 2;
				end
			3: begin
					ar_md_mul1 <= hdmi_width;
					ar_md_mul2 <= ary;
					ar_md_div  <= arx;
					ar_md_start<= 1;
				end
			4: begin
					hcalc <= ar_md_res;
					if(ar_md_start | ar_md_busy) ar_state <= 4;
				end
			6: begin
					videow <= (wcalc > hdmi_width)  ? (hdmi_width >> HDMI_PR)  : (wcalc[11:0] >> HDMI_PR);
					videoh <= (hcalc > hdmi_height) ? hdmi_height : hcalc[11:0];
				end
			7: begin
					hmini <= ((WIDTH  - videow)>>1);
					hmaxi <= ((WIDTH  - videow)>>1) + videow - 1'd1;
					vmini <= ((HEIGHT - videoh)>>1);
					vmaxi <= ((HEIGHT - videoh)>>1) + videoh - 1'd1;
				end
			default: ;
		endcase

		hmin <= hmini;
		hmax <= hmaxi;
		vmin <= vmini;
		vmax <= vmaxi;
	end
end

// ascal, upstream's file: its scratch at core address 0x1E00_0000 (CPU 0x9E00_0000, BR's mister-scaler region),
// the burst one named parameter (ASCAL_BURST), OHRES 2048 (the output is 1920 wide; MISTER_DE25_FULL_HRES keeps upstream's 2304), the DE10's other generics
ascal
#(
	.RAMBASE(ASCAL_RAMBASE),
	.RAMSIZE(ASCAL_RAMSIZE),
`ifndef MISTER_FB
	.PALETTE2(1'b0),
`else
	`ifndef MISTER_FB_PALETTE
	.PALETTE2(1'b0),
	`endif
`endif
`ifdef MISTER_DISABLE_ADAPTIVE
	.ADAPTIVE(1'b0),
`endif
`ifdef MISTER_DOWNSCALE_NN
	.DOWNSCALE_NN(1'b1),
`endif
`ifdef MISTER_DISABLE_DOWNSCALE
	.DOWNSCALE(1'b0),
`endif
`ifndef MISTER_DE25_FULL_HRES
	.OHRES(2048),
`endif
	.FRAC(8),
	.N_BURST(ASCAL_BURST),
	.N_DW(128),
	.N_AW(28)
)
ascal
(
	.reset_na   (~reset_req),
	.run        (1'b1),
	.freeze     (freeze),
	.bob_deint  (bob_deint),

	.i_clk    (clk_ihdmi),
	.i_ce     (ce_hpix),
	.i_r      (vga_data_sl[23:16]),
	.i_g      (vga_data_sl[15:8]),
	.i_b      (vga_data_sl[7:0]),
	.i_hs     (hhs_fix),
	.i_vs     (hvs_fix),
	.i_fl     (f1),
	.i_de     (hde_emu),
	.iauto    (1'b1),
	.himin    (12'd0),
	.himax    (12'd0),
	.vimin    (12'd0),
	.vimax    (12'd0),

	.o_clk    (clk_hdmi),
	.o_ce     (scaler_out),
	.o_r      (hdmi_data[23:16]),
	.o_g      (hdmi_data[15:8]),
	.o_b      (hdmi_data[7:0]),
	.o_hs     (hdmi_hs),
	.o_vs     (hdmi_vs),
	.o_de     (hdmi_de),
	.o_vbl    (hdmi_vbl),
	.o_brd    (hdmi_brd),
	.o_lltune (lltune),
	.htotal   (WIDTH + HFP + HBP + HS[11:0]),
	.hsstart  (WIDTH + HFP),
	.hsend    (WIDTH + HFP + HS[11:0]),
	.hdisp    (WIDTH),
	.hmin     (hmin),
	.hmax     (hmax),
	.vtotal   (HEIGHT + VFP + VBP + VS[11:0]),
	.vsstart  (HEIGHT + VFP),
	.vsend    (HEIGHT + VFP + VS[11:0]),
	.vdisp    (HEIGHT),
	.vmin     (vmin),
	.vmax     (vmax),
	.vrr      (vrr_mode),
	.vrrmax   (HEIGHT + VBP + VS[11:0] + 12'd1),
	.swblack  (hdmi_blackout),

	.mode     ({1'b0, ~lowlat, scan_en ? 1'b0 : |scaler_flt, 2'b00}),
	.format   (2'b01),
	.o_border (24'd0),
	.poly_clk (clk_sys),
	.poly_a   (coef_addr),
	.poly_dw  (coef_data),
	.poly_wr  (coef_wr),

	.pal1_clk (clk_audio),
	.pal1_dw  (pal_d),
	.pal1_a   (pal_a),
	.pal1_wr  (pal_wr),

`ifdef MISTER_FB
	`ifdef MISTER_FB_PALETTE
	.pal2_clk (fb_pal_clk),
	.pal2_dw  (fb_pal_d),
	.pal2_dr  (fb_pal_q),
	.pal2_a   (fb_pal_a),
	.pal2_wr  (fb_pal_wr),
	.pal_n    (fb_en),
	`else
	.pal2_clk (1'b0),
	.pal2_dw  (24'd0),
	.pal2_a   (8'd0),
	.pal2_wr  (1'b0),
	.pal_n    (1'b0),
	`endif
`else
	.pal2_clk (1'b0),
	.pal2_dw  (24'd0),
	.pal2_a   (8'd0),
	.pal2_wr  (1'b0),
	.pal_n    (1'b0),
`endif

	.o_fb_ena         (FB_EN),
	.o_fb_hsize       (FB_WIDTH),
	.o_fb_vsize       (FB_HEIGHT),
	.o_fb_format      (FB_FMT),
	.o_fb_base        (FB_BASE),
	.o_fb_stride      (FB_STRIDE),

	.avl_clk          (clk_ddr),
	.avl_waitrequest  (vbuf_waitrequest),
	.avl_readdata     (vbuf_readdata),
	.avl_readdatavalid(vbuf_readdatavalid),
	.avl_burstcount   (vbuf_burstcount),
	.avl_writedata    (vbuf_writedata),
	.avl_address      (vbuf_address),
	.avl_write        (vbuf_write),
	.avl_read         (vbuf_read),
	.avl_byteenable   (vbuf_byteenable)
);

// the blanking: the core's FB_FORCE_BLANK (as the DE10) or an invalid scan-out setting with CTRL.show
wire scan_black_h;
lw_sync #(.W(1)) black_sync(.clk(clk_hdmi), .d(scan_black), .q(scan_black_h));
`ifdef MISTER_FB
reg dis_d   `DE25_I(1'b0);
reg dis_out `DE25_I(1'b0);
always @(posedge clk_hdmi) begin
	if(rst_hdmi) {dis_d, dis_out} <= 0;
	else begin
		dis_d   <= fb_force_blank & ~scan_en;
		dis_out <= dis_d | scan_black_h;
	end
end
`else
wire dis_out = scan_black_h;
`endif

wire [23:0] hdmi_data_mask;
wire        hdmi_de_mask, hdmi_vs_mask, hdmi_hs_mask;
shadowmask HDMI_shadowmask
(
	.clk(clk_hdmi),
	.clk_sys(clk_sys),
	.cmd_wr(shadowmask_wr),
	.cmd_in(shadowmask_data),
	.din(dis_out ? 24'd0 : hdmi_data),
	.hs_in(hdmi_hs),
	.vs_in(hdmi_vs),
	.de_in(hdmi_de),
	.brd_in(hdmi_brd),
	.enable(~scan_en),
	.dout(hdmi_data_mask),
	.hs_out(hdmi_hs_mask),
	.vs_out(hdmi_vs_mask),
	.de_out(hdmi_de_mask)
);

wire [23:0] hdmi_data_osd;
wire        hdmi_de_osd, hdmi_vs_osd, hdmi_hs_osd;
wire        hdmi_osd_on;                     // clk_sys: read by de25_stream alone
osd hdmi_osd
(
	.clk_sys(clk_sys),
	.io_osd(io_osd_hdmi),
	.io_strobe(io_strobe),
	.io_din(io_din),
	.clk_video(clk_hdmi),
	.din(hdmi_data_mask),
	.hs_in(hdmi_hs_mask),
	.vs_in(hdmi_vs_mask),
	.de_in(hdmi_de_mask),
	.dout(hdmi_data_osd),
	.hs_out(hdmi_hs_osd),
	.vs_out(hdmi_vs_osd),
	.de_out(hdmi_de_osd),
	.osd_status(hdmi_osd_on)                 // emu's comes from the analog select: osd_state
`ifdef DE25_OSD_WPORTS
	,
	.lw_we(osd_we),
	.lw_addr(osd_addr),
	.lw_byte(osd_byte)
`endif
);

// the transmitter: initialised from its table on clk_audio (a known 24.576 MHz, so the I2C rate does not rest on a trim);
// the scan-out block's HDMI_CTL and HDMI_ST words cross to and from it inside, through two lw_xfer cells
de25_hdmi_out #(.CLK_HZ(24_576_000)) hdmi_out
(
	.clk(clk_audio),
	.rst(rst_aud),
	.pclk(clk_hdmi),
	.pclk_tx(clk_hdmi_tx),
	.prst(rst_hdmi),
	.d(hdmi_data_osd),
	.hs(hdmi_hs_osd),
	.vs(hdmi_vs_osd),
	.de(hdmi_de_osd),
	.HDMI_TX_CLK(HDMI_TX_CLK),
	.HDMI_TX_D(HDMI_TX_D),
	.HDMI_TX_DE(HDMI_TX_DE),
	.HDMI_TX_HS(HDMI_TX_HS),
	.HDMI_TX_VS(HDMI_TX_VS),
	.HDMI_I2C_SCL(HDMI_I2C_SCL),
	.HDMI_I2C_SDA(HDMI_I2C_SDA),
	.int_n(hdmi_tx_int_n),
	.init_done(hdmi_init_done),
	.init_nack(hdmi_init_nack),
	.fan_nack(hdmi_fan_nack),
	.lw_clk(clk_lw),
	.lw_rst(rst_lw),
	.lw_ba(hdmi_ba),
	.lw_rewalk(hdmi_rewalk),
	.lw_no_int(hdmi_no_int),
	.lw_no_poll(hdmi_no_poll),
	.lw_stat(hdmi_st)
);
assign hdmi_tx_vs = HDMI_TX_VS;


///////////////////////////  AUDIO  ///////////////////////////
// audio_out's I2S to the ADV7513 (I2S, 16-bit, 48 kHz in its table); MCLK is clk_audio, as on the DE10
assign HDMI_MCLK = clk_audio;
wire rst_aout;   // the core's reset and 0x39's, released on audio_out's own clock
de25_rst_sync rstaout_sync(.clk(clk_audio), .src(reset | areset), .q(rst_aout));
`ifdef MISTER_DE25_STREAM
wire        pcm_ce;
wire [15:0] pcm_l, pcm_r;
`endif
audio_out audio_out
(
	.reset(rst_aout),
	.clk(clk_audio),
	.att(vol_att),
	.boost(vol_boost),
	.mix(audio_mix),
	.sample_rate(audio_96k),
	.flt_rate(aflt_rate),
	.cx(acx),
	.cx0(acx0),
	.cx1(acx1),
	.cx2(acx2),
	.cy0(acy0),
	.cy1(acy1),
	.cy2(acy2),
	.is_signed(audio_s),
	.core_l(audio_l),
	.core_r(audio_r),
	.alsa_l(16'd0),
	.alsa_r(16'd0),
	.i2s_bclk(HDMI_SCLK),
	.i2s_lrclk(HDMI_LRCLK),
	.i2s_data(HDMI_I2S),
	.dac_l(),
	.dac_r(),
	.spdif()
`ifdef MISTER_DE25_STREAM
	,
	.pcm_ce(pcm_ce),
	.pcm_l(pcm_l),
	.pcm_r(pcm_r)
`endif
);

`ifdef MISTER_DE25_STREAM
// The final mix and the scan-out state to HPS DDR for a Linux reader, beside ddr_svc on ram2 (sys/de25/de25_stream.sv)
localparam [31:0] STREAM_BASE = ASCAL_RAMBASE + 32'd3 * ASCAL_RAMSIZE;   // the first byte past ascal's scratch
de25_stream #(.HDR(STREAM_BASE), .RING(STREAM_BASE + 32'h0002_0000)) stream
(
	.clk(clk_audio),
	.rst(rst_aud),
	.pcm_ce(pcm_ce),
	.pcm_l(pcm_l),
	.pcm_r(pcm_r),
	.clk_sys(clk_sys),
	.scan_en(scan_en),
	.scan_base(scan_base),
	.scan_width(scan_width),
	.scan_height(scan_height),
	.scan_stride(scan_stride),
	.osd_on(hdmi_osd_on),
	.s_address(svc_address),
	.s_burstcount(svc_burstcount),
	.s_read(svc_read),
	.s_waitrequest(svc_waitrequest),
	.m_address(ram2_address),
	.m_burstcount(ram2_burstcount),
	.m_waitrequest(ram2_waitrequest),
	.m_read(ram2_read),
	.m_writedata(ram2_writedata),
	.m_byteenable(ram2_byteenable),
	.m_write(ram2_write)
);
`endif

///////////////////////////  DDR  ///////////////////////////
// ddr_axi4 onto F2SDRAM on clk_ddr_f: ram1 the core's DDRAM (on its DDRAM_CLK), ram2 ddr_svc (clk_audio), vbuf
// ascal (its Avalon side on the gated copy clk_ddr: same-clock paths across the gate, timed).
// A client's reset request is the core's reset latch (reset_req, clk_lw) on the port's clock.
wire [28:0] ram_address;
wire  [7:0] ram_burstcount;
wire        ram_waitrequest;
wire [63:0] ram_readdata;
wire        ram_readdatavalid;
wire        ram_read;
wire [63:0] ram_writedata;
wire  [7:0] ram_byteenable;
wire        ram_write;
wire        rr_ram1, rr_ram2, rr_vbuf;
lw_sync #(.W(1), .INIT(1'b1)) rr1_sync(.clk(ram_clk),   .d(reset_req), .q(rr_ram1));
lw_sync #(.W(1), .INIT(1'b1)) rr2_sync(.clk(clk_audio), .d(reset_req), .q(rr_ram2));
lw_sync #(.W(1), .INIT(1'b1)) rrv_sync(.clk(clk_ddr_f), .d(reset_req), .q(rr_vbuf));

`ifdef MISTER_DE25_DDRAM2
// The core's DDRAM2 port (emu's, on its DDRAM2_CLK): de25_lp4b's ram1.
wire        dd2_clk;
wire [28:0] dd2_address;
wire  [7:0] dd2_burstcount;
wire        dd2_waitrequest;
wire [63:0] dd2_readdata;
wire        dd2_readdatavalid;
wire        dd2_read;
wire [63:0] dd2_writedata;
wire  [7:0] dd2_byteenable;
wire        dd2_write;
wire        rst_dd2, rr_dd2;
de25_rst_sync rstdd2_sync(.clk(dd2_clk), .src(fab_src), .q(rst_dd2));
lw_sync #(.W(1), .INIT(1'b1)) rrd2_sync(.clk(dd2_clk), .d(reset_req), .q(rr_dd2));
`endif

`ifdef MISTER_DE25_DDRAM2_FB
// A framebuffer the core draws is in its DDRAM2: de25_vbuf_route sends the scaler's reads of it there (fb_core:
// not the scan-out's). The scaler's scratch and the surfaces Main draws stay ddr_axi4's.
wire         va_waitrequest, va_readdatavalid, va_read, va_write;
wire [127:0] va_readdata;
wire         vb_waitrequest, vb_readdatavalid, vb_read, vb_ok;
wire [127:0] vb_readdata;
reg          fb_core_lwx `DE25_I(1'b0);
wire         fb_core_d;
always @(posedge clk_sys) fb_core_lwx <= ~rst_sys & ~scan_en & fb_en;
lw_sync #(.W(1)) fbcore_sync(.clk(clk_ddr_f), .d(fb_core_lwx), .q(fb_core_d));

de25_vbuf_route #(.SCR_LO(ASCAL_RAMBASE[31:4]), .SCR_HI(ASCAL_RAMBASE[31:4] + 28'd3 * ASCAL_RAMSIZE[31:4])) vbuf_route
(
	.clk(clk_ddr_f),
	.rst(rst_ddr),
	.core_fb(fb_core_d),
	.s_address(vbuf_address),
	.s_burstcount(vbuf_burstcount),
	.s_waitrequest(vbuf_waitrequest),
	.s_readdata(vbuf_readdata),
	.s_readdatavalid(vbuf_readdatavalid),
	.s_read(vbuf_read),
	.s_write(vbuf_write),
	.a_waitrequest(va_waitrequest),
	.a_readdata(va_readdata),
	.a_readdatavalid(va_readdatavalid),
	.a_read(va_read),
	.a_write(va_write),
	.b_ok(vb_ok),
	.b_waitrequest(vb_waitrequest),
	.b_readdata(vb_readdata),
	.b_readdatavalid(vb_readdatavalid),
	.b_read(vb_read)
);
`endif

`ifdef DE25_LP4B
// The fabric-side LPDDR4 (de25_lp4b): the core's DDRAM2, the CPU's path to it through the HPS-to-FPGA bridge, the
// scaler's reads of a framebuffer in it; each only with its macro. The core's DDRAM stays ddr_axi4's.
`ifdef MISTER_DE25_DDRAM2_CPU
de25_lp4b #(.CPU(1)) lp4b
`else
de25_lp4b #(.CPU(0)) lp4b
`endif
(

	.clk_br(clk_br),
	.ninit_done(ninit_done),
	.rst_br(rst_br),
`ifdef MISTER_DE25_DDRAM2_FAST
	.clk_axi(clk_dd2x),
	.axi_locked(ddr_locked),
	.rst_ddr(rst_dd2x),
`else
	.clk_axi(clk_ddr_f),
	.axi_locked(ddr_locked),
	.rst_ddr(rst_ddr),
`endif
	.ready(cram_ready),
	.fail(cram_fail),
	.rerr(cram_rerr),
	.t_cal(cram_tcal),
	.core_open(cram_core_open),
	.pll_dead(ddr_dead),
	.diag(cram_diag),
`ifdef MISTER_DE25_DDRAM2
	.ram1_clk(dd2_clk),
	.rst_ram1(rst_dd2),
	.ram1_reset_req(rr_dd2),
	.ram1_address(dd2_address),
	.ram1_burstcount(dd2_burstcount),
	.ram1_waitrequest(dd2_waitrequest),
	.ram1_readdata(dd2_readdata),
	.ram1_readdatavalid(dd2_readdatavalid),
	.ram1_read(dd2_read),
	.ram1_writedata(dd2_writedata),
	.ram1_byteenable(dd2_byteenable),
	.ram1_write(dd2_write),
`else
	// no core port on this memory: closed (no clock)
	.ram1_clk(1'b0),
	.rst_ram1(1'b1),
	.ram1_reset_req(1'b0),
	.ram1_address(29'd0),
	.ram1_burstcount(8'd0),
	.ram1_waitrequest(),
	.ram1_readdata(),
	.ram1_readdatavalid(),
	.ram1_read(1'b0),
	.ram1_writedata(64'd0),
	.ram1_byteenable(8'd0),
	.ram1_write(1'b0),
`endif
`ifdef MISTER_DE25_DDRAM2_CPU
	.h2f_address(h2f_ram_address),
	.h2f_burstcount(h2f_ram_burstcount),
	.h2f_waitrequest(h2f_ram_waitrequest),
	.h2f_readdata(h2f_ram_readdata),
	.h2f_readdatavalid(h2f_ram_readdatavalid),
	.h2f_read(h2f_ram_read),
	.h2f_writedata(h2f_ram_writedata),
	.h2f_byteenable(h2f_ram_byteenable),
	.h2f_write(h2f_ram_write),
`else
	.h2f_address(27'd0),
	.h2f_burstcount(8'd0),
	.h2f_waitrequest(),
	.h2f_readdata(),
	.h2f_readdatavalid(),
	.h2f_read(1'b0),
	.h2f_writedata(64'd0),
	.h2f_byteenable(8'd0),
	.h2f_write(1'b0),
`endif
`ifdef MISTER_DE25_DDRAM2_FB
	.vbuf_reset_req(rr_vbuf),
	.vbuf_address(vbuf_address),
	.vbuf_burstcount(vbuf_burstcount),
	.vbuf_waitrequest(vb_waitrequest),
	.vbuf_readdata(vb_readdata),
	.vbuf_readdatavalid(vb_readdatavalid),
	.vbuf_read(vb_read),
	.vbuf_ok(vb_ok),
`else
	.vbuf_reset_req(1'b0),
	.vbuf_address(28'd0),
	.vbuf_burstcount(8'd0),
	.vbuf_waitrequest(),
	.vbuf_readdata(),
	.vbuf_readdatavalid(),
	.vbuf_read(1'b0),
	.vbuf_ok(),
`endif
	.LPDDR4B_REFCLK_p(LPDDR4B_REFCLK_p),
	.LPDDR4B_CS_n(LPDDR4B_CS_n),
	.LPDDR4B_CA(LPDDR4B_CA),
	.LPDDR4B_CK(LPDDR4B_CK),
	.LPDDR4B_CK_n(LPDDR4B_CK_n),
	.LPDDR4B_CKE(LPDDR4B_CKE),
	.LPDDR4B_DM(LPDDR4B_DM),
	.LPDDR4B_DQ(LPDDR4B_DQ),
	.LPDDR4B_DQS(LPDDR4B_DQS),
	.LPDDR4B_DQS_n(LPDDR4B_DQS_n),
	.LPDDR4B_RESET_n(LPDDR4B_RESET_n),
	.LPDDR4B_RZQ(LPDDR4B_RZQ)
);
`ifdef MISTER_DE25_DDRAM2_CPU
assign h2f_ram_en = cram_ready;
`endif
`endif

`ifdef MISTER_DE25_DDRAM_LL
// The core's DDRAM is ddr_ll (AXI ID 1); ddr_axi4 keeps the audio and the scaler (ID 0); de25_axi_join puts both on
// the port. Its status bits are the two masters' together.
wire        dx_idle, dx_rerr, dl_idle, dl_rerr, dl_open, dl_oob_ev;
wire [15:0] dx_oob;
wire  [1:0] dx_open;
reg  [15:0] dl_oob    `DE25_I(16'd0);
reg  [15:0] ddr_oob_q `DE25_I(16'd0);
wire [16:0] oob_sum   = {1'b0, dx_oob} + {1'b0, dl_oob};
always @(posedge clk_ddr_f) begin
	if (rst_ddr) begin dl_oob <= 16'd0; ddr_oob_q <= 16'd0; end
	else begin
		if (dl_oob_ev & ~&dl_oob) dl_oob <= dl_oob + 1'd1;
		ddr_oob_q <= oob_sum[16] ? 16'hFFFF : oob_sum[15:0];
	end
end
assign ddr_oob       = ddr_oob_q;
assign ddr_idle_d    = dx_idle & dl_idle;
assign ddr_rerr      = dx_rerr | dl_rerr;
assign ddr_port_open = {dx_open[1], dl_open};

wire [39:0] dx_awaddr, dx_araddr, dl_awaddr, dl_araddr;
wire  [7:0] dx_awlen, dx_awuser, dx_arlen, dx_aruser, dl_awlen, dl_awuser, dl_arlen, dl_aruser;
wire        dx_awvalid, dx_awready, dx_wvalid, dx_wready, dx_wlast, dx_bvalid, dx_arvalid, dx_arready, dx_rvalid, dx_rready;
wire        dl_awvalid, dl_awready, dl_wvalid, dl_wready, dl_wlast, dl_bvalid, dl_arvalid, dl_arready, dl_rvalid, dl_rready;
wire [255:0] dx_wdata, dl_wdata;
wire [31:0] dx_wstrb, dl_wstrb;
wire        dj_awid, dj_arid;
assign f2s_awid   = {4'd0, dj_awid};
assign f2s_arid   = {4'd0, dj_arid};
assign f2s_bready = 1'b1;              // both masters take every B at once
de25_axi_join ddr_join
(
	.clk(clk_ddr_f),
	.rst(rst_ddr),
	.a_aw({dx_awlen, dx_awuser, dx_awaddr}), .a_awvalid(dx_awvalid), .a_awready(dx_awready),
	.a_w({dx_wlast, dx_wstrb, dx_wdata}), .a_wvalid(dx_wvalid), .a_wready(dx_wready), .a_bvalid(dx_bvalid),
	.a_ar({dx_arlen, dx_aruser, dx_araddr}), .a_arvalid(dx_arvalid), .a_arready(dx_arready),
	.a_rvalid(dx_rvalid), .a_rready(dx_rready),
	.b_aw({dl_awlen, dl_awuser, dl_awaddr}), .b_awvalid(dl_awvalid), .b_awready(dl_awready),
	.b_w({dl_wlast, dl_wstrb, dl_wdata}), .b_wvalid(dl_wvalid), .b_wready(dl_wready), .b_bvalid(dl_bvalid),
	.b_ar({dl_arlen, dl_aruser, dl_araddr}), .b_arvalid(dl_arvalid), .b_arready(dl_arready),
	.b_rvalid(dl_rvalid), .b_rready(dl_rready),
	.m_aw({f2s_awlen, f2s_awuser, f2s_awaddr}), .m_awid(dj_awid), .m_awvalid(f2s_awvalid), .m_awready(f2s_awready),
	.m_w({f2s_wlast, f2s_wstrb, f2s_wdata}), .m_wvalid(f2s_wvalid), .m_wready(f2s_wready),
	.m_bid(f2s_bid[0]), .m_bvalid(f2s_bvalid),
	.m_ar({f2s_arlen, f2s_aruser, f2s_araddr}), .m_arid(dj_arid), .m_arvalid(f2s_arvalid), .m_arready(f2s_arready),
	.m_rid(f2s_rid[0]), .m_rvalid(f2s_rvalid), .m_rready(f2s_rready)
);

ddr_ll #(.DDR_LO(ASCAL_RAMBASE), .DDR_HI(DDR_WIN_HI), .DDR_OFS(DDR_WIN_OFS), .ID(5'd1), .AXUSER(8'hE0), .MAXB(16)) ddr_ll
(
	.c_clk(ram_clk),
	.c_rst(rst_ram),
	.c_req(rr_ram1),
	.c_address(ram_address),
	.c_burstcount(ram_burstcount),
	.c_waitrequest(ram_waitrequest),
	.c_readdata(ram_readdata),
	.c_readdatavalid(ram_readdatavalid),
	.c_read(ram_read),
	.c_writedata(ram_writedata),
	.c_byteenable(ram_byteenable),
	.c_write(ram_write),
	.clk(clk_ddr_f),
	.rst(rst_ddr),
	.run(ddr_run_d),
	.idle(dl_idle),
	.drained(),
	.oob_ev(dl_oob_ev),
	.rerr(dl_rerr),
	.port_open(dl_open),
	.m_awid(), .m_awaddr(dl_awaddr), .m_awlen(dl_awlen), .m_awuser(dl_awuser), .m_awvalid(dl_awvalid), .m_awready(dl_awready),
	.m_wdata(dl_wdata), .m_wstrb(dl_wstrb), .m_wlast(dl_wlast), .m_wvalid(dl_wvalid), .m_wready(dl_wready),
	.m_bid(f2s_bid), .m_bresp(f2s_bresp), .m_bvalid(dl_bvalid), .m_bready(),
	.m_arid(), .m_araddr(dl_araddr), .m_arlen(dl_arlen), .m_aruser(dl_aruser), .m_arvalid(dl_arvalid), .m_arready(dl_arready),
	.m_rid(f2s_rid), .m_rdata(f2s_rdata), .m_rresp(f2s_rresp), .m_rlast(f2s_rlast), .m_rvalid(dl_rvalid), .m_rready(dl_rready)
);

ddr_axi4 #(.DDR_LO(ASCAL_RAMBASE), .DDR_HI(DDR_WIN_HI), .DDR_OFS(DDR_WIN_OFS), .RD_OUT(4), .WR_OUT(4),
           .MAXB(16)) ddr_axi4
(
	.clk(clk_ddr_f),
	.rst(rst_ddr),
	.run(ddr_run_d),
	.idle(dx_idle),
	.drained(),          // SHELL_STAT.ddr_idle is idle: no stop here waits on the segment queues (LP4B's drain does)
	.oob(dx_oob),
	.rerr(dx_rerr),
	.port_open(dx_open),

	.ram1_clk(1'b0),
	.rst_ram1(1'b1),
	.ram1_reset_req(1'b0),
	.ram1_address(29'd0),
	.ram1_burstcount(8'd0),
	.ram1_waitrequest(),
	.ram1_readdata(),
	.ram1_readdatavalid(),
	.ram1_read(1'b0),
	.ram1_writedata(64'd0),
	.ram1_byteenable(8'd0),
	.ram1_write(1'b0),

	.ram2_clk(clk_audio),
	.rst_ram2(rst_aud),
	.ram2_reset_req(rr_ram2),
	.ram2_address(ram2_address),
	.ram2_burstcount(ram2_burstcount),
	.ram2_waitrequest(ram2_waitrequest),
	.ram2_readdata(ram2_readdata),
	.ram2_readdatavalid(ram2_readdatavalid),
	.ram2_read(ram2_read),
	.ram2_writedata(ram2_writedata),
	.ram2_byteenable(ram2_byteenable),
	.ram2_write(ram2_write),

	.vbuf_reset_req(rr_vbuf),
	.vbuf_address(vbuf_address),
	.vbuf_burstcount(vbuf_burstcount),
`ifdef MISTER_DE25_DDRAM2_FB
	.vbuf_waitrequest(va_waitrequest),
	.vbuf_readdata(va_readdata),
	.vbuf_readdatavalid(va_readdatavalid),
	.vbuf_read(va_read),
	.vbuf_writedata(vbuf_writedata),
	.vbuf_byteenable(vbuf_byteenable),
	.vbuf_write(va_write),
`else
	.vbuf_waitrequest(vbuf_waitrequest),
	.vbuf_readdata(vbuf_readdata),
	.vbuf_readdatavalid(vbuf_readdatavalid),
	.vbuf_read(vbuf_read),
	.vbuf_writedata(vbuf_writedata),
	.vbuf_byteenable(vbuf_byteenable),
	.vbuf_write(vbuf_write),
`endif

	.m_awid(), .m_awaddr(dx_awaddr), .m_awlen(dx_awlen), .m_awsize(f2s_awsize), .m_awburst(f2s_awburst),
	.m_awlock(f2s_awlock), .m_awcache(f2s_awcache), .m_awprot(f2s_awprot), .m_awqos(f2s_awqos),
	.m_awuser(dx_awuser), .m_awregion(f2s_awregion), .m_awvalid(dx_awvalid), .m_awready(dx_awready),
	.m_wdata(dx_wdata), .m_wstrb(dx_wstrb), .m_wlast(dx_wlast), .m_wuser(f2s_wuser), .m_wvalid(dx_wvalid),
	.m_wready(dx_wready),
	.m_bid(5'd0), .m_bresp(f2s_bresp), .m_bvalid(dx_bvalid), .m_bready(),
	.m_arid(), .m_araddr(dx_araddr), .m_arlen(dx_arlen), .m_arsize(f2s_arsize), .m_arburst(f2s_arburst),
	.m_arlock(f2s_arlock), .m_arcache(f2s_arcache), .m_arprot(f2s_arprot), .m_arqos(f2s_arqos),
	.m_aruser(dx_aruser), .m_arregion(f2s_arregion), .m_arvalid(dx_arvalid), .m_arready(dx_arready),
	.m_rid(5'd0), .m_rdata(f2s_rdata), .m_rresp(f2s_rresp), .m_rlast(f2s_rlast), .m_rvalid(dx_rvalid),
	.m_rready(dx_rready)
);
`else
ddr_axi4 #(.DDR_LO(ASCAL_RAMBASE), .DDR_HI(DDR_WIN_HI), .DDR_OFS(DDR_WIN_OFS), .RD_OUT(4), .WR_OUT(4),
           .MAXB(16)) ddr_axi4
(
	.clk(clk_ddr_f),
	.rst(rst_ddr),
	.run(ddr_run_d),
	.idle(ddr_idle_d),
	.drained(),          // SHELL_STAT.ddr_idle is idle: no stop here waits on the segment queues (LP4B's drain does)
	.oob(ddr_oob),
	.rerr(ddr_rerr),
	.port_open(ddr_port_open),

	.ram1_clk(ram_clk),
	.rst_ram1(rst_ram),
	.ram1_reset_req(rr_ram1),
	.ram1_address(ram_address),
	.ram1_burstcount(ram_burstcount),
	.ram1_waitrequest(ram_waitrequest),
	.ram1_readdata(ram_readdata),
	.ram1_readdatavalid(ram_readdatavalid),
	.ram1_read(ram_read),
	.ram1_writedata(ram_writedata),
	.ram1_byteenable(ram_byteenable),
	.ram1_write(ram_write),

	.ram2_clk(clk_audio),
	.rst_ram2(rst_aud),
	.ram2_reset_req(rr_ram2),
	.ram2_address(ram2_address),
	.ram2_burstcount(ram2_burstcount),
	.ram2_waitrequest(ram2_waitrequest),
	.ram2_readdata(ram2_readdata),
	.ram2_readdatavalid(ram2_readdatavalid),
	.ram2_read(ram2_read),
	.ram2_writedata(ram2_writedata),
	.ram2_byteenable(ram2_byteenable),
	.ram2_write(ram2_write),

	.vbuf_reset_req(rr_vbuf),
	.vbuf_address(vbuf_address),
	.vbuf_burstcount(vbuf_burstcount),
`ifdef MISTER_DE25_DDRAM2_FB
	.vbuf_waitrequest(va_waitrequest),
	.vbuf_readdata(va_readdata),
	.vbuf_readdatavalid(va_readdatavalid),
	.vbuf_read(va_read),
	.vbuf_writedata(vbuf_writedata),
	.vbuf_byteenable(vbuf_byteenable),
	.vbuf_write(va_write),
`else
	.vbuf_waitrequest(vbuf_waitrequest),
	.vbuf_readdata(vbuf_readdata),
	.vbuf_readdatavalid(vbuf_readdatavalid),
	.vbuf_read(vbuf_read),
	.vbuf_writedata(vbuf_writedata),
	.vbuf_byteenable(vbuf_byteenable),
	.vbuf_write(vbuf_write),
`endif

	.m_awid(f2s_awid), .m_awaddr(f2s_awaddr), .m_awlen(f2s_awlen), .m_awsize(f2s_awsize), .m_awburst(f2s_awburst),
	.m_awlock(f2s_awlock), .m_awcache(f2s_awcache), .m_awprot(f2s_awprot), .m_awqos(f2s_awqos),
	.m_awuser(f2s_awuser), .m_awregion(f2s_awregion), .m_awvalid(f2s_awvalid), .m_awready(f2s_awready),
	.m_wdata(f2s_wdata), .m_wstrb(f2s_wstrb), .m_wlast(f2s_wlast), .m_wuser(f2s_wuser), .m_wvalid(f2s_wvalid),
	.m_wready(f2s_wready),
	.m_bid(f2s_bid), .m_bresp(f2s_bresp), .m_bvalid(f2s_bvalid), .m_bready(f2s_bready),
	.m_arid(f2s_arid), .m_araddr(f2s_araddr), .m_arlen(f2s_arlen), .m_arsize(f2s_arsize), .m_arburst(f2s_arburst),
	.m_arlock(f2s_arlock), .m_arcache(f2s_arcache), .m_arprot(f2s_arprot), .m_arqos(f2s_arqos),
	.m_aruser(f2s_aruser), .m_arregion(f2s_arregion), .m_arvalid(f2s_arvalid), .m_arready(f2s_arready),
	.m_rid(f2s_rid), .m_rdata(f2s_rdata), .m_rresp(f2s_rresp), .m_rlast(f2s_rlast), .m_rvalid(f2s_rvalid),
	.m_rready(f2s_rready)
);
`endif

`else

// Without the video macro: no osd, no scaler, no PLL of ours; the HDMI pins idle.
assign HDMI_TX_CLK  = 1'b0;
assign HDMI_TX_D    = 24'd0;
assign HDMI_TX_DE   = 1'b0;
assign HDMI_TX_HS   = 1'b0;
assign HDMI_TX_VS   = 1'b0;
assign HDMI_I2C_SCL = 1'bz;
assign HDMI_I2C_SDA = 1'bz;
assign HDMI_MCLK    = 1'b0;
assign HDMI_SCLK    = 1'b0;
assign HDMI_LRCLK   = 1'b0;
assign HDMI_I2S     = 1'b0;

`ifdef MISTER_FB
	`ifdef MISTER_FB_PALETTE
		wire        fb_pal_clk;
		wire  [7:0] fb_pal_a;
		wire [23:0] fb_pal_d;
		wire [23:0] fb_pal_q = 24'd0;   // no ascal: no second palette
		wire        fb_pal_wr;
	`endif
	wire   fb_force_blank;
	wire   fb_vbl = 1'b0;              // no ascal: no o_vbl
`else
	assign fb_en = 0;
	assign fb_fmt = 0;
	assign fb_width = 0;
	assign fb_height = 0;
	assign fb_base = 0;
	assign fb_stride = 0;
`endif

// no pll_audio: CLK_AUDIO is 0
wire clk_audio = 1'b0;

// No DDR master: the core's DDRAM port drops every write and returns zeros
// for every beat of every read, one burst at a time: while a burst is returning (or in reset) it holds waitrequest,
// so a second read is refused until the first is answered, never accepted and lost. The F2SDRAM master is idle.

wire [28:0] ram_address;
wire  [7:0] ram_burstcount;
wire        ram_read;
wire [63:0] ram_writedata;
wire  [7:0] ram_byteenable;
wire        ram_write;
reg   [7:0] ram_beats `DE25_I(8'd0);
always @(posedge ram_clk) begin
	if(rst_ram) ram_beats <= 0;
	else if(ram_read && !ram_beats) ram_beats <= ram_burstcount;
	else if(ram_beats) ram_beats <= ram_beats - 1'd1;
end
wire        ram_waitrequest    = rst_ram | (|ram_beats);
wire [63:0] ram_readdata       = 64'd0;
wire        ram_readdatavalid  = |ram_beats;

assign f2s_araddr = '0;
assign f2s_arburst = '0;
assign f2s_arcache = '0;
assign f2s_arid = '0;
assign f2s_arlen = '0;
assign f2s_arlock = '0;
assign f2s_arprot = '0;
assign f2s_arqos = '0;
assign f2s_arsize = '0;
assign f2s_arvalid = '0;
assign f2s_awaddr = '0;
assign f2s_awburst = '0;
assign f2s_awcache = '0;
assign f2s_awid = '0;
assign f2s_awlen = '0;
assign f2s_awlock = '0;
assign f2s_awprot = '0;
assign f2s_awqos = '0;
assign f2s_awsize = '0;
assign f2s_awvalid = '0;
assign f2s_bready = 1'b1;
assign f2s_rready = 1'b1;
assign f2s_wdata = '0;
assign f2s_wlast = '0;
assign f2s_wstrb = '0;
assign f2s_wvalid = '0;
assign f2s_aruser = '0;
assign f2s_awuser = '0;
assign f2s_wuser = '0;
assign f2s_arregion = '0;
assign f2s_awregion = '0;
`endif

///////////////////  User module connection ////////////////////////////

wire        VGA_DISABLE;
wire        SD_CS, SD_CLK, SD_MOSI;
wire        uart_rts, uart_txd, uart_dsr;
wire        uart_cts_n, uart_rxd, uart_dsr_n;   // to the core; without the lane idle: no modem, no data
`ifdef MISTER_DE25_UART
de25_uart #(.PAGE(`DE25_UART_PAGE)) uart
(
	.clk(clk_lw),
	.rst(rst_lw),
	.released(released),
	.ar_hs(h2f_lw_arvalid & h2f_lw_arready),
	.arlen(h2f_lw_arlen),
	.araddr(h2f_lw_araddr),
	.raddr(lw_raddr),
	.rsel(uart_rsel),
	.rdata(uart_rdata),
	.waddr(lw_waddr),
	.wsel(uart_wsel),
	.write(win_write),
	.wdata(lw_wdata),
	.be(lw_be),
	.irq(uart_irq),
	.core_txd(uart_txd),
	.core_rts(uart_rts),
	.core_dtr(uart_dsr),
	.core_rxd(uart_rxd),
	.core_cts(uart_cts_n),
	.core_dsr(uart_dsr_n)
);
`else
assign uart_cts_n = 1'b1;
assign uart_rxd   = 1'b1;
assign uart_dsr_n = 1'b1;
`endif
wire  [6:0] user_out;
// the on-board SDRAM: the core's ports are the pins; chip 1's select is the complement of chip 0's
assign SDRAM_nCS2 = ~SDRAM_nCS;

`ifdef MISTER_DUAL_SDRAM
// the module's bus goes to its pins as the core drives it, and the core releases it (sys/emu_ports.vh; de25_sdram2_clk): an
// output register fits its pin only beside an enable of its own clock, which the shell does not have
`endif

emu emu
(
	.CLK_50M(clk50),
	.PLL_REFCLK(clk_br),
	.PLL_REFRST(rst_pllddr),
`ifdef MISTER_DE25_CASC
	.PLL_CASCCLK(clk_casc),
	.PLL_CASCLOCKED(pix_locked),
`endif
`ifdef MISTER_DE25_UP
	.PLL_UPCLK(clk_up),
	.PLL_UPLOCKED(up_locked),
`endif
`ifdef MISTER_DE25_RATES
	.RATE_REQ(rate_req),
	.RATE_GNT(rate_gnt),
	.RATE_STAT(rate_stat),
	.RATE_CTL(rate_ctl),
`endif
	.RESET(reset),
	// HPS_BUS[383:46]: the LW window's clk_sys lines (lw_sys_window's hps_lw; bit map: docs/LW_BRIDGE.md)
	.HPS_BUS({lw_bus, f1, hdmi_tx_vs,
				 clk_100_bus, clk_ihdmi,
				 ce_hpix, hde_emu, hhs_fix, hvs_fix,
				 io_wait, clk_sys, io_fpga, io_uio, io_strobe, io_wide, io_din, io_dout}),

`ifdef MISTER_LW_WORDS
	.LW_WORDS_ROLE(lw_words_role),
	.LW_WORDS_RD(lw_words_rd),
	.LW_WORDS_WE(lw_words_we),
	.LW_WORDS_WI(lw_words_wi),
	.LW_WORDS_WD(lw_words_wd),
`endif

	.VGA_R(r_out),
	.VGA_G(g_out),
	.VGA_B(b_out),
	.VGA_HS(hs_emu),
	.VGA_VS(vs_emu),
	.VGA_DE(de_emu),
	.VGA_F1(f1),
	.VGA_SCALER(vga_force_scaler),
	.VGA_DISABLE(VGA_DISABLE),

`ifdef MISTER_DE25_VIDEO
	.HDMI_WIDTH(hdmi_width),     // direct_video is 0 on this board
	.HDMI_HEIGHT(hdmi_height),
`else
	.HDMI_WIDTH(12'd0),
	.HDMI_HEIGHT(12'd0),
`endif
	.HDMI_FREEZE(freeze),
	.HDMI_BLACKOUT(hdmi_blackout),
	.HDMI_BOB_DEINT(bob_deint),

	.LFB_FMT(LFB_FMT),
	.LFB_BASE(LFB_BASE),
	.LFB_WIDTH(LFB_WIDTH),
	.LFB_HEIGHT(LFB_HEIGHT),
	.LFB_STRIDE(LFB_STRIDE),

	.CLK_VIDEO(clk_vid),
	.CE_PIXEL(ce_pix),
	.VGA_SL(scanlines),
	.VIDEO_ARX(ARX),
	.VIDEO_ARY(ARY),

`ifdef MISTER_FB
	.FB_EN(fb_en),
	.FB_FORMAT(fb_fmt),
	.FB_WIDTH(fb_width),
	.FB_HEIGHT(fb_height),
	.FB_BASE(fb_base),
	.FB_STRIDE(fb_stride),
	.FB_VBL(fb_vbl),
	.FB_LL(lowlat),
	.FB_FORCE_BLANK(fb_force_blank),

`ifdef MISTER_FB_PALETTE
	.FB_PAL_CLK (fb_pal_clk),
	.FB_PAL_ADDR(fb_pal_a),
	.FB_PAL_DOUT(fb_pal_d),
	.FB_PAL_DIN (fb_pal_q),
	.FB_PAL_WR  (fb_pal_wr),
`endif

`endif

	.LED_USER(led_user),
	.LED_POWER(led_power),
	.LED_DISK(led_disk),

	.CLK_AUDIO(clk_audio),
	.AUDIO_L(audio_l),
	.AUDIO_R(audio_r),
	.AUDIO_S(audio_s),
	.AUDIO_MIX(audio_mix),

	.ADC_BUS(ADC_BUS),

	.DDRAM_CLK(ram_clk),
	.DDRAM_ADDR(ram_address),
	.DDRAM_BURSTCNT(ram_burstcount),
	.DDRAM_BUSY(ram_waitrequest),
	.DDRAM_DOUT(ram_readdata),
	.DDRAM_DOUT_READY(ram_readdatavalid),
	.DDRAM_RD(ram_read),
	.DDRAM_DIN(ram_writedata),
	.DDRAM_BE(ram_byteenable),
	.DDRAM_WE(ram_write),
`ifdef MISTER_DE25_DDRAM2
	.DDRAM2_CLK(dd2_clk),
	.DDRAM2_ADDR(dd2_address),
	.DDRAM2_BURSTCNT(dd2_burstcount),
	.DDRAM2_BUSY(dd2_waitrequest),
	.DDRAM2_DOUT(dd2_readdata),
	.DDRAM2_DOUT_READY(dd2_readdatavalid),
	.DDRAM2_RD(dd2_read),
	.DDRAM2_DIN(dd2_writedata),
	.DDRAM2_BE(dd2_byteenable),
	.DDRAM2_WE(dd2_write),
`endif

	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),

`ifdef MISTER_DUAL_SDRAM
	.SDRAM2_EN(sdr2_en),
	.SDRAM2_DQ(SDRAM2_DQ),
	.SDRAM2_A(SDRAM2_A),
	.SDRAM2_BA(SDRAM2_BA),
	.SDRAM2_nCS(SDRAM2_nCS),
	.SDRAM2_nWE(SDRAM2_nWE),
	.SDRAM2_nRAS(SDRAM2_nRAS),
	.SDRAM2_nCAS(SDRAM2_nCAS),
	.SDRAM2_CLK(SDRAM2_CLK),
`endif

	.BUTTONS(btn),
	.OSD_STATUS(osd_status),

	// no secondary SD card on this board: no card detected
	.SD_SCK(SD_CLK),
	.SD_MOSI(SD_MOSI),
	.SD_MISO(1'b1),
	.SD_CS(SD_CS),
	.SD_CD(1'b1),

	// the serial lane (MISTER_DE25_UART), else idle lines: RTS and DTR of the host not asserted
	.UART_CTS(uart_cts_n),
	.UART_RTS(uart_rts),
	.UART_RXD(uart_rxd),
	.UART_TXD(uart_txd),
	.UART_DTR(uart_dsr),
	.UART_DSR(uart_dsr_n),

	// no user port on this board: every line reads released (high)
	.USER_OUT(user_out),
	.USER_IN(7'h7F)
);

`ifdef DE25_LANE_LINK
`undef DE25_LANE_LINK
`endif
`ifdef DE25_OSD_PORTS
`undef DE25_OSD_PORTS
`endif
`ifdef DE25_OSD_WPORTS
`undef DE25_OSD_WPORTS
`endif
`ifdef DE25_OCRAM_FIO_LINK
`undef DE25_OCRAM_FIO_LINK
`endif
`ifdef DE25_OCRAM_OSD_PORTS
`undef DE25_OCRAM_OSD_PORTS
`endif
`ifdef DE25_OCRAM_RX_PORTS
`undef DE25_OCRAM_RX_PORTS
`endif
`ifdef DE25_SEC_XNETS
`undef DE25_SEC_XNETS
`endif
`ifdef DE25_LP4B
`undef DE25_LP4B
`endif
`ifdef DE25_LP4B_PINS
`undef DE25_LP4B_PINS
`endif
`ifdef DE25_LP4B_H2F
`undef DE25_LP4B_H2F
`endif

endmodule

/////////////////////////////////////////////////////////////////////

// sys_top.v's sync_fix (the sync polarity normaliser), under its own name (sys_top.v is not in the DE25 build, but
// a bench may read both files), with a synchronous reset on its clock.
module de25_sync_fix
(
	input  wire clk,
	input  wire rst,
	input  wire sync_in,
	output wire sync_out
);

reg        pol `DE25_I(1'b0);
reg [31:0] cnt `DE25_I(32'd0);
reg        s1  `DE25_I(1'b0);
reg        s2  `DE25_I(1'b0);

assign sync_out = sync_in ^ pol;

always @(posedge clk) begin
	if(rst) begin
		pol <= 0;
		cnt <= 0;
		s1  <= 0;
		s2  <= 0;
	end
	else begin
		s1 <= sync_in;
		s2 <= s1;
		cnt <= s2 ? (cnt - 1) : (cnt + 1);

		if(~s2 & s1) begin
			cnt <= 0;
			pol <= cnt[31];
		end
	end
end

endmodule

`default_nettype wire
