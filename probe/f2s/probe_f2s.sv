// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_f2s.sv -- PROBE 2: the DE25-Nano F2SDRAM (ddr_axi4 ram1) measurement core (docs/DE25-PROBES.md)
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


// CONTRACT. The emu of Probe_F2S_DE25. clk_ram (outclk_0, 125 MHz) is DDRAM_CLK and runs f2s_engine, the host
// interface and the picture; clk_sys (outclk_1, 62.5 MHz) runs hps_io. Every DDRAM address is inside the 16 MiB at
// core byte 0x3000_0000 (f2s_engine's contract). Commands (j0[23:16]; docs/DE25-PROBES.md has the words):
//   0x01 RUN   one engine run: j1 = {random[20], shift[19:16], burstcount[15:8], mode[3:0]}, j2 = N[16:0] (0: 65536),
//              j3 = region log2 [4:0] (bytes, 12..24), j4 = gap [15:0], j5 = seed (0: a fixed one)
//   0x00       nothing: a host selecting a page with a seq of its own starts no command; any other code finishes at once
// SDRAM is unused (its pins idle). The revision builds the OCRAM floor with MISTER_OCRAM_DIAG beside it, so the
// mailbox master's own latency histograms (MARK records) are read in the same bitstream.

module emu
(
	`include "sys/emu_ports.vh"
);

localparam [15:0] TAG = 16'd12500;   // clk_ram in 10 kHz units

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML, SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'Z;
assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;
assign AUDIO_S = 0;
assign AUDIO_L = 0;
assign AUDIO_R = 0;
assign AUDIO_MIX = 0;
assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;
assign VIDEO_ARX = 13'd4;
assign VIDEO_ARY = 13'd3;

`include "build_id.v"
localparam CONF_STR = {
	"PROBEF2S;", `SYS_LW_CAPS ";",
	"-;",
	"V,v",`BUILD_DATE
};

///////////////////////   CLOCKS   ///////////////////////////////
wire clk_ram, clk_sys, locked;
probe_f2s_pll pll(.refclk(CLK_50M), .rst(1'b0), .outclk_0(clk_ram), .outclk_1(clk_sys), .locked(locked));
assign DDRAM_CLK = clk_ram;

///////////////////////   HPS   ///////////////////////////////
wire [127:0] status;
wire  [31:0] joy0, joy1, joy2, joy3, joy4, joy5;
reg  [127:0] status_in;
reg          status_set;
wire   [1:0] buttons;
hps_io #(.CONF_STR(CONF_STR)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),
	.buttons(buttons),
	.status(status),
	.status_menumask(1'b0),
	.status_in(status_in),
	.status_set(status_set),
	.joystick_0(joy0),
	.joystick_1(joy1),
	.joystick_2(joy2),
	.joystick_3(joy3),
	.joystick_4(joy4),
	.joystick_5(joy5)
);

reg [2:0] rst_sr;
wire rst = rst_sr[2];
reg  [1:0] locked_sr;              // locked into clk_ram for the pages: the first flop samples an asynchronous level
always @(posedge clk_ram) locked_sr <= {locked_sr[0], locked};
always @(posedge clk_ram or negedge locked)
	if (!locked) rst_sr <= 3'b111;
	else rst_sr <= {rst_sr[1:0], RESET};

reg [31:0] j0, j1, j2, j3, j4, j5;
always @(posedge clk_ram) {j0, j1, j2, j3, j4, j5} <= {joy0, joy1, joy2, joy3, joy4, joy5};

///////////////////////   HOST INTERFACE   ///////////////////////////////
wire         go;
wire   [7:0] go_cmd, go_seq;
wire [159:0] args;
wire   [7:0] pub_page;
wire  [95:0] pub_data;
wire [127:0] io_status_in;
wire         io_status_set;
probe_io #(.PROBE_ID(8'h52)) pio
(
	.clk(clk_ram), .rst(rst),
	.j0(j0), .j1(j1), .j2(j2), .j3(j3), .j4(j4), .j5(j5),
	.go(go), .go_cmd(go_cmd), .go_seq(go_seq), .args(args),
	.page_idx(pub_page), .page_data(pub_data),
	.status_in(io_status_in), .status_set(io_status_set)
);
always @(posedge clk_sys) begin status_in <= io_status_in; status_set <= io_status_set; end

///////////////////////   THE ENGINE   ///////////////////////////////
reg  [31:0] a1, a2, a3, a4, a5;
reg   [7:0] cmd_q, done_seq, cur_seq, runs;
reg         e_start, running;
wire        e_busy, e_done;
wire [31:0] count, sum_first, sum_last, wait_sum, t_acc, t_done, words, mism, mm_off, mm_exp, mm_got;
wire [15:0] min_first, max_first, max_last, wait_max;
wire [1023:0] hist;
f2s_engine eng
(
	.clk(clk_ram), .rst(rst), .start(e_start),
	.mode(a1[3:0]), .bc_arg(a1[15:8]), .shift(a1[19:16]), .random(a1[20]), .n_arg(a2[16:0]),
	.region_log2(a3[4:0]), .gap(a4[15:0]), .seed(a5),
	.busy(e_busy), .done(e_done), .count(count), .sum_first(sum_first), .sum_last(sum_last), .wait_sum(wait_sum),
	.min_first(min_first), .max_first(max_first), .max_last(max_last), .wait_max(wait_max), .t_acc(t_acc),
	.t_done(t_done), .words(words), .mism(mism), .mm_off(mm_off), .mm_exp(mm_exp), .mm_got(mm_got), .hist(hist),
	.DDRAM_ADDR(DDRAM_ADDR), .DDRAM_BURSTCNT(DDRAM_BURSTCNT), .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_DOUT(DDRAM_DOUT),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(DDRAM_RD), .DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE),
	.DDRAM_WE(DDRAM_WE)
);

always @(posedge clk_ram) begin
	e_start <= 1'b0;
	if (rst) begin
		a1 <= 32'd0; a2 <= 32'd0; a3 <= 32'd0; a4 <= 32'd0; a5 <= 32'd0;
		cmd_q <= 8'd0; done_seq <= 8'd0; cur_seq <= 8'd0; runs <= 8'd0; running <= 1'b0;
	end
	else if (!running) begin
		if (go && go_cmd != 8'h00) begin   // 0x00: a page selection, no command
			{a5, a4, a3, a2, a1} <= args;
			cmd_q <= go_cmd;
			cur_seq <= go_seq;
			if (go_cmd == 8'h01) begin e_start <= 1'b1; running <= 1'b1; end
			else done_seq <= go_seq;
		end
	end
	else if (e_done) begin
		running <= 1'b0;
		runs <= runs + 8'd1;
		done_seq <= cur_seq;
	end
end

///////////////////////   CLOCK CHECK   ///////////////////////////////
reg [19:0] ref_cnt = 20'd0;
reg        ref_t = 1'b0;
always @(posedge CLK_50M) begin ref_cnt <= ref_cnt + 20'd1; if (ref_cnt == 20'hFFFFF) ref_t <= ~ref_t; end
wire       ref_s;
reg        ref_d = 1'b0;
reg [31:0] ram_cnt = 32'd0;
reg [31:0] ram_per = 32'd0;
lw_sync #(.W(1)) s_ref(.clk(clk_ram), .d(ref_t), .q(ref_s));
always @(posedge clk_ram) begin
	ref_d <= ref_s;
	if (ref_s != ref_d) begin ram_per <= ram_cnt; ram_cnt <= 32'd1; end
	else ram_cnt <= ram_cnt + 32'd1;
end

///////////////////////   PAGES   ///////////////////////////////
wire [1055:0] hist_x = {32'd0, hist};
function [95:0] page(input [7:0] p);
	case (p)
		8'd0:  page = {ram_per, 16'd0, TAG, done_seq, cmd_q, 2'd0, running, 1'b0, e_busy, locked_sr[1], 2'd0, runs};
		8'd1:  page = {sum_last, sum_first, count};
		8'd2:  page = {wait_sum, max_last, wait_max, max_first, min_first};
		8'd3:  page = {words, t_done, t_acc};
		8'd4:  page = {mm_exp, mm_off, mism};
		8'd5:  page = {a2, a1, mm_got};
		8'd6:  page = {a5, a4, a3};
		default:
			if (p >= 8'd16 && p < 8'd27) page = hist_x[96 * (p - 8'd16) +: 96];
			else page = 96'd0;
	endcase
endfunction
reg [95:0] pub_q, row_q;
wire [7:0] row_page;
always @(posedge clk_ram) begin pub_q <= page(pub_page); row_q <= page(row_page); end
assign pub_data = pub_q;

///////////////////////   PICTURE   ///////////////////////////////
wire  [7:0] vr, vg, vb;
wire        vhs, vvs, vde, vce;
probe_hex #(.CE_DIV(21)) hex
(
	.clk(clk_ram), .rst(rst),
	.first(8'd0), .sel_page(pub_page),
	.row_page(row_page), .row_data(row_q),
	.ce_pix(vce), .r(vr), .g(vg), .b(vb), .hs(vhs), .vs(vvs), .de(vde)
);
assign CLK_VIDEO = clk_ram;
assign CE_PIXEL = vce;
assign {VGA_R, VGA_G, VGA_B} = {vr, vg, vb};
assign VGA_HS = vhs;
assign VGA_VS = vvs;
assign VGA_DE = vde;
assign LED_USER = (mism != 32'd0);

endmodule

