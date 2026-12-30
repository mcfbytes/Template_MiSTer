// SPDX-License-Identifier: GPL-3.0-or-later
// de25_genlock at full scale on ascal's sweep (sweep_model.sv): each scenario is one +sc=NAME run (tb/de25/genlock.sh).
// Always on: lines a frame, visible lines' length, sync and back porch, front porch, the lock against the true phase.
`timescale 1ns/1ps
module genlock_tb(input wire clk);   // main.cpp's clock: a delay loop here is ten times slower
string  sc;
integer W, HFP, HS, HBP, H, VFP, VS, VBP;
real    pt, itb;                       // the pixel clock's period, the input's pixel period, ns
integer ilt, ilines, iact, inter;      // the input: pixels a line, lines a frame (or field), image lines, interlaced
integer vmin, vmax;
reg     vrr = 0, en = 0, rst = 1, istop = 0;
reg [6:0] step = 0;
reg     i_clk = 0, lclk = 0;
// the input's clock is a phase accumulator on it, exact to a double's precision
real    acc = 0.0;
integer ldv = 0;
always @(posedge clk) begin
	if (!istop) acc = acc + pt / itb * 2.0;
	if (acc >= 1.0) begin acc = acc - 1.0; i_clk <= ~i_clk; end
	ldv <= ldv == 63 ? 0 : ldv + 1; if (ldv == 63) lclk <= ~lclk;
end

wire [11:0] ht0 = 12'(W + HFP + HS + HBP), vt0 = 12'(H + VFP + VS + VBP);
wire [11:0] ht, hss, hse, hcpt, vcpt;
wire        hs, vs, de, vss, lock;
wire [118:0] stat;
sweep_model sw(.clk(clk), .ce(1'b1), .load(1'b0), .l_d(60'd0), .htotal(ht), .hsstart(hss), .hsend(hse), .hdisp(12'(W)), .vtotal(vt0), .vsstart(12'(H + VFP)),
	.vsend(12'(H + VFP + VS)), .vdisp(12'(H)), .vmin(12'(vmin)), .vmax(12'(vmax)), .hs(hs), .vs(vs), .de(de), .vss(vss), .hcpt(hcpt), .vcpt(vcpt));
reg i_vss = 0, i_de = 0;
de25_genlock dut(.clk(clk), .rst(rst), .en(en), .step(step), .vrr(vrr),
	.mode({12'(VBP), 12'(VS), 12'(VFP), 12'(H), 12'(HBP), 12'(HS), 12'(HFP), 12'(W)}), .i_clk(i_clk),
	.lltune({8'd0, 2'b00, 1'b1, vss, 2'b00, i_de, i_vss}), .o_vs(vs), .o_de(de), .htotal(ht), .hsstart(hss), .hsend(hse),
	.lock_lwx(lock), .lclk(lclk), .stat(stat));
wire [2:0] st = stat[2:0]; wire [3:0] why = stat[6:3];

integer fails = 0, checks = 0;
task check(input bit c, input string w);
	checks++;
	if (!c) begin fails++; if (fails < 20) $display("  FAIL %s: %s (frame %0d)", sc, w, nof); end
endtask

// ---- the input: a field is ilines lines, one more on every second field when interlaced
integer ix = 0, iy = 0, fld = 0;
integer nif = 0;
always @(posedge i_clk) begin
	if (ix == ilt - 1) begin
		ix <= 0;
		if (iy == ilines - 1 + (inter != 0 && fld == 1 ? 1 : 0)) begin iy <= 0; fld <= 1 - fld; nif++; end
		else iy <= iy + 1;
	end
	else ix <= ix + 1;
	i_vss <= iy >= 16 && iy < 16 + iact;
	i_de  <= ix >= 40 && ix < ilt - 20 && iy >= 16 && iy < 16 + iact;
end

// ---- the output's shape
integer llen = 0, hsn = 0, hsw = 0, bp = 0, vis = 0, nvis = 0, vischg = 0, minfp = 9999, blkmin, blkmax, blk_d = 0, blk_p = 0, nof = 0;
integer maxt = 0, maxa = 0;
reg     hs_q = 0, vs_q = 0, lk_q = 0, settled = 0;
integer q_lo = 0, q_hi = 0;
reg [11:0] h_q = 0;
bit     run = 0;                       // the shape is judged (off across a mode change)
always @(posedge clk) begin
	hs_q <= hs; vs_q <= vs; h_q <= hcpt; lk_q <= lock;
	if (hcpt == 0 && h_q != 0) begin   // the line that ended: llen pixels
		automatic integer v = vcpt == 0 ? int'(vt0) - 1 : int'(vcpt) - 1;
		if (run) begin
			if (v < H) begin
				if (nvis > 0 && llen != vis) begin
					vischg++;
					check(!lock && !lk_q, $sformatf("a visible line changed from %0d to %0d while locked", vis, llen));
				end
				vis = llen; nvis++;
			end
			else begin
				if (v == H) begin q_lo = llen; q_hi = llen; end
				if (llen < q_lo) q_lo = llen;
				if (llen > q_hi) q_hi = llen;
				if (llen - vis > maxt && lock) maxt = llen - vis;
				if (vis - llen > maxt && lock) maxt = vis - llen;
				if (!lock && en) begin if (llen - vis > maxa) maxa = llen - vis; if (vis - llen > maxa) maxa = vis - llen; end
				blk_d = blk_d + llen - vis;
				if (v == int'(vt0) - 1) begin
					if (nvis >= H) check(q_hi - q_lo <= 1, $sformatf("blanking lines of %0d to %0d pixels in one frame", q_lo, q_hi));
					blk_p = blk_d; blk_d = 0;
				end
			end
		end
		llen = 1;
	end
	else llen = llen + 1;
	if (hs && !hs_q) begin hsn++; hsw = 0; end
	if (hs) hsw++;
	if (!hs && hs_q && run) check(hsw == HS, $sformatf("HS %0d pixels", hsw));
	// ascal's own output: from HS's end to DE's start is the back porch; DE's end to HS the front porch
	if (de) begin if (bp > 0 && run) check(bp == HBP, $sformatf("back porch %0d", bp)); bp = 0; end
	else if (hs) bp = 0; else if (!hs && (bp > 0 || hs_q)) bp++;
	if (int'(ht) - W - HS - HBP < minfp && run) minfp = int'(ht) - W - HS - HBP;
	if (vs && !vs_q) begin
		if (run && nof > 0) check(hsn == int'(vt0), $sformatf("%0d lines in a frame, not %0d", hsn, vt0));
		hsn = 0; nof++;
		if ($test$plusargs("trace")) $display("  frame %0d st %0d why %0d lock %0d ht %0d q %0d s %0d e %0d p2 %0d true %0d", nof, st, why, lock, vis, $signed(stat[18:9]), stat[30:19], $signed(stat[102:79]), stat[78:55], err);
	end
end

// ---- the true phase: each output window edge against the delayed input edge of the parity the loop took
wire iw = dut.iv_s;
reg  iw_q = 0, vss_q = 0, par = 0;
longint cyc = 0, c_or = 0, c_of = 0, c_ir = 0;
integer osz = 0, isz = 0, err = 0, nbad = 0, maxbad = 0, serr = 0;
bit  al;
task score(input longint a);
	automatic integer f = int'(vt0) * int'(vis) + blk_p, x = int'(a);
	x = x % f; if (x > f / 2) x = x - f;
	err = x;
	if (lock) begin
		nbad = (x > vis + 8 || x < -vis - 8) ? nbad + 1 : 0;
		if (nbad > maxbad) maxbad = nbad;
		check(nbad < 2, $sformatf("one buffer with the phase %0d pixels off", x));
		if (settled && (x > serr || -x > serr)) serr = x < 0 ? -x : x;
	end
	else nbad = 0;
endtask
always @(posedge clk) begin
	cyc++; iw_q <= iw; vss_q <= vss;
	if (vss && !vss_q) c_or = cyc;
	if (!vss && vss_q) begin c_of = cyc; osz = int'(cyc - c_or); end
	if (iw && !iw_q) begin
		c_ir = cyc; par <= dut.itog; al = osz >= isz;
		if (!dut.itog && al && en) score(cyc - c_or);
	end
	if (!iw && iw_q) begin isz = int'(cyc - c_ir); if (!par && !al && en) score(cyc - c_of); end
end

task ofr(input integer n); integer n0; n0 = nof; wait (nof >= n0 + n); endtask
integer t0, took;
task lock_in(input integer lim, input string w);
	t0 = nof; settled = 0;
	while (!lock && nof < t0 + lim) @(nof or lock);
	took = nof - t0;
	check(lock, $sformatf("%s: locked within %0d frames (state %0d, why %0d, e %0d)", w, lim, st, why, $signed(stat[102:79])));
	$display("  %s %s: locked after %0d frames = %0.2f s, phase %0d px", sc, w, took, took * real'(vt0) * real'(vis) * pt / 1e9, err);
endtask
task hold(input integer n, input string w);
	integer a, b; ofr(24); settled = 1; serr = 0; maxt = 0; a = nof; b = nif; ofr(n);
	check(lock, {w, ": still locked"});
	check(serr <= 24, $sformatf("%s: the phase within 24 px once settled (%0d)", w, serr));
	check((nof - a) - (nif - b) <= 1 && (nif - b) - (nof - a) <= 1, $sformatf("%s: %0d frames out, %0d in", w, nof - a, nif - b));
	$display("  %s %s: htotal %0d (the mode %0d), trims to %0d px a line, worst phase %0d px = %0.0f ns, front porch >= %0d",
	         sc, w, vis, ht0, maxt, serr, serr * pt, minfp);
	settled = 0;
endtask
task refused(input [3:0] y, input string w);
	ofr(30);
	check(st == 3'd2 && why == y && !lock && ht == ht0, $sformatf("%s: refused %0d, the mode's own lines (state %0d why %0d htotal %0d)", w, y, st, why, ht));
endtask
task setmode(input integer w, a, b, c, h, d, e, f, input real mhz);
	W = w; HFP = a; HS = b; HBP = c; H = h; VFP = d; VS = e; VBP = f; pt = 1000.0 / mhz; vmin = 0; vmax = h - 1;
endtask
// the core's frame rate, by its pixel clock; lines and image fixed
task vga; setmode(640, 16, 96, 48, 480, 10, 2, 33, 25.0); endtask
task core(input real hz, input integer lines, input integer act, input bit il);
	ilt = 200; ilines = lines; iact = act; inter = {31'd0, il};
	itb = 1e9 / (hz * ilt * (lines + (il ? 0.5 : 0.0)));
endtask
function automatic real mode_hz(); return 1e9 / (pt * (W + HFP + HS + HBP) * (H + VFP + VS + VBP)); endfunction
integer smax, phs;
initial begin
	@(posedge clk);
	if (!$value$plusargs("sc=%s", sc)) sc = "p60";
	setmode(1920, 88, 44, 148, 1080, 4, 5, 36, 148.5); core(60.0, 262, 224, 0);
	smax = 700;
	case (sc)
		"m1000": begin vga; core(mode_hz() * 0.999, 262, 224, 0); end
		"p1000": begin vga; core(mode_hz() * 1.001, 262, 224, 0); end
		"stop", "rate", "mode", "step", "ppm": begin vga; core(mode_hz() * 1.0002, 262, 224, 0); end
		"p60pal":core(49.92, 312, 270, 0);
		"p50":   begin setmode(1920, 528, 44, 148, 1080, 4, 5, 36, 148.5); core(49.9201, 312, 256, 0); end
		"p50i":  begin setmode(1920, 528, 44, 148, 1080, 4, 5, 36, 148.5); core(50.0, 312, 288, 1); end
		"p60i":  core(59.94, 262, 240, 1);
		"p60hi": core(61.4, 262, 224, 0);
		"p720":  begin setmode(1280, 110, 40, 220, 720, 5, 5, 20, 74.25); core(60.0988, 262, 224, 0); end
		"p480":  begin setmode(720, 16, 62, 60, 480, 9, 6, 30, 27.0); core(59.94, 262, 240, 1); end
		"p576":  begin setmode(720, 12, 64, 68, 576, 5, 5, 39, 27.0); core(50.03, 312, 288, 0); end
		"vga":   begin vga; core(59.7, 262, 224, 0); end
		"svga":  begin setmode(800, 40, 128, 88, 600, 1, 4, 23, 40.0); core(60.2, 262, 224, 0); end
		"xga":   begin setmode(1024, 24, 136, 160, 768, 3, 6, 29, 65.0); core(59.9, 262, 224, 0); end
		"sxga":  begin setmode(1280, 48, 112, 248, 1024, 1, 3, 38, 108.0); core(59.7, 262, 224, 0); end
		"rb":    begin setmode(1920, 48, 32, 80, 1080, 3, 5, 23, 138.5); core(59.8, 262, 224, 0); end
		"full":  core(59.9, 262, 254, 0);     // the core's image is the longer: the ends are aligned
		"box":   begin core(59.9, 262, 224, 0); vmin = 92; vmax = 987; end   // integer scaling: 896 lines
		"rf_fp": begin setmode(1920, 8, 44, 148, 1080, 4, 5, 36, 148.5); end
		"rf_nb": begin setmode(1920, 88, 44, 148, 1080, 1, 2, 3, 148.5); end
		"rf_rate": core(30.0, 262, 224, 0);
		"rf_fast": core(63.5, 262, 224, 0);
		"rf_vrr": begin vga; core(mode_hz() * 1.0002, 262, 224, 0); vrr = 1; end
		default: ;
	endcase
	repeat (400) @(posedge clk); rst = 0; ofr(2); run = 1;
	check(ht == ht0 && hss == 12'(W + HFP) && hse == 12'(W + HFP + HS), "off: the mode's own three words");
	// the start phase, by +ph=PERMILLE of a frame (450 is about the worst; 60 keeps the run short)
	if (!$value$plusargs("ph=%d", phs)) phs = 60;
	wait (vss); wait (!vss); @(posedge i_clk);
	ix = 0; iy = ((ilines * phs) / 1000) % ilines;
	ofr(1); check(!lock, "off: three buffers"); en = 1;
	case (sc)
		"rf_fp":   refused(4'd3, "a front porch of 8");
		"rf_nb":   refused(4'd2, "6 blanking lines");
		"rf_rate": refused(4'd4, "a 30 Hz core");
		"rf_fast": refused(4'd3, "a 63.5 Hz core");
		"rf_vrr":  begin refused(4'd1, "VRR"); vrr = 0; lock_in(smax, "VRR off"); vrr = 1; repeat (2500) @(posedge clk); check(!lock && ht == ht0, "VRR on: three buffers and the mode's lines within three lines"); end
		default: begin lock_in(smax, "start"); hold(60, "start"); end
	endcase
	case (sc)
		"stop": begin
			istop = 1; ofr(4); check(!lock, "core stopped: three buffers within 4 frames"); ofr(6); istop = 0;
			lock_in(smax, "restart"); hold(30, "restart");
		end
		"rate": begin
			vischg = 0; core(59.0, 262, 224, 0); ofr(6); check(!lock, "rate step 0.9 %: three buffers within 6 frames");
			lock_in(smax, "after the step"); hold(30, "after the step"); check(vischg == 1, $sformatf("one new htotal (%0d)", vischg));
			core(49.92, 312, 270, 0); ofr(6); check(!lock, "to PAL: three buffers within 6 frames");
			lock_in(smax, "PAL"); hold(30, "PAL");
			core(49.92 * 1.00002, 312, 270, 0); ofr(40); check(lock, "20 ppm of drift is followed");
		end
		"mode": begin
			run = 0; en = 0; repeat (300) @(posedge clk); check(!lock, "stopped: three buffers at once"); ofr(2); check(ht == ht0, "the mode's lines from the next frame");
			setmode(720, 12, 64, 68, 576, 5, 5, 39, 27.0); repeat (2500) @(posedge clk); check(ht == 12'd864, "the new mode's lines within three lines");
			core(50.03, 312, 288, 0); ofr(2); nvis = 0; run = 1; minfp = 9999; en = 1; lock_in(smax, "576p"); hold(30, "576p");
			// the timing words change under a running loop
			run = 0; setmode(800, 40, 128, 88, 600, 1, 4, 23, 40.0); repeat (300) @(posedge clk); check(!lock, "words changed: three buffers at once"); repeat (2500) @(posedge clk);
			check(!lock && ht == 12'd1056, "words changed while locked: three buffers, the new lines");
			core(60.2, 262, 224, 0); ofr(2); nvis = 0; run = 1; lock_in(smax, "svga"); hold(30, "svga");
		end
		"step": begin en = 0; ofr(2); step = 7'd8; @(posedge i_clk); iy = (iy + 236) % 262; ofr(1); en = 1; maxa = 0; lock_in(smax, "GEN_CTL step 8, a tenth of a frame"); check(maxa > 6 && maxa <= 12, $sformatf("trims of 8 and the remainder's 3 at most (%0d)", maxa)); end
		"ppm": begin   // drift in 20 ppm steps by 1000 ppm: htotal is taken again on the way, the lock comes back
			for (int k = 1; k <= 50; k++) begin itb = 1e9 / (mode_hz() * (1.0002 + k * 20e-6) * ilt * ilines); ofr(8); end
			if (!lock) lock_in(smax, "+1200 ppm"); hold(30, "+1200 ppm");
		end
		default: ;
	endcase
	check(minfp >= 8, $sformatf("the front porch never under 8 (%0d)", minfp));
	if (fails == 0) $display("PASS genlock_tb %s: %0d checks", sc, checks);
	else $display("FAIL genlock_tb %s: %0d of %0d checks failed", sc, fails, checks);
	$finish;
end
endmodule
