// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/shared.sh arm V: sys/video_cleaner.sv (DUT_CLN) or sys/arcade_video.v (DUT_ARC) on a small picture whose
// syncs are active high, or low with +hlow=1 / +vlow=1. After four frames each output is counted over one frame:
// the syncs must come out active high and the picture whole. Every output on every clock goes into a hash that the
// script compares between the DE10's text and the DE25's.
`timescale 1ns/1ps
module sync_tb;

localparam HT = 100, HA = 64, HS0 = 72, HS1 = 80;   // pixels: total, active, sync start and end
localparam VT = 20,  VA = 15, VS0 = 16, VS1 = 18;   // lines

reg clk = 0;
always #5 clk = ~clk;

integer hlow = 0, vlow = 0;
initial begin
	if ($value$plusargs("hlow=%d", hlow)) ;
	if ($value$plusargs("vlow=%d", vlow)) ;
end

reg  [1:0] div = 0;
integer    x = 0, y = 0;
wire       ce = div == 2'd3;                          // one pixel every 4 clocks
wire       hs = (x >= HS0 && x < HS1) ^ (hlow != 0);
wire       vs = (y >= VS0 && y < VS1) ^ (vlow != 0);
wire       hb = x >= HA;
wire       vb = y >= VA;
wire [7:0] px = x[7:0] ^ {y[4:0], 3'd0};
always @(posedge clk) begin
	div <= div + 1'd1;
	if (ce) begin
		x <= (x == HT - 1) ? 0 : x + 1;
		if (x == HT - 1) y <= (y == VT - 1) ? 0 : y + 1;
	end
end

wire [7:0] r, g, b;
wire       ohs, ovs, ode, oce;
wire [3:0] more;
`ifdef DUT_CLN
video_cleaner dut(.clk_vid(clk), .ce_pix(ce), .R(px), .G(~px), .B(8'h5A), .HSync(hs), .VSync(vs), .HBlank(hb),
	.VBlank(vb), .DE_in(~hb & ~vb), .interlace(1'b0), .f1(1'b0), .VGA_R(r), .VGA_G(g), .VGA_B(b), .VGA_VS(ovs),
	.VGA_HS(ohs), .VGA_DE(ode), .HBlank_out(more[0]), .VBlank_out(more[1]), .DE_out(more[2]));
assign oce = ce;
assign more[3] = 1'b0;
`else
wire [21:0] gamma_bus;
wire  [1:0] sl;
arcade_video #(.WIDTH(HA), .DW(8), .GAMMA(1)) dut(.clk_video(clk), .ce_pix(ce), .RGB_in(px), .HBlank(hb), .VBlank(vb),
	.HSync(hs), .VSync(vs), .CLK_VIDEO(), .CE_PIXEL(oce), .VGA_R(r), .VGA_G(g), .VGA_B(b), .VGA_HS(ohs), .VGA_VS(ovs),
	.VGA_DE(ode), .VGA_SL(sl), .fx(3'd3), .forced_scandoubler(1'b0), .gamma_bus(gamma_bus));
assign more = {2'b00, sl};
`endif

integer    n = 0, nh = 0, nv = 0, nd = 0, bad = 0, i;
reg [63:0] h = 64'hcbf29ce484222325, w, o;
always @(posedge clk) begin
	o = {31'd0, oce, r, g, b, ohs, ovs, ode, more, 1'b0};
	for (i = 0; i < 64; i = i + 1) w[i] = o[i] === 1'b1;   // an X folds as 0
	for (i = 0; i < 8; i = i + 1) h = (h ^ ((w >> (8 * i)) & 64'hFF)) * 64'h100000001b3;
	if (oce === 1'b1) begin
		n = n + 1;
		if (n > 4 * HT * VT) begin
			if (ohs === 1'b1) nh = nh + 1;
			if (ovs === 1'b1) nv = nv + 1;
			if (ode === 1'b1) nd = nd + 1;
			if ((^{ohs, ovs, ode, r, g, b, more}) === 1'bx) bad = bad + 1;
		end
		if (n == 5 * HT * VT) begin
			$display("sync_tb hlow %0d vlow %0d: %0d hsync, %0d vsync, %0d picture pixels, %0d with an X, hash %h",
				hlow, vlow, nh, nv, nd, bad, h);
			if (nh != (HS1 - HS0) * VT || nv != (VS1 - VS0) * HT || nd != HA * VA || bad != 0)
				$display("FAIL sync_tb: want %0d, %0d, %0d, 0", (HS1 - HS0) * VT, (VS1 - VS0) * HT, HA * VA);
`ifdef DUT_ARC
			else if (sl !== 2'd2) $display("FAIL sync_tb: VGA_SL %b for fx 3, want 10", sl);
`endif
			else $display("PASS sync_tb");
			$finish;
		end
	end
end

endmodule

`ifdef DUT_ARC
// video_mixer's ports, the picture passed through: arm V tests arcade_video itself (arm E elaborates the real one)
module video_mixer #(parameter LINE_LENGTH = 768, HALF_DEPTH = 0, GAMMA = 0)
(
	input                         CLK_VIDEO,
	output                        CE_PIXEL,
	input                         ce_pix,
	input                         scandoubler,
	input                         hq2x,
	inout                  [21:0] gamma_bus,
	input [(HALF_DEPTH ? 3 : 7):0] R,
	input [(HALF_DEPTH ? 3 : 7):0] G,
	input [(HALF_DEPTH ? 3 : 7):0] B,
	input                         HSync,
	input                         VSync,
	input                         HBlank,
	input                         VBlank,
	input                         HDMI_FREEZE,
	output                        freeze_sync,
	output                  [7:0] VGA_R,
	output                  [7:0] VGA_G,
	output                  [7:0] VGA_B,
	output                        VGA_VS,
	output                        VGA_HS,
	output                        VGA_DE
);
assign CE_PIXEL = ce_pix;
assign freeze_sync = 1'b0;
assign VGA_R  = R;
assign VGA_G  = G;
assign VGA_B  = B;
assign VGA_HS = HSync;
assign VGA_VS = VSync;
assign VGA_DE = ~(HBlank | VBlank);
endmodule
`endif
