// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  hps_subsys_bfm.sv -- a bench stand-in for Altera's hps_subsys (tb/de25/top.sh)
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

// BENCH ONLY. Module hps_subsys with the port list of the generated subsystem (gen/vds/hps_subsys/hps_subsys_bb.v of
// the baseline at 8d88fc5, an interface fact), so de25_top elaborates unchanged. The LW bridge is an AXI4 master
// driven by the tasks below (single-beat INCR, size 4 bytes, the host's accesses), the H2F bridge likewise (16
// bytes), the warm-reset request by a task; every other master port is idle, every slave port ready and silent,
// every pin output 0. h2f_reset_reset is `hrst`, which the bench drives.
// Each LW task fails the bench if its response takes more than MAX_CYC bridge cycles: no access may wait on the
// core's clock, so every response comes in a few fixed cycles (lat_max records the worst seen).

`ifndef DE25_TB_BURST
`define DE25_TB_BURST 256   // ascal's N_BURST in this build
`endif
module hps_subsys
(
	output wire [0:0]     emif_hps_emif_mem_0_mem_cs,
	output wire [5:0]     emif_hps_emif_mem_0_mem_ca,
	output wire [0:0]     emif_hps_emif_mem_0_mem_cke,
	inout  wire [31:0]    emif_hps_emif_mem_0_mem_dq,
	inout  wire [3:0]     emif_hps_emif_mem_0_mem_dqs_t,
	inout  wire [3:0]     emif_hps_emif_mem_0_mem_dqs_c,
	inout  wire [3:0]     emif_hps_emif_mem_0_mem_dmi,
	output wire [0:0]     emif_hps_emif_mem_ck_0_mem_ck_t,
	output wire [0:0]     emif_hps_emif_mem_ck_0_mem_ck_c,
	output wire           emif_hps_emif_mem_reset_n_mem_reset_n,
	input  wire           emif_hps_emif_oct_0_oct_rzqin,
	input  wire           emif_hps_emif_ref_clk_0_clk,
	input  wire [31:0]    f2h_irq0_in_irq,
	input  wire [31:0]    f2h_irq1_in_irq,
	input  wire [39:0]    f2sdram_araddr,
	input  wire [1:0]     f2sdram_arburst,
	input  wire [3:0]     f2sdram_arcache,
	input  wire [4:0]     f2sdram_arid,
	input  wire [7:0]     f2sdram_arlen,
	input  wire           f2sdram_arlock,
	input  wire [2:0]     f2sdram_arprot,
	input  wire [3:0]     f2sdram_arqos,
	output wire           f2sdram_arready,
	input  wire [2:0]     f2sdram_arsize,
	input  wire           f2sdram_arvalid,
	input  wire [39:0]    f2sdram_awaddr,
	input  wire [1:0]     f2sdram_awburst,
	input  wire [3:0]     f2sdram_awcache,
	input  wire [4:0]     f2sdram_awid,
	input  wire [7:0]     f2sdram_awlen,
	input  wire           f2sdram_awlock,
	input  wire [2:0]     f2sdram_awprot,
	input  wire [3:0]     f2sdram_awqos,
	output wire           f2sdram_awready,
	input  wire [2:0]     f2sdram_awsize,
	input  wire           f2sdram_awvalid,
	output wire [4:0]     f2sdram_bid,
	input  wire           f2sdram_bready,
	output wire [1:0]     f2sdram_bresp,
	output wire           f2sdram_bvalid,
	output wire [255:0]   f2sdram_rdata,
	output wire [4:0]     f2sdram_rid,
	output wire           f2sdram_rlast,
	input  wire           f2sdram_rready,
	output wire [1:0]     f2sdram_rresp,
	output wire           f2sdram_rvalid,
	input  wire [255:0]   f2sdram_wdata,
	input  wire           f2sdram_wlast,
	output wire           f2sdram_wready,
	input  wire [31:0]    f2sdram_wstrb,
	input  wire           f2sdram_wvalid,
	input  wire [7:0]     f2sdram_aruser,
	input  wire [7:0]     f2sdram_awuser,
	input  wire [7:0]     f2sdram_wuser,
	output wire [7:0]     f2sdram_buser,
	input  wire [3:0]     f2sdram_arregion,
	output wire [7:0]     f2sdram_ruser,
	input  wire [3:0]     f2sdram_awregion,
	input  wire           f2sdram_clk_clk,
	input  wire           f2sdram_rst_reset,
	input  wire [4:0]     fpga2hps_awid,
	input  wire [37:0]    fpga2hps_awaddr,
	input  wire [1:0]     fpga2hps_awdomain,
	input  wire [3:0]     fpga2hps_awsnoop,
	input  wire [7:0]     fpga2hps_awlen,
	input  wire [2:0]     fpga2hps_awsize,
	input  wire [2:0]     fpga2hps_arsize,
	input  wire [1:0]     fpga2hps_awburst,
	input  wire           fpga2hps_awlock,
	input  wire [3:0]     fpga2hps_awcache,
	input  wire [2:0]     fpga2hps_awprot,
	input  wire [3:0]     fpga2hps_awqos,
	input  wire           fpga2hps_awvalid,
	output wire           fpga2hps_awready,
	input  wire [255:0]   fpga2hps_wdata,
	input  wire [31:0]    fpga2hps_wstrb,
	input  wire           fpga2hps_wlast,
	input  wire           fpga2hps_wvalid,
	output wire           fpga2hps_wready,
	input  wire [10:0]    fpga2hps_awstashnid,
	input  wire           fpga2hps_awstashniden,
	input  wire [4:0]     fpga2hps_awstashlpid,
	input  wire           fpga2hps_awstashlpiden,
	input  wire [5:0]     fpga2hps_awatop,
	output wire [4:0]     fpga2hps_bid,
	output wire [1:0]     fpga2hps_bresp,
	output wire           fpga2hps_bvalid,
	input  wire           fpga2hps_bready,
	input  wire [4:0]     fpga2hps_arid,
	input  wire [37:0]    fpga2hps_araddr,
	input  wire [1:0]     fpga2hps_ardomain,
	input  wire [3:0]     fpga2hps_arsnoop,
	input  wire [7:0]     fpga2hps_arlen,
	input  wire [1:0]     fpga2hps_arburst,
	input  wire           fpga2hps_arlock,
	input  wire [3:0]     fpga2hps_arcache,
	input  wire [2:0]     fpga2hps_arprot,
	input  wire [3:0]     fpga2hps_arqos,
	input  wire           fpga2hps_arvalid,
	output wire           fpga2hps_arready,
	output wire [4:0]     fpga2hps_rid,
	output wire [255:0]   fpga2hps_rdata,
	output wire [1:0]     fpga2hps_rresp,
	output wire           fpga2hps_rlast,
	output wire           fpga2hps_rvalid,
	input  wire           fpga2hps_rready,
	input  wire [7:0]     fpga2hps_aruser,
	input  wire [7:0]     fpga2hps_awuser,
	input  wire [3:0]     fpga2hps_arregion,
	input  wire [3:0]     fpga2hps_awregion,
	input  wire [7:0]     fpga2hps_wuser,
	output wire [7:0]     fpga2hps_buser,
	output wire [7:0]     fpga2hps_ruser,
	input  wire           fpga2hps_clk_clk,
	input  wire           fpga2hps_rst_reset,
	output wire           h2f_reset_reset,
	output wire           h2f_warm_reset_handshake_reset_req,
	input  wire           h2f_warm_reset_handshake_reset_ack,
	output wire [3:0]     hps2fpga_awid,
	output wire [37:0]    hps2fpga_awaddr,
	output wire [7:0]     hps2fpga_awlen,
	output wire [2:0]     hps2fpga_awsize,
	output wire [1:0]     hps2fpga_awburst,
	output wire           hps2fpga_awlock,
	output wire [3:0]     hps2fpga_awcache,
	output wire [2:0]     hps2fpga_awprot,
	output wire           hps2fpga_awvalid,
	input  wire           hps2fpga_awready,
	output wire [127:0]   hps2fpga_wdata,
	output wire [15:0]    hps2fpga_wstrb,
	output wire           hps2fpga_wlast,
	output wire           hps2fpga_wvalid,
	input  wire           hps2fpga_wready,
	input  wire [3:0]     hps2fpga_bid,
	input  wire [1:0]     hps2fpga_bresp,
	input  wire           hps2fpga_bvalid,
	output wire           hps2fpga_bready,
	output wire [3:0]     hps2fpga_arid,
	output wire [37:0]    hps2fpga_araddr,
	output wire [7:0]     hps2fpga_arlen,
	output wire [2:0]     hps2fpga_arsize,
	output wire [1:0]     hps2fpga_arburst,
	output wire           hps2fpga_arlock,
	output wire [3:0]     hps2fpga_arcache,
	output wire [2:0]     hps2fpga_arprot,
	output wire           hps2fpga_arvalid,
	input  wire           hps2fpga_arready,
	input  wire [3:0]     hps2fpga_rid,
	input  wire [127:0]   hps2fpga_rdata,
	input  wire [1:0]     hps2fpga_rresp,
	input  wire           hps2fpga_rlast,
	input  wire           hps2fpga_rvalid,
	output wire           hps2fpga_rready,
	input  wire           hps2fpga_clk_clk,
	input  wire           hps2fpga_rst_reset,
	input  wire           hps_io_hps_osc_clk,
	inout  wire           hps_io_sdmmc_data0,
	inout  wire           hps_io_sdmmc_data1,
	output wire           hps_io_sdmmc_cclk,
	inout  wire           hps_io_sdmmc_data2,
	inout  wire           hps_io_sdmmc_data3,
	inout  wire           hps_io_sdmmc_cmd,
	input  wire           hps_io_usb0_clk,
	output wire           hps_io_usb0_stp,
	input  wire           hps_io_usb0_dir,
	inout  wire           hps_io_usb0_data0,
	inout  wire           hps_io_usb0_data1,
	input  wire           hps_io_usb0_nxt,
	inout  wire           hps_io_usb0_data2,
	inout  wire           hps_io_usb0_data3,
	inout  wire           hps_io_usb0_data4,
	inout  wire           hps_io_usb0_data5,
	inout  wire           hps_io_usb0_data6,
	inout  wire           hps_io_usb0_data7,
	output wire           hps_io_emac0_tx_clk,
	output wire           hps_io_emac0_tx_ctl,
	input  wire           hps_io_emac0_rx_clk,
	input  wire           hps_io_emac0_rx_ctl,
	output wire           hps_io_emac0_txd0,
	output wire           hps_io_emac0_txd1,
	input  wire           hps_io_emac0_rxd0,
	input  wire           hps_io_emac0_rxd1,
	output wire           hps_io_emac0_txd2,
	output wire           hps_io_emac0_txd3,
	input  wire           hps_io_emac0_rxd2,
	input  wire           hps_io_emac0_rxd3,
	inout  wire           hps_io_mdio0_mdio,
	output wire           hps_io_mdio0_mdc,
	output wire           hps_io_uart1_tx,
	input  wire           hps_io_uart1_rx,
	inout  wire           hps_io_i2c1_sda,
	inout  wire           hps_io_i2c1_scl,
	inout  wire           hps_io_gpio28,
	inout  wire           hps_io_gpio34,
	inout  wire           hps_io_gpio40,
	inout  wire           hps_io_gpio41,
	output reg  [3:0]     lwhps2fpga_awid,
	output reg  [28:0]    lwhps2fpga_awaddr,
	output reg  [7:0]     lwhps2fpga_awlen,
	output reg  [2:0]     lwhps2fpga_awsize,
	output reg  [1:0]     lwhps2fpga_awburst,
	output reg            lwhps2fpga_awlock,
	output reg  [3:0]     lwhps2fpga_awcache,
	output reg  [2:0]     lwhps2fpga_awprot,
	output reg            lwhps2fpga_awvalid,
	input  wire           lwhps2fpga_awready,
	output reg  [31:0]    lwhps2fpga_wdata,
	output reg  [3:0]     lwhps2fpga_wstrb,
	output reg            lwhps2fpga_wlast,
	output reg            lwhps2fpga_wvalid,
	input  wire           lwhps2fpga_wready,
	input  wire [3:0]     lwhps2fpga_bid,
	input  wire [1:0]     lwhps2fpga_bresp,
	input  wire           lwhps2fpga_bvalid,
	output reg            lwhps2fpga_bready,
	output reg  [3:0]     lwhps2fpga_arid,
	output reg  [28:0]    lwhps2fpga_araddr,
	output reg  [7:0]     lwhps2fpga_arlen,
	output reg  [2:0]     lwhps2fpga_arsize,
	output reg  [1:0]     lwhps2fpga_arburst,
	output reg            lwhps2fpga_arlock,
	output reg  [3:0]     lwhps2fpga_arcache,
	output reg  [2:0]     lwhps2fpga_arprot,
	output reg            lwhps2fpga_arvalid,
	input  wire           lwhps2fpga_arready,
	input  wire [3:0]     lwhps2fpga_rid,
	input  wire [31:0]    lwhps2fpga_rdata,
	input  wire [1:0]     lwhps2fpga_rresp,
	input  wire           lwhps2fpga_rlast,
	input  wire           lwhps2fpga_rvalid,
	output reg            lwhps2fpga_rready,
	input  wire           lwhps2fpga_clk_clk,
	input  wire           lwhps2fpga_rst_reset
);

localparam integer MAX_CYC = 64;

// h2f_reset: X at time 0, then high from 1 ps (an edge, so every asynchronously-set flop it reaches sees its
// assertion as the device's level-sensitive preset would), until the bench lowers it (the HPS leaves reset).
reg     hrst = 1'bx;
initial #0.001 hrst = 1'b1;
assign  h2f_reset_reset = hrst;
// the warm-reset handshake: the bench raises wrst_req (warm_handshake below) and the top must acknowledge
reg     wrst_req = 1'b0;
assign  h2f_warm_reset_handshake_reset_req = wrst_req;
// the H2F master (h2f_write, h2f_read below)
reg [3:0] h_awid = 0;
reg [37:0] h_awaddr = 0;
reg [7:0] h_awlen = 0;
reg [2:0] h_awsize = 0;
reg [1:0] h_awburst = 0;
reg [0:0] h_awlock = 0;
reg [3:0] h_awcache = 0;
reg [2:0] h_awprot = 0;
reg [0:0] h_awvalid = 0;
reg [127:0] h_wdata = 0;
reg [15:0] h_wstrb = 0;
reg [0:0] h_wlast = 0;
reg [0:0] h_wvalid = 0;
reg [0:0] h_bready = 0;
reg [3:0] h_arid = 0;
reg [37:0] h_araddr = 0;
reg [7:0] h_arlen = 0;
reg [2:0] h_arsize = 0;
reg [1:0] h_arburst = 0;
reg [0:0] h_arlock = 0;
reg [3:0] h_arcache = 0;
reg [2:0] h_arprot = 0;
reg [0:0] h_arvalid = 0;
reg [0:0] h_rready = 0;

assign emif_hps_emif_mem_0_mem_cs = '0;
assign emif_hps_emif_mem_0_mem_ca = '0;
assign emif_hps_emif_mem_0_mem_cke = '0;
assign emif_hps_emif_mem_ck_0_mem_ck_t = '0;
assign emif_hps_emif_mem_ck_0_mem_ck_c = '0;
assign emif_hps_emif_mem_reset_n_mem_reset_n = '0;
assign f2sdram_buser = '0;
assign f2sdram_ruser = '0;
`ifdef MISTER_DE25_VIDEO
// The F2SDRAM slave (the video arms): ready on AW, W and AR; each AR's beats from F2S_LAT cycles after it, back to
// back, in order; each B F2S_LAT cycles after its WLAST. Read data is a picture by address: a 32-bit word in
// [fb_lo, fb_lo + fb_stride * fb_h) is XRGB 0x00336699 on even framebuffer lines and 0x00112233 on odd ones, and
// every other word 0. Writes are counted and dropped. The counters and address bounds are the bench's evidence:
// every AR and AW is classified as scratch (ascal's region, CPU [0x9E00_0000, 0x9F80_0000)), framebuffer
// ([fb_lo, fb_lo + fb_stride * (fb_h + 1) + FB_PAST): ascal reads up to one line and one burst past a frame; the same
// span at fb_alt too while the bench moves BASE, as the frame in flight still reads the old one), or other.
localparam integer F2S_LAT = 8;
reg [39:0] fb_lo = 40'h00_A000_1000;
reg [39:0] fb_alt = 40'd0;   // 0: none
reg        slverr_arm = 1'b0;   // set by the bench: the next AR's beats are answered SLVERR, then it clears
reg        arq_e [$];
reg        r_e = 1'b0;
integer    n_slverr = 0;
integer    fb_stride = 256, fb_h = 8;
integer    n_ar = 0, n_aw = 0, n_ar_fb = 0, n_ar_scr = 0, n_ar_bad = 0, n_aw_scr = 0, n_aw_bad = 0;
`ifdef MISTER_DE25_STREAM
// the stream block's region, CPU [0x9F80_0000, 0x9F84_0000): its header line and its ring of 4096 lines, as memory.
// n_str_bad: a write there that is neither, or not one whole line
reg [255:0] str_hdr = '0;
reg [255:0] str_ring [0:4095];
integer     n_str = 0, n_str_hdr = 0, n_str_bad = 0;
`endif
reg [39:0] ar_fb_min = {40{1'b1}};
realtime   t_ar_fb = 0;
longint unsigned f2s_now = 0;
longint unsigned arq_t [$];
reg [39:0] arq_a [$];
integer    arq_n [$];
longint unsigned bq_t [$];
integer    rbeat = 0;
reg        r_v = 1'b0, r_l = 1'b0, b_v = 1'b0;
reg [255:0] r_d = '0;
function automatic [255:0] f2s_beat(input [39:0] a);
	integer k;
	reg [39:0] p;
	begin
		for (k = 0; k < 8; k = k + 1) begin
			p = {a[39:5], 5'd0} + k * 4;
			if (p >= fb_lo && p < fb_lo + fb_stride * fb_h)
				f2s_beat[k*32 +: 32] = ((((p - fb_lo) / fb_stride) % 2) == 0) ? 32'h0033_6699 : 32'h0011_2233;
			else f2s_beat[k*32 +: 32] = 32'd0;
		end
	end
endfunction
// ascal's scratch as memory, the first 64 KiB of each of its three 8 MiB buffers (a bench frame's lines): the
// written beats read back; unwritten, or past that, reads 0
reg [255:0] scr_mem [0:6143];
integer     scr_k;
initial for (scr_k = 0; scr_k < 6144; scr_k = scr_k + 1) scr_mem[scr_k] = 256'd0;
// With 2048-byte bursts a line of the bench's small mode is shorter than its fetch: ascal falls behind and reads on past
// the frame (sys/de25/de25_fb_scan.sv, "The bound holds while ascal keeps up"). A page more is let through there.
localparam FB_PAST = `DE25_TB_BURST + (`DE25_TB_BURST > 256 ? 4096 : 0);
function automatic integer scr_ix(input [39:0] a);   // -1: outside the modelled part
	reg [39:0] o;
	begin
		o = a - 40'h00_9E00_0000;
		scr_ix = (a >= 40'h00_9E00_0000 && a < 40'h00_9F80_0000 && o[22:16] == 0) ? o[24:23] * 2048 + o[15:5] : -1;
	end
endfunction
reg  [39:0] awq_a [$];
integer     awq_n [$];
reg [255:0] wq_d [$];
reg  [31:0] wq_s [$];
integer     wbeat = 0;
function automatic [255:0] f2s_rd(input [39:0] a);
	if (a >= 40'h00_9E00_0000 && a < 40'h00_9F80_0000) f2s_rd = scr_ix(a) >= 0 ? scr_mem[scr_ix(a)] : 256'd0;
	else f2s_rd = f2s_beat(a);
endfunction
function automatic integer f2s_class(input [39:0] a);   // 0 scratch, 1 framebuffer, 2 other
	if (a >= 40'h00_9E00_0000 && a < 40'h00_9F80_0000) f2s_class = 0;
	else if (a >= fb_lo && a < fb_lo + fb_stride * (fb_h + 1) + FB_PAST) f2s_class = 1;
	else if (fb_alt != 0 && a >= fb_alt && a < fb_alt + fb_stride * (fb_h + 1) + FB_PAST) f2s_class = 1;
	else f2s_class = 2;
endfunction
always @(posedge f2sdram_clk_clk) begin
	f2s_now = f2s_now + 1;
	if (f2sdram_rst_reset) begin
		arq_t.delete(); arq_a.delete(); arq_n.delete(); arq_e.delete(); bq_t.delete(); rbeat = 0;
		awq_a.delete(); awq_n.delete(); wq_d.delete(); wq_s.delete(); wbeat = 0;
		r_v <= 0; r_l <= 0; b_v <= 0; r_e <= 0;
	end
	else begin
		if (f2sdram_arvalid) begin
			n_ar = n_ar + 1;
			case (f2s_class(f2sdram_araddr))
				0: n_ar_scr = n_ar_scr + 1;
				1: begin
					n_ar_fb = n_ar_fb + 1; t_ar_fb = $realtime;
					if (f2sdram_araddr < ar_fb_min) ar_fb_min = f2sdram_araddr;
				end
				default: begin
					n_ar_bad = n_ar_bad + 1;
					if (n_ar_bad <= 4) $display("  -- f2s: AR outside the scratch and the framebuffer: 0x%010h", f2sdram_araddr);
				end
			endcase
			arq_t.push_back(f2s_now + F2S_LAT); arq_a.push_back(f2sdram_araddr); arq_n.push_back(f2sdram_arlen + 1);
			arq_e.push_back(slverr_arm);
			if (slverr_arm) begin slverr_arm = 1'b0; n_slverr = n_slverr + 1; end
		end
		if (f2sdram_awvalid) begin
			n_aw = n_aw + 1;
			if (f2s_class(f2sdram_awaddr) == 0) n_aw_scr = n_aw_scr + 1;
`ifdef MISTER_DE25_STREAM
			else if (f2sdram_awaddr >= 40'h00_9F80_0000 && f2sdram_awaddr < 40'h00_9F84_0000) begin
				n_str = n_str + 1;
				if (f2sdram_awlen != 0) n_str_bad = n_str_bad + 1;
			end
`endif
			else begin
				n_aw_bad = n_aw_bad + 1;
				if (n_aw_bad <= 4) $display("  -- f2s: AW outside the scratch region: 0x%010h", f2sdram_awaddr);
			end
		end
		if (f2sdram_awvalid) begin awq_a.push_back(f2sdram_awaddr); awq_n.push_back(f2sdram_awlen + 1); end
		if (f2sdram_wvalid) begin wq_d.push_back(f2sdram_wdata); wq_s.push_back(f2sdram_wstrb); end
		while (awq_a.size() > 0 && wq_d.size() > 0) begin : wmem
			reg [39:0] wa;
			reg [255:0] old, wd;
			reg  [31:0] ws;
			integer b, ix;
			wa = awq_a[0] + wbeat * 32; ix = scr_ix(wa);
			if (ix >= 0) begin
				old = scr_mem[ix]; wd = wq_d[0]; ws = wq_s[0];
				for (b = 0; b < 32; b = b + 1) if (ws[b]) old[b*8 +: 8] = wd[b*8 +: 8];
				scr_mem[ix] = old;
			end
`ifdef MISTER_DE25_STREAM
			else if (wa >= 40'h00_9F80_0000 && wa < 40'h00_9F84_0000) begin
				if (wq_s[0] != 32'hFFFF_FFFF) n_str_bad = n_str_bad + 1;
				if (wa == 40'h00_9F80_0000) begin str_hdr = wq_d[0]; n_str_hdr = n_str_hdr + 1; end
				else if (wa >= 40'h00_9F82_0000 && wa[4:0] == 0) str_ring[wa[16:5]] = wq_d[0];
				else n_str_bad = n_str_bad + 1;
			end
`endif
			void'(wq_d.pop_front()); void'(wq_s.pop_front());
			wbeat = wbeat + 1;
			if (wbeat == awq_n[0]) begin wbeat = 0; void'(awq_a.pop_front()); void'(awq_n.pop_front()); end
		end
		if (f2sdram_wvalid && f2sdram_wlast) bq_t.push_back(f2s_now + F2S_LAT);
		if (!(r_v && !f2sdram_rready)) begin
			if (arq_t.size() > 0 && arq_t[0] <= f2s_now) begin
				r_v <= 1; r_d <= f2s_rd(arq_a[0] + rbeat * 32); r_l <= (rbeat + 1 == arq_n[0]); r_e <= arq_e[0];
				rbeat = rbeat + 1;
				if (rbeat == arq_n[0]) begin
					rbeat = 0; void'(arq_t.pop_front()); void'(arq_a.pop_front()); void'(arq_n.pop_front());
					void'(arq_e.pop_front());
				end
			end
			else r_v <= 0;
		end
		if (!(b_v && !f2sdram_bready)) begin
			if (bq_t.size() > 0 && bq_t[0] <= f2s_now) begin b_v <= 1; void'(bq_t.pop_front()); end
			else b_v <= 0;
		end
	end
end
assign f2sdram_arready = 1'b1;
assign f2sdram_awready = 1'b1;
assign f2sdram_wready  = 1'b1;
assign f2sdram_bid     = '0;
assign f2sdram_bresp   = '0;
assign f2sdram_bvalid  = b_v;
assign f2sdram_rdata   = r_d;
assign f2sdram_rid     = '0;
assign f2sdram_rlast   = r_l;
assign f2sdram_rresp   = r_e ? 2'b10 : 2'b00;   // SLVERR on the burst slverr_arm marked
assign f2sdram_rvalid  = r_v;
`else
assign f2sdram_arready = '1;
assign f2sdram_awready = '1;
assign f2sdram_bid = '0;
assign f2sdram_bresp = '0;
assign f2sdram_bvalid = '0;
assign f2sdram_rdata = '0;
assign f2sdram_rid = '0;
assign f2sdram_rlast = '0;
assign f2sdram_rresp = '0;
assign f2sdram_rvalid = '0;
assign f2sdram_wready = '1;
`endif
`ifdef MISTER_OCRAM
// The fpga2hps port as the Agilex 5 OCRAM's first 64 KiB (MISTER_OCRAM): 256-bit lines, AW and W taken when both are
// valid, B and R one to four port cycles later. Every transaction is counted; ocram_bad counts one at or above 0x10000,
// unaligned, not a single 32-bit INCR beat, not non-secure (AxPROT 3'b010), with AxCACHE other than 0, AxDOMAIN
// other than System or a WSTRB other than the address's four bytes. The host reads and writes words with ocram_peek
// and ocram_poke, as its Device mapping does. The bench's ocram_stall holds every ready and response low (a port that
// takes nothing); in reset the port takes nothing either.
reg [255:0] ocm [0:2047];
reg         ocram_stall = 1'b0;
integer     ocram_wr = 0, ocram_rd = 0, ocram_bad = 0;
reg         o_bv = 1'b0, o_rv = 1'b0, o_aw = 1'b0, o_ar = 1'b0;
reg  [37:0] o_ra = 38'd0;
reg [255:0] o_rd = 256'd0;
integer     o_bw = 0, o_rw = 0, oi;
// the response waits' random source: +bfm_seed=N (tb/de25/top.sh passes DE25_TB_SEED, default 1) seeds it, so each
// seed is one reproducible run and another seed another interleaving
integer     bfm_sd = 1;
initial if (!$value$plusargs("bfm_seed=%d", bfm_sd)) bfm_sd = 1;
initial for (oi = 0; oi < 2048; oi = oi + 1) ocm[oi] = 256'd0;
task automatic ocram_peek(input [15:0] off, output [31:0] v);
	v = ocm[off[15:5]][{off[4:2], 5'd0} +: 32];
endtask
task automatic ocram_poke(input [15:0] off, input [31:0] v);
	ocm[off[15:5]][{off[4:2], 5'd0} +: 32] = v;
endtask
function automatic bit o_attr_bad(input [37:0] a, input [7:0] len, input [2:0] size, input [1:0] burst,
                                  input [2:0] prot, input [3:0] cache, input [1:0] domain);
	o_attr_bad = a >= 38'h10000 || a[1:0] != 2'b00 || len != 8'd0 || size != 3'b010 || burst != 2'b01 ||
	             prot != 3'b010 || cache != 4'b0000 || domain != 2'b11;
endfunction
always @(posedge fpga2hps_clk_clk) begin
	if (fpga2hps_rst_reset) begin
		o_bv <= 1'b0; o_rv <= 1'b0; o_aw <= 1'b0; o_ar <= 1'b0;
	end
	else if (!ocram_stall) begin
		// a write: AW and W together (the adapter's master raises both at once), held until both readies
		if (fpga2hps_awvalid && fpga2hps_wvalid && !o_aw) begin
			o_aw <= 1'b1;
			ocram_wr = ocram_wr + 1;
			if (o_attr_bad(fpga2hps_awaddr, fpga2hps_awlen, fpga2hps_awsize, fpga2hps_awburst, fpga2hps_awprot,
			               fpga2hps_awcache, fpga2hps_awdomain) ||
			    fpga2hps_wstrb != (32'hF << {fpga2hps_awaddr[4:2], 2'b00}) || !fpga2hps_wlast) begin
				ocram_bad = ocram_bad + 1;
				$display("FAIL bfm fpga2hps: a bad write at 0x%010h (strobes %08h) at %0t", fpga2hps_awaddr, fpga2hps_wstrb, $time);
			end
			else ocm[fpga2hps_awaddr[15:5]][{fpga2hps_awaddr[4:2], 5'd0} +: 32] = fpga2hps_wdata[{fpga2hps_awaddr[4:2], 5'd0} +: 32];
			o_bw <= 1 + ($unsigned($random(bfm_sd)) % 4);
		end
		else if (o_aw && !o_bv) begin
			if (o_bw <= 1) o_bv <= 1'b1; else o_bw <= o_bw - 1;
		end
		if (o_bv && fpga2hps_bready) begin o_bv <= 1'b0; o_aw <= 1'b0; end
		// a read
		if (fpga2hps_arvalid && !o_ar) begin
			o_ar <= 1'b1;
			ocram_rd = ocram_rd + 1;
			if (o_attr_bad(fpga2hps_araddr, fpga2hps_arlen, fpga2hps_arsize, fpga2hps_arburst, fpga2hps_arprot,
			               fpga2hps_arcache, fpga2hps_ardomain)) begin
				ocram_bad = ocram_bad + 1;
				$display("FAIL bfm fpga2hps: a bad read at 0x%010h at %0t", fpga2hps_araddr, $time);
			end
			o_ra <= fpga2hps_araddr;
			o_rw <= 1 + ($unsigned($random(bfm_sd)) % 4);
		end
		else if (o_ar && !o_rv) begin
			if (o_rw <= 1) begin o_rv <= 1'b1; o_rd <= ocm[o_ra[15:5]]; end else o_rw <= o_rw - 1;
		end
		if (o_rv && fpga2hps_rready) begin o_rv <= 1'b0; o_ar <= 1'b0; end
	end
end
wire   o_take = !fpga2hps_rst_reset && !ocram_stall;
assign fpga2hps_awready = o_take && fpga2hps_awvalid && fpga2hps_wvalid && !o_aw;
assign fpga2hps_wready = o_take && fpga2hps_awvalid && fpga2hps_wvalid && !o_aw;
assign fpga2hps_bid = '0;
assign fpga2hps_bresp = '0;
assign fpga2hps_bvalid = o_bv && o_take;
assign fpga2hps_arready = o_take && fpga2hps_arvalid && !o_ar;
assign fpga2hps_rid = '0;
assign fpga2hps_rdata = o_rd;
assign fpga2hps_rresp = '0;
assign fpga2hps_rlast = 1'b1;
assign fpga2hps_rvalid = o_rv && o_take;
assign fpga2hps_buser = '0;
assign fpga2hps_ruser = '0;
`else
assign fpga2hps_awready = '1;
assign fpga2hps_wready = '1;
assign fpga2hps_bid = '0;
assign fpga2hps_bresp = '0;
assign fpga2hps_bvalid = '0;
assign fpga2hps_arready = '1;
assign fpga2hps_rid = '0;
assign fpga2hps_rdata = '0;
assign fpga2hps_rresp = '0;
assign fpga2hps_rlast = '0;
assign fpga2hps_rvalid = '0;
assign fpga2hps_buser = '0;
assign fpga2hps_ruser = '0;
`endif
assign hps2fpga_awid = h_awid;
assign hps2fpga_awaddr = h_awaddr;
assign hps2fpga_awlen = h_awlen;
assign hps2fpga_awsize = h_awsize;
assign hps2fpga_awburst = h_awburst;
assign hps2fpga_awlock = h_awlock;
assign hps2fpga_awcache = h_awcache;
assign hps2fpga_awprot = h_awprot;
assign hps2fpga_awvalid = h_awvalid;
assign hps2fpga_wdata = h_wdata;
assign hps2fpga_wstrb = h_wstrb;
assign hps2fpga_wlast = h_wlast;
assign hps2fpga_wvalid = h_wvalid;
assign hps2fpga_bready = h_bready;
assign hps2fpga_arid = h_arid;
assign hps2fpga_araddr = h_araddr;
assign hps2fpga_arlen = h_arlen;
assign hps2fpga_arsize = h_arsize;
assign hps2fpga_arburst = h_arburst;
assign hps2fpga_arlock = h_arlock;
assign hps2fpga_arcache = h_arcache;
assign hps2fpga_arprot = h_arprot;
assign hps2fpga_arvalid = h_arvalid;
assign hps2fpga_rready = h_rready;
assign hps_io_sdmmc_cclk = '0;
assign hps_io_usb0_stp = '0;
assign hps_io_emac0_tx_clk = '0;
assign hps_io_emac0_tx_ctl = '0;
assign hps_io_emac0_txd0 = '0;
assign hps_io_emac0_txd1 = '0;
assign hps_io_emac0_txd2 = '0;
assign hps_io_emac0_txd3 = '0;
assign hps_io_mdio0_mdc = '0;
assign hps_io_uart1_tx = '0;

wire    clk = lwhps2fpga_clk_clk;
integer lat_max = 0;
integer n_rd = 0, n_wr = 0;
reg [3:0] tid = 0;

initial begin
	{lwhps2fpga_awid, lwhps2fpga_awaddr, lwhps2fpga_awlen, lwhps2fpga_awsize, lwhps2fpga_awburst} = 0;
	{lwhps2fpga_awlock, lwhps2fpga_awcache, lwhps2fpga_awprot, lwhps2fpga_awvalid} = 0;
	{lwhps2fpga_wdata, lwhps2fpga_wstrb, lwhps2fpga_wlast, lwhps2fpga_wvalid} = 0;
	{lwhps2fpga_arid, lwhps2fpga_araddr, lwhps2fpga_arlen, lwhps2fpga_arsize, lwhps2fpga_arburst} = 0;
	{lwhps2fpga_arlock, lwhps2fpga_arcache, lwhps2fpga_arprot, lwhps2fpga_arvalid} = 0;
	lwhps2fpga_bready = 1'b0;
	lwhps2fpga_rready = 1'b0;
end

`ifndef VERILATOR   // the tasks are the bench host's; the lint run of tb/de25/top.sh reads the ports only
task automatic lat(input integer c, input [28:0] a, input string what);
	if (c > lat_max) lat_max = c;
	if (c > MAX_CYC) begin
		$display("FAIL hps_subsys BFM: %s at 0x%07h took %0d bridge cycles (more than %0d)", what, a, c, MAX_CYC);
		$finish(1);
	end
endtask

// Signals are sampled 0.1 ns after a rising edge, so a valid/ready pair seen high there transfers at the next edge.
// The HPS issues nothing on a bridge whose reset it sees asserted: a task that finds its port's *_rst_reset
// high (or X) fails the bench, so a reset of the wrong polarity, or a raw unsynchronised level, is caught.
task automatic port_live(input rst_in, input string port, input [37:0] a);
	if (rst_in !== 1'b0) begin
		$display("FAIL hps_subsys BFM: an access to 0x%h on %s while its bridge reset reads %b", a, port, rst_in);
		$finish(1);
	end
endtask

task automatic lw_write(input [28:0] a, input [31:0] d, input [3:0] s = 4'hF);
	integer c;
	reg aw_done, w_done, aw_hs, w_hs;
	begin
		@(posedge clk); #0.1;
		port_live(lwhps2fpga_rst_reset, "lwhps2fpga", {9'd0, a});
		tid = tid + 1'd1;
		lwhps2fpga_awid = tid; lwhps2fpga_awaddr = a; lwhps2fpga_awlen = 0; lwhps2fpga_awsize = 3'd2;
		lwhps2fpga_awburst = 2'd1; lwhps2fpga_awvalid = 1'b1;
		lwhps2fpga_wdata = d; lwhps2fpga_wstrb = s; lwhps2fpga_wlast = 1'b1; lwhps2fpga_wvalid = 1'b1;
		lwhps2fpga_bready = 1'b1;
		aw_done = 0; w_done = 0; c = 0;
		while (!(aw_done && w_done)) begin
			aw_hs = lwhps2fpga_awvalid && lwhps2fpga_awready;
			w_hs  = lwhps2fpga_wvalid && lwhps2fpga_wready;
			@(posedge clk); #0.1; c = c + 1;
			if (aw_hs) begin aw_done = 1; lwhps2fpga_awvalid = 1'b0; end
			if (w_hs)  begin w_done = 1;  lwhps2fpga_wvalid = 1'b0; end
			lat(c, a, "write address/data");
		end
		while (lwhps2fpga_bvalid !== 1'b1) begin
			@(posedge clk); #0.1; c = c + 1;
			lat(c, a, "write response");
		end
		if (lwhps2fpga_bid !== tid || lwhps2fpga_bresp !== 2'b00) begin
			$display("FAIL hps_subsys BFM: write 0x%07h answered BID %h BRESP %b (expected %h OKAY)", a,
			         lwhps2fpga_bid, lwhps2fpga_bresp, tid);
			$finish(1);
		end
		@(posedge clk); #0.1;
		lwhps2fpga_bready = 1'b0;
		n_wr = n_wr + 1;
	end
endtask

task automatic lw_read(input [28:0] a, output [31:0] d);
	integer c;
	reg ar_hs;
	begin
		@(posedge clk); #0.1;
		port_live(lwhps2fpga_rst_reset, "lwhps2fpga", {9'd0, a});
		tid = tid + 1'd1;
		lwhps2fpga_arid = tid; lwhps2fpga_araddr = a; lwhps2fpga_arlen = 0; lwhps2fpga_arsize = 3'd2;
		lwhps2fpga_arburst = 2'd1; lwhps2fpga_arvalid = 1'b1;
		lwhps2fpga_rready = 1'b1;
		c = 0; ar_hs = 0;
		while (!ar_hs) begin
			ar_hs = lwhps2fpga_arready === 1'b1;
			@(posedge clk); #0.1; c = c + 1;
			lat(c, a, "read address");
		end
		lwhps2fpga_arvalid = 1'b0;
		while (lwhps2fpga_rvalid !== 1'b1) begin
			@(posedge clk); #0.1; c = c + 1;
			lat(c, a, "read data");
		end
		d = lwhps2fpga_rdata;
		if (lwhps2fpga_rid !== tid || lwhps2fpga_rresp !== 2'b00 || lwhps2fpga_rlast !== 1'b1) begin
			$display("FAIL hps_subsys BFM: read 0x%07h answered RID %h RRESP %b RLAST %b", a,
			         lwhps2fpga_rid, lwhps2fpga_rresp, lwhps2fpga_rlast);
			$finish(1);
		end
		@(posedge clk); #0.1;
		lwhps2fpga_rready = 1'b0;
		n_rd = n_rd + 1;
	end
endtask

wire hclk = hps2fpga_clk_clk;

// one single-beat 16-byte store on H2F: BID echoed, BRESP OKAY, within MAX_CYC
task automatic h2f_write(input [37:0] a, input [127:0] d);
	integer c;
	reg aw_done, w_done, aw_hs, w_hs;
	begin
		@(posedge hclk); #0.1;
		port_live(hps2fpga_rst_reset, "hps2fpga", a);
		h_awid = h_awid + 1'd1; h_awaddr = a; h_awlen = 0; h_awsize = 3'd4; h_awburst = 2'd1; h_awvalid = 1'b1;
		h_wdata = d; h_wstrb = 16'hFFFF; h_wlast = 1'b1; h_wvalid = 1'b1; h_bready = 1'b1;
		aw_done = 0; w_done = 0; c = 0;
		while (!(aw_done && w_done)) begin
			aw_hs = h_awvalid && hps2fpga_awready;
			w_hs  = h_wvalid && hps2fpga_wready;
			@(posedge hclk); #0.1; c = c + 1;
			if (aw_hs) begin aw_done = 1; h_awvalid = 1'b0; end
			if (w_hs)  begin w_done = 1;  h_wvalid = 1'b0; end
			lat(c, a[28:0], "H2F write address/data");
		end
		while (hps2fpga_bvalid !== 1'b1) begin
			@(posedge hclk); #0.1; c = c + 1;
			lat(c, a[28:0], "H2F write response");
		end
		if (hps2fpga_bid !== h_awid || hps2fpga_bresp !== 2'b00) begin
			$display("FAIL hps_subsys BFM: H2F write 0x%h answered BID %h BRESP %b (expected %h OKAY)", a,
			         hps2fpga_bid, hps2fpga_bresp, h_awid);
			$finish(1);
		end
		@(posedge hclk); #0.1;
		h_bready = 1'b0;
	end
endtask

// one single-beat 16-byte read on H2F: RID echoed, RRESP OKAY, RLAST, within MAX_CYC; the data is returned
task automatic h2f_read(input [37:0] a, output [127:0] d);
	integer c;
	reg ar_hs;
	begin
		@(posedge hclk); #0.1;
		port_live(hps2fpga_rst_reset, "hps2fpga", a);
		h_arid = h_arid + 1'd1; h_araddr = a; h_arlen = 0; h_arsize = 3'd4; h_arburst = 2'd1; h_arvalid = 1'b1;
		h_rready = 1'b1;
		c = 0; ar_hs = 0;
		while (!ar_hs) begin
			ar_hs = hps2fpga_arready === 1'b1;
			@(posedge hclk); #0.1; c = c + 1;
			lat(c, a[28:0], "H2F read address");
		end
		h_arvalid = 1'b0;
		while (hps2fpga_rvalid !== 1'b1) begin
			@(posedge hclk); #0.1; c = c + 1;
			lat(c, a[28:0], "H2F read data");
		end
		d = hps2fpga_rdata;
		if (hps2fpga_rid !== h_arid || hps2fpga_rresp !== 2'b00 || hps2fpga_rlast !== 1'b1) begin
			$display("FAIL hps_subsys BFM: H2F read 0x%h answered RID %h RRESP %b RLAST %b", a, hps2fpga_rid,
			         hps2fpga_rresp, hps2fpga_rlast);
			$finish(1);
		end
		@(posedge hclk); #0.1;
		h_rready = 1'b0;
	end
endtask

// the warm-reset handshake: request, then the acknowledge within MAX_CYC bridge cycles, then release
// The boot firmware's bridge enable after a load (TF-A's socfpga_reset_manager, as the image's maintainers read it):
// fpgahsreq (this conduit's request) until fpgahsack, then the F2SDRAM port's flush request and its acknowledge,
// which the HPS answers on the port's own clock (modelled: FLUSH_EDGES f2sdram_clk edges after the request), then
// fpgahsreq low until fpgahsack falls. Each wait gives up after HS_BOUND bridge cycles (the firmware's 300 ms,
// scaled): the firmware prints a timeout and carries on, so this task returns the timeouts instead of stopping.
localparam integer HS_BOUND = 4000, FLUSH_EDGES = 8;
integer f2s_edges = 0;
always @(posedge f2sdram_clk_clk) f2s_edges = f2s_edges + 1;
task automatic load_handshake(output integer timeouts, output integer flush_cyc);
	integer c, e0;
	begin
		timeouts = 0;
		@(posedge clk); #0.1;
		wrst_req = 1'b1;
		c = 0;
		while (h2f_warm_reset_handshake_reset_ack !== 1'b1 && c < HS_BOUND) begin @(posedge clk); #0.1; c = c + 1; end
		if (h2f_warm_reset_handshake_reset_ack !== 1'b1) begin
			$display("  -- hps_subsys BFM: fpgahsack timeout"); timeouts = timeouts + 1;
		end
		e0 = f2s_edges; c = 0;
		while (f2s_edges - e0 < FLUSH_EDGES && c < HS_BOUND) begin @(posedge clk); #0.1; c = c + 1; end
		flush_cyc = c;
		if (f2s_edges - e0 < FLUSH_EDGES) begin
			$display("  -- hps_subsys BFM: F2SDRAM flush timeout (%0d port clock edges)", f2s_edges - e0);
			timeouts = timeouts + 1;
		end
		wrst_req = 1'b0;
		c = 0;
		while (h2f_warm_reset_handshake_reset_ack !== 1'b0 && c < HS_BOUND) begin @(posedge clk); #0.1; c = c + 1; end
		if (h2f_warm_reset_handshake_reset_ack !== 1'b0) begin
			$display("  -- hps_subsys BFM: fpgahsack deassert timeout"); timeouts = timeouts + 1;
		end
	end
endtask

task automatic warm_handshake(output integer cyc);
	begin
		@(posedge clk); #0.1;
		wrst_req = 1'b1;
		cyc = 0;
		while (h2f_warm_reset_handshake_reset_ack !== 1'b1) begin
			@(posedge clk); #0.1; cyc = cyc + 1;
			if (cyc > MAX_CYC) begin $display("FAIL hps_subsys BFM: no warm-reset acknowledge"); $finish(1); end
		end
		wrst_req = 1'b0;
		@(posedge clk); #0.1;
		if (h2f_warm_reset_handshake_reset_ack !== 1'b0) begin
			$display("FAIL hps_subsys BFM: the warm-reset acknowledge stays high after the request falls"); $finish(1);
		end
	end
endtask

`endif

endmodule

`default_nettype wire
