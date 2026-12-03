// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_sdram.sv -- PROBE 1: the DE25-Nano SDRAM memtest core (docs/DE25-PROBES.md)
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

// CONTRACT. The emu of the Probe_SDRAM_DE25_* revisions. The revision's qsf sets PROBE_SDRAM_MHZ (the controller
// clock, whole MHz, for the refresh and init counts) and PROBE_SDRAM_TAG (the clock in 10 kHz units, shown on page
// 0 so the host knows which bitstream answers), and PROBE_SDRAM_DPS when its IOPLL has the phase-shift ports.
// Clocks: clk_mem (outclk_0, F) runs the controller, the host interface and the picture; clk_sys (outclk_2, F/2)
// runs hps_io; SDRAM_CLK is outclk_1 through de25_sdram_clk; the DPS driver runs on CLK_50M.
// Commands (j0[23:16]; docs/DE25-PROBES.md has the argument words and the page map):
//   0x01 RUN    one memtest run with j1..j5's timing, region and patterns
//   0x02 STEP   N phase-shift operations of SDRAM_CLK (j5)
//   0x03 SWEEP  N times: a run, its error count into the table, one phase-shift operation
//   0x04 ZERO   the phase position counter to 0 (bookkeeping only; the phase does not move)
//   0x00        nothing: a host selecting a page with a seq of its own starts no command; any other code finishes at once
// A command finishes with page 0's done_seq equal to its seq. DDRAM is unused (DDRAM_CLK 0: ram1 stays closed).

module emu
(
`default_nettype wire
	`include "sys/emu_ports.vh"
`default_nettype none
);

`ifndef PROBE_SDRAM_MHZ
`define PROBE_SDRAM_MHZ 100
`endif
`ifndef PROBE_SDRAM_TAG
`define PROBE_SDRAM_TAG 10000
`endif
localparam integer MHZ = `PROBE_SDRAM_MHZ;
localparam [15:0]  TAG = `PROBE_SDRAM_TAG;
`ifdef PROBE_SDRAM_DPS
localparam [0:0]   HAS_DPS = 1'b1;
`else
localparam [0:0]   HAS_DPS = 1'b0;
`endif
`ifdef PROBE_SIM
localparam integer INIT_CYC = 64;
`else
localparam integer INIT_CYC = MHZ * 210;
`endif

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;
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
	"PROBESDRAM;", `SYS_LW_CAPS ";",
	"-;",
	"V,v",`BUILD_DATE
};

///////////////////////   CLOCKS   ///////////////////////////////
wire clk_mem, clk_sdr, clk_sys, locked;
wire dps_en, dps_updn, dps_done;
wire [4:0] dps_cntsel;
wire [2:0] dps_num;
probe_sdram_pll pll
(
	.refclk(CLK_50M),
	.rst(1'b0),
	.outclk_0(clk_mem),
	.outclk_1(clk_sdr),
	.outclk_2(clk_sys),
	.locked(locked),
	.scanclk(CLK_50M),
	.phase_en(dps_en),
	.updn(dps_updn),
	.cntsel(dps_cntsel),
	.num_phase_shifts(dps_num),
	.phase_done(dps_done)
);
de25_sdram_clk sdramclk(.clk(clk_sdr), .SDRAM_CLK(SDRAM_CLK));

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

// the core reset (the GPO latch) and the PLL's lock, onto clk_mem
reg [2:0] rst_sr;
wire rst = rst_sr[2];
always @(posedge clk_mem or negedge locked)
	if (!locked) rst_sr <= 3'b111;
	else rst_sr <= {rst_sr[1:0], RESET};
// the DPS driver's reset on its clock
reg [2:0] rsts_sr = 3'b111;
always @(posedge CLK_50M) rsts_sr <= {rsts_sr[1:0], RESET | !locked};

// the PAD levels into clk_mem (same PLL: register to register)
reg [31:0] j0, j1, j2, j3, j4, j5;
always @(posedge clk_mem) {j0, j1, j2, j3, j4, j5} <= {joy0, joy1, joy2, joy3, joy4, joy5};

///////////////////////   HOST INTERFACE   ///////////////////////////////
wire         go;
wire   [7:0] go_cmd, go_seq;
wire [159:0] args;
wire   [7:0] pub_page;
wire  [95:0] pub_data;
wire [127:0] io_status_in;
wire         io_status_set;
probe_io #(.PROBE_ID(8'h51)) pio
(
	.clk(clk_mem), .rst(rst),
	.j0(j0), .j1(j1), .j2(j2), .j3(j3), .j4(j4), .j5(j5),
	.go(go), .go_cmd(go_cmd), .go_seq(go_seq), .args(args),
	.page_idx(pub_page), .page_data(pub_data),
	.status_in(io_status_in), .status_set(io_status_set)
);
always @(posedge clk_mem) begin status_in <= io_status_in; status_set <= io_status_set; end

///////////////////////   ARGUMENTS   ///////////////////////////////
// held from a command's start to its end
reg [31:0] a1, a2, a3, a4, a5;
wire [3:0] f_cl  = (a1[3:0]   == 4'd0) ? 4'd3  : a1[3:0];
wire [3:0] f_rcd = (a1[7:4]   == 4'd0) ? 4'd3  : a1[7:4];
wire [3:0] f_rp  = (a1[11:8]  == 4'd0) ? 4'd3  : a1[11:8];
wire [3:0] f_ras = (a1[15:12] == 4'd0) ? 4'd6  : a1[15:12];
wire [3:0] f_wr  = (a1[19:16] == 4'd0) ? 4'd2  : a1[19:16];
wire [3:0] f_ext = (a1[23:20] == 4'd0) ? 4'd1  : a1[23:20] - 4'd1;   // the field is rd_extra + 1
wire [3:0] f_rfc = (a1[27:24] == 4'd0) ? 4'd10 : a1[27:24];
wire [3:0] f_bl  = (a1[30:28] == 3'd1) ? 4'd1 : (a1[30:28] == 3'd2) ? 4'd2 : (a1[30:28] == 3'd3) ? 4'd4 : 4'd8;
wire       f_emrs = a1[31];
// the region: bytes [start, start + len) of the 128 MB, in whole bursts; len 0 = to the end
wire [25:0] w_start  = a2[26:1] & ~({22'd0, f_bl} - 26'd1);
wire [26:0] w_room   = 27'h400_0000 - {1'b0, w_start};
wire [26:0] w_len0   = (a3 == 32'd0 || a3[31:27] != 5'd0) ? w_room : {1'b0, a3[26:1]};
wire [26:0] w_len1   = (w_len0 > w_room) ? w_room : w_len0;
wire [26:0] w_len    = w_len1 & ~({23'd0, f_bl} - 27'd1);
wire [7:0]  f_n      = (a5[23:16] == 8'd0) ? 8'd1 : a5[23:16];
wire [2:0]  f_nshift = {1'b0, a5[31:30]} + 3'd1;

///////////////////////   THE TESTER   ///////////////////////////////
reg          t_start;
wire         t_busy, t_done;
wire   [2:0] t_pat;
wire  [31:0] err_all, err_c0, err_c1, words_wr, words_rd, refreshes, run_cycles;
wire [111:0] err_pat;
wire  [15:0] dq_fail;
wire [255:0] first_err;
wire   [2:0] n_first;
sdram_tester #(.INIT_CYC(INIT_CYC), .REFI_DEF(MHZ * 78 / 10)) tester
(
	.clk(clk_mem), .rst(rst), .start(t_start),
	.t_cl(f_cl[2:0]), .t_rcd(f_rcd), .t_rp(f_rp), .t_ras(f_ras), .t_wr(f_wr), .t_rfc(f_rfc), .t_mrd(4'd3),
	.rd_extra(f_ext), .bl(f_bl), .refi(16'd0), .emrs_en(f_emrs), .emrs_val(a4[28:16]),
	.wa_start(w_start), .n_words(w_len), .pat_mask(a4[6:0]), .passes(a4[15:8]), .seed({a5[15:0], 16'h1357}),
	.busy(t_busy), .done(t_done), .cur_pat(t_pat),
	.err_all(err_all), .err_c0(err_c0), .err_c1(err_c1), .err_pat(err_pat), .dq_fail(dq_fail),
	.first_err(first_err), .n_first(n_first), .words_wr(words_wr), .words_rd(words_rd),
	.refreshes(refreshes), .run_cycles(run_cycles),
	.SDRAM_CKE(SDRAM_CKE), .SDRAM_A(SDRAM_A), .SDRAM_BA(SDRAM_BA), .SDRAM_DQ(SDRAM_DQ),
	.SDRAM_DQML(SDRAM_DQML), .SDRAM_DQMH(SDRAM_DQMH), .SDRAM_nCS(SDRAM_nCS), .SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS), .SDRAM_nWE(SDRAM_nWE)
);

///////////////////////   PHASE SHIFT   ///////////////////////////////
reg         d_go;
wire        d_busy, d_saw_low;
wire [15:0] d_ops;
wire  [7:0] d_tmo;
probe_dps dps
(
	.clk(clk_mem), .rst(rst),
	.req_go(d_go), .req_updn(a5[29]), .req_cntsel(a5[28:24]), .req_nshift(f_nshift),
	.busy(d_busy), .ops(d_ops), .timeouts(d_tmo), .saw_low(d_saw_low),
	.scanclk(CLK_50M), .rst_scan(rsts_sr[2]),
	.phase_en(dps_en), .updn(dps_updn), .cntsel(dps_cntsel), .num_phase_shifts(dps_num), .phase_done(dps_done)
);

///////////////////////   COMMANDS   ///////////////////////////////
localparam [2:0] K_IDLE = 3'd0, K_RUN = 3'd1, K_STEP = 3'd2, K_STEPW = 3'd3, K_SWRUN = 3'd4, K_SWSTEP = 3'd5,
                 K_FIN = 3'd6;
reg   [2:0] k_st;
reg   [7:0] cmd_q, done_seq, cur_seq, k_left, sw_n, runs;
reg  [15:0] phase_pos;         // signed: phase-shift steps from the last ZERO
reg [2111:0] table_q;          // the sweep: 128 x 16-bit error counts (22 pages of six; the last four 0)
reg  [15:0] sw_start;
reg         wait_go;
always @(posedge clk_mem) begin
	t_start <= 1'b0;
	d_go <= 1'b0;
	if (rst) begin
		k_st <= K_IDLE; cmd_q <= 8'd0; done_seq <= 8'd0; cur_seq <= 8'd0; k_left <= 8'd0; sw_n <= 8'd0; runs <= 8'd0;
		phase_pos <= 16'd0; table_q <= '0; sw_start <= 16'd0; wait_go <= 1'b0;
		a1 <= 32'd0; a2 <= 32'd0; a3 <= 32'd0; a4 <= 32'd0; a5 <= 32'd0;
	end
	else case (k_st)
		K_IDLE: if (go && go_cmd != 8'h00) begin   // 0x00: a page selection, no command
			{a5, a4, a3, a2, a1} <= args;
			cmd_q <= go_cmd;
			cur_seq <= go_seq;
			k_left <= (args[151:144] == 8'd0) ? 8'd1 : args[151:144];
			case (go_cmd)
				8'h01: begin t_start <= 1'b1; wait_go <= 1'b1; k_st <= K_RUN; end
				8'h02: k_st <= K_STEP;
				8'h03: begin table_q <= '0; sw_n <= 8'd0; sw_start <= phase_pos; k_st <= K_SWRUN; t_start <= 1'b1;
				             wait_go <= 1'b1; end
				8'h04: begin phase_pos <= 16'd0; k_st <= K_FIN; end
				default: k_st <= K_FIN;
			endcase
		end
		K_RUN: begin
			wait_go <= 1'b0;
			if (!wait_go && t_done) begin runs <= runs + 8'd1; k_st <= K_FIN; end
		end
		K_STEP: begin d_go <= 1'b1; k_st <= K_STEPW; end
		K_STEPW: if (!d_go && !d_busy) begin
			phase_pos <= a5[29] ? phase_pos + {13'd0, f_nshift} : phase_pos - {13'd0, f_nshift};
			k_left <= k_left - 8'd1;
			k_st <= (k_left == 8'd1) ? K_FIN : K_STEP;
		end
		K_SWRUN: begin
			wait_go <= 1'b0;
			if (!wait_go && t_done) begin
				runs <= runs + 8'd1;
				if (sw_n[7] == 1'b0)
					table_q[16 * sw_n[6:0] +: 16] <= (err_all[31:16] != 16'd0) ? 16'hFFFF : err_all[15:0];
				sw_n <= sw_n + 8'd1;
				d_go <= 1'b1;
				k_st <= K_SWSTEP;
			end
		end
		K_SWSTEP: if (!d_go && !d_busy) begin
			phase_pos <= a5[29] ? phase_pos + {13'd0, f_nshift} : phase_pos - {13'd0, f_nshift};
			k_left <= k_left - 8'd1;
			if (k_left == 8'd1) k_st <= K_FIN;
			else begin t_start <= 1'b1; wait_go <= 1'b1; k_st <= K_SWRUN; end
		end
		default: begin done_seq <= cur_seq; k_st <= K_IDLE; end
	endcase
end

///////////////////////   CLOCK CHECK   ///////////////////////////////
// clk_mem cycles per 2^20 CLK_50M cycles: F = count x V16 / 2^20
reg [19:0] ref_cnt = 20'd0;
reg        ref_t = 1'b0;
always @(posedge CLK_50M) begin ref_cnt <= ref_cnt + 20'd1; if (ref_cnt == 20'hFFFFF) ref_t <= ~ref_t; end
wire       ref_s;
reg        ref_d = 1'b0;
reg [31:0] mem_cnt = 32'd0;
reg [31:0] mem_per = 32'd0;
lw_sync #(.W(1)) s_ref(.clk(clk_mem), .d(ref_t), .q(ref_s));
always @(posedge clk_mem) begin
	ref_d <= ref_s;
	if (ref_s != ref_d) begin mem_per <= mem_cnt; mem_cnt <= 32'd1; end
	else mem_cnt <= mem_cnt + 32'd1;
end

///////////////////////   PAGES   ///////////////////////////////
function [95:0] page(input [7:0] p);
	case (p)
		8'd0:  page = {mem_per, phase_pos, TAG,
		               done_seq, cmd_q, 1'b0, HAS_DPS, k_st != K_IDLE, d_busy, t_busy, locked, 2'd0, runs};
		8'd1:  page = {err_c1, err_c0, err_all};
		8'd2:  page = {words_rd, words_wr, 13'd0, t_pat, dq_fail};
		8'd3:  page = {d_tmo, 7'd0, d_saw_low, d_ops, run_cycles, refreshes};
		8'd4:  page = err_pat[95:0];
		8'd5:  page = {a4, a1, 16'd0, err_pat[111:96]};
		8'd6:  page = {29'd0, n_first, first_err[63:0]};
		8'd7:  page = {32'd0, first_err[127:64]};
		8'd8:  page = {32'd0, first_err[191:128]};
		8'd9:  page = {32'd0, first_err[255:192]};
		8'd10: page = {5'd0, w_len, 6'd0, w_start, sw_start, k_left, sw_n};
		default:
			if (p >= 8'd16 && p < 8'd38) page = table_q[96 * (p - 8'd16) +: 96];
			else page = 96'd0;
	endcase
endfunction
// both views registered: the host's page changes rarely, a row's page a whole line before it is drawn
reg [95:0] pub_q, row_q;
always @(posedge clk_mem) begin pub_q <= page(pub_page); row_q <= page(row_page); end
assign pub_data = pub_q;

///////////////////////   PICTURE   ///////////////////////////////
wire  [7:0] row_page;
wire  [7:0] vr, vg, vb;
wire        vhs, vvs, vde, vce;
probe_hex #(.CE_DIV((MHZ + 5) / 6)) hex
(
	.clk(clk_mem), .rst(rst),
	.first((pub_page < 8'd30) ? 8'd0 : pub_page - 8'd10), .sel_page(pub_page),
	.row_page(row_page), .row_data(row_q),
	.ce_pix(vce), .r(vr), .g(vg), .b(vb), .hs(vhs), .vs(vvs), .de(vde)
);
assign CLK_VIDEO = clk_mem;
assign CE_PIXEL = vce;
assign {VGA_R, VGA_G, VGA_B} = {vr, vg, vb};
assign VGA_HS = vhs;
assign VGA_VS = vvs;
assign VGA_DE = vde;
assign LED_USER = (err_all != 32'd0);

endmodule

`default_nettype wire
