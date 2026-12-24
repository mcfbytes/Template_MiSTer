// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_rate_seq.sv -- writes one row of counters into a core's spare IOPLL (docs/DE25-RATES.md)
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

// The order, the 22-cycle byte access and the masks are de25_pll_seq's; the row arrives ready made from pll-rates.py.
// No reset: a warm reboot must not cut a write short. The caller never starts it while the PLL is selected.
module de25_rate_seq #(
	parameter integer NOUT     = 1,           // outputs, 1 to 4: C0 to C(NOUT-1)
	parameter integer INIT_CY  = 50_000,      // 1 ms before the first access of the port
	parameter integer LOOK     = 5000,        // cycles after the request before the lock is believed
	parameter integer LOCK_TMO = 1_000_000,   // 20 ms (the data sheet's lock time is at most 1 ms)
	parameter integer READ_TMO = 1_000_000,   // 20 ms without two equal reads of one register
	parameter integer PAUSE    = 50_000,      // 1 ms between tries
	parameter integer TRIES    = 3
)
(
	input  wire        clk,
	input  wire        go,           // level: a row is wanted; taken while idle
	output reg         done,         // one cycle: res and dirty are the answer
	output reg   [2:0] res,          // 1 written and locked, 4 no lock, 5 read-back differs, 6 the port does not answer
	output reg         dirty,        // a register was written since `go`: the old row is gone
	output reg         chk,          // the words asked for are the compiled row's (the first use's comparison)
	input  wire [31:0] w40,          // the row: 0x40, 0x44, and 0x5C on
	input  wire [31:0] w44,
	input  wire [32*NOUT-1:0] wc,
	output reg         req,          // the device's one reconfiguration at a time: held from here to done
	input  wire        gnt,
	output reg         port_ok,      // 0 for good if the compiled row does not read back as expected at the first use
	output reg         retry,        // one cycle: another try starts
	output reg   [3:0] step,
	output reg  [31:0] cap,          // the last word read
	input  wire        locked,       // synchronised to clk

	output reg   [8:0] core_avl_address,
	output reg         core_avl_read,
	output reg         core_avl_write,
	output reg   [7:0] core_avl_writedata,
	input  wire  [7:0] core_avl_readdata
);

localparam [2:0] Q_IDLE = 0, Q_GRANT = 1, Q_INIT = 2, Q_STEP = 3, Q_BUS = 4, Q_PULSE = 5, Q_LOCK = 6, Q_PAUSE = 7;
localparam [3:0] S_MN = 2, S_CP = 3, S_C0 = 4, S_RST = 8, S_PERM = 10, S_LOCK = 12, S_OFF = 13, S_END = 15;
localparam [3:0] S_LASTC = S_C0 + NOUT - 1;

reg   [2:0] st;
reg         known;                   // the first use's comparison was done
reg         cmp;                     // steps 2 to 7 compare instead of writing
reg         wr;                      // the access is a write
reg         again, diff;             // the second read of a word, and a byte that differed in it
reg         tmo;                     // this try did not lock
reg         pre;                     // steps 10 and 11 only read: 0x48 and 0x88 are kept in r48 and r88
reg  [31:0] r48, r88;
reg   [1:0] tries;
reg   [4:0] cyc;
reg  [20:0] cnt;

initial begin
	st = Q_IDLE; known = 1'b0; cmp = 1'b0; wr = 1'b0; again = 1'b0; diff = 1'b0; tmo = 1'b0; tries = 2'd0; cyc = 5'd0;
	pre = 1'b0; r48 = 32'd0; r88 = 32'd0;
	cnt = 21'd0; done = 1'b0; res = 3'd0; dirty = 1'b0; chk = 1'b0; req = 1'b0; port_ok = 1'b1; retry = 1'b0;
	step = 4'd0; cap = 32'd0; core_avl_address = 9'd0; core_avl_read = 1'b0; core_avl_write = 1'b0;
	core_avl_writedata = 8'd0;
end

// step: register, the bits it sets, their value; each is read, changed and written back. Nothing is read between the
// PLL's reset and the lock's end: 9 to 14 write from what was read before it, as de25_pll_guard does
wire [127:0] wcx = wc;                                // the counters NOUT leaves out read 0
reg   [8:0] a;
reg  [31:0] mask, val;
always @(*) begin
	a = 9'h010; mask = 32'h0000_0001; val = 32'h0000_0001;                                           // 0: writes allowed
	case (step)
		4'd1:  begin a = 9'h058; mask = 32'h0020_0080; val = 32'h0; end                      // calibration status cleared
		4'd2:  begin a = 9'h040; mask = 32'h9FF3_FFFF; val = w40; end
		4'd3:  begin a = 9'h044; mask = 32'h0000_FFFE; val = w44; end
		4'd4:  begin a = 9'h05C; mask = 32'hFFBF_F9FF; val = wcx[31:0]; end
		4'd5:  begin a = 9'h060; mask = 32'hFFBF_F9FF; val = wcx[63:32]; end
		4'd6:  begin a = 9'h064; mask = 32'hFFBF_F9FF; val = wcx[95:64]; end
		4'd7:  begin a = 9'h068; mask = 32'hFFBF_F9FF; val = wcx[127:96]; end
		4'd8:  begin a = 9'h080; mask = 32'h0000_0004; val = 32'h0000_0004; end              // the PLL's reset
		4'd9:  begin a = 9'h080; mask = 32'h0000_0004; val = 32'h0; end
		4'd10: begin a = 9'h048; mask = 32'h0000_4000; val = 32'h0000_4000; end              // calibration permitted
		4'd11: begin a = 9'h088; mask = 32'h0000_0800; val = 32'h0000_0800; end              // and requested
		4'd13: begin a = 9'h088; mask = 32'h0000_0800; val = 32'h0; end
		4'd14: begin a = 9'h048; mask = 32'h0000_4000; val = 32'h0; end
		default: ;
	endcase
end
wire        blind = (step == 4'd9 || step == 4'd10 || step == 4'd11 || step == 4'd13 || step == 4'd14) && !pre;
wire [31:0] base = !blind || step == 4'd9 ? cap : (step == 4'd10 || step == 4'd14) ? r48 : r88;     // cap: still 0x80's
wire [31:0] neu  = (base & ~mask) | (val & mask);
// a bypassed divider (bit 8 of both forms) as the IP compiled it may hold any counts: the first use ignores them
wire [31:0] msk  = !(chk && val[8]) ? mask : step == S_MN ? 32'h9FF0_0100 : 32'h003F_F900;
wire        same = ((cap ^ val) & msk) == 32'h0;
wire  [1:0] rb   = cyc[1:0] - 2'd2;                  // read bytes come in cycles 6 to 9

// a try ended with r: the answer, or another try
task finish(input [2:0] r);
	begin
		if (r == 3'd1 || tries == TRIES - 1) begin res <= r; done <= 1'b1; req <= 1'b0; st <= Q_IDLE; end
		else begin tries <= tries + 1'd1; cnt <= 21'd0; st <= Q_PAUSE; end
	end
endtask

always @(posedge clk) begin
	done <= 1'b0; retry <= 1'b0;
	cnt <= cnt + 1'd1;
	case (st)
		Q_IDLE: begin
			tries <= 2'd0; dirty <= 1'b0; chk <= 1'b0; cmp <= 1'b0; again <= 1'b0; wr <= 1'b0; pre <= 1'b0;
			if (go && !done && !gnt) begin
				if (port_ok) begin req <= 1'b1; st <= Q_GRANT; end
				else begin res <= 3'd6; done <= 1'b1; end
			end
		end
		Q_GRANT: begin
			cnt <= 21'd0; step <= 4'd0;
			if (gnt) st <= known ? Q_STEP : Q_INIT;
		end
		// the port is read once the PLL has locked, or 20 ms on: it may be the lock that is wrong
		Q_INIT: if (cnt >= INIT_CY && (locked || cnt >= LOCK_TMO)) begin
			chk <= 1'b1; cmp <= 1'b1; step <= S_MN; cnt <= 21'd0; st <= Q_STEP;
		end
		Q_STEP: begin
			cyc <= 5'd0; diff <= 1'b0;
			core_avl_address <= {2'b00, a[8:2]};
			if (step == S_LOCK) begin cnt <= 21'd0; st <= Q_LOCK; end
			else if (step == S_END) begin       // 13 and 14 are done: a try without lock is not read back
				step <= S_MN; cmp <= 1'b1;
				if (tmo) finish(3'd4);
			end
			else if (!wr && !blind && cnt >= READ_TMO) begin       // never while the PLL is in reset: nothing is read there
				if (chk) begin port_ok <= 1'b0; res <= 3'd6; done <= 1'b1; req <= 1'b0; st <= Q_IDLE; end
				else finish(3'd6);
			end
			else begin
				wr <= wr | blind; core_avl_write <= wr | blind; core_avl_read <= ~(wr | blind); st <= Q_BUS;
				if (wr | blind) dirty <= 1'b1;
			end
		end
		Q_BUS: begin
			cyc <= cyc + 1'd1;
			if (wr && cyc >= 5'd4 && cyc <= 5'd8) core_avl_writedata <= neu[{cyc[3] ? 2'd3 : cyc[1:0], 3'd0} +: 8];
			if (!wr && cyc >= 5'd6 && cyc <= 5'd9) begin
				cap[{rb, 3'd0} +: 8] <= core_avl_readdata;
				if (cap[{rb, 3'd0} +: 8] != core_avl_readdata) diff <= 1'b1;
			end
			if (cyc == 5'd9) begin core_avl_write <= 1'b0; core_avl_read <= 1'b0; core_avl_writedata <= 8'd0; end
			if (cyc == 5'd21) begin
				st <= Q_STEP;
				if (wr) begin
					wr <= 1'b0; cnt <= 21'd0;
					step <= step == S_LASTC ? S_PERM : step + 1'd1;
					if (step == S_LASTC) pre <= 1'b1;
					if (step == S_RST) st <= Q_PULSE;
				end
				// a word counts when two reads agree and it is not all ones (the port is not ready yet)
				else if (&cap) again <= 1'b0;
				else if (!again || diff) again <= 1'b1;
				else begin
					again <= 1'b0; cnt <= 21'd0;
					if (pre) begin
						if (step == S_PERM) begin r48 <= cap; step <= step + 1'd1; end
						else begin r88 <= cap; pre <= 1'b0; step <= S_RST; end
					end
					else if (!cmp) wr <= 1'b1;
					else if (!same) begin
						if (chk) begin port_ok <= 1'b0; res <= 3'd6; done <= 1'b1; req <= 1'b0; st <= Q_IDLE; end
						else finish(3'd5);
					end
					else if (step == S_LASTC) begin
						if (chk) begin known <= 1'b1; chk <= 1'b0; cmp <= 1'b0; step <= 4'd0; end
						else finish(locked ? 3'd1 : 3'd4);
					end
					// the IP may have compiled another charge pump: not compared at the first use
					else step <= (chk && step == S_MN) ? S_C0 : step + 1'd1;
				end
			end
		end
		Q_PULSE: if (cnt[6]) begin cnt <= 21'd0; st <= Q_STEP; end      // 1.3 us; the guide asks for 10 ns
		Q_LOCK: if ((cnt >= LOOK && locked) || cnt >= LOCK_TMO) begin
			tmo <= ~locked; step <= S_OFF; cnt <= 21'd0; st <= Q_STEP;
		end
		default: if (cnt >= PAUSE) begin                                // Q_PAUSE: the whole row again
			step <= 4'd0; cmp <= 1'b0; pre <= 1'b0; again <= 1'b0; retry <= 1'b1; cnt <= 21'd0; st <= Q_STEP;
		end
	endcase
end

endmodule

`default_nettype wire
