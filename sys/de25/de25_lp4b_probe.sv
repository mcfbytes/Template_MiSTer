// de25_lp4b_probe.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// Bench instrument (MISTER_DE25_LP4B_PROBE): the fabric-side LPDDR4 (the board's bank B device, 1 GiB) behind its
// own EMIF (de25_emif_b, de25/ip/make-ip.sh), a calibration timer, and a memory test on the EMIF's AXI4 port.
// Read on the LW page DE25_LP4B_PAGE; the words are listed at the page's read mux below.
//  - The timer counts clk_br cycles from user mode: T_READY to the EMIF's ctrl_ready, T_CAL to the first status
//    word with "calibration succeeded" (the EMIF's AXI4-Lite register 0x05000400, polled here).
//  - The test starts with ctrl_ready and repeats: a sequential write of the whole device in 4 KiB bursts, a
//    sequential read with compare, 65536 single-beat reads at random addresses, 65536 single-beat writes at random
//    addresses (of the data already there). A latency is counted in clk_axi cycles from the cycle the address
//    valid is first high to the cycle the data (a read) or the response (a write) arrives.
//  - The data of beat B (32 bytes at byte address 32*B) in pass P: word k = x ^ (x << 11) ^ s, x = {k, 4'd0, B},
//    s from P[1:0]: every beat differs, and every bit takes both values within two passes.
//  - CTRL bit 1 hands the AXI4 port, once the test is idle, to a ddr_axi4 whose ram2 port is the HPS-to-FPGA
//    bridge's memory port (de25_h2f_ram): the CPU then reads and writes the device at the bridge's base. h2f_en
//    tells the bridge side that this path answers.

`default_nettype none

module de25_lp4b_probe
#(
	parameter BEAT_BITS = 25,      // the test covers 2^BEAT_BITS beats of 32 bytes (25: the whole 1 GiB)
	parameter RND_BITS  = 16       // and 2^RND_BITS operations in each random phase
)
(
	input  wire        clk_br,       // BF23, running from user mode: the timer and the EMIF's AXI4-Lite side
	input  wire        ninit_done,   // high until user mode
	input  wire        clk_axi,      // the EMIF's user clock, running from user mode
	input  wire        axi_locked,   // its PLL's lock

	input  wire        clk_lw,       // the page
	input  wire        rst_lw,
	input  wire [20:0] raddr,
	output reg  [31:0] rdata,
	input  wire [20:0] waddr,
	input  wire        write,        // a store to the page
	input  wire [31:0] wdata,

	// the bridge's memory port (de25_h2f_ram), on clk_br
	input  wire        rst_br,
	output wire        h2f_en,
	input  wire [26:0] h2f_address,
	input  wire  [7:0] h2f_burstcount,
	output wire        h2f_waitrequest,
	output wire [63:0] h2f_readdata,
	output wire        h2f_readdatavalid,
	input  wire        h2f_read,
	input  wire [63:0] h2f_writedata,
	input  wire  [7:0] h2f_byteenable,
	input  wire        h2f_write,

	input  wire        LPDDR4B_REFCLK_p,
	output wire        LPDDR4B_CS_n,
	output wire  [5:0] LPDDR4B_CA,
	output wire        LPDDR4B_CK,
	output wire        LPDDR4B_CK_n,
	output wire        LPDDR4B_CKE,
	inout  wire  [3:0] LPDDR4B_DM,
	inout  wire [31:0] LPDDR4B_DQ,
	inout  wire  [3:0] LPDDR4B_DQS,
	inout  wire  [3:0] LPDDR4B_DQS_n,
	output wire        LPDDR4B_RESET_n,
	input  wire        LPDDR4B_RZQ
);

localparam [31:0] MAGIC   = 32'h4C503442;   // "LP4B"
localparam [31:0] VERSION = 32'd2;

/////////////////////////  The EMIF  /////////////////////////////////////////

wire        rst_tm;        // clk_br, from ninit_done
wire        rst_emif;      // clk_axi, from ninit_done | ~axi_locked
de25_rst_sync tm_rst  (.clk(clk_br),  .src(ninit_done),               .q(rst_tm));
de25_rst_sync emif_rst(.clk(clk_axi), .src(ninit_done | ~axi_locked), .q(rst_emif));

wire        ctrl_ready;    // the EMIF's s0_axi4_reset_n: high once the AXI4 port may be used
reg         aw_v, w_v, ar_v;
reg  [29:0] aw_a, ar_a;
reg   [7:0] aw_l, ar_l;
wire        e_awready, e_wready, e_arready, e_bvalid, e_rvalid, rlast;
wire  [1:0] bresp, rresp;
wire [255:0] rdata_axi;
wire [255:0] wdata_axi;
wire        wlast;

// The AXI4 port's owner: the test, or (sel_b) ddr_axi4. Each sees the readys and valids only while it owns it.
reg         sel_b = 1'b0;
wire        awready = e_awready & ~sel_b, wready = e_wready & ~sel_b, arready = e_arready & ~sel_b;
wire        bvalid  = e_bvalid & ~sel_b,  rvalid = e_rvalid & ~sel_b;
wire [39:0] b_awaddr, b_araddr;
wire  [7:0] b_awlen, b_arlen;
wire        b_awvalid, b_wvalid, b_wlast, b_bready, b_arvalid, b_rready;
wire [255:0] b_wdata;
wire [31:0] b_wstrb;

wire        lt_arvalid, lt_arready, lt_rvalid, lt_rready;
wire [31:0] lt_rdata;
wire  [1:0] lt_rresp;

de25_emif_b emif_b
(
	.s0_axi4_clock_in(clk_axi),
	.core_init_n(~rst_emif),
	.s0_axi4_reset_n(ctrl_ready),
	.s0_axi4_awaddr(sel_b ? b_awaddr[29:0] : aw_a),
	.s0_axi4_awburst(2'b01),
	.s0_axi4_awid(7'd0),
	.s0_axi4_awlen(sel_b ? b_awlen : aw_l),
	.s0_axi4_awlock(1'b0),
	.s0_axi4_awqos(4'd0),
	.s0_axi4_awsize(3'd5),
	.s0_axi4_awvalid(sel_b ? b_awvalid : aw_v),
	.s0_axi4_awuser(14'd0),
	.s0_axi4_awprot(3'd0),
	.s0_axi4_awready(e_awready),
	.s0_axi4_araddr(sel_b ? b_araddr[29:0] : ar_a),
	.s0_axi4_arburst(2'b01),
	.s0_axi4_arid(7'd0),
	.s0_axi4_arlen(sel_b ? b_arlen : ar_l),
	.s0_axi4_arlock(1'b0),
	.s0_axi4_arqos(4'd0),
	.s0_axi4_arsize(3'd5),
	.s0_axi4_arvalid(sel_b ? b_arvalid : ar_v),
	.s0_axi4_aruser(14'd0),
	.s0_axi4_arprot(3'd0),
	.s0_axi4_arready(e_arready),
	.s0_axi4_wdata(sel_b ? b_wdata : wdata_axi),
	.s0_axi4_wstrb(sel_b ? b_wstrb : {32{1'b1}}),
	.s0_axi4_wlast(sel_b ? b_wlast : wlast),
	.s0_axi4_wvalid(sel_b ? b_wvalid : w_v),
	.s0_axi4_wready(e_wready),
	.s0_axi4_bready(sel_b ? b_bready : 1'b1),
	.s0_axi4_bid(),
	.s0_axi4_bresp(bresp),
	.s0_axi4_bvalid(e_bvalid),
	.s0_axi4_rready(sel_b ? b_rready : 1'b1),
	.s0_axi4_rdata(rdata_axi),
	.s0_axi4_rid(),
	.s0_axi4_rlast(rlast),
	.s0_axi4_rresp(rresp),
	.s0_axi4_rvalid(e_rvalid),
	.s0_axi4lite_clock(clk_br),
	.s0_axi4lite_reset_n(~rst_tm),
	.s0_axi4lite_awaddr(27'd0),
	.s0_axi4lite_awprot(3'd0),
	.s0_axi4lite_awvalid(1'b0),
	.s0_axi4lite_awready(),
	.s0_axi4lite_araddr(27'h5000400),
	.s0_axi4lite_arprot(3'd0),
	.s0_axi4lite_arvalid(lt_arvalid),
	.s0_axi4lite_arready(lt_arready),
	.s0_axi4lite_wdata(32'd0),
	.s0_axi4lite_wstrb(4'd0),
	.s0_axi4lite_wvalid(1'b0),
	.s0_axi4lite_wready(),
	.s0_axi4lite_bready(1'b0),
	.s0_axi4lite_bresp(),
	.s0_axi4lite_bvalid(),
	.s0_axi4lite_rready(lt_rready),
	.s0_axi4lite_rdata(lt_rdata),
	.s0_axi4lite_rresp(lt_rresp),
	.s0_axi4lite_rvalid(lt_rvalid),
	.mem_0_cs(LPDDR4B_CS_n),
	.mem_0_ca(LPDDR4B_CA),
	.mem_0_cke(LPDDR4B_CKE),
	.mem_0_dq(LPDDR4B_DQ),
	.mem_0_dqs_t(LPDDR4B_DQS),
	.mem_0_dqs_c(LPDDR4B_DQS_n),
	.mem_0_dmi(LPDDR4B_DM),
	.mem_0_ck_t(LPDDR4B_CK),
	.mem_0_ck_c(LPDDR4B_CK_n),
	.mem_0_reset_n(LPDDR4B_RESET_n),
	.oct_rzqin_0(LPDDR4B_RZQ),
	.ref_clk(LPDDR4B_REFCLK_p)
);

/////////////////////////  The calibration timer (clk_br)  ///////////////////

reg         ready_lwx = 1'b0;      // clk_axi: ctrl_ready, registered for its crossing
always @(posedge clk_axi) ready_lwx <= ctrl_ready & ~rst_emif;
wire        ready_s;
lw_sync #(.W(1)) ready_sync(.clk(clk_br), .d(ready_lwx), .q(ready_s));

reg  [31:0] tm = 32'd0, t_ready = 32'd0, t_cal = 32'd0, st_word = 32'd0;
reg         got_ready = 1'b0, got_cal = 1'b0, st_seen = 1'b0;
reg   [1:0] st_resp = 2'd0;
reg   [1:0] ls = 2'd0;             // the status poll: 0 wait, 1 address, 2 data
reg   [4:0] lwait = 5'd0;

assign lt_arvalid = (ls == 2'd1);
assign lt_rready  = (ls == 2'd2);

always @(posedge clk_br) begin
	if (rst_tm) begin
		tm <= 32'd0; t_ready <= 32'd0; t_cal <= 32'd0; st_word <= 32'd0;
		got_ready <= 1'b0; got_cal <= 1'b0; st_seen <= 1'b0; st_resp <= 2'd0; ls <= 2'd0; lwait <= 5'd0;
	end
	else begin
		if (~&tm) tm <= tm + 1'd1;
		if (ready_s & ~got_ready) begin got_ready <= 1'b1; t_ready <= tm; end
		case (ls)
			2'd0: begin lwait <= lwait + 1'd1; if (&lwait) ls <= 2'd1; end
			2'd1: if (lt_arready) ls <= 2'd2;
			default: if (lt_rvalid) begin
				ls <= 2'd0; st_word <= lt_rdata; st_resp <= lt_rresp; st_seen <= 1'b1;
				if (lt_rdata[0] & ~got_cal) begin got_cal <= 1'b1; t_cal <= tm; end
			end
		endcase
	end
end

/////////////////////////  The memory test (clk_axi)  ////////////////////////

function automatic [255:0] pat(input [24:0] beat, input [1:0] s);
	integer k;
	reg [31:0] x;
	reg [255:0] p;
	begin
		for (k = 0; k < 8; k = k + 1) begin
			x = {k[2:0], 4'd0, beat};
			p[k*32 +: 32] = x ^ (x << 11) ^ {32{s[0]}} ^ (s[1] ? 32'hAAAA5555 : 32'd0);
		end
		pat = p;
	end
endfunction

localparam [2:0] P_IDLE = 3'd0, P_WSEQ = 3'd1, P_WDRAIN = 3'd2, P_RSEQ = 3'd3, P_RRND = 3'd4, P_WRND = 3'd5;
localparam BB = BEAT_BITS - 7;               // bursts of 128 beats (4 KiB)
localparam [BB-1:0] LAST_BURST = {BB{1'b1}};

wire        stop_s, bridge_s;
wire        rst_bist;
de25_rst_sync bist_rst(.clk(clk_axi), .src(rst_emif | ~ctrl_ready), .q(rst_bist));

reg   [2:0] ph = P_IDLE;
reg  [31:0] passes = 32'd0, cyc = 32'd0;
reg [BB-1:0] w_burst = {BB{1'b0}}, ar_burst = {BB{1'b0}};
reg   [6:0] w_beat = 7'd0;
reg   [7:0] b_out = 8'd0;          // write bursts sent and not yet answered
reg   [2:0] r_out = 3'd0;          // read bursts sent and not yet complete
reg         ar_all = 1'b0, r_first = 1'b0, op_busy = 1'b0;
reg [BEAT_BITS-1:0] r_cnt = {BEAT_BITS{1'b0}};   // the sequential read's beat counter
reg  [24:0] lfsr = 25'h0ABCDEF;    // x^25 + x^22 + 1: the random phases' beat address
reg [RND_BITS-1:0] n_rnd = {RND_BITS{1'b0}};
reg  [15:0] lat = 16'd0;
reg  [31:0] w_cycles = 32'd0, r_cycles = 32'd0, rr_acc = 32'd0, rr_sum = 32'd0, rw_acc = 32'd0, rw_sum = 32'd0;
reg  [15:0] rr_min = 16'hFFFF, rr_max = 16'd0, rw_min = 16'hFFFF, rw_max = 16'd0, r_first_lat = 16'd0;
reg         resp_err = 1'b0;

wire        aw_fire = aw_v & awready;
wire        w_fire  = w_v & wready;
wire        ar_fire = ar_v & arready;
wire        r_end   = rvalid & rlast;
wire  [2:0] r_out_n = r_out + {2'd0, ar_fire} - {2'd0, r_end};
wire [24:0] lfsr_n  = {lfsr[23:0], lfsr[24] ^ lfsr[21]};
wire  [1:0] seed    = passes[1:0];
// each zero-extended to the device's 25 beat-address bits
wire [24:0] rnd_beat = lfsr[BEAT_BITS-1:0];
wire [24:0] seq_beat = {w_burst, w_beat};
wire [24:0] rd_beat  = r_cnt;
wire [24:0] w_next   = {w_burst + 1'd1, 7'd0};
wire [24:0] ar_next  = {ar_burst + 1'd1, 7'd0};

assign wdata_axi = pat((ph == P_WRND) ? rnd_beat : seq_beat, seed);
assign wlast     = (ph == P_WRND) | (&w_beat);

always @(posedge clk_axi) begin
	if (rst_bist) begin
		ph <= P_IDLE; passes <= 32'd0; cyc <= 32'd0; w_burst <= {BB{1'b0}}; ar_burst <= {BB{1'b0}}; w_beat <= 7'd0;
		b_out <= 8'd0; r_out <= 3'd0; ar_all <= 1'b0; r_first <= 1'b0; op_busy <= 1'b0; r_cnt <= {BEAT_BITS{1'b0}};
		lfsr <= 25'h0ABCDEF; n_rnd <= {RND_BITS{1'b0}}; lat <= 16'd0;
		w_cycles <= 32'd0; r_cycles <= 32'd0; rr_acc <= 32'd0; rr_sum <= 32'd0; rw_acc <= 32'd0; rw_sum <= 32'd0;
		rr_min <= 16'hFFFF; rr_max <= 16'd0; rw_min <= 16'hFFFF; rw_max <= 16'd0; r_first_lat <= 16'd0;
		resp_err <= 1'b0;
		aw_v <= 1'b0; w_v <= 1'b0; ar_v <= 1'b0; aw_a <= 30'd0; ar_a <= 30'd0; aw_l <= 8'd0; ar_l <= 8'd0;
	end
	else begin
		cyc   <= cyc + 1'd1;
		b_out <= b_out + {7'd0, aw_fire} - {7'd0, bvalid};
		r_out <= r_out_n;
		if (~&lat) lat <= lat + 1'd1;
		if ((bvalid && bresp != 2'd0) || (rvalid && rresp != 2'd0)) resp_err <= 1'b1;

		case (ph)
			P_IDLE: if (!stop_s && !bridge_s && !sel_b) begin
				ph <= P_WSEQ; cyc <= 32'd0;
				w_burst <= {BB{1'b0}}; w_beat <= 7'd0;
				aw_v <= 1'b1; aw_a <= 30'd0; aw_l <= 8'd127;
			end

			// one burst at a time: the address, then its 128 beats; the responses are counted
			P_WSEQ: begin
				if (aw_fire) begin aw_v <= 1'b0; w_v <= 1'b1; end
				if (w_fire) begin
					w_beat <= w_beat + 1'd1;
					if (&w_beat) begin
						w_v <= 1'b0;
						if (w_burst == LAST_BURST) ph <= P_WDRAIN;
						else begin
							w_burst <= w_burst + 1'd1;
							aw_v <= 1'b1; aw_a <= {w_next, 5'd0};
						end
					end
				end
			end

			P_WDRAIN: if (b_out == 8'd0) begin
				w_cycles <= cyc;
				ph <= P_RSEQ; cyc <= 32'd0;
				ar_burst <= {BB{1'b0}}; ar_all <= 1'b0; r_cnt <= {BEAT_BITS{1'b0}}; r_first <= 1'b1;
				ar_v <= 1'b1; ar_a <= 30'd0; ar_l <= 8'd127;
			end

			// up to four bursts outstanding; one ID, so the data returns in order
			P_RSEQ: begin
				if (ar_fire) begin
					if (ar_burst == LAST_BURST) begin ar_all <= 1'b1; ar_v <= 1'b0; end
					else begin
						ar_burst <= ar_burst + 1'd1;
						ar_a <= {ar_next, 5'd0};
						ar_v <= (r_out_n < 3'd4);
					end
				end
				else if (!ar_v && !ar_all && r_out < 3'd4) ar_v <= 1'b1;
				if (rvalid) begin
					r_cnt <= r_cnt + 1'd1;
					if (r_first) begin r_first <= 1'b0; r_first_lat <= cyc[15:0]; end
				end
				if (ar_all && r_out == 3'd0) begin
					r_cycles <= cyc;
					ph <= P_RRND; n_rnd <= {RND_BITS{1'b0}}; op_busy <= 1'b0; rr_acc <= 32'd0;
				end
			end

			P_RRND: begin
				if (!op_busy) begin
					op_busy <= 1'b1; lat <= 16'd0;
					ar_v <= 1'b1; ar_a <= {rnd_beat, 5'd0}; ar_l <= 8'd0;
				end
				else begin
					if (ar_fire) ar_v <= 1'b0;
					if (rvalid) begin
						op_busy <= 1'b0; lfsr <= lfsr_n; n_rnd <= n_rnd + 1'd1;
						rr_acc <= rr_acc + {16'd0, lat};
						if (lat < rr_min) rr_min <= lat;
						if (lat > rr_max) rr_max <= lat;
						if (&n_rnd) begin
							rr_sum <= rr_acc + {16'd0, lat};
							ph <= P_WRND; rw_acc <= 32'd0;
						end
					end
				end
			end

			P_WRND: begin
				if (!op_busy) begin
					op_busy <= 1'b1; lat <= 16'd0;
					aw_v <= 1'b1; aw_a <= {rnd_beat, 5'd0}; aw_l <= 8'd0;
				end
				else begin
					if (aw_fire) begin aw_v <= 1'b0; w_v <= 1'b1; end
					if (w_fire) w_v <= 1'b0;
					if (bvalid) begin
						op_busy <= 1'b0; lfsr <= lfsr_n; n_rnd <= n_rnd + 1'd1;
						rw_acc <= rw_acc + {16'd0, lat};
						if (lat < rw_min) rw_min <= lat;
						if (lat > rw_max) rw_max <= lat;
						if (&n_rnd) begin
							rw_sum <= rw_acc + {16'd0, lat};
							ph <= P_IDLE; passes <= passes + 1'd1;
						end
					end
				end
			end

			default: ph <= P_IDLE;
		endcase
	end
end

// the compare, two cycles behind the data: the word and its beat, the difference folded to 32 bits, the counts
reg         c1_v = 1'b0, c2_v = 1'b0, fail = 1'b0;
reg [255:0] c1_d = 256'd0;
reg  [24:0] c1_beat = 25'd0, c2_beat = 25'd0;
reg   [2:0] c1_ph = 3'd0, c2_ph = 3'd0;
reg  [31:0] c2_f = 32'd0, errs = 32'd0, err_mask = 32'd0, first_err = 32'd0;
wire [255:0] c1_x = c1_d ^ pat(c1_beat, seed);

always @(posedge clk_axi) begin
	if (rst_bist) begin
		c1_v <= 1'b0; c2_v <= 1'b0; fail <= 1'b0; errs <= 32'd0; err_mask <= 32'd0; first_err <= 32'd0;
	end
	else begin
		c1_v <= rvalid; c1_d <= rdata_axi; c1_ph <= ph;
		c1_beat <= (ph == P_RRND) ? rnd_beat : rd_beat;
		c2_v <= c1_v; c2_beat <= c1_beat; c2_ph <= c1_ph;
		c2_f <= c1_x[31:0] | c1_x[63:32] | c1_x[95:64] | c1_x[127:96] | c1_x[159:128] | c1_x[191:160] |
		        c1_x[223:192] | c1_x[255:224];
		if (c2_v && c2_f != 32'd0) begin
			if (~&errs) errs <= errs + 1'd1;
			err_mask <= err_mask | c2_f;
			if (!fail) begin fail <= 1'b1; first_err <= {1'b0, c2_ph, 3'd0, c2_beat}; end
		end
	end
end

/////////////////////////  The bridge's path (clk_axi, clk_br)  /////////////

// ddr_axi4 takes the port while CTRL bit 1 is set and the test is idle, and gives it back once it is idle itself.
wire        b_idle, b_rerr;
wire  [1:0] b_open;
wire [15:0] b_oob;
always @(posedge clk_axi) begin
	if (rst_bist) sel_b <= 1'b0;
	else if (!sel_b) sel_b <= bridge_s & (ph == P_IDLE);
	else if (!bridge_s & b_idle) sel_b <= 1'b0;
end

wire        rst_h2f;               // clk_br: ram2's side of ddr_axi4, reset with the clk_axi side
de25_rst_sync h2f_rst(.clk(clk_br), .src(rst_br | rst_bist), .q(rst_h2f));
// the bridge forwards only while ddr_axi4 owns the port and its ram2 port is open
reg         en_lwx = 1'b0;
always @(posedge clk_axi) en_lwx <= sel_b & bridge_s & b_open[1] & ~rst_bist;
lw_sync #(.W(1)) en_sync(.clk(clk_br), .d(en_lwx), .q(h2f_en));

/* verilator lint_off PINCONNECTEMPTY */
ddr_axi4 #(.DDR_LO(32'h0000_0000), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h0000_0000), .RD_OUT(4), .WR_OUT(4),
           .MAXB(16)) b_axi
(
	.clk(clk_axi),
	.rst(rst_bist),
	.run(sel_b & bridge_s),
	.idle(b_idle),
	.drained(),
	.oob(b_oob),
	.rerr(b_rerr),
	.port_open(b_open),

	.ram1_clk(1'b0), .rst_ram1(1'b1), .ram1_reset_req(1'b0), .ram1_address(29'd0), .ram1_burstcount(8'd0),
	.ram1_waitrequest(), .ram1_readdata(), .ram1_readdatavalid(), .ram1_read(1'b0), .ram1_writedata(64'd0),
	.ram1_byteenable(8'd0), .ram1_write(1'b0),

	.ram2_clk(clk_br),
	.rst_ram2(rst_h2f),
	.ram2_reset_req(1'b0),
	.ram2_address({2'd0, h2f_address}),
	.ram2_burstcount(h2f_burstcount),
	.ram2_waitrequest(h2f_waitrequest),
	.ram2_readdata(h2f_readdata),
	.ram2_readdatavalid(h2f_readdatavalid),
	.ram2_read(h2f_read),
	.ram2_writedata(h2f_writedata),
	.ram2_byteenable(h2f_byteenable),
	.ram2_write(h2f_write),

	.vbuf_reset_req(1'b0), .vbuf_address(28'd0), .vbuf_burstcount(8'd0), .vbuf_waitrequest(), .vbuf_readdata(),
	.vbuf_readdatavalid(), .vbuf_read(1'b0), .vbuf_writedata(128'd0), .vbuf_byteenable(16'd0), .vbuf_write(1'b0),

	.m_awid(), .m_awaddr(b_awaddr), .m_awlen(b_awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(),
	.m_awprot(), .m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(b_awvalid), .m_awready(e_awready & sel_b),
	.m_wdata(b_wdata), .m_wstrb(b_wstrb), .m_wlast(b_wlast), .m_wuser(), .m_wvalid(b_wvalid),
	.m_wready(e_wready & sel_b),
	.m_bid(5'd0), .m_bresp(bresp), .m_bvalid(e_bvalid & sel_b), .m_bready(b_bready),
	.m_arid(), .m_araddr(b_araddr), .m_arlen(b_arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(),
	.m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(b_arvalid), .m_arready(e_arready & sel_b),
	.m_rid(5'd0), .m_rdata(rdata_axi), .m_rresp(rresp), .m_rlast(rlast), .m_rvalid(e_rvalid & sel_b),
	.m_rready(b_rready)
);
/* verilator lint_on PINCONNECTEMPTY */

/////////////////////////  The page (clk_lw)  ////////////////////////////////

reg   [1:0] ctrl_lwx = 2'd0;       // CTRL: bit 0 the test stops at the end of its pass, bit 1 the bridge's path
lw_sync #(.W(2)) ctrl_sync(.clk(clk_axi), .d(ctrl_lwx), .q({bridge_s, stop_s}));

always @(posedge clk_lw) begin
	if (rst_lw) ctrl_lwx <= 2'd0;
	else if (write && waddr[11:7] == 5'd0 && waddr[6:2] == 5'd17) ctrl_lwx <= wdata[1:0];
end

wire [31:0] bist_flags = {r_first_lat, 5'd0, b_open[1], b_rerr, b_idle, 1'b0, ph, sel_b, resp_err, fail, ~rst_bist};
wire [351:0] bw;
lw_xfer #(.W(352)) x_bist
(
	.s_clk(clk_axi), .s_go(1'b1), .s_busy(),
	.s_d({rw_sum, rw_max, rw_min, rr_sum, rr_max, rr_min, r_cycles, w_cycles, err_mask, first_err, errs, passes,
	      bist_flags}),
	.d_clk(clk_lw), .d_q(bw), .d_v()
);
wire [103:0] tw;
lw_xfer #(.W(104)) x_cal
(
	.s_clk(clk_br), .s_go(1'b1), .s_busy(),
	.s_d({3'd0, st_resp, st_seen, got_cal, got_ready, st_word, t_cal, t_ready}),
	.d_clk(clk_lw), .d_q(tw), .d_v()
);

always @(*) begin
	rdata = 32'd0;
	if (raddr[11:7] == 5'd0) case (raddr[6:2])
		5'd0:  rdata = MAGIC;
		5'd1:  rdata = VERSION;
		5'd2:  rdata = {24'd0, tw[103:96]};   // {status resp 4:3, status seen, calibrated, ready}
		5'd3:  rdata = tw[31:0];              // T_READY, clk_br cycles
		5'd4:  rdata = tw[63:32];             // T_CAL, clk_br cycles
		5'd5:  rdata = tw[95:64];             // the EMIF's status word, as last read
		5'd6:  rdata = bw[31:0];              // {first read latency, 5'd0, B: ram2 open, rerr, idle, 0, phase,
		                                      //  B owns the port, response error, failed, running}
		5'd7:  rdata = bw[63:32];             // passes completed
		5'd8:  rdata = bw[95:64];             // beats that differed
		5'd9:  rdata = bw[127:96];            // the first: {0, phase, 3'd0, beat}
		5'd10: rdata = bw[159:128];           // the differing bits of all, OR-ed over the beat's 8 words
		5'd11: rdata = bw[191:160];           // the sequential write's clk_axi cycles
		5'd12: rdata = bw[223:192];           // the sequential read's
		5'd13: rdata = bw[255:224];           // random read latency {max, min}
		5'd14: rdata = bw[287:256];           // and the sum of the last pass's 65536
		5'd15: rdata = bw[319:288];           // random write latency {max, min}
		5'd16: rdata = bw[351:320];           // and the sum
		5'd17: rdata = {30'd0, ctrl_lwx};     // CTRL
		default: ;
	endcase
end

endmodule

`default_nettype wire
