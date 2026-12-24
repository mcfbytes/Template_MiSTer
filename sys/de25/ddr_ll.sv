// ddr_ll.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// One Avalon client of DDRAM's shape on an AXI4 port: ddr_axi4's core port with less latency (docs/DE25-DDR-LATENCY.md).

`default_nettype none
`ifdef LW_TB_CDC
`timescale 1ns/1ps
`endif

module ddr_ll #(
	parameter [31:0] DDR_LO  = 32'h0000_0000,   // the window, core byte addresses; multiples of 32
	parameter [31:0] DDR_HI  = 32'h4000_0000,
	parameter [31:0] DDR_OFS = 32'h0000_0000,   // AXI address = core address + DDR_OFS
	parameter  [4:0] ID      = 5'd0,
	parameter  [7:0] AXUSER  = 8'h00,
	parameter        AP1     = 0,               // 1: AxUSER[0] is set on a read of one beat (auto-precharge)
	parameter        MAXB    = 16,              // longest read burst, beats: 16 only. A smaller one lets more than 16
	                                            // ARs out ahead of a write, and aw_d's window wraps
	parameter        TO      = 6                // c_clk cycles an open line waits for its next beat, 1..15
)
(
	input  wire         c_clk,
	input  wire         c_rst,
	input  wire         c_req,          // the client's reset request (c_clk)
	input  wire  [28:0] c_address,
	input  wire   [7:0] c_burstcount,
	output wire         c_waitrequest,
	output reg   [63:0] c_readdata,
	output reg          c_readdatavalid,
	input  wire         c_read,
	input  wire  [63:0] c_writedata,
	input  wire   [7:0] c_byteenable,
	input  wire         c_write,

	input  wire         clk,
	input  wire         rst,
	input  wire         run,
	output reg          idle,
	output reg          drained,
	output wire         oob_ev,         // one command outside the window (one clk cycle each)
	output reg          rerr,
	output wire         port_open,

	output wire   [4:0] m_awid,
	output reg   [39:0] m_awaddr,
	output reg    [7:0] m_awlen,
	output wire   [7:0] m_awuser,
	output reg          m_awvalid,
	input  wire         m_awready,
	output wire [255:0] m_wdata,
	output wire  [31:0] m_wstrb,
	output wire         m_wlast,
	output wire         m_wvalid,
	input  wire         m_wready,
	input  wire   [4:0] m_bid,
	input  wire   [1:0] m_bresp,
	input  wire         m_bvalid,
	output wire         m_bready,
	output wire   [4:0] m_arid,
	output reg   [39:0] m_araddr,
	output reg    [7:0] m_arlen,
	output wire   [7:0] m_aruser,
	output reg          m_arvalid,
	input  wire         m_arready,
	input  wire   [4:0] m_rid,
	input  wire [255:0] m_rdata,
	input  wire   [1:0] m_rresp,
	input  wire         m_rlast,
	input  wire         m_rvalid,
	output wire         m_rready
);

generate
	if (DDR_LO[4:0] != 5'd0 || DDR_HI[4:0] != 5'd0 || DDR_LO >= DDR_HI || TO < 1 || TO > 15 ||
	    ({1'b0, DDR_OFS} + {1'b0, DDR_HI}) > 33'h1_0000_0000 ||
	    MAXB != 16)
		begin : g_bad ddr_ll_bad_parameters param_guard(); end
endgenerate

localparam NT = 16;                    // written lines remembered until answered
localparam [6:0] MB = MAXB;

wire c_open, k_open, c_pub, k_pub, c_trust, k_trust;
ddr_ll_hs g_hs (.c_clk(c_clk), .c_rst(c_rst), .clk(clk), .rst(rst), .c_open(c_open), .k_open(k_open),
                .c_pub(c_pub), .k_pub(k_pub), .c_trust(c_trust), .k_trust(k_trust));
assign port_open = k_open;

/////////////////////////////// c_clk: the command /////////////////////////

wire        awf_full, arf_full;        // the FIFOs' room (below)
wire  [5:0] wf_used;
wire  [3:0] awf_used;
reg         wblk, rblk;                // registers: no room for a write, for a read
reg   [7:0] wb_left;                   // beats to come in the open write burst; 0: none
reg  [28:0] wb_a;                      // its next word
reg         wb_drop;                   // the burst is dropped: outside the window, or under a reset request
reg         term;                      // completing it with empty beats after a reset request

wire        in_b   = wb_left != 8'd0;
wire        rd_try = c_read & ~c_write;
// BUSY only answers a command: the cores' clients take read words only while it is low, so it may not rise for a read
// part still to be issued. An open port with no RD and no WE reads not busy.
assign      c_waitrequest = c_rst | ~c_open | ((c_read | c_write) & (wblk | (in_b ? rd_try : rblk)));
wire  [7:0] bc     = (c_burstcount == 8'd0) ? 8'd1 : c_burstcount;
wire        a_beat = c_write & ~c_waitrequest;
wire        tq     = term | c_req;
wire        s_beat = ~c_rst & tq & in_b & ~wblk;
wire        first  = a_beat & ~in_b;
wire        beat   = a_beat | s_beat;
wire        rd_acc = rd_try & ~in_b & ~c_waitrequest;

// the window: the command's first and last byte
wire [32:0] c_end  = {1'b0, c_address, 3'd0} + {22'd0, bc, 3'd0};
wire        c_in   = {1'b0, c_address, 3'd0} >= {1'b0, DDR_LO} && c_end <= {1'b0, DDR_HI};
wire        c_drop = c_req | ~c_in;

wire [28:0] w_a    = first ? c_address : wb_a;
wire [26:0] w_l    = w_a[28:2];
wire  [7:0] left   = first ? bc : wb_left;
wire        w_do   = a_beat & ~s_beat & ~(first ? c_drop : wb_drop);

/////////////////////////////// c_clk: the open line and the open pair ////

reg         acc_v;                     // a line is open
reg  [26:0] acc_l;
reg [255:0] acc_d;
reg  [31:0] acc_s;
reg   [3:0] age;                       // cycles since its last beat
reg         pr_v;                      // a pair (or its first line) is pushed and its AW is not
reg  [26:0] pr_l;
reg         pr_2;                      // it has both lines
reg         flush;                     // a read waits for the open lines

wire        acc_due = acc_v & ((&acc_s) | flush | age == TO[3:0]);
wire        w_same  = acc_v & w_l == acc_l & ~acc_due;
wire        lpush   = acc_v & ~wblk & (acc_due | (w_do & ~w_same));   // the open line goes to the write FIFO
wire        pr_done = pr_2 | pr_l[0];
wire        pr_app  = pr_v & ~pr_done & acc_l == {pr_l[26:1], 1'b1};
wire        pr_old  = flush | age == TO[3:0];                         // nothing is coming for it
wire        awpush  = pr_v & ~awf_full & (lpush ? ~pr_app : (pr_done | pr_old));

integer li;
always @(posedge c_clk) begin
	if (c_rst) begin
		wb_left <= 8'd0; wb_a <= 29'd0; wb_drop <= 1'b0; term <= 1'b0;
		acc_v <= 1'b0; acc_l <= 27'd0; acc_d <= 256'd0; acc_s <= 32'd0; age <= 4'd0;
		pr_v <= 1'b0; pr_l <= 27'd0; pr_2 <= 1'b0;
	end
	else begin
		if (beat) begin
			wb_left <= left - 8'd1;
			wb_a    <= w_a + 1'd1;
			if (first) wb_drop <= c_drop;
		end
		term <= (beat ? left != 8'd1 : in_b) & tq;

		if (w_do) begin
			acc_v <= 1'b1;
			acc_l <= w_l;
			acc_s <= w_same ? acc_s : 32'd0;
			for (li = 0; li < 8; li = li + 1)
				if (c_byteenable[li]) begin
					acc_d[{w_a[1:0], li[2:0], 3'd0} +: 8] <= c_writedata[li * 8 +: 8];
					acc_s[{w_a[1:0], li[2:0]}] <= 1'b1;
				end
		end
		else if (lpush) acc_v <= 1'b0;
		age <= (w_do | ~acc_v & ~pr_v) ? 4'd0 : (age != TO[3:0]) ? age + 1'd1 : age;

		if (lpush) begin
			pr_v <= 1'b1;
			if (pr_app) pr_2 <= 1'b1;
			else begin pr_l <= acc_l; pr_2 <= 1'b0; end
		end
		else if (awpush) pr_v <= 1'b0;
	end
end

/////////////////////////////// c_clk: the lines not yet answered /////////

// A line's name: its place in its 4 KiB block and 10 folded bits of the block. A false match only makes a read wait.
function automatic [9:0] blk(input [26:0] l);
	blk = l[16:7] ^ l[26:17];
endfunction
reg  [NT-1:0] t_v;
reg    [16:0] t_n [0:NT-1];
reg     [3:0] t_wp, t_rp;
reg     [4:0] aw_n;                    // AWs pushed
reg     [4:0] aw_r;                    // AWs whose lines have left the table
reg    [15:0] aw_two;                  // each pushed AW's length
wire    [4:0] b_c;                     // B responses counted, from clk
wire          ret  = b_c != aw_r;
wire          ret2 = aw_two[aw_r[3:0]];
wire    [4:0] t_used = {1'b0, t_wp - t_rp} + {(t_wp == t_rp) & t_v[t_rp], 4'd0};

wire    [6:0] r_lane = {5'd0, c_address[1:0]};
wire    [9:0] r_sum  = {8'd0, c_address[1:0]} + {2'd0, bc} + 10'd3;
wire    [6:0] r_beats = r_sum[8:2];
wire   [26:0] r_l    = c_address[28:2];

reg           rp_v;                    // a read not all of which is AR yet
reg    [26:0] rp_l;
reg     [6:0] rp_n;
reg           rp_h;                    // it touches an unanswered line
wire   [26:0] s_l  = rp_v ? rp_l : r_l;
wire    [6:0] s_n  = rp_v ? rp_n : r_beats;
wire    [7:0] to4k = 8'd128 - {1'b0, s_l[6:0]};
wire    [6:0] n1   = ({1'b0, s_n} < to4k) ? s_n : to4k[6:0];
wire    [6:0] nb   = (n1 < MB) ? n1 : MB;

// a read of one beat compares the line, a longer one its 4 KiB block; one that leaves the block waits for all
wire          r_one = r_beats == 7'd1;
wire          r_x   = ({1'b0, r_l[6:0]} + {1'b0, r_beats}) > 8'd128;
reg           hz;
integer hi;
always @(*) begin
	hz = 1'b0;
	for (hi = 0; hi < NT; hi = hi + 1)
		if (t_v[hi] && (r_one ? t_n[hi] == {blk(r_l), r_l[6:0]}
		                      : (r_x || t_n[hi][16:7] == blk(r_l)))) hz = 1'b1;
	if (acc_v && (r_one ? acc_l == r_l : (r_x || acc_l[26:7] == r_l[26:7]))) hz = 1'b1;
end

/////////////////////////////// c_clk: reads //////////////////////////////

reg           room;                    // MAXB beats are free in the read FIFO after what is reserved
reg     [5:0] resv;                    // beats reserved: AR pushed, not yet handed to the client
wire          rpop;
wire          go_new = rd_acc & ~c_drop & ~hz & room & ~arf_full;
wire          go_pnd = rp_v & room & ~arf_full & (~rp_h | (~acc_v & ~pr_v));
wire          arpush = go_new | go_pnd;
wire    [5:0] resv_n = resv + (arpush ? nb[5:0] : 6'd0) - {5'd0, rpop};
reg     [4:0] ar_n;                    // ARs pushed
reg     [3:0] oob_n;                   // commands outside the window

// the commands whose words are owed: {zero, lane, words}
reg    [10:0] q_m [0:7];
reg     [2:0] q_wp, q_rp;
reg     [3:0] q_n;
wire          q_pop;
wire          q_push = rd_acc;
wire    [3:0] q_nn   = q_n + {3'd0, q_push} - {3'd0, q_pop};

always @(posedge c_clk) begin
	if (c_rst) begin
		t_v <= {NT{1'b0}}; t_wp <= 4'd0; t_rp <= 4'd0; aw_n <= 5'd0; aw_r <= 5'd0; aw_two <= 16'd0;
		rp_v <= 1'b0; rp_l <= 27'd0; rp_n <= 7'd0; rp_h <= 1'b0; flush <= 1'b0;
		resv <= 6'd0; room <= 1'b1; ar_n <= 5'd0; q_wp <= 3'd0; q_rp <= 3'd0; q_n <= 4'd0;
		wblk <= 1'b0; rblk <= 1'b0; oob_n <= 4'd0;
	end
	else begin
		if (lpush) begin
			t_v[t_wp] <= 1'b1;
			t_wp      <= t_wp + 1'd1;
		end
		if (awpush) begin
			aw_n <= aw_n + 1'd1;
			aw_two[aw_n[3:0]] <= pr_2;
		end
		if (ret) begin
			aw_r <= aw_r + 1'd1;
			t_v[t_rp] <= 1'b0;
			if (ret2) t_v[t_rp + 4'd1] <= 1'b0;
			t_rp <= t_rp + (ret2 ? 4'd2 : 4'd1);
		end

		if (rd_acc & ~c_drop) begin
			rp_v <= ~go_new | nb != r_beats;
			rp_l <= go_new ? r_l + {20'd0, nb} : r_l;
			rp_n <= go_new ? r_beats - nb : r_beats;
			rp_h <= hz;
			flush <= hz;
		end
		else begin
			if (go_pnd) begin
				rp_l <= rp_l + {20'd0, nb};
				rp_n <= rp_n - nb;
				if (nb == rp_n) begin rp_v <= 1'b0; rp_h <= 1'b0; end
			end
			if (~acc_v & ~pr_v) flush <= 1'b0;
		end
		if (arpush) ar_n <= ar_n + 1'd1;
		resv <= resv_n;
		room <= resv_n <= 6'd32 - MB[5:0];

		if (q_push) q_wp <= q_wp + 1'd1;
		if (q_pop)  q_rp <= q_rp + 1'd1;
		q_n <= q_nn;

		// a write needs a line's room everywhere; two lines may be on their way when this register is read
		wblk <= wf_used >= 6'd28 | t_used >= 5'd12 | awf_full | (awf_used >= 4'd5);
		rblk <= q_nn == 4'd8 | (rd_acc & ~c_drop & (~go_new | nb != r_beats)) | (rp_v & ~(go_pnd & nb == rp_n));
		if ((first | rd_acc) & ~c_req & ~c_in) oob_n <= oob_n + 1'd1;
	end
end
always @(posedge c_clk) if (lpush) t_n[t_wp] <= {blk(acc_l), acc_l[6:0]};
always @(posedge c_clk) if (q_push) q_m[q_wp] <= {c_drop, c_address[1:0], bc};

/////////////////////////////// the crossings /////////////////////////////

wire [287:0] wq;
wire        wq_v, w_pop;
wire [37:0] arq;                       // {wait, AWs to wait for, beats, line}
wire        arq_v, ar_pop;
wire [32:0] awq;                       // {ARs to wait for, two, line}
wire        awq_v, aw_pop;
wire [255:0] rq;
wire        rq_v;
wire        rf_empty_k;                // clk: the client has taken every word

/* verilator lint_off PINCONNECTEMPTY */
ddr_afifo #(.W(288), .A(5), .XCLK(1)) f_wr
(
	.w_clk(c_clk), .w_rst(c_rst), .w_pub(c_pub), .w_push(lpush), .w_we(lpush),
	.w_d({acc_s, acc_d}), .w_full(), .w_used(wf_used),
	.r_clk(clk), .r_rst(rst), .r_pub(k_pub), .r_trust(k_trust), .r_pop(w_pop), .r_q(wq), .r_v(wq_v), .r_count()
);
ddr_ll_fifo #(.W(38), .A(3), .MLAB(0)) f_ar
(
	.w_clk(c_clk), .w_rst(c_rst), .w_pub(c_pub), .w_push(arpush), .w_d({rp_v & rp_h, aw_n, nb[4:0], s_l}),
	.w_full(arf_full), .w_used(), .w_empty(),
	.r_clk(clk), .r_rst(rst), .r_pub(k_pub), .r_trust(k_trust), .r_pop(ar_pop), .r_q(arq), .r_v(arq_v)
);
ddr_ll_fifo #(.W(33), .A(3), .MLAB(0)) f_aw
(
	.w_clk(c_clk), .w_rst(c_rst), .w_pub(c_pub), .w_push(awpush), .w_d({ar_n, pr_2, pr_l}),
	.w_full(awf_full), .w_used(awf_used), .w_empty(),
	.r_clk(clk), .r_rst(rst), .r_pub(k_pub), .r_trust(k_trust), .r_pop(aw_pop), .r_q(awq), .r_v(awq_v)
);
wire         rpush;
wire [255:0] rpush_d;
ddr_ll_fifo #(.W(256), .A(5), .MLAB(1)) f_rd
(
	.w_clk(clk), .w_rst(rst), .w_pub(k_pub), .w_push(rpush), .w_d(rpush_d), .w_full(), .w_used(), .w_empty(rf_empty_k),
	.r_clk(c_clk), .r_rst(c_rst), .r_pub(c_pub), .r_trust(c_trust), .r_pop(rpop), .r_q(rq), .r_v(rq_v)
);

/* verilator lint_on PINCONNECTEMPTY */

// the count of B responses, a Gray counter
reg   [4:0] bcnt;
(* preserve *) reg [4:0] ddrf_b_lwgray;
wire  [4:0] bg_s;
lw_sync #(.W(5), .GRAY(1)) b_sync (.clk(c_clk), .d(ddrf_b_lwgray), .q(bg_s));
wire  [4:0] b_bin = {bg_s[4], ^bg_s[4:3], ^bg_s[4:2], ^bg_s[4:1], ^bg_s[4:0]};
assign      b_c   = c_trust ? b_bin : aw_r;

// the count of commands outside the window, the same way back: one oob_ev a clk cycle until it has caught up
(* preserve *) reg [3:0] ddrf_o_lwgray;
always @(posedge c_clk) if (c_pub) ddrf_o_lwgray <= oob_n ^ (oob_n >> 1);
wire  [3:0] og_s;
lw_sync #(.W(4), .GRAY(1)) o_sync (.clk(clk), .d(ddrf_o_lwgray), .q(og_s));
reg   [3:0] oob_k;
assign      oob_ev = k_trust & (og_s != (oob_k ^ (oob_k >> 1)));
always @(posedge clk) if (rst) oob_k <= 4'd0; else if (oob_ev) oob_k <= oob_k + 1'd1;

/////////////////////////////// c_clk: the words back /////////////////////

reg   [1:0] u_l;                       // the next word's lane
reg   [7:0] u_n;                       // words handed over of the head command
wire [10:0] q_h  = q_m[q_rp];
wire        q_v  = q_n != 4'd0;
wire  [1:0] u_ln = (u_n == 8'd0) ? q_h[9:8] : u_l;
wire        u_go = q_v & c_open & (q_h[10] | rq_v);
wire        u_e  = u_n == q_h[7:0] - 8'd1;
assign      q_pop = u_go & u_e;
assign      rpop  = u_go & ~q_h[10] & (u_e | u_ln == 2'd3);

always @(posedge c_clk) begin
	if (c_rst) begin
		u_l <= 2'd0; u_n <= 8'd0; c_readdatavalid <= 1'b0; c_readdata <= 64'd0;
	end
	else begin
		c_readdatavalid <= u_go;
		c_readdata      <= q_h[10] ? 64'd0 : rq[{u_ln, 6'd0} +: 64];
		if (u_go) begin
			u_l <= u_ln + 1'd1;
			u_n <= u_e ? 8'd0 : u_n + 1'd1;
		end
	end
end

/////////////////////////////// clk: AXI //////////////////////////////////

assign m_awid = ID;
assign m_arid = ID;
assign m_awuser = AXUSER;
assign m_aruser = {AXUSER[7:1], AXUSER[0] | ((AP1 != 0) & m_arlen == 8'd0)};
assign m_bready = 1'b1;
assign m_rready = 1'b1;                // the room is reserved before the AR is pushed

reg         run_r;
reg   [4:0] aw_i, ar_i;                // AWs and ARs taken from their FIFOs
reg   [4:0] rcnt;                      // ARs answered
wire  [4:0] b_out = aw_i - bcnt;
wire  [4:0] r_out = ar_i - rcnt;

// what a command waits for has been answered: a window of 16 on 5-bit counts
wire  [4:0] ar_d  = bcnt - arq[36:32];
wire  [4:0] aw_d  = rcnt - awq[32:28];
// The window holds only while fewer than 16 reads pass the head AW: at 12 no more go until it has gone. ARs issued
// are counted, not ARs answered: up to 16 are in flight. The register lets one more through, so at most 13 pass.
wire  [4:0] aw_e  = ar_i - awq[32:28];
reg         ar_hold;
wire        ar_ok = arq_v & ~ar_hold & (~arq[37] | ~ar_d[4]);
wire        aw_ok = awq_v & ~aw_d[4];

// while run is 0 a command is taken and answered here: a read with zeros, a write's lines dropped
reg         z_v, d_v;
reg   [4:0] z_n;
reg   [1:0] d_n;
wire        ar_go = ar_ok & run_r & ~z_v & (~m_arvalid | m_arready);
wire        ar_z  = ar_ok & ~run_r & ~z_v & ~m_arvalid & r_out == 5'd0;
assign      ar_pop = ar_go | ar_z;

// the W beats of the AWs issued, in order: one bit each, two beats or one
reg  [15:0] wl;
reg   [4:0] wl_r;
reg   [4:0] aw_x;                      // AWs the port has taken: W never comes before its AW
reg         w_b;                       // the second beat is next
wire        w_owed = aw_x != wl_r;
wire        aw_go  = aw_ok & run_r & ~d_v & (~m_awvalid | m_awready) & ~b_out[4];
wire        aw_z   = aw_ok & ~run_r & ~d_v & ~m_awvalid & b_out == 5'd0;
assign      aw_pop = aw_go | aw_z;
assign      m_wvalid = w_owed & ~d_v & wq_v;
assign      m_wdata  = wq[255:0];
assign      m_wstrb  = wq[287:256];
assign      m_wlast  = w_b | ~wl[wl_r[3:0]];
wire        w_go   = m_wvalid & m_wready;
wire        d_go   = d_v & wq_v;
assign      w_pop  = w_go | d_go;
wire        d_end  = d_go & d_n == 2'd1;

assign      rpush   = z_v | (m_rvalid & r_out != 5'd0);
assign      rpush_d = (z_v | m_rresp != 2'b00) ? 256'd0 : m_rdata;
wire        r_done  = m_rvalid & m_rlast & r_out != 5'd0;
wire        b_done  = m_bvalid & b_out != 5'd0;
wire  [4:0] bcnt_n  = bcnt + {4'd0, b_done | d_end};
wire        quiet   = ~run_r & ~m_awvalid & ~m_arvalid & b_out == 5'd0 & r_out == 5'd0 & ~w_owed & ~z_v & ~d_v;

always @(posedge clk) begin
	if (rst) begin
		run_r <= 1'b0; idle <= 1'b0; drained <= 1'b0; rerr <= 1'b0; ar_hold <= 1'b0;
		m_arvalid <= 1'b0; m_araddr <= 40'd0; m_arlen <= 8'd0; m_awvalid <= 1'b0; m_awaddr <= 40'd0; m_awlen <= 8'd0;
		aw_i <= 5'd0; ar_i <= 5'd0; rcnt <= 5'd0; bcnt <= 5'd0;
		z_v <= 1'b0; z_n <= 5'd0; d_v <= 1'b0; d_n <= 2'd0; wl <= 16'd0; wl_r <= 5'd0; aw_x <= 5'd0; w_b <= 1'b0;
	end
	else begin
		run_r <= run;
		ar_hold <= awq_v & aw_e[4:2] == 3'b011;
		if (ar_go) begin
			m_arvalid <= 1'b1;
			m_araddr  <= {8'd0, DDR_OFS + {arq[26:0], 5'd0}};
			m_arlen   <= {3'd0, arq[31:27] - 5'd1};
		end
		else if (m_arready) m_arvalid <= 1'b0;
		if (ar_pop) ar_i <= ar_i + 1'd1;
		if (ar_z) begin z_v <= 1'b1; z_n <= arq[31:27]; end
		else if (z_v) begin
			z_n <= z_n - 5'd1;
			if (z_n == 5'd1) z_v <= 1'b0;
		end
		rcnt <= rcnt + {4'd0, r_done | (z_v & z_n == 5'd1)};

		if (aw_go) begin
			m_awvalid <= 1'b1;
			m_awaddr  <= {8'd0, DDR_OFS + {awq[26:0], 5'd0}};
			m_awlen   <= {7'd0, awq[27]};
		end
		else if (m_awready) m_awvalid <= 1'b0;
		if (aw_pop) begin aw_i <= aw_i + 1'd1; wl[aw_i[3:0]] <= awq[27]; end
		if ((m_awvalid & m_awready) | aw_z) aw_x <= aw_x + 1'd1;
		if (aw_z) begin d_v <= 1'b1; d_n <= awq[27] ? 2'd2 : 2'd1; end
		else if (d_go) begin
			d_n <= d_n - 2'd1;
			if (d_end) d_v <= 1'b0;
		end
		if (w_go) w_b <= ~m_wlast;
		if ((w_go & m_wlast) | d_end) wl_r <= wl_r + 1'd1;
		bcnt <= bcnt_n;

		if (m_bvalid & (b_out == 5'd0 | m_bresp != 2'b00 | m_bid != ID)) rerr <= 1'b1;
		if (m_rvalid & (r_out == 5'd0 | m_rresp != 2'b00 | m_rid != ID)) rerr <= 1'b1;
		idle    <= ~run_r & ~m_awvalid & ~m_arvalid & (d_v | (b_out == 5'd0 & ~w_owed)) & (z_v | r_out == 5'd0);
		// a client reset in mid-write leaves lines with no AW: once the port has closed nothing waits for them
		drained <= quiet & ~arq_v & ~awq_v & (~k_open | (~wq_v & rf_empty_k));
	end
end
always @(posedge clk) if (k_pub) ddrf_b_lwgray <= bcnt ^ (bcnt >> 1);

`ifdef DDR_TB_XSTART
// the bench's check: no control register is X once both sides have left reset
wire tb_x = (^{wblk, rblk, wb_left, term, acc_v, pr_v, flush, t_v, t_wp, t_rp, aw_n, aw_r, rp_v, room, resv, ar_n, oob_n,
               q_wp, q_rp, q_n, u_n, c_readdatavalid, idle, drained, rerr, oob_k, run_r, aw_i, ar_i, aw_x, rcnt, bcnt,
               ar_hold, z_v, d_v, wl_r, w_b, m_awvalid, m_arvalid, c_open, k_open}) === 1'bx;
`endif

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, r_lane, c_end[32], r_sum[9], r_sum[1:0]};
/* verilator lint_on UNUSEDSIGNAL */

endmodule

// The opening handshake, as ddr_axi4_port's g_hs: 00 in reset, 01 after it, 11 open, 10 closed for good.
module ddr_ll_hs
(
	input  wire c_clk, input wire c_rst, input wire clk, input wire rst,
	output wire c_open, output wire k_open, output wire c_pub, output wire k_pub, output wire c_trust, output wire k_trust
);
(* preserve *) reg [1:0] ddrh_c_lwx;
(* preserve *) reg [1:0] ddrh_k_lwx;
reg  [1:0] hk_d, hc_d, cdl, kdl;
reg        cp, kp;
wire [1:0] hk_s, hc_s;
lw_sync #(.W(2)) k2c (.clk(c_clk), .d(ddrh_k_lwx), .q(hk_s));
lw_sync #(.W(2)) c2k (.clk(clk), .d(ddrh_c_lwx), .q(hc_s));
wire k_st = hk_s == hk_d;
wire c_st = hc_s == hc_d;
always @(posedge c_clk or posedge c_rst) begin
	if (c_rst) begin ddrh_c_lwx <= 2'b00; hk_d <= 2'b00; cp <= 1'b0; cdl <= 2'd0; end
	else begin
		hk_d <= hk_s;
		case (ddrh_c_lwx)
			2'b00: ddrh_c_lwx <= 2'b01;
			2'b01: if (!cp) cp <= k_st && hk_s == 2'b01;
			       else if (cdl != 2'd3) cdl <= cdl + 2'd1;
			       else ddrh_c_lwx <= 2'b11;
			2'b11: if (k_st && hk_s != 2'b01 && hk_s != 2'b11) ddrh_c_lwx <= 2'b10;
			default: ;
		endcase
	end
end
always @(posedge clk or posedge rst) begin
	if (rst) begin ddrh_k_lwx <= 2'b00; hc_d <= 2'b00; kp <= 1'b0; kdl <= 2'd0; end
	else begin
		hc_d <= hc_s;
		case (ddrh_k_lwx)
			2'b00: if (!kp) kp <= c_st && hc_s == 2'b01;
			       else if (kdl != 2'd3) kdl <= kdl + 2'd1;
			       else ddrh_k_lwx <= 2'b01;
			2'b01: if (c_st && hc_s == 2'b11) ddrh_k_lwx <= 2'b11;
			2'b11: if (c_st && hc_s != 2'b11) ddrh_k_lwx <= 2'b10;
			default: ;
		endcase
	end
end
assign c_open  = ddrh_c_lwx == 2'b11;
assign k_open  = ddrh_k_lwx == 2'b11;
assign c_pub   = cp;
assign k_pub   = kp;
assign c_trust = ddrh_c_lwx[1];
assign k_trust = ddrh_k_lwx[1];
endmodule

// A dual-clock FIFO with no output register: the reader registers the head itself. de25_lw.sdc bounds that path.
module ddr_ll_fifo #(parameter W = 8, parameter A = 3, parameter MLAB = 1)
(
	input  wire         w_clk, input wire w_rst, input wire w_pub, input wire w_push, input wire [W-1:0] w_d,
	output wire         w_full, output wire [A:0] w_used, output wire w_empty,
	input  wire         r_clk, input wire r_rst, input wire r_pub, input wire r_trust, input wire r_pop,
	output wire [W-1:0] r_q, output wire r_v
);
reg  [A:0] wp, rp;
wire [A:0] wp_n = wp + {{A{1'b0}}, w_push};
wire [A:0] rp_n = rp + {{A{1'b0}}, r_pop};
(* preserve *) reg [A:0] ddrf_w_lwgray;
(* preserve *) reg [A:0] ddrf_r_lwgray;
wire [A:0] wg_s, rg_s;
function automatic [A:0] g2b(input [A:0] g);
	integer n;
	begin
		g2b[A] = g[A];
		for (n = A - 1; n >= 0; n = n - 1) g2b[n] = g2b[n + 1] ^ g[n];
	end
endfunction
lw_sync #(.W(A + 1), .GRAY(1)) w_sync (.clk(r_clk), .d(ddrf_w_lwgray), .q(wg_s));
lw_sync #(.W(A + 1), .GRAY(1)) r_sync (.clk(w_clk), .d(ddrf_r_lwgray), .q(rg_s));
assign w_used  = wp - g2b(rg_s);
assign w_full  = w_used[A];
assign w_empty = w_used == {(A+1){1'b0}};
assign r_v     = r_trust & (wg_s != (rp ^ (rp >> 1)));
generate
	if (MLAB != 0) begin : g_mlab
		(* ramstyle = "MLAB, no_rw_check" *) reg [W-1:0] mem [0:(1 << A) - 1];
		always @(posedge w_clk) if (w_push) mem[wp[A-1:0]] <= w_d;
		assign r_q = mem[rp[A-1:0]];
	end
	else begin : g_reg
		(* ramstyle = "logic" *) reg [W-1:0] mem [0:(1 << A) - 1];
		always @(posedge w_clk) if (w_push) mem[wp[A-1:0]] <= w_d;
		assign r_q = mem[rp[A-1:0]];
	end
endgenerate
always @(posedge w_clk) begin
	if (w_rst) wp <= {(A+1){1'b0}};
	else       wp <= wp_n;
	if (!w_rst && w_pub) ddrf_w_lwgray <= wp_n ^ (wp_n >> 1);   // held through a reset until published
end
always @(posedge r_clk) begin
	if (r_rst) rp <= {(A+1){1'b0}};
	else       rp <= rp_n;
	if (!r_rst && r_pub) ddrf_r_lwgray <= rp_n ^ (rp_n >> 1);
end
endmodule

`default_nettype wire
