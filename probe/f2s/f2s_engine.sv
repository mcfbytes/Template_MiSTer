// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  f2s_engine.sv -- PROBE 2's DDRAM (ram1) measurement engine (docs/DE25-PROBES.md)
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

// CONTRACT. A core's DDRAM master that measures what a core sees on ddr_axi4's ram1 port, in its own clock's cycles.
//  * Every address is BASE_W | off, off < 2^(region_log2 - 3) words, BASE_W the word address of core byte
//    0x3000_0000 (CPU 0xB000_0000, the Buildroot layout's mister_core_hi): structurally inside the 16 MiB at
//    core 0x3000_0000, whatever the arguments. A burst is aligned to its length (the length rounded down to a
//    power of two, 1..128), so none crosses 4 KiB.
//  * Modes (one run = N transactions, N = 0 meaning 65536):
//    1 RDLAT  one read of `bc` words at a time: per read, the cycles from the command's acceptance (the edge with
//             DDRAM_RD high and DDRAM_BUSY low) to the edge that takes its first word, and to its last; `gap` idle
//             cycles between reads. The first-word latency is histogrammed.
//    2 WRTP   N write bursts of `bc` words back to back, each beat presented as soon as the last was taken:
//             t_acc = cycles from the first beat presented to the last beat taken; then one read of the last
//             word written, whose word must be the one written: t_done = cycles to that word (every write before it
//             has its B, ddr_axi4's order rule), so words/t_done is the sustained completed rate.
//    3 RDTP   N read bursts of `bc` words, each command presented as soon as the last was taken: t_done = cycles
//             from the first command presented to the last word.
//    4 RAW    N times: one word written at an address, then a one-word read of it presented in the next cycle;
//             the read's latency (as RDLAT) is histogrammed and its word must be the one written.
//  * The command wait (cycles a command or beat is presented before it is taken) is summed and its maximum kept,
//    in every mode. Data words: {off, ~off} with the run's LFSR XORed in; every read that has an expected word
//    (WRTP's last read, every RAW read) counts a mismatch when it differs, and the first is kept.
//  * The histogram: 64 bins of 16-bit saturating counts, bin = min(latency >> shift, 63).

module f2s_engine
(
	input  wire          clk,
	input  wire          rst,
	input  wire          start,
	input  wire    [3:0] mode,
	input  wire    [7:0] bc_arg,          // 0 = 1
	input  wire    [3:0] shift,
	input  wire          random,          // random addresses (an LFSR) instead of sequential
	input  wire   [16:0] n_arg,           // transactions; 0 = 65536
	input  wire    [4:0] region_log2,     // bytes, 12..24 (clamped)
	input  wire   [15:0] gap,
	input  wire   [31:0] seed,

	output reg           busy,
	output reg           done,
	output reg    [31:0] count, sum_first, sum_last, wait_sum,
	output reg    [15:0] min_first, max_first, max_last, wait_max,
	output reg    [31:0] t_acc, t_done, words, mism,
	output reg    [31:0] mm_off, mm_exp, mm_got,
	output reg  [1023:0] hist,

	output reg    [28:0] DDRAM_ADDR,
	output reg     [7:0] DDRAM_BURSTCNT,
	input  wire          DDRAM_BUSY,
	input  wire   [63:0] DDRAM_DOUT,
	input  wire          DDRAM_DOUT_READY,
	output reg           DDRAM_RD,
	output reg    [63:0] DDRAM_DIN,
	output reg     [7:0] DDRAM_BE,
	output reg           DDRAM_WE
);

localparam [28:0] BASE_W = 29'h0600_0000;   // core byte 0x3000_0000 / 8

localparam [3:0] E_IDLE = 4'd0, E_RD = 4'd1, E_RDW = 4'd2, E_GAP = 4'd3, E_WR = 4'd4, E_WDR = 4'd5, E_WDRW = 4'd6,
                 E_RT = 4'd7, E_RAWW = 4'd8, E_RAWR = 4'd9, E_RAWD = 4'd10, E_FIN = 4'd11, E_FIN2 = 4'd12;

reg   [3:0] st;
reg   [7:0] bc;               // the burst, a power of two
reg  [20:0] mask;             // the region's word mask
reg  [20:0] off, last_off;
reg  [31:0] lfsr;
reg  [16:0] left;             // transactions left to start
reg  [16:0] outst_left;       // RDTP: transactions whose words are still owed
reg   [7:0] beats;            // beats left in this burst (writes), words left (reads)
reg  [31:0] lat, el;
reg  [15:0] wcur;             // the current command's wait
reg  [15:0] g;
reg         first_seen;
reg  [63:0] expw;
reg         h_go;             // the histogram's update, a cycle after its latency
reg   [5:0] h_bin;

function [7:0] p2(input [7:0] v);
	p2 = v[7] ? 8'd128 : v[6] ? 8'd64 : v[5] ? 8'd32 : v[4] ? 8'd16 : v[3] ? 8'd8 : v[2] ? 8'd4 : v[1] ? 8'd2 : 8'd1;
endfunction
function [31:0] step(input [31:0] v);
	step = v[0] ? ((v >> 1) ^ 32'hA3000000) : (v >> 1);
endfunction
function [15:0] sat16(input [31:0] v);
	sat16 = (v[31:16] != 16'd0) ? 16'hFFFF : v[15:0];
endfunction
function [5:0] bin6(input [31:0] v);
	bin6 = v[5:0];
endfunction
function [63:0] dword(input [20:0] o, input [31:0] l);
	dword = {11'd0, o, 11'h7FF, ~o} ^ {l, ~l};
endfunction

wire [4:0]  rl = (region_log2 < 5'd12) ? 5'd12 : (region_log2 > 5'd24) ? 5'd24 : region_log2;
wire [20:0] mask_v = (21'h1F_FFFF >> (5'd24 - rl));
// the next transaction's word offset
wire [20:0] next_off = random ? (lfsr[20:0] & mask & ~({13'd0, bc} - 21'd1)) : ((off + {13'd0, bc}) & mask);

task automatic note_lat(input [31:0] v);
	begin
		count <= count + 32'd1;
		sum_first <= sum_first + v;
		if (v[31:16] == 16'd0 && v[15:0] < min_first) min_first <= v[15:0];
		if (sat16(v) > max_first) max_first <= sat16(v);
		h_go <= 1'b1;
		h_bin <= ((v >> shift) > 32'd63) ? 6'd63 : bin6(v >> shift);
	end
endtask

task automatic note_wait;
	begin
		wait_sum <= wait_sum + {16'd0, wcur};
		if (wcur > wait_max) wait_max <= wcur;
		wcur <= 16'd0;
	end
endtask

always @(posedge clk) begin
	done <= 1'b0;
	h_go <= 1'b0;
	if (h_go && hist[16 * h_bin +: 16] != 16'hFFFF) hist[16 * h_bin +: 16] <= hist[16 * h_bin +: 16] + 16'd1;
	if (busy) el <= el + 32'd1;
	if (rst) begin
		st <= E_IDLE; busy <= 1'b0; DDRAM_RD <= 1'b0; DDRAM_WE <= 1'b0; DDRAM_ADDR <= BASE_W; DDRAM_BURSTCNT <= 8'd1;
		DDRAM_DIN <= 64'd0; DDRAM_BE <= 8'hFF;
		count <= 32'd0; sum_first <= 32'd0; sum_last <= 32'd0; wait_sum <= 32'd0; min_first <= 16'hFFFF;
		max_first <= 16'd0; max_last <= 16'd0; wait_max <= 16'd0; t_acc <= 32'd0; t_done <= 32'd0; words <= 32'd0;
		mism <= 32'd0; mm_off <= 32'd0; mm_exp <= 32'd0; mm_got <= 32'd0; hist <= '0;
		bc <= 8'd1; mask <= 21'd0; off <= 21'd0; last_off <= 21'd0; lfsr <= 32'd1; left <= 17'd0;
		outst_left <= 17'd0; beats <= 8'd0; lat <= 32'd0; el <= 32'd0; wcur <= 16'd0; g <= 16'd0;
		first_seen <= 1'b0; expw <= 64'd0; h_go <= 1'b0; h_bin <= 6'd0;
	end
	else case (st)
		E_IDLE: if (start) begin
			busy <= 1'b1;
			count <= 32'd0; sum_first <= 32'd0; sum_last <= 32'd0; wait_sum <= 32'd0; min_first <= 16'hFFFF;
			max_first <= 16'd0; max_last <= 16'd0; wait_max <= 16'd0; t_acc <= 32'd0; t_done <= 32'd0;
			words <= 32'd0; mism <= 32'd0; mm_off <= 32'd0; mm_exp <= 32'd0; mm_got <= 32'd0; hist <= '0;
			bc <= p2((bc_arg == 8'd0) ? 8'd1 : bc_arg);
			mask <= mask_v & ~({13'd0, p2((bc_arg == 8'd0) ? 8'd1 : bc_arg)} - 21'd1);
			off <= 21'd0;
			lfsr <= (seed == 32'd0) ? 32'h1F2E_3D4C : seed;
			left <= (n_arg == 17'd0) ? 17'h10000 : n_arg;
			outst_left <= (n_arg == 17'd0) ? 17'h10000 : n_arg;
			el <= 32'd0;
			wcur <= 16'd0;
			case (mode)
				4'd1: st <= E_RD;
				4'd2: st <= E_WR;
				4'd3: st <= E_RT;
				4'd4: st <= E_RAWW;
				default: st <= E_FIN;
			endcase
		end

		// ---- RDLAT: one read at a time
		E_RD: begin
			if (!DDRAM_RD) begin
				DDRAM_RD <= 1'b1; DDRAM_ADDR <= BASE_W | {8'd0, off}; DDRAM_BURSTCNT <= bc; wcur <= 16'd0;
			end
			else if (!DDRAM_BUSY) begin
				DDRAM_RD <= 1'b0;
				note_wait;
				lat <= 32'd0; beats <= bc; first_seen <= 1'b0;
				st <= E_RDW;
			end
			else wcur <= wcur + 16'd1;
		end
		E_RDW: begin
			lat <= lat + 32'd1;
			if (DDRAM_DOUT_READY) begin
				words <= words + 32'd1;
				if (!first_seen) begin first_seen <= 1'b1; note_lat(lat + 32'd1); end
				beats <= beats - 8'd1;
				if (beats == 8'd1) begin
					sum_last <= sum_last + lat + 32'd1;
					if (sat16(lat + 32'd1) > max_last) max_last <= sat16(lat + 32'd1);
					left <= left - 17'd1;
					lfsr <= step(lfsr);
					off <= next_off;
					g <= gap;
					st <= (left == 17'd1) ? E_FIN : (gap == 16'd0) ? E_RD : E_GAP;
				end
			end
		end
		E_GAP: if (g > 16'd1) g <= g - 16'd1; else st <= E_RD;

		// ---- WRTP: bursts back to back, then the completion read
		E_WR: begin
			if (!DDRAM_WE) begin
				DDRAM_WE <= 1'b1; DDRAM_ADDR <= BASE_W | {8'd0, off}; DDRAM_BURSTCNT <= bc;
				DDRAM_DIN <= dword(off, lfsr); beats <= bc; wcur <= 16'd0;
			end
			else if (!DDRAM_BUSY) begin
				words <= words + 32'd1;
				note_wait;
				if (beats == 8'd1) begin
					// the burst's last beat taken: the next burst's first beat in the next cycle, or the end
					last_off <= DDRAM_ADDR[20:0] + {13'd0, bc} - 21'd1;
					expw <= DDRAM_DIN;
					left <= left - 17'd1;
					lfsr <= step(lfsr);
					if (left == 17'd1) begin
						DDRAM_WE <= 1'b0;
						t_acc <= el + 32'd1;
						st <= E_WDR;
					end
					else begin
						DDRAM_ADDR <= BASE_W | {8'd0, next_off}; DDRAM_DIN <= dword(next_off, step(lfsr));
						off <= next_off; beats <= bc;
					end
				end
				else begin
					beats <= beats - 8'd1;
					DDRAM_DIN <= DDRAM_DIN + 64'd1;
				end
			end
			else wcur <= wcur + 16'd1;
		end
		E_WDR: begin
			if (!DDRAM_RD) begin DDRAM_RD <= 1'b1; DDRAM_ADDR <= BASE_W | {8'd0, last_off}; DDRAM_BURSTCNT <= 8'd1; end
			else if (!DDRAM_BUSY) begin DDRAM_RD <= 1'b0; st <= E_WDRW; end
		end
		E_WDRW: if (DDRAM_DOUT_READY) begin
			t_done <= el + 32'd1;
			if (DDRAM_DOUT !== expw) begin
				mism <= mism + 32'd1;
				mm_off <= {11'd0, last_off}; mm_exp <= expw[31:0]; mm_got <= DDRAM_DOUT[31:0];
			end
			st <= E_FIN;
		end

		// ---- RDTP: commands back to back, every word counted
		E_RT: begin
			if (DDRAM_RD && !DDRAM_BUSY) begin
				note_wait;
				left <= left - 17'd1;
				lfsr <= step(lfsr);
				off <= next_off;
				if (left == 17'd1) DDRAM_RD <= 1'b0;
				else DDRAM_ADDR <= BASE_W | {8'd0, next_off};
			end
			else if (!DDRAM_RD && left != 17'd0) begin
				DDRAM_RD <= 1'b1; DDRAM_ADDR <= BASE_W | {8'd0, off}; DDRAM_BURSTCNT <= bc;
			end
			else if (DDRAM_RD) wcur <= wcur + 16'd1;
			if (DDRAM_DOUT_READY) begin
				words <= words + 32'd1;
				if (words + 32'd1 == {15'd0, outst_left} * {24'd0, bc}) begin t_done <= el + 32'd1; st <= E_FIN; end
			end
		end

		// ---- RAW: write a word, read it back at once
		E_RAWW: begin
			if (!DDRAM_WE) begin
				DDRAM_WE <= 1'b1; DDRAM_ADDR <= BASE_W | {8'd0, off}; DDRAM_BURSTCNT <= 8'd1;
				DDRAM_DIN <= dword(off, lfsr); wcur <= 16'd0;
			end
			else if (!DDRAM_BUSY) begin
				DDRAM_WE <= 1'b0;
				note_wait;
				expw <= DDRAM_DIN;
				DDRAM_RD <= 1'b1;     // the read of the same word, presented from the next cycle
				st <= E_RAWR;
			end
			else wcur <= wcur + 16'd1;
		end
		E_RAWR: if (!DDRAM_BUSY) begin
			DDRAM_RD <= 1'b0;
			note_wait;
			lat <= 32'd0;
			st <= E_RAWD;
		end
		else wcur <= wcur + 16'd1;
		E_RAWD: begin
			lat <= lat + 32'd1;
			if (DDRAM_DOUT_READY) begin
				words <= words + 32'd1;
				note_lat(lat + 32'd1);
				if (DDRAM_DOUT !== expw) begin
					if (mism == 32'd0) begin mm_off <= {11'd0, off}; mm_exp <= expw[31:0]; mm_got <= DDRAM_DOUT[31:0]; end
					mism <= mism + 32'd1;
				end
				left <= left - 17'd1;
				lfsr <= step(lfsr);
				off <= next_off;
				st <= (left == 17'd1) ? E_FIN : E_RAWW;
			end
		end

		E_FIN: begin
			DDRAM_RD <= 1'b0; DDRAM_WE <= 1'b0;
			st <= E_FIN2;           // one cycle for the last histogram update
		end
		default: begin   // E_FIN2
			DDRAM_RD <= 1'b0; DDRAM_WE <= 1'b0;
			busy <= 1'b0; done <= 1'b1; st <= E_IDLE;
		end
	endcase
end

endmodule

`default_nettype wire
