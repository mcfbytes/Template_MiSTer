// SPDX-License-Identifier: GPL-3.0-or-later
// BENCH ONLY. An HVIO IOPLL's start for de25_pll_guard: it locks by itself, or only after a recalibration in the
// guide's order (UG 813671 6.2.2), or never. Unlocked it runs free at about a third of its rate, as on the board.
`timescale 1ns/1ps
module pll_guard_model #(parameter real HALF_NS = 5.0)
(
	input wire refclk, input wire rst, output reg outclk_0 = 1'b0, output wire locked,
	input wire clk, input wire [8:0] address, input wire read, input wire write, input wire [7:0] writedata,
	output reg [7:0] readdata = 8'h00
);
// knobs, set by the bench before user mode
real    self_ns = 200.0;    // reset release to lock without help; below 0: not by itself
integer good_try = 1;       // the recalibration that brings the lock; 0: none does
integer pin_try = 0;        // the pulse of rst that brings the lock; 0: none does
real    port_ns = 0.0;      // time from which the port answers (all ones, writes ignored, before); below 0: never
real    lock_ns = 2000.0;   // request to lock
reg     drop = 1'b0;        // the lock is lost while 1
real    dip_ns = 0.0;       // the lock leaves for this long when the request bit is cleared, as on the board
reg     late = 1'b0;        // 1: a recalibration's lock comes only after the request bit is cleared

reg         lk = 1'b0, cal = 1'b0;     // cal: calibrated, so it locks whenever it is out of reset
integer     n_req = 0, n_pin = 0, writes = 0, reads = 0, bad = 0, gen = 0;
reg  [31:0] r [0:127];
reg  [31:0] m0 [0:127];                // the values as compiled
integer     k, n = 0;
reg         act = 0, was_wr = 0, rst_done = 0, up = 0;
reg   [6:0] a = 0;
reg  [31:0] w = 0, old;
realtime    t_rst = 0;
wire        pr = r[7'h20][2];
assign locked = lk & ~drop & ~rst & ~pr;
initial begin
	for (k = 0; k < 128; k = k + 1) r[k] = 32'h0;
	r[7'h10] = 32'h0400_8501; r[7'h16] = 32'h0020_0180; r[7'h20] = 32'h0000_1230; r[7'h12] = 32'h1234_0055;
	r[7'h22] = 32'h00AB_0007; r[7'h04] = 32'h0000_00F0;
	for (k = 0; k < 128; k = k + 1) m0[k] = r[k];
end
task start(input real ns); fork begin : s
	integer g; g = gen;
	#(ns) if (g == gen) lk = 1'b1;
end join_none endtask
always @(posedge rst or posedge pr) begin lk = 1'b0; gen = gen + 1; end
always @(negedge rst) begin
	n_pin = n_pin + 1;                  // the first is user mode's
	if (self_ns >= 0.0 || cal) start(self_ns >= 0.0 ? self_ns : 200.0);
	else if (pin_try != 0 && n_pin == pin_try + 1) begin cal = 1'b1; start(lock_ns); end
end
initial forever begin : osc
	if (rst !== 1'b0 || pr) begin outclk_0 = 1'b0; #1; end
	else #(lk & ~drop ? HALF_NS : 2.9 * HALF_NS) outclk_0 = ~outclk_0;
end
always @(posedge clk) begin
	if ((read || write) && !act) begin act = 1; n = 1; was_wr = write; a = address[6:0]; w = 0; end
	else if (act) n = n + 1;
	if (read && write) bad = bad + 1;
	if (act && n >= 6 && n <= 9) begin
		up = (port_ns >= 0.0) && ($realtime >= port_ns);
		if (was_wr) w[(n - 6) * 8 +: 8] = writedata;
		else readdata <= up ? r[a] >> ((n - 6) * 8) : 8'hFF;
	end
	if (act && n == 10) begin
		if (!was_wr) reads = reads + 1;
		else if (up) begin
			writes = writes + 1; old = r[a];
			if (a != 7'h04 && !r[7'h04][0]) begin $display("FAIL model: a write to %h before 0x10 bit 0", {a, 2'b00}); bad = bad + 1; end
			if (((w ^ m0[a]) & ~(a == 7'h04 ? 32'h1 : a == 7'h16 ? 32'h0020_0080 : a == 7'h20 ? 32'h4 :
			     a == 7'h12 ? 32'h4000 : a == 7'h22 ? 32'h800 : 32'h0)) != 0) begin
				$display("FAIL model: %h written to %h, compiled %h", w, {a, 2'b00}, m0[a]); bad = bad + 1;
			end
			r[a] = w;
			if (a == 7'h20 && w[2]) begin t_rst = $realtime; rst_done = 0; end
			if (a == 7'h20 && !w[2] && old[2] && $realtime - t_rst >= 10.0) rst_done = 1;
			if (a == 7'h22 && w[11] && !old[11]) begin
				if (!rst_done || !r[7'h12][14] || (r[7'h16] & 32'h0020_0080) != 0) begin
					$display("FAIL model: a request out of the guide's order"); bad = bad + 1;
				end
				n_req = n_req + 1; rst_done = 0;
				if (good_try != 0 && n_req >= good_try) begin cal = 1'b1; if (!late) start(lock_ns); end
			end
			if (a == 7'h22 && !w[11] && old[11] && cal && (late || dip_ns > 0.0)) begin
				lk = 1'b0; gen = gen + 1; start(late ? lock_ns : dip_ns);
			end
		end
	end
	if (act && n == 22) act = 0;
end
endmodule
