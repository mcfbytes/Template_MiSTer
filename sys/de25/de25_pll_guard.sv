// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_pll_guard.sv -- pll_ddr's start: lock watched, recalibrated when it does not come (docs/DE25_PLL.md, 2.6)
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

// clk is the PLL's reference, rst comes from ninit_done alone. No access of the port, and no `recal`, for a PLL that
// locks within 2^LOCK_LG cycles or once `ran` is 1. The user masks the lock with `recal`.
module de25_pll_guard #(
	parameter integer RECAL   = 1,       // 0: watch and report only (a pll_ddr without the reconfiguration port)
	parameter integer LOCK_LG = 19,      // 10.5 ms at 50 MHz (the data sheet's lock time is at most 1 ms)
	parameter integer CAL_LG  = 22,      // 84 ms: the port's first answer, and the lock after a request
	parameter integer LOOK    = 5000     // cycles from the request to the first look at the lock (as de25_pll_seq), and of steady lock at the end
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        locked,           // the IOPLL's own; asynchronous
	input  wire        ran,              // asynchronous level, sticky to the next configuration
	output reg         hold_lwx,
	input  wire        own,              // asynchronous level
	output reg         recal,
	output reg         dead,             // three recalibrations failed: nothing more until the next configuration
	output reg         pll_rst,          // a pulse for the IOPLL's rst pin, only when its port does not answer
	output wire        lock_s,           // the lock now
	output reg         lost,             // it fell after it was seen
	output reg   [1:0] tries,            // recalibrations started
	output reg   [4:0] t_lock,           // user mode to the first lock, 2^16 cycles; 31: later, or never

	output reg   [8:0] core_avl_address,
	output reg         core_avl_read,
	output reg         core_avl_write,
	output reg   [7:0] core_avl_writedata,
	input  wire  [7:0] core_avl_readdata
);

wire ran_s, own_s;
lw_sync lock_sync(.clk(clk), .d(locked), .q(lock_s));
lw_sync ran_sync(.clk(clk), .d(ran), .q(ran_s));
lw_sync own_sync(.clk(clk), .d(own), .q(own_s));

localparam [3:0] G_WAIT = 0, G_OK = 1, G_ARB = 2, G_STEP = 3, G_BUS = 4, G_PULSE = 5, G_LOCK = 6, G_DEAD = 7, G_SETTLE = 8;
localparam [3:0] LAST_READ = 4'd6;
reg   [3:0] st;
reg  [15:0] good;                        // cycles of lock without a gap, in G_SETTLE
reg   [3:0] step;
reg         pin;                         // this try went to the rst pin: no port to clean up after
reg  [CAL_LG:0] cnt;
reg  [20:0] age;                         // cycles since user mode, stopping at 31 x 2^16
reg  [31:0] cap, r48, r88;
reg         again, diff;                 // the second read of a word, and a byte that differed in it

// the steps: a register, whether it is written, and the bits set and cleared; steps 0, 1, 2, 4, 6 read
reg   [8:0] a;
reg         w;
reg  [31:0] d;
always @(*) begin
	a = 9'h088; w = 1'b1; d = r88;
	case (step)
		4'd0:  begin a = 9'h048; w = 1'b0; end
		4'd1:  begin a = 9'h088; w = 1'b0; end
		4'd2:  begin a = 9'h010; w = 1'b0; end
		4'd3:  begin a = 9'h010; d = cap | 32'h0000_0001; end    // the registers may be written
		4'd4:  begin a = 9'h058; w = 1'b0; end
		4'd5:  begin a = 9'h058; d = cap & ~32'h0020_0080; end   // calibration status cleared
		4'd6:  begin a = 9'h080; w = 1'b0; end
		4'd7:  begin a = 9'h080; d = cap | 32'h0000_0004; end    // the PLL's reset
		4'd8:  begin a = 9'h080; d = cap & ~32'h0000_0004; end
		4'd9:  begin a = 9'h048; d = r48 | 32'h0000_4000; end    // calibration permitted
		4'd10: begin a = 9'h088; d = r88 | 32'h0000_0800; end    // and requested
		4'd12: begin a = 9'h088; d = r88 & ~32'h0000_0800; end
		4'd13: begin a = 9'h048; d = r48 & ~32'h0000_4000; end
		default: ;
	endcase
end

// one access of the port is 22 cycles (de25_pll_seq's byte engine): b0..b3 written at 4..8, read at 6..9
reg   [4:0] cyc;
wire  [1:0] rb = cyc[1:0] - 2'd2;
always @(posedge clk) begin
	if (rst) begin
		st <= G_WAIT; step <= 4'd0; pin <= 1'b0; good <= 16'd0; cnt <= {(CAL_LG+1){1'b0}}; age <= 21'd0;
		cap <= 32'd0; r48 <= 32'd0; r88 <= 32'd0; again <= 1'b0; diff <= 1'b0; cyc <= 5'd0;
		hold_lwx <= 1'b0; recal <= 1'b0; dead <= 1'b0; pll_rst <= 1'b0; lost <= 1'b0; tries <= 2'd0; t_lock <= 5'd31;
		core_avl_address <= 9'd0; core_avl_read <= 1'b0; core_avl_write <= 1'b0; core_avl_writedata <= 8'd0;
	end
	else begin
		if (age[20:16] != 5'd31) age <= age + 1'd1;
		cnt <= cnt + 1'd1;
		case (st)
			G_WAIT:
				if (lock_s) begin
					st <= G_OK;
					if (t_lock == 5'd31) t_lock <= age[20:16];
				end
				else if (RECAL != 0 && cnt[LOCK_LG] && !ran_s) begin
					recal <= 1'b1; cnt <= {(CAL_LG+1){1'b0}};
					if (tries == 2'd3) begin st <= G_DEAD; dead <= 1'b1; end
					else begin st <= G_ARB; hold_lwx <= 1'b1; end
				end
			G_OK: begin
				cnt <= {(CAL_LG+1){1'b0}};
				if (!lock_s) begin lost <= 1'b1; st <= G_WAIT; end
			end
			// recal holds every user in reset from here; 32 cycles on, `ran` and `own` tell the state before it
			G_ARB: if (|cnt[CAL_LG:5]) begin
				if (ran_s || lock_s) begin
					st <= G_WAIT; hold_lwx <= 1'b0; recal <= 1'b0; cnt <= {(CAL_LG+1){1'b0}};
				end
				else if (!own_s) begin
					st <= G_STEP; step <= 4'd0; again <= 1'b0; pin <= 1'b0; tries <= tries + 1'd1; cnt <= {(CAL_LG+1){1'b0}};
				end
			end
			G_STEP: begin
				cyc <= 5'd0; diff <= 1'b0;
				core_avl_address <= {2'b00, a[8:2]};
				if (cnt[CAL_LG] && step <= LAST_READ) begin   // the port never answered: the rst pin is left
					st <= G_PULSE; pin <= 1'b1; pll_rst <= 1'b1; cnt <= {(CAL_LG+1){1'b0}};
				end
				else if (step == 4'd11) begin st <= G_LOCK; cnt <= {(CAL_LG+1){1'b0}}; end
				else begin st <= G_BUS; core_avl_write <= w; core_avl_read <= ~w; end
			end
			G_BUS: begin
				cyc <= cyc + 1'd1;
				if (w && cyc >= 5'd4 && cyc <= 5'd8) core_avl_writedata <= d[{cyc[3] ? 2'd3 : cyc[1:0], 3'd0} +: 8];
				if (!w && cyc >= 5'd6 && cyc <= 5'd9) begin
					cap[{rb, 3'd0} +: 8] <= core_avl_readdata;
					if (cap[{rb, 3'd0} +: 8] != core_avl_readdata) diff <= 1'b1;
				end
				if (cyc == 5'd9) begin core_avl_write <= 1'b0; core_avl_read <= 1'b0; core_avl_writedata <= 8'd0; end
				if (cyc == 5'd21) begin
					st <= G_STEP;
					if (w) begin
						step <= step + 1'd1;
						if (step == 4'd7) begin st <= G_PULSE; cnt <= {(CAL_LG+1){1'b0}}; end
						if (step == 4'd13) begin
							cnt <= {(CAL_LG+1){1'b0}}; good <= 16'd0;
							st <= G_SETTLE;
						end
					end
					// a word counts when two reads agree and it is not all ones (the port is not ready yet)
					else if (&cap) again <= 1'b0;
					else if (!again || diff) again <= 1'b1;
					else begin
						again <= 1'b0; step <= step + 1'd1;
						if (step == 4'd0) r48 <= cap;
						if (step == 4'd1) r88 <= cap;
					end
				end
			end
			G_PULSE: if (cnt[6]) begin    // the reset, 1.3 us (the guide: at least 10 ns)
				pll_rst <= 1'b0; cnt <= {(CAL_LG+1){1'b0}};
				st <= pin ? G_LOCK : G_STEP;
			end
			G_LOCK: if ((cnt >= LOOK && lock_s) || cnt[CAL_LG]) begin
				cnt <= {(CAL_LG+1){1'b0}};
				if (!pin) begin st <= G_STEP; step <= 4'd12; end
				else if (lock_s) begin st <= G_WAIT; hold_lwx <= 1'b0; recal <= 1'b0; end
				else if (tries == 2'd3) begin st <= G_DEAD; hold_lwx <= 1'b0; dead <= 1'b1; end
				else st <= G_ARB;
			end
			// the lock may not be there right after the request bits are cleared (BOARD, 2026-12-24): it has to
			// stay for LOOK cycles, within the time a start has
			G_SETTLE: begin
				good <= lock_s ? good + 1'd1 : 16'd0;
				if (lock_s && good >= LOOK) begin
					st <= G_WAIT; hold_lwx <= 1'b0; recal <= 1'b0; cnt <= {(CAL_LG+1){1'b0}};
				end
				else if (cnt[LOCK_LG]) begin
					cnt <= {(CAL_LG+1){1'b0}};
					if (tries == 2'd3) begin st <= G_DEAD; hold_lwx <= 1'b0; dead <= 1'b1; end
					else st <= G_ARB;
				end
			end
			default: ;                    // G_DEAD
		endcase
	end
end

endmodule

`default_nettype wire
