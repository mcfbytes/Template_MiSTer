// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_pin_scan.sv -- counts the edges on N input-only pins over a gate timed by BF23 (probe/pinscan/README.md)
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

// Built only with MISTER_DE25_PIN_SCAN. Each pin clocks its own 4-bit counter; its MSB (pin/16) is synchronised
// into clk, and a gate ends after 2^GATE_LOG2 pin cycles of channel REF (BF23). Channel N counts clk itself (V16).
module de25_pin_scan #(
	parameter integer N         = 98,
	parameter integer REF       = 0,               // the gate's channel: BF23, CLOCK2_50
	parameter integer GATE_LOG2 = 24,              // the gate, in REF pin cycles
	parameter integer TMO_LOG2  = 26               // a gate with no REF edges ends after 2^TMO_LOG2 clk cycles
)(
	input  wire          clk,
	input  wire          rst,
	input  wire  [N-1:0] pins,
	input  wire    [5:0] rword,
	output reg    [31:0] rdata,
	input  wire          wr,
	input  wire    [5:0] wword,
	input  wire   [31:0] wdata,
	input  wire    [3:0] be
);

localparam [31:0] MAGIC = 32'h5053434E;           // "PSCN"
localparam  [7:0] VER   = 8'd1;
localparam integer NC   = N + 1;                  // the pins, then V16
localparam integer CW   = 28;

wire [N-1:0] msb;
genvar g;
generate
	for (g = 0; g < N; g = g + 1) begin : ch
		de25_pin_scan_div div(.pin(pins[g]), .msb(msb[g]));
	end
endgenerate

// three-flop synchroniser on every MSB, then a rising-edge detect
reg [N-1:0] s0 = {N{1'b0}};
reg [N-1:0] s1 = {N{1'b0}}, s2 = {N{1'b0}}, s3 = {N{1'b0}};
always @(posedge clk) begin
	s0 <= msb;
	s1 <= s0;
	s2 <= s1;
	s3 <= s2;
end
wire [N-1:0] rise = s2 & ~s3;

reg  [CW-1:0] cnt  [0:NC-1];
reg  [CW-1:0] h0   [0:NC-1];                       // the newest gate's counts, then the two before it
reg  [CW-1:0] h1   [0:NC-1];
reg  [CW-1:0] h2   [0:NC-1];
reg  [GATE_LOG2-5:0] refn = 0;                     // REF's MSB rises per gate: 2^(GATE_LOG2-4)
reg  [TMO_LOG2-1:0]  tmo  = 0;
reg  [31:0] seq = 32'd0;
reg         last_tmo = 1'b0, any_tmo = 1'b0;
reg   [6:0] sel = 7'd0;

wire ref_end = rise[REF] && &refn;
wire tmo_end = &tmo;
wire gate_end = ref_end | tmo_end;

integer i;
always @(posedge clk) begin
	if (rst) begin
		refn <= 0;
		tmo  <= 0;
		seq  <= 32'd0;
		last_tmo <= 1'b0;
		any_tmo  <= 1'b0;
		for (i = 0; i < NC; i = i + 1) begin
			cnt[i] <= {CW{1'b0}};
			h0[i]  <= {CW{1'b0}};
			h1[i]  <= {CW{1'b0}};
			h2[i]  <= {CW{1'b0}};
		end
	end else begin
		if (rise[REF]) refn <= refn + 1'd1;
		tmo <= gate_end ? {TMO_LOG2{1'b0}} : tmo + 1'd1;
		for (i = 0; i < NC; i = i + 1) begin
			if (gate_end) begin
				h0[i]  <= cnt[i] + ((i < N) ? rise[i % N] : 1'b1);
				h1[i]  <= h0[i];
				h2[i]  <= h1[i];
				cnt[i] <= {CW{1'b0}};
			end else if ((i < N) ? rise[i % N] : 1'b1) begin
				cnt[i] <= (&cnt[i]) ? cnt[i] : cnt[i] + 1'd1;
			end
		end
		if (gate_end) begin
			seq      <= seq + 1'd1;
			last_tmo <= ~ref_end;
			any_tmo  <= any_tmo | ~ref_end;
			if (tmo_end) refn <= 0;
		end
	end
	if (wr && wword == 6'd4 && be[0]) sel <= wdata[6:0];
end

wire [6:0] sc = (sel < NC) ? sel : 7'd0;
always @* begin
	rdata = 32'd0;
	case (rword)
		6'd0: rdata = MAGIC;
		6'd1: rdata = {VER, NC[7:0], REF[7:0], GATE_LOG2[7:0]};
		6'd2: rdata = seq;
		6'd3: rdata = {30'd0, any_tmo, last_tmo};
		6'd4: rdata = {25'd0, sel};
		6'd5: rdata = {{(32-CW){1'b0}}, h0[sc]};
		6'd6: rdata = {{(32-CW){1'b0}}, h1[sc]};
		6'd7: rdata = {{(32-CW){1'b0}}, h2[sc]};
		6'd8: rdata = seq;
		6'd9: rdata = TMO_LOG2;
		default: rdata = 32'd0;
	endcase
end

endmodule

// The per-pin prescaler: the pin is its clock, on local routing (GLOBAL_SIGNAL OFF in probe/pinscan's pin script).
module de25_pin_scan_div (
	input  wire pin,
	output wire msb
);
reg [3:0] c = 4'd0;
always @(posedge pin) c <= c + 1'd1;
assign msb = c[3];
endmodule

`default_nettype wire
