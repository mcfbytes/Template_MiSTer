// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  lw_gp.sv -- part of the DE25-Nano framework (sys/de25)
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
`include "de25_map.vh"

//============================================================================
//  lw_gp  --  the shell page at LW 0x1_0000: the shell ID words, DDR_CTRL, the fabric release, and the link
//             register pair (GPO, GPI) that the Agilex 5 lacks, built in fabric behind hps_lw_bridge_a5; and the
//             register bus's read mux, which keeps the window out until the fabric is released
//
//  CONTRACT.  lw_gp's bridge side is part of the SHELL (stage 1: alive once rst falls); the window and the core
//  are stage 2, clocked once RELEASE is first set and held in reset while it is clear.
//   * The page (byte offsets; names in sys/de25/de25_map.vh): 0x000 SHELL_MAGIC "A5SH", 0x004 SHELL_GEN
//     {LwMapGeneration, version}, 0x008 SHELL_CAPS (CAPS), 0x00C SHELL_STAT {27'd0, CRAM_FAIL, CRAM_READY,
//     released, ddr_idle, 1'b0}, 0x010 DDR_CTRL {31'd0, RUN}, 0x014 FABRIC_CTRL {31'd0, RELEASE}, 0x018 TICKS,
//     0x01C DDR_STAT (ddr_stat, read only, from shell version 2; it read 0 in version 1), 0x020 CRAM_STAT
//     (cram_stat; a store of 1 to bit 0 clears it, cram_clr), 0x024 SAVE_STAT (save_stat, save_clr, the same way); the pair, F's words where F
//     defines one: 0x100 GPO, 0x104 GPI, 0x108 STATUS {30'd0, ~gp_in[31], gp_in[17]}, 0x114 PAIR_STAT
//     {ovf_count[31:16], 3'd0, level[12:8], 7'd0, ovf}, 0x11C PAIR_MAGIC (the core magic).  Every other offset,
//     0x10C and 0x110 among them, reads 0 and ignores stores.
//   * The bus: bus_rdata is the page's word for an address in the page; outside it, the window's word (win_rdata)
//     while `released`, else 0xDEADBEEF, so the unclocked window is never consulted.  win_write and win_wburst are
//     the firewall's lw_write and lw_wburst for addresses outside the page while `released`, else 0: a store to
//     the window before the release is dropped.  `released` (a clk level from the top) is RELEASE as stage 2
//     sees it: 1 only while the window's domain is out of reset, so 0 again once rst clears RELEASE; never the
//     stage-2 clock-gate enable, which stays set across a warm reboot.
//   * RELEASE (fabric_release) is set by a full-word store with bit 0 = 1 and stays set until rst (the shell's
//     reset: a reconfiguration, or h2f_reset at a warm reboot, which therefore CLEARS it); a store of 0 and
//     lw_hrst alone leave it.  The top opens the stage-2 clocks at its first setting and resets stage 2 while it
//     is clear.
//   * TICKS counts clk cycles from rst, one per cycle, wrapping at 2^32, and returns to 0 with every rst: two
//     reads a known time apart measure the bridge clock, whose frequency nothing here assumes, and a TICKS
//     smaller than an earlier read shows a warm reboot reached the shell.
//   * A shell word takes only a single full 4-byte store (lw_write with lw_be 4'hF in the page): a partial store
//     and every beat of a burst store (lw_wburst) are answered by the firewall and dropped, changing nothing; a
//     store outside the page changes nothing here whatever its offset.  Nothing here is gated by the LW host
//     enable: this page is the bootstrap.  Reads change nothing.
//     Nothing here delays a bus access: every store and read is answered by the firewall in its fixed cycles.
//   * GPO stores are POSTED.  gp_out (clk) is the last stored word at once: GPO reads it back, the GPI view mux
//     and every clk user (GPO[31] -> lw_idv, the OCRAM run latch) take it.  The word also enters a queue of DEPTH
//     words that crosses to clk_sys in store order, one held-data handshake (lw_xfer) at a time: gp_out_sys
//     presents each word for at least MIN_HOLD clk_sys cycles before the next replaces it (it replaces the
//     two-flop copy of the Cyclone V GPO in sys_top.v).  The hold is the handshake's own: a word is launched only
//     once the last one's acknowledge has crossed back, and the new toggle needs two clk_sys stages more, so a
//     word is presented for three clk_sys cycles or more whatever either clock does (MIN_HOLD may not exceed 3).
//     level counts the words stored and not yet presented
//     (queued, or in the handshake); a store that finds DEPTH of them is dropped, sets the
//     sticky ovf (write-1-to-clear) and counts in ovf_count (saturating at 0xFFFF).  Of a dropped store one thing
//     is kept: a 0 in bit 28 (the mailbox's RUN) clears gp_out's bit 28, so the host can stop the mailbox with
//     clk_sys stopped; clk_sys never sees it, and the next store taken writes the whole word.  A stopped clk_sys
//     holds DEPTH words, which apply in order when it runs again.  The crossing needs two clk_sys periods to
//     exceed its 8 ns bundle bound: clk_sys up to 220 MHz.
//   * The HPS reset (lw_hrst) returns GPO to 0 as the hard register is reset with the HPS: gp_out becomes 0, the
//     queue is replaced by the one word 0, GPO stores while it is high are dropped uncounted, RUN clears.  A
//     PAIR_STAT write-1-to-clear is taken in every cycle, the one lw_hrst rises in included.
//   * GPI reads gp_out[31] ? {1'b0, gp_in[30:0] | gp_in_lw[30:0]} : core_magic, as the Cyclone V atom is wired in
//     sys_top.v.  gp_in (clk_sys registers, plus asynchronous status bits: clk50's keys, SW[3], the raw HDMI
//     interrupt) crosses as one held-data snapshot relaunched whenever the last one has landed: a GPI read shows
//     gp_in as it stood at one clk_sys edge, so a sample whose ack bit shows a transition carries the reply word of
//     that transition, never a torn one; each asynchronous bit is an independent level, sampled as on the DE10.  gp_in_lw carries the bits that are
//     clk registers already (the firewall's present and idle_w, the host enable); its other bits must be 0, as must
//     gp_in's at those positions.  A sample is at most one handshake round trip old.
//   * rst (clk, synchronous; the top's ninit_done | h2f_reset, so it comes again at every warm reboot, RELEASE
//     cleared with the rest) resets every state register to its initial value, which is idle: with the bus idle,
//     no output moves whatever order the registers wake in.  The queue then holds the word 0 twice (level reads 2
//     until clk_sys first runs): a handshake cell whose clk_sys half woke inconsistent may lose the first launch,
//     never the second, so gp_out_sys reaches 0 from any power-up state.  Nothing is launched while rst is high
//     and lw_xfer has no reset, so after an rst clk_sys sees at most the one word already in flight, then 0.  No
//     register is on clk_sys: rst_sys is accepted for the top's uniformity and unused.  The queue's storage is an
//     MLAB with one write port and no reset, written by stores alone: the zeros a reset queues are a count (zn) of
//     the head words that read 0, and any other word is read only where level says it was stored.  It is configured
//     to 0, so that zn and rp may wake in any order.  No constant here depends on the frequency of either clock.
//  Every crossing is an lw_cdc.sv cell.  ddr_idle and ddr_run are clk levels (the top crosses them to the DDR
//  master's clock).
//============================================================================

module lw_gp #(
	parameter [31:0] CAPS     = 32'd1 << `DE25_CAP_PAIR,
	parameter        DEPTH    = `DE25_GPO_DEPTH,      // 2, 4, 8 or 16: PAIR_STAT's level is five bits
	parameter        MIN_HOLD = `DE25_GPO_MIN_HOLD    // clk_sys cycles, 1 to 3 (the handshake holds three)
)
(
	input wire         clk,          // the bridge clock
	input wire         rst,          // synchronous to clk
	input wire         lw_hrst,      // the HPS reset as a clk level (the firewall's)

	// the register bus (hps_lw_bridge_a5), and the window behind it
	input wire  [20:0] lw_raddr,
	output wire [31:0] bus_rdata,    // to the firewall's lw_rdata
	input wire  [31:0] win_rdata,    // the window's word for lw_raddr (lw_sys_window), stage 2
	input wire  [20:0] lw_waddr,
	input wire         lw_write,
	input wire         lw_wburst,
	input wire  [31:0] lw_wdata,
	input wire   [3:0] lw_be,
	output wire        win_write,    // lw_write for the window: outside the page, released
	output wire        win_wburst,   // lw_wburst for the window, likewise

	// the two-stage release
	input wire         released,     // clk: the stage-2 gate enable as it stands
	output wire        fabric_release, // clk: FABRIC_CTRL.RELEASE

	output wire [31:0] gp_out,       // clk: GPO as last stored
	input wire         clk_sys,
	input wire         rst_sys,      // synchronous to clk_sys; unused (no register is on clk_sys)
	output wire [31:0] gp_out_sys,   // clk_sys: GPO as presented to the core
	input wire  [31:0] gp_in,        // clk_sys registers: the word sys_top composes, without the clk bits
	input wire  [31:0] gp_in_lw,     // clk registers: the GPI bits that are already on clk
	input wire  [31:0] core_magic,   // {24'h5CA623, core_type}, a constant

	output wire        ddr_run,      // clk: DDR_CTRL.RUN
	input wire         ddr_idle,     // clk: the DDR master holds no transaction
	input wire  [31:0] ddr_stat,     // clk: DDR_STAT's word (the top crosses it from the DDR clock; 0 at idle)
	input wire   [1:0] cram,         // clk: SHELL_STAT's {CRAM_FAIL, CRAM_READY}; 0 without the fabric-side memory
	input wire  [31:0] cram_stat,    // clk: CRAM_STAT's word (the top's)
	output wire        cram_clr,     // clk: a store of 1 to CRAM_STAT bit 0
	input wire   [1:0] save_stat,    // clk: SAVE_STAT's {KNOWN, CHANGED}
	output wire        save_clr      // clk: a store of 1 to SAVE_STAT bit 0
);

`ifndef MISTER_LW
de25_needs_MISTER_LW guard();
`endif

localparam integer PW = $clog2(DEPTH);
localparam integer DEPTH_I = DEPTH;
localparam [PW:0]   TWO     = 2;
localparam [PW+1:0] DEPTH_L = DEPTH_I[PW+1:0];
localparam integer  RUN_B   = 28;                 // GPO's mailbox RUN bit (sys/hps_ocram_master.sv)

generate
	if (DEPTH != (1 << PW) || DEPTH < 2 || DEPTH > 16 || MIN_HOLD < 1 || MIN_HOLD > 3) begin : gen_guard
		lw_gp_unservable_queue guard_q();
	end
endgenerate

////////////////////////////////// decode ////////////////////////////////

wire        rsel     = (lw_raddr[20:12] == `DE25_SHELL_PAGE);
wire        wfull    = lw_write && (lw_waddr[20:12] == `DE25_SHELL_PAGE) && (lw_be == 4'hF);
wire [11:0] wo       = {lw_waddr[11:2], 2'b00};
wire        st_gpo   = wfull && wo == `DE25_SH_GPO && !lw_hrst;
wire        st_pstat = wfull && wo == `DE25_SH_PAIR_STAT;
wire        st_ddr   = wfull && wo == `DE25_SH_DDR_CTRL;
wire        st_fab   = wfull && wo == `DE25_SH_FABRIC_CTRL;
assign      cram_clr = wfull && wo == `DE25_SH_CRAM_STAT && lw_wdata[`DE25_CS_NOT_READY];
assign      save_clr = wfull && wo == `DE25_SH_SAVE_STAT && lw_wdata[`DE25_SV_CHANGED];
wire        wsel     = (lw_waddr[20:12] == `DE25_SHELL_PAGE);

/////////////////////////////// GPO queue ////////////////////////////////

reg  [31:0] gpo_q  = 32'd0;
(* ramstyle = "MLAB, no_rw_check" *)
reg  [31:0] mem [0:DEPTH-1];                 // one write port, no reset
reg  [PW:0] wp     = TWO;                    // the reset queue holds two words, 0
reg  [PW:0] rp     = {(PW+1){1'b0}};
reg   [1:0] zn     = 2'd2;                   // the first zn words of the queue are 0, whatever mem holds there
reg         hrst_q = 1'b1;
reg         ovf_q  = 1'b0;
reg  [15:0] ovf_n  = 16'd0;
reg         run_q  = 1'b0;
reg         rel_q  = 1'b0;
reg  [31:0] ticks  = 32'd0;

// configuration's zeros: a zn that wakes before rp, or after it, still finds a 0 at the head
integer mi;
initial for (mi = 0; mi < DEPTH; mi = mi + 1) mem[mi] = 32'd0;

wire         busy;
wire  [PW:0] cnt   = wp - rp;
wire [PW+1:0] level = {1'b0, cnt} + {{(PW+1){1'b0}}, busy};
wire         full  = level >= DEPTH_L;
wire         go    = (cnt != 0) && !busy && !rst;
wire  [PW:0] rp_n  = go ? rp + 1'd1 : rp;
wire         hrst_rise = lw_hrst && !hrst_q;
wire  [31:0] head  = (zn != 2'd0) ? 32'd0 : mem[rp[PW-1:0]];

/* verilator lint_off PINCONNECTEMPTY */
lw_xfer #(.W(32)) gpo_x
(
	.s_clk(clk), .s_go(go), .s_d(head), .s_busy(busy),
	.d_clk(clk_sys), .d_q(gp_out_sys), .d_v()
);
/* verilator lint_on PINCONNECTEMPTY */

always @(posedge clk) if (st_gpo && !full) mem[wp[PW-1:0]] <= lw_wdata;

always @(posedge clk) begin
	hrst_q <= rst || lw_hrst;
	if (rst) begin
		gpo_q  <= 32'd0;
		zn     <= 2'd2;
		wp     <= TWO;
		rp     <= {(PW+1){1'b0}};
		ovf_q  <= 1'b0;
		ovf_n  <= 16'd0;
		run_q  <= 1'b0;
		rel_q  <= 1'b0;
		ticks  <= 32'd0;
	end
	else begin
		ticks <= ticks + 32'd1;
		if (st_fab && lw_wdata[`DE25_FC_RELEASE]) rel_q <= 1'b1;

		if (go) rp <= rp_n;
		if (go && zn != 2'd0) zn <= zn - 2'd1;
		if (hrst_rise) begin
			gpo_q              <= 32'd0;
			zn                 <= 2'd1;
			wp                 <= rp_n + 1'd1;
		end
		else if (st_gpo) begin
			if (full) begin
				ovf_q <= 1'b1;
				if (ovf_n != 16'hFFFF) ovf_n <= ovf_n + 16'd1;
				// bit 31 stays: the view must not change under a word clk_sys never gets
				if (!lw_wdata[RUN_B]) gpo_q[RUN_B] <= 1'b0;
			end
			else begin
				gpo_q <= lw_wdata;
				wp    <= wp + 1'd1;
			end
		end
		if (st_pstat && lw_wdata[`DE25_PS_OVF]) ovf_q <= 1'b0;       // st_gpo's overflow is another address

		if (lw_hrst) run_q <= 1'b0;
		else if (st_ddr) run_q <= lw_wdata[`DE25_DDR_RUN];
	end
end

assign gp_out     = gpo_q;
assign ddr_run    = run_q;
assign fabric_release = rel_q;
assign win_write  = lw_write && !wsel && released;
assign win_wburst = lw_wburst && !wsel && released;


/////////////////////////////////// GPI //////////////////////////////////

wire [31:0] gpi_x;

/* verilator lint_off PINCONNECTEMPTY */
lw_xfer #(.W(32)) gpi_c
(
	.s_clk(clk_sys), .s_go(1'b1), .s_d(gp_in), .s_busy(),
	.d_clk(clk), .d_q(gpi_x), .d_v()
);
/* verilator lint_on PINCONNECTEMPTY */

wire  [7:0] lvl8   = {{(6-PW){1'b0}}, level};
wire  [4:0] level5 = lvl8[4:0];
wire [31:0] gpi = gpo_q[31] ? {1'b0, gpi_x[30:0] | gp_in_lw[30:0]} : core_magic;

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, gp_in_lw[31], lw_raddr[1:0], lw_waddr[1:0], lvl8[7:5], rst_sys};   // bit 31 forced; words only
/* verilator lint_on UNUSEDSIGNAL */

////////////////////////////////// read //////////////////////////////////



reg [31:0] word;
always @(*) begin
	case ({lw_raddr[11:2], 2'b00})
		`DE25_SH_MAGIC:       word = `DE25_SHELL_MAGIC;
		`DE25_SH_GEN:         word = {`DE25_LW_MAP_GENERATION, `DE25_SHELL_VERSION};
		`DE25_SH_CAPS:        word = CAPS;
		`DE25_SH_STAT:        word = {27'd0, cram, released, ddr_idle, 1'b0};
		`DE25_SH_DDR_CTRL:    word = {31'd0, run_q};
		`DE25_SH_FABRIC_CTRL: word = {31'd0, rel_q};
		`DE25_SH_TICKS:       word = ticks;
		`DE25_SH_DDR_STAT:    word = ddr_stat;
		`DE25_SH_CRAM_STAT:   word = cram_stat;
		`DE25_SH_SAVE_STAT:   word = {30'd0, save_stat};
		`DE25_SH_GPO:         word = gpo_q;
		`DE25_SH_GPI:         word = gpi;
		`DE25_SH_PAIR_STATUS: word = {30'd0, ~gpi_x[31], gpi_x[17]};
		`DE25_SH_PAIR_STAT:   word = {ovf_n, 3'd0, level5, 7'd0, ovf_q};
		`DE25_SH_PAIR_MAGIC:  word = core_magic;
		default:              word = 32'd0;
	endcase
end

assign bus_rdata = rsel ? word : released ? win_rdata : `DE25_LW_DEFAULT;

endmodule

`default_nettype wire
