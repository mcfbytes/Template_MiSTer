// SPDX-License-Identifier: GPL-3.0-or-later
// The two ADC chips sys/ltc2308.sv speaks to, for tb/de25/adc_tb.sv. The DE25-Nano's TLA2518, from TI SBAS980B
// (docs/DE25-ADC.md has the page of each number), and the DE10-Nano's LTC2308, from Linear 2308fc.
// mv: the eight inputs in mV, 16 bits signed each. last/prev[c]: channel c's newest sample and the one before, in mV.
`timescale 1ns/1ps
`default_nettype none

module tla2518_model
(
	input  wire         cs_n,
	input  wire         sclk,
	input  wire         sdi,
	output reg          sdo = 1'bz,
	input  wire [127:0] mv
);

integer errors = 0;
integer last[0:7], prev[0:7];
integer ch, v, code;

// what another image can have left: every register but the SPI mode away from its default
reg  [7:0] data_cfg = 8'h80, osr = 8'h03, pin_cfg = 8'hFF, seq = 8'h02, chsel = 8'h05;
reg        cal = 1'b0;
reg [23:0] sh = 0, out = 0;
reg [11:0] res = 0;
integer    nb = 0;
reg        seen = 1'b0;
real       t_csr = -1.0e9, t_csf = -1.0e9, t_skr = -1.0e9, t_skf = -1.0e9, t_sdi = -1.0e9, busy = -1.0e9;

integer i;
initial for(i = 0; i < 8; i = i + 1) begin last[i] = 0; prev[i] = 0; end

task err(input [8*48-1:0] what);
	begin
		errors = errors + 1;
		if(errors < 10) $display("FAIL tla2518 at %0t: %0s", $time, what);
	end
endtask

always @(sdi) begin
	if(!cs_n && nb > 0 && $realtime - t_skr < 2.0) err("SDI hold");
	t_sdi = $realtime;
end

always @(negedge cs_n) begin
	if($realtime - t_csr < 600.0) err("CS_n fell in a conversion");
	if($realtime < busy) err("a frame in the reset or the calibration");
	if(sclk !== 1'b0) err("SCLK not low at CS_n's fall");
	seen = 1'b1; nb = 0; t_csf = $realtime;
	out = {res, 12'd0};
	sdo = 1'bx;
	sdo <= #15 out[23];
end

always @(posedge sclk) if(!cs_n) begin
	if($realtime - t_sdi < 1.5) err("SDI setup");
	if($realtime - t_csf < 3.5) err("CS_n to SCLK");
	if(nb > 0 && $realtime - t_skf < 7.5) err("SCLK low time");
	if(nb > 0 && $realtime - t_skr < 16.67) err("SCLK period");
	if(sdi === 1'bx) err("SDI unknown");
	sh = {sh[22:0], sdi}; nb = nb + 1; t_skr = $realtime;
end

always @(negedge sclk) if(!cs_n) begin
	if($realtime - t_skr < 7.5) err("SCLK high time");
	t_skf = $realtime;
	out = out << 1;
	sdo = 1'bx;
	sdo <= #16 out[23];
end

always @(posedge cs_n) if(seen) begin
	seen = 1'b0;
	sdo <= #15 1'bz;
	if(nb != 24) err("a frame that is not 24 clocks");
	if($realtime - t_skf < 6.0) err("SCLK to CS_n");
	if($realtime - (t_csr + 600.0) < 400.0) err("acquisition time");
	// the sample: of the channel selected before this frame
	ch = (seq[1:0] == 2'd0) ? chsel[2:0] : 7;
	v = $signed(mv[ch*16 +: 16]);
	prev[ch] = last[ch]; last[ch] = v;
	if(v < 0) v = 0;
	code = (v*4096)/3400 + (cal ? 0 : 40);
	if(code > 4095) code = 4095;
	if(pin_cfg[ch]) code = 0;
	if(data_cfg[7]) code = 12'hA5A;
	if(osr[2:0] != 0) code = 12'hABC;
	res = code[11:0];
	t_csr = $realtime;
	// this frame's command
	if(nb == 24 && $realtime >= busy) case(sh[23:16])
		8'h00: ;
		8'h08: case(sh[15:8])
			8'h01: begin
				if(sh[0]) begin
					data_cfg = 0; osr = 0; pin_cfg = 0; seq = 0; chsel = 0; cal = 1'b0;
					busy = $realtime + 5.0e6;
				end
				// TI gives no time for the calibration: the reset's is assumed
				else if(sh[1]) begin cal = 1'b1; busy = $realtime + 5.0e6; end
			end
			8'h02: data_cfg = sh[7:0];
			8'h03: osr      = sh[7:0];
			8'h05: pin_cfg  = sh[7:0];
			8'h10: seq      = sh[7:0];
			8'h11: chsel    = sh[7:0];
			default: err("a write to a register that is not modelled");
		endcase
		default: err("an unknown opcode");
	endcase
end

endmodule

module ltc2308_model
(
	input  wire         convst,
	input  wire         sck,
	input  wire         sdi,
	output reg          sdo = 1'bz,
	input  wire [127:0] mv
);

integer errors = 0;
integer last[0:7], prev[0:7];
integer ch = 0, v, nb = 99;
reg [11:0] out = 0;
reg  [5:0] sh = 0;
real       t_conv = -1.0e9;

integer i;
initial for(i = 0; i < 8; i = i + 1) begin last[i] = 0; prev[i] = 0; end

task err(input [8*48-1:0] what);
	begin
		errors = errors + 1;
		if(errors < 10) $display("FAIL ltc2308 at %0t: %0s", $time, what);
	end
endtask

always @(posedge convst) if($realtime > 0) begin
	v = $signed(mv[ch*16 +: 16]);
	prev[ch] = last[ch]; last[ch] = v;
	if(v < 0) v = 0;
	if(v > 4095) v = 4095;
	out = v[11:0];
	t_conv = $realtime; nb = 0;
	sdo = 1'bx;
	sdo <= #1300 out[11];
end

always @(posedge sck) begin
	if($realtime - t_conv < 1300.0) err("SCK in a conversion");
	if(nb < 6) sh = {sh[4:0], sdi};
	nb = nb + 1;
	if(nb == 6) ch = {sh[3], sh[2], sh[4]};
end

always @(negedge sck) begin
	out = out << 1;
	sdo = 1'bx;
	sdo <= #12.5 out[11];
end

endmodule
`default_nettype wire
