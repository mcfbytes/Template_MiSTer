// SPDX-License-Identifier: GPL-3.0-or-later
// A bench Si5332: 256 registers behind an auto-incrementing pointer; 0x09-0x0C (USER_SCRATCH0-3) take writes, the
// rest are read-only. Counts every data byte received (`data_w`), those to read-only registers (`ro_w`), pointers.
// TRIM = 1 (v3): the board's dump (MEMH), ID1's two banks and 0x35 writable, OUT0's period from the live bank, and
// counters for every route A rule a write breaks (`bad`), checked at the write and at each flip.
`timescale 1ns/1ps
module si5332_model #(parameter [6:0] ADDR = 7'h6A, parameter [7:0] NACK_PTR_FROM = 8'hF0, parameter TRIM = 0,
                      parameter MEMH = "", parameter real FLIP_MIN_NS = 1.0e6)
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
	if (TRIM) begin for (i = 0; i < 256; i = i + 1) regs[i] = 8'h00; $readmemh(MEMH, regs, 0, 193); end
end
function automatic scratch(input [7:0] r); scratch = r >= 8'h09 && r <= 8'h0C; endfunction

// v3: ID1's banks. D = (INTG + RES/DEN)/128 (13.1); OUT0 = 2500 MHz / D with R = 1
integer bad = 0, flips = 0, act_w = 0, bank_w = 0, rb_fault = 0;
reg [5:0] wmask [0:1];        // bytes written into each bank since it was last live
realtime t_flip = -1.0e9;
initial begin wmask[0] = 0; wmask[1] = 0; end
function automatic real dval(input integer b);   // bank b's D
	integer o, ii, rr, dd;
begin
	o = b ? 8'h5A : 8'h4E;
	ii = {regs[o][6:0], regs[o + 1]}; rr = {regs[o + 2][6:0], regs[o + 3]}; dd = {regs[o + 4][6:0], regs[o + 5]};
	dval = dd == 0 ? 0.0 : (ii + (1.0 * rr) / dd) / 128.0;
end
endfunction
function automatic integer live_b; live_b = regs[8'h35][7]; endfunction
function automatic real period_ns; period_ns = dval(live_b()) / 2.5; endfunction   // 1 / (2500 MHz / D)
function automatic tw(input [7:0] r);   // a register the v3 model takes writes to
	tw = TRIM && ((r >= 8'h4E && r <= 8'h53) || (r >= 8'h5A && r <= 8'h5F) || r == 8'h35);
endfunction
task automatic twrite(input [7:0] r, input [7:0] d);
	integer b, ob, ii, rr, dd;
	real dn, dl;
begin
	if (r == 8'h35) begin
		if (d != 8'h00 && d != 8'h80) begin bad = bad + 1; $display("  si5332: 0x35 <- 0x%h", d); end
		ob = live_b(); b = d[7];
		if (b != ob) begin
			o_chk(b);
			dl = dval(ob); dn = 0;
			ii = {regs[b ? 8'h5A : 8'h4E][6:0], regs[(b ? 8'h5A : 8'h4E) + 1]};
			rr = {regs[(b ? 8'h5A : 8'h4E) + 2][6:0], regs[(b ? 8'h5A : 8'h4E) + 3]};
			dd = {regs[(b ? 8'h5A : 8'h4E) + 4][6:0], regs[(b ? 8'h5A : 8'h4E) + 5]};
			if (dd != 32767 || ii < 6387 || ii > 6412 || rr >= dd) begin bad = bad + 1; $display("  si5332: flip to %0d/%0d/%0d", ii, rr, dd); end
			else if ((ii * 32767.0 + rr) - dl * 128.0 * 32767.0 > 32767.5 || dl * 128.0 * 32767.0 - (ii * 32767.0 + rr) > 32767.5) begin
				bad = bad + 1; $display("  si5332: flip step %0.3f counts", (ii * 32767.0 + rr) / 32767.0 - dl * 128.0);
			end
			if ($realtime - t_flip < FLIP_MIN_NS) begin bad = bad + 1; $display("  si5332: flips %0.0f ns apart", $realtime - t_flip); end
			t_flip = $realtime; flips = flips + 1; wmask[ob] = 6'd0;
		end
		regs[r] = d;
	end
	else begin
		b = r >= 8'h5A; bank_w = bank_w + 1;
		if (b == live_b()) begin act_w = act_w + 1; bad = bad + 1; $display("  si5332: write to the live bank, 0x%h", r); end
		wmask[b][r - (b ? 8'h5A : 8'h4E)] = 1'b1;
		regs[r] = (rb_fault && r == 8'h5D) ? d & 8'hFE : d;
	end
end
endtask
task automatic o_chk(input integer b);
	if (wmask[b] != 6'h3F) begin bad = bad + 1; $display("  si5332: flip to bank %0d with bytes 0x%h written", b, wmask[b]); end
endtask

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
				if (tw(ptr)) begin if (!nack_data) twrite(ptr, sh); end
				else if (!scratch(ptr)) ro_w = ro_w + 1;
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
