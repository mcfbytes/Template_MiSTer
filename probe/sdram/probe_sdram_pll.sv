// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  probe_sdram_pll.sv -- PROBE 1's clocks on the DE25-Nano (docs/DE25-PROBES.md)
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

// CONTRACT. de25_pll_core as de25/core_mhz.<revision> makes it for a Probe_SDRAM revision: outclk_0 the controller's
// clock F, outclk_1 F at the revision's starting phase (SDRAM_CLK, through de25_sdram_clk), outclk_2 F/2 (clk_sys,
// hps_io's). With PROBE_SDRAM_DPS the IP carries the dynamic phase-shift ports (the core_mhz file's `dps` token,
// de25/ip/make-ip.sh) and they are wired through; without it they are not, phase_done reads 1 and a shift request
// ends at once with no phase change. The instance name in the probe is `pll` and the IOPLL's `pll_core`, so the
// qsf's location assignment is the Template's path. Reset as de25/rtl/pll.sv: `por` from configuration until 15
// reference cycles after the release.

module probe_sdram_pll
(
	input  wire       refclk,
	input  wire       rst,
	output wire       outclk_0,
	output wire       outclk_1,
	output wire       outclk_2,
	output wire       locked,
	input  wire       scanclk,
	input  wire       phase_en,
	input  wire       updn,
	input  wire [4:0] cntsel,
	input  wire [2:0] num_phase_shifts,
	output wire       phase_done
);

reg [3:0] por = 4'hF;
always @(posedge refclk) if (por != 4'd0) por <= por - 4'd1;

`ifdef PROBE_SDRAM_DPS
de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .outclk_0(outclk_0), .outclk_1(outclk_1),
	.outclk_2(outclk_2), .locked(locked), .scanclk(scanclk), .phase_en(phase_en), .updn(updn), .cntsel(cntsel),
	.num_phase_shifts(num_phase_shifts), .phase_done(phase_done));
`else
de25_pll_core pll_core(.refclk(refclk), .rst(rst | (por != 4'd0)), .outclk_0(outclk_0), .outclk_1(outclk_1),
	.outclk_2(outclk_2), .locked(locked));
assign phase_done = 1'b1;
`endif

endmodule

`default_nettype wire
