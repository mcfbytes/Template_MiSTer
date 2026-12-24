//============================================================================
//  joyffb_tb.sv -- hps_io's analog triggers (0x46) and force feedback (0x45) on the link (arm JF of tb/run.sh)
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

// Two real hps_io on the same link words: ff with FFB=1, nf at the default FFB=0. With MISTER_DISABLE_SPI_KBM the
// link's 0x46 must change nothing; 0x45 answers in every build, MISTER_DISABLE_SPI_EVT included.
`timescale 1ns/1ps
`default_nettype none

module joyffb_tb;

`ifdef MISTER_DISABLE_SPI_KBM
localparam TRIG = 0;
`else
localparam TRIG = 1;
`endif

integer checks = 0, fails = 0;

task check(input string what, input [95:0] got, input [95:0] exp);
	begin
		checks = checks + 1;
		if (got !== exp) begin
			fails = fails + 1;
			$display("FAIL %s: got %h exp %h", what, got, exp);
		end
		else $display("pass %s = %h", what, got);
	end
endtask

reg clk_sys = 1'b0;
always #14.762 clk_sys = ~clk_sys;   // 33.8688 MHz

reg         io_strobe = 1'b0, io_enable = 1'b0;
reg  [15:0] io_din = 16'd0;
`ifdef MISTER_LW
localparam BW = 384;
`else
localparam BW = 46;
`endif
wire [BW-1:0] bus_f, bus_n;
// the bits no piece drives read 0, as synthesis ties them
`ifdef MISTER_LW
assign (weak0, weak1) bus_f[BW-1:46] = 0;
assign (weak0, weak1) bus_n[BW-1:46] = 0;
`endif
assign bus_f[45:38] = 8'd0, bus_n[45:38] = 8'd0;
assign bus_f[35:33] = {1'b0, io_enable, io_strobe}, bus_n[35:33] = {1'b0, io_enable, io_strobe};
assign bus_f[31:16] = io_din, bus_n[31:16] = io_din;
wire [35:0] ext_f, ext_n;
assign ext_f[32] = 1'b0, ext_n[32] = 1'b0;

reg [55:0] ffb [0:5];
wire [7:0] lt [0:5], rt [0:5], ltn [0:5], rtn [0:5];
wire [95:0] trig  = {rt[5], lt[5], rt[4], lt[4], rt[3], lt[3], rt[2], lt[2], rt[1], lt[1], rt[0], lt[0]};
wire [95:0] trign = {rtn[5], ltn[5], rtn[4], ltn[4], rtn[3], ltn[3], rtn[2], ltn[2], rtn[1], ltn[1], rtn[0], ltn[0]};

hps_io #(.CONF_STR("JF;;"), .WIDE(1), .FFB(1)) ff
(
	.clk_sys(clk_sys), .HPS_BUS(bus_f), .EXT_BUS(ext_f),
	.joystick_0_ffb(ffb[0]), .joystick_1_ffb(ffb[1]), .joystick_2_ffb(ffb[2]),
	.joystick_3_ffb(ffb[3]), .joystick_4_ffb(ffb[4]), .joystick_5_ffb(ffb[5]),
	.joystick_lt_analog_0(lt[0]), .joystick_lt_analog_1(lt[1]), .joystick_lt_analog_2(lt[2]),
	.joystick_lt_analog_3(lt[3]), .joystick_lt_analog_4(lt[4]), .joystick_lt_analog_5(lt[5]),
	.joystick_rt_analog_0(rt[0]), .joystick_rt_analog_1(rt[1]), .joystick_rt_analog_2(rt[2]),
	.joystick_rt_analog_3(rt[3]), .joystick_rt_analog_4(rt[4]), .joystick_rt_analog_5(rt[5])
);
hps_io #(.CONF_STR("JF;;"), .WIDE(1)) nf
(
	.clk_sys(clk_sys), .HPS_BUS(bus_n), .EXT_BUS(ext_n),
	.joystick_0_ffb(ffb[0]), .joystick_1_ffb(ffb[1]), .joystick_2_ffb(ffb[2]),
	.joystick_3_ffb(ffb[3]), .joystick_4_ffb(ffb[4]), .joystick_5_ffb(ffb[5]),
	.joystick_lt_analog_0(ltn[0]), .joystick_lt_analog_1(ltn[1]), .joystick_lt_analog_2(ltn[2]),
	.joystick_lt_analog_3(ltn[3]), .joystick_lt_analog_4(ltn[4]), .joystick_lt_analog_5(ltn[5]),
	.joystick_rt_analog_0(rtn[0]), .joystick_rt_analog_1(rtn[1]), .joystick_rt_analog_2(rtn[2]),
	.joystick_rt_analog_3(rtn[3]), .joystick_rt_analog_4(rtn[4]), .joystick_rt_analog_5(rtn[5])
);

// one link word: the strobe for a cycle, then the replies held until the next one
task word(input [15:0] w, output [15:0] rf, output [15:0] rn);
	begin
		@(negedge clk_sys); io_din = w; io_strobe = 1'b1;
		@(negedge clk_sys); io_strobe = 1'b0;
		repeat (2) @(negedge clk_sys); rf = bus_f[15:0]; rn = bus_n[15:0];
	end
endtask
task txn_begin; begin @(negedge clk_sys); io_enable = 1'b1; end endtask
task txn_end; begin @(negedge clk_sys); io_enable = 1'b0; repeat (4) @(negedge clk_sys); end endtask

reg [15:0] h, a, b, c, d, z0, z1, z2, z3, z4;
reg [95:0] want;
integer    i, k;

initial begin
	for (i = 0; i < 6; i = i + 1)
		ffb[i] = {8'h01 + 8'(i), 16'h8001 + 16'(i * 16'h1357), 8'h20 + 8'(i), 8'h40 + 8'(i), 8'h60 + 8'(i), 8'h80 + 8'(i)};
	repeat (8) @(negedge clk_sys);

	$display("-- 0x46: every trigger released at power-up");
	check("0x46: power-up, FFB=1", trig, 96'd0);
	check("0x46: power-up, FFB=0", trign, 96'd0);

	$display("-- 0x46: {player}, {RT, LT}, one pair at a time; a third word ignored");
	want = 96'd0;
	for (i = 0; i < 6; i = i + 1) begin
		txn_begin; word(16'h0046, h, z0); word(16'(i), a, z1); word(16'hA15E + 16'(i * 16'h0B07), b, z2);
		word(16'hFFFF, c, z3); txn_end;
		if (TRIG) want[16 * i +: 16] = 16'hA15E + 16'(i * 16'h0B07);
		check($sformatf("0x46 player %0d, FFB=1", i), trig, want);
		check($sformatf("0x46 player %0d, FFB=0", i), trign, want);
	end
	$display("-- 0x46: players 6, 8 and 255 are ignored");
	for (k = 0; k < 3; k = k + 1) begin
		txn_begin; word(16'h0046, h, z0); word(k == 0 ? 16'd6 : k == 1 ? 16'd8 : 16'd255, a, z1); word(16'h5A5A, b, z2);
		txn_end;
		check("0x46: no player, no change", trig, want);
	end

	$display("-- 0x45 with FFB=1: {0xFB, flags}, force, {spring, damper}, {friction, vibration}, then 0");
	for (i = 0; i < 6; i = i + 1) begin
		txn_begin; word(16'h0045 | 16'(i << 8), h, z0); word(0, a, z1); word(0, b, z2); word(0, c, z3); word(0, d, z4);
		txn_end;
		check($sformatf("0x45 player %0d: the header", i), h, {8'hFB, ffb[i][55:48]});
		check($sformatf("0x45 player %0d: the data words", i), {a, b, c}, ffb[i][47:0]);
		check($sformatf("0x45 player %0d: a fourth data word", i), d, 0);
		check($sformatf("0x45 player %0d with FFB=0: 0 throughout", i), z0 | z1 | z2 | z3 | z4, 0);
	end
	$display("-- 0x45: the data words are the command word's snapshot");
	txn_begin; word(16'h0245, h, z0);
	want = ffb[2]; ffb[2] = 56'h03_7FFF_FF_EE_DD_CC;
	word(0, a, z1); word(0, b, z2); word(0, c, z3); txn_end;
	check("0x45: the request changed after the command word: the old words", {h, a, b, c}, {8'hFB, want[55:0]});
	txn_begin; word(16'h0245, h, z0); word(0, a, z1); word(0, b, z2); word(0, c, z3); txn_end;
	check("0x45: the next read: the new words", {h, a, b, c}, 64'hFB03_7FFF_FFEE_DDCC);
	$display("-- 0x45: player 6 has no header");
	txn_begin; word(16'h0645, h, z0); txn_end;
	check("0x45 player 6: header 0", h, 0);
	$display("-- 0x45 changes no trigger");
	check("0x45: the triggers as 0x46 left them, FFB=1 as FFB=0", trig, trign);

	if (fails == 0) $display("PASSED: %0d checks, 0 failures", checks);
	else $display("FAILED: %0d checks, %0d failures", checks, fails);
	$finish;
end

initial begin #1000000; $display("FAILED: timeout"); $finish; end

endmodule
`default_nettype wire
