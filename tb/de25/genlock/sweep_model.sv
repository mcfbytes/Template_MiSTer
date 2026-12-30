// SPDX-License-Identifier: GPL-3.0-or-later
// ascal's output sweep (sys/ascal.vhd, OSWEEP, vrr 0): the same registers and the same pipeline, without the picture.
// tb/de25/genlock/ascal_gl_tb.sv holds it against the real scaler's netlist, clock for clock.
`timescale 1ns/1ps
module sweep_model
(
	input  wire        clk, ce,
	input  wire [11:0] htotal, hsstart, hsend, hdisp, vtotal, vsstart, vsend, vdisp, vmin, vmax,
	input  wire        load,             // the counters from the scaler, once: the two start apart after reset
	input  wire [59:0] l_d,
	output reg         hs = 1'b0, vs = 1'b0, de = 1'b0,
	output reg         vss = 1'b0,
	output wire [11:0] hcpt, vcpt
);
reg [11:0] ht = 0, hss = 0, hse = 0, hd = 0, vt = 0, vst = 0, vse = 0, vd = 0, vmi = 0, vma = 0;
reg [11:0] h = 0, v = 0, v1 = 0, v2 = 0, v3 = 0;
reg [11:0] hsv = 0, vsv = 0, dev = 0;
always @(posedge clk) begin
	ht <= htotal; hss <= hsstart; hse <= hsend; hd <= hdisp; vt <= vtotal; vst <= vsstart; vse <= vsend; vd <= vdisp;
	vmi <= vmin; vma <= vmax;
	if (load) {h, v, v1, v2, v3} <= l_d;
	else if (ce) begin
		if ({1'b0, h} + 13'd1 < {1'b0, ht}) h <= h + 1'd1;
		else begin
			h <= 12'd0; v3 <= {1'b0, v3} + 13'd1 >= {1'b0, vt} ? 12'd0 : v3 + 1'd1;
			v2 <= v3; v1 <= v2; v <= v1;
		end
		hsv <= {hsv[10:0], h >= hss && h < hse};
		vsv <= {vsv[10:0], (v == vst && h >= hss) || (v > vst && v < vse) || (v == vse && h < hss)};
		dev <= {dev[10:0], h < hd && v < vd};
		hs <= hsv[11]; vs <= vsv[11]; de <= dev[11];
		vss <= v2 >= vmi && v2 <= vma;
	end
end
assign hcpt = h, vcpt = v;
endmodule
