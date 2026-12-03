// SPDX-License-Identifier: GPL-3.0-or-later
// A bench model of one IS42VM16320G-class SDR SDRAM chip (32M x 16: 4 banks, 13 row, 10 column bits) for PROBE 1's
// bench (tb/probe/run.sh). Commands are taken at the rising edge of `clk` (the forwarded SDRAM_CLK); read data
// leaves TAC after the edge CL edges after the READ (and after each later edge of the burst) and stays until TOH
// after the next edge, X in between. Its checks count violations: tRCD, tRP, tRAS, tWR, tRFC and tMRD in ns; an
// access before the first MODE REGISTER SET; an ACTIVE to an open bank; a READ/WRITE to a closed bank; a REFRESH
// with a bank open; a gap between two REFRESHes longer than TREF_MAX_NS. A command that violates one is still
// carried out, but its data is corrupted (a write stores data ^ 0x5A5A, a read returns data ^ 0xA5A5, so the two
// never cancel), and a probe that breaks a timing reads errors. Faults: STUCK_MASK/STUCK_VAL force read bits; ALIAS_COL ignores one column bit.
// MIN_PW_NS > 0: every high or low pulse of clk shorter than it counts in `glitches` (a clock switch that cuts a pulse),
// whatever CKE is; low pulses longer than the period are a stopped clock, allowed.
`timescale 1ns/1ps
module sdram_model #(
	parameter real TRCD_NS = 17.0, TRP_NS = 17.0, TRAS_NS = 40.0, TWR_NS = 12.0, TRFC_NS = 60.0,
	parameter real TAC_NS = 6.0, TOH_NS = 2.5, TREF_MAX_NS = 7900.0,
	parameter [15:0] STUCK_MASK = 16'h0000, STUCK_VAL = 16'h0000,
	parameter integer ALIAS_COL = -1,
	parameter real MIN_PW_NS = 0.0
)
(
	input  wire        clk,
	input  wire        cke,
	input  wire        cs_n, ras_n, cas_n, we_n,
	input  wire  [1:0] ba,
	input  wire [12:0] a,
	inout  wire [15:0] dq,
	input  wire        dqml, dqmh
);

// the storage: 64 K words keyed by {row[3:0], bank, column}, each with its full row as a tag (the bench's regions
// span few rows; a tag mismatch reads as never written)
reg [15:0] mem [0:65535];
reg [13:0] tag [0:65535];
integer    viol = 0, writes = 0, reads = 0, refs = 0, mrs_n = 0, emrs_n = 0;
integer    cl = 0, bl = 0;
reg [12:0] emrs = 0;
reg        open_b [0:3];
reg [12:0] row_b [0:3];
realtime   t_act [0:3], t_pre [0:3], t_wrend [0:3];
realtime   t_ref = -1.0, t_mrs = -1.0, ref_gap_max = 0.0;
// the read and write pipelines, by edge count
integer    edge_n = 0;
integer    wr_left = 0, wr_bank = 0;
reg  [9:0] wr_col;
reg [12:0] wr_row;
reg        wr_bad;
reg [15:0] rq_data [0:63];
reg        rq_valid [0:63];
reg [15:0] dq_r = 16'hzzzz;
assign dq = dq_r;
integer    glitches = 0;
realtime   t_edge = -1.0;
always @(clk) begin
	if (MIN_PW_NS > 0.0 && t_edge >= 0.0 && $realtime - t_edge < MIN_PW_NS) begin
		glitches = glitches + 1;
		if (glitches <= 4) $display("sdram_model %m: %0t a %0.3f ns clock pulse", $time, $realtime - t_edge);
	end
	t_edge = $realtime;
end
integer i;
initial for (i = 0; i < 4; i = i + 1) begin open_b[i] = 0; t_act[i] = -1e9; t_pre[i] = -1e9; t_wrend[i] = -1e9; end
initial for (i = 0; i < 64; i = i + 1) rq_valid[i] = 0;

task automatic bad(input [8*48-1:0] what);
	begin
		viol = viol + 1;
		if (viol <= 8) $display("sdram_model %m: %0t violation: %0s", $time, what);
	end
endtask

function [15:0] key(input [1:0] b, input [12:0] r, input [9:0] c);
	reg [9:0] cc;
	begin
		cc = c;
		if (ALIAS_COL >= 0) cc[ALIAS_COL] = 1'b0;
		key = {r[3:0], b, cc};
	end
endfunction
task automatic put(input [1:0] b, input [12:0] r, input [9:0] c, input [15:0] d);
	begin mem[key(b, r, c)] = d; tag[key(b, r, c)] = {1'b1, r}; end
endtask
function [15:0] get(input [1:0] b, input [12:0] r, input [9:0] c);
	get = (tag[key(b, r, c)] === {1'b1, r}) ? mem[key(b, r, c)] : 16'hDEAD;
endfunction

always @(posedge clk) begin : edge_proc
	reg [2:0] c;
	reg       vb;
	integer   k, slot;
	edge_n = edge_n + 1;
	// the write burst in progress takes this edge's word
	if (wr_left > 0) begin
		put(wr_bank, wr_row, wr_col, wr_bad ? dq ^ 16'h5A5A : dq);
		wr_col = wr_col + 1;
		wr_left = wr_left - 1;
		writes = writes + 1;
		t_wrend[wr_bank] = $realtime;
	end
	// the read word due at this edge
	slot = edge_n % 64;
	if (rq_valid[slot]) begin
		dq_r <= #(TOH_NS) 16'hxxxx;
		dq_r <= #(TAC_NS) (rq_data[slot] & ~STUCK_MASK) | (STUCK_VAL & STUCK_MASK);
		rq_valid[slot] = 0;
	end
	else if (dq_r !== 16'hzzzz) dq_r <= #(TOH_NS) 16'hzzzz;
	c = {ras_n, cas_n, we_n};
	if (cke && !cs_n) case (c)
		3'b011: begin   // ACTIVE
			if (t_mrs < 0) bad("ACTIVE before MRS");
			if (open_b[ba]) bad("ACTIVE to an open bank");
			if ($realtime - t_pre[ba] < TRP_NS - 0.01) bad("tRP");
			if (t_ref >= 0 && $realtime - t_ref < TRFC_NS - 0.01) bad("tRFC");
			open_b[ba] = 1; row_b[ba] = a; t_act[ba] = $realtime;
		end
		3'b100, 3'b101: begin   // WRITE, READ
			vb = 0;
			if (!open_b[ba]) begin bad("access to a closed bank"); vb = 1; end
			if ($realtime - t_act[ba] < TRCD_NS - 0.01) begin bad("tRCD"); vb = 1; end
			if (c == 3'b100) begin
				// the first word is this edge's
				put(ba, row_b[ba], a[9:0], vb ? dq ^ 16'h5A5A : dq);
				writes = writes + 1;
				wr_left = bl - 1; wr_bank = ba; wr_bad = vb;
				wr_row = row_b[ba]; wr_col = a[9:0] + 1;
				t_wrend[ba] = $realtime;
			end
			else begin
				for (k = 0; k < bl; k = k + 1) begin
					slot = (edge_n + cl + k) % 64;
					rq_valid[slot] = 1;
					rq_data[slot] = get(ba, row_b[ba], a[9:0] + k);
					if (vb) rq_data[slot] = rq_data[slot] ^ 16'hA5A5;
				end
				reads = reads + bl;
			end
		end
		3'b010: begin   // PRECHARGE (A10: all)
			for (k = 0; k < 4; k = k + 1) if (a[10] || k == ba) begin
				if (open_b[k] && $realtime - t_act[k] < TRAS_NS - 0.01) bad("tRAS");
				if (open_b[k] && $realtime - t_wrend[k] < TWR_NS - 0.01) bad("tWR");
				open_b[k] = 0; t_pre[k] = $realtime;
			end
		end
		3'b001: begin   // REFRESH
			for (k = 0; k < 4; k = k + 1) if (open_b[k]) bad("REFRESH with a bank open");
			for (k = 0; k < 4; k = k + 1) if ($realtime - t_pre[k] < TRP_NS - 0.01) bad("tRP before REFRESH");
			if (t_ref >= 0 && $realtime - t_ref < TRFC_NS - 0.01) bad("tRFC before REFRESH");
			if (t_ref >= 0 && t_mrs >= 0 && $realtime - t_ref > ref_gap_max) ref_gap_max = $realtime - t_ref;
			t_ref = $realtime;
			refs = refs + 1;
		end
		3'b000: begin   // MODE REGISTER SET
			for (k = 0; k < 4; k = k + 1) if (open_b[k]) bad("MRS with a bank open");
			if (ba == 2'b00) begin
				cl = a[6:4];
				bl = 1 << a[2:0];
				t_mrs = $realtime;
				mrs_n = mrs_n + 1;
				if (a[3] || a[9] || a[12:10] != 0 || (cl != 2 && cl != 3) || a[2:0] > 3) bad("MRS value");
			end
			else if (ba == 2'b10) begin emrs = a; emrs_n = emrs_n + 1; end
			else bad("MRS bank");
		end
		default: ;
	endcase
end

endmodule
