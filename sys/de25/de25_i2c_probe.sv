// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_i2c_probe.sv -- a read-only scan of the DE25-Nano's two fabric I2C buses (probe/i2c/README.md)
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

// Built only with MISTER_DE25_I2C_PROBE. Bus 0 is CAM_I2C, bus 1 HDMI_I2C (taken from de25_hdmi_out by req/gnt).
// Open drain only; the one write is a register pointer to a responder that is not a known device.
module de25_i2c_probe #(
	parameter CLK_HZ   = 50_000_000,
	parameter I2C_HZ   = 50_000,
	parameter START_CY = CLK_HZ / 10,     // first scan this long after rst
	parameter GNT_CY   = CLK_HZ * 5,      // the HDMI walker's grant, at most this long
	parameter STR_CY   = CLK_HZ / 100,    // a clock stretched longer aborts the bus
	parameter IDLE_CY  = CLK_HZ / 1000    // both lines must read high this long before a scan
)
(
	input  wire        clk,
	input  wire        rst,
	input  wire  [1:0] scl_pin,          // {HDMI, CAM}, asynchronous
	input  wire  [1:0] sda_pin,
	output wire  [1:0] scl_oe,           // 1 pulls the line low; nothing here drives a line high
	output wire  [1:0] sda_oe,
	output wire        hdmi_req,
	input  wire        hdmi_gnt,         // de25_hdmi_out's, asynchronous
	input  wire  [5:0] rword,            // word index in the 256-byte window
	output reg  [31:0] rdata,
	input  wire        wr,
	input  wire  [5:0] wword,
	input  wire [31:0] wdata,
	input  wire  [3:0] be
);

localparam integer QDIV  = CLK_HZ / (I2C_HZ * 4);
localparam [31:0]  MAGIC = 32'h49324350;   // "I2CP"
localparam [7:0]   VER   = 8'h01;

// the ADV7513's four maps, the AMC6821 fan controller, and the DDC addresses: never a pointer write
function automatic known(input [6:0] x);
	known = x == 7'h2E || x == 7'h30 || x == 7'h38 || x == 7'h39 || x == 7'h3A || x == 7'h3C || x == 7'h3F ||
	        x == 7'h50;
endfunction
// Si5332 identity and status registers (Skyworks Si5332 Reference Manual rev 0.6, Table 11.1)
function automatic [7:0] reg_at(input [3:0] i);
	case (i)
		4'd0: reg_at = 8'h00;  4'd1: reg_at = 8'h05;  4'd2: reg_at = 8'h06;  4'd3: reg_at = 8'h07;
		4'd4: reg_at = 8'h08;  4'd5: reg_at = 8'h0D;  4'd6: reg_at = 8'h0E;  4'd7: reg_at = 8'h0F;
		4'd8: reg_at = 8'h10;  4'd9: reg_at = 8'h11;  4'd10: reg_at = 8'h12; 4'd11: reg_at = 8'h17;
		4'd12: reg_at = 8'h18; 4'd13: reg_at = 8'h19; 4'd14: reg_at = 8'h21; default: reg_at = 8'h23;
	endcase
endfunction

wire [1:0] scl_v, sda_v;
wire       gnt_s;
lw_sync #(.W(4), .INIT(1'b1)) pin_sync(.clk(clk), .d({scl_pin, sda_pin}), .q({scl_v, sda_v}));
lw_sync #(.W(1)) gnt_sync(.clk(clk), .d(hdmi_gnt), .q(gnt_s));

reg        bus     = 1'b0;
reg        oe_scl  = 1'b0, oe_sda = 1'b0;
(* preserve *) reg req_lwx = 1'b0;
wire       scl_s   = bus ? scl_v[1] : scl_v[0];
wire       sda_s   = bus ? sda_v[1] : sda_v[0];
assign scl_oe   = {bus & oe_scl, ~bus & oe_scl};
assign sda_oe   = {bus & oe_sda, ~bus & oe_sda};
assign hdmi_req = req_lwx;

// the bit engine: one operation at a time, each quarter of a bit QDIV cycles
localparam [2:0] OP_START = 0, OP_RSTART = 1, OP_TX = 2, OP_RX = 3, OP_STOP = 4, OP_CLK9 = 5;
reg        op_busy = 1'b0;
reg  [2:0] op      = 3'd0;
reg  [7:0] op_d    = 8'd0;
reg        op_ack  = 1'b0;
reg        op_err  = 1'b0;
reg  [3:0] bn      = 4'd0;
reg  [2:0] q       = 3'd0;
reg [15:0] qc      = 16'd0;
reg        wscl    = 1'b0;
reg [31:0] stc     = 32'd0;

// the scan
localparam [3:0] C_INIT = 0, C_BEGIN = 1, C_GNT = 2, C_GUARD = 3, C_IDLE = 4, C_RECOV = 5, C_SCAN = 6, C_IDSEL = 7,
                 C_ID = 8, C_END = 9, C_FIX = 10, C_REL = 11, C_WAIT = 12;
reg  [3:0] cs      = C_INIT;
reg  [3:0] ts      = 4'd0;
reg [31:0] tmr     = 32'd0;
reg  [6:0] a       = 7'd0;
reg  [3:0] ri      = 4'd0;
reg  [1:0] idc     = 2'd0;
reg        recov   = 1'b0, fixed = 1'b0;
reg        chk_scl = 1'b0, chk_sda = 1'b0;
reg        done    = 1'b0, no_ptr = 1'b0, rescan = 1'b0;
reg  [7:0] scans   = 8'd0;

reg  [31:0] stat [0:1];
reg [127:0] amap [0:1];
reg  [15:0] slot [0:15];    // {bus, n}: {valid, address, the byte read}
reg  [31:0] hdr  [0:3];     // {bus, device}
reg   [7:0] idd  [0:63];    // {bus, device, register index}
integer     i;

wire [1:0] hx    = {bus, idc[0]};
wire       a_ok  = amap[bus][a] && !known(a);   // the pointer write's guard, checked again before it
wire [7:0] nresp = stat[bus][15:8];

task go(input [2:0] o, input [7:0] d);
begin
	op <= o; op_d <= d; bn <= (o == OP_CLK9) ? 4'd8 : 4'd7; q <= 3'd0; qc <= QDIV - 1;
	op_busy <= 1'b1; op_err <= 1'b0; op_ack <= 1'b0; wscl <= 1'b0;
end
endtask

task rel_scl;
begin
	oe_scl <= 1'b0; wscl <= 1'b1; stc <= STR_CY;
end
endtask

always @(posedge clk) begin
	if (rst) begin
		bus <= 0; oe_scl <= 0; oe_sda <= 0; req_lwx <= 0;
		op_busy <= 0; op <= 0; op_d <= 0; op_ack <= 0; op_err <= 0; bn <= 0; q <= 0; qc <= 0; wscl <= 0; stc <= 0;
		cs <= C_INIT; ts <= 0; tmr <= START_CY; a <= 0; ri <= 0; idc <= 0; recov <= 0; fixed <= 0;
		chk_scl <= 0; chk_sda <= 0; done <= 0; no_ptr <= 0; rescan <= 0; scans <= 0;
		for (i = 0; i < 2; i = i + 1) begin stat[i] <= 32'd0; amap[i] <= 128'd0; end
		for (i = 0; i < 16; i = i + 1) slot[i] <= 16'd0;
		for (i = 0; i < 4; i = i + 1) hdr[i] <= 32'd0;
		for (i = 0; i < 64; i = i + 1) idd[i] <= 8'd0;
	end
	else begin
		if (wr && wword == 6'd2 && be[3] && wdata[31:24] == 8'hA5) begin
			if (be[1]) no_ptr <= wdata[8];
			if (be[0] && wdata[0]) rescan <= 1'b1;
		end

		if (op_busy) begin
			if (wscl) begin
				if (scl_s) begin wscl <= 0; qc <= QDIV - 1; end
				else if (stc == 0) begin stat[bus][5] <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; wscl <= 0; end
				else stc <= stc - 1'd1;
			end
			else if (qc != 0) qc <= qc - 1'd1;
			else begin
				qc <= QDIV - 1;
				q  <= q + 3'd1;
				case (op)
					OP_START: case (q)
						3'd0: begin oe_sda <= 0; rel_scl; end
						3'd1: if (!sda_s || !scl_s) begin stat[bus][6] <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; end
						      else oe_sda <= 1'b1;
						3'd2: oe_scl <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_RSTART: case (q)
						3'd0: oe_sda <= 1'b0;
						3'd1: rel_scl;
						3'd2: oe_sda <= 1'b1;
						3'd3: oe_scl <= 1'b1;
						default: op_busy <= 1'b0;
					endcase
					OP_TX, OP_RX: case (q)
						3'd0: oe_sda <= (op == OP_TX && bn != 4'd8) ? ~op_d[bn[2:0]] : 1'b0;   // RX: released, so NACK
						3'd1: rel_scl;
						3'd2: if (bn == 4'd8) begin if (op == OP_TX) op_ack <= !sda_s; end
						      else if (op == OP_RX) op_d <= {op_d[6:0], sda_s};
						      else if (op_d[bn[2:0]] && !sda_s) begin
							      stat[bus][6] <= 1'b1; op_err <= 1'b1; op_busy <= 1'b0; oe_sda <= 1'b0;
						      end
						default: begin
							oe_scl <= 1'b1; q <= 3'd0;
							if (bn == 4'd8) op_busy <= 1'b0;
							else if (bn == 4'd0) bn <= 4'd8;
							else bn <= bn - 4'd1;
						end
					endcase
					OP_STOP: case (q)
						3'd0: oe_sda <= 1'b1;
						3'd1: rel_scl;
						3'd2: oe_sda <= 1'b0;
						3'd7: op_busy <= 1'b0;
						default: ;
					endcase
					default: case (q)   // OP_CLK9: nine clocks with SDA released, ending with SCL low
						3'd0: begin oe_sda <= 1'b0; oe_scl <= 1'b1; end
						3'd1: rel_scl;
						3'd2: ;
						default: begin
							oe_scl <= 1'b1; q <= 3'd1;
							if (bn == 4'd0) op_busy <= 1'b0; else bn <= bn - 4'd1;
						end
					endcase
				endcase
			end
		end
		else if (op_err) begin   // a stretch timeout or a line not where this master left it: the bus is abandoned
			op_err <= 1'b0; oe_scl <= 1'b0; oe_sda <= 1'b0; stat[bus][1] <= 1'b1; cs <= C_END; ts <= 4'd0;
		end
		else case (cs)
			C_INIT: if (tmr == 0) begin bus <= 0; cs <= C_BEGIN; end else tmr <= tmr - 1'd1;
			C_BEGIN: begin
				stat[bus] <= {bus ? 4'd2 : 4'd1, 28'd0};
				amap[bus] <= 128'd0;
				for (i = 0; i < 8; i = i + 1) slot[{bus, i[2:0]}] <= 16'd0;
				hdr[{bus, 1'b0}] <= 32'd0; hdr[{bus, 1'b1}] <= 32'd0;
				for (i = 0; i < 32; i = i + 1) idd[{bus, i[4:0]}] <= 8'd0;
				idc <= 0; recov <= 0; fixed <= 0; chk_scl <= 0; chk_sda <= 0;
				if (bus) begin req_lwx <= 1'b1; tmr <= GNT_CY; cs <= C_GNT; end
				else begin tmr <= IDLE_CY; cs <= C_IDLE; end
			end
			C_GNT:
				if (gnt_s) begin tmr <= QDIV * 8; cs <= C_GUARD; end
				else if (tmr == 0) begin stat[bus][7] <= 1'b1; stat[bus][1] <= 1'b1; cs <= C_END; ts <= 4'd0; end
				else tmr <= tmr - 1'd1;
			C_GUARD: if (tmr == 0) begin tmr <= IDLE_CY; cs <= C_IDLE; end else tmr <= tmr - 1'd1;
			C_IDLE:
				if (tmr != 0) begin
					tmr <= tmr - 1'd1;
					if (!scl_s) chk_scl <= 1'b1;
					if (!sda_s) chk_sda <= 1'b1;
				end
				else begin
					if (chk_scl) stat[bus][2] <= 1'b1;
					if (chk_sda) stat[bus][3] <= 1'b1;
					if (chk_scl || (chk_sda && recov)) begin stat[bus][1] <= 1'b1; cs <= C_END; ts <= 4'd0; end
					else if (chk_sda) begin recov <= 1'b1; stat[bus][4] <= 1'b1; go(OP_CLK9, 8'd0); ts <= 4'd0; cs <= C_RECOV; end
					else begin a <= 7'h03; ts <= 4'd0; cs <= C_SCAN; end
				end
			C_RECOV:
				if (ts == 0) begin go(OP_STOP, 8'd0); ts <= 4'd1; end
				else begin chk_scl <= 0; chk_sda <= 0; tmr <= IDLE_CY; cs <= C_IDLE; end
			C_SCAN: case (ts)
				4'd0: begin go(OP_START, 8'd0); ts <= 4'd1; end
				4'd1: begin go(OP_TX, {a, 1'b1}); ts <= 4'd2; end
				4'd2: if (op_ack) begin amap[bus][a] <= 1'b1; go(OP_RX, 8'd0); ts <= 4'd3; end
				      else begin go(OP_STOP, 8'd0); ts <= 4'd4; end
				4'd3: begin
					if (nresp < 8) slot[{bus, nresp[2:0]}] <= {1'b1, a, op_d};
					else stat[bus][25] <= 1'b1;
					stat[bus][15:8] <= nresp + 8'd1;
					go(OP_STOP, 8'd0); ts <= 4'd4;
				end
				default:
					if (a == 7'h77) begin stat[bus][0] <= 1'b1; a <= 7'h03; cs <= C_IDSEL; end
					else begin a <= a + 7'd1; ts <= 4'd0; end
			endcase
			C_IDSEL:
				if (a > 7'h77) begin cs <= C_END; ts <= 4'd0; end
				else if (!a_ok) a <= a + 7'd1;
				else if (no_ptr) begin stat[bus][27] <= 1'b1; a <= a + 7'd1; end
				else if (idc == 2'd2) begin stat[bus][26] <= 1'b1; a <= a + 7'd1; end
				else begin hdr[hx] <= {24'd0, 1'b1, a}; ri <= 4'd0; ts <= 4'd0; cs <= C_ID; end
			C_ID: case (ts)
				4'd0: begin go(OP_START, 8'd0); ts <= 4'd1; end
				4'd1: if (a_ok && !no_ptr) begin go(OP_TX, {a, 1'b0}); ts <= 4'd2; end
				      else begin go(OP_STOP, 8'd0); ts <= 4'd9; end
				4'd2: if (!op_ack) begin hdr[hx][9] <= 1'b1; go(OP_STOP, 8'd0); ts <= 4'd9; end
				      else begin
					      go(OP_TX, reg_at(ri)); ts <= 4'd3;
					      hdr[hx][8] <= 1'b1; stat[bus][24] <= 1'b1;
					      if (stat[bus][23:16] != 8'hFF) stat[bus][23:16] <= stat[bus][23:16] + 8'd1;
				      end
				4'd3: if (!op_ack) begin go(OP_STOP, 8'd0); ts <= 4'd8; end
				      else begin go(OP_RSTART, 8'd0); ts <= 4'd4; end
				4'd4: begin go(OP_TX, {a, 1'b1}); ts <= 4'd5; end
				4'd5: if (!op_ack) begin go(OP_STOP, 8'd0); ts <= 4'd8; end
				      else begin go(OP_RX, 8'd0); ts <= 4'd6; end
				4'd6: begin
					idd[{hx, ri}] <= op_d;
					hdr[hx] <= hdr[hx] | (32'h0001_0000 << ri);
					go(OP_STOP, 8'd0); ts <= 4'd8;
				end
				4'd8: if (ri == 4'd15) begin idc <= idc + 2'd1; a <= a + 7'd1; cs <= C_IDSEL; end
				      else begin ri <= ri + 4'd1; ts <= 4'd0; end
				default: begin idc <= idc + 2'd1; a <= a + 7'd1; cs <= C_IDSEL; end
			endcase
			C_END:   // lines released; one recovery if a slave still holds SDA, then the bus is handed back
				if (ts == 0) begin oe_scl <= 0; oe_sda <= 0; tmr <= QDIV * 4; ts <= 4'd1; end
				else if (tmr != 0) tmr <= tmr - 1'd1;
				else if (!fixed && scl_s && !sda_s) begin fixed <= 1'b1; stat[bus][4] <= 1'b1; go(OP_CLK9, 8'd0); cs <= C_FIX; end
				else begin req_lwx <= 1'b0; cs <= C_REL; end
			C_FIX: begin go(OP_STOP, 8'd0); cs <= C_END; ts <= 4'd0; end
			C_REL:
				if (!bus) begin bus <= 1'b1; cs <= C_BEGIN; end
				else if (!gnt_s) begin done <= 1'b1; scans <= scans + 8'd1; cs <= C_WAIT; end
			default:   // C_WAIT
				if (rescan) begin rescan <= 1'b0; bus <= 1'b0; cs <= C_BEGIN; end
		endcase
	end
end

// the window: 0 MAGIC, 1 STATUS, 2 CTRL, 3 the bit rate at CLK_HZ; bus 0 at words 8-26, bus 1 at 32-50
wire       rb  = rword[5];
wire [4:0] ro  = rword[5] ? rword[4:0] : rword[4:0] - 5'd8;
wire       rin = rword[5] ? rword[4:0] < 5'd19 : (rword[4:0] >= 5'd8 && rword[4:0] < 5'd27);
wire       rd1 = ro >= 5'd14;                 // the identity block of device 1
wire [4:0] rio = rd1 ? ro - 5'd15 : ro - 5'd10;  // its data word, 0..3
always @(*) begin
	rdata = 32'd0;
	if (rword == 6'd0) rdata = MAGIC;
	else if (rword == 6'd1) rdata = {VER, 8'd0, scans, 4'd0, bus, !no_ptr, cs != C_WAIT, done};
	else if (rword == 6'd2) rdata = {23'd0, no_ptr, 8'd0};
	else if (rword == 6'd3) rdata = I2C_HZ;
	else if (rin) case (ro)
		5'd0: rdata = stat[rb];
		5'd1: rdata = amap[rb][31:0];
		5'd2: rdata = amap[rb][63:32];
		5'd3: rdata = amap[rb][95:64];
		5'd4: rdata = amap[rb][127:96];
		5'd5, 5'd6, 5'd7, 5'd8: rdata = {slot[{rb, ro[1:0] - 2'd1, 1'b1}], slot[{rb, ro[1:0] - 2'd1, 1'b0}]};
		5'd9, 5'd14: rdata = hdr[{rb, rd1}];
		default: rdata = {idd[{rb, rd1, rio[1:0], 2'd3}], idd[{rb, rd1, rio[1:0], 2'd2}],
		                  idd[{rb, rd1, rio[1:0], 2'd1}], idd[{rb, rd1, rio[1:0], 2'd0}]};
	endcase
end

endmodule

`default_nettype wire
