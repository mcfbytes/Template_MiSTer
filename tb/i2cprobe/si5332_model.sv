// SPDX-License-Identifier: GPL-3.0-or-later
// A bench Si5332: 256 registers behind an auto-incrementing pointer; 0x09-0x0C (USER_SCRATCH0-3) take writes, the
// rest are read-only. Counts every data byte received (`data_w`), those to read-only registers (`ro_w`), pointers.
`timescale 1ns/1ps
module si5332_model #(parameter [6:0] ADDR = 7'h6A, parameter [7:0] NACK_PTR_FROM = 8'hF0)
(
	inout wire scl,
	inout wire sda,
	input wire nack_data,          // NACK every data byte (it is still counted, not stored)
	input wire nack_rd,            // NACK address+READ
	input wire [31:0] stretch_ns   // hold SCL low this long after each falling edge of a selected transfer
);
reg sda_lo = 1'b0, scl_lo = 1'b0;
assign sda = sda_lo ? 1'b0 : 1'bz;
assign scl = scl_lo ? 1'b0 : 1'bz;

reg  [7:0] regs [0:255];
integer    i;
initial begin
	for (i = 0; i < 256; i = i + 1) regs[i] = 8'h5A ^ i[7:0] ^ {i[3:0], i[7:4]};
	// the board's identity (v1's read, 2026-12-08), which the host's identity latch compares
	regs[8'h07] = 8'h02; regs[8'h0E] = 8'h21; regs[8'h0F] = 8'h01; regs[8'h10] = 8'h38; regs[8'h11] = 8'h66;
	regs[8'h12] = 8'h01; regs[8'h21] = 8'h6A;
	for (i = 9; i <= 12; i = i + 1) regs[i] = 8'h00;
end
function automatic scratch(input [7:0] r); scratch = r >= 8'h09 && r <= 8'h0C; endfunction

integer ptr_w = 0, data_w = 0, ro_w = 0, scr_w = 0, reads = 0, perr = 0;
reg  [7:0] ptr = 8'd0;

localparam P_IDLE = 0, P_RX = 1, P_ACK = 2, P_TX = 3, P_MACK = 4, P_WAIT = 5;
integer ph = P_IDLE, bitc = 0, bytec = 0, tb = 0;
reg sel = 1'b0, rd = 1'b0, macked = 1'b0, ack_it = 1'b0;
reg [7:0] sh = 8'd0, txd = 8'd0;

always @(negedge sda) if (scl === 1'b1) begin
	if (ph == P_RX && bitc > 1 || ph == P_TX || ph == P_ACK) begin perr = perr + 1; $display("  si5332: START inside a byte at %0t", $time); end
	ph = P_RX; bitc = 0; bytec = 0; sel = 1'b0; rd = 1'b0; sda_lo <= 1'b0;
end
always @(posedge sda) if (scl === 1'b1) begin
	if (ph == P_RX && bitc > 1 || ph == P_TX || ph == P_ACK) begin perr = perr + 1; $display("  si5332: STOP inside a byte at %0t", $time); end
	ph = P_IDLE; sda_lo <= 1'b0;
end
always @(posedge scl) begin
	if (ph == P_RX) begin sh = {sh[6:0], sda === 1'b1}; bitc = bitc + 1; end
	else if (ph == P_MACK) macked = (sda !== 1'b1);
end
always @(negedge scl) begin
	case (ph)
		P_RX: if (bitc == 8) begin
			bitc = 0; ack_it = 1'b0;
			if (bytec == 0) begin
				sel = sh[7:1] == ADDR; rd = sh[0]; ack_it = sel && !(rd && nack_rd);
			end
			else if (sel && bytec == 1) begin
				ptr_w = ptr_w + 1; ack_it = sh < NACK_PTR_FROM; if (ack_it) ptr = sh;
			end
			else if (sel) begin
				data_w = data_w + 1;
				if (!scratch(ptr)) ro_w = ro_w + 1;
				else begin scr_w = scr_w + 1; if (!nack_data) regs[ptr] = sh; end
				ack_it = !nack_data; ptr = ptr + 8'd1;
			end
			bytec = bytec + 1;
			if (ack_it) begin sda_lo <= 1'b1; ph = P_ACK; end else ph = P_WAIT;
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
always @(negedge scl) if (stretch_ns > 0 && sel && ph != P_IDLE && ph != P_WAIT) begin
	scl_lo = 1'b1; #(stretch_ns) scl_lo = 1'b0;
end
endmodule
