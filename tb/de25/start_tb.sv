// SPDX-License-Identifier: GPL-3.0-or-later
// A load whose pll_ddr or fabric EMIF does not start, seen as a host sees it (tb/de25/top.sh S): de25_top with
// MISTER_DE25_DDRAM2 on pll_guard_model and lp4b_emif_stub. One case a run, +c=N.
//   0 a normal start   1 pll_ddr needs a recalibration   2 it never locks   3 it locks late, after RUN 1
//   4 it loses lock with the core running   5 calibrated, but the EMIF's port never opens   6 the port opens at the
//   second core_init_n pulse   7 the EMIF never calibrates   8 case 2, then a warm reboot   9 case 0, then a warm reboot
`timescale 1ns/1ps
module start_tb;
reg ck = 0, ck1 = 0;
always #10 ck = ~ck;
always #10 ck1 = ~ck1;
wire scl, sda, cscl, csda;
pullup(scl); pullup(sda); pullup(cscl); pullup(csda);
wire [3:0] dm, dqs, dqsn; wire [31:0] dq;
de25_top #(.INIT_HOLD(21'd2000)) dut
(
	.CLOCK2_50(ck), .CLOCK1_50(ck1), .CAM_I2C_SCL(cscl), .CAM_I2C_SDA(csda), .KEY(2'b11), .SW(4'd0), .LED(),
	.HDMI_TX_CLK(), .HDMI_TX_D(), .HDMI_TX_DE(), .HDMI_TX_HS(), .HDMI_TX_VS(), .HDMI_TX_INT(1'b1),
	.HDMI_I2C_SCL(scl), .HDMI_I2C_SDA(sda), .HDMI_MCLK(), .HDMI_SCLK(), .HDMI_LRCLK(), .HDMI_I2S(),
	.LPDDR4B_REFCLK_p(1'b0), .LPDDR4B_CS_n(), .LPDDR4B_CA(), .LPDDR4B_CK(), .LPDDR4B_CK_n(), .LPDDR4B_CKE(),
	.LPDDR4B_DM(dm), .LPDDR4B_DQ(dq), .LPDDR4B_DQS(dqs), .LPDDR4B_DQS_n(dqsn), .LPDDR4B_RESET_n(), .LPDDR4B_RZQ(1'b0)
);
defparam dut.sys_top.ddr_guard.LOCK_LG = 10;       // 20 us, then waits of 82 us
defparam dut.sys_top.ddr_guard.CAL_LG  = 12;
defparam dut.sys_top.ddr_guard.LOOK    = 50;
defparam dut.sys_top.lp4b.TMO = 16;                // 1.3 ms, and 82 us to a core_init_n pulse
defparam dut.sys_top.lp4b.emif_b.CAL_CYCLES = 3000;
initial begin force dut.sys_top.emu.hps_io.ioctl_wait = 1'b0; force dut.sys_top.emu.hps_io.EXT_BUS[32] = 1'b0; end

localparam [28:0] SH = 29'h1_0000, STAT = 29'h1_000C, DDRC = 29'h1_0010, FCTRL = 29'h1_0014, DSTAT = 29'h1_001C,
                  CSTAT = 29'h1_0020;
integer c = 0, bad = 0, to, fc, i, early = 0;
reg [31:0] s, d, m;
realtime t0;
// the promise behind ddr_idle: it never reads 1 with a transaction at the F2SDRAM port or in the master
integer out = 0;
always @(posedge dut.clk_f2s) begin
	out = out + (dut.f2s_arvalid === 1'b1 && dut.f2s_arready === 1'b1) + (dut.f2s_awvalid === 1'b1 && dut.f2s_awready === 1'b1)
	    - (dut.f2s_rvalid === 1'b1 && dut.f2s_rready === 1'b1 && dut.f2s_rlast === 1'b1)
	    - (dut.f2s_bvalid === 1'b1 && dut.f2s_bready === 1'b1);
end
always @(posedge dut.clk_br) if (dut.sys_top.ddr_idle === 1'b1 && dut.sys_top.ddr_run === 1'b0 &&
		(out != 0 || dut.f2s_arvalid === 1'b1 || dut.f2s_awvalid === 1'b1) && dut.rst_f2s === 1'b0) begin
	if (early == 0) $display("FAIL ddr_idle with %0d outstanding at %0t", out, $time);
	early = early + 1;
end
task want(input [8*48-1:0] w, input integer got, input integer exp);
	if (got !== exp) begin bad = bad + 1; $display("FAIL %0s: %0d, expected %0d", w, got, exp); end
	else $display("  ok %0s = %0d", w, got);
endtask
task rd(input [28:0] a, output [31:0] v); dut.hps.lw_read(a, v); endtask
task wr(input [28:0] a, input [31:0] v); dut.hps.lw_write(a, v, 4'hF); endtask
task release_run;
	begin
		wr(FCTRL, 1); s = 0; i = 0;
		while (!s[2] && i < 1000) begin rd(STAT, s); i = i + 1; end
		want("released", s[2], 1);
		wr(DDRC, 1); rd(STAT, s); want("ddr_idle with RUN 1", s[1], 0);
	end
endtask
task served;   // SHELL_STAT bit 3 or 4, as Main waits for them
	begin
		s = 0; t0 = $realtime;
		while (!s[3] && !s[4] && $realtime - t0 < 2.0e6) begin #2000 rd(STAT, s); end
		$display("  -- ready %b fail %b after %0.0f us", s[3], s[4], ($realtime - t0) / 1000.0);
	end
endtask
task leave(input integer idle);   // RUN 0, then Main's idle wait
	begin
		wr(DDRC, 0); s = 0; t0 = $realtime;
		while (!s[1] && $realtime - t0 < 100000.0) rd(STAT, s);
		want("ddr_idle after RUN 0", s[1], idle);
	end
endtask
task pll(input integer lk, input integer lost, input integer dead, input integer tries, input integer ran);
	begin
		rd(DSTAT, d); $display("  -- DDR_STAT %08h", d);
		want("DDR_STAT lock", d[19], lk); want("lost", d[20], lost); want("dead", d[21], dead);
		want("tries", d[23:22], tries); want("ran", d[26], ran);
	end
endtask
task mem(input integer port, input integer cal, input integer why, input integer inits);
	begin
		rd(CSTAT, m); $display("  -- CRAM_STAT %08h", m);
		want("CRAM_STAT port", m[3], port); want("cal", m[5], cal); want("why", m[12:10], why); want("inits", m[14:13], inits);
	end
endtask
initial begin
	if (!$value$plusargs("c=%d", c)) c = 0;
	dut.rst_release.release_ns = 3000.0;
	dut.sys_top.lp4b.emif_b.hw_cal = 1;
	case (c)
		1: dut.sys_top.pll_ddr.m.self_ns = -1.0;
		2, 8: begin dut.sys_top.pll_ddr.m.self_ns = -1.0; dut.sys_top.pll_ddr.m.good_try = 0; end
		3: begin dut.sys_top.pll_ddr.m.self_ns = -1.0; dut.sys_top.pll_ddr.m.good_try = 2; end
		5: dut.sys_top.lp4b.emif_b.port_need = 0;
		6: dut.sys_top.lp4b.emif_b.port_need = 3;   // the lock's own release is the first
		7: dut.sys_top.lp4b.emif_b.hw_never = 1;
		default: ;
	endcase
	#1000 dut.hps.hrst = 1'b0;
	wait (dut.ninit_done === 1'b0);
	repeat (40) @(posedge ck);
	dut.hps.load_handshake(to, fc); want("the firmware's handshake: timeouts", to, 0);
	rd(STAT, s); want("ddr_idle before the release", s[1], 1);
	release_run;
	served;
	case (c)
		0: begin want("ready", s[4:3], 1); pll(1, 0, 0, 0, 1); mem(1, 1, 0, 0); leave(1); end
		1: begin want("ready", s[4:3], 1); pll(1, 0, 0, 1, 1); mem(1, 1, 0, 0); leave(1); end
		2: begin want("fail", s[4:3], 2); pll(0, 0, 1, 3, 0); mem(0, 1, 6, 0); leave(1); end
		3: begin want("ready", s[4:3], 1); pll(1, 0, 0, 2, 1); leave(1); end
		4: begin
			want("ready", s[4:3], 1); #20000 dut.sys_top.pll_ddr.m.drop = 1; #200000;
			rd(STAT, s); want("fail", s[4:3], 2); pll(0, 1, 0, 0, 1); mem(0, 1, 3, 0); leave(0);
		end
		5: begin want("fail", s[4:3], 2); pll(1, 0, 0, 0, 1); mem(0, 1, 4, 3); leave(1); end
		6: begin want("ready", s[4:3], 1); pll(1, 0, 0, 0, 1); mem(1, 1, 0, 2); leave(1); end
		7: begin want("fail", s[4:3], 2); pll(1, 0, 0, 0, 1); mem(0, 0, 4, 0); leave(1); end
		9: begin
			want("ready", s[4:3], 1);
			dut.hps.warm_handshake(fc); dut.hps.hrst = 1'b1; #2000 dut.hps.hrst = 1'b0; #2000;
			rd(STAT, s); want("released after the reboot", s[2], 0); want("ddr_idle", s[1], 1);
			release_run; served; want("ready again", s[4:3], 1); leave(1); pll(1, 0, 0, 0, 1);
		end
		8: begin
			want("fail", s[4:3], 2);
			dut.hps.warm_handshake(fc); dut.hps.hrst = 1'b1; #2000 dut.hps.hrst = 1'b0; #2000;
			rd(STAT, s); want("released after the reboot", s[2], 0); want("ddr_idle", s[1], 1); want("fail stays", s[4:3], 2);
			release_run; leave(1); pll(0, 0, 1, 3, 0);
		end
	endcase
	want("ddr_idle early", early, 0); want("the PLL model's protocol", dut.sys_top.pll_ddr.m.bad, 0);
	$display("%s start_tb case %0d at %0.0f us", bad ? "FAIL" : "PASS", c, $realtime / 1000.0);
	$finish;
end
initial begin #6000000 $display("FAIL start_tb: timeout"); $finish; end
endmodule
