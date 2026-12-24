// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_top.sv -- the DE25-Nano board top (de25/README.md)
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

// CONTRACT. The project's top-level entity on the Agilex 5 DE25-Nano: the board's pins, Altera's HPS subsystem
// (hps_subsys, generated from the baseline unchanged) with every port connected deliberately, the shell's clocks
// and resets, and sys_top_de25 (the framework and the core).
// - The EMIF and HPS I/O pins pass straight through under the baseline's own port names: the baseline's pin and
//   I/O assignments (de25/baseline_hps.tcl) apply to them unchanged.
// - The fabric is released in two stages (DESIGN.md 2.2). Stage 1, the SHELL (sys_top_de25's firewall, the
//   hps2fpga answer-all, lw_gp's bridge side; the f2h/f2s keep registers here): clk_br, BF23 through gate_br, enabled
//   by ~ninit_done itself. Stage 2, the FABRIC (everything else: the LW window and blocks, the scan-out block,
//   sys_top_de25's own logic, the shared sys/ modules, emu and its clocks): clk_fab, BF23 through gate_fab, enabled
//   by fab_clk_en & ~ninit_done. fab_clk_en is set by the first store to FABRIC_CTRL.RELEASE and cleared only by
//   ninit_done, asynchronously. clk_fab is two nets of one clock: clk_lw (the window's bridge side) and clk50 (the
//   core's CLK_50M and pll_audio's reference). Before the release no stage-2 register sees a
//   clock edge; the shell answers, every address outside its page reads 0xDEADBEEF, and the host measures BF23
//   (TICKS) first. The one
//   exception (the video macro): pll_ddr runs from user mode, so the F2SDRAM port is clocked for the boot firmware's
//   handshake; ddr_axi4 beside it is held in reset until the release, the shared text on a gated copy.
// - Route A (docs/DE25-VIDEO-INTERFACE.md): BF23 (CLOCK2_50) is the shell's and every core-facing clock's pin;
//   V16 (CLOCK1_50), which the Si5332 trims, is pll_pix's reference alone, ungated, and nothing else's. No PLL here.
//   Both pins are 50 MHz by the board manual, the only frequency an image is built for (make-ip.sh refuses another;
//   de25.sdc, the manifest's refclk_hz), and the host refuses it on a board whose BF23 (TICKS) differs.
// - Resets: every reset here and in sys_top_de25 is one de25_rst_sync cell: ASSERTED ASYNCHRONOUSLY by its sources
//   (so while its clock is stopped, whatever its flops woke as) and released synchronously on the third edge of
//   its clock. rst_br is rst_shell, from ninit_done | h2f_reset; sys_top_de25 makes each stage-2 domain's from
//   ninit_done | h2f_reset | ~RELEASE, and the F2SDRAM port's (rst_f2s) without RELEASE. hps_subsys's bridge resets
//   are synchronised, never the raw level, as Altera's baseline feeds them: lwhps2fpga and hps2fpga take rst_br,
//   f2sdram rst_f2s, and fpga2hps rst_f2s with MISTER_OCRAM (held after it while the mailbox master's VALIDs are
//   up: f2h_hold, its one register outside a cell), else rst_br.
// - A warm reboot (h2f_reset, the fabric image kept) resets the shell and ALL of stage 2 with stage 2's clocks
//   still running: RELEASE reads 0, and the core is HELD IN RESET until a host releases the fabric again.
// - lwhps2fpga: the firewall in sys_top_de25. hps2fpga: axi4_answer_all, which answers every access. f2sdram: ddr_axi4
//   on clk_ddr_f with the video macro, else idle on clk_br. fpga2hps: with MISTER_OCRAM the OCRAM mailbox's master
//   (sys_top_de25's ocram_* bundle through de25_f2h_ocram) on clk_ddr_f and rst_f2s; else idle on clk_br, its
//   outputs feeding a kept register, since a fpga2hps port whose outputs all reach nothing stops the fitter (errors
//   129015/24265, as a third-party port of this board recorded); the f2sdram port's outputs are kept the same way
//   while its master is idle.
// - f2h_irq0/1: sys_top_de25's 64 lines, the DE10's map. The warm-reset handshake (fpgahsreq/fpgahsack, hps_subsys's
//   one handshake conduit) is looped combinationally, as the baseline does; the F2SDRAM flush is the HPS's own.
// No register here depends on its power-up value: each is reset by rst_br or rst_f2s, or cleared by ninit_done.

`ifndef DE25_FAB_I
`ifdef DE25_TB_RS0
`define DE25_FAB_I = 1'b0
`else
`define DE25_FAB_I
`endif
`endif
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

module de25_top
#(
	parameter [20:0] INIT_HOLD = 21'd1999999   // sys_top_de25's: clk_br cycles of core reset after the release
)
(
	// the board's 50 MHz clock inputs (manual table 3-6): BF23 the shell's, V16 pll_pix's alone; DJ35 is not used
	input  wire         CLOCK2_50,
	input  wire         CLOCK1_50,

	input  wire   [1:0] KEY,
	input  wire   [3:0] SW,
	output wire   [7:0] LED,

	// the on-board SDRAM (two 64 MB 1.8 V chips; banks 6G and 6H): the core's SDRAM_* ports, as MiSTer's 128 MB module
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
	// MiSTer's 3.3 V SDRAM module on the GPIO 1 header (JP2; de25/de25_sdram2_pins.tcl): the core's SDRAM2_* ports
	output wire  [12:0] SDRAM2_A,
	inout  wire  [15:0] SDRAM2_DQ,
	output wire   [1:0] SDRAM2_BA,
	output wire         SDRAM2_nWE,
	output wire         SDRAM2_nCAS,
	output wire         SDRAM2_nRAS,
	output wire         SDRAM2_nCS,
	output wire         SDRAM2_CLK,
`endif

	// the ADV7513 (manual table 3-14), 3.3 V: sys_top_de25 drives them with the video macro, else they idle
	output wire         HDMI_TX_CLK,
	output wire  [23:0] HDMI_TX_D,
	output wire         HDMI_TX_DE,
	output wire         HDMI_TX_HS,
	output wire         HDMI_TX_VS,
	input  wire         HDMI_TX_INT,
	inout  wire         HDMI_I2C_SCL,
	inout  wire         HDMI_I2C_SDA,
	output wire         HDMI_MCLK,
	output wire         HDMI_SCLK,
	output wire         HDMI_LRCLK,
	output wire         HDMI_I2S,

	// the MIPI connector's I2C (manual table 3-7), the Si5332's at 0x6A, 3.3 V; released without MISTER_DE25_SI5332
	inout  wire         CAM_I2C_SCL,
	inout  wire         CAM_I2C_SDA,

	// the TLA2518 ADC (manual table 3-17), 3.3 V: SCK, SDO, SDI, CS_n; released by a core that does not use it
	inout  wire   [3:0] ADC_BUS,

	// the HPS EMIF, under the baseline's names
	input  wire         emif_hps_emif_ref_clk_0_clk,
	output wire         emif_hps_emif_mem_0_mem_cs,
	output wire   [5:0] emif_hps_emif_mem_0_mem_ca,
	output wire         emif_hps_emif_mem_0_mem_ck_t,
	output wire         emif_hps_emif_mem_0_mem_cke,
	output wire         emif_hps_emif_mem_0_mem_ck_c,
	inout  wire   [3:0] emif_hps_emif_mem_0_mem_dmi,
	inout  wire  [31:0] emif_hps_emif_mem_0_mem_dq,
	inout  wire   [3:0] emif_hps_emif_mem_0_mem_dqs_t,
	inout  wire   [3:0] emif_hps_emif_mem_0_mem_dqs_c,
	output wire         emif_hps_emif_mem_0_mem_reset_n,
	input  wire         emif_hps_emif_oct_0_oct_rzqin,

	// the HPS I/O, under the baseline's names
	output wire         hps_sdmmc_CCLK,
	inout  wire         hps_sdmmc_CMD,
	inout  wire         hps_sdmmc_D0,
	inout  wire         hps_sdmmc_D1,
	inout  wire         hps_sdmmc_D2,
	inout  wire         hps_sdmmc_D3,
	output wire         hps_emac0_TX_CLK,
	input  wire         hps_emac0_RX_CLK,
	output wire         hps_emac0_TX_CTL,
	input  wire         hps_emac0_RX_CTL,
	output wire         hps_emac0_TXD0,
	output wire         hps_emac0_TXD1,
	input  wire         hps_emac0_RXD0,
	input  wire         hps_emac0_RXD1,
	output wire         hps_emac0_TXD2,
	output wire         hps_emac0_TXD3,
	input  wire         hps_emac0_RXD2,
	input  wire         hps_emac0_RXD3,
	inout  wire         hps_emac0_MDIO,
	output wire         hps_emac0_MDC,
	input  wire         hps_uart1_RX,
	output wire         hps_uart1_TX,
	inout  wire         hps_i2c1_SDA,
	inout  wire         hps_i2c1_SCL,
	inout  wire         hps_gpio1_io4,
	inout  wire         hps_gpio1_io5,
	inout  wire         hps_gpio1_io16,
	inout  wire         hps_gpio1_io19,
	input  wire         hps_usb0_CLK,
	inout  wire         hps_usb0_DATA0,
	inout  wire         hps_usb0_DATA1,
	inout  wire         hps_usb0_DATA2,
	inout  wire         hps_usb0_DATA3,
	inout  wire         hps_usb0_DATA4,
	inout  wire         hps_usb0_DATA5,
	inout  wire         hps_usb0_DATA6,
	inout  wire         hps_usb0_DATA7,
	input  wire         hps_usb0_DIR,
	input  wire         hps_usb0_NXT,
	output wire         hps_usb0_STP,
	input  wire         hps_osc_clk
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
);

/////////////////////////  Declarations  ////////////////////////////////

wire        ninit_done;          // the reset-release IP: high until the whole fabric is in user mode
wire        clk_br;              // stage 1: BF23 through gate_br, from ~ninit_done; also pll_ddr's reference
wire        clk_fab;             // stage 2: BF23 through gate_fab, from fab_clk_en
wire        clk_lw = clk_fab;    // the LW window's bridge side
wire        clk50  = clk_fab;    // the core's CLK_50M; the core pll's, pll_audio's and pll_up's reference (not pll_pix's)
wire        fabric_release;      // sys_top_de25 (lw_gp): FABRIC_CTRL.RELEASE, a clk_br register
reg         fab_clk_en `DE25_FAB_I;   // the stage-2 gate's enable: set by the first RELEASE, cleared by ninit_done
wire        rst_br;              // rst_shell: clk_br, from ninit_done | h2f_reset (the shell, RELEASE included)
wire        h2f_reset;           // hps_subsys: the HPS's fabric reset, active high, asynchronous
wire        warm_reset_req;
wire [63:0] f2h_irq;
wire        clk_f2s, rst_f2s;    // sys_top_de25: the F2SDRAM port's clock and reset (clk_ddr_f with the video macro)

// the lightweight HPS-to-FPGA bridge (to the firewall)
wire [3:0]     h2f_lw_awid;
wire [28:0]    h2f_lw_awaddr;
wire [7:0]     h2f_lw_awlen;
wire [2:0]     h2f_lw_awsize;
wire [1:0]     h2f_lw_awburst;
wire           h2f_lw_awlock;
wire [3:0]     h2f_lw_awcache;
wire [2:0]     h2f_lw_awprot;
wire           h2f_lw_awvalid;
wire           h2f_lw_awready;
wire [31:0]    h2f_lw_wdata;
wire [3:0]     h2f_lw_wstrb;
wire           h2f_lw_wlast;
wire           h2f_lw_wvalid;
wire           h2f_lw_wready;
wire [3:0]     h2f_lw_bid;
wire [1:0]     h2f_lw_bresp;
wire           h2f_lw_bvalid;
wire           h2f_lw_bready;
wire [3:0]     h2f_lw_arid;
wire [28:0]    h2f_lw_araddr;
wire [7:0]     h2f_lw_arlen;
wire [2:0]     h2f_lw_arsize;
wire [1:0]     h2f_lw_arburst;
wire           h2f_lw_arlock;
wire [3:0]     h2f_lw_arcache;
wire [2:0]     h2f_lw_arprot;
wire           h2f_lw_arvalid;
wire           h2f_lw_arready;
wire [3:0]     h2f_lw_rid;
wire [31:0]    h2f_lw_rdata;
wire [1:0]     h2f_lw_rresp;
wire           h2f_lw_rlast;
wire           h2f_lw_rvalid;
wire           h2f_lw_rready;
// the HPS-to-FPGA bridge (to axi4_answer_all)
wire [3:0]     h2f_awid;
wire [37:0]    h2f_awaddr;
wire [7:0]     h2f_awlen;
wire [2:0]     h2f_awsize;
wire [1:0]     h2f_awburst;
wire           h2f_awlock;
wire [3:0]     h2f_awcache;
wire [2:0]     h2f_awprot;
wire           h2f_awvalid;
wire           h2f_awready;
wire [127:0]   h2f_wdata;
wire [15:0]    h2f_wstrb;
wire           h2f_wlast;
wire           h2f_wvalid;
wire           h2f_wready;
wire [3:0]     h2f_bid;
wire [1:0]     h2f_bresp;
wire           h2f_bvalid;
wire           h2f_bready;
wire [3:0]     h2f_arid;
wire [37:0]    h2f_araddr;
wire [7:0]     h2f_arlen;
wire [2:0]     h2f_arsize;
wire [1:0]     h2f_arburst;
wire           h2f_arlock;
wire [3:0]     h2f_arcache;
wire [2:0]     h2f_arprot;
wire           h2f_arvalid;
wire           h2f_arready;
wire [3:0]     h2f_rid;
wire [127:0]   h2f_rdata;
wire [1:0]     h2f_rresp;
wire           h2f_rlast;
wire           h2f_rvalid;
wire           h2f_rready;
// the FPGA-to-SDRAM port (sys_top_de25's master, idle in this revision)
wire [39:0]    f2s_araddr;
wire [1:0]     f2s_arburst;
wire [3:0]     f2s_arcache;
wire [4:0]     f2s_arid;
wire [7:0]     f2s_arlen;
wire           f2s_arlock;
wire [2:0]     f2s_arprot;
wire [3:0]     f2s_arqos;
wire           f2s_arready;
wire [2:0]     f2s_arsize;
wire           f2s_arvalid;
wire [39:0]    f2s_awaddr;
wire [1:0]     f2s_awburst;
wire [3:0]     f2s_awcache;
wire [4:0]     f2s_awid;
wire [7:0]     f2s_awlen;
wire           f2s_awlock;
wire [2:0]     f2s_awprot;
wire [3:0]     f2s_awqos;
wire           f2s_awready;
wire [2:0]     f2s_awsize;
wire           f2s_awvalid;
wire [4:0]     f2s_bid;
wire           f2s_bready;
wire [1:0]     f2s_bresp;
wire           f2s_bvalid;
wire [255:0]   f2s_rdata;
wire [4:0]     f2s_rid;
wire           f2s_rlast;
wire           f2s_rready;
wire [1:0]     f2s_rresp;
wire           f2s_rvalid;
wire [255:0]   f2s_wdata;
wire           f2s_wlast;
wire           f2s_wready;
wire [31:0]    f2s_wstrb;
wire           f2s_wvalid;
wire [7:0]     f2s_aruser;
wire [7:0]     f2s_awuser;
wire [7:0]     f2s_wuser;
wire [7:0]     f2s_buser;
wire [3:0]     f2s_arregion;
wire [7:0]     f2s_ruser;
wire [3:0]     f2s_awregion;
// the FPGA-to-HPS port: the OCRAM mailbox's master through de25_f2h_ocram (MISTER_OCRAM), else tied idle. Its clock
// and reset are the F2SDRAM port's with MISTER_OCRAM (clk_ddr_f, which that tier needs: sys_top_de25's guard), else
// the shell's.
`ifdef MISTER_OCRAM
wire           clk_f2h = clk_f2s;
wire           rst_f2h;            // rst_f2s, held until the master's VALIDs are low (f2h_hold below)
// sys_top_de25's ocram_* bundle (AXI3, 32-bit data)
wire  [7:0]    ocram_awid, ocram_wid, ocram_arid;
wire [31:0]    ocram_awaddr, ocram_wdata, ocram_araddr, ocram_rdata;
wire  [3:0]    ocram_awlen, ocram_awcache, ocram_wstrb, ocram_arlen, ocram_arcache;
wire  [2:0]    ocram_awsize, ocram_awprot, ocram_arsize, ocram_arprot;
wire  [1:0]    ocram_awburst, ocram_awlock, ocram_bresp, ocram_arburst, ocram_arlock, ocram_rresp;
wire  [4:0]    ocram_awuser, ocram_aruser;
wire           ocram_awvalid, ocram_awready, ocram_wlast, ocram_wvalid, ocram_wready;
wire           ocram_bvalid, ocram_bready, ocram_arvalid, ocram_arready, ocram_rvalid, ocram_rready;
// the port's inputs, from de25_f2h_ocram
wire [4:0]     f2h_awid, f2h_arid;
wire [37:0]    f2h_awaddr, f2h_araddr;
wire [1:0]     f2h_awdomain, f2h_ardomain, f2h_awburst, f2h_arburst;
wire [3:0]     f2h_awsnoop, f2h_arsnoop, f2h_awcache, f2h_arcache, f2h_awqos, f2h_arqos, f2h_awregion, f2h_arregion;
wire [7:0]     f2h_awlen, f2h_arlen, f2h_awuser, f2h_aruser, f2h_wuser;
wire [2:0]     f2h_awsize, f2h_arsize, f2h_awprot, f2h_arprot;
wire           f2h_awlock, f2h_arlock, f2h_awvalid, f2h_arvalid, f2h_wlast, f2h_wvalid, f2h_bready, f2h_rready;
wire [10:0]    f2h_awstashnid;
wire           f2h_awstashniden, f2h_awstashlpiden;
wire [4:0]     f2h_awstashlpid;
wire [5:0]     f2h_awatop;
wire [255:0]   f2h_wdata;
wire [31:0]    f2h_wstrb;
// The port's reset outlasts rst_f2s until the master's AW, W and AR VALIDs are all low. At a warm reboot the
// master keeps a transaction it started up through its own reset and drops it only as that reset ends, a few
// cycles after rst_f2s's: a port out of reset in those cycles would take it.
reg            f2h_hold;
always @(posedge clk_f2s or posedge rst_f2s) begin
	if (rst_f2s) f2h_hold <= 1'b1;
	else if (~(ocram_awvalid | ocram_wvalid | ocram_arvalid)) f2h_hold <= 1'b0;
end
assign rst_f2h = f2h_hold;
`else
wire           clk_f2h = clk_br;
wire           rst_f2h = rst_br;
`endif
// the port's outputs
wire           f2h_awready;
wire           f2h_wready;
wire [4:0]     f2h_bid;
wire [1:0]     f2h_bresp;
wire           f2h_bvalid;
wire           f2h_arready;
wire [4:0]     f2h_rid;
wire [255:0]   f2h_rdata;
wire [1:0]     f2h_rresp;
wire           f2h_rlast;
wire           f2h_rvalid;
wire [7:0]     f2h_buser;
wire [7:0]     f2h_ruser;

/////////////////////////  Clocks and resets  ////////////////////////////////

user_rst_clkgate rst_release
(
	.ninit_done(ninit_done)
);

de25_clkgate gate_br
(
	.inclk(CLOCK2_50),
	.ena(~ninit_done),
	.outclk(clk_br)
);

de25_clkgate gate_fab
(
	.inclk(CLOCK2_50),
	.ena(fab_clk_en & ~ninit_done),
	.outclk(clk_fab)
);

// rst_shell: the shell restarts with a warm reboot of the HPS, RELEASE with it.
de25_rst_sync br_rst(.clk(clk_br), .src(ninit_done | h2f_reset), .q(rst_br));

// The stage-2 clocks open once: a warm reboot (h2f_reset, which clears RELEASE) resets stage 2 with its clocks
// still running, so no master is frozen mid-burst. ninit_done clears the enable asynchronously and also gates it,
// so the enable is 0 from configuration on, before clk_br's first edge, whatever fab_clk_en woke as.
always @(posedge clk_br or posedge ninit_done) begin
	if (ninit_done) fab_clk_en <= 1'b0;
	else if (fabric_release) fab_clk_en <= 1'b1;
end

/////////////////////////  The HPS subsystem  ////////////////////////////////

hps_subsys hps
(
	.emif_hps_emif_mem_0_mem_cs(emif_hps_emif_mem_0_mem_cs),
	.emif_hps_emif_mem_0_mem_ca(emif_hps_emif_mem_0_mem_ca),
	.emif_hps_emif_mem_0_mem_cke(emif_hps_emif_mem_0_mem_cke),
	.emif_hps_emif_mem_0_mem_dq(emif_hps_emif_mem_0_mem_dq),
	.emif_hps_emif_mem_0_mem_dqs_t(emif_hps_emif_mem_0_mem_dqs_t),
	.emif_hps_emif_mem_0_mem_dqs_c(emif_hps_emif_mem_0_mem_dqs_c),
	.emif_hps_emif_mem_0_mem_dmi(emif_hps_emif_mem_0_mem_dmi),
	.emif_hps_emif_mem_ck_0_mem_ck_t(emif_hps_emif_mem_0_mem_ck_t),
	.emif_hps_emif_mem_ck_0_mem_ck_c(emif_hps_emif_mem_0_mem_ck_c),
	.emif_hps_emif_mem_reset_n_mem_reset_n(emif_hps_emif_mem_0_mem_reset_n),
	.emif_hps_emif_oct_0_oct_rzqin(emif_hps_emif_oct_0_oct_rzqin),
	.emif_hps_emif_ref_clk_0_clk(emif_hps_emif_ref_clk_0_clk),
	.f2h_irq0_in_irq(f2h_irq[31:0]),
	.f2h_irq1_in_irq(f2h_irq[63:32]),
	.f2sdram_araddr(f2s_araddr),
	.f2sdram_arburst(f2s_arburst),
	.f2sdram_arcache(f2s_arcache),
	.f2sdram_arid(f2s_arid),
	.f2sdram_arlen(f2s_arlen),
	.f2sdram_arlock(f2s_arlock),
	.f2sdram_arprot(f2s_arprot),
	.f2sdram_arqos(f2s_arqos),
	.f2sdram_arready(f2s_arready),
	.f2sdram_arsize(f2s_arsize),
	.f2sdram_arvalid(f2s_arvalid),
	.f2sdram_awaddr(f2s_awaddr),
	.f2sdram_awburst(f2s_awburst),
	.f2sdram_awcache(f2s_awcache),
	.f2sdram_awid(f2s_awid),
	.f2sdram_awlen(f2s_awlen),
	.f2sdram_awlock(f2s_awlock),
	.f2sdram_awprot(f2s_awprot),
	.f2sdram_awqos(f2s_awqos),
	.f2sdram_awready(f2s_awready),
	.f2sdram_awsize(f2s_awsize),
	.f2sdram_awvalid(f2s_awvalid),
	.f2sdram_bid(f2s_bid),
	.f2sdram_bready(f2s_bready),
	.f2sdram_bresp(f2s_bresp),
	.f2sdram_bvalid(f2s_bvalid),
	.f2sdram_rdata(f2s_rdata),
	.f2sdram_rid(f2s_rid),
	.f2sdram_rlast(f2s_rlast),
	.f2sdram_rready(f2s_rready),
	.f2sdram_rresp(f2s_rresp),
	.f2sdram_rvalid(f2s_rvalid),
	.f2sdram_wdata(f2s_wdata),
	.f2sdram_wlast(f2s_wlast),
	.f2sdram_wready(f2s_wready),
	.f2sdram_wstrb(f2s_wstrb),
	.f2sdram_wvalid(f2s_wvalid),
	.f2sdram_aruser(f2s_aruser),
	.f2sdram_awuser(f2s_awuser),
	.f2sdram_wuser(f2s_wuser),
	.f2sdram_buser(f2s_buser),
	.f2sdram_arregion(f2s_arregion),
	.f2sdram_ruser(f2s_ruser),
	.f2sdram_awregion(f2s_awregion),
	.f2sdram_clk_clk(clk_f2s),
	.f2sdram_rst_reset(rst_f2s),
`ifdef MISTER_OCRAM
	.fpga2hps_awid(f2h_awid),
	.fpga2hps_awaddr(f2h_awaddr),
	.fpga2hps_awdomain(f2h_awdomain),
	.fpga2hps_awsnoop(f2h_awsnoop),
	.fpga2hps_awlen(f2h_awlen),
	.fpga2hps_awsize(f2h_awsize),
	.fpga2hps_arsize(f2h_arsize),
	.fpga2hps_awburst(f2h_awburst),
	.fpga2hps_awlock(f2h_awlock),
	.fpga2hps_awcache(f2h_awcache),
	.fpga2hps_awprot(f2h_awprot),
	.fpga2hps_awqos(f2h_awqos),
	.fpga2hps_awvalid(f2h_awvalid),
	.fpga2hps_awready(f2h_awready),
	.fpga2hps_wdata(f2h_wdata),
	.fpga2hps_wstrb(f2h_wstrb),
	.fpga2hps_wlast(f2h_wlast),
	.fpga2hps_wvalid(f2h_wvalid),
	.fpga2hps_wready(f2h_wready),
	.fpga2hps_awstashnid(f2h_awstashnid),
	.fpga2hps_awstashniden(f2h_awstashniden),
	.fpga2hps_awstashlpid(f2h_awstashlpid),
	.fpga2hps_awstashlpiden(f2h_awstashlpiden),
	.fpga2hps_awatop(f2h_awatop),
	.fpga2hps_bid(f2h_bid),
	.fpga2hps_bresp(f2h_bresp),
	.fpga2hps_bvalid(f2h_bvalid),
	.fpga2hps_bready(f2h_bready),
	.fpga2hps_arid(f2h_arid),
	.fpga2hps_araddr(f2h_araddr),
	.fpga2hps_ardomain(f2h_ardomain),
	.fpga2hps_arsnoop(f2h_arsnoop),
	.fpga2hps_arlen(f2h_arlen),
	.fpga2hps_arburst(f2h_arburst),
	.fpga2hps_arlock(f2h_arlock),
	.fpga2hps_arcache(f2h_arcache),
	.fpga2hps_arprot(f2h_arprot),
	.fpga2hps_arqos(f2h_arqos),
	.fpga2hps_arvalid(f2h_arvalid),
	.fpga2hps_arready(f2h_arready),
	.fpga2hps_rid(f2h_rid),
	.fpga2hps_rdata(f2h_rdata),
	.fpga2hps_rresp(f2h_rresp),
	.fpga2hps_rlast(f2h_rlast),
	.fpga2hps_rvalid(f2h_rvalid),
	.fpga2hps_rready(f2h_rready),
	.fpga2hps_aruser(f2h_aruser),
	.fpga2hps_awuser(f2h_awuser),
	.fpga2hps_arregion(f2h_arregion),
	.fpga2hps_awregion(f2h_awregion),
	.fpga2hps_wuser(f2h_wuser),
	.fpga2hps_buser(f2h_buser),
	.fpga2hps_ruser(f2h_ruser),
`else
	.fpga2hps_awid('0),
	.fpga2hps_awaddr('0),
	.fpga2hps_awdomain('0),
	.fpga2hps_awsnoop('0),
	.fpga2hps_awlen('0),
	.fpga2hps_awsize('0),
	.fpga2hps_arsize('0),
	.fpga2hps_awburst('0),
	.fpga2hps_awlock('0),
	.fpga2hps_awcache('0),
	.fpga2hps_awprot('0),
	.fpga2hps_awqos('0),
	.fpga2hps_awvalid('0),
	.fpga2hps_awready(f2h_awready),
	.fpga2hps_wdata('0),
	.fpga2hps_wstrb('0),
	.fpga2hps_wlast('0),
	.fpga2hps_wvalid('0),
	.fpga2hps_wready(f2h_wready),
	.fpga2hps_awstashnid('0),
	.fpga2hps_awstashniden('0),
	.fpga2hps_awstashlpid('0),
	.fpga2hps_awstashlpiden('0),
	.fpga2hps_awatop('0),
	.fpga2hps_bid(f2h_bid),
	.fpga2hps_bresp(f2h_bresp),
	.fpga2hps_bvalid(f2h_bvalid),
	.fpga2hps_bready(1'b1),
	.fpga2hps_arid('0),
	.fpga2hps_araddr('0),
	.fpga2hps_ardomain('0),
	.fpga2hps_arsnoop('0),
	.fpga2hps_arlen('0),
	.fpga2hps_arburst('0),
	.fpga2hps_arlock('0),
	.fpga2hps_arcache('0),
	.fpga2hps_arprot('0),
	.fpga2hps_arqos('0),
	.fpga2hps_arvalid('0),
	.fpga2hps_arready(f2h_arready),
	.fpga2hps_rid(f2h_rid),
	.fpga2hps_rdata(f2h_rdata),
	.fpga2hps_rresp(f2h_rresp),
	.fpga2hps_rlast(f2h_rlast),
	.fpga2hps_rvalid(f2h_rvalid),
	.fpga2hps_rready(1'b1),
	.fpga2hps_aruser('0),
	.fpga2hps_awuser('0),
	.fpga2hps_arregion('0),
	.fpga2hps_awregion('0),
	.fpga2hps_wuser('0),
	.fpga2hps_buser(f2h_buser),
	.fpga2hps_ruser(f2h_ruser),
`endif
	.fpga2hps_clk_clk(clk_f2h),
	.fpga2hps_rst_reset(rst_f2h),
	.h2f_reset_reset(h2f_reset),
	.h2f_warm_reset_handshake_reset_req(warm_reset_req),
	.h2f_warm_reset_handshake_reset_ack(warm_reset_req),
	.hps2fpga_awid(h2f_awid),
	.hps2fpga_awaddr(h2f_awaddr),
	.hps2fpga_awlen(h2f_awlen),
	.hps2fpga_awsize(h2f_awsize),
	.hps2fpga_awburst(h2f_awburst),
	.hps2fpga_awlock(h2f_awlock),
	.hps2fpga_awcache(h2f_awcache),
	.hps2fpga_awprot(h2f_awprot),
	.hps2fpga_awvalid(h2f_awvalid),
	.hps2fpga_awready(h2f_awready),
	.hps2fpga_wdata(h2f_wdata),
	.hps2fpga_wstrb(h2f_wstrb),
	.hps2fpga_wlast(h2f_wlast),
	.hps2fpga_wvalid(h2f_wvalid),
	.hps2fpga_wready(h2f_wready),
	.hps2fpga_bid(h2f_bid),
	.hps2fpga_bresp(h2f_bresp),
	.hps2fpga_bvalid(h2f_bvalid),
	.hps2fpga_bready(h2f_bready),
	.hps2fpga_arid(h2f_arid),
	.hps2fpga_araddr(h2f_araddr),
	.hps2fpga_arlen(h2f_arlen),
	.hps2fpga_arsize(h2f_arsize),
	.hps2fpga_arburst(h2f_arburst),
	.hps2fpga_arlock(h2f_arlock),
	.hps2fpga_arcache(h2f_arcache),
	.hps2fpga_arprot(h2f_arprot),
	.hps2fpga_arvalid(h2f_arvalid),
	.hps2fpga_arready(h2f_arready),
	.hps2fpga_rid(h2f_rid),
	.hps2fpga_rdata(h2f_rdata),
	.hps2fpga_rresp(h2f_rresp),
	.hps2fpga_rlast(h2f_rlast),
	.hps2fpga_rvalid(h2f_rvalid),
	.hps2fpga_rready(h2f_rready),
	.hps2fpga_clk_clk(clk_br),
	.hps2fpga_rst_reset(rst_br),
	.hps_io_hps_osc_clk(hps_osc_clk),
	.hps_io_sdmmc_data0(hps_sdmmc_D0),
	.hps_io_sdmmc_data1(hps_sdmmc_D1),
	.hps_io_sdmmc_cclk(hps_sdmmc_CCLK),
	.hps_io_sdmmc_data2(hps_sdmmc_D2),
	.hps_io_sdmmc_data3(hps_sdmmc_D3),
	.hps_io_sdmmc_cmd(hps_sdmmc_CMD),
	.hps_io_usb0_clk(hps_usb0_CLK),
	.hps_io_usb0_stp(hps_usb0_STP),
	.hps_io_usb0_dir(hps_usb0_DIR),
	.hps_io_usb0_data0(hps_usb0_DATA0),
	.hps_io_usb0_data1(hps_usb0_DATA1),
	.hps_io_usb0_nxt(hps_usb0_NXT),
	.hps_io_usb0_data2(hps_usb0_DATA2),
	.hps_io_usb0_data3(hps_usb0_DATA3),
	.hps_io_usb0_data4(hps_usb0_DATA4),
	.hps_io_usb0_data5(hps_usb0_DATA5),
	.hps_io_usb0_data6(hps_usb0_DATA6),
	.hps_io_usb0_data7(hps_usb0_DATA7),
	.hps_io_emac0_tx_clk(hps_emac0_TX_CLK),
	.hps_io_emac0_tx_ctl(hps_emac0_TX_CTL),
	.hps_io_emac0_rx_clk(hps_emac0_RX_CLK),
	.hps_io_emac0_rx_ctl(hps_emac0_RX_CTL),
	.hps_io_emac0_txd0(hps_emac0_TXD0),
	.hps_io_emac0_txd1(hps_emac0_TXD1),
	.hps_io_emac0_rxd0(hps_emac0_RXD0),
	.hps_io_emac0_rxd1(hps_emac0_RXD1),
	.hps_io_emac0_txd2(hps_emac0_TXD2),
	.hps_io_emac0_txd3(hps_emac0_TXD3),
	.hps_io_emac0_rxd2(hps_emac0_RXD2),
	.hps_io_emac0_rxd3(hps_emac0_RXD3),
	.hps_io_mdio0_mdio(hps_emac0_MDIO),
	.hps_io_mdio0_mdc(hps_emac0_MDC),
	.hps_io_uart1_tx(hps_uart1_TX),
	.hps_io_uart1_rx(hps_uart1_RX),
	.hps_io_i2c1_sda(hps_i2c1_SDA),
	.hps_io_i2c1_scl(hps_i2c1_SCL),
	.hps_io_gpio28(hps_gpio1_io4),
	.hps_io_gpio34(hps_gpio1_io5),
	.hps_io_gpio40(hps_gpio1_io16),
	.hps_io_gpio41(hps_gpio1_io19),
	.lwhps2fpga_awid(h2f_lw_awid),
	.lwhps2fpga_awaddr(h2f_lw_awaddr),
	.lwhps2fpga_awlen(h2f_lw_awlen),
	.lwhps2fpga_awsize(h2f_lw_awsize),
	.lwhps2fpga_awburst(h2f_lw_awburst),
	.lwhps2fpga_awlock(h2f_lw_awlock),
	.lwhps2fpga_awcache(h2f_lw_awcache),
	.lwhps2fpga_awprot(h2f_lw_awprot),
	.lwhps2fpga_awvalid(h2f_lw_awvalid),
	.lwhps2fpga_awready(h2f_lw_awready),
	.lwhps2fpga_wdata(h2f_lw_wdata),
	.lwhps2fpga_wstrb(h2f_lw_wstrb),
	.lwhps2fpga_wlast(h2f_lw_wlast),
	.lwhps2fpga_wvalid(h2f_lw_wvalid),
	.lwhps2fpga_wready(h2f_lw_wready),
	.lwhps2fpga_bid(h2f_lw_bid),
	.lwhps2fpga_bresp(h2f_lw_bresp),
	.lwhps2fpga_bvalid(h2f_lw_bvalid),
	.lwhps2fpga_bready(h2f_lw_bready),
	.lwhps2fpga_arid(h2f_lw_arid),
	.lwhps2fpga_araddr(h2f_lw_araddr),
	.lwhps2fpga_arlen(h2f_lw_arlen),
	.lwhps2fpga_arsize(h2f_lw_arsize),
	.lwhps2fpga_arburst(h2f_lw_arburst),
	.lwhps2fpga_arlock(h2f_lw_arlock),
	.lwhps2fpga_arcache(h2f_lw_arcache),
	.lwhps2fpga_arprot(h2f_lw_arprot),
	.lwhps2fpga_arvalid(h2f_lw_arvalid),
	.lwhps2fpga_arready(h2f_lw_arready),
	.lwhps2fpga_rid(h2f_lw_rid),
	.lwhps2fpga_rdata(h2f_lw_rdata),
	.lwhps2fpga_rresp(h2f_lw_rresp),
	.lwhps2fpga_rlast(h2f_lw_rlast),
	.lwhps2fpga_rvalid(h2f_lw_rvalid),
	.lwhps2fpga_rready(h2f_lw_rready),
	.lwhps2fpga_clk_clk(clk_br),
	.lwhps2fpga_rst_reset(rst_br)
);

// The HPS-to-FPGA bridge: every access answered (reads 0xDEADBEEF, stores dropped).
`ifdef DE25_LP4B_H2F
// The bridge as a master of the fabric-side LPDDR4 (de25_lp4b's ddr_axi4): it answers all itself while h2f_ram_en is 0.
wire        h2f_ram_en, h2f_ram_nr_ev;
wire [26:0] h2f_ram_address;
wire  [7:0] h2f_ram_burstcount;
wire        h2f_ram_waitrequest, h2f_ram_readdatavalid, h2f_ram_read, h2f_ram_write;
wire [63:0] h2f_ram_readdata, h2f_ram_writedata;
wire  [7:0] h2f_ram_byteenable;
de25_h2f_ram #(.AW(38), .IW(4)) h2f_ram
(
	.clk(clk_br),
	.rst(rst_br),
	.en(h2f_ram_en),
	.nr_ev(h2f_ram_nr_ev),
	.dead(),
	.awid(h2f_awid), .awaddr(h2f_awaddr), .awlen(h2f_awlen), .awsize(h2f_awsize), .awburst(h2f_awburst),
	.awvalid(h2f_awvalid), .awready(h2f_awready),
	.wdata(h2f_wdata), .wstrb(h2f_wstrb), .wlast(h2f_wlast), .wvalid(h2f_wvalid), .wready(h2f_wready),
	.bid(h2f_bid), .bresp(h2f_bresp), .bvalid(h2f_bvalid), .bready(h2f_bready),
	.arid(h2f_arid), .araddr(h2f_araddr), .arlen(h2f_arlen), .arsize(h2f_arsize), .arburst(h2f_arburst),
	.arvalid(h2f_arvalid), .arready(h2f_arready),
	.rid(h2f_rid), .rdata(h2f_rdata), .rresp(h2f_rresp), .rlast(h2f_rlast), .rvalid(h2f_rvalid), .rready(h2f_rready),
	.ram_address(h2f_ram_address), .ram_burstcount(h2f_ram_burstcount), .ram_waitrequest(h2f_ram_waitrequest),
	.ram_readdata(h2f_ram_readdata), .ram_readdatavalid(h2f_ram_readdatavalid), .ram_read(h2f_ram_read),
	.ram_writedata(h2f_ram_writedata), .ram_byteenable(h2f_ram_byteenable), .ram_write(h2f_ram_write)
);
`else
axi4_answer_all #(.DW(128), .AW(38), .IW(4)) h2f_answer
(
	.clk(clk_br),
	.rst(rst_br),
	.hps_rst_n(~h2f_reset),
	.idle(),

	.awid(h2f_awid),
	.awaddr(h2f_awaddr),
	.awlen(h2f_awlen),
	.awsize(h2f_awsize),
	.awburst(h2f_awburst),
	.awlock(h2f_awlock),
	.awcache(h2f_awcache),
	.awprot(h2f_awprot),
	.awvalid(h2f_awvalid),
	.awready(h2f_awready),
	.wdata(h2f_wdata),
	.wstrb(h2f_wstrb),
	.wlast(h2f_wlast),
	.wvalid(h2f_wvalid),
	.wready(h2f_wready),
	.bid(h2f_bid),
	.bresp(h2f_bresp),
	.bvalid(h2f_bvalid),
	.bready(h2f_bready),
	.arid(h2f_arid),
	.araddr(h2f_araddr),
	.arlen(h2f_arlen),
	.arsize(h2f_arsize),
	.arburst(h2f_arburst),
	.arlock(h2f_arlock),
	.arcache(h2f_arcache),
	.arprot(h2f_arprot),
	.arvalid(h2f_arvalid),
	.arready(h2f_arready),
	.rid(h2f_rid),
	.rdata(h2f_rdata),
	.rresp(h2f_rresp),
	.rlast(h2f_rlast),
	.rvalid(h2f_rvalid),
	.rready(h2f_rready)
);
`endif

`ifdef MISTER_OCRAM
// The fpga2hps port's master: sys_top_de25's OCRAM mailbox bus, widened (sys/de25/de25_f2h_ocram.sv).
de25_f2h_ocram f2h_ocram
(
	.awid(ocram_awid), .awaddr(ocram_awaddr), .awlen(ocram_awlen), .awsize(ocram_awsize), .awburst(ocram_awburst),
	.awlock(ocram_awlock), .awcache(ocram_awcache), .awprot(ocram_awprot), .awuser(ocram_awuser),
	.awvalid(ocram_awvalid), .awready(ocram_awready),
	.wid(ocram_wid), .wdata(ocram_wdata), .wstrb(ocram_wstrb), .wlast(ocram_wlast), .wvalid(ocram_wvalid),
	.wready(ocram_wready),
	.bresp(ocram_bresp), .bvalid(ocram_bvalid), .bready(ocram_bready),
	.arid(ocram_arid), .araddr(ocram_araddr), .arlen(ocram_arlen), .arsize(ocram_arsize), .arburst(ocram_arburst),
	.arlock(ocram_arlock), .arcache(ocram_arcache), .arprot(ocram_arprot), .aruser(ocram_aruser),
	.arvalid(ocram_arvalid), .arready(ocram_arready),
	.rdata(ocram_rdata), .rresp(ocram_rresp), .rvalid(ocram_rvalid), .rready(ocram_rready),

	.f2h_awid(f2h_awid), .f2h_awaddr(f2h_awaddr), .f2h_awdomain(f2h_awdomain), .f2h_awsnoop(f2h_awsnoop),
	.f2h_awlen(f2h_awlen), .f2h_awsize(f2h_awsize), .f2h_awburst(f2h_awburst), .f2h_awlock(f2h_awlock),
	.f2h_awcache(f2h_awcache), .f2h_awprot(f2h_awprot), .f2h_awqos(f2h_awqos), .f2h_awregion(f2h_awregion),
	.f2h_awuser(f2h_awuser), .f2h_awstashnid(f2h_awstashnid), .f2h_awstashniden(f2h_awstashniden),
	.f2h_awstashlpid(f2h_awstashlpid), .f2h_awstashlpiden(f2h_awstashlpiden), .f2h_awatop(f2h_awatop),
	.f2h_awvalid(f2h_awvalid), .f2h_awready(f2h_awready),
	.f2h_wdata(f2h_wdata), .f2h_wstrb(f2h_wstrb), .f2h_wuser(f2h_wuser), .f2h_wlast(f2h_wlast),
	.f2h_wvalid(f2h_wvalid), .f2h_wready(f2h_wready),
	.f2h_bresp(f2h_bresp), .f2h_bvalid(f2h_bvalid), .f2h_bready(f2h_bready),
	.f2h_arid(f2h_arid), .f2h_araddr(f2h_araddr), .f2h_ardomain(f2h_ardomain), .f2h_arsnoop(f2h_arsnoop),
	.f2h_arlen(f2h_arlen), .f2h_arsize(f2h_arsize), .f2h_arburst(f2h_arburst), .f2h_arlock(f2h_arlock),
	.f2h_arcache(f2h_arcache), .f2h_arprot(f2h_arprot), .f2h_arqos(f2h_arqos), .f2h_arregion(f2h_arregion),
	.f2h_aruser(f2h_aruser), .f2h_arvalid(f2h_arvalid), .f2h_arready(f2h_arready),
	.f2h_rdata(f2h_rdata), .f2h_rresp(f2h_rresp), .f2h_rvalid(f2h_rvalid), .f2h_rready(f2h_rready)
);
`endif

// The idle ports' outputs, kept (see the contract): one register each, reset by its port's reset, read by nothing.
// f2s_keep is on the F2SDRAM port's own clock (clk_ddr_f with the video macro, where it also keeps BUSER and RUSER);
// f2h_keep on the fpga2hps port's (clk_f2h), all its outputs while idle, those de25_f2h_ocram does not read with
// MISTER_OCRAM.
(* noprune *) reg f2h_keep `DE25_I(1'b0);
(* noprune *) reg f2s_keep `DE25_I(1'b0);
always @(posedge clk_f2h) begin
	if (rst_f2h) f2h_keep <= 1'b0;
`ifdef MISTER_OCRAM
	else f2h_keep <= ^f2h_bid ^ ^f2h_rid ^ ^f2h_rlast ^ ^f2h_buser ^ ^f2h_ruser;
`else
	else f2h_keep <= ^f2h_awready ^ ^f2h_wready ^ ^f2h_bid ^ ^f2h_bresp ^ ^f2h_bvalid ^ ^f2h_arready ^ ^f2h_rid
	               ^ ^f2h_rdata ^ ^f2h_rresp ^ ^f2h_rlast ^ ^f2h_rvalid ^ ^f2h_buser ^ ^f2h_ruser;
`endif
end
always @(posedge clk_f2s) begin
	if (rst_f2s) f2s_keep <= 1'b0;
	else f2s_keep <= ^f2s_awready ^ ^f2s_wready ^ ^f2s_bid ^ ^f2s_bresp ^ ^f2s_buser ^ ^f2s_bvalid ^ ^f2s_arready
	               ^ ^f2s_rid ^ ^f2s_rdata ^ ^f2s_rresp ^ ^f2s_ruser ^ ^f2s_rlast ^ ^f2s_rvalid;
end

/////////////////////////  The framework and the core  ////////////////////////////////

sys_top_de25 #(.INIT_HOLD(INIT_HOLD)) sys_top
(
	.clk_br(clk_br),
	.rst_br(rst_br),
	.fabric_release(fabric_release),
	.ninit_done(ninit_done),
	.clk_lw(clk_lw),
	.clk50(clk50),
	.clk_pixref(CLOCK1_50),
	.hps_rst_n(~h2f_reset),
	.pll_rst(~fab_clk_en | ninit_done),
	.clk_f2s(clk_f2s),
	.rst_f2s(rst_f2s),

	.h2f_lw_awid(h2f_lw_awid),
	.h2f_lw_awaddr(h2f_lw_awaddr),
	.h2f_lw_awlen(h2f_lw_awlen),
	.h2f_lw_awsize(h2f_lw_awsize),
	.h2f_lw_awburst(h2f_lw_awburst),
	.h2f_lw_awlock(h2f_lw_awlock),
	.h2f_lw_awcache(h2f_lw_awcache),
	.h2f_lw_awprot(h2f_lw_awprot),
	.h2f_lw_awvalid(h2f_lw_awvalid),
	.h2f_lw_awready(h2f_lw_awready),
	.h2f_lw_wdata(h2f_lw_wdata),
	.h2f_lw_wstrb(h2f_lw_wstrb),
	.h2f_lw_wlast(h2f_lw_wlast),
	.h2f_lw_wvalid(h2f_lw_wvalid),
	.h2f_lw_wready(h2f_lw_wready),
	.h2f_lw_bid(h2f_lw_bid),
	.h2f_lw_bresp(h2f_lw_bresp),
	.h2f_lw_bvalid(h2f_lw_bvalid),
	.h2f_lw_bready(h2f_lw_bready),
	.h2f_lw_arid(h2f_lw_arid),
	.h2f_lw_araddr(h2f_lw_araddr),
	.h2f_lw_arlen(h2f_lw_arlen),
	.h2f_lw_arsize(h2f_lw_arsize),
	.h2f_lw_arburst(h2f_lw_arburst),
	.h2f_lw_arlock(h2f_lw_arlock),
	.h2f_lw_arcache(h2f_lw_arcache),
	.h2f_lw_arprot(h2f_lw_arprot),
	.h2f_lw_arvalid(h2f_lw_arvalid),
	.h2f_lw_arready(h2f_lw_arready),
	.h2f_lw_rid(h2f_lw_rid),
	.h2f_lw_rdata(h2f_lw_rdata),
	.h2f_lw_rresp(h2f_lw_rresp),
	.h2f_lw_rlast(h2f_lw_rlast),
	.h2f_lw_rvalid(h2f_lw_rvalid),
	.h2f_lw_rready(h2f_lw_rready),

	.f2s_araddr(f2s_araddr),
	.f2s_arburst(f2s_arburst),
	.f2s_arcache(f2s_arcache),
	.f2s_arid(f2s_arid),
	.f2s_arlen(f2s_arlen),
	.f2s_arlock(f2s_arlock),
	.f2s_arprot(f2s_arprot),
	.f2s_arqos(f2s_arqos),
	.f2s_arready(f2s_arready),
	.f2s_arsize(f2s_arsize),
	.f2s_arvalid(f2s_arvalid),
	.f2s_awaddr(f2s_awaddr),
	.f2s_awburst(f2s_awburst),
	.f2s_awcache(f2s_awcache),
	.f2s_awid(f2s_awid),
	.f2s_awlen(f2s_awlen),
	.f2s_awlock(f2s_awlock),
	.f2s_awprot(f2s_awprot),
	.f2s_awqos(f2s_awqos),
	.f2s_awready(f2s_awready),
	.f2s_awsize(f2s_awsize),
	.f2s_awvalid(f2s_awvalid),
	.f2s_bid(f2s_bid),
	.f2s_bready(f2s_bready),
	.f2s_bresp(f2s_bresp),
	.f2s_bvalid(f2s_bvalid),
	.f2s_rdata(f2s_rdata),
	.f2s_rid(f2s_rid),
	.f2s_rlast(f2s_rlast),
	.f2s_rready(f2s_rready),
	.f2s_rresp(f2s_rresp),
	.f2s_rvalid(f2s_rvalid),
	.f2s_wdata(f2s_wdata),
	.f2s_wlast(f2s_wlast),
	.f2s_wready(f2s_wready),
	.f2s_wstrb(f2s_wstrb),
	.f2s_wvalid(f2s_wvalid),
	.f2s_aruser(f2s_aruser),
	.f2s_awuser(f2s_awuser),
	.f2s_wuser(f2s_wuser),
	.f2s_buser(f2s_buser),
	.f2s_arregion(f2s_arregion),
	.f2s_ruser(f2s_ruser),
	.f2s_awregion(f2s_awregion),

`ifdef MISTER_OCRAM
	.ocram_awid(ocram_awid),
	.ocram_awaddr(ocram_awaddr),
	.ocram_awlen(ocram_awlen),
	.ocram_awsize(ocram_awsize),
	.ocram_awburst(ocram_awburst),
	.ocram_awlock(ocram_awlock),
	.ocram_awcache(ocram_awcache),
	.ocram_awprot(ocram_awprot),
	.ocram_awuser(ocram_awuser),
	.ocram_awvalid(ocram_awvalid),
	.ocram_awready(ocram_awready),
	.ocram_wid(ocram_wid),
	.ocram_wdata(ocram_wdata),
	.ocram_wstrb(ocram_wstrb),
	.ocram_wlast(ocram_wlast),
	.ocram_wvalid(ocram_wvalid),
	.ocram_wready(ocram_wready),
	.ocram_bresp(ocram_bresp),
	.ocram_bvalid(ocram_bvalid),
	.ocram_bready(ocram_bready),
	.ocram_arid(ocram_arid),
	.ocram_araddr(ocram_araddr),
	.ocram_arlen(ocram_arlen),
	.ocram_arsize(ocram_arsize),
	.ocram_arburst(ocram_arburst),
	.ocram_arlock(ocram_arlock),
	.ocram_arcache(ocram_arcache),
	.ocram_arprot(ocram_arprot),
	.ocram_aruser(ocram_aruser),
	.ocram_arvalid(ocram_arvalid),
	.ocram_arready(ocram_arready),
	.ocram_rdata(ocram_rdata),
	.ocram_rresp(ocram_rresp),
	.ocram_rvalid(ocram_rvalid),
	.ocram_rready(ocram_rready),
`endif
	.f2h_irq(f2h_irq),

	.KEY(KEY),
	.SW(SW),
	.LED(LED),

	.SDRAM_A(SDRAM_A),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nCS2(SDRAM_nCS2),
	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),
`ifdef MISTER_DUAL_SDRAM
	.SDRAM2_A(SDRAM2_A),
	.SDRAM2_DQ(SDRAM2_DQ),
	.SDRAM2_BA(SDRAM2_BA),
	.SDRAM2_nWE(SDRAM2_nWE),
	.SDRAM2_nCAS(SDRAM2_nCAS),
	.SDRAM2_nRAS(SDRAM2_nRAS),
	.SDRAM2_nCS(SDRAM2_nCS),
	.SDRAM2_CLK(SDRAM2_CLK),
`endif

	.HDMI_TX_CLK(HDMI_TX_CLK),
	.HDMI_TX_D(HDMI_TX_D),
	.HDMI_TX_DE(HDMI_TX_DE),
	.HDMI_TX_HS(HDMI_TX_HS),
	.HDMI_TX_VS(HDMI_TX_VS),
	.HDMI_TX_INT(HDMI_TX_INT),
	.HDMI_I2C_SCL(HDMI_I2C_SCL),
	.HDMI_I2C_SDA(HDMI_I2C_SDA),
	.HDMI_MCLK(HDMI_MCLK),
	.HDMI_SCLK(HDMI_SCLK),
	.HDMI_LRCLK(HDMI_LRCLK),
	.HDMI_I2S(HDMI_I2S),
	.CAM_I2C_SCL(CAM_I2C_SCL),
	.CAM_I2C_SDA(CAM_I2C_SDA),
	.ADC_BUS(ADC_BUS)
`ifdef MISTER_DE25_DDRAM2_CPU
	,
	.h2f_ram_nr_ev(h2f_ram_nr_ev)
`endif
`ifdef DE25_LP4B_PINS
	,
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
`endif
`ifdef DE25_LP4B_H2F
	,
	.h2f_ram_en(h2f_ram_en),
	.h2f_ram_address(h2f_ram_address),
	.h2f_ram_burstcount(h2f_ram_burstcount),
	.h2f_ram_waitrequest(h2f_ram_waitrequest),
	.h2f_ram_readdata(h2f_ram_readdata),
	.h2f_ram_readdatavalid(h2f_ram_readdatavalid),
	.h2f_ram_read(h2f_ram_read),
	.h2f_ram_writedata(h2f_ram_writedata),
	.h2f_ram_byteenable(h2f_ram_byteenable),
	.h2f_ram_write(h2f_ram_write)
`endif
);

endmodule
`ifdef DE25_LP4B
`undef DE25_LP4B
`endif
`ifdef DE25_LP4B_PINS
`undef DE25_LP4B_PINS
`endif
`ifdef DE25_LP4B_H2F
`undef DE25_LP4B_H2F
`endif

`default_nettype wire
