// SPDX-License-Identifier: GPL-3.0-or-later
// A bench I2C slave: registers behind an 8-bit pointer (a write's first byte), optional stretch. Counts pointer and
// data writes, write addressings while `owned` (the probe holds the bus), and protocol errors.
`timescale 1ns/1ps
module i2c_slave_model #(parameter [6:0] ADDR = 7'h6A, parameter integer STRETCH_NS = 0)
(
	inout wire scl,
	inout wire sda,
	input wire owned
);
reg sda_lo = 1'b0, scl_lo = 1'b0;
assign sda = sda_lo ? 1'b0 : 1'bz;
assign scl = scl_lo ? 1'b0 : 1'bz;

reg  [7:0] regs [0:255];
integer    i;
initial for (i = 0; i < 256; i = i + 1) regs[i] = ADDR ^ i[7:0];

integer ptr_w = 0, data_w = 0, ptr_w_own = 0, data_w_own = 0, wsel_own = 0, reads = 0, perr = 0;
reg  [7:0] ptr = 8'd0;

localparam P_IDLE = 0, P_RX = 1, P_ACK = 2, P_TX = 3, P_MACK = 4, P_WAIT = 5;
integer ph = P_IDLE, bitc = 0, bytec = 0, tb = 0;
reg sel = 1'b0, rd = 1'b0, macked = 1'b0;
reg [7:0] sh = 8'd0, txd = 8'd0;

always @(negedge sda) if (scl === 1'b1) begin
	if (ph == P_RX && bitc > 1 || ph == P_TX || ph == P_ACK) begin perr = perr + 1; $display("  slave %h: START inside a byte at %0t ph %0d bitc %0d bytec %0d", ADDR, $time, ph, bitc, bytec); end
	ph = P_RX; bitc = 0; bytec = 0; sel = 1'b0; rd = 1'b0; sda_lo <= 1'b0;
end
always @(posedge sda) if (scl === 1'b1) begin
	if (ph == P_RX && bitc > 1 || ph == P_TX || ph == P_ACK) begin perr = perr + 1; $display("  slave %h: STOP inside a byte at %0t ph %0d bitc %0d bytec %0d", ADDR, $time, ph, bitc, bytec); end
	ph = P_IDLE; sda_lo <= 1'b0;
end
always @(posedge scl) begin
	if (ph == P_RX) begin sh = {sh[6:0], sda === 1'b1}; bitc = bitc + 1; end
	else if (ph == P_MACK) macked = (sda !== 1'b1);
end
always @(negedge scl) begin
	case (ph)
		P_RX: if (bitc == 8) begin
			bitc = 0;
			if (bytec == 0) begin
				sel = sh[7:1] == ADDR; rd = sh[0];
				if (sel && !rd && owned) wsel_own = wsel_own + 1;
			end
			else if (sel && bytec == 1) begin
				ptr = sh; ptr_w = ptr_w + 1; if (owned) ptr_w_own = ptr_w_own + 1;
			end
			else if (sel) begin
				regs[ptr] = sh; ptr = ptr + 8'd1; data_w = data_w + 1; if (owned) data_w_own = data_w_own + 1;
			end
			bytec = bytec + 1;
			if (sel) begin sda_lo <= 1'b1; ph = P_ACK; end else ph = P_WAIT;
		end
		P_ACK: if (rd) begin
			txd = regs[ptr]; ptr = ptr + 8'd1; reads = reads + 1; tb = 7; sda_lo <= ~txd[7]; ph = P_TX;
		end
		else begin sda_lo <= 1'b0; ph = P_RX; end
		P_TX: if (tb == 0) begin sda_lo <= 1'b0; ph = P_MACK; end
		      else begin tb = tb - 1; sda_lo <= ~txd[tb]; end
		P_MACK: if (macked) begin txd = regs[ptr]; ptr = ptr + 8'd1; reads = reads + 1; tb = 7; sda_lo <= ~txd[7]; ph = P_TX; end
		        else ph = P_WAIT;
		default: ;
	endcase
end
// clock stretching: hold SCL low for STRETCH_NS after each falling edge inside a selected transfer
always @(negedge scl) if (STRETCH_NS > 0 && sel && ph != P_IDLE && ph != P_WAIT) begin
	scl_lo = 1'b1; #(STRETCH_NS) scl_lo = 1'b0;
end
endmodule
