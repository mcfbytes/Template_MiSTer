// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_map.vh -- part of the DE25-Nano framework (sys/de25)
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

// The constants of LwMapGeneration 1 for the DE25-Nano shell, in one place. A host built for this map relies on
// every value here; changing one is a new map generation (DE25_LW_MAP_GENERATION), never an edit in place.
// Only DE25_* names are defined. LW addresses are byte offsets into the lightweight HPS-to-FPGA bridge.
`ifndef DE25_MAP_VH
`define DE25_MAP_VH

// LwMapGeneration (this map; not the BuildGeneration of a manifest) and the shell's own version:
// SHELL_GEN = {LwMapGeneration, version}.
`define DE25_LW_MAP_GENERATION  16'd1
`define DE25_SHELL_VERSION      16'd2

// The bridge: 29 address bits (512 MiB) answered; the register bus behind the firewall decodes the low 2 MiB,
// the span of the Linux node that maps it. At or above it a read returns DE25_LW_DEFAULT and a store is dropped.
`define DE25_LW_ADDR_W          29
`define DE25_LW_REG_BITS        21
`define DE25_LW_DEFAULT         32'hDEADBEEF

// The shell page: LW 0x1_0000, 4 KiB, outside the window. DE25_SHELL_PAGE is lw address [20:12].
`define DE25_SHELL_BASE         21'h01_0000
`define DE25_SHELL_PAGE         9'h010

// Word offsets inside the shell page (byte offset [11:0]).
`define DE25_SH_MAGIC           12'h000
`define DE25_SH_GEN             12'h004
`define DE25_SH_CAPS            12'h008
`define DE25_SH_STAT            12'h00C
`define DE25_SH_DDR_CTRL        12'h010
`define DE25_SH_FABRIC_CTRL     12'h014
`define DE25_SH_TICKS           12'h018
// DDR_STAT (from shell version 2; version 1 reads 0 here): 15:0 ddr_axi4's oob count (saturating), 16 its sticky
// rerr, 17 ram1's port open, 18 ram2's port open, the rest 0. Read only; a store is dropped.
`define DE25_SH_DDR_STAT        12'h01C
`define DE25_DS_RERR            16
`define DE25_DS_RAM1_OPEN       17
`define DE25_DS_RAM2_OPEN       18
// DDR_STAT 31:19 (0 in shells before 2026-12-24): the PLLs, on the bridge clock alone (docs/DE25.md, "When a core
// does not start")
`define DE25_DS_DDR_LOCK        19   // pll_ddr locked now
`define DE25_DS_DDR_LOST        20   // its lock fell after it was seen; sticky
`define DE25_DS_DDR_DEAD        21   // three recalibrations did not bring it
`define DE25_DS_DDR_TRIES_LSB   22   // 23:22 recalibrations started
`define DE25_DS_PIX_LOCK        24   // pll_pix locked now
`define DE25_DS_AUD_LOCK        25   // pll_audio locked now
`define DE25_DS_DDR_RAN         26   // the DDR master has been out of reset with RUN
`define DE25_DS_TLOCK_LSB       27   // 31:27 user mode to pll_ddr's first lock, 2^16 cycles; 31: later or never
// CRAM_STAT (with SHELL_CAPS bit CORE_RAM; else 0): the fabric-side memory, the core's DDRAM2. Bit 0 (with CAPS bit
// CORE_RAM_CPU): an access through the HPS-to-FPGA bridge was answered without the memory (zeros read, a write
// dropped) since the bit was last cleared; a store of 1 clears it, and a new event in the same cycle wins. Bit 1: a
// bus error of the memory's master since configuration. Bit 2: the core's DDRAM2 port is open. 31:16:
// configuration to "calibrated", in 2^16 bridge-clock cycles, saturating.
`define DE25_SH_CRAM_STAT       12'h020
`define DE25_CS_NOT_READY       0
`define DE25_CS_RERR            1
`define DE25_CS_CORE_OPEN       2
// CRAM_STAT 14:3 (0 in shells before 2026-12-24): why the memory does not serve, on the bridge clock alone
`define DE25_CS_PORT            3    // the EMIF's AXI4 port is usable now
`define DE25_CS_LOCK            4    // pll_ddr's lock as the memory's side sees it
`define DE25_CS_CAL             5    // a status word said calibrated; sticky
`define DE25_CS_CALFAIL         6    // a status word said failed; sticky
`define DE25_CS_RRESP_LSB       7    // 8:7 the last status read's response
`define DE25_CS_ANSWERED        9    // a status read was answered
`define DE25_CS_WHY_LSB         10   // 12:10 fail's reason: 1 the status word, 2 a status read unanswered,
                                     // 3 the port or the lock lost, 4 time, 5 the master stopped, 6 pll_ddr given up
`define DE25_CS_INITS_LSB       13   // 14:13 core_init_n pulses for a port that stayed closed
// SAVE_STAT (with SHELL_CAPS bit SAVE; else 0): the core's save memory (sys/de25/de25_save_dirty.sv). KNOWN: the core
// reports its writes. CHANGED: written since a store of 1 to the bit; 1 from reset and while KNOWN is 0.
`define DE25_SH_SAVE_STAT       12'h024
`define DE25_SV_CHANGED         0
`define DE25_SV_KNOWN           1
// The pair page, LW 0x1_0100: F's words where F defines one. +0x0C and +0x10 read 0 and ignore stores.
`define DE25_SH_GPO             12'h100
`define DE25_SH_GPI             12'h104
`define DE25_SH_PAIR_STATUS     12'h108
`define DE25_SH_PAIR_STAT       12'h114
`define DE25_SH_PAIR_MAGIC      12'h11C

// SHELL_MAGIC "A5SH"; the pair's magic is the core magic, {DE25_PAIR_MAGIC_HI, core_type}.
`define DE25_SHELL_MAGIC        32'h41355348
`define DE25_PAIR_MAGIC_HI      24'h5CA623

// SHELL_CAPS bits. HDMI_CTL: the scan-out block's words 8 (HDMI_CTL) and 10 (HDMI_ST) are de25_hdmi_out's; a shell
// without the bit reads 0 there and ignores stores. CORE_RAM: the shell has the fabric-side memory (SHELL_STAT's
// CRAM bits and CRAM_STAT are its). CORE_RAM_CPU: the HPS-to-FPGA bridge window is that memory, byte for byte.
// Neither moves the core's DDRAM, which is the HPS's memory in every shell.
`define DE25_CAP_PAIR           0
`define DE25_CAP_DDR            1
`define DE25_CAP_HDMI           2
`define DE25_CAP_AUDIO          3
`define DE25_CAP_HDMI_CTL       4
`define DE25_CAP_CORE_RAM       5
`define DE25_CAP_CORE_RAM_CPU   6
// PCLK: the page DE25_PCLK_PAGE (route A's pll_pix, vsync_adjust=2); SI5332: its Si5332 words (docs/DE25-VIDEO-INTERFACE.md)
`define DE25_CAP_PCLK           7
`define DE25_CAP_SI5332         8
// UART: the page DE25_UART_PAGE is de25_uart's (MISTER_DE25_UART, docs/DE25-UART.md)
`define DE25_CAP_UART           10
// RATES: the page DE25_RATE_PAGE, a core's clock rates (sys/de25/de25_rate_shell.sv, docs/DE25-RATES.md)
`define DE25_CAP_RATES          9
// SAVE: the shell page's SAVE_STAT
`define DE25_CAP_SAVE           11
// STREAM: the audio ring and its header in HPS DDR at CPU 0x9F80_0000 (MISTER_DE25_STREAM, sys/de25/de25_stream.sv)
`define DE25_CAP_STREAM         12

// SHELL_STAT bits: {27'd0, cram_fail, cram_ready, released, ddr_idle, 1'b0}; released is RELEASE once
// stage 2's reset and the core's start-up hold have ended. CRAM_READY: the fabric-side memory serves (calibrated,
// stage 2 out of reset). CRAM_FAIL: it will not, until the next configuration; one of the two is 1 within 2^28
// bridge-clock cycles of user mode.
`define DE25_ST_DDR_IDLE        1
`define DE25_ST_RELEASED        2
`define DE25_ST_CRAM_READY      3
`define DE25_ST_CRAM_FAIL       4

// FABRIC_CTRL bits: RELEASE, set by a store of 1, sticky until the shell's reset (reconfiguration or h2f_reset;
// a store of 0 and lw_hrst alone leave it).  TICKS counts bridge-clock cycles, 0 again at every shell reset.
`define DE25_FC_RELEASE         0

// PAIR_STAT: {ovf_count[31:16], 3'd0, level[12:8], 7'd0, ovf[0]}; ovf is write-1-to-clear, ovf_count only counts.
`define DE25_PS_OVF             0

// The GPO queue: words queued and not yet presented on clk_sys (at most 31: PAIR_STAT's level field), and the
// clk_sys cycles each word is presented before the next replaces it.
`define DE25_GPO_DEPTH          16
`define DE25_GPO_MIN_HOLD       2

// DDR_CTRL bits.
`define DE25_DDR_RUN            0

// The window the directory sits in: CONF_STR token AXI:40000:80000:LW.
`define DE25_WIN_BASE           21'h04_0000
`define DE25_WIN_SIZE           21'h08_0000

// the scan-out block's page, LW 0x1_2000 (DESIGN.md 2.6; sys/de25/de25_fb_regs.sv), decoded by sys_top_de25
`define DE25_FB_BASE            21'h01_2000
`define DE25_FB_PAGE            9'h012
// route A's pixel clock page, LW 0x1_3000 (sys/de25/de25_pclk.sv), with the video macro
`define DE25_PCLK_BASE          21'h01_3000
`define DE25_PCLK_PAGE          9'h013
// HDMI_TX_CLK's delay after clk_hdmi, ps, in every mode: make-ip.sh's PIX_TX_PS (lint-a5.sh (T) checks they agree)
`ifndef DE25_PIX_TX_PS
`define DE25_PIX_TX_PS          5681
`endif
// bench (MISTER_DE25_LP4B_PROBE): de25_lp4b_probe's page
`define DE25_LP4B_PAGE          9'h014
// the core's serial port (MISTER_DE25_UART), LW 0x1_8000: reads below offset 0x800 change its state
`define DE25_UART_BASE          21'h01_8000
`define DE25_UART_PAGE          9'h018
// a core's clock rates (MISTER_DE25_RATES), LW 0x1_5000: de25_rate_shell's page
`define DE25_RATE_PAGE          9'h015

// The scan-out block's two ADV7513 words (with SHELL_CAPS bit DE25_CAP_HDMI_CTL; byte offsets in its page).
// HDMI_CTL, R/W, reset 0x00000060: 7:0 the value written to the ADV7513's register 0xBA (input clock delay) by every
// walk that starts after it is stored (0x60, the table's, from reset); bit 16 REWALK, write 1 to request one more walk
// of the whole table (reads 0; requests before a walk starts merge into it; one during a walk runs after it); bit 17
// NO_INT, HDMI_TX_INT starts no walk; bit 18 NO_POLL, a readback only after a walk (both RW, reset 0; a store with
// byte 2 enabled writes 16 to 18 together). Other bits read 0.
`define DE25_FB_HDMI_CTL        12'h020
`define DE25_HC_BA_LSB          0
`define DE25_HC_REWALK          16
`define DE25_HC_NO_INT          17
`define DE25_HC_NO_POLL         18
// HDMI_ST, R: 7:0 ADV7513 0x42, 15:8 0x3E, 23:16 0x9E (the last readback), 24 VALID, 25 READ_NACK, 26 WALK_NACK,
// 27 BUSY, 31:28 WALKS (completed, modulo 16). A readback follows every walk and repeats about once a second
// (not with NO_POLL).
`define DE25_FB_HDMI_ST         12'h028
`define DE25_HS_R42_LSB         0
`define DE25_HS_R3E_LSB         8
`define DE25_HS_R9E_LSB         16
`define DE25_HS_VALID           24
`define DE25_HS_READ_NACK       25
`define DE25_HS_WALK_NACK       26
`define DE25_HS_BUSY            27
`define DE25_HS_WALKS_LSB       28

`endif
