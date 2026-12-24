//============================================================================
//
//  LTC2308 controller
//  Copyright (C) 2019 Sorgelig
//
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================


`ifdef MISTER_DE25
// The DE25-Nano's ADC, a TI TLA2518 (docs/DE25-ADC.md): ADC_BUS is {SCLK, SDO, SDI, CS_n}. The ports, the order of the
// channels and the delay of a sample are the LTC2308's below; dout is in mV as there, but ends at 3399.
module ltc2308 #(parameter NUM_CH = 2, ADC_RATE = 96000, CLK_RATE = 50000000)
(
	input        reset,
	input        clk,

	inout  [3:0] ADC_BUS,

	output reg   dout_sync = 0,             // toggle with every ADC round
	output reg   [(NUM_CH*12)-1:0] dout = 0 // 12 bits per channel (unsigned)
);

localparam        TCONV = CLK_RATE/1500000 + 2;           // clocks of CS high: a conversion is 600 ns at most
localparam        HALF  = (CLK_RATE + 49999999)/50000000; // clocks in half an SCLK: 20 ns or more
localparam        WAIT  = ADC_RATE/160 + 1;               // samples in 6.25 ms: the chip's reset is 5 ms at most
localparam        LAST  = 2*WAIT + 4;
localparam        BW    = $clog2(LAST + 1);
localparam  [2:0] TOPCH = NUM_CH - 1;
localparam [11:0] MV    = 12'd3400;                       // the chip's supply, which is its full scale

reg          cs = 0;       // high: CS_n low
reg          sck = 0;
reg   [23:0] cmd = 0;
wire         sdi = ADC_BUS[2];

assign ADC_BUS[3] = sck;
assign ADC_BUS[1] = cmd[23];
assign ADC_BUS[0] = ~cs;

reg  [31:0] sum = 0;
wire [31:0] next_sum = sum + ADC_RATE;
reg         due = 0;

// 0: reset the chip; WAIT+1: calibrate its offset; LAST-2 and LAST-1: two frames to fill the pipeline; LAST: run
reg  [BW-1:0] boot = 0;
wire          run  = (boot == LAST);
wire          conv = (boot >= LAST-2);
reg           keep = 0;    // this frame's result is wanted

reg   [2:0] pin = 0;       // the channel this frame reads
reg   [2:0] ch  = 0;       // the channel it selects, for the frame after the next
wire  [2:0] next_pin = (pin == TOPCH) ? 3'd0 : (pin + 1'd1);
// the first of the two frames sets the channel order: a reset from another clock can clear only some bits of boot
wire        first    = (boot == LAST-2);
wire  [2:0] sel      = first ? TOPCH : ch;
wire  [2:0] next_sel = (sel == TOPCH) ? 3'd0 : (sel + 1'd1);

reg   [7:0] tconv  = 0;
reg   [2:0] half   = 0;
reg   [4:0] bitcnt = 0;

// code * MV, one bit at a time, first bit first; [23:12] is code * MV / 4096
reg  [23:0] acc = 0;
wire [23:0] next_acc = {acc[22:0], 1'b0} + (sdi ? MV : 12'd0);

always @(posedge clk) begin
	if(tconv) begin
		tconv <= tconv - 1'd1;
		half  <= HALF[2:0];
		if(tconv == 1 && bitcnt) cs <= 1;
	end
	else if(bitcnt) begin
		half <= half - 1'd1;
		if(half == 1) begin
			half <= HALF[2:0];
			sck  <= ~sck;
			if(sck) begin
				// SDO's bit has had a whole SCLK since the edge that sent it
				acc    <= next_acc;
				cmd    <= cmd<<1;
				bitcnt <= bitcnt - 1'd1;
				if(bitcnt == 13 && keep) begin
					dout[pin*12 +:12] <= next_acc[23:12];
					pin <= next_pin;
				end
			end
		end
	end
	else if(due) begin
		// CS_n rises: the chip samples the input, and obeys the frame before
		due   <= 0;
		cs    <= 0;
		tconv <= TCONV[7:0];
		acc   <= 0;
		keep  <= run;
		if(!run) boot <= boot + 1'd1;

		if(boot == 0) begin
			cmd    <= 24'h080101;                 // GENERAL_CFG: RST
			bitcnt <= 24;
		end
		if(boot == WAIT+1) begin
			cmd    <= 24'h080102;                 // GENERAL_CFG: CAL
			bitcnt <= 24;
		end
		if(conv) begin
			cmd    <= {8'h08, 8'h11, 5'd0, sel};  // CHANNEL_SEL
			bitcnt <= 24;
			ch     <= next_sel;
		end
		if(first) pin <= TOPCH;
		if(run && !next_pin) dout_sync <= ~dout_sync;
	end

	sum <= next_sum;
	if(next_sum >= CLK_RATE) begin
		sum <= next_sum - CLK_RATE;
		due <= 1;
	end

	// a frame or a start-up that is under way goes on: the chip never sees a cut frame, or one in its own reset
	if(reset) begin
		sum  <= 0;
		due  <= 0;
		keep <= 0;
		dout <= 0;
		if(run) boot <= 0;
	end
end

endmodule
`else
// NUM_CH 1..8
// Sampling rate = ADC_RATE/NUM_CH
// ADC_RATE max is ~500KHz
// CLK_RATE max is ~80MHz
module ltc2308 #(parameter NUM_CH = 2, ADC_RATE = 96000, CLK_RATE = 50000000)
(
	input        reset,
	input        clk,

	inout  [3:0] ADC_BUS,

	output reg   dout_sync,             // toggle with every ADC round
	output reg   [(NUM_CH*12)-1:0] dout // 12 bits per channel (unsigned)
);

localparam TCONV = CLK_RATE/625000;

reg  sck;
wire sdo = cfg[5];

assign ADC_BUS[3] = sck;
wire   sdi = ADC_BUS[2];
assign ADC_BUS[1] = sdo;
assign ADC_BUS[0] = convst;

reg         convst;
reg   [5:0] cfg;

reg  [31:0] sum;
wire [31:0] next_sum = sum + ADC_RATE;

reg   [2:0] pin;
wire  [2:0] next_pin = (pin == (NUM_CH-1)) ? 3'd0 : (pin + 1'd1);

always @(posedge clk) begin
	reg  [7:0] tconv;
	reg  [3:0] bitcnt;
	reg [10:0] adcin;

	convst <= 0;

	if(reset) begin
		sum    <= 0;
		tconv  <= 0;
		bitcnt <= 0;
		sck    <= 0;
		cfg    <= 0;
		dout   <= 0;
		pin    <= NUM_CH[2:0]-1'd1;
	end
	else begin
		sum <= next_sum;
		if(next_sum >= CLK_RATE) begin
			sum    <= next_sum - CLK_RATE;
			tconv  <= TCONV[7:0];
			convst <= 1;
			bitcnt <= 12;
			cfg    <= {1'b1, next_pin[0], next_pin[2:1], 1'b1, 1'b0};
			if(!next_pin) dout_sync <= ~dout_sync;
		end

		if(tconv) tconv <= tconv - 1'd1;
		else if(bitcnt) begin
			sck <= ~sck;

			if(sck) cfg <= cfg<<1;
			else begin
				adcin <= {adcin[9:0],sdi};
				bitcnt <= bitcnt - 1'd1;
				if(bitcnt == 1) begin
					dout[pin*12 +:12] <= {adcin,sdi};
					pin <= next_pin;
				end
			end
		end
		else sck <= 0;
	end
end

endmodule
`endif

module ltc2308_tape #(parameter HIST_LOW = 16, HIST_HIGH = 64, ADC_RATE = 48000, CLK_RATE = 50000000, NUM_CH = 1)
(
	input         reset,
	input         clk,

	inout  [3:0]  ADC_BUS,
	output reg    dout,
	output        active,
	output        adc_sync,
	output [(NUM_CH*12)-1:0] adc_data
);

ltc2308 #(NUM_CH, ADC_RATE, CLK_RATE) adc
(
	.reset(reset),
	.clk(clk),

	.ADC_BUS(ADC_BUS),
	.dout(adc_data),
	.dout_sync(adc_sync)
);

always @(posedge clk) begin
	reg [13:0] data1,data2,data3,data4, sum;
	reg adc_sync_d;

	adc_sync_d<=adc_sync;
	if(adc_sync_d ^ adc_sync) begin
		data1 <= data2;
		data2 <= data3;
		data3 <= data4;
		data4 <= adc_data[11:0];

		sum <= data1+data2+data3+data4;

		if(sum[13:2]<HIST_LOW)  dout <= 0;
		if(sum[13:2]>HIST_HIGH) dout <= 1;
	end
end

`ifdef MISTER_DE25
reg [1:0] act;     // Quartus Prime Pro wants the declaration first
`endif
assign active = |act;

`ifndef MISTER_DE25
reg [1:0] act;
`endif
always @(posedge clk) begin
	reg [31:0] onesec;
	reg old_dout;

	onesec <= onesec + 1;
	if(onesec>CLK_RATE) begin
		onesec <= 0;
		if(act) act <= act - 1'd1;
	end

	old_dout <= dout;
	if(old_dout ^ dout) act <= 2;
end

endmodule
