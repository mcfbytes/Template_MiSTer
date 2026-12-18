// SPDX-License-Identifier: GPL-3.0-or-later
// A bench ADV7513 on the I2C pins, as far as de25_hdmi_out uses it: the 7-bit address 0x39 (0x72 write, 0x73 read).
// ADDR moves it, so a second instance at 0x2E stands in for the board's AMC6821 fan controller (writes only).
// A write is START 0x72 reg value STOP; a read is START 0x72 reg, a repeated START, 0x73, one byte from the chip, the
// master's NACK, STOP. Anything else this master must never do counts in perr: a START, repeated START or STOP inside
// a byte; a repeated START other than after a two-byte write; a write of other than three bytes; a third byte in a read
// transaction; the master ACKing the read byte; a clock after the read's NACK before its STOP. It records every
// register write (wlog) and every read (rlog) as {reg, value}, keeps a register file the reads are served from, ACKs
// only while nack_all is 0, and drives int_n low while irq is set; a write of 1s to 0x96 clears irq (the chip's
// interrupt bits are cleared by writing 1 to them) unless int_stuck is set.
// The instance at 0x39 also checks the bus against Standard-mode's minimums (NXP UM10204 table 10), scaled by
// 100 kHz / I2C_HZ (the master's nominal rate; at 100 kHz they are the table's own): tHD;STA 4.0 us, tSU;STA 4.7,
// tSU;STO 4.0, tLOW 4.7, tHIGH 4.0, tBUF 4.7 and an SCL period of 10 us. It prints the first violation of each as
// "FAIL i2c timing: <param> <measured>" and counts all of them in terr. The benches run 2 MHz (hdmi_tb, top_tb).
// A bench sets tmon_off while the master is in reset: a transaction its reset cuts is no timing, and no interval
// spans the reset (every time is forgotten when tmon_off falls).
`timescale 1ns/1ps
module adv7513_model #(parameter [6:0] ADDR = 7'h39, parameter integer I2C_HZ = 2_000_000)
(
	inout wire  scl,
	inout wire  sda,
	output wire int_n
);
reg        sda_lo = 1'b0;
assign sda   = sda_lo ? 1'b0 : 1'bz;
reg        irq = 1'b0, int_stuck = 1'b0, nack_all = 1'b0;
assign int_n = irq ? 1'b0 : 1'bz;

reg  [7:0] regs [0:255];
reg [15:0] wlog [0:4095];
reg [15:0] rlog [0:4095];
integer    nw = 0, nr = 0, perr = 0, nstart = 0;
integer    i;
initial for (i = 0; i < 256; i = i + 1) regs[i] = 8'h00;

localparam [2:0] P_IDLE = 0, P_RX = 1, P_ACK = 2, P_TX = 3, P_MACK = 4, P_DONE = 5;
reg  [2:0] ph = P_IDLE;
reg        in_txn = 1'b0, sel = 1'b0, rd = 1'b0, ptr_set = 1'b0;
integer    rb = 0, tb = 0, bytec = 0;
reg  [7:0] sh = 8'd0, ptr = 8'd0, txd = 8'd0;
reg        tent = 1'b0, have = 1'b0;   // the bit sampled at SCL's rise, committed at its fall (a START or STOP between
                                       // the two is no bit)
reg [8*80-1:0] why = 0;
task automatic bad(input [8*80-1:0] w); begin
	if (perr == 0) begin why = w; $display("  adv7513_model: protocol error at %0t: %0s", $time, w); end
	perr = perr + 1;
end endtask

// START and repeated START: SDA falls while SCL is high
always @(negedge sda) if (scl === 1'b1) begin
	if ((ph == P_RX && rb != 0) || ph == P_ACK || ph == P_TX || ph == P_MACK) bad("START inside a byte");
	else if (in_txn && !(bytec == 2 && !rd && ptr_set)) bad("repeated START not after a two-byte write");
	nstart = nstart + 1;
	have = 1'b0;
	if (!(in_txn && bytec == 2 && !rd)) ptr_set = 1'b0;   // a repeated START keeps the pointer just written
	in_txn = 1'b1; ph = P_RX; rb = 0; bytec = 0; sel = 1'b0; rd = 1'b0; sda_lo <= 1'b0;
end
// STOP: SDA rises while SCL is high
always @(posedge sda) if (scl === 1'b1) begin
	if (!in_txn) bad("STOP with no transaction");
	else if ((ph == P_RX && rb != 0) || ph == P_ACK || ph == P_TX || ph == P_MACK) bad("STOP inside a byte");
	else if (sel && !rd && bytec != 3) bad("a write of other than three bytes");
	else if (sel && rd && ph != P_DONE) bad("a read STOPped before its byte and NACK");
	in_txn = 1'b0; ph = P_IDLE; ptr_set = 1'b0; sda_lo <= 1'b0; have = 1'b0;
end
always @(posedge scl) begin
	case (ph)
		P_RX: if (rb < 8) begin tent = sda === 1'b1; have = 1'b1; end
		P_MACK: if (sda !== 1'b1) bad("the master ACKed the read byte");
		P_IDLE: bad("a clock outside a transaction");
		default: ;
	endcase
end
always @(negedge scl) begin
	case (ph)
		P_RX: if (have) begin
			sh = {sh[6:0], tent}; rb = rb + 1; have = 1'b0;
			if (rb == 8) begin
			case (bytec)
				0: begin
					sel = sh[7:1] == ADDR && !nack_all;
					rd  = sh[0];
					if (rd && sel && !ptr_set) bad("a read with no register pointer set before the repeated START");
				end
				1: begin ptr = sh; ptr_set = 1'b1; end
				2: if (!rd && sel) begin
					regs[ptr] = sh;
					wlog[nw]  = {ptr, sh}; nw = nw + 1;
					if (ptr == 8'h96 && sh != 8'h00 && !int_stuck) irq = 1'b0;
				end
				default: if (sel) bad("a fourth byte");
			endcase
			bytec = bytec + 1;
			ph = P_ACK; sda_lo <= sel;
			end
		end
		P_ACK: begin   // the end of the ACK clock
			if (sel && rd) begin
				txd = regs[ptr]; rlog[nr] = {ptr, txd}; nr = nr + 1;
				tb = 7; sda_lo <= ~txd[7]; ph = P_TX;
			end
			else begin sda_lo <= 1'b0; ph = P_RX; rb = 0; end
		end
		P_TX: if (tb == 0) begin sda_lo <= 1'b0; ph = P_MACK; end
		      else begin tb = tb - 1; sda_lo <= ~txd[tb]; end
		P_MACK: ph = P_DONE;
		P_DONE: bad("a clock after the read's NACK");   // a STOP's own SCL rise is no clock: it never falls
		default: ;
	endcase
end

// Standard-mode timing, the master's (the model's own SDA changes follow SCL's fall, never with SCL high)
localparam real TS = 100_000.0 / I2C_HZ;   // ns of this bus per ns of a 100 kHz one
integer    terr = 0;
reg  [6:0] tseen = 7'd0;   // a violation of that parameter has been printed
realtime   t_sclr = -1, t_sclf = -1, t_sta = -1, t_sto = -1, t_per = -1;
reg        tmon_off = 1'b0;
task automatic tmin(input integer k, input string what, input realtime got, input realtime min_ns); begin
	if (got < min_ns * TS) begin
		if (!tseen[k]) $display("FAIL i2c timing: %0s %0.3f ns, below %0.3f ns (%0.1f us at 100 kHz) at %0t", what, got,
		                        min_ns * TS, min_ns / 1000.0, $time);
		tseen[k] = 1'b1;
		terr = terr + 1;
	end
end endtask
generate if (ADDR == 7'h39) begin : tmon
always @(negedge tmon_off) begin t_sclr = -1; t_sclf = -1; t_sta = -1; t_sto = -1; t_per = -1; end
always @(negedge sda) if (scl === 1'b1 && !tmon_off) begin   // START or repeated START
	if (t_sclr >= 0) tmin(1, "tSU;STA", $realtime - t_sclr, 4700.0);
	if (t_sto >= 0 && t_sto > t_sclr) tmin(5, "tBUF", $realtime - t_sto, 4700.0);
	t_sta = $realtime;
end
always @(posedge sda) if (scl === 1'b1 && !tmon_off) begin   // STOP
	if (t_sclr >= 0) tmin(2, "tSU;STO", $realtime - t_sclr, 4000.0);
	t_sto = $realtime;
end
always @(posedge scl) if ($time > 0 && !tmon_off) begin
	if (t_sclf >= 0) tmin(3, "tLOW", $realtime - t_sclf, 4700.0);
	if (t_per >= 0) tmin(6, "SCL period", $realtime - t_per, 10000.0);
	t_sclr = $realtime; t_per = $realtime;
end
always @(negedge scl) if ($time > 0 && !tmon_off) begin
	if (t_sclr >= 0) tmin(4, "tHIGH", $realtime - t_sclr, 4000.0);
	if (t_sta >= 0) tmin(0, "tHD;STA", $realtime - t_sta, 4000.0);
	t_sclf = $realtime; t_sta = -1;
end
end endgenerate
endmodule
