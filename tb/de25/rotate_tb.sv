// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/shared.sh arm R: sys/arcade_video.v's screen_rotate against a memory that takes one write every TW ns, as
// the board's DDR does (docs/DE25-DDR-LATENCY.md: 72 ns in order on DDRAM). Every pixel names its frame, line and
// column; after each frame the finished buffer must hold every pixel at the address the rotation gives it.
// VSync rises 2 pixels after the last one, so what still waits then must go to the old buffer.
// +w +h picture, +hb blank pixels a line, +ce clocks a pixel, +tw ns a write (0: never busy), +rnd=1 BUSY at random
// too, +mode 0 cw, 1 ccw, 2 flip, +ll=1 the two-buffer mode; +heavy=N: +tw holds for frames below N, then 0
// +wait=1: pixels must still wait in the queue at every VSync, or the case tests nothing (shared.sh's DE25 text only)
// +lose=1: the heavy frames must lose pixels and set wq_lost, and the frames after them must be whole again
`timescale 1ns/1ps
module rotate_tb;

localparam VB = 8;                      // blank lines
localparam FIRST = 4, LAST = 9;         // the frames checked (the module shows from the third VSync on)
localparam real PER = 10.416;           // CLK_VIDEO 96 MHz

integer w = 256, h = 32, hb = 128, ced = 8, mode = 0, tw = 0, rnd = 0, ll = 0, heavy = 0, lose = 0, must = 0, seed = 5;
initial begin
	if ($value$plusargs("w=%d", w)) ;
	if ($value$plusargs("h=%d", h)) ;
	if ($value$plusargs("hb=%d", hb)) ;
	if ($value$plusargs("ce=%d", ced)) ;
	if ($value$plusargs("mode=%d", mode)) ;
	if ($value$plusargs("tw=%d", tw)) ;
	if ($value$plusargs("rnd=%d", rnd)) ;
	if ($value$plusargs("ll=%d", ll)) ;
	if ($value$plusargs("heavy=%d", heavy)) ;
	if ($value$plusargs("lose=%d", lose)) ;
	if ($value$plusargs("wait=%d", must)) ;
	$display("rotate_tb w %0d h %0d hb %0d ce %0d tw %0d rnd %0d mode %0d ll %0d heavy %0d", w, h, hb, ced, tw, rnd,
		mode, ll, heavy);
end

reg clk = 0;
always #(PER / 2.0) clk = ~clk;

// the picture
integer    div = 0, x = 0, y = 0, f = 0;
wire       ce = div == 0;
wire       de = x < w && y < h;
wire       vs = (y == h - 1 && x >= w + 2) || y == h || y == h + 1;
wire       hs = x >= w + 8 && x < w + 24;
wire [23:0] rgb = {f[5:0], y[7:0], x[9:0]};
always @(posedge clk) begin
	div <= (div == ced - 1) ? 0 : div + 1;
	if (ce) begin
		x <= (x == w + hb - 1) ? 0 : x + 1;
		if (x == w + hb - 1) begin
			y <= (y == h + VB - 1) ? 0 : y + 1;
			if (y == h + VB - 1) f <= f + 1;
		end
	end
end
// the display's vertical blank: its own rate, 7 % off the picture's
integer vt = 0;
reg     fvbl = 0;
always @(posedge clk) begin
	vt   <= (vt >= (w + hb) * (h + VB) * ced * 107 / 100) ? 0 : vt + 1;
	fvbl <= vt < 2000;
end

wire        fb_en, d_clk, d_we, d_rd;
wire  [4:0] fb_fmt;
wire [11:0] fb_w, fb_h;
wire [31:0] fb_base;
wire [13:0] fb_stride;
wire  [7:0] d_bc, d_be;
wire [28:0] d_a;
wire [63:0] d_d;
reg         busy = 0;
screen_rotate dut(.CLK_VIDEO(clk), .CE_PIXEL(ce), .VGA_R(rgb[7:0]), .VGA_G(rgb[15:8]), .VGA_B(rgb[23:16]), .VGA_HS(hs),
	.VGA_VS(vs), .VGA_DE(de), .rotate_ccw(mode == 1), .no_rotate(mode == 2), .flip(mode == 2), .video_rotated(),
	.FB_EN(fb_en), .FB_FORMAT(fb_fmt), .FB_WIDTH(fb_w), .FB_HEIGHT(fb_h), .FB_BASE(fb_base), .FB_STRIDE(fb_stride),
	.FB_VBL(fvbl), .FB_LL(ll != 0), .DDRAM_CLK(d_clk), .DDRAM_BUSY(busy), .DDRAM_BURSTCNT(d_bc), .DDRAM_ADDR(d_a),
	.DDRAM_DIN(d_d), .DDRAM_BE(d_be), .DDRAM_WE(d_we), .DDRAM_RD(d_rd));

// the memory: 4 buffers of 2^17 pixels; a write is taken on a clock edge with BUSY low
reg [31:0]  mem [0:(1 << 19) - 1];
real        free_at = 0.0;
integer     errs = 0, taken = 0, k;
wire [18:0] ma = {d_a[21:20], d_a[15:0], 1'b0};
reg         was = 0;
reg [100:0] prev;
initial for (k = 0; k < (1 << 19); k = k + 1) mem[k] = 32'd0;
task automatic say(input [8*60-1:0] m); begin
	errs = errs + 1;
	if (errs <= 10) $display("FAIL rotate_tb: %0s (frame %0d, %0t)", m, f, $time);
end endtask
wire tw_on = tw != 0 && (heavy == 0 || f < heavy);
always @(posedge clk) begin
	if (d_we === 1'b1 && !busy) begin
		taken = taken + 1;
		if (d_a[28:22] !== 7'b0010010 || d_a[19:16] !== 4'd0 || d_bc !== 8'd1) say("a write outside the buffers");
		if (d_be === 8'h0F) mem[ma] = d_d[31:0];
		else if (d_be === 8'hF0) mem[ma + 1] = d_d[63:32];
		else say("byte enables");
		if (tw_on) free_at = $realtime + tw;
	end
	if (d_rd !== 1'b0) say("a read");
	// a write that found BUSY high stays as it is
	if (was && {d_we, d_a, d_d, d_be[7:1]} !== prev) say("a held write changed");
	was  <= d_we === 1'b1 && busy;
	prev <= {d_we, d_a, d_d, d_be[7:1]};
	busy <= ($realtime + PER) < free_at || (rnd != 0 && ($random(seed) & 3) == 0);
end

// the check: a finished buffer, read just before the next frame's first pixel
integer     cx, cy, st, at, miss, cur = 0, whole = 0, lossy = 0, left = 0;
reg  [23:0] want;
always @(posedge clk) if (ce) begin
	if (x == w / 2 && y == h / 2) cur = dut.i_fb;   // the buffer this frame is written to
`ifdef ROTATE_WQ
	if (x == w + 2 && y == h - 1 && f >= FIRST) begin   // VSync's edge
		left = (dut.wq_wp - dut.wq_rp) & 1023;
		if (must != 0 && left == 0) say("nothing waits at VSync: the case tests nothing");
	end
`endif
	if (x == w + hb - 1 && y == h + VB - 1 && f >= FIRST) begin
		miss = 0;
		st = (mode == 2) ? w : (h + 3) / 4 * 4;      // pixels from one buffer line to the next
		for (cy = 0; cy < h; cy = cy + 1) for (cx = 0; cx < w; cx = cx + 1) begin
			case (mode)
				0: at = cx * st + (h - 1 - cy);
				1: at = (w - 1 - cx) * st + cy;
				default: at = h * st - 1 - (cy * w + cx);
			endcase
			want = {f[5:0], cy[7:0], cx[9:0]};
			if (mem[cur * (1 << 17) + at] !== {8'd0, want}) miss = miss + 1;
		end
		if (miss == 0) whole = whole + 1; else lossy = lossy + 1;
		if (fb_en !== 1'b1 || fb_fmt !== 5'b00110 || fb_stride !== st * 4 || fb_base[31:25] !== 7'b0010010 ||
		    fb_w !== ((mode == 2) ? w : h) || fb_h !== ((mode == 2) ? h : w)) say("the framebuffer's description");
		if (ll == 0 && fb_base[24:23] === dut.i_fb) say("the shown buffer is the one being written");
		if (lose == 0 && miss != 0) begin
			$display("frame %0d: %0d of %0d pixels missing", f, miss, w * h);
			say("pixels missing");
		end
		if (lose != 0 && heavy != 0 && f > heavy && miss != 0) say("not whole after the load");
		if (f == LAST) begin
			if (lose != 0 && lossy == 0) say("the load lost nothing: the case tests nothing");
`ifdef ROTATE_WQ
			if ((dut.wq_lost !== 1'b0) != (lose != 0)) say("wq_lost is wrong");
`endif
			$display("rotate_tb: %0d frames whole, %0d not, %0d writes, %0d waiting at VSync, %0d errors", whole, lossy, taken,
				left, errs);
			if (errs == 0) $display("PASS rotate_tb"); else $display("FAIL rotate_tb: %0d errors", errs);
			$finish;
		end
	end
end

endmodule
