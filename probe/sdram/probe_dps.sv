// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_dps.sv -- PROBE 1's IOPLL dynamic phase shift driver (docs/DE25-PROBES.md)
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

// CONTRACT. One dynamic phase shift of the IOPLL per request, driven on the scan clock (the core's CLK_50M), with
// the IOPLL ports' handshake as the IOPLL user guide gives it and as no board has shown for Agilex 5: cntsel,
// updn and num_phase_shifts set, phase_en raised until phase_done is seen low (at most EN_MAX scan cycles), then
// lowered, and phase_done awaited high (at least MIN_WAIT, at most DONE_MAX scan cycles). Every operation ends,
// whatever phase_done does: one that never saw phase_done low sets saw_low 0, one that saw no high by DONE_MAX
// counts a timeout. The board answers whether the phase moved (PROBE 1's sweep shows it as a moving window).
//  * The request side (clk, the probe's clock): req_go for one cycle with the parameters stable until ack; busy
//    from req_go until the operation's end is seen back on clk. The parameters cross as quasi-static levels.
//  * scanclk is the clock this module runs on; the parent wires it to the IOPLL's scanclk as well.

module probe_dps #(
	parameter EN_MAX   = 64,
	parameter MIN_WAIT = 4,
	parameter DONE_MAX = 65535
)
(
	input  wire       clk,
	input  wire       rst,             // on clk
	input  wire       req_go,
	input  wire       req_updn,
	input  wire [4:0] req_cntsel,
	input  wire [2:0] req_nshift,
	output reg        busy,
	output reg  [15:0] ops,            // operations finished (clk side)
	output wire [7:0] timeouts,        // operations that saw no phase_done high (scan side, read quasi-statically)
	output wire       saw_low,         // the last operation saw phase_done low

	input  wire       scanclk,
	input  wire       rst_scan,        // on scanclk
	output reg        phase_en,
	output reg        updn,
	output reg  [4:0] cntsel,
	output reg  [2:0] num_phase_shifts,
	input  wire       phase_done
);

// the clk side
reg  req_t;          // toggles per request
wire ack_c;          // the scan side's ack toggle, on clk
reg  updn_c;
reg  [4:0] cntsel_c;
reg  [2:0] nshift_c;
always @(posedge clk) begin
	if (rst) begin
		req_t <= 1'b0; busy <= 1'b0; ops <= 16'd0; updn_c <= 1'b1; cntsel_c <= 5'd1; nshift_c <= 3'd1;
	end
	else if (req_go && !busy) begin
		req_t <= ~req_t; busy <= 1'b1; updn_c <= req_updn; cntsel_c <= req_cntsel; nshift_c <= req_nshift;
	end
	else if (busy && ack_c == req_t) begin
		busy <= 1'b0; ops <= ops + 16'd1;
	end
end

// the scan side
wire req_s, done_s;
reg  ack_t;
reg  [1:0] st;
reg  [15:0] t;
reg  [7:0] tmo;
reg  low_seen;
lw_sync #(.W(1)) s_req(.clk(scanclk), .d(req_t), .q(req_s));
lw_sync #(.W(1)) s_done(.clk(scanclk), .d(phase_done), .q(done_s));
lw_sync #(.W(1)) s_ack(.clk(clk), .d(ack_t), .q(ack_c));
assign timeouts = tmo;
assign saw_low = low_seen;

localparam [1:0] D_IDLE = 2'd0, D_EN = 2'd1, D_WAIT = 2'd2;
always @(posedge scanclk) begin
	if (rst_scan) begin
		st <= D_IDLE; ack_t <= 1'b0; t <= 16'd0; tmo <= 8'd0; low_seen <= 1'b0;
		phase_en <= 1'b0; updn <= 1'b1; cntsel <= 5'd1; num_phase_shifts <= 3'd1;
	end
	else case (st)
		D_IDLE: if (req_s != ack_t) begin
			// the parameters have stood since the toggle left clk: two scan samples at least
			updn <= updn_c; cntsel <= cntsel_c; num_phase_shifts <= nshift_c;
			t <= 16'd0;
			st <= D_EN;
		end
		D_EN: begin
			phase_en <= 1'b1;
			t <= t + 16'd1;
			if ((phase_en && !done_s) || t == EN_MAX[15:0]) begin
				phase_en <= 1'b0;
				low_seen <= !done_s;
				t <= 16'd0;
				st <= D_WAIT;
			end
		end
		default: begin
			t <= t + 16'd1;
			if ((done_s && t >= MIN_WAIT[15:0]) || t == DONE_MAX[15:0]) begin
				if (!done_s && tmo != 8'hFF) tmo <= tmo + 8'd1;
				ack_t <= ~ack_t;
				st <= D_IDLE;
			end
		end
	endcase
end

endmodule

`default_nettype wire
