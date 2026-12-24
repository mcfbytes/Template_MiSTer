// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_uart.sv -- part of the DE25-Nano framework (sys/de25)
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

`default_nettype none

//============================================================================
//  de25_uart -- the core's UART_* pins as a 16550 on the LW bridge (MISTER_DE25_UART)
//
//  The registers, the bit timing and every rule are in docs/DE25-UART.md; this is the contract in short.
//   * Registers: a 16550A's with 128-byte FIFOs (Linux: "ns16550a" and fifo-size 128), 32-bit words, data in 7:0.
//   * One bit is 8 x D cycles of clk: with 50 MHz the DE10's D x 160 ns, exactly. D = 0 counts as 65536.
//   * READS OF THIS PAGE CHANGE STATE below offset 0x800. The register bus has no read strobe, so rd_q is made from
//     the bridge's address handshake: it is high in the one cycle whose end samples rdata. Bursts change nothing.
//   * A read that clears bits clears only those it returned, so an event in the cycles between is never lost.
//   * clk is clk_lw and rst is rst_lw (configuration, HPS reset, before the release). The core's reset is not here.
//   * The master's reads are at least three cycles apart, and a read follows an earlier store's data beat by at least
//     two (hps_lw_bridge_a5's fixed cycles, for a CPU that orders its accesses to one device).
//============================================================================

module de25_uart #(
	parameter [8:0] PAGE = 9'h018    // LW address [20:12]
)
(
	input  wire        clk,
	input  wire        rst,          // synchronous
	input  wire        released,

	// the bridge's read address channel: the handshake, the length and the address
	input  wire        ar_hs,
	input  wire  [7:0] arlen,
	input  wire [28:0] araddr,

	// the register bus
	input  wire [20:0] raddr,
	output wire        rsel,         // raddr is in this page
	output reg  [31:0] rdata,
	input  wire [20:0] waddr,
	output wire        wsel,         // waddr is in this page
	input  wire        write,        // lw_gp's win_write: any single-beat store outside the shell page
	input  wire [31:0] wdata,
	input  wire  [3:0] be,

	output reg         irq = 1'b0,   // level high

	// the core's pins, RS-232 levels: idle 1, RTS/CTS/DTR/DSR asserted at 0
	input  wire        core_txd,     // UART_TXD
	input  wire        core_rts,     // UART_RTS, the host's CTS
	input  wire        core_dtr,     // UART_DTR, the host's DSR and DCD
	output reg         core_rxd = 1'b1,   // UART_RXD
	output reg         core_cts = 1'b1,   // UART_CTS, the host's RTS
	output reg         core_dsr = 1'b1    // UART_DSR, the host's DTR
);

////////////////////////////// the page's accesses ///////////////////////////

assign rsel = (raddr[20:12] == PAGE);
assign wsel = (waddr[20:12] == PAGE);

reg        rd_q = 1'b0;              // the cycle in which the firewall samples rdata
always @(posedge clk) rd_q <= ~rst & released & ar_hs & (arlen == 8'd0) & (araddr[28:12] == {8'd0, PAGE});

wire [9:0] rw = raddr[11:2];
wire [9:0] ww = waddr[11:2];
wire       wr = write & wsel & (&be);

localparam [9:0] R_DATA = 10'h000, R_IER = 10'h001, R_IIR = 10'h002, R_LCR = 10'h003, R_MCR = 10'h004,
                 R_LSR = 10'h005, R_MSR = 10'h006, R_SCR = 10'h007,
                 R_ID = 10'h200, R_VERSION = 10'h201, R_LEVELS = 10'h202, R_PINS = 10'h203;

reg  [3:0] ier = 4'd0;
reg  [7:0] lcr = 8'd0;
reg  [5:0] mcr = 6'd0;
reg  [7:0] scr = 8'd0;
reg [15:0] div = 16'd1;
reg        fen = 1'b0;               // FCR bit 0: the FIFOs are on
reg  [1:0] trig = 2'd0;              // FCR bits 7:6

wire       dlab   = lcr[7];
wire       wr_thr = wr & (ww == R_DATA) & ~dlab;
wire       wr_ier = wr & (ww == R_IER) & ~dlab;
wire       wr_fcr = wr & (ww == R_IIR);
wire       tx_clr = wr_fcr & (wdata[2] | (wdata[0] != fen));
wire       rx_clr = wr_fcr & (wdata[1] | (wdata[0] != fen));

always @(posedge clk) begin
	if (rst) begin
		ier   <= 4'd0;
		lcr   <= 8'd0;
		mcr   <= 6'd0;
		scr   <= 8'd0;
		div   <= 16'd1;
		fen   <= 1'b0;
		trig  <= 2'd0;
	end
	else if (wr) case (ww)
		R_DATA:  if (dlab) div[7:0]  <= wdata[7:0];
		R_IER:   if (dlab) div[15:8] <= wdata[7:0]; else ier <= wdata[3:0];
		R_IIR:   begin
			fen  <= wdata[0];
			trig <= wdata[7:6];
		end
		R_LCR:   lcr   <= wdata[7:0];
		R_MCR:   mcr   <= wdata[5:0];
		R_SCR:   scr   <= wdata[7:0];
		default: ;
	endcase
end

/////////////////////////////// the frame ////////////////////////////////////

// The parity bit of a character already cut to its length (LCR 4 even, 5 stick)
function parity(input [7:0] d, input [7:0] l);
	parity = l[5] ? ~l[4] : (^d ^ ~l[4]);
endfunction

wire        pen     = lcr[3];
wire [18:0] bit_n   = {div, 3'b000} - 19'd1;         // 8 D cycles
wire [18:0] half_n  = {1'b0, bit_n[18:1]};           // 4 D cycles, for D = 0 too

//////////////////////////////// core pins in ////////////////////////////////

wire txd_s, rts_s, dtr_s;
lw_sync #(.W(3), .INIT(1'b1)) pin_sync(.clk(clk), .d({core_txd, core_rts, core_dtr}), .q({txd_s, rts_s, dtr_s}));

///////////////////////////////// transmitter ////////////////////////////////

(* ramstyle = "M20K, no_rw_check" *) reg [7:0] tx_mem [0:127];
reg  [6:0] tx_wp = 7'd0, tx_rp = 7'd0;
reg  [7:0] tx_cnt = 8'd0;
reg  [7:0] tx_q;                     // the oldest byte, one cycle after tx_rp or the push that wrote it
reg        tx_rdy = 1'b0;            // tx_q is that byte

reg        tx_busy = 1'b0;
reg [18:0] tx_tmr = 19'd0;
reg  [3:0] tx_n = 4'd0;              // whole bits still to come after this one
reg        tx_half = 1'b0;           // half a stop bit to come after them
reg  [9:0] tx_sh = 10'h3FF;

wire       cts_i;
wire       tx_full = fen ? tx_cnt[7] : (tx_cnt != 8'd0);
wire       tx_push = wr_thr & ~tx_full;
wire       tx_end  = tx_busy & (tx_tmr == 19'd0) & (tx_n == 4'd0) & ~tx_half;
wire       tx_pop  = tx_rdy & (~mcr[5] | cts_i) & (~tx_busy | tx_end);
wire [7:0] tx_cnt_n = tx_clr ? 8'd0 : tx_cnt + {7'd0, tx_push} - {7'd0, tx_pop};

wire [7:0] tx_d    = tx_q & (8'hFF >> (2'd3 - lcr[1:0]));
wire [8:0] tx_ones = 9'h1E0 << lcr[1:0];             // from the bit after the data up: parity, stop
wire [8:0] tx_par0 = 9'h020 << lcr[1:0];
wire [8:0] tx_frm  = ({1'b0, tx_d} | tx_ones) & ~((pen & ~parity(tx_d, lcr)) ? tx_par0 : 9'd0);

always @(posedge clk) begin
	if (tx_push) tx_mem[tx_wp] <= wdata[7:0];
	tx_q <= tx_mem[tx_rp];
end

always @(posedge clk) begin
	if (rst | tx_clr) begin
		tx_wp  <= 7'd0;
		tx_rp  <= 7'd0;
		tx_rdy <= 1'b0;
	end
	else begin
		tx_wp  <= tx_wp + {6'd0, tx_push};
		tx_rp  <= tx_rp + {6'd0, tx_pop};
		tx_rdy <= (tx_cnt != 8'd0) & ~tx_pop;
	end
	tx_cnt <= rst ? 8'd0 : tx_cnt_n;
end

always @(posedge clk) begin
	if (rst) begin
		tx_busy <= 1'b0;
		tx_tmr  <= 19'd0;
		tx_n    <= 4'd0;
		tx_half <= 1'b0;
		tx_sh   <= 10'h3FF;
	end
	else if (tx_pop) begin
		// start, 5 to 8 data, parity, 1 stop bit; then the second one, or half of one with 5 data bits
		tx_busy <= 1'b1;
		tx_sh   <= {tx_frm, 1'b0};
		tx_n    <= 4'd6 + {2'd0, lcr[1:0]} + {3'd0, pen} + {3'd0, lcr[2] & (lcr[1:0] != 2'd0)};
		tx_half <= lcr[2] & (lcr[1:0] == 2'd0);
		tx_tmr  <= bit_n;
	end
	else if (tx_busy) begin
		if (tx_tmr != 19'd0) tx_tmr <= tx_tmr - 19'd1;
		else if (tx_n != 4'd0) begin
			tx_n   <= tx_n - 4'd1;
			tx_sh  <= {1'b1, tx_sh[9:1]};
			tx_tmr <= bit_n;
		end
		else if (tx_half) begin
			tx_half <= 1'b0;
			tx_tmr  <= half_n;
		end
		else tx_busy <= 1'b0;
	end
end

wire tx_line = (~tx_busy | tx_sh[0]) & ~lcr[6];      // LCR 6: break

////////////////////////////////// receiver //////////////////////////////////

reg        rx_z = 1'b1;
reg        rx_run = 1'b0;            // from a start edge to the middle of the stop bit
reg [18:0] rx_tmr = 19'd0;
reg  [3:0] rx_n = 4'd0;              // samples to come; 0: the start bit's own check
reg  [8:0] rx_sh = 9'd0;

wire       rx_in   = mcr[4] ? tx_line : txd_s;
wire       rx_tick = (rx_tmr == 19'd0);
wire       rx_done = rx_run & rx_tick & (rx_n == 4'd1);   // rx_in is the stop bit
wire [7:0] rx_d8   = pen ? rx_sh[7:0] : rx_sh[8:1];
wire [7:0] rx_d    = rx_d8 >> (2'd3 - lcr[1:0]);
wire       rx_pe   = pen & (rx_sh[8] != parity(rx_d, lcr));
wire       rx_bi   = ~rx_in & (rx_d == 8'd0) & ~(pen & rx_sh[8]);

always @(posedge clk) begin
	if (rst) begin
		rx_z   <= 1'b1;
		rx_run <= 1'b0;
		rx_tmr <= 19'd0;
		rx_n   <= 4'd0;
		rx_sh  <= 9'd0;
	end
	else begin
		rx_z <= rx_in;
		if (~rx_run) begin
			// A new character needs a falling edge, so a break or a low stop bit enters once. Idle, rx_tmr counts bits.
			if (rx_z & ~rx_in) begin
				rx_run <= 1'b1;
				rx_n   <= 4'd0;
				rx_tmr <= half_n;
			end
			else rx_tmr <= rx_tick ? bit_n : rx_tmr - 19'd1;
		end
		else if (~rx_tick) rx_tmr <= rx_tmr - 19'd1;
		else begin
			rx_tmr <= bit_n;
			if (rx_n == 4'd0) begin
				if (rx_in) rx_run <= 1'b0;       // the line is high again: not a start bit
				rx_n <= 4'd6 + {2'd0, lcr[1:0]} + {3'd0, pen};
			end
			else begin
				rx_n <= rx_n - 4'd1;
				if (rx_done) rx_run <= 1'b0;
				else rx_sh <= {rx_in, rx_sh[8:1]};
			end
		end
	end
end

// The receive FIFO: {break, frame error, parity error, byte}. A byte counts one cycle after its write, when rx_q can
// show it; after a pop rx_q is the old byte for one cycle more, so rx_msk stays up for that cycle too.
(* ramstyle = "M20K, no_rw_check" *) reg [10:0] rx_mem [0:127];
reg  [6:0] rx_wp = 7'd0, rx_rp = 7'd0;
reg  [7:0] rx_cnt = 8'd0;
reg [10:0] rx_q;
reg        rx_push_q = 1'b0;
reg        rx_pop_q = 1'b0;
reg        rx_msk = 1'b0;            // the oldest byte's errors were read already
reg        rx_oe = 1'b0;
reg  [7:0] rx_lost = 8'd0;           // overruns since reset, stops at 255

reg  [7:0] lsr_q = 8'h60;
reg  [7:0] rbr_q = 8'd0;
reg  [3:0] iir_q = 4'd1;
reg  [7:0] msr_q = 8'd0;

wire       rx_full = fen ? rx_cnt[7] : (rx_cnt != 8'd0);
wire       rx_push = rx_done & ~rx_full;
wire       rx_some = (rx_cnt != 8'd0);
wire       rx_pop  = rd_q & (rw == R_DATA) & ~dlab & lsr_q[0] & rx_some;
wire       lsr_rd  = rd_q & (rw == R_LSR);
wire [2:0] rx_err  = (rx_some & ~rx_msk) ? rx_q[10:8] : 3'd0;

always @(posedge clk) begin
	if (rx_push) rx_mem[rx_wp] <= {rx_bi, ~rx_in, rx_pe, rx_d};
	rx_q <= rx_mem[rx_rp];
end

always @(posedge clk) begin
	if (rst | rx_clr) begin
		rx_wp     <= 7'd0;
		rx_rp     <= 7'd0;
		rx_cnt    <= 8'd0;
		rx_push_q <= 1'b0;
		rx_pop_q  <= 1'b0;
		rx_msk    <= 1'b0;
	end
	else begin
		rx_wp     <= rx_wp + {6'd0, rx_push};
		rx_rp     <= rx_rp + {6'd0, rx_pop};
		rx_cnt    <= rx_cnt + {7'd0, rx_push_q} - {7'd0, rx_pop};
		rx_push_q <= rx_push;
		rx_pop_q  <= rx_pop;
		if (rx_pop_q) rx_msk <= 1'b0;
		else if (lsr_rd & (lsr_q[4:2] != 3'd0)) rx_msk <= 1'b1;
	end
	if (rst) begin
		rx_oe   <= 1'b0;
		rx_lost <= 8'd0;
	end
	else begin
		if (rx_done & rx_full) begin
			rx_oe <= 1'b1;
			if (rx_lost != 8'hFF) rx_lost <= rx_lost + 8'd1;
		end
		else if (lsr_rd & lsr_q[1]) rx_oe <= 1'b0;
	end
end

// The trigger level: 1, 32, 64, 126 bytes; 1 with the FIFOs off
reg rx_trg;
always @* case (fen ? trig : 2'd0)
	2'd0:    rx_trg = rx_some;
	2'd1:    rx_trg = |rx_cnt[7:5];
	2'd2:    rx_trg = |rx_cnt[7:6];
	default: rx_trg = rx_cnt[7] | (&rx_cnt[6:1]);
endcase

// The receive timeout: four character times with bytes waiting, no read and nothing arriving
reg  [5:0] to_cnt = 6'd0;
reg        to_q = 1'b0;
wire [3:0] to_char = 4'd7 + {2'd0, lcr[1:0]} + {3'd0, pen} + {3'd0, lcr[2]};
always @(posedge clk) begin
	if (rst | rx_clr | rx_pop | ~rx_some) begin
		to_cnt <= 6'd0;
		to_q   <= 1'b0;
	end
	else if (rx_push) to_cnt <= 6'd0;
	else if (~rx_run & rx_tick & ~to_q) begin
		to_cnt <= to_cnt + 6'd1;
		if (to_cnt == {to_char, 2'b00} - 6'd1) to_q <= 1'b1;
	end
end

///////////////////////////////// modem lines ////////////////////////////////

// RTS falls away at 96 bytes with automatic flow control, whatever the trigger: 32 bytes of room are left
wire rx_high = fen ? (rx_cnt[7] | (&rx_cnt[6:5])) : rx_some;
wire rts_on  = mcr[1] & ~(mcr[5] & rx_high);

reg  [3:0] ms = 4'd0, ms_z = 4'd0;   // {DCD, RI, DSR, CTS}, 1 = asserted
reg  [3:0] md = 4'd0;                // their changes: {DDCD, TERI, DDSR, DCTS}
wire       msr_rd = rd_q & (rw == R_MSR);
wire [3:0] md_set = {ms[3] ^ ms_z[3], ~ms[2] & ms_z[2], ms[1:0] ^ ms_z[1:0]};
assign cts_i = ms[0];

always @(posedge clk) begin
	if (rst) begin
		ms       <= 4'd0;
		ms_z     <= 4'd0;
		md       <= 4'd0;
		core_rxd <= 1'b1;
		core_cts <= 1'b1;
		core_dsr <= 1'b1;
	end
	else begin
		ms       <= mcr[4] ? {mcr[3], mcr[2], mcr[0], rts_on} : {~dtr_s, 1'b0, ~dtr_s, ~rts_s};
		ms_z     <= ms;
		md       <= md_set | (md & ~(msr_rd ? msr_q[3:0] : 4'd0));
		core_rxd <= mcr[4] | tx_line;
		core_cts <= mcr[4] | ~rts_on;
		core_dsr <= mcr[4] | ~mcr[0];
	end
end

////////////////////////////// causes and status /////////////////////////////

// THRE's cause: set when the transmit FIFO becomes empty and by enabling it while it is; cleared by a stored byte and
// by the IIR read that reported it. A set wins.
wire       tx_emp_n = (tx_cnt_n == 8'd0);
reg        th_q = 1'b0;
wire       iir_rd = rd_q & (rw == R_IIR);
wire       th_set = tx_emp_n & ((tx_cnt != 8'd0) | (wr_ier & wdata[1] & ~ier[1]));
wire       th_clr = tx_push | (iir_rd & (iir_q == 4'h2));

wire c_rls = ier[2] & (rx_oe | (rx_err != 3'd0));
wire c_rda = ier[0] & rx_trg;
wire c_rto = ier[0] & to_q & rx_some;
wire c_thr = ier[1] & th_q;
wire c_ms  = ier[3] & (md != 4'd0);

always @(posedge clk) begin
	if (rst) begin
		th_q   <= 1'b0;
		irq    <= 1'b0;
		iir_q  <= 4'd1;
		lsr_q  <= 8'h60;
		rbr_q  <= 8'd0;
		msr_q  <= 8'd0;
	end
	else begin
		th_q   <= th_set | (th_q & ~th_clr);
		irq    <= c_rls | c_rda | c_rto | c_thr | c_ms;
		iir_q  <= c_rls ? 4'h6 : c_rda ? 4'h4 : c_rto ? 4'hC : c_thr ? 4'h2 : c_ms ? 4'h0 : 4'h1;
		lsr_q  <= {fen & (rx_err != 3'd0), ~tx_busy & (tx_cnt == 8'd0), (tx_cnt == 8'd0), rx_err, rx_oe, rx_some};
		rbr_q  <= rx_some ? rx_q[7:0] : 8'd0;
		msr_q  <= {ms, md};
	end
end

always @* case (rw)
	R_DATA:    rdata = {24'd0, dlab ? div[7:0] : rbr_q};
	R_IER:     rdata = {24'd0, dlab ? div[15:8] : {4'd0, ier}};
	R_IIR:     rdata = {24'd0, fen, fen, 2'b00, iir_q};
	R_LCR:     rdata = {24'd0, lcr};
	R_MCR:     rdata = {26'd0, mcr};
	R_LSR:     rdata = {24'd0, lsr_q};
	R_MSR:     rdata = {24'd0, msr_q};
	R_SCR:     rdata = {24'd0, scr};
	R_ID:      rdata = 32'h54524155;               // "UART"
	R_VERSION: rdata = 32'h0001_0080;              // version 1, 128 bytes
	R_LEVELS:  rdata = {8'd0, rx_lost, tx_cnt, rx_cnt};
	R_PINS:    rdata = {26'd0, core_dsr, dtr_s, core_cts, rts_s, core_rxd, txd_s};
	default:   rdata = 32'd0;
endcase

wire unused_ok = &{1'b0, raddr[1:0], waddr[1:0], araddr[11:0], wdata[31:8]};

endmodule

`default_nettype wire
