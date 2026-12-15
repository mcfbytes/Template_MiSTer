// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_fb_regs.sv -- part of the DE25-Nano framework (sys/de25)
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

// CONTRACT. The scan-out block (DESIGN.md 2.6): sixteen words at LW 0x1_2000 (DE25_FB_BASE), the register map of
// the Buildroot tree's framebuffer block, version 3 (its docs/de25-base-image.md 6.1), so one host class serves the
// base image and every framework core. Stage-2 logic: on clk_lw, reset by the window domain's reset, decoded by
// sys_top_de25 from the page the window shares; lw_gp masks the page with the window until the release, so before
// it a read is 0xDEADBEEF and a store is dropped with no rule here. Built only under MISTER_DE25_VIDEO; FC2 drives
// ascal's framebuffer mode from the outputs and the STATUS inputs from the scan-out path.
//   word  name     access          reset        meaning
//   0     MAGIC    R               0xDE25FB5A
//   1     VERSION  R               3
//   2     CTRL     RW              0            bit 0: show the framebuffer (fb_show); other bits read 0
//   3     BASE_LO  RW              0xA0001000   address bits 31:8; bits 7:0 read 0
//   4     BASE_HI  RW              0            address bits 39:32 (bits 7:0); the rest read 0
//   5     WIDTH    RW              640          pixels, bits 11:0 kept (1-1920 is the scan-out path's check)
//   6     HEIGHT   RW              480          lines, bits 11:0 kept (1-1080, likewise)
//   7     STRIDE   RW              2560         bytes per line, bits 15:8 kept; bits 7:0 read 0
//   8     HDMI_CTL RW              0x00000060   7:0 the ADV7513's register 0xBA (input clock delay) for every later
//                                               walk (hdmi_ba); 16 REWALK: a 1 stored requests a walk (one
//                                               hdmi_rewalk pulse), reads 0; 17 NO_INT (hdmi_no_int) and
//                                               18 NO_POLL (hdmi_no_poll), RW, reset 0; other bits read 0
//                                               (de25_hdmi_out)
//   9     STATUS   R, W1C 1:0                   31:16 frame count, 9 fan controller NACKed, 8 init NACKed, 7 init
//                                               done, 6:4 scale, 3 accepted,
//                                               2 idle, 1 sticky read error, 0 sticky underrun (the inputs below;
//                                               a 1 written to bit 1 or 0 clears it, a new event the same cycle wins)
//   10    HDMI_ST  R                            st_hdmi: de25_hdmi_out's readback and walk status (its lw_stat)
//   11-15                          0            read 0, stores ignored; the rest of the page reads 0 likewise
// Stores take their byte enables. Reads are combinational on raddr (the firewall's register bus needs the word in
// the cycle), stores take effect on the clock edge that sees write.

module de25_fb_regs
(
`ifdef MISTER_DE25_PROBE
	input  wire [159:0] st_probe,  // bench: words 11 to 15, low word first (on clk)
	output wire   [7:0] probe_ctl, // bench: word 11's stored byte 0, reset 0
	input  wire [191:0] st_vbp,    // bench: words 16 to 21, low word first (on clk)
	output reg          vbp_clr,   // bench: a store to word 16 changes it
	input  wire  [31:0] st_up,     // bench: word 22, pll_up's lock history (0 without MISTER_DE25_UP)
`endif
	input  wire        clk,          // clk_lw
	input  wire        rst,          // synchronous to clk: the window domain's reset (rst_lw)

	input  wire [20:0] raddr,        // the register bus (only the word index within the page is decoded here)
	output reg  [31:0] rdata,
	input  wire [20:0] waddr,
	input  wire        write,        // a store to this page (the decode is the caller's)
	input  wire [31:0] wdata,
	input  wire  [3:0] be,

	output wire        fb_show,      // CTRL bit 0
	output wire [39:0] fb_base,      // BASE_HI:BASE_LO, 256-byte aligned
	output wire [11:0] fb_width,
	output wire [11:0] fb_height,
	output wire [15:0] fb_stride,    // 256-byte aligned

	input  wire [15:0] st_frames,    // STATUS 31:16
	input  wire        st_fan_nack,  // 9
	input  wire        st_nack,      // 8
	input  wire        st_done,      // 7
	input  wire  [2:0] st_scale,     // 6:4
	input  wire        st_accepted,  // 3
	input  wire        st_idle,      // 2
	input  wire        ev_rd_err,    // a pulse: sets the sticky bit 1
	input  wire        ev_underrun,  // a pulse: sets the sticky bit 0

	output wire  [7:0] hdmi_ba,      // HDMI_CTL 7:0
	output reg         hdmi_rewalk,  // one cycle: a store of 1 to HDMI_CTL bit 16
	output wire        hdmi_no_int,  // HDMI_CTL bit 17
	output wire        hdmi_no_poll, // HDMI_CTL bit 18
	input  wire [31:0] st_hdmi       // HDMI_ST
);

localparam [31:0] MAGIC   = 32'hDE25FB5A;
localparam [31:0] VERSION = 32'd3;

reg        ctrl_q;
reg [23:0] base_lo_q;    // address bits 31:8
reg  [7:0] base_hi_q;    // address bits 39:32
reg [11:0] width_q;
reg [11:0] height_q;
reg  [7:0] stride_q;     // stride bits 15:8
reg  [1:0] sticky_q;     // {read error, underrun}
reg  [7:0] hba_q;        // HDMI_CTL 7:0
reg  [1:0] hmode_q;      // HDMI_CTL 18:17
`ifdef MISTER_DE25_PROBE
reg  [7:0] pctl_q;
assign probe_ctl = pctl_q;
`endif

wire [3:0] wword = waddr[5:2];
wire       wtop  = (waddr[11:6] == 6'd0);   // the sixteen words; the rest of the page ignores stores
wire [1:0] w1c   = (write && wtop && wword == 4'd9 && be[0]) ? wdata[1:0] : 2'b00;

always @(posedge clk) begin
	if (rst) begin
		ctrl_q    <= 1'b0;
		base_lo_q <= 24'hA0_0010;   // 0xA0001000
		base_hi_q <= 8'd0;
		width_q   <= 12'd640;
		height_q  <= 12'd480;
		stride_q  <= 8'd10;         // 2560
		sticky_q  <= 2'b00;
		hba_q     <= 8'h60;
		hmode_q   <= 2'b00;
		hdmi_rewalk <= 1'b0;
`ifdef MISTER_DE25_PROBE
		pctl_q    <= 8'd0;
		vbp_clr   <= 1'b0;
`endif
	end
	else begin
		hdmi_rewalk <= write && wtop && wword == 4'd8 && be[2] && wdata[16];
`ifdef MISTER_DE25_PROBE
		if (write && waddr[11:2] == 10'd16) vbp_clr <= ~vbp_clr;
`endif
		if (write && wtop) case (wword)
			4'd2: if (be[0]) ctrl_q <= wdata[0];
			4'd3: begin
				if (be[1]) base_lo_q[7:0]   <= wdata[15:8];
				if (be[2]) base_lo_q[15:8]  <= wdata[23:16];
				if (be[3]) base_lo_q[23:16] <= wdata[31:24];
			end
			4'd4: if (be[0]) base_hi_q <= wdata[7:0];
			4'd5: begin
				if (be[0]) width_q[7:0]  <= wdata[7:0];
				if (be[1]) width_q[11:8] <= wdata[11:8];
			end
			4'd6: begin
				if (be[0]) height_q[7:0]  <= wdata[7:0];
				if (be[1]) height_q[11:8] <= wdata[11:8];
			end
			4'd7: if (be[1]) stride_q <= wdata[15:8];
			4'd8: begin
				if (be[0]) hba_q <= wdata[7:0];
				if (be[2]) hmode_q <= wdata[18:17];
			end
`ifdef MISTER_DE25_PROBE
			4'd11: if (be[0]) pctl_q <= wdata[7:0];
`endif
			default: ;
		endcase
		// write 1 to clear, and an event in the same cycle wins
		sticky_q <= (sticky_q & ~w1c) | {ev_rd_err, ev_underrun};
	end
end

always @(*) begin
	rdata = 32'd0;
	if (raddr[11:6] == 6'd0) case (raddr[5:2])
		4'd0: rdata = MAGIC;
		4'd1: rdata = VERSION;
		4'd2: rdata = {31'd0, ctrl_q};
		4'd3: rdata = {base_lo_q, 8'd0};
		4'd4: rdata = {24'd0, base_hi_q};
		4'd5: rdata = {20'd0, width_q};
		4'd6: rdata = {20'd0, height_q};
		4'd7: rdata = {16'd0, stride_q, 8'd0};
		4'd8: rdata = {13'd0, hmode_q, 9'd0, hba_q};
		4'd9: rdata = {st_frames, 6'd0, st_fan_nack, st_nack, st_done, st_scale, st_accepted, st_idle, sticky_q};
		4'd10: rdata = st_hdmi;
`ifdef MISTER_DE25_PROBE
		4'd11: rdata = st_probe[31:0];
		4'd12: rdata = st_probe[63:32];
		4'd13: rdata = st_probe[95:64];
		4'd14: rdata = st_probe[127:96];
		4'd15: rdata = st_probe[159:128];
`endif
		default: rdata = 32'd0;
	endcase
`ifdef MISTER_DE25_PROBE
	else if (raddr[11:4] == 8'd4) rdata = st_vbp[{raddr[3:2], 5'd0} +: 32];
	else if (raddr[11:3] == 9'd10) rdata = raddr[2] ? st_vbp[191:160] : st_vbp[159:128];
	else if (raddr[11:2] == 10'd22) rdata = st_up;
`endif
end

assign fb_show   = ctrl_q;
assign fb_base   = {base_hi_q, base_lo_q, 8'd0};
assign fb_width  = width_q;
assign fb_height = height_q;
assign fb_stride = {stride_q, 8'd0};
assign hdmi_ba   = hba_q;
assign hdmi_no_int  = hmode_q[0];
assign hdmi_no_poll = hmode_q[1];

wire unused_ok = &{1'b0, raddr[20:12], raddr[1:0], waddr[20:12], waddr[1:0], wdata[31:19] & 13'd0};

endmodule

`default_nettype wire
