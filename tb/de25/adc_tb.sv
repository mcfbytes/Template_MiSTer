// SPDX-License-Identifier: GPL-3.0-or-later
// sys/ltc2308.sv against its chip (tb/de25/adc_models.sv), run by tb/de25/adc.sh. With MISTER_DE25 the DE25's body and
// the TLA2518; without it the DE10's body and the LTC2308, the control: the same checks must pass on both.
//   ADC_TB_TAPE undefined: ltc2308. Every round, each channel's dout is the sample the DE10 gives there, in mV (+-1);
//     the rate; the first round's zeros; RESETS resets at different points of a frame, and one more in the start-up;
//     then resets that clear only some bits of the DE25 body's start-up count (a reset from another clock)
//   ADC_TB_TAPE: ltc2308_tape. Silence with 8 mV of noise, a 1200 Hz tone of 1 V on the ground level, silence again
//   ADC_TB_NORST: the reset port is not connected, as in 11 cores
`timescale 1ns/1ps
module adc_tb;

parameter NUM = 1, RATE = 48000, CLK = 50000000, RESETS = 1, ROUNDS = 60;
localparam real HP = 0.5e9/CLK;
localparam real TR = 1.0e9*NUM/RATE;
`ifdef MISTER_DE25
localparam real TOUT = 8.0, TIN = 5.0;   // FPGA register to chip, chip to FPGA register: guesses on the slow side
localparam integer TOP = 3399;
`else
localparam real TOUT = 2.0, TIN = 2.0;   // the DE10's body takes SDO one clock after SCK falls: it has no more room
localparam integer TOP = 4095;
`endif

reg clk = 0;
always #(HP) clk = ~clk;

reg  reset = 1;
reg  [127:0] mv = 0;
wire [3:0] bus;
wire sync;
wire [NUM*12-1:0] dout;
integer bad = 0;

task fail(input [8*48-1:0] what, input integer a, input integer b);
	begin
		bad = bad + 1;
		if(bad < 10) $display("FAIL adc_tb at %0t: %0s (%0d, %0d)", $time, what, a, b);
	end
endtask

wire sdo;
wire #(TOUT) p_sck = bus[3];
wire #(TOUT) p_sdi = bus[1];
wire #(TOUT) p_cs  = bus[0];
wire #(TIN)  f_sdo = sdo;
assign bus[2] = f_sdo;
`ifdef MISTER_DE25
tla2518_model chip(.cs_n(p_cs), .sclk(p_sck), .sdi(p_sdi), .sdo(sdo), .mv(mv));
`else
ltc2308_model chip(.convst(p_cs), .sck(p_sck), .sdi(p_sdi), .sdo(sdo), .mv(mv));
`endif

`ifndef ADC_TB_TAPE
ltc2308 #(.NUM_CH(NUM), .ADC_RATE(RATE), .CLK_RATE(CLK)) dut
(
`ifndef ADC_TB_NORST
	.reset(reset),
`endif
	.clk(clk), .ADC_BUS(bus), .dout_sync(sync), .dout(dout)
);
initial dut.dout_sync = 1'b0;

// new inputs at random moments
integer k;
always begin
	#(1000 + $urandom_range(0, 9000));
	for(k = 0; k < 8; k = k + 1) mv[k*16 +: 16] = $urandom_range(0, 3900) - 200;
end

integer n = 0, c, want, got, rounds = 0;
real    t_rel = 0, t_old = 0;
always @(sync) if($realtime > 1.0) begin
	#(TOUT + 1.0);                       // the chip has taken the sample this toggle comes with
	n = n + 1; rounds = rounds + 1;
	for(c = 0; c < NUM; c = c + 1) begin
		got = dout[c*12 +: 12];
		// the last channel's result comes in this round's first frame, the others' came in the round before
		want = (c == NUM-1) ? chip.prev[c] : chip.last[c];
		if(want < 0) want = 0;
		if(want > TOP) want = TOP;
		if(n == 1) begin
			if(got !== 0) fail("not 0 at the first round", c, got);
		end
`ifndef MISTER_DE25
		else if(n == 2) ;                // the DE10's first frame reads whatever channel was selected before
`endif
		else if((^dout[c*12 +: 12]) === 1'bx || got > want || got < want-1) fail("value: want, got", want, got);
	end
	if(n > 2 && ($realtime - t_old > TR + 4.2*HP || $realtime - t_old < TR - 4.2*HP)) fail("round period, ns", $realtime - t_old, TR);
`ifdef MISTER_DE25
	if(n == 1 && rounds == 1 && ($realtime - t_rel < 10.0e6 || $realtime - t_rel > 20.0e6))
		fail("start-up time, us", ($realtime - t_rel)/1000, 0);
`endif
	t_old = $realtime;
end

task pulse;
	begin
		@(posedge clk) reset <= 1;
		repeat(3) @(posedge clk);
		if(dout !== 0) fail("dout in reset", dout, 0);
		repeat(200) @(posedge clk);
		reset <= 0; n = 0;
	end
endtask

`ifdef MISTER_DE25
// a reset whose first clock leaves the bits of keep_bits in the count: the start-up goes on from there
task part(input integer keep_bits);
	begin
		@(posedge clk) reset <= 1;
		@(posedge clk);
		#(HP/2.0) if(dut.boot !== 0) fail("the count after a reset", dut.boot, 0);
		dut.boot = dut.LAST & keep_bits;
		repeat(4) @(posedge clk);
		reset <= 0; n = 0;
	end
endtask
`endif

integer r;
initial begin
`ifndef ADC_TB_NORST
	repeat(20) @(posedge clk);
	reset <= 0;
`endif
	t_rel = $realtime;
	wait(n == ROUNDS);
`ifndef ADC_TB_NORST
	for(r = 0; r < RESETS; r = r + 1) begin
		@(sync);
		#(200.0 + r*430.0);              // the conversion, then points of the frame
		pulse;
		if(r == 0) begin
			#(1.0e9/RATE + 1500.0) pulse; // again, in the start-up's first frame
			#(3.0e6) pulse;
		end
		wait(n == 5);
	end
`ifdef MISTER_DE25
	@(sync);
	#(200.0) part(1 << (dut.BW-1));          // the top bit alone
	wait(n == 5);
	@(sync);
	#(200.0) part(dut.LAST-1);               // all but the lowest one: LAST-2 itself in arms A, C, D and E
	wait(n == 5);
`endif
`endif
	if(bad == 0 && chip.errors == 0) $display("PASSED adc_tb: %0d rounds of %0d channel(s)", rounds, NUM);
	else $display("FAILED adc_tb: %0d values, %0d chip errors", bad, chip.errors);
	$finish;
end
`else
wire tape, active;
ltc2308_tape #(.ADC_RATE(RATE), .CLK_RATE(CLK)) dut
(
	.reset(reset), .clk(clk), .ADC_BUS(bus), .dout(tape), .active(active), .adc_sync(sync), .adc_data(dout)
);
initial dut.adc.dout_sync = 1'b0;

reg  tone = 0;
real s;
always #1000 begin
	s = 1000.0*$sin(6.283185307*1200.0*$realtime*1.0e-9);
	mv[15:0] = tone ? $rtoi(s) : $urandom_range(0, 8);
end

integer up = 0, dn = 0;
always @(posedge tape) if($realtime > 1.0) begin up = up + 1; if(!tone || $signed(mv[15:0]) <= 0) fail("tape rises on a low input", mv[15:0], 0); end
always @(negedge tape) if($realtime > 1.0) begin dn = dn + 1; if(tone && $signed(mv[15:0]) > 0) fail("tape falls on a high input", mv[15:0], 0); end

initial begin
	repeat(20) @(posedge clk);
	reset <= 0;
	#20.0e6;
	if(tape !== 0 || active !== 0 || up != 0) fail("not silent before the tone", tape, active);
	tone = 1;
	#50.0e6;                                 // 60 periods
	if(up < 59 || up > 61) fail("rising edges in 60 periods", up, dn);
	if(active !== 1) fail("active", active, 1);
	tone = 0;
	#1.0e6;
	up = 0;
	#5.0e6;
	if(tape !== 0 || up != 0) fail("not silent after the tone", tape, up);
	if(bad == 0 && chip.errors == 0) $display("PASSED adc_tb tape");
	else $display("FAILED adc_tb tape: %0d checks, %0d chip errors", bad, chip.errors);
	$finish;
end
`endif

initial begin
	#200.0e6;
	$display("FAILED adc_tb: timeout");
	$finish;
end

endmodule
