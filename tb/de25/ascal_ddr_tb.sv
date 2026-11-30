// SPDX-License-Identifier: GPL-3.0-or-later
// The real scaler against the real DDR bridge (FC2 item 8): sys/ascal.vhd, translated to a Verilog netlist by
// GHDL's synthesis (unedited: tb/de25/ascal_ddr.sh), on ddr_axi4's vbuf port, against an AXI4 slave that answers
// a fixed LAT clk_ddr cycles after each AR and each WLAST (data beats back to back, ready otherwise), as FB's
// arm T. Output 1920x1080p60 at 148.5 MHz; clk_ddr 100 MHz. A static input picture (or a static framebuffer), so
// the picture of every steady frame is the same whatever the latency: a frame that differs from the run at the
// smallest latency shows data that came late. Results, for the LAST frame (frame NFRAMES):
//   tb.txt: R <read bursts> <read words> W <write bursts> <write words> MBr <MB/s> MBw <MB/s>
//           INF <max read bursts in flight on Avalon> <max read words owed> BUSY <% of cycles a read is owed>
//           LAT <worst read burst, request to last word, clk> OOR <scaler accesses outside its range>
//   lines.txt: one hash per output line of the last frame (the shell script compares it with the reference)
// Parameters (plusargs): +lat=L +mode=M (ascal mode: bit 3 triple buffer, bit 2 polyphase) +fb=1 (framebuffer
// mode, XRGB8888 1920x1080 at CPU 0xA000_1000, every output pixel checked against it: BAD <lines> <first line>
// <pixels> in tb.txt) +inp=nes|hd (the core's input: 256x224 at NES timing, or 1920x1080p60) +full=1 (the NES
// picture across the whole 1920-pixel window) +nframes=N +badlines=N (print the first N wrong lines).
// The framebuffer is pre-loaded into the slave's memory (Verilator 5.020's exists() answered 1 for absent keys).
`timescale 1ns/1ps
`default_nettype none

module ascal_ddr_tb;

localparam [31:0] RAMBASE = 32'h1E00_0000, RAMSIZE = 32'h0080_0000;    // core byte addresses
localparam [31:0] FB_CPU  = 32'hA000_1000, FB_CORE = FB_CPU - 32'h8000_0000;
integer FB_W = 1920, FB_H = 1080, FB_STRIDE = 1920 * 4;   // +fbw= +fbh= +stride=

integer lat = 32, mode = 12, fb = 0, nframes = 3, hd = 0, full = 0;
reg [8*8-1:0] inp;

reg o_clk = 0, d_clk = 0, i_clk = 0;
integer i_half_ps = 46560, i_cediv = 2;
integer in_w = 256, in_h = 224, in_htot = 341, in_vtot = 262;
always #3.367 o_clk = ~o_clk;          // 148.5 MHz
always #5     d_clk = ~d_clk;          // 100 MHz
initial forever #(i_half_ps / 1000.0) i_clk = ~i_clk;

reg reset_na = 0, rst = 1;

// ---------------------------------------------------------------- the input picture, static
reg  [7:0] i_r = 0, i_g = 0, i_b = 0;
reg        i_hs = 0, i_vs = 0, i_de = 0, i_ce = 0;
integer hx = 0, vy = 0, cediv = 0;
always @(posedge i_clk) begin
	if (cediv == 0 && reset_na) begin
		i_ce <= 1;
		i_de <= hx < in_w && vy >= 8 && vy < 8 + in_h;
		i_hs <= hx >= in_w + 8 && hx < in_w + 24;
		i_vs <= vy < 3;
		if (hx < in_w && vy >= 8 && vy < 8 + in_h) begin
			i_r <= (hx * 37 + (vy - 8) * 11) % 256;
			i_g <= (hx * hx / 4 + (vy - 8) * 13) % 256;
			i_b <= (hx * (vy - 8) + hx * 3) % 256;
		end
		else begin i_r <= 0; i_g <= 0; i_b <= 0; end
		hx = hx + 1;
		if (hx == in_htot) begin hx = 0; vy = vy + 1; if (vy == in_vtot) vy = 0; end
	end
	else i_ce <= 0;
	cediv = (cediv + 1) % i_cediv;
end

// ---------------------------------------------------------------- polyphase coefficients (tb_ascal's sets 0, 1)
reg  [11:0] poly_a = 0;
reg   [9:0] poly_dw = 0;
reg         poly_wr = 0;
function automatic integer rdiv(input integer n, input integer d);
	integer a;
	begin a = 2 * n + d; rdiv = a >= 0 ? a / (2 * d) : -((-a + 2 * d - 1) / (2 * d)); end
endfunction
function automatic integer coef(input integer set, input integer p, input integer tap);
	integer c0, c1, c2, c3;
	begin
		if (set == 0) begin
			c0 = rdiv(-p*p*p + 512*p*p - 65536*p, 131072);
			c2 = rdiv(-3*p*p*p + 1024*p*p + 65536*p, 131072);
			c3 = rdiv(p*p*p - 256*p*p, 131072);
		end
		else begin c0 = 0; c2 = p; c3 = 0; end
		c1 = 256 - c0 - c2 - c3;
		coef = tap == 0 ? c0 : tap == 1 ? c1 : tap == 2 ? c2 : c3;
	end
endfunction
initial begin : loader
	integer s, ph, tp;
	@(posedge d_clk);
	for (s = 0; s < 2; s = s + 1)
		for (ph = 0; ph < 256; ph = ph + 1)
			for (tp = 0; tp < 4; tp = tp + 1) begin
				poly_a <= {s[1:0], ph[7:0], tp[1:0]}; poly_dw <= coef(s, ph, tp); poly_wr <= 1;
				@(posedge d_clk);
			end
	poly_wr <= 0;
end

// ---------------------------------------------------------------- the scaler
wire [7:0] o_r, o_g, o_b;
wire       o_hs, o_vs, o_de, o_vbl, o_brd;
wire [27:0] vbuf_address;
wire  [7:0] vbuf_burstcount;
wire        vbuf_waitrequest, vbuf_readdatavalid, vbuf_read, vbuf_write;   // the bridge's side
wire [127:0] vbuf_readdata, vbuf_writedata;
wire [15:0] vbuf_byteenable;
reg   [4:0] mode_s = 0;
// the output window: NES 4:3 (240..1679), the whole width (1080p input, +full), or the framebuffer 1:1, centred
reg  [11:0] w_hmin = 240, w_hmax = 1679, w_vmin = 0, w_vmax = 1079, fbw12 = 0, fbh12 = 0;
reg  [13:0] fbs14 = 0;

// +direct=1: ascal's Avalon port on a plain in-order Avalon memory (no bridge): never waits, each read burst's
// words back to back from LAT (+ jitter) cycles after its command, in order; the bridge sees nothing.
integer direct = 0, jit = 0;
wire        a_read, a_write;
reg         d_rvalid = 0;
reg [127:0] d_rdata = 0;
wire        a_wait   = direct ? 1'b0 : vbuf_waitrequest;
wire        a_rvalid = direct ? d_rvalid : vbuf_readdatavalid;
wire [127:0] a_rdata = direct ? d_rdata : vbuf_readdata;
assign vbuf_read  = direct ? 1'b0 : a_read;
assign vbuf_write = direct ? 1'b0 : a_write;

ascal dut_ascal
(
	.i_r(i_r), .i_g(i_g), .i_b(i_b), .i_hs(i_hs), .i_vs(i_vs), .i_fl(1'b0), .i_de(i_de), .i_ce(i_ce), .i_clk(i_clk),
	.o_ce(1'b1), .o_clk(o_clk), .o_border(24'd0),
	.o_fb_ena(fb[0]), .o_fb_hsize(fbw12), .o_fb_vsize(fbh12), .o_fb_format(6'b000110),
	.o_fb_base(FB_CORE), .o_fb_stride(fbs14),
	.pal1_clk(1'b0), .pal1_dw(48'd0), .pal1_a(7'd0), .pal1_wr(1'b0), .pal_n(1'b0),
	.pal2_clk(1'b0), .pal2_dw(24'd0), .pal2_a(8'd0), .pal2_wr(1'b0),
	.iauto(1'b1), .himin(12'd0), .himax(12'd0), .vimin(12'd0), .vimax(12'd0),
	.run(1'b1), .freeze(1'b0), .mode(mode_s), .bob_deint(1'b0),
	.htotal(12'd2200), .hsstart(12'd2008), .hsend(12'd2052), .hdisp(12'd1920),
	.hmin(w_hmin), .hmax(w_hmax),
	.vtotal(12'd1125), .vsstart(12'd1084), .vsend(12'd1089), .vdisp(12'd1080), .vmin(w_vmin), .vmax(w_vmax),
	.vrr(1'b0), .vrrmax(12'd0), .swblack(1'b0), .format(2'b01),
	.poly_clk(d_clk), .poly_dw(poly_dw), .poly_a(poly_a), .poly_wr(poly_wr),
	.avl_clk(d_clk), .avl_waitrequest(a_wait), .avl_readdata(a_rdata),
	.avl_readdatavalid(a_rvalid), .reset_na(reset_na),
	.o_r(o_r), .o_g(o_g), .o_b(o_b), .o_hs(o_hs), .o_vs(o_vs), .o_de(o_de), .o_vbl(o_vbl), .o_brd(o_brd),
	.pal1_dr(), .pal2_dr(), .o_lltune(), .i_hdmax(), .i_vdmax(),
	.avl_burstcount(vbuf_burstcount), .avl_writedata(vbuf_writedata), .avl_address(vbuf_address),
	.avl_write(a_write), .avl_read(a_read), .avl_byteenable(vbuf_byteenable)
);


// ---------------------------------------------------------------- the bridge (the build's parameters)
wire  [39:0] m_awaddr, m_araddr;
wire   [7:0] m_awlen, m_arlen;
wire         m_awvalid, m_arvalid, m_wvalid, m_wlast, m_bready, m_rready;
wire [255:0] m_wdata;
wire  [31:0] m_wstrb;
reg          m_bvalid = 0, m_rvalid = 0, m_rlast = 0;
reg  [255:0] m_rdata = 0;
wire         ddr_idle, ddr_rerr;
wire  [15:0] ddr_oob;

ddr_axi4 #(.RD_OUT(`TB_RD_OUT), .WR_OUT(`TB_WR_OUT), .MAXB(`TB_MAXB)) dut_ddr
(
	.clk(d_clk), .rst(rst), .run(1'b1), .idle(ddr_idle), .oob(ddr_oob), .rerr(ddr_rerr),
	.ram1_clk(d_clk), .rst_ram1(rst), .ram1_reset_req(1'b0), .ram1_address(29'd0), .ram1_burstcount(8'd0),
	.ram1_waitrequest(), .ram1_readdata(), .ram1_readdatavalid(), .ram1_read(1'b0), .ram1_writedata(64'd0),
	.ram1_byteenable(8'd0), .ram1_write(1'b0),
	.ram2_clk(d_clk), .rst_ram2(rst), .ram2_reset_req(1'b0), .ram2_address(29'd0), .ram2_burstcount(8'd0),
	.ram2_waitrequest(), .ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0),
	.ram2_byteenable(8'd0), .ram2_write(1'b0),
	.vbuf_reset_req(1'b0), .vbuf_address(vbuf_address), .vbuf_burstcount(vbuf_burstcount),
	.vbuf_waitrequest(vbuf_waitrequest), .vbuf_readdata(vbuf_readdata), .vbuf_readdatavalid(vbuf_readdatavalid),
	.vbuf_read(vbuf_read), .vbuf_writedata(vbuf_writedata), .vbuf_byteenable(vbuf_byteenable), .vbuf_write(vbuf_write),
	.m_awid(), .m_awaddr(m_awaddr), .m_awlen(m_awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(),
	.m_awprot(), .m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(m_awvalid), .m_awready(1'b1),
	.m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wlast(m_wlast), .m_wuser(), .m_wvalid(m_wvalid), .m_wready(1'b1),
	.m_bid(5'd0), .m_bresp(2'b00), .m_bvalid(m_bvalid), .m_bready(m_bready),
	.m_arid(), .m_araddr(m_araddr), .m_arlen(m_arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(),
	.m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(m_arvalid), .m_arready(1'b1),
	.m_rid(5'd0), .m_rdata(m_rdata), .m_rresp(2'b00), .m_rlast(m_rlast), .m_rvalid(m_rvalid), .m_rready(m_rready)
);

// ---------------------------------------------------------------- the AXI slave: LAT after AR / WLAST
reg [255:0] mem [bit [34:0]];
longint unsigned now = 0;
longint unsigned ar_t [$];
reg [34:0] ar_a [$];
integer ar_n [$];
longint unsigned b_t [$];
reg [34:0] aw_a [$];
integer wbeat = 0, rbeat = 0;

function automatic [255:0] fb_pix(input [34:0] beat);   // the framebuffer's content: 8 XRGB pixels a beat
	integer k;
	reg [31:0] off, x, y;
	begin
		for (k = 0; k < 8; k = k + 1) begin
			off = {beat, 5'd0} + k * 4 - (FB_CPU);
			y = off / FB_STRIDE; x = (off % FB_STRIDE) / 4;
			fb_pix[k*32 +: 32] = {8'h00, 8'((x * 7 + y * 3)), 8'((x ^ y)), 8'((x + y * 5))};
		end
	end
endfunction

always @(posedge d_clk) begin
	now <= now + 1;
	if (m_awvalid) aw_a.push_back(m_awaddr[39:5]);
	if (m_arvalid) begin ar_t.push_back(now + lat + (jit ? $urandom_range(jit, 0) : 0)); ar_a.push_back(m_araddr[39:5]); ar_n.push_back(m_arlen + 1); end
	if (m_wvalid) begin : w
		reg [34:0] a;
		reg [255:0] v;
		integer k;
		a = aw_a[0] + wbeat;
		v = mem.exists(a) ? mem[a] : 256'd0;
		for (k = 0; k < 32; k = k + 1) if (m_wstrb[k]) v[k*8 +: 8] = m_wdata[k*8 +: 8];
		mem[a] = v;
		wbeat = wbeat + 1;
		if (m_wlast) begin wbeat = 0; void'(aw_a.pop_front()); b_t.push_back(now + lat + (jit ? $urandom_range(jit, 0) : 0)); end
	end
	begin : br
		reg bpend, rpend;
		reg [34:0] a;
		reg [255:0] rd_v;
		bpend = m_bvalid && !m_bready;
		if (m_bvalid && m_bready) void'(b_t.pop_front());
		if (!bpend) m_bvalid <= b_t.size() > 0 && b_t[0] <= now;
		rpend = m_rvalid && !m_rready;
		if (m_rvalid && m_rready) begin
			if (m_rlast) begin rbeat = 0; void'(ar_t.pop_front()); void'(ar_a.pop_front()); void'(ar_n.pop_front()); end
			else rbeat = rbeat + 1;
		end
		if (!rpend) begin
			if (ar_t.size() > 0 && ar_t[0] <= now) begin
				a = ar_a[0] + rbeat;
				m_rvalid <= 1;
				rd_v = mem.exists(a) ? mem[a] : 256'd0;
				m_rdata <= rd_v;
				m_rlast <= rbeat == ar_n[0] - 1;
			end
			else m_rvalid <= 0;
		end
	end
end

// the direct Avalon memory: the same store as the AXI slave's, by CPU address (core + 0x8000_0000)
longint unsigned dq_t [$];
reg [27:0] dq_a [$];
integer dq_n [$];
integer dbeat = 0, dwleft = 0;
reg [27:0] dwa;
always @(posedge d_clk) if (direct) begin : avd
	reg [34:0] b;
	reg [255:0] v;
	reg [27:0] wa;
	integer k;
	if (a_read) begin dq_t.push_back(now + lat + (jit ? $urandom_range(jit, 0) : 0)); dq_a.push_back(vbuf_address); dq_n.push_back(vbuf_burstcount); end
	if (a_write) begin
		if (dwleft == 0) begin dwa = vbuf_address; dwleft = vbuf_burstcount; end
		b = ({4'd0, dwa} + 32'h0800_0000) >> 1;   // 16-byte word -> CPU 32-byte beat
		v = mem.exists(b) ? mem[b] : 256'd0;
		for (k = 0; k < 16; k = k + 1) if (vbuf_byteenable[k]) v[(dwa[0] * 128) + k*8 +: 8] = vbuf_writedata[k*8 +: 8];
		mem[b] = v;
		dwa = dwa + 1; dwleft = dwleft - 1;
	end
	if (dq_t.size() > 0 && dq_t[0] <= now) begin
		wa = dq_a[0] + dbeat;
		b = ({4'd0, wa} + 32'h0800_0000) >> 1;
		v = mem.exists(b) ? mem[b] : 256'd0;
		d_rvalid <= 1; d_rdata <= wa[0] ? v[255:128] : v[127:0];
		dbeat = dbeat + 1;
		if (dbeat == dq_n[0]) begin dbeat = 0; void'(dq_t.pop_front()); void'(dq_a.pop_front()); void'(dq_n.pop_front()); end
	end
	else d_rvalid <= 0;
end

// ---------------------------------------------------------------- the frame count and the measurement window
integer frame = 0, line = 0, fx = 0, fy = 0, nbad = 0, first_bad = -1;
reg lbad = 0;
integer ex, ey;
reg [23:0] want;
integer dbg_bad = 0;
longint unsigned npx = 0;
longint unsigned nz = 0, nde = 0;
reg pvs = 0, phs = 0, meas = 0;
reg [31:0] lh;
integer fl;
always @(posedge o_clk) begin
	if (o_de) begin
		lh = ({lh[26:0], lh[31:27]} ^ {8'd0, o_r, o_g, o_b}) + 32'h9E3779B9;
		if (meas && (o_r | o_g | o_b) != 8'd0) nz = nz + 1;
		if (meas) nde = nde + 1;
	end
	// the framebuffer arms' ground truth: pixel (x, y) of the picture is fb_pix's (R byte 0, G byte 1, B byte 2)
	if (fb && meas && o_de) begin
		if (fx >= w_hmin && fx <= w_hmax && fy >= w_vmin && fy <= w_vmax) begin
			ex = fx - w_hmin; ey = fy - w_vmin; want = {8'(ex + ey * 5), 8'(ex ^ ey), 8'(ex * 7 + ey * 3)};
		end
		else want = 24'd0;
		if ({o_r, o_g, o_b} !== want) begin
			if (!lbad && dbg_bad > 0) begin dbg_bad = dbg_bad - 1;
				$display("bad y %0d x %0d got %h want %h", fy, fx, {o_r, o_g, o_b}, want); end
			lbad = 1; npx = npx + 1;
		end
		fx = fx + 1;
	end
	if (o_hs && !phs) begin
		if (fx != 0) begin
			if (lbad) begin if (nbad == 0) first_bad = fy; nbad = nbad + 1; end
			fy = fy + 1;
		end
		fx = 0; lbad = 0;
		if (meas) $fdisplay(fl, "%0d %h", line, lh);
		lh = 32'h811C9DC5; line = line + 1;
	end
	if (o_vs && !pvs) begin
		frame = frame + 1; line = 0; fy = 0;
		meas <= frame == nframes;
		if (frame == nframes + 1) finish_run;
	end
	phs = o_hs; pvs = o_vs;
end

// ---------------------------------------------------------------- what the scaler issues (Avalon side)
longint unsigned rb = 0, rw = 0, wb = 0, ww = 0, owed_c = 0, mcyc = 0, worst = 0;
integer owed = 0, owed_b = 0, max_owed = 0, max_b = 0, oor = 0, wleft = 0;
longint unsigned rq_t [$];
integer rq_n [$];
integer got = 0;
always @(posedge d_clk) begin : avl
	reg [31:0] ba, be;
	if (a_read && !a_wait) begin
		owed = owed + vbuf_burstcount; owed_b = owed_b + 1; rq_t.push_back(now); rq_n.push_back(vbuf_burstcount);
		if (meas) begin rb = rb + 1; end
		chk(vbuf_address, vbuf_burstcount, 1);
	end
	if (a_write && !a_wait) begin
		if (wleft == 0) begin wleft = vbuf_burstcount; if (meas) wb = wb + 1; chk(vbuf_address, vbuf_burstcount, 0); end
		wleft = wleft - 1;
		if (meas) ww = ww + 1;
	end
	if (a_rvalid) begin
		owed = owed - 1; got = got + 1;
		if (meas) rw = rw + 1;
		if (got == rq_n[0]) begin
			if (meas && now - rq_t[0] > worst) worst = now - rq_t[0];
			got = 0; owed_b = owed_b - 1; void'(rq_t.pop_front()); void'(rq_n.pop_front());
		end
	end
	if (meas) begin
		mcyc = mcyc + 1;
		if (owed > 0) owed_c = owed_c + 1;
		if (owed > max_owed) max_owed = owed;
		if (owed_b > max_b) max_b = owed_b;
	end
end

task automatic chk(input [27:0] a, input [7:0] n, input rd);
	reg [31:0] s, e;
	begin
		s = {a, 4'd0}; e = s + n * 16;
		if (!(s >= RAMBASE && e <= RAMBASE + 3 * RAMSIZE) && !(fb && rd && s >= FB_CORE && e <= FB_CORE + FB_STRIDE * FB_H + FB_STRIDE + 2048)) begin
			if (oor < 5) $display("FAIL ascal_ddr: a scaler %s at core 0x%08h..0x%08h leaves its range", rd ? "read" : "write", s, e);
			oor = oor + 1;
		end
	end
endtask

integer ft;
task automatic finish_run;
	real secs;
	begin
		secs = mcyc * 10.0e-9;
		ft = $fopen("tb.txt", "w");
		$fdisplay(ft, "R %0d %0d W %0d %0d MBr %0.1f MBw %0.1f INF %0d %0d BUSY %0.1f LAT %0d OOR %0d RERR %0d OOB %0d DE %0d NZ %0d BAD %0d %0d %0d",
		          rb, rw, wb, ww, rw * 16 / secs / 1.0e6, ww * 16 / secs / 1.0e6, max_b, max_owed,
		          100.0 * owed_c / (mcyc ? mcyc : 1), worst, oor, ddr_rerr, ddr_oob, nde, nz, nbad, first_bad, npx);
		$fclose(ft); $fclose(fl);
		$display("ascal_ddr: done at %0t (frame %0d)", $time, frame);
		$finish;
	end
endtask

initial begin
	if (!$value$plusargs("lat=%d", lat)) lat = 32;
	if (!$value$plusargs("mode=%d", mode)) mode = 12;
	if (!$value$plusargs("fb=%d", fb)) fb = 0;
	if (!$value$plusargs("nframes=%d", nframes)) nframes = 3;
	if (!$value$plusargs("inp=%s", inp)) inp = "nes";
	if (!$value$plusargs("full=%d", full)) full = 0;
	if (!$value$plusargs("direct=%d", direct)) direct = 0;
	if (!$value$plusargs("jit=%d", jit)) jit = 0;
	if (!$value$plusargs("badlines=%d", dbg_bad)) dbg_bad = 0;
	if (!$value$plusargs("fbw=%d", FB_W)) FB_W = 1920;
	if (!$value$plusargs("fbh=%d", FB_H)) FB_H = 1080;
	if (!$value$plusargs("stride=%d", FB_STRIDE)) FB_STRIDE = FB_W * 4;
	fbw12 = FB_W; fbh12 = FB_H; fbs14 = FB_STRIDE;
	if (inp == "hd" || full) begin w_hmin = 0; w_hmax = 1919; end
	if (fb) begin
		w_hmin = (1920 - FB_W) / 2; w_hmax = w_hmin + FB_W - 1; w_vmin = (1080 - FB_H) / 2; w_vmax = w_vmin + FB_H - 1;
	end
	if (inp == "hd") begin
		hd = 1; in_w = 1920; in_h = 1080; in_htot = 2200; in_vtot = 1125; i_half_ps = 3367; i_cediv = 1;
	end
	mode_s = mode[4:0];
	if (fb) begin : preload   // the framebuffer's picture, in place before the scaler reads it
		reg [34:0] b;
		for (b = FB_CPU >> 5; b < (FB_CPU + FB_STRIDE * FB_H) >> 5; b = b + 1) mem[b] = fb_pix(b);
	end
	fl = $fopen("lines.txt", "w");
	#200 rst = 0;
	#2000 reset_na = 1;
	#200_000_000 $display("FAIL ascal_ddr: timeout"); $finish;
end

endmodule
`default_nettype wire
