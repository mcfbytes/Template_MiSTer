// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_hdmi_out.sv -- part of the DE25-Nano framework (sys/de25)
//
//  The ADV7513 initialiser is adapted from the Buildroot tree's fpga/de25-base/rtl/de25_adv7513_init.v
//  (GPL-3.0-or-later): the same table walk and I2C bit engine, a synchronous reset, and the table extended
//  with Main_MiSTer's I2S audio registers (video.cpp hdmi_config_audio, GPL-3.0).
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

// CONTRACT. The HDMI transmitter on the DE25-Nano (DESIGN.md 2.6): its I2C is on fabric pins, so the fabric
// programs it from a fixed table: 24-bit RGB 4:4:4 in with separate syncs, HDMI mode, I2S audio 16-bit 48 kHz (N 6144;
// CTS measured by the chip, 0x0A bit 7 = 0). Nothing else writes the chip (no host I2C on this board).
// The same bus carries the board's fan controller, a TI AMC6821 at 0x2E (0x5C write; DE25-Nano user manual rev B,
// Table 3-7), which nothing else configures either: from power-on it runs one fixed duty with no temperature loop.
// The first walk after rst ends with N_FAN writes to it that start its stand-alone auto temperature-fan mode (the
// curve lives in the chip and survives every later core load; only a power cycle clears it), CONF1 last.
// - The video is registered twice on pclk, as sys_top.v's HDMI output; the second stage is the I/O cell's register
//   (FAST_OUTPUT_REGISTER in the pin script). HDMI_TX_CLK is pclk_tx, pll_pix's second output: pclk delayed by
//   de25/ip/make-ip.sh's PIX_TX_PS (later than the inverted pixel clock Buildroot's base image forwards, so its edge
//   sits near the middle of the bus's window at the pins), from the PLL and not a LUT inversion.
// - A WALK writes the whole table, entry by entry, each as START 0x72 reg value STOP; the first walk after rst then
//   writes the fan entries, each as START 0x5C reg value STOP, and later walks do not. The first walk starts WAIT_CY clk
//   cycles (200 ms at 50 MHz by default) after rst, so the chip has left power-on. Register 0xBA (the input clock
//   delay, table entry 38) takes the walk's BA value: lw_ba as last delivered when the walk starts, 0x60 (the table's)
//   from reset. With no store to lw_ba or lw_rewalk and no INT, the bus carries exactly the table, once, then reads.
// - Later walks, one at a time, never interrupting one in progress: (1) a host request (lw_rewalk); requests that
//   arrive before a walk starts merge into it, and one that arrives during a walk runs after that walk's readback;
//   (2) HDMI_TX_INT (int_n) low for DEB_CY consecutive clk cycles (10 ms) once HOLD_CY (1 s) has passed since the
//   last walk ended: the chip holds INT low until its interrupt bits are cleared, which the table's 0x96 = 0xFF does,
//   so one plug event costs one walk, and an INT held low costs at most one walk per HOLD_CY; none while lw_no_int.
// - A READBACK reads 0x42, 0x3E and 0x9E, each as START 0x72 reg Sr 0x73 data NACK STOP, after every walk and every
//   RD_CY clk cycles (1 s) when nothing else is due, unless lw_no_poll; a NACK ends it with a STOP. No step waits on
//   the bus (no clock stretching, no arbitration): every walk and readback ends in a bounded number of cycles, whatever
//   the pins do.
// - lw_no_int and lw_no_poll (scan-out word 8 bits 17 and 18) are read only when no transfer is running, to choose the
//   next one: a change during a walk or readback lets it complete, bit for bit. Clearing lw_no_poll after RD_CY has
//   passed starts a readback at the next idle cycle. A state outside the encoding returns to idle, the bus released.
// - init_done / init_nack: clk levels (STATUS bits 7 and 8 of the scan-out block): done while the last walk is
//   complete and none is running; nack, a walk byte was NACKed since rst (sticky to rst). A fan entry's NACK sets
//   fan_nack instead (STATUS bit 9, sticky to rst) and neither of these nor HDMI_ST's WALK NACK: no fan chip is no
//   HDMI fault.
// - lw_clk side (the scan-out block's clock): lw_ba, lw_no_int, lw_no_poll and a request count (one per lw_rewalk) cross
//   to clk in one continuous lw_xfer; the status crosses back in another, and lw_stat is scan-out word 10:
//   7:0 0x42, 15:8 0x3E, 23:16 0x9E (the last readback's bytes), 24 VALID (the last readback after the last walk
//   started was ACKed throughout), 25 READ NACK (the last readback was NACKed), 26 WALK NACK (the last walk had a NACK),
//   27 BUSY (a walk or readback is running or due, or a request has not reached clk yet: from the cycle after the
//   store), 31:28 WALKS (walks completed, modulo 16). Until the first status word after lw_rst it reads BUSY alone.
// - Crossings: the two lw_xfer cells and one lw_sync for the INT and SDA pins, all from sys/lw_cdc.sv.
// - rst (clk), prst (pclk) and lw_rst (lw_clk): synchronous, each its domain's (de25_rst_sync cells in sys_top_de25);
//   each register's declaration initialiser is its reset value.

module de25_hdmi_out #(
	parameter CLK_HZ  = 50_000_000,
	parameter I2C_HZ  = 100_000,
	parameter WAIT_CY = CLK_HZ / 5,
	parameter DEB_CY  = CLK_HZ / 100,   // INT low this long is an event (>= 1)
	parameter HOLD_CY = CLK_HZ,         // no INT walk sooner than this after a walk ends
	parameter RD_CY   = CLK_HZ          // the readback's period while nothing else is due
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        pclk,
	input  wire        pclk_tx,      // pclk delayed by PIX_TX_PS: forwarded to HDMI_TX_CLK
	input  wire        prst,

	input  wire [23:0] d,
	input  wire        hs,
	input  wire        vs,
	input  wire        de,

	output wire        HDMI_TX_CLK,
	output reg  [23:0] HDMI_TX_D  = 24'd0,
	output reg         HDMI_TX_DE = 1'b0,
	output reg         HDMI_TX_HS = 1'b0,
	output reg         HDMI_TX_VS = 1'b0,
	inout  wire        HDMI_I2C_SCL,
	inout  wire        HDMI_I2C_SDA,

	input  wire        int_n,        // HDMI_TX_INT: low = an interrupt (asynchronous)

	output reg         init_done = 1'b0,
	output reg         init_nack = 1'b0,
	output reg         fan_nack  = 1'b0,    // a fan controller write was NACKed since rst

	input  wire        lw_clk,
	input  wire        lw_rst,
	input  wire  [7:0] lw_ba,        // scan-out word 8 bits 7:0 (lw_clk)
	input  wire        lw_rewalk,    // one lw_clk cycle per request
	input  wire        lw_no_int,    // scan-out word 8 bit 17: HDMI_TX_INT starts no walk
	input  wire        lw_no_poll,   // scan-out word 8 bit 18: a readback only after a walk
	output wire [31:0] lw_stat       // scan-out word 10 (lw_clk)
`ifdef MISTER_DE25_I2C_PROBE
	// de25_i2c_probe's turn on the bus: granted only idle with nothing due; its pulls count only while granted
	,
	input  wire        ext_req,      // asynchronous
	output wire        ext_gnt,
	input  wire        ext_scl_oe,
	input  wire        ext_sda_oe
`endif
);

/////////////////////////////// the pixel output ///////////////////////////////

reg [23:0] d1 = 24'd0;
reg        hs1 = 1'b0, vs1 = 1'b0, de1 = 1'b0;
always @(posedge pclk) begin
	if (prst) begin
		{d1, hs1, vs1, de1} <= 0;
		{HDMI_TX_D, HDMI_TX_HS, HDMI_TX_VS, HDMI_TX_DE} <= 0;
	end
	else begin
		{d1, hs1, vs1, de1} <= {d, hs, vs, de};
		{HDMI_TX_D, HDMI_TX_HS, HDMI_TX_VS, HDMI_TX_DE} <= {d1, hs1, vs1, de1};
	end
end
assign HDMI_TX_CLK = pclk_tx;

/////////////////////////////// the ADV7513 table ///////////////////////////////

localparam QDIV = CLK_HZ / (I2C_HZ * 4);
// DEB_CY 0 would read INT as low with the pin high: refused at elaboration
if (DEB_CY < 1) begin : deb_cy_below_1
	de25_hdmi_out_DEB_CY_must_be_at_least_1 refused();
end
localparam N_HDMI = 54;
localparam N_FAN  = 10;
localparam N      = N_HDMI + N_FAN;

function automatic [15:0] entry(input [6:0] i);
	case (i)
		// Buildroot's de25_adv7513_init.v (after Main_MiSTer's hdmi_config_init): 1080p RGB 4:4:4 in, HDMI out
		0: entry = 16'h98_03;  1: entry = 16'hD6_C0;  2: entry = 16'h41_10;  3: entry = 16'h9A_70;
		4: entry = 16'h9C_30;  5: entry = 16'h9D_61;  6: entry = 16'hA2_A4;  7: entry = 16'hA3_A4;
		8: entry = 16'hE0_D0;  9: entry = 16'h15_20; 10: entry = 16'h16_38; 11: entry = 16'h17_02;
		12: entry = 16'h3B_80; 13: entry = 16'h3C_00; 14: entry = 16'h48_08; 15: entry = 16'h49_A8;
		16: entry = 16'h40_00; 17: entry = 16'h4A_80; 18: entry = 16'h4C_00; 19: entry = 16'h55_10;
		20: entry = 16'h56_08; 21: entry = 16'h57_08; 22: entry = 16'h59_00; 23: entry = 16'h73_01;
		24: entry = 16'h96_FF; 25: entry = 16'h99_02; 26: entry = 16'h9B_18; 27: entry = 16'h9F_00;
		28: entry = 16'hA1_00; 29: entry = 16'hA4_08; 30: entry = 16'hA5_04; 31: entry = 16'hA6_00;
		32: entry = 16'hA7_00; 33: entry = 16'hA8_00; 34: entry = 16'hA9_00; 35: entry = 16'hAA_00;
		36: entry = 16'hAB_40; 37: entry = 16'hB9_00; 38: entry = 16'hBA_60; 39: entry = 16'hBB_00;
		40: entry = 16'hDE_9C; 41: entry = 16'hE4_60;
		// Main_MiSTer's hdmi_config_audio: I2S, standard format, 16-bit words, 48 kHz, N 6144, automatic CTS
		42: entry = 16'h0A_00; 43: entry = 16'h0B_0E; 44: entry = 16'h0C_04; 45: entry = 16'h0D_10;
		46: entry = 16'h14_02; 47: entry = 16'h01_00; 48: entry = 16'h02_18; 49: entry = 16'h03_00;
		50: entry = 16'h07_01; 51: entry = 16'h08_22; 52: entry = 16'h09_0A;
		// HDMI mode, unencrypted: the last write, as both sources end
		53: entry = 16'hAF_06;
		// the AMC6821 (TI SBAS386C): its auto temperature-fan mode, CONF1 last. Starting values, to tune on the board;
		// raw remote = FPGA die + about 21 C (Terasic's board-information demo).
		54: entry = 16'h04_88;   // CONF4: MODE = 1 (required)
		55: entry = 16'h01_3F;   // CONF2: PWM and TACH on, TACH-MODE 1 (4-wire fan), interrupt enables as at power-on
		56: entry = 16'h20_3D;   // FAN-CHAR: 40 kHz PWM, 2 s spin-up (Terasic's value)
		57: entry = 16'h1C_00;   // PSV-Temp 0 C: the fan never stops
		58: entry = 16'h21_4D;   // DCY-LOW-TEMP: 30% at or below the low temperatures
		59: entry = 16'h25_8A;   // remote loop: from 68 C raw (~47 C die), 3.14 %/C, so 100% at ~90 C raw
		60: entry = 16'h24_53;   // local loop: from 40 C board, 1.57 %/C
		61: entry = 16'h23_D2;   // DCY-RAMP: ramp on, 4/256 per step, one step a second
		62: entry = 16'h1A_64;   // remote THERM limit 100 C raw: full speed above it (CONF3 THERM-FAN-EN, 1 at power-on)
		63: entry = 16'h00_79;   // CONF1: the faster of both loops, FAN-FAULT on, PWMINV 1 (Terasic's), START
		default: entry = 16'h00_00;
	endcase
endfunction

localparam [2:0] S_WAIT = 0, S_START = 1, S_BIT = 2, S_STOP = 3, S_GAP = 4, S_IDLE = 5, S_RSTART = 6;
reg  [2:0] st      = S_WAIT;
reg [31:0] cnt     = 32'd0;
reg  [1:0] q       = 2'd0;
reg  [6:0] idx     = 7'd0;
reg        fan_due = 1'b1;       // the next walk writes the fan entries: the first after rst
reg  [1:0] byte_n  = 2'd0;
reg  [3:0] bit_n   = 4'd0;
reg        scl_oe  = 1'b0, sda_oe = 1'b0;
reg        job_rd  = 1'b0;       // the transaction in progress is the readback's
reg  [1:0] rd_i    = 2'd0;       // the readback's register: 0x42, 0x3E, 0x9E
reg  [7:0] rd_sh   = 8'd0;
reg        rd_nk   = 1'b0;       // this readback saw a NACK
reg  [7:0] r42     = 8'd0, r3e = 8'd0, r9e = 8'd0;
reg        rd_valid = 1'b0, rd_nack = 1'b0, walk_nack = 1'b0, rd_due = 1'b0;
reg  [3:0] walks   = 4'd0;
reg  [7:0] ba_nx   = 8'h60;      // the BA value last delivered from lw_clk
reg  [7:0] ba_w    = 8'h60;      // the running walk's
reg  [3:0] rq_done = 4'd0;       // the request count last delivered
reg        rw_pend = 1'b0;       // a host walk is due
reg        no_int  = 1'b0;       // lw_no_int and lw_no_poll as last delivered
reg        no_poll = 1'b0;
reg [31:0] int_cnt = 32'd0;      // clk cycles INT has been low, saturating at DEB_CY
reg [31:0] hold_cnt = 32'd0;     // clk cycles until an INT walk may start
reg [31:0] rd_tmr  = 32'd0;      // clk cycles until the periodic readback

wire        int_s, sda_s;
lw_sync #(.W(2), .INIT(1'b1)) pin_sync(.clk(clk), .d({int_n, HDMI_I2C_SDA}), .q({int_s, sda_s}));

// the host's side: lw_ba and the request count, sent to clk continuously
reg  [3:0] rq_n = 4'd0;
always @(posedge lw_clk) begin
	if (lw_rst) rq_n <= 4'd0;
	else if (lw_rewalk) rq_n <= rq_n + 4'd1;
end
wire [13:0] ctl_q;
wire        ctl_v;
lw_xfer #(.W(14)) x_ctl(.s_clk(lw_clk), .s_go(1'b1), .s_d({lw_no_poll, lw_no_int, rq_n, lw_ba}), .s_busy(), .d_clk(clk),
                        .d_q(ctl_q), .d_v(ctl_v));
wire  [7:0] ba_now = ctl_v ? ctl_q[7:0] : ba_nx;   // a walk starting now takes a word delivered now

wire [15:0] et  = entry(idx);
wire        fan = !job_rd && idx >= N_HDMI;   // the byte being sent is a fan controller write's
wire [15:0] e   = (!fan && et[15:8] == 8'hBA) ? {8'hBA, ba_w} : et;
wire  [7:0] rrg = (rd_i == 2'd0) ? 8'h42 : (rd_i == 2'd1) ? 8'h3E : 8'h9E;
wire        rdb = job_rd && byte_n == 2'd3;   // the byte the chip sends
wire  [7:0] cur = byte_n == 2'd0 ? (fan ? 8'h5C : 8'h72) : byte_n == 2'd1 ? (job_rd ? rrg : e[15:8]) :
                  byte_n == 2'd2 ? (job_rd ? 8'h73 : e[7:0]) : 8'hFF;
`ifdef MISTER_DE25_I2C_PROBE
wire        ext_req_s;
lw_sync #(.W(1)) ext_sync(.clk(clk), .d(ext_req), .q(ext_req_s));
(* preserve *) reg gnt_lwx = 1'b0;
assign ext_gnt = gnt_lwx;
`endif
wire        int_lo = int_cnt == DEB_CY;
wire        int_go = int_lo && hold_cnt == 0 && !no_int;   // an INT walk is due

always @(posedge clk) begin
	if (rst) begin
		st <= S_WAIT; cnt <= 0; q <= 0; idx <= 0; byte_n <= 0; bit_n <= 0;
		scl_oe <= 0; sda_oe <= 0; init_done <= 0; init_nack <= 0; fan_nack <= 0; fan_due <= 1;
		job_rd <= 0; rd_i <= 0; rd_sh <= 0; rd_nk <= 0; r42 <= 0; r3e <= 0; r9e <= 0;
		rd_valid <= 0; rd_nack <= 0; walk_nack <= 0; rd_due <= 0; walks <= 0;
		ba_nx <= 8'h60; ba_w <= 8'h60; rq_done <= 0; rw_pend <= 0; int_cnt <= 0; hold_cnt <= 0; rd_tmr <= 0;
		no_int <= 0; no_poll <= 0;
`ifdef MISTER_DE25_I2C_PROBE
		gnt_lwx <= 0;
`endif
	end
	else begin
		if (hold_cnt != 0) hold_cnt <= hold_cnt - 1'd1;
		if (rd_tmr != 0) rd_tmr <= rd_tmr - 1'd1;
		int_cnt <= int_s ? 32'd0 : int_lo ? int_cnt : int_cnt + 1'd1;
		if (ctl_v) begin
			ba_nx <= ctl_q[7:0];
			no_int <= ctl_q[12]; no_poll <= ctl_q[13];
			if (ctl_q[11:8] != rq_done) begin rq_done <= ctl_q[11:8]; rw_pend <= 1; end
		end

		if (st == S_WAIT) begin
			if (cnt == WAIT_CY) begin cnt <= 0; st <= S_START; q <= 0; ba_w <= ba_now; rw_pend <= 0; end
			else cnt <= cnt + 1'd1;
		end
		else if (st == S_IDLE) begin
			cnt <= 0; q <= 0;
`ifdef MISTER_DE25_I2C_PROBE
			if (gnt_lwx || (ext_req_s && !rd_due && !rw_pend && !int_go)) gnt_lwx <= ext_req_s;   // start nothing
			else
`endif
			if (rd_due || (!rw_pend && !int_go && rd_tmr == 0 && !no_poll)) begin   // a readback
				st <= S_START; job_rd <= 1; rd_i <= 0; rd_nk <= 0; rd_due <= 0;
			end
			else if (rw_pend || int_go) begin                                    // a walk
				st <= S_START; job_rd <= 0; idx <= 0; ba_w <= ba_now; rw_pend <= 0;
				init_done <= 0; walk_nack <= 0; rd_valid <= 0;
			end
		end
		else if (cnt != QDIV - 1) cnt <= cnt + 1'd1;
		else begin
			cnt <= 0;
			q <= q + 2'd1;
			case (st)
				S_START: case (q)       // SDA falls while SCL is high
					0: begin scl_oe <= 0; sda_oe <= 0; end
					1: sda_oe <= 1;
					2: scl_oe <= 1;
					3: begin st <= S_BIT; byte_n <= 0; bit_n <= 4'd7; end
				endcase
				S_RSTART: case (q)      // the repeated START: SDA released, SCL released, SDA falls, SCL falls
					0: sda_oe <= 0;
					1: scl_oe <= 0;
					2: sda_oe <= 1;
					3: begin scl_oe <= 1; st <= S_BIT; byte_n <= 2'd2; bit_n <= 4'd7; end
				endcase
				S_BIT: case (q)         // change SDA with SCL low, sample with SCL high
					0: sda_oe <= (bit_n == 4'd8 || rdb) ? 1'b0 : ~cur[bit_n[2:0]];   // a read byte and its NACK: released
					1: scl_oe <= 0;
					2: if (bit_n != 4'd8) begin
						if (rdb) rd_sh <= {rd_sh[6:0], sda_s};
					end
					else if (!rdb && sda_s) begin
						if (job_rd) rd_nk <= 1;
						else if (fan) fan_nack <= 1;
						else begin init_nack <= 1; walk_nack <= 1; end
					end
					3: begin
						scl_oe <= 1;
						if (bit_n == 4'd0) bit_n <= 4'd8;
						else if (bit_n == 4'd8) begin
							if (job_rd && rd_nk) st <= S_STOP;                       // a NACK ends the readback
							else if (job_rd && byte_n == 2'd1) st <= S_RSTART;
							else if (byte_n == (job_rd ? 2'd3 : 2'd2)) begin
								st <= S_STOP;
								if (rdb) case (rd_i)
									2'd0: r42 <= rd_sh;
									2'd1: r3e <= rd_sh;
									default: r9e <= rd_sh;
								endcase
							end
							else begin byte_n <= byte_n + 2'd1; bit_n <= 4'd7; end
						end
						else bit_n <= bit_n - 4'd1;
					end
				endcase
				S_STOP: case (q)        // SDA rises while SCL is high
					0: sda_oe <= 1;
					1: scl_oe <= 0;
					2: sda_oe <= 0;
					3: st <= S_GAP;
				endcase
				S_GAP: if (q == 2'd3) begin
					if (!job_rd) begin
						if (idx == N - 1 || (idx == N_HDMI - 1 && !fan_due)) begin
							st <= S_IDLE; init_done <= 1; walks <= walks + 4'd1; rd_due <= 1; hold_cnt <= HOLD_CY;
							fan_due <= 0;
						end
						else begin idx <= idx + 7'd1; st <= S_START; end
					end
					else if (rd_nk || rd_i == 2'd2) begin
						st <= S_IDLE; rd_valid <= ~rd_nk; rd_nack <= rd_nk; rd_tmr <= RD_CY;
					end
					else begin rd_i <= rd_i + 2'd1; st <= S_START; end
				end
				default: begin st <= S_IDLE; scl_oe <= 0; sda_oe <= 0; end   // outside the encoding: back to idle
			endcase
		end
	end
end

// the status, sent to lw_clk continuously
wire        busy = st != S_IDLE || rw_pend || rd_due;
wire [35:0] st_q;
wire        st_v;
lw_xfer #(.W(36)) x_st(.s_clk(clk), .s_go(1'b1),
                       .s_d({rq_done, walks, busy, walk_nack, rd_nack, rd_valid, r9e, r3e, r42}), .s_busy(),
                       .d_clk(lw_clk), .d_q(st_q), .d_v(st_v));
reg st_ok = 1'b0;   // a status word has arrived since lw_rst
always @(posedge lw_clk) begin
	if (lw_rst) st_ok <= 0;
	else if (st_v) st_ok <= 1;
end
wire lw_busy = !st_ok || st_q[27] || st_q[35:32] != rq_n || lw_rewalk;
assign lw_stat = st_ok ? {st_q[31:28], lw_busy, st_q[26:0]} : {4'd0, 1'b1, 27'd0};

`ifdef MISTER_DE25_I2C_PROBE
assign HDMI_I2C_SCL = (scl_oe | (ext_scl_oe & gnt_lwx)) ? 1'b0 : 1'bz;
assign HDMI_I2C_SDA = (sda_oe | (ext_sda_oe & gnt_lwx)) ? 1'b0 : 1'bz;
`else
assign HDMI_I2C_SCL = scl_oe ? 1'b0 : 1'bz;
assign HDMI_I2C_SDA = sda_oe ? 1'b0 : 1'bz;
`endif

endmodule

`default_nettype wire
