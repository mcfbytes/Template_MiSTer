// SPDX-License-Identifier: GPL-3.0-or-later
// BENCH ONLY. The IP behind de25_rates: the glitch-free selector, and an IOPLL whose clocks follow its registers.
`timescale 1ns/1ps

// intelclkctrl's glitch-free selector without ENABLE, as generated: three flops an input, the last on the falling edge
module de25_clksel(input wire inclk0x, input wire inclk1x, input wire clkselect, output wire outclk);
reg [1:0] e0 = 2'b00, e1 = 2'b00, e2 = 2'b00;
wire q0 = ~clkselect & ~e2[1];
wire q1 =  clkselect & ~e2[0];
always @(posedge inclk0x) begin e0[0] <= q0; e1[0] <= e0[0]; end
always @(negedge inclk0x) e2[0] <= e1[0];
always @(posedge inclk1x) begin e0[1] <= q1; e1[1] <= e0[1]; end
always @(negedge inclk1x) e2[1] <= e1[1];
assign outclk = (inclk0x & e2[0]) | (inclk1x & e2[1]);
endmodule

// An IOPLL with the HVIO reconfiguration port. Unlocked, its outputs run wild, runts included (QUIET: they stand).
// New counters count from a request made in the guide's order (UG 813671 6.2.2): registers opened, calibration status
// cleared, reset pulsed, calibration permitted.
module rate_pll_model #(parameter integer NOUT = 1, parameter real REF = 50.0, parameter [31:0] C40 = 0, C44 = 0,
                        parameter [32*NOUT-1:0] CC = 0, parameter integer QUIET = 0)
(
	output reg [NOUT-1:0] outclk, output wire locked,
	input wire clk, input wire [8:0] address, input wire read, input wire write, input wire [7:0] writedata,
	output reg [7:0] readdata, input wire in_use
);
// knobs
real    self_ns = 2000.0;    // user mode to the first lock; below 0: never
real    lock_ns = 7000.0;    // request to lock
real    stale_ns = 0.0;      // `locked` stays up this long into the reset
integer no_lock = 0;         // requests that bring no lock from now on
integer rd_fault = 0;        // reads of C0 with bit 0 flipped from now on, once C0 has been written
reg     dead = 1'b0;         // the port reads all ones; it always does while the PLL is in reset
reg     mute = 1'b0;         // and also without lock and while a calibration is requested
reg     drop = 1'b0;         // the lock is lost while 1

realtime    t0 = 0;                                     // the moment the outputs start together
reg         lk = 1'b0, stale = 1'b0, run = 1'b0;
integer     bad = 0, writes = 0, reads = 0, n_req = 0, gen = 0, k;
reg  [31:0] r [0:127];
reg  [31:0] m0 [0:127];
reg         c0_w = 1'b0, rst_done = 1'b0;
wire        pr = r[7'h20][2];
assign locked = (lk | stale) & ~drop;

function automatic integer mt(input [31:0] v); mt = v[31] ? 1 : v[28:20]; endfunction
function automatic integer nt(input [31:0] v); nt = v[8] ? 1 : v[7:0] + v[16:9]; endfunction
function automatic integer ct(input [31:0] v); ct = v[8] ? 1 : v[7:0] + v[30:23]; endfunction
function automatic real vco_ns(input integer dummy); vco_ns = 1000.0 * nt(r[7'h10]) / (REF * mt(r[7'h10])); endfunction
function automatic legal(input integer dummy);
	integer q;
	legal = mt(r[7'h10]) > 0 && nt(r[7'h10]) > 0;
	if (legal) legal = vco_ns(0) >= 0.3125 && vco_ns(0) <= 1.66667;
	for (q = 0; q < NOUT; q = q + 1) if (ct(r[7'h17 + q]) < 1) legal = 1'b0;
endfunction

initial begin
	outclk = {NOUT{1'b0}}; readdata = 8'h00;
	for (k = 0; k < 128; k = k + 1) r[k] = 32'h0;
	r[7'h04] = 32'h0000_00F0; r[7'h16] = 32'h0020_0180; r[7'h20] = 32'h0000_1230; r[7'h12] = 32'h1234_0055;
	r[7'h22] = 32'h00AB_0007;
	r[7'h10] = C40 | 32'h6004_0000 | (C40[8] ? 32'h0000_0201 : 32'h0);    // a bypassed N keeps counts in it
	r[7'h11] = C44 ^ 32'hA5A5_0042;                                       // the IP's own charge pump
	for (k = 0; k < NOUT; k = k + 1) r[7'h17 + k] = CC[32*k +: 32] | 32'h0040_0200;
	for (k = NOUT; k < 7; k = k + 1) r[7'h17 + k] = 32'hDEAD_0000 + k;
	for (k = 0; k < 128; k = k + 1) m0[k] = r[k];
	if (self_ns >= 0.0) begin #0.1; #(self_ns) if (gen == 0) begin t0 = $realtime; run = 1'b1; lk = 1'b1; end end
end

// edge e of output g is at t0 + phase + e half periods: absolute times, so nothing drifts
genvar g;
generate for (g = 0; g < NOUT; g = g + 1) begin : g_o
	integer e = 0, mygen = -1;
	real    half, ph, d;
	initial begin
		#0.05;
		forever begin
			if (!run) begin
				mygen = -1;
				if (QUIET != 0) begin outclk[g] = 1'b0; @(posedge run); end
				else begin #(0.3 + ($urandom % 9000) / 1000.0) if (!run) outclk[g] = ~outclk[g]; end
			end
			else begin
				if (mygen != gen) begin
					mygen = gen; e = 0; outclk[g] = 1'b0;
					half = vco_ns(0) * ct(r[7'h17 + g]) / 2.0;
					ph = ($itor({r[7'h17 + g][18:11], r[7'h17 + g][21:19]}) - 8.0) / 8.0 * vco_ns(0);
					while (t0 + ph + e * half < $realtime) e = e + 2;      // the last wild wait ran past t0
				end
				d = t0 + ph + e * half - $realtime;
				if (d > 0.0) #(d);
				if (run && mygen == gen) begin outclk[g] = ~e[0]; e = e + 1; end
			end
		end
	end
end endgenerate

always @(posedge pr) begin
	run = 1'b0; lk = 1'b0; gen = gen + 1; rst_done = 1'b0;
	if (stale_ns > 0.0) fork begin stale = 1'b1; #(stale_ns) stale = 1'b0; end join_none
end
always @(negedge pr) rst_done = 1'b1;
task start; fork begin : s
	integer q; q = gen;
	#(lock_ns) if (q == gen) begin t0 = $realtime; run = 1'b1; lk = 1'b1; end
end join_none endtask

task err(input string s); begin bad = bad + 1; $display("FAIL model: %0s at %0t", s, $time); end endtask
function automatic [31:0] may(input [6:0] a);     // the bits a user of the port may change
	case (a)
		7'h04: may = 32'h0000_0001;  7'h16: may = 32'h0020_0080;  7'h10: may = 32'h9FF3_FFFF;
		7'h11: may = 32'h0000_FFFE;  7'h20: may = 32'h0000_0004;  7'h12: may = 32'h0000_4000;
		7'h22: may = 32'h0000_0800;
		default: may = (a >= 7'h17 && a < 7'h17 + NOUT) ? 32'hFFBF_F9FF : 32'h0;
	endcase
endfunction
integer    n = 0;
reg        act = 1'b0, was_wr = 1'b0;
reg  [6:0] a = 0;
reg [31:0] w = 0, old, v;
always @(posedge clk) begin
	if ((read || write) && !act) begin
		act = 1; n = 1; was_wr = write; a = address[6:0]; w = 0;
		if (in_use) err("the port is used while the PLL is selected");
		if (read && pr) err("a read while the PLL is in reset");
		if (address[8:7] != 0 || (read && write)) err("a bad access");
	end
	else if (act) n = n + 1;
	if (act && n >= 6 && n <= 9) begin
		if (was_wr) w[(n - 6) * 8 +: 8] = writedata;
		else begin
			v = r[a] ^ ((a == 7'h17 && c0_w && rd_fault > 0) ? 32'h1 : 32'h0);
			readdata <= (dead || pr || (mute && (!lk || r[7'h22][11]))) ? 8'hFF : v[(n - 6) * 8 +: 8];
		end
	end
	if (act && n == 10) begin
		if (!was_wr) begin reads = reads + 1; if (a == 7'h17 && c0_w && rd_fault > 0) rd_fault = rd_fault - 1; end
		else begin
			writes = writes + 1; old = r[a];
			if (a != 7'h04 && !r[7'h04][0]) err("a write before the registers were opened");
			if (((w ^ m0[a]) & ~may(a)) != 0) err($sformatf("%h written to %h, compiled %h", w, {a, 2'b00}, m0[a]));
			r[a] = w;
			if (a == 7'h17) c0_w = 1'b1;
			if (a == 7'h22 && w[11] && !old[11]) begin
				if (!rst_done || !r[7'h12][14] || (r[7'h16] & 32'h0020_0080) != 0) err("a request out of the guide's order");
				n_req = n_req + 1;
				// a row of zeros has no period (NaN): such a PLL never locks, and its outputs may not be asked for an edge
				if (!legal(0)) err("the VCO is out of range, or a counter is 0");
				if (no_lock > 0) no_lock = no_lock - 1; else if (legal(0)) start;
			end
		end
	end
	if (act && n == 22) act = 0;
end
endmodule
