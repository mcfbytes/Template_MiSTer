// SPDX-License-Identifier: GPL-3.0-or-later
// de25_genlock around the real scaler (sys/ascal.vhd's GHDL netlist), 640x480 out, 256x224 in, a plain Avalon memory.
// sweep_model.sv must equal ascal's sweep on every clock; with one buffer every output frame is one whole input frame.
`timescale 1ns/1ps
module ascal_gl_tb(input wire clk);
localparam real R = 262.0 * 341 * 60.05 / (800.0 * 525 * 59.95);   // the input's pixel clock over the output's
reg     rst = 1, en = 0, i_clk = 0, lclk = 0, rn = 0;
real    acc = 0.0;
integer dv = 0;
always @(posedge clk) begin
	acc = acc + R * 2.0; if (acc >= 1.0) begin acc = acc - 1.0; i_clk <= ~i_clk; end
	dv <= dv + 1; if (dv[4:0] == 0) lclk <= ~lclk;
end
// the picture: red the frame's number, green the line
integer hx = 0, vy = 0;
reg [7:0] fid = 1, i_r = 0, i_g = 0;
reg i_hs = 0, i_vs = 0, i_de = 0;
always @(posedge i_clk) begin
	i_de <= hx < 256 && vy >= 16 && vy < 240; i_hs <= hx >= 270 && hx < 290; i_vs <= vy < 3;
	i_r <= fid; i_g <= 8'(vy - 16);
	if (hx == 340) begin hx <= 0; if (vy == 261) begin vy <= 0; fid <= fid == 255 ? 1 : fid + 1; end else vy <= vy + 1; end
	else hx <= hx + 1;
end
wire [11:0] ht, hss, hse;
wire        lock, hs, vs, de, m_hs, m_vs, m_de, m_vss;
wire [118:0] stat;
wire [15:0] ll;
wire [7:0]  o_r, o_g, o_b;
de25_genlock dut(.clk(clk), .rst(rst), .en(en), .step(7'd0), .vrr(1'b0),
	.mode({12'd33, 12'd2, 12'd10, 12'd480, 12'd48, 12'd96, 12'd16, 12'd640}), .i_clk(i_clk), .lltune(ll), .o_vs(vs), .o_de(de),
	.htotal(ht), .hsstart(hss), .hsend(hse), .lock_lwx(lock), .lclk(lclk), .stat(stat));
reg         sw_ld = 0;
sweep_model sw(.clk(clk), .ce(1'b1), .load(sw_ld), .l_d({sc.o_hcpt + 12'd1, sc.o_vcpt, sc.o_vcpt_pre, sc.o_vcpt_pre2, sc.o_vcpt_pre3}), .htotal(ht), .hsstart(hss), .hsend(hse), .hdisp(12'd640), .vtotal(12'd525), .vsstart(12'd490),
	.vsend(12'd492), .vdisp(12'd480), .vmin(12'd0), .vmax(12'd479), .hs(m_hs), .vs(m_vs), .de(m_de), .vss(m_vss), .hcpt(), .vcpt());
wire [27:0] aa; wire [7:0] abc; wire ard, awr; wire [127:0] awd; wire [15:0] abe;
reg         rv = 0; reg [127:0] rd = 0;
ascal sc(.i_r(i_r), .i_g(i_g), .i_b(8'd77), .i_hs(i_hs), .i_vs(i_vs), .i_fl(1'b0), .i_de(i_de), .i_ce(1'b1), .i_clk(i_clk),
	.o_ce(1'b1), .o_clk(clk), .o_border(24'd0), .o_fb_ena(1'b0), .o_fb_hsize(12'd0), .o_fb_vsize(12'd0), .o_fb_format(6'd0),
	.o_fb_base(32'd0), .o_fb_stride(14'd0), .pal1_clk(1'b0), .pal1_dw(48'd0), .pal1_a(7'd0), .pal1_wr(1'b0), .pal_n(1'b0),
	.pal2_clk(1'b0), .pal2_dw(24'd0), .pal2_a(8'd0), .pal2_wr(1'b0), .iauto(1'b1), .himin(12'd0), .himax(12'd0), .vimin(12'd0),
	.vimax(12'd0), .run(1'b1), .freeze(1'b0), .mode({1'b0, ~lock, 3'b000}), .bob_deint(1'b0), .htotal(ht), .hsstart(hss), .hsend(hse),
	.hdisp(12'd640), .hmin(12'd0), .hmax(12'd639), .vtotal(12'd525), .vsstart(12'd490), .vsend(12'd492), .vdisp(12'd480),
	.vmin(12'd0), .vmax(12'd479), .vrr(1'b0), .vrrmax(12'd0), .swblack(1'b0), .format(2'b01), .poly_clk(clk), .poly_dw(10'd0),
	.poly_a(12'd0), .poly_wr(1'b0), .avl_clk(clk), .avl_waitrequest(1'b0), .avl_readdata(rd), .avl_readdatavalid(rv), .reset_na(rn),
	.o_r(o_r), .o_g(o_g), .o_b(o_b), .o_hs(hs), .o_vs(vs), .o_de(de), .o_vbl(), .o_brd(), .pal1_dr(), .pal2_dr(), .o_lltune(ll),
	.i_hdmax(), .i_vdmax(), .avl_burstcount(abc), .avl_writedata(awd), .avl_address(aa), .avl_write(awr), .avl_read(ard),
	.avl_byteenable(abe));
// the memory: words from 20 clocks after the command, in order
reg [127:0] mem [0:(1 << 21) - 1];     // three buffers of 8 MB, 16-byte words
longint unsigned now = 0, qt[$]; reg [27:0] qa[$]; integer qn[$], rb = 0, wl = 0; reg [27:0] wa;
always @(posedge clk) begin
	now <= now + 1; rv <= 0;
	if (ard) begin qt.push_back(now + 20); qa.push_back(aa); qn.push_back(int'(abc)); end
	if (awr) begin
		if (wl == 0) begin wa = aa; wl = int'(abc); end
		for (int k = 0; k < 16; k++) if (abe[k]) mem[wa[20:0]][k*8 +: 8] <= awd[k*8 +: 8];
		wa = wa + 1; wl = wl - 1;
	end
	if (qt.size() > 0 && qt[0] <= now) begin
		rv <= 1; rd <= mem[21'(qa[0] + 28'(rb))]; rb = rb + 1;
		if (rb == qn[0]) begin rb = 0; void'(qt.pop_front()); void'(qa.pop_front()); void'(qn.pop_front()); end
	end
end

integer fails = 0, nof = 0, since = -1, mix = 0, nmix = 0, nskip = 0, sweep = 0, nlk = 0, dsum = 0, dn = 0, dmax = -999, dmin = 999;
reg     cmp = 0, vs_q = 0, de_q = 0;
reg [7:0] f0 = 0, fl = 0;
integer px = 0, py = 0;
always @(posedge clk) begin
	vs_q <= vs; de_q <= de;
	if (cmp && {hs, vs, de, ll[4]} != {m_hs, m_vs, m_de, m_vss}) sweep = sweep + 1;   // from frame 1 on
	if (de) begin
		if (px == 320) begin
			if (py == 0) f0 = o_r; else if (o_r != f0) mix = mix + 1;
			if (since > 3) begin   // the input's line now, in output frames' terms, less the line shown
				automatic integer d = (vy - 16) - int'(o_g) + (o_r == fid ? 0 : 262);
				dsum = dsum + d; dn = dn + 1; if (d > dmax) dmax = d; if (d < dmin) dmin = d;
			end
		end
		px = px + 1;
	end
	if (!de && de_q) begin px = 0; py = py + 1; end
	if (vs && !vs_q) begin
		nof = nof + 1; py = 0;
		if (since > 3) begin
			nlk = nlk + 1; if (mix != 0) nmix = nmix + 1;
			if (f0 != (fl == 255 ? 8'd1 : fl + 1'd1)) nskip = nskip + 1;
		end
		since = lock ? since + 1 : -1; fl = f0; mix = 0;
	end
end
task ck(input bit c, input string w); if (!c) begin fails++; $display("  FAIL ascal_gl: %s", w); end endtask
initial begin
	repeat (300) @(posedge clk); rst = 0; rn = 1; wait (nof == 2); @(posedge clk) sw_ld <= 1; @(posedge clk) sw_ld <= 0;
	repeat (20) @(posedge clk); cmp = 1; wait (nof == 3); en = 1;
	wait (nlk == 40 || nof == 400);
	ck(nlk == 40, $sformatf("locked (state %0d)", stat[2:0]));
	ck(sweep == 0, $sformatf("sweep_model equals ascal's sweep (%0d clocks differ)", sweep));
	ck(nmix == 0, $sformatf("one buffer: every output frame one input frame (%0d of %0d torn)", nmix, nlk));
	ck(nskip == 0, $sformatf("one buffer: each input frame shown once (%0d skips)", nskip));
	$display("  ascal: locked at frame %0d; a line is shown %0d to %0d input lines after it came in, %0.1f on average", nof - 44, dmin, dmax, real'(dsum) / dn);
	if (fails == 0) $display("PASS ascal_gl_tb: %0d frames with one buffer", nlk); else $display("FAIL ascal_gl_tb");
	$finish;
end
endmodule
