// SPDX-License-Identifier: GPL-3.0-or-later
// de25_i2c_probe on two bench buses, HDMI_I2C shared with the real de25_hdmi_out. Scenarios (run.sh): FULL,
// SC_CAM_LOW (CAM lines pulled low), SC_CAM_STUCK (CAM SDA held low), SC_RATE (the build's 50 kHz, SCL timed).
`timescale 1ns/1ps
module i2c_probe_tb;

`ifdef SC_RATE
localparam integer I2C_HZ = 50_000;
`else
localparam integer I2C_HZ = 250_000;
`endif
localparam integer CLK_HZ = 50_000_000;

reg clk = 0, clk_a = 0, rst = 1, rst_a = 1, lw_rewalk = 0;
always #10 clk = ~clk;              // clk_lw, 50 MHz
always #20.345 clk_a = ~clk_a;      // clk_audio, 24.576 MHz

wire cam_scl, cam_sda, hdmi_scl, hdmi_sda;
`ifdef SC_CAM_LOW
pulldown(cam_scl); pulldown(cam_sda);
`else
pullup(cam_scl); pullup(cam_sda);
`endif
`ifdef SC_CAM_STUCK
assign cam_sda = 1'b0;
`endif
pullup(hdmi_scl); pullup(hdmi_sda);

wire [1:0] scl_oe, sda_oe;
wire       req, gnt;
reg  [5:0] rword = 0, wword = 0;
reg [31:0] wdata = 0;
reg        wr = 0;
wire [31:0] rdata;

de25_i2c_probe #(.CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .START_CY(CLK_HZ / 1000), .GNT_CY(CLK_HZ / 10)) dut
(
	.clk(clk), .rst(rst),
	.scl_pin({hdmi_scl, cam_scl}), .sda_pin({hdmi_sda, cam_sda}),
	.scl_oe(scl_oe), .sda_oe(sda_oe),
	.hdmi_req(req), .hdmi_gnt(gnt),
	.rword(rword), .rdata(rdata), .wr(wr), .wword(wword), .wdata(wdata), .be(4'hF)
);
assign cam_scl = scl_oe[0] ? 1'b0 : 1'bz;
assign cam_sda = sda_oe[0] ? 1'b0 : 1'bz;

wire [31:0] hdmi_st;
de25_hdmi_out #(.CLK_HZ(24_576_000), .WAIT_CY(24_576), .RD_CY(245_760), .HOLD_CY(245_760), .DEB_CY(100)) hdmi
(
	.clk(clk_a), .rst(rst_a), .pclk(clk_a), .pclk_tx(clk_a), .prst(rst_a),
	.d(24'd0), .hs(1'b0), .vs(1'b0), .de(1'b0),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(),
	.HDMI_I2C_SCL(hdmi_scl), .HDMI_I2C_SDA(hdmi_sda), .int_n(1'b1),
	.init_done(), .init_nack(), .fan_nack(),
	.lw_clk(clk), .lw_rst(rst), .lw_ba(8'h60), .lw_rewalk(lw_rewalk), .lw_no_int(1'b0), .lw_no_poll(1'b0),
	.lw_stat(hdmi_st),
	.ext_req(req), .ext_gnt(gnt), .ext_scl_oe(scl_oe[1]), .ext_sda_oe(sda_oe[1])
);

wire own_h = hdmi.gnt_lwx;
wire own_c = 1'b1;
// HDMI bus: the ADV7513's four maps, the fan controller, an EDID EEPROM, and a stretching Si5332 at 0x6A
i2c_slave_model #(.ADDR(7'h39)) adv  (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h3F)) advE (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h38)) advP (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h3C)) advC (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h2E)) fan  (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h50)) edid (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
i2c_slave_model #(.ADDR(7'h6A), .STRETCH_NS(1500)) si_h (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));
`ifndef SC_RATE
// CAM bus: an unexplained device at 0x10 and a Si5332 at its other default address
i2c_slave_model #(.ADDR(7'h10)) unk  (.scl(cam_scl), .sda(cam_sda), .owned(own_c));
i2c_slave_model #(.ADDR(7'h6B)) si_c (.scl(cam_scl), .sda(cam_sda), .owned(own_c));
`endif
i2c_mon #(.WMASK((128'd1 << 7'h10) | (128'd1 << 7'h6B)), .NAME("CAM")) mon_c (.scl(cam_scl), .sda(cam_sda), .owned(own_c));
i2c_mon #(.WMASK(128'd1 << 7'h6A), .NAME("HDMI")) mon_h (.scl(hdmi_scl), .sda(hdmi_sda), .owned(own_h));

integer fails = 0, checks = 0;
task check(input cond, input [8*96-1:0] what);
begin
	checks = checks + 1;
	if (cond) $display("  ok   %0s", what);
	else begin fails = fails + 1; $display("  FAIL %0s", what); end
end
endtask
reg [31:0] rv;
task rdw(input [5:0] w);
begin rword = w; #1; rv = rdata; end
endtask
task store(input [5:0] w, input [31:0] d);
begin
	@(posedge clk); wword <= w; wdata <= d; wr <= 1; @(posedge clk); wr <= 0;
end
endtask

// the walker's own pulls never move while the probe holds the bus
integer walker_moves = 0;
always @(posedge clk_a) if (hdmi.gnt_lwx && (hdmi.scl_oe || hdmi.sda_oe)) walker_moves = walker_moves + 1;
reg rewalk_sent = 0;
integer walks_at_rewalk = 0;
always @(posedge clk) if (!rewalk_sent && hdmi.gnt_lwx) begin
	rewalk_sent <= 1; walks_at_rewalk <= hdmi.walks; lw_rewalk <= 1; @(posedge clk) lw_rewalk <= 0;
end

reg [127:0] am;
integer k, r, n, fd;
reg [8*256-1:0] dumpf;
reg [7:0] regidx [0:15];
initial begin
	regidx[0] = 8'h00; regidx[1] = 8'h05; regidx[2] = 8'h06; regidx[3] = 8'h07; regidx[4] = 8'h08; regidx[5] = 8'h0D;
	regidx[6] = 8'h0E; regidx[7] = 8'h0F; regidx[8] = 8'h10; regidx[9] = 8'h11; regidx[10] = 8'h12; regidx[11] = 8'h17;
	regidx[12] = 8'h18; regidx[13] = 8'h19; regidx[14] = 8'h21; regidx[15] = 8'h23;
end

task idcheck(input [5:0] base, input [6:0] addr, input integer which);   // which: 0 si_c 1 unk 2 si_h
	reg [31:0] h, w; reg good;
begin
	rdw(base); h = rv;
	check(h[7] && h[6:0] == addr && h[8] && !h[9], "identity header: the address, valid, pointer write used");
	check(h[31:16] == 16'hFFFF, "every identity register read");
	good = 1;
	for (r = 0; r < 16; r = r + 1) begin
		rdw(base + 1 + r / 4); w = rv;
		case (which)
`ifndef SC_RATE
			0: if (w[8 * (r % 4) +: 8] != si_c.regs[regidx[r]]) good = 0;
			1: if (w[8 * (r % 4) +: 8] != unk.regs[regidx[r]]) good = 0;
`endif
			default: if (w[8 * (r % 4) +: 8] != si_h.regs[regidx[r]]) good = 0;
		endcase
	end
	check(good, "identity bytes equal the model's registers");
end
endtask

initial begin
	repeat (20) @(posedge clk); rst = 0;
	repeat (10) @(posedge clk_a); rst_a = 0;
`ifdef SC_RATE
	wait (mon_c.nstart >= 20);
	$display("  CAM SCL: shortest high %0.0f ns, shortest low %0.0f ns", mon_c.min_hi, mon_c.min_lo);
	check(mon_c.min_hi >= 9900 && mon_c.min_lo >= 9900, "at the build's rate every SCL high and low is >= 10 us (<= 50 kHz)");
	check(mon_c.bad == 0, "no write on CAM");
`else
	wait (dut.done);
	rdw(0); check(rv == 32'h49324350, "MAGIC");
	rdw(1); check((rv & 32'h7) == 32'h5, "STATUS: done, idle, identity reads on");
`ifdef SC_CAM_LOW
	rdw(8); check(rv == 32'h1000_000E, "CAM: lines low at idle, aborted, no scan (status 0x1000000E)");
`elsif SC_CAM_STUCK
	rdw(8); check(rv == 32'h1000_001A, "CAM: SDA low at idle, nine clocks tried, aborted (status 0x1000001A)");
`else
	rdw(8); n = rv;
	check(n[31:28] == 1 && n[0] && !n[1] && n[15:8] == 2 && n[24] && n[23:16] == 32, "CAM: scanned, 2 responders, 32 pointer writes");
	rdw(9); am[31:0] = rv; rdw(10); am[63:32] = rv; rdw(11); am[95:64] = rv; rdw(12); am[127:96] = rv;
	check(am == ((128'd1 << 7'h10) | (128'd1 << 7'h6B)), "CAM: ACK map is 0x10 and 0x6B");
	rdw(13); check(rv[15:8] == {1'b1, 7'h10} && rv[31:24] == {1'b1, 7'h6B}, "CAM slots: 0x10, 0x6B");
	idcheck(17, 7'h10, 1);
	idcheck(22, 7'h6B, 0);
`endif
	rdw(32); n = rv;
	check(n[31:28] == 2 && n[0] && !n[1] && n[15:8] == 7 && n[23:16] == 16 && !n[26], "HDMI: scanned, 7 responders, 16 pointer writes");
	rdw(33); am[31:0] = rv; rdw(34); am[63:32] = rv; rdw(35); am[95:64] = rv; rdw(36); am[127:96] = rv;
	check(am == ((128'd1 << 7'h2E) | (128'd1 << 7'h38) | (128'd1 << 7'h39) | (128'd1 << 7'h3C) | (128'd1 << 7'h3F) |
	             (128'd1 << 7'h50) | (128'd1 << 7'h6A)), "HDMI: ACK map is the ADV7513's four, fan, EDID, 0x6A");
	idcheck(41, 7'h6A, 2);
	rdw(46); check(rv == 0, "HDMI: no second identity device");
	check(adv.wsel_own + advE.wsel_own + advP.wsel_own + advC.wsel_own + fan.wsel_own + edid.wsel_own == 0,
	      "no write addressing of a known device while the probe held the bus");
	check(adv.data_w_own + advE.data_w_own + advP.data_w_own + advC.data_w_own + fan.data_w_own + edid.data_w_own +
	      si_h.data_w_own == 0, "no data byte written on HDMI by the probe");
`ifndef SC_CAM_LOW
`ifndef SC_CAM_STUCK
	check(unk.data_w_own + si_c.data_w_own == 0 && unk.ptr_w_own == 16 && si_c.ptr_w_own == 16, "CAM: pointer writes only, 16 each");
`endif
`endif
	check(mon_c.bad == 0 && mon_h.bad == 0, "monitors: no write addressing outside the allowed responders, no data byte");
	check(walker_moves == 0, "the walker's pulls never moved while granted");
	check(adv.perr + advE.perr + advP.perr + advC.perr + fan.perr + edid.perr + si_h.perr == 0, "HDMI slaves saw no protocol error");
	$display("  HDMI SCL while probed: shortest high %0.0f ns, shortest low %0.0f ns", mon_h.min_hi, mon_h.min_lo);
	check(mon_h.min_hi >= 1900 && mon_h.min_lo >= 1900, "HDMI SCL high and low >= 2 us at the bench's 250 kHz");
	if ($value$plusargs("dump=%s", dumpf)) begin   // the window after the first scan, for the readout script's check
		fd = $fopen(dumpf, "w");
		for (k = 0; k < 64; k = k + 1) begin rdw(k); $fdisplay(fd, "%0d %0d", k, rv); end
		$fclose(fd);
	end
	wait (hdmi.walks != walks_at_rewalk[3:0] && hdmi.st == 3'd5 && !hdmi.rd_due);
	check(!hdmi.init_nack && hdmi.init_done, "a rewalk requested during the scan ran after it, ACKed throughout");
	check(adv.regs[8'hAF] == 8'h06, "the ADV7513 model holds the walk's last entry");
	store(2, 32'hA500_0101);
	wait (dut.cs != 4'd12); wait (dut.cs == 4'd12);
	rdw(32); n = rv; rdw(41);
	check(n[0] && n[27] && !n[24] && n[23:16] == 0 && rv == 0, "rescan, pointer writes off: HDMI scanned, none written");
	check(si_h.ptr_w_own == 16, "the Si5332 model saw no pointer write in the second scan");
	rdw(1); check(rv[15:8] == 2, "two scans counted");
`endif
	$display("%s i2c_probe_tb: %0d checks, %0d failed", fails ? "FAIL" : "PASS", checks, fails);
	$finish;
end
initial begin #400_000_000; $display("FAIL i2c_probe_tb: timeout"); $finish; end
endmodule
