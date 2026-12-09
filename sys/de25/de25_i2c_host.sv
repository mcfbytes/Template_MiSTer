// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_i2c_host.sv -- a host-driven I2C master on CAM_I2C, writes whitelisted (probe/i2c/README.md, v2)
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

// Built only with MISTER_DE25_I2C_HOST. Open drain only; a data byte goes out only inside de25_i2c_guard's
// whitelist, after the UNLOCK key (cleared by every transaction), the identity latch, and no violation since reset.
module de25_i2c_host #(
	parameter integer    CLK_HZ  = 50_000_000,
	parameter integer    N       = 1,                                 // the whitelist (de25_i2c_guard)
	parameter [N*24-1:0] WL      = {1'b0, 7'h6A, 8'h09, 8'h0C},
	parameter integer    MAXN    = 1,                                 // data bytes per write transaction
	parameter integer    STR_CY  = CLK_HZ / 100,                      // a clock stretched longer aborts
	parameter integer    IDLE_CY = CLK_HZ / 10000,                    // both lines high this long before a START
	parameter integer    ID_CY   = CLK_HZ / 100,                      // the identity reads start this long after rst
	parameter [6:0]      ID_SL   = 7'h6A,                             // the identity latch (docs/DE25-SI5332.md 7.1):
	parameter [55:0]     ID_RG   = 56'h07_21_12_11_10_0F_0E,          // registers, the first at the right
	parameter [55:0]     ID_VAL  = 56'h02_6A_01_66_38_01_21           // and the values they must read
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire        scl_pin,          // asynchronous
	input  wire        sda_pin,
	output reg         scl_oe = 1'b0,    // 1 pulls the line low; nothing here drives a line high
	output reg         sda_oe = 1'b0,
	input  wire  [5:0] rword,            // word index in the 256-byte window
	output reg  [31:0] rdata,
	input  wire        wr,
	input  wire  [5:0] wword,
	input  wire [31:0] wdata,
	input  wire  [3:0] be
);

localparam integer QF    = CLK_HZ / (100_000 * 4);   // a quarter bit at 100 kHz
localparam integer QS    = CLK_HZ / (50_000 * 4);    // and at 50 kHz
localparam [31:0]  MAGIC = 32'h49324348;             // "I2CH"
localparam [7:0]   VER   = 8'h02;
localparam [31:0]  KEY   = 32'h53435257;             // "SCRW": arms the next transaction's data writes
localparam [1:0]   C_RD = 0, C_WR = 1, C_PTR = 2, C_REC = 3;

wire scl_s, sda_s;
lw_sync #(.W(2), .INIT(1'b1)) pin_sync(.clk(clk), .d({scl_pin, sda_pin}), .q({scl_s, sda_s}));

// the bit engine (v1's, de25_i2c_probe.sv): one operation at a time, each quarter of a bit qd+1 cycles
localparam [2:0] OP_START = 0, OP_RSTART = 1, OP_TX = 2, OP_RX = 3, OP_STOP = 4, OP_CLK9 = 5;
reg        op_busy = 1'b0;
reg  [2:0] op      = 3'd0;
reg  [7:0] op_d    = 8'd0;
reg        op_mack = 1'b0;   // RX: ACK the byte (another follows)
reg        op_ack  = 1'b0;
reg        op_err  = 1'b0;
reg  [3:0] bn      = 4'd0;
reg  [2:0] q       = 3'd0;
reg  [8:0] qd      = 9'd0;
reg  [8:0] qc      = 9'd0;
reg        wscl    = 1'b0;
reg [31:0] stc     = 32'd0;

// the host's registers and the latched command
reg [31:0] cmd     = 32'd0;
reg  [7:0] wbuf [0:15];
reg  [7:0] rbuf [0:15];
reg        armed   = 1'b0;
reg  [6:0] c_sl    = 7'd0;
reg  [7:0] c_rg    = 8'd0;
reg  [4:0] c_n     = 5'd1;
reg  [1:0] c_op    = 2'd0;
reg        c_slow  = 1'b0;
reg  [4:0] k       = 5'd0, nb = 5'd0;
reg        busy = 1'b0, done = 1'b0, ok = 1'b0, ok_p = 1'b0, go_ign = 1'b0;
reg        s_naw = 1'b0, s_nptr = 1'b0, s_ndat = 1'b0, s_nar = 1'b0, s_str = 1'b0, s_mis = 1'b0, s_stuck = 1'b0;
reg        s_wl = 1'b0, s_lock = 1'b0, s_rec = 1'b0;
reg [15:0] n_txn = 16'd0, n_ref = 16'd0, n_dat = 16'd0, n_ptr = 16'd0;
reg        viol = 1'b0, s_id = 1'b0, s_vr = 1'b0;   // viol: a write was refused; writes stay off until reset
reg        id_run = 1'b0, id_done = 1'b0, id_ok = 1'b0;
reg  [2:0] id_i   = 3'd0;
reg  [6:0] id_bad = 7'd0;                            // per identity register: failed or differed
reg [31:0] id_tmr = 32'd0;
wire       id_hit = ok_p && rbuf[0] == ID_VAL[8 * id_i +: 8];

localparam [2:0] T_WAIT = 0, T_CHK = 1, T_IDLE = 2, T_RECOV = 3, T_SEQ = 4, T_END = 5, T_FIX = 6;
reg  [2:0] cs      = T_WAIT;
reg  [3:0] ts      = 4'd0;
reg [31:0] tmr     = 32'd0;
reg        recov = 1'b0, fixed = 1'b0, chk_scl = 1'b0, chk_sda = 1'b0;
integer    i;

// the guard, twice: the whole command when it is taken, and each data byte again just before it goes out
wire g_cmd, g_byte;
de25_i2c_guard #(.N(N), .WL(WL), .MAXN(MAXN)) guard_cmd (.slave(c_sl), .rg(c_rg), .n(c_n), .ok(g_cmd));
de25_i2c_guard #(.N(N), .WL(WL), .MAXN(MAXN)) guard_byte(.slave(c_sl), .rg(c_rg + {3'd0, k}), .n(5'd1), .ok(g_byte));

task go(input [2:0] o, input [7:0] d, input m);
begin
	op <= o; op_d <= d; op_mack <= m; bn <= (o == OP_CLK9) ? 4'd8 : 4'd7; q <= 3'd0; qc <= qd;
	op_busy <= 1'b1; op_err <= 1'b0; op_ack <= 1'b0; wscl <= 1'b0;
end
endtask

task rel_scl;
begin
	scl_oe <= 1'b0; wscl <= 1'b1; stc <= STR_CY;
end
endtask

task finish;   // every transaction, refused or not, ends here and relocks
begin
	busy <= 1'b0; done <= 1'b1; ok <= ok_p; armed <= 1'b0; cs <= T_WAIT;
	if (!id_run) n_txn <= n_txn + 16'd1;
	else begin
		id_run <= 1'b0; id_bad[id_i] <= !id_hit;
		if (id_i == 3'd6) begin id_done <= 1'b1; id_ok <= id_bad == 7'd0 && id_hit; end
		else id_i <= id_i + 3'd1;
	end
end
endtask

task take(input [6:0] sl, input [7:0] rg, input [3:0] n1, input [1:0] o, input slow);   // a transaction starts
begin
	busy <= 1'b1; done <= 1'b0; ok <= 1'b0; ok_p <= 1'b0; go_ign <= 1'b0; nb <= 5'd0; k <= 5'd0;
	s_naw <= 0; s_nptr <= 0; s_ndat <= 0; s_nar <= 0; s_str <= 0; s_mis <= 0; s_stuck <= 0;
	s_wl <= 0; s_lock <= 0; s_rec <= 0; s_id <= 0; s_vr <= 0;
	c_sl <= sl; c_rg <= rg; c_n <= {1'b0, n1} + 5'd1; c_op <= o;
	c_slow <= slow; qd <= slow ? QS[8:0] - 9'd1 : QF[8:0] - 9'd1;
	for (i = 0; i < 16; i = i + 1) rbuf[i] <= 8'd0;
	cs <= T_CHK; ts <= 4'd0;
end
endtask

always @(posedge clk) begin
	if (rst) begin
		op_busy <= 0; op <= 0; op_d <= 0; op_mack <= 0; op_ack <= 0; op_err <= 0; bn <= 0; q <= 0; qd <= 0; qc <= 0;
		wscl <= 0; stc <= 0; scl_oe <= 0; sda_oe <= 0;
		cmd <= 0; armed <= 0; c_sl <= 0; c_rg <= 0; c_n <= 5'd1; c_op <= 0; c_slow <= 0; k <= 0; nb <= 0;
		busy <= 0; done <= 0; ok <= 0; ok_p <= 0; go_ign <= 0;
		s_naw <= 0; s_nptr <= 0; s_ndat <= 0; s_nar <= 0; s_str <= 0; s_mis <= 0; s_stuck <= 0;
		s_wl <= 0; s_lock <= 0; s_rec <= 0; n_txn <= 0; n_ref <= 0; n_dat <= 0; n_ptr <= 0;
		viol <= 0; s_id <= 0; s_vr <= 0; id_run <= 0; id_done <= 0; id_ok <= 0; id_i <= 0; id_bad <= 0; id_tmr <= ID_CY;
		cs <= T_WAIT; ts <= 0; tmr <= 0; recov <= 0; fixed <= 0; chk_scl <= 0; chk_sda <= 0;
		for (i = 0; i < 16; i = i + 1) begin wbuf[i] <= 8'd0; rbuf[i] <= 8'd0; end
	end
	else begin
		// the host's stores: CMD and WDATA by byte, GO, UNLOCK; only CMD is taken while busy (it is latched at GO)
		if (wr && wword == 6'd2)
			for (i = 0; i < 4; i = i + 1) if (be[i]) cmd[8*i +: 8] <= wdata[8*i +: 8];
		if (wr && wword[5:2] == 4'd5 && !busy)
			for (i = 0; i < 4; i = i + 1) if (be[i]) wbuf[{wword[1:0], i[1:0]}] <= wdata[8*i +: 8];
		if (wr && wword == 6'd4 && !busy && be == 4'hF) armed <= wdata == KEY;
		if (wr && wword == 6'd3 && be[0] && wdata[0]) begin
			if (busy || !id_done) go_ign <= 1'b1;   // the identity reads come first
			else take(cmd[6:0], cmd[15:8], cmd[19:16], cmd[25:24], cmd[28]);
		end
		else if (!id_done && !busy) begin   // the identity latch: one-byte reads at 50 kHz, once after reset
			if (id_tmr != 0) id_tmr <= id_tmr - 1'd1;
			else begin id_run <= 1'b1; take(ID_SL, ID_RG[8 * id_i +: 8], 4'd0, C_RD, 1'b1); end
		end

		if (op_busy) begin
			if (wscl) begin
				if (scl_s) begin wscl <= 0; qc <= qd; end
				else if (stc == 0) begin s_str <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; wscl <= 0; end
				else stc <= stc - 1'd1;
			end
			else if (qc != 0) qc <= qc - 1'd1;
			else begin
				qc <= qd;
				q  <= q + 3'd1;
				case (op)
					OP_START: case (q)
						3'd0: begin sda_oe <= 0; rel_scl; end
						3'd1: if (!sda_s || !scl_s) begin s_mis <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; end
						      else sda_oe <= 1'b1;
						3'd2: scl_oe <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_RSTART: case (q)
						3'd0: sda_oe <= 1'b0;
						3'd1: rel_scl;
						3'd2: sda_oe <= 1'b1;
						3'd3: scl_oe <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_TX, OP_RX: case (q)
						3'd0: sda_oe <= bn == 4'd8 ? (op == OP_RX && op_mack) : (op == OP_TX && !op_d[bn[2:0]]);
						3'd1: rel_scl;
						3'd2: if (bn == 4'd8) begin if (op == OP_TX) op_ack <= !sda_s; end
						      else if (op == OP_RX) op_d <= {op_d[6:0], sda_s};
						      else if (op_d[bn[2:0]] && !sda_s) begin
							      s_mis <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; sda_oe <= 1'b0;
						      end
						default: begin
							scl_oe <= 1'b1; q <= 3'd0;
							if (bn == 4'd8) op_busy <= 1'b0;
							else if (bn == 4'd0) bn <= 4'd8;
							else bn <= bn - 4'd1;
						end
					endcase
					OP_STOP: case (q)
						3'd0: sda_oe <= 1'b1;
						3'd1: rel_scl;
						3'd2: sda_oe <= 1'b0;
						3'd7: op_busy <= 1'b0;
						default: ;
					endcase
					default: case (q)   // OP_CLK9: nine clocks with SDA released, ending with SCL low
						3'd0: begin sda_oe <= 1'b0; scl_oe <= 1'b1; end
						3'd1: rel_scl;
						3'd2: ;
						default: begin
							scl_oe <= 1'b1; q <= 3'd1;
							if (bn == 4'd0) op_busy <= 1'b0; else bn <= bn - 4'd1;
						end
					endcase
				endcase
			end
		end
		else if (op_err) begin   // a stretch timeout or a line not where this master left it: abandon, release
			op_err <= 1'b0; scl_oe <= 1'b0; sda_oe <= 1'b0; ok_p <= 1'b0; cs <= T_END; ts <= 4'd0;
		end
		else case (cs)
			T_CHK: begin
				recov <= 1'b0; fixed <= 1'b0; chk_scl <= 1'b0; chk_sda <= 1'b0;
				if (c_op == C_WR && (!g_cmd || !armed || !id_ok || viol)) begin   // refused: nothing reaches the bus
					s_wl <= !g_cmd; s_lock <= !armed; s_id <= !id_ok; s_vr <= viol; viol <= 1'b1;
					n_ref <= n_ref + 16'd1; finish;
				end
				else if (c_op == C_REC) begin recov <= 1'b1; s_rec <= 1'b1; go(OP_CLK9, 8'd0, 1'b0); ts <= 4'd0; cs <= T_RECOV; end
				else begin tmr <= IDLE_CY; cs <= T_IDLE; end
			end
			T_IDLE:
				if (tmr != 0) begin
					tmr <= tmr - 1'd1;
					if (!scl_s) chk_scl <= 1'b1;
					if (!sda_s) chk_sda <= 1'b1;
				end
				else if (chk_scl || (chk_sda && recov)) begin s_stuck <= 1'b1; finish; end
				else if (chk_sda) begin recov <= 1'b1; s_rec <= 1'b1; go(OP_CLK9, 8'd0, 1'b0); ts <= 4'd0; cs <= T_RECOV; end
				else if (c_op == C_REC) begin ok_p <= 1'b1; ts <= 4'd0; cs <= T_END; end
				else begin ts <= 4'd0; cs <= T_SEQ; end
			T_RECOV:
				if (ts == 0) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd1; end
				else begin chk_scl <= 0; chk_sda <= 0; tmr <= IDLE_CY; cs <= T_IDLE; end
			T_SEQ: case (ts)
				4'd0: begin go(OP_START, 8'd0, 1'b0); ts <= 4'd1; end
				4'd1: begin go(OP_TX, {c_sl, 1'b0}, 1'b0); ts <= 4'd2; end
				4'd2: if (!op_ack) begin s_naw <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin go(OP_TX, c_rg, 1'b0); n_ptr <= n_ptr + 16'd1; ts <= 4'd3; end
				4'd3: if (!op_ack) begin s_nptr <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else if (c_op == C_WR) ts <= 4'd4;
				      else if (c_op == C_RD) begin go(OP_RSTART, 8'd0, 1'b0); ts <= 4'd6; end
				      else begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
				4'd4: if (!g_byte || !armed || !id_ok || viol || c_op != C_WR || k >= MAXN) begin s_wl <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin go(OP_TX, wbuf[k[3:0]], 1'b0); n_dat <= n_dat + 16'd1; ts <= 4'd5; end
				4'd5: if (!op_ack) begin s_ndat <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin
					      nb <= k + 5'd1;
					      if (k + 5'd1 == c_n || k + 5'd1 >= MAXN) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
					      else begin k <= k + 5'd1; ts <= 4'd4; end
				      end
				4'd6: begin go(OP_TX, {c_sl, 1'b1}, 1'b0); ts <= 4'd7; end
				4'd7: if (!op_ack) begin s_nar <= 1'b1; go(OP_STOP, 8'd0, 1'b0); ts <= 4'd15; end
				      else begin go(OP_RX, 8'd0, c_n != 5'd1); k <= 5'd0; ts <= 4'd8; end
				4'd8: begin
					rbuf[k[3:0]] <= op_d; nb <= k + 5'd1;
					if (k + 5'd1 == c_n) begin go(OP_STOP, 8'd0, 1'b0); ts <= 4'd14; end
					else begin k <= k + 5'd1; go(OP_RX, 8'd0, k + 5'd2 != c_n); end
				end
				4'd14: begin ok_p <= 1'b1; ts <= 4'd0; cs <= T_END; end
				default: begin ok_p <= 1'b0; ts <= 4'd0; cs <= T_END; end
			endcase
			T_END:   // lines released; one recovery if a slave still holds SDA
				if (ts == 0) begin scl_oe <= 0; sda_oe <= 0; tmr <= {21'd0, qd, 2'd0} + 32'd4; ts <= 4'd1; end
				else if (tmr != 0) tmr <= tmr - 1'd1;
				else if (!fixed && scl_s && !sda_s) begin
					fixed <= 1'b1; s_rec <= 1'b1; ok_p <= 1'b0; go(OP_CLK9, 8'd0, 1'b0); cs <= T_FIX;
				end
				else finish;
			T_FIX: begin go(OP_STOP, 8'd0, 1'b0); cs <= T_END; ts <= 4'd0; end
			default: ;   // T_WAIT
		endcase
	end
end

// the window (probe/i2c/README.md, v2): 0 MAGIC, 1 INFO, 2 CMD, 3 GO, 4 UNLOCK, 5 STATUS, ... 16-19 RDATA, 20-23 WDATA
wire [N*24+95:0] wlp = {96'd0, WL};   // the whitelist's first four ranges, readable at words 12-15
wire [31:0] status = {4'd0, s_vr, s_id, c_op, viol, id_ok, id_done, nb, go_ign, c_slow, armed, s_rec, s_lock, s_wl, s_stuck, s_mis, s_str,
                      s_nar, s_ndat, s_nptr, s_naw, ok, done, busy};
always @(*) begin
	rdata = 32'd0;
	case (rword)
		6'd0:  rdata = MAGIC;
		6'd1:  rdata = {VER, N[7:0], 16'd0};
		6'd2:  rdata = cmd;
		6'd4:  rdata = {31'd0, armed};
		6'd5:  rdata = status;
		6'd6:  rdata = {n_ref, n_txn};
		6'd7:  rdata = {n_ptr, n_dat};
		6'd8:  rdata = CLK_HZ / (4 * QF);
		6'd9:  rdata = CLK_HZ / (4 * QS);
		6'd10: rdata = {13'd0, cs, 4'd0, ts, 4'd0, sda_oe, scl_oe, sda_s, scl_s};
		6'd11: rdata = {id_done, id_ok, id_run, 6'd0, ID_SL, 1'b0, id_bad, 5'd0, id_i};
		6'd16, 6'd17, 6'd18, 6'd19:
		       rdata = {rbuf[{rword[1:0], 2'd3}], rbuf[{rword[1:0], 2'd2}], rbuf[{rword[1:0], 2'd1}], rbuf[{rword[1:0], 2'd0}]};
		6'd20, 6'd21, 6'd22, 6'd23:
		       rdata = {wbuf[{rword[1:0], 2'd3}], wbuf[{rword[1:0], 2'd2}], wbuf[{rword[1:0], 2'd1}], wbuf[{rword[1:0], 2'd0}]};
		default:
			if (rword[5:2] == 4'd3 && {28'd0, rword[1:0]} < N) rdata = {8'd0, wlp[24 * rword[1:0] +: 24]};
	endcase
end

endmodule

`default_nettype wire
