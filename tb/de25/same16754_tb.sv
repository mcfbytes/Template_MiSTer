// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/same16754.sh's bench: sys/osd.v (DUT_OSD), sys/audio_out.sv (DUT_AUD) or sys/mt32pi.sv (DUT_MT32) driven by a fixed pseudo-random
// stimulus; every output on every clock is folded into a 64-bit FNV-1a hash, written to +trace=<file> every 2^16
// clocks and at the end. The script builds the bench twice,
// with MISTER_DE25 and without, and compares the two traces: the DE25 declarations of the Warning 16754 registers
// (module or named-block scope) behave as the DE10's always-local ones, as Icarus runs them (an initial value once,
// at time 0). Icarus does not model Quartus Prime Pro applying an always-local initial value on every clock.
`timescale 1ns/1ps
`default_nettype none

module same16754_tb;

integer fd, seed = 7, cyc = 0, act = 0, nx = 0;
reg     xarm = 1'b0;   // X outputs count from here (osd_status has no value until the first enable command)
reg [63:0] h = 64'hcbf29ce484222325;
task automatic fold(input [63:0] v); integer i; reg [63:0] b; begin
	for (i = 0; i < 64; i = i + 1) b[i] = v[i] === 1'b1;   // an X or Z bit folds as 0, and is counted
	if (^v === 1'bx && xarm) nx = nx + 1;
	for (i = 0; i < 64; i = i + 8) h = (h ^ ((b >> i) & 64'hFF)) * 64'h100000001b3;
	if (cyc[15:0] == 16'hFFFF) $fdisplay(fd, "%0d %h", cyc, h);
	cyc = cyc + 1;
end endtask
reg [8*256-1:0] tf;
initial begin
	if (!$value$plusargs("trace=%s", tf)) begin $display("FAIL same16754_tb: no +trace"); $finish; end
	fd = $fopen(tf, "w");
end

`ifdef DUT_OSD
// clk_sys 50 MHz, clk_video 74.25 MHz
reg clk_sys = 0, clk_video = 0;
always #10 clk_sys = ~clk_sys;
always #6.734 clk_video = ~clk_video;
reg        io_osd = 0, io_strobe = 0;
reg [15:0] io_din = 0;
reg [23:0] din = 0;
reg        de_in = 0, vs_in = 0, hs_in = 0;
wire [23:0] dout;
wire        de_out, vs_out, hs_out, osd_status;
osd dut(.clk_sys(clk_sys), .io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din), .clk_video(clk_video),
	.din(din), .de_in(de_in), .vs_in(vs_in), .hs_in(hs_in), .dout(dout), .de_out(de_out), .vs_out(vs_out),
	.hs_out(hs_out), .osd_status(osd_status)
`ifdef LW_OSD_TB
	, .lw_we(1'b0), .lw_addr(13'd0), .lw_byte(8'd0)
`endif
	);

// the video: lines of 160 + 40 clocks (de 160), frames of 120 + 8 lines; line 50 is 1200 + 60 (osd.v's pixel size is
// the line's DE count over 512: this line sets it from cnt's bits 10:9)
integer hx = 0, vy = 0;
always @(posedge clk_video) begin
	hx <= (hx == ((vy == 50) ? 1259 : 199)) ? 0 : hx + 1;
	if (hx == ((vy == 50) ? 1259 : 199)) vy <= (vy == 127) ? 0 : vy + 1;
	de_in <= (hx < ((vy == 50) ? 1200 : 160)) && vy < 120;
	hs_in <= hx >= 170 && hx < 180;
	vs_in <= vy >= 122 && vy < 124;
	din   <= $random(seed);
	fold({35'd0, dut.ce_pix, dout, de_out, vs_out, hs_out, osd_status});   // ce_pix: the pixel step cnt sets
	if (de_out === 1'b1 && dout !== din && ^dout !== 1'bx) act = act + 1;   // the OSD drew over the picture
end

// the host's OSD commands on clk_sys: a 16-bit word per strobe edge
task automatic word(input [15:0] w); begin
	@(posedge clk_sys) begin io_din <= w; io_strobe <= 1; end
	@(posedge clk_sys) io_strobe <= 0;
	@(posedge clk_sys);
end endtask
task automatic osd_cmd(input [7:0] c, input integer n); integer i; begin
	@(posedge clk_sys) io_osd <= 1;
	word({8'd0, c});
	for (i = 0; i < n; i = i + 1) word($random(seed));
	@(posedge clk_sys) io_osd <= 0;
	repeat (4) @(posedge clk_sys);
end endtask
initial begin : drive
	integer k;
	for (k = 0; k < 4096; k = k + 1) dut.osd_buffer[k] = $random(seed);   // seeded content: every pixel step shows
	repeat (20) @(posedge clk_sys);
	osd_cmd(8'h28, 600);            // OSDCMDWRITE, highres (bit 3), 600 bytes of rows
	osd_cmd(8'h41, 0);              // enable
	xarm = 1'b1;
	repeat (40000) @(posedge clk_sys);
	osd_cmd(8'h45, 5);              // enable with info: x, y, w, h, rot
	repeat (40000) @(posedge clk_sys);
	osd_cmd(8'h20, 300);            // OSDCMDWRITE without highres
	osd_cmd(8'h40, 0);              // disable: highres cleared
	repeat (20000) @(posedge clk_sys);
	osd_cmd(8'h41, 0);
	repeat (40000) @(posedge clk_sys);
	$fdisplay(fd, "%0d %h end", cyc, h);
	$display("same16754_tb osd: %0d video clocks, %0d OSD pixels drawn, hash %h", cyc, act, h);
	if (act == 0) $display("FAIL same16754_tb osd: the OSD never drew (the trace proves nothing)");
	if (nx != 0) $display("FAIL same16754_tb osd: %0d clocks with an X output after the first enable", nx);
	$fclose(fd);
	$finish;
end
`endif

`ifdef DUT_AUD
// clk 24.576 MHz, as clk_audio
reg clk = 0;
always #20.345 clk = ~clk;
reg        reset = 1, sample_rate = 0;
reg [15:0] core_l = 0, core_r = 0;
wire       i2s_bclk, i2s_lrclk, i2s_data, spdif, dac_l, dac_r;
audio_out dut(.reset(reset), .clk(clk), .sample_rate(sample_rate), .flt_rate(32'd7056000), .cx(40'd4258969),
	.cx0(8'd3), .cx1(8'd3), .cx2(8'd1), .cy0(-24'd6216759), .cy1(24'd6143386), .cy2(-24'd2023767), .att(5'd0),
	.boost(2'd0), .mix(2'd0), .is_signed(1'b1), .core_l(core_l), .core_r(core_r), .alsa_l(16'd0), .alsa_r(16'd0),
	.i2s_bclk(i2s_bclk), .i2s_lrclk(i2s_lrclk), .i2s_data(i2s_data), .spdif(spdif), .dac_l(dac_l), .dac_r(dac_r));
integer ndata = 0, en_at = 0;
always @(posedge clk) begin
	if (cyc % 97 == 0) begin core_l <= $random(seed); core_r <= $random(seed); end
	fold({54'd0, i2s_bclk, i2s_lrclk, i2s_data, spdif, dac_l, dac_r, dut.sample_ce, dut.flt_ce, dut.a_en1, dut.a_en2});
	if (dut.a_en2 && i2s_data) ndata = ndata + 1;
	if (dut.a_en2 === 1'b1 && en_at == 0) en_at = cyc;
end
initial begin
	repeat (5) @(posedge clk);
	reset <= 0;
	repeat (2000) @(posedge clk);
	xarm = 1'b1;
	repeat (4300000) @(posedge clk);           // past a_en2 (8192 samples at 48 kHz)
	reset <= 1;                                // a reset mid-run: dly1/dly2 start over
	repeat (3) @(posedge clk);
	reset <= 0; sample_rate <= 1;              // and 96 kHz: div/add take the other rate
	repeat (200000) @(posedge clk);
	$fdisplay(fd, "%0d %h end", cyc, h);
	$display("same16754_tb audio: %0d clocks, a_en2 rose at clock %0d, %0d I2S data ones after it, hash %h", cyc, en_at, ndata, h);
	if (ndata == 0) $display("FAIL same16754_tb audio: the output never enabled (the trace proves nothing)");
	if (nx != 0) $display("FAIL same16754_tb audio: %0d clocks with an X output after the reset", nx);
	$fclose(fd);
	$finish;
end
`endif

`ifdef DUT_MT32
// clk_audio 24.576 MHz; the Pi's I2S on the straight cable (BCLK USER_IN[6], WS [5], data [2]) and its I2C master
// (SDA [0], SCL [3]) at the slave's 8-clock sample: a mode write, a mode read and a display write
reg clk = 0, vclk = 0;
always #20.345 clk = ~clk;
always #6.734 vclk = ~vclk;
reg        reset = 1, sda = 1, scl = 1, bclk = 0, ws = 0, sd = 0, ce = 0, vs = 0, de = 0;
reg        mode_req = 0;
reg  [1:0] rom_req = 0;
reg  [7:0] sf_req = 0;
wire [6:0] uo;
wire       mrx, avail, nmode, lcd_en, lcd_pix, lcd_upd;
wire [15:0] il, ir;
wire [7:0] mode, rom, sf;
mt32pi dut(.CLK_AUDIO(clk), .CLK_VIDEO(vclk), .CE_PIXEL(ce), .VGA_VS(vs), .VGA_DE(de),
	.USER_IN({bclk, ws, 1'b0, scl, sd, 1'b0, sda & uo[0]}), .USER_OUT(uo), .reset(reset), .midi_tx(1'b1),
	.midi_rx(mrx), .mt32_i2s_r(ir), .mt32_i2s_l(il), .mt32_available(avail), .mt32_mode_req(mode_req),
	.mt32_rom_req(rom_req), .mt32_sf_req(sf_req), .mt32_mode(mode), .mt32_rom(rom), .mt32_sf(sf),
	.mt32_newmode(nmode), .mt32_lcd_en(lcd_en), .mt32_lcd_pix(lcd_pix), .mt32_lcd_update(lcd_upd));
integer nw = 0;
reg [15:0] last_l = 0;
always @(posedge clk) begin   // the video outputs as sampled here, so one fold order in both builds
	fold({15'd0, lcd_en, lcd_pix, uo, mrx, avail, nmode, lcd_upd, il, ir, mode, rom, sf});
	if (il !== last_l) begin nw = nw + 1; last_l = il; end
end
integer vx = 0;
always @(posedge vclk) begin   // a small picture for the LCD overlay's counters: 200-pixel lines, 160 of DE
	ce <= ~ce;
	if (ce) vx <= (vx == 200 * 130 - 1) ? 0 : vx + 1;
	de <= (vx % 200) < 160;
	vs <= vx >= 200 * 125;
end
// I2S: a 16-bit word per WS half, 32 BCLKs a frame, BCLK at clk_audio / 16
always begin : i2s
	integer b; reg [15:0] w;
	w = $random(seed);
	for (b = 15; b >= 0; b = b - 1) begin
		sd <= w[b];
		repeat (8) @(posedge clk); bclk <= 1;
		repeat (8) @(posedge clk); bclk <= 0;
		if (b == 1) ws <= ~ws;
	end
end
task automatic q; repeat (80) @(posedge clk); endtask
task automatic bit_out(input v); begin sda <= v; q; scl <= 1; q; q; scl <= 0; q; end endtask
task automatic byte_out(input [7:0] v); integer i; begin
	for (i = 7; i >= 0; i = i - 1) bit_out(v[i]);
	bit_out(1'b1);                          // the slave's ack slot, SDA released
end endtask
task automatic byte_in; integer i; begin for (i = 0; i < 9; i = i + 1) bit_out(1'b1); end endtask
task automatic start; begin sda <= 1; scl <= 1; q; sda <= 0; q; scl <= 0; q; end endtask
task automatic stop; begin sda <= 0; q; scl <= 1; q; sda <= 1; q; q; end endtask
initial begin : drive
	integer k;
	for (k = 0; k < 1024; k = k + 1) dut.lcd_data[k] = 8'd0;   // the device's power-up 0, as tb/de25/top.sh
	{dut.mt32_mode, dut.mt32_rom, dut.mt32_sf, dut.mt32_newmode, dut.mt32_lcd_update} = 26'd0;
	{dut.mt32_lcd_en, dut.mt32_lcd_pix} = 2'd0;
	repeat (40) @(posedge clk);
	reset <= 0;
	xarm = 1'b1;
	repeat (20000) @(posedge clk);
	start; byte_out({7'h45, 1'b0}); byte_out(8'h5A); byte_out(8'h02); byte_out(8'h13); stop;
	mode_req <= 1; rom_req <= 2'd3; sf_req <= 8'hC4;
	start; byte_out({7'h45, 1'b1}); byte_in; byte_in; byte_in; stop;
	start; byte_out({7'h3c, 1'b0}); byte_out(8'h40);
	for (k = 0; k < 40; k = k + 1) byte_out($random(seed));
	stop;
	start; byte_out({7'h22, 1'b0}); stop;   // another address: no ack
	repeat (200000) @(posedge clk);
	reset <= 1;
	repeat (100) @(posedge clk);
	reset <= 0;
	repeat (100000) @(posedge clk);
	$fdisplay(fd, "%0d %h end", cyc, h);
	$display("same16754_tb mt32: %0d clocks, %0d I2S left words, mode %h rom %h sf %h, available %b, hash %h", cyc, nw,
		mode, rom, sf, avail, h);
	if (nw < 8 || mode !== 8'h5A || rom !== 8'h02 || sf !== 8'h13)
		$display("FAIL same16754_tb mt32: the I2S words or the mode write did not land (the trace proves nothing)");
	if (nx != 0) $display("FAIL same16754_tb mt32: %0d clocks with an X output after the reset", nx);
	$fclose(fd);
	$finish;
end
`endif

endmodule

`ifdef DUT_AUD
// sys/audio_out.sv's mixer, which Icarus cannot elaborate: a stand-in with its ports, registered on ce like it
module aud_mix_top
(
	input  wire        clk,
	input  wire        ce,
	input  wire  [4:0] att,
	input  wire  [1:0] boost,
	input  wire  [1:0] mix,
	input  wire [15:0] core_audio,
	input  wire [15:0] linux_audio,
	input  wire [15:0] pre_in,
	output reg  [15:0] pre_out = 16'd0,
	output reg  [15:0] out = 16'd0
);
always @(posedge clk) if (ce) begin
	pre_out <= core_audio;
	out     <= pre_in ^ linux_audio ^ {att, boost, mix, 7'd0};
end
endmodule
`endif
`default_nettype wire
