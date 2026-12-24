// de25_lp4b.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// The fabric-side LPDDR4 (the board's bank B device, 1 GiB), a memory the core has to itself: its EMIF
// (de25_emif_b, de25/ip/make-ip.sh) and a ddr_axi4 on the EMIF's AXI4 port, window bytes [0, 1 GiB), no offset.
//  - ram1 is the core's DDRAM2 port. ram2 is the HPS-to-FPGA bridge's memory port (de25_h2f_ram, clk_br), with
//    CPU = 1. vbuf is the scaler's reads of a framebuffer the core draws there (de25_vbuf_route). ddr_axi4's
//    contract holds for each; a port that is not used has its inputs tied low (ram1: its clock too) and is swept.
//  - The device calibrates after every configuration and its content is then undefined. `ready` (clk_br) is 1
//    while the memory serves: the EMIF's port is usable, its status word (AXI4-Lite 0x05000400, polled) says
//    calibrated, the fabric is released, the master runs and (CPU = 1) the bridge's port is open. Until then every
//    port holds waitrequest. A status read answered with a non-OKAY RRESP is "not calibrated": it sets neither
//    calibrated nor failed.
//  - `fail` (clk_br) is sticky to the next configuration: a status word says failed, a status read waits 2^16
//    clk_br cycles for its ARREADY or RVALID, the EMIF's port is not usable and calibrated 2^TMO clk_br cycles
//    after user mode, the port stops being usable later or the PLL loses lock after it was, the master ran and
//    was then stopped by a fault or a lock loss (dead_lwx), the EMIF keeps a burst (below), or the PLL is given up
//    (pll_dead). `diag` says which. ready is 0 while fail is 1, and the master never runs again in that
//    configuration. ready, core_open and rerr are also 0
//    while the PLL is unlocked (lock_s): clk_axi may then stop, and their clk_axi sources with it.
//  - Calibrated and locked, but the port not usable for 2^RTY clk_br cycles: core_init_n is pulsed, up to 3 times,
//    never after the master ran. It resets the port's fabric side; it does not calibrate again.
//  - The EMIF outlives a reset of the shell (a warm reboot), so its port is never left mid-burst: when rst_ddr
//    rises the master is stopped (run 0), drained (ddr_axi4's `drained`: idle, and every word its ports owe
//    handed over), and only then reset, to start again after rst_ddr. A drain that has not ended after 2^DRN
//    clk_axi cycles sets fail.
//  - t_cal: user mode to the first "calibrated" status word, in 2^16 clk_br cycles, saturating.

`default_nettype none

module de25_lp4b
#(
	parameter TMO = 28,            // fail when not calibrated 2^TMO clk_br cycles after user mode (16..29): 5.4 s
	parameter RTY = TMO - 4,       // the port's wait before a core_init_n pulse, 2^RTY clk_br cycles (8..TMO-2)
	parameter DRN = 20,            // and when a drain has not ended after 2^DRN clk_axi cycles (5..30)
	parameter CPU = 1              // 1: ram2 is the bridge's port; 0: no such port (its inputs tied low)
)
(
	input  wire        clk_br,       // BF23, running from user mode: the status side and the EMIF's AXI4-Lite port
	input  wire        ninit_done,   // high until user mode
	input  wire        rst_br,       // clk_br: the shell's reset, a register (the bridge port's side of ddr_axi4)
	input  wire        clk_axi,      // the EMIF's user clock (clk_ddr_f), running from user mode
	input  wire        axi_locked,   // its PLL's lock
	input  wire        pll_dead,     // clk_br: that PLL will not lock in this configuration
	input  wire        rst_ddr,      // clk_axi: the shell's DDR reset (high until the fabric is released)

	output wire        ready,        // clk_br
	output reg         fail = 1'b0,  // clk_br
	output wire        rerr,         // clk_br: a bus error of the master since user mode or the EMIF's last reset
	output wire [15:0] t_cal,        // clk_br
	output wire        core_open,    // clk_br: ram1's port is open
	output wire [12:0] diag,         // clk_br: CRAM_STAT 15:3 (de25_map.vh), readable with clk_axi stopped

	// ram1: the core's DDRAM2 port
	input  wire        ram1_clk,
	input  wire        rst_ram1,
	input  wire        ram1_reset_req,
	input  wire [28:0] ram1_address,
	input  wire  [7:0] ram1_burstcount,
	output wire        ram1_waitrequest,
	output wire [63:0] ram1_readdata,
	output wire        ram1_readdatavalid,
	input  wire        ram1_read,
	input  wire [63:0] ram1_writedata,
	input  wire  [7:0] ram1_byteenable,
	input  wire        ram1_write,

	// ram2: the bridge's memory port (de25_h2f_ram), on clk_br
	input  wire [26:0] h2f_address,
	input  wire  [7:0] h2f_burstcount,
	output wire        h2f_waitrequest,
	output wire [63:0] h2f_readdata,
	output wire        h2f_readdatavalid,
	input  wire        h2f_read,
	input  wire [63:0] h2f_writedata,
	input  wire  [7:0] h2f_byteenable,
	input  wire        h2f_write,

	// vbuf: the scaler's reads, on clk_axi
	input  wire        vbuf_reset_req,
	input  wire [27:0] vbuf_address,
	input  wire  [7:0] vbuf_burstcount,
	output wire        vbuf_waitrequest,
	output wire [127:0] vbuf_readdata,
	output wire        vbuf_readdatavalid,
	input  wire        vbuf_read,
	output wire        vbuf_ok,      // clk_axi: the master is out of reset (de25_vbuf_route's b_ok)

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

/////////////////////////  The EMIF  /////////////////////////////////////////

wire        rst_tm;        // clk_br, from ninit_done
wire        rst_emif;      // clk_axi, from ninit_done | ~axi_locked, or a core_init_n pulse
reg         einit = 1'b0;  // clk_br: that pulse
de25_rst_sync tm_rst  (.clk(clk_br),  .src(ninit_done),               .q(rst_tm));
de25_rst_sync emif_rst(.clk(clk_axi), .src(ninit_done | ~axi_locked | einit), .q(rst_emif));

wire        ctrl_ready;    // the EMIF's s0_axi4_reset_n: high once the AXI4 port may be used
wire [39:0] b_awaddr, b_araddr;
wire  [7:0] b_awlen, b_arlen;
wire        b_awvalid, b_awready, b_wvalid, b_wready, b_wlast, b_bvalid, b_bready;
wire        b_arvalid, b_arready, b_rvalid, b_rready, b_rlast;
wire [255:0] b_wdata, b_rdata;
wire [31:0] b_wstrb;
wire  [1:0] b_bresp, b_rresp;
wire  [6:0] b_bid, b_rid;
`ifdef MISTER_DE25_DDRAM2_LL
wire        b_awid1, b_arid1;          // the AXI ID: 1 the core's master, when there are two
wire [13:0] b_aw14, b_ar14;            // AxUSER; bit 0: auto-precharge
`ifdef MISTER_DE25_DDRAM2_CPU
`define DE25_LP4B_JOIN
`elsif MISTER_DE25_DDRAM2_FB
`define DE25_LP4B_JOIN
`endif
`ifdef DE25_LP4B_JOIN
localparam [4:0] LL_ID = 5'd1;
`else
localparam [4:0] LL_ID = 5'd0;
`endif
`endif

wire        lt_arvalid, lt_arready, lt_rvalid, lt_rready;
wire [31:0] lt_rdata;
wire  [1:0] lt_rresp;

// TMO 16..29 as documented (tcal_w's zero extension breaks above 30); DRN 5..30 (B_HOLD and the drain's floor
// use bn[4], which the timeout bit must lie above)
generate
	if (TMO < 16 || TMO > 29 || DRN < 5 || DRN > 30 || RTY < 8 || RTY > TMO - 2)
		begin : g_bad de25_lp4b_bad_parameters param_guard(); end
endgenerate

/* verilator lint_off PINCONNECTEMPTY */
de25_emif_b emif_b
(
	.s0_axi4_clock_in(clk_axi),
	.core_init_n(~rst_emif),
	.s0_axi4_reset_n(ctrl_ready),
	.s0_axi4_awaddr(b_awaddr[29:0]),
	.s0_axi4_awburst(2'b01),
`ifdef MISTER_DE25_DDRAM2_LL
	.s0_axi4_awid({6'd0, b_awid1}),
`else
	.s0_axi4_awid(7'd0),
`endif
	.s0_axi4_awlen(b_awlen),
	.s0_axi4_awlock(1'b0),
	.s0_axi4_awqos(4'd0),
	.s0_axi4_awsize(3'd5),
	.s0_axi4_awvalid(b_awvalid),
`ifdef MISTER_DE25_DDRAM2_LL
	.s0_axi4_awuser(b_aw14),
`else
	.s0_axi4_awuser(14'd0),
`endif
	.s0_axi4_awprot(3'd0),
	.s0_axi4_awready(b_awready),
	.s0_axi4_araddr(b_araddr[29:0]),
	.s0_axi4_arburst(2'b01),
`ifdef MISTER_DE25_DDRAM2_LL
	.s0_axi4_arid({6'd0, b_arid1}),
`else
	.s0_axi4_arid(7'd0),
`endif
	.s0_axi4_arlen(b_arlen),
	.s0_axi4_arlock(1'b0),
	.s0_axi4_arqos(4'd0),
	.s0_axi4_arsize(3'd5),
	.s0_axi4_arvalid(b_arvalid),
`ifdef MISTER_DE25_DDRAM2_LL
	.s0_axi4_aruser(b_ar14),
`else
	.s0_axi4_aruser(14'd0),
`endif
	.s0_axi4_arprot(3'd0),
	.s0_axi4_arready(b_arready),
	.s0_axi4_wdata(b_wdata),
	.s0_axi4_wstrb(b_wstrb),
	.s0_axi4_wlast(b_wlast),
	.s0_axi4_wvalid(b_wvalid),
	.s0_axi4_wready(b_wready),
	.s0_axi4_bready(b_bready),
	.s0_axi4_bid(b_bid),
	.s0_axi4_bresp(b_bresp),
	.s0_axi4_bvalid(b_bvalid),
	.s0_axi4_rready(b_rready),
	.s0_axi4_rdata(b_rdata),
	.s0_axi4_rid(b_rid),
	.s0_axi4_rlast(b_rlast),
	.s0_axi4_rresp(b_rresp),
	.s0_axi4_rvalid(b_rvalid),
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
/* verilator lint_on PINCONNECTEMPTY */

/////////////////////////  Status (clk_br)  //////////////////////////////////

reg         ready_lwx = 1'b0;      // clk_axi: ctrl_ready, registered for its crossing
always @(posedge clk_axi) ready_lwx <= ctrl_ready & ~rst_emif;
wire        port_s;                // clk_br: the EMIF's port is usable
lw_sync #(.W(1)) port_sync(.clk(clk_br), .d(ready_lwx), .q(port_s));
// clk_br: the PLL is locked. Its loss is seen at once (the cell's asynchronous assertion), even with clk_axi stopped
wire        unlock_br;
de25_rst_sync lock_rst(.clk(clk_br), .src(~axi_locked), .q(unlock_br));
wire        lock_s = ~unlock_br;

reg         stuck_lwx = 1'b0;      // clk_axi: a drain did not end
wire        stuck_s;
lw_sync #(.W(1)) stuck_sync(.clk(clk_br), .d(stuck_lwx), .q(stuck_s));
reg         dead_lwx = 1'b0;       // clk_axi: the master ran, then a fault or a lock loss stopped it (below)
wire        dead_s;
lw_sync #(.W(1)) dead_sync(.clk(clk_br), .d(dead_lwx), .q(dead_s));

reg [TMO:0] tm = {(TMO+1){1'b0}};  // clk_br cycles since user mode, stopping at 2^TMO
reg  [15:0] tcal_q = 16'd0;
reg         cal_lwx = 1'b0;        // a status word said "calibrated" (sticky)
reg         was_ok = 1'b0;         // the port was usable and calibrated at some time
reg         fail_lwx = 1'b0;       // fail, registered for its crossing
reg   [1:0] ls = 2'd0;             // the status poll: 0 wait, 1 address, 2 data
reg   [4:0] lwait = 5'd0;
reg  [16:0] lto = 17'd0;           // clk_br cycles the poll has waited in 1 or 2 (16 bits and a sticky carry)

reg   [2:0] why = 3'd0;            // the first reason for fail
reg   [1:0] lresp = 2'd0;          // the last status word's response, and whether there was one
reg         lany = 1'b0;
reg         werr = 1'b0;           // a status word said "failed" (sticky)
reg [RTY:0] ic = {(RTY+1){1'b0}};  // the port's wait, then the pulse's 64 cycles
reg   [1:0] n_init = 2'd0;
wire        noport = cal_lwx & lock_s & ~port_s & ~was_ok & ~fail;
wire        wfail  = (ls == 2'd2) & lt_rvalid & (lt_rresp == 2'b00) & lt_rdata[1];
wire  [2:0] why_n  = pll_dead ? 3'd6 : (stuck_s | dead_s) ? 3'd5 : (was_ok & (~port_s | ~lock_s)) ? 3'd3 :
                     (tm[TMO] & ~was_ok) ? 3'd4 : (lto[16] & (ls != 2'd0)) ? 3'd2 : wfail ? 3'd1 : 3'd0;
assign diag       = {1'b0, n_init, why, lany, lresp, werr, cal_lwx, lock_s, port_s};

assign lt_arvalid = (ls == 2'd1);
assign lt_rready  = (ls == 2'd2);
assign t_cal      = tcal_q;
wire [31:0] tcal_w = {{(31-TMO){1'b0}}, tm} >> 16;

always @(posedge clk_br) begin
	if (rst_tm) begin
		tm <= {(TMO+1){1'b0}}; tcal_q <= 16'd0; cal_lwx <= 1'b0; was_ok <= 1'b0; ls <= 2'd0; lwait <= 5'd0; fail <= 1'b0;
		fail_lwx <= 1'b0; lto <= 17'd0; why <= 3'd0; lresp <= 2'd0; lany <= 1'b0; werr <= 1'b0;
		ic <= {(RTY+1){1'b0}}; n_init <= 2'd0; einit <= 1'b0;
	end
	else begin
		if (~tm[TMO]) tm <= tm + 1'd1;
		lto <= (ls == 2'd0) ? 17'd0 : lto + {16'd0, ~lto[16]};
		case (ls)
			2'd0: begin lwait <= lwait + 1'd1; if (&lwait) ls <= 2'd1; end
			2'd1: if (lt_arready) begin ls <= 2'd2; lto <= 17'd0; end
			default: if (lt_rvalid) begin
				ls <= 2'd0; lresp <= lt_rresp; lany <= 1'b1;
				if (lt_rresp == 2'b00) begin
					if (lt_rdata[0] & ~cal_lwx) begin cal_lwx <= 1'b1; tcal_q <= tm[TMO] ? 16'hFFFF : tcal_w[15:0]; end
				end
			end
		endcase
		if (wfail) werr <= 1'b1;
		if (port_s & cal_lwx) was_ok <= 1'b1;
		if (why_n != 3'd0) fail <= 1'b1;
		if (~fail) why <= why_n;
		fail_lwx <= fail;
		if (einit ? ic[6] : ~(noport & n_init != 2'd3)) begin ic <= {(RTY+1){1'b0}}; einit <= 1'b0; end
		else if (~einit & ic[RTY]) begin ic <= {(RTY+1){1'b0}}; einit <= 1'b1; n_init <= n_init + 1'd1; end
		else ic <= ic + 1'd1;
	end
end

/////////////////////////  The master's run and reset (clk_axi)  /////////////

wire        cal_a, fail_a;
lw_sync #(.W(2)) ok_sync(.clk(clk_axi), .d({cal_lwx, fail_lwx}), .q({cal_a, fail_a}));
wire        ok_a = ready_lwx & cal_a & ~fail_a;

localparam [1:0] B_HOLD = 2'd0, B_RUN = 2'd1, B_DRAIN = 2'd2;
reg   [1:0] bs = B_HOLD;
reg         rst_b = 1'b1;          // ddr_axi4's reset: a register, as its contract asks
reg         run_b = 1'b0;
reg [DRN:0] bn = {(DRN+1){1'b0}};
wire        b_drained, b_rerr;
wire  [1:0] b_open;

always @(posedge clk_axi) begin
	if (rst_emif) begin
		bs <= B_HOLD; rst_b <= 1'b1; run_b <= 1'b0; bn <= {(DRN+1){1'b0}}; stuck_lwx <= 1'b0;
	end
	else case (bs)
		// in reset at least 16 cycles, then until the memory serves and the fabric is released; never after dead
		B_HOLD: begin
			rst_b <= 1'b1; run_b <= 1'b0;
			if (~bn[4]) bn <= bn + 1'd1;
			else if (ok_a & ~rst_ddr & ~dead_lwx) begin bs <= B_RUN; rst_b <= 1'b0; bn <= {(DRN+1){1'b0}}; end
		end
		B_RUN: begin
			run_b <= 1'b1;
			if (rst_ddr | ~ok_a) begin bs <= B_DRAIN; run_b <= 1'b0; bn <= {(DRN+1){1'b0}}; end
		end
		// stopped: every burst the EMIF holds ends, then the reset
		default: begin
			run_b <= 1'b0;
			bn <= bn + 1'd1;
			if (bn[DRN]) stuck_lwx <= 1'b1;
			if ((b_drained & bn[4]) | bn[DRN]) begin bs <= B_HOLD; rst_b <= 1'b1; bn <= {(DRN+1){1'b0}}; end
		end
	endcase
end

// A fault (ok_a low with the master out of B_HOLD) or a lock loss (rst_emif, which resets bs without a drain)
// after the master ran is terminal: dead_lwx holds B_HOLD until the next configuration, so B never restarts on
// a timing race. A warm reboot's drain (rst_ddr, ok_a high) is neither, and B starts again after it.
wire        rst_init_a;            // clk_axi, from ninit_done alone: rst_emif never clears ran or dead_lwx
de25_rst_sync init_rst(.clk(clk_axi), .src(ninit_done), .q(rst_init_a));
reg         ran = 1'b0;            // the master has run in this configuration
always @(posedge clk_axi) begin
	if (rst_init_a) begin
		ran <= 1'b0; dead_lwx <= 1'b0;
	end
	else begin
		if (bs == B_RUN) ran <= 1'b1;
		dead_lwx <= dead_lwx | ((ran | (bs == B_RUN)) & (rst_emif | ((bs != B_HOLD) & ~ok_a)));
	end
end

assign vbuf_ok = ~rst_b;

reg         serve_lwx = 1'b0;      // clk_axi: running, and the bridge's port (if there is one) open
reg         rerr_lwx = 1'b0;       // clk_axi: sticky
reg         copen_lwx = 1'b0;      // clk_axi: ram1's port open
always @(posedge clk_axi) begin
	serve_lwx <= (bs == B_RUN) & run_b & (b_open[1] | (CPU == 0)) & ~rst_emif;
	rerr_lwx  <= ~rst_emif & (rerr_lwx | (b_rerr & ~rst_b));
	copen_lwx <= b_open[0] & ~rst_b;
end
wire        serve_s, copen_s, rerr_s;
lw_sync #(.W(3)) serve_sync(.clk(clk_br), .d({copen_lwx, serve_lwx, rerr_lwx}), .q({copen_s, serve_s, rerr_s}));
// these copies freeze if clk_axi stops: each is 0 while the PLL is unlocked
assign ready     = serve_s & ~fail & lock_s;
assign core_open = copen_s & lock_s;
assign rerr      = rerr_s & lock_s;

`ifdef MISTER_DE25_DDRAM2_LL
// The core's port is ddr_ll, alone on the EMIF. With the bridge's port or the scaler's reads built as well,
// ddr_axi4 keeps those and de25_axi_join puts both masters on the EMIF (AXI ID 1 and 0).
wire        l_drained, l_rerr, l_open;
wire [39:0] l_awaddr, l_araddr;
wire  [7:0] l_awlen, l_arlen, l_aruser;
wire        l_awvalid, l_awready, l_wvalid, l_wready, l_wlast, l_bvalid, l_arvalid, l_arready, l_rvalid, l_rready;
wire [255:0] l_wdata;
wire [31:0] l_wstrb;
/* verilator lint_off PINCONNECTEMPTY */
ddr_ll #(.DDR_LO(32'h0000_0000), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h0000_0000), .ID(LL_ID), .MAXB(16)
`ifdef MISTER_DE25_DDRAM2_AP
	, .AP1(1)
`endif
	) b_ll
(
	.c_clk(ram1_clk),
	.c_rst(rst_ram1),
	.c_req(ram1_reset_req),
	.c_address(ram1_address),
	.c_burstcount(ram1_burstcount),
	.c_waitrequest(ram1_waitrequest),
	.c_readdata(ram1_readdata),
	.c_readdatavalid(ram1_readdatavalid),
	.c_read(ram1_read),
	.c_writedata(ram1_writedata),
	.c_byteenable(ram1_byteenable),
	.c_write(ram1_write),
	.clk(clk_axi),
	.rst(rst_b),
	.run(run_b),
	.idle(),
	.drained(l_drained),
	.oob_ev(),
	.rerr(l_rerr),
	.port_open(l_open),
	.m_awid(), .m_awaddr(l_awaddr), .m_awlen(l_awlen), .m_awuser(), .m_awvalid(l_awvalid), .m_awready(l_awready),
	.m_wdata(l_wdata), .m_wstrb(l_wstrb), .m_wlast(l_wlast), .m_wvalid(l_wvalid), .m_wready(l_wready),
	.m_bid(b_bid[4:0]), .m_bresp(b_bresp), .m_bvalid(l_bvalid), .m_bready(),
	.m_arid(), .m_araddr(l_araddr), .m_arlen(l_arlen), .m_aruser(l_aruser), .m_arvalid(l_arvalid), .m_arready(l_arready),
	.m_rid(b_rid[4:0]), .m_rdata(b_rdata), .m_rresp(b_rresp), .m_rlast(b_rlast), .m_rvalid(l_rvalid), .m_rready(l_rready)
);
/* verilator lint_on PINCONNECTEMPTY */
`ifdef DE25_LP4B_JOIN
wire        x_drained, x_rerr;
wire  [1:0] x_open;
wire [39:0] x_awaddr, x_araddr;
wire  [7:0] x_awlen, x_arlen;
wire        x_awvalid, x_awready, x_wvalid, x_wready, x_wlast, x_bvalid, x_arvalid, x_arready, x_rvalid, x_rready;
wire [255:0] x_wdata;
wire [31:0] x_wstrb;
wire  [7:0] j_awuser, j_aruser;
assign b_aw14     = 14'd0;
assign b_ar14     = {6'd0, j_aruser};
assign b_bready   = 1'b1;
assign b_drained  = l_drained & x_drained;
assign b_rerr     = l_rerr | x_rerr;
assign b_open     = {x_open[1], l_open};
de25_axi_join b_join
(
	.clk(clk_axi),
	.rst(rst_b),
	.a_aw({x_awlen, 8'd0, x_awaddr}), .a_awvalid(x_awvalid), .a_awready(x_awready),
	.a_w({x_wlast, x_wstrb, x_wdata}), .a_wvalid(x_wvalid), .a_wready(x_wready), .a_bvalid(x_bvalid),
	.a_ar({x_arlen, 8'd0, x_araddr}), .a_arvalid(x_arvalid), .a_arready(x_arready), .a_rvalid(x_rvalid), .a_rready(x_rready),
	.b_aw({l_awlen, 8'd0, l_awaddr}), .b_awvalid(l_awvalid), .b_awready(l_awready),
	.b_w({l_wlast, l_wstrb, l_wdata}), .b_wvalid(l_wvalid), .b_wready(l_wready), .b_bvalid(l_bvalid),
	.b_ar({l_arlen, l_aruser, l_araddr}), .b_arvalid(l_arvalid), .b_arready(l_arready), .b_rvalid(l_rvalid), .b_rready(l_rready),
	.m_aw({b_awlen, j_awuser, b_awaddr}), .m_awid(b_awid1), .m_awvalid(b_awvalid), .m_awready(b_awready),
	.m_w({b_wlast, b_wstrb, b_wdata}), .m_wvalid(b_wvalid), .m_wready(b_wready), .m_bid(b_bid[0]), .m_bvalid(b_bvalid),
	.m_ar({b_arlen, j_aruser, b_araddr}), .m_arid(b_arid1), .m_arvalid(b_arvalid), .m_arready(b_arready),
	.m_rid(b_rid[0]), .m_rvalid(b_rvalid), .m_rready(b_rready)
);
/* verilator lint_off PINCONNECTEMPTY */
ddr_axi4 #(.DDR_LO(32'h0000_0000), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h0000_0000), .RD_OUT(4), .WR_OUT(4),
           .MAXB(16)) b_axi
(
	.clk(clk_axi),
	.rst(rst_b),
	.run(run_b),
	.idle(),
	.drained(x_drained),
	.oob(),
	.rerr(x_rerr),
	.port_open(x_open),

	.ram1_clk(1'b0),
	.rst_ram1(1'b1),
	.ram1_reset_req(1'b0),
	.ram1_address(29'd0),
	.ram1_burstcount(8'd0),
	.ram1_waitrequest(),
	.ram1_readdata(),
	.ram1_readdatavalid(),
	.ram1_read(1'b0),
	.ram1_writedata(64'd0),
	.ram1_byteenable(8'd0),
	.ram1_write(1'b0),

	.ram2_clk(CPU != 0 ? clk_br : 1'b0),
	.rst_ram2(CPU != 0 ? rst_br : 1'b1),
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

	.vbuf_reset_req(vbuf_reset_req),
	.vbuf_address(vbuf_address),
	.vbuf_burstcount(vbuf_burstcount),
	.vbuf_waitrequest(vbuf_waitrequest),
	.vbuf_readdata(vbuf_readdata),
	.vbuf_readdatavalid(vbuf_readdatavalid),
	.vbuf_read(vbuf_read),
	.vbuf_writedata(128'd0),
	.vbuf_byteenable(16'd0),
	.vbuf_write(1'b0),

	.m_awid(), .m_awaddr(x_awaddr), .m_awlen(x_awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(),
	.m_awprot(), .m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(x_awvalid), .m_awready(x_awready),
	.m_wdata(x_wdata), .m_wstrb(x_wstrb), .m_wlast(x_wlast), .m_wuser(), .m_wvalid(x_wvalid),
	.m_wready(x_wready),
	.m_bid(5'd0), .m_bresp(b_bresp), .m_bvalid(x_bvalid), .m_bready(),
	.m_arid(), .m_araddr(x_araddr), .m_arlen(x_arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(),
	.m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(x_arvalid), .m_arready(x_arready),
	.m_rid(5'd0), .m_rdata(b_rdata), .m_rresp(b_rresp), .m_rlast(b_rlast), .m_rvalid(x_rvalid),
	.m_rready(x_rready)
);
/* verilator lint_on PINCONNECTEMPTY */
`else
assign b_aw14     = 14'd0;
assign b_ar14     = {6'd0, l_aruser};
assign {b_awid1, b_arid1} = 2'b00;
assign {b_awaddr, b_awlen, b_awvalid, l_awready} = {l_awaddr, l_awlen, l_awvalid, b_awready};
assign {b_wdata, b_wstrb, b_wlast, b_wvalid, l_wready} = {l_wdata, l_wstrb, l_wlast, l_wvalid, b_wready};
assign {b_araddr, b_arlen, b_arvalid, l_arready} = {l_araddr, l_arlen, l_arvalid, b_arready};
assign {b_bready, l_bvalid, b_rready, l_rvalid} = {1'b1, b_bvalid, l_rready, b_rvalid};
assign {b_drained, b_rerr, b_open} = {l_drained, l_rerr, 1'b0, l_open};
assign h2f_waitrequest = 1'b1;
assign {h2f_readdata, h2f_readdatavalid} = 65'd0;
assign vbuf_waitrequest = 1'b1;
assign {vbuf_readdata, vbuf_readdatavalid} = 129'd0;
/* verilator lint_off UNUSEDSIGNAL */
wire unused_ll = &{1'b0, rst_br, h2f_address, h2f_burstcount, h2f_read, h2f_writedata, h2f_byteenable, h2f_write,
                   vbuf_reset_req, vbuf_address, vbuf_burstcount, vbuf_read};
/* verilator lint_on UNUSEDSIGNAL */
`endif
`else
/* verilator lint_off PINCONNECTEMPTY */
ddr_axi4 #(.DDR_LO(32'h0000_0000), .DDR_HI(32'h4000_0000), .DDR_OFS(32'h0000_0000), .RD_OUT(4), .WR_OUT(4),
           .MAXB(16)) b_axi
(
	.clk(clk_axi),
	.rst(rst_b),
	.run(run_b),
	.idle(),
	.drained(b_drained),
	.oob(),
	.rerr(b_rerr),
	.port_open(b_open),

	.ram1_clk(ram1_clk),
	.rst_ram1(rst_ram1),
	.ram1_reset_req(ram1_reset_req),
	.ram1_address(ram1_address),
	.ram1_burstcount(ram1_burstcount),
	.ram1_waitrequest(ram1_waitrequest),
	.ram1_readdata(ram1_readdata),
	.ram1_readdatavalid(ram1_readdatavalid),
	.ram1_read(ram1_read),
	.ram1_writedata(ram1_writedata),
	.ram1_byteenable(ram1_byteenable),
	.ram1_write(ram1_write),

	.ram2_clk(CPU != 0 ? clk_br : 1'b0),
	.rst_ram2(CPU != 0 ? rst_br : 1'b1),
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

	.vbuf_reset_req(vbuf_reset_req),
	.vbuf_address(vbuf_address),
	.vbuf_burstcount(vbuf_burstcount),
	.vbuf_waitrequest(vbuf_waitrequest),
	.vbuf_readdata(vbuf_readdata),
	.vbuf_readdatavalid(vbuf_readdatavalid),
	.vbuf_read(vbuf_read),
	.vbuf_writedata(128'd0),
	.vbuf_byteenable(16'd0),
	.vbuf_write(1'b0),

	.m_awid(), .m_awaddr(b_awaddr), .m_awlen(b_awlen), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(),
	.m_awprot(), .m_awqos(), .m_awuser(), .m_awregion(), .m_awvalid(b_awvalid), .m_awready(b_awready),
	.m_wdata(b_wdata), .m_wstrb(b_wstrb), .m_wlast(b_wlast), .m_wuser(), .m_wvalid(b_wvalid),
	.m_wready(b_wready),
	.m_bid(b_bid[4:0]), .m_bresp(b_bresp), .m_bvalid(b_bvalid), .m_bready(b_bready),
	.m_arid(), .m_araddr(b_araddr), .m_arlen(b_arlen), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(),
	.m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(), .m_arvalid(b_arvalid), .m_arready(b_arready),
	.m_rid(b_rid[4:0]), .m_rdata(b_rdata), .m_rresp(b_rresp), .m_rlast(b_rlast), .m_rvalid(b_rvalid),
	.m_rready(b_rready)
);
/* verilator lint_on PINCONNECTEMPTY */
`endif

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, b_awaddr[39:30], b_araddr[39:30], b_bid[6:5], b_rid[6:5]};
/* verilator lint_on UNUSEDSIGNAL */

endmodule

`undef DE25_LP4B_JOIN
`default_nettype wire
