// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  lp4b_emif_stub.sv -- part of the DE25-Nano framework's benches (tb/de25)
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

// A stand-in for de25_emif_b (the fabric-side LPDDR4's EMIF IP, de25/ip/make-ip.sh): an AXI4 memory of 2^MB beats of
// 256 bits with random handshake delays, "calibrated" CAL_CYCLES after core_init_n, the status word at its
// AXI4-Lite port (bit 0 calibrated, bit 1 failed: fail_inject). It counts protocol violations (viol): a VALID
// withdrawn before its READY, a WLAST that does not close its burst. Bench knobs: rdy_drop holds the port's
// s0_axi4_reset_n low (its open bursts still end); lite_mode 1 answers the status read SLVERR (with both bits
// set), 2 never takes its address, 3 takes it and never answers. hw_cal 1 calibrates on the AXI4-Lite clock whatever
// core_init_n does, as the device does; its port then opens at the port_need-th release of core_init_n (0: never).
`timescale 1ns/1ps
module de25_emif_b #(parameter MB = 9, parameter CAL_CYCLES = 200, parameter FLIP_AT = -1)
(
	input wire s0_axi4_clock_in, input wire core_init_n, output reg s0_axi4_reset_n,
	input wire [29:0] s0_axi4_awaddr, input wire [1:0] s0_axi4_awburst, input wire [6:0] s0_axi4_awid,
	input wire [7:0] s0_axi4_awlen, input wire s0_axi4_awlock, input wire [3:0] s0_axi4_awqos,
	input wire [2:0] s0_axi4_awsize, input wire s0_axi4_awvalid, input wire [13:0] s0_axi4_awuser,
	input wire [2:0] s0_axi4_awprot, output wire s0_axi4_awready,
	input wire [29:0] s0_axi4_araddr, input wire [1:0] s0_axi4_arburst, input wire [6:0] s0_axi4_arid,
	input wire [7:0] s0_axi4_arlen, input wire s0_axi4_arlock, input wire [3:0] s0_axi4_arqos,
	input wire [2:0] s0_axi4_arsize, input wire s0_axi4_arvalid, input wire [13:0] s0_axi4_aruser,
	input wire [2:0] s0_axi4_arprot, output wire s0_axi4_arready,
	input wire [255:0] s0_axi4_wdata, input wire [31:0] s0_axi4_wstrb, input wire s0_axi4_wlast,
	input wire s0_axi4_wvalid, output wire s0_axi4_wready, input wire s0_axi4_bready,
	output wire [6:0] s0_axi4_bid, output wire [1:0] s0_axi4_bresp, output reg s0_axi4_bvalid,
	input wire s0_axi4_rready, output reg [255:0] s0_axi4_rdata, output wire [6:0] s0_axi4_rid,
	output reg s0_axi4_rlast, output wire [1:0] s0_axi4_rresp, output reg s0_axi4_rvalid,
	input wire s0_axi4lite_clock, input wire s0_axi4lite_reset_n,
	input wire [26:0] s0_axi4lite_awaddr, input wire [2:0] s0_axi4lite_awprot, input wire s0_axi4lite_awvalid,
	output wire s0_axi4lite_awready, input wire [26:0] s0_axi4lite_araddr, input wire [2:0] s0_axi4lite_arprot,
	input wire s0_axi4lite_arvalid, output wire s0_axi4lite_arready, input wire [31:0] s0_axi4lite_wdata,
	input wire [3:0] s0_axi4lite_wstrb, input wire s0_axi4lite_wvalid, output wire s0_axi4lite_wready,
	input wire s0_axi4lite_bready, output wire [1:0] s0_axi4lite_bresp, output wire s0_axi4lite_bvalid,
	input wire s0_axi4lite_rready, output wire [31:0] s0_axi4lite_rdata, output wire [1:0] s0_axi4lite_rresp,
	output reg s0_axi4lite_rvalid,
	output wire mem_0_cs, output wire [5:0] mem_0_ca, output wire mem_0_cke, inout wire [31:0] mem_0_dq,
	inout wire [3:0] mem_0_dqs_t, inout wire [3:0] mem_0_dqs_c, inout wire [3:0] mem_0_dmi,
	output wire mem_0_ck_t, output wire mem_0_ck_c, output wire mem_0_reset_n, input wire oct_rzqin_0, input wire ref_clk
);
wire clk = s0_axi4_clock_in;
reg [255:0] mem [0:(1<<MB)-1];
integer calc = 0; reg rdy_drop = 0; reg [1:0] lite_mode = 0;
reg hw_cal = 0, hw_never = 0, hw_done = 0; integer port_need = 1, n_rel = 0, hwc = 0;
always @(posedge core_init_n) n_rel = n_rel + 1;
always @(posedge s0_axi4lite_clock) if (hw_cal && s0_axi4lite_reset_n && !hw_never) begin if (hwc < CAL_CYCLES) hwc <= hwc + 1; else hw_done <= 1; end
initial begin s0_axi4_reset_n = 0; s0_axi4_bvalid = 0; s0_axi4_rvalid = 0; s0_axi4_rlast = 0; s0_axi4lite_rvalid = 0; end
always @(posedge clk) if (!core_init_n) begin calc <= 0; s0_axi4_reset_n <= 0; end
	else if (hw_cal) s0_axi4_reset_n <= hw_done & (port_need != 0) & (n_rel >= port_need) & ~rdy_drop;
	else begin if (calc <= CAL_CYCLES) calc <= calc + 1; s0_axi4_reset_n <= (calc >= CAL_CYCLES) & ~rdy_drop; end
// AXI4-Lite: the status word, bit 0 once calibrated
assign s0_axi4lite_arready = (lite_mode != 2); reg fail_inject = 0;
assign s0_axi4lite_rdata = (lite_mode == 1) ? 32'h103 : {30'd0, fail_inject, (hw_cal ? hw_done : s0_axi4_reset_n) & ~fail_inject} | 32'h100;
assign s0_axi4lite_rresp = (lite_mode == 1) ? 2'b10 : 2'b00;
assign s0_axi4lite_awready = 0; assign s0_axi4lite_wready = 0; assign s0_axi4lite_bvalid = 0; assign s0_axi4lite_bresp = 0;
always @(posedge s0_axi4lite_clock) begin
	if (s0_axi4lite_arvalid && lite_mode < 2) s0_axi4lite_rvalid <= 1; else if (s0_axi4lite_rready) s0_axi4lite_rvalid <= 0;
end
// protocol watch: a valid may not fall before its ready, WLAST must close exactly the burst's last beat
reg p_aw = 0, p_w = 0, p_ar = 0; integer w_cnt = 0; reg [7:0] w_len = 0; integer viol = 0;
always @(posedge clk) begin
	if (p_aw && !s0_axi4_awvalid) begin viol = viol + 1; $display("VIOLATION %0t: AWVALID withdrawn", $time); end
	if (p_w  && !s0_axi4_wvalid)  begin viol = viol + 1; $display("VIOLATION %0t: WVALID withdrawn", $time); end
	if (p_ar && !s0_axi4_arvalid) begin viol = viol + 1; $display("VIOLATION %0t: ARVALID withdrawn", $time); end
	p_aw <= s0_axi4_awvalid & ~s0_axi4_awready; p_w <= s0_axi4_wvalid & ~s0_axi4_wready; p_ar <= s0_axi4_arvalid & ~s0_axi4_arready;
	if (s0_axi4_awvalid && s0_axi4_awready) begin w_len <= s0_axi4_awlen; w_cnt <= 0; end
	if (s0_axi4_wvalid && s0_axi4_wready) begin
		if (s0_axi4_wlast !== (w_cnt == w_len)) begin viol = viol + 1; $display("VIOLATION %0t: WLAST at beat %0d of %0d", $time, w_cnt, w_len + 1); end
		w_cnt <= w_cnt + 1;
	end
end
// write channel: one burst at a time
reg rnd_aw = 0, rnd_w = 0, rnd_ar = 0, rnd_r = 0;
always @(posedge clk) begin rnd_aw <= ($random & 3) != 0; rnd_w <= ($random & 7) != 0; rnd_ar <= ($random & 3) != 0; rnd_r <= ($random & 7) != 0; end
reg w_open = 0; reg [29:0] w_addr; integer bq = 0; integer bdelay = 0;
assign s0_axi4_awready = s0_axi4_reset_n & ~w_open & rnd_aw;
assign s0_axi4_wready  = w_open & rnd_w;
assign s0_axi4_bresp = 0; assign s0_axi4_rresp = 0;
// B and R carry their command's ID; both keep the commands' order
reg [6:0] wid [0:255]; reg [6:0] rid [0:15]; reg [6:0] r_id = 0; reg [7:0] wid_w = 0, wid_r = 0;
assign s0_axi4_bid = wid[wid_r]; assign s0_axi4_rid = r_id;
always @(posedge clk) begin
	if (s0_axi4_awvalid && s0_axi4_awready) begin wid[wid_w] <= s0_axi4_awid; wid_w <= wid_w + 1'd1; end
	if (s0_axi4_bvalid) wid_r <= wid_r + 1'd1;
end
integer nw = 0, nr = 0, bi;
always @(posedge clk) begin
	if (s0_axi4_awvalid && s0_axi4_awready) begin
		w_open <= 1; w_addr <= s0_axi4_awaddr;
		if (s0_axi4_awaddr[4:0] != 0 || s0_axi4_awsize != 5 || s0_axi4_awburst != 1) begin $display("BAD AW"); $finish; end
		if (s0_axi4_awaddr[11:0] + (s0_axi4_awlen + 1) * 32 > 4096) begin $display("AW crosses 4K"); $finish; end
	end
	if (s0_axi4_wvalid && s0_axi4_wready) begin
		for (bi = 0; bi < 32; bi = bi + 1) if (s0_axi4_wstrb[bi]) mem[w_addr[MB+4:5]][bi*8 +: 8] <= s0_axi4_wdata[bi*8 +: 8];
		w_addr <= w_addr + 32; nw <= nw + 1;
		if (w_addr[29:MB+5] != 0) begin $display("W beyond the test range"); $finish; end
		if (s0_axi4_wlast) begin w_open <= 0; bq <= bq + 1; end
	end
	if (s0_axi4_bvalid) s0_axi4_bvalid <= 0;
	else if (bq > 0) begin
		if (bdelay == 5) begin s0_axi4_bvalid <= 1; bq <= (s0_axi4_wvalid && s0_axi4_wready && s0_axi4_wlast) ? bq : bq - 1; bdelay <= 0; end
		else bdelay <= bdelay + 1;
	end
end
// read channel: a queue of up to 8 bursts
reg [29:0] rq_a [0:15]; reg [7:0] rq_l [0:15]; integer rq_w = 0, rq_r = 0; integer r_left = -1; reg [29:0] r_addr; integer r_wait = 0;
assign s0_axi4_arready = s0_axi4_reset_n & rnd_ar & ((rq_w - rq_r) < 8);
always @(posedge clk) begin
	if (s0_axi4_arvalid && s0_axi4_arready) begin
		rq_a[rq_w & 15] <= s0_axi4_araddr; rq_l[rq_w & 15] <= s0_axi4_arlen; rid[rq_w & 15] <= s0_axi4_arid; rq_w <= rq_w + 1;
		if (s0_axi4_araddr[4:0] != 0 || s0_axi4_arsize != 5 || s0_axi4_arburst != 1) begin $display("BAD AR"); $finish; end
	end
	s0_axi4_rvalid <= 0; s0_axi4_rlast <= 0;
	if (r_left < 0) begin
		if (rq_r != rq_w) begin
			if (r_wait == 12) begin r_left <= rq_l[rq_r & 15]; r_addr <= rq_a[rq_r & 15]; r_id <= rid[rq_r & 15]; rq_r <= rq_r + 1; r_wait <= 0; end
			else r_wait <= r_wait + 1;
		end
	end
	else if (rnd_r) begin
		s0_axi4_rvalid <= 1; s0_axi4_rlast <= (r_left == 0);
		s0_axi4_rdata <= mem[r_addr[MB+4:5]] ^ ((nr == FLIP_AT) ? (256'd1 << 77) : 256'd0);
		r_addr <= r_addr + 32; r_left <= r_left - 1; nr <= nr + 1;
	end
end
endmodule
