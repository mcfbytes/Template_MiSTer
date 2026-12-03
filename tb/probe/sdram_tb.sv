// SPDX-License-Identifier: GPL-3.0-or-later
// PROBE 1's controller bench (tb/probe/run.sh): sdram_tester against two sdram_model chips on the DE25's wiring
// (chip 0 on nCS low, chip 1 on nCS high), the pins delayed by TCO, the SDRAM clock PHASE_NS after the controller's.
// The case is a plusarg (+case=NAME); the model's faults are macros of the build. One verdict line:
// "PROBE SD <case>: PASS" or "... FAIL (<why>)".
`timescale 1ns/1ps
`ifndef TRCD_NS
`define TRCD_NS 17.0
`endif
`ifndef STUCK_MASK
`define STUCK_MASK 16'h0000
`endif
`ifndef ALIAS_COL
`define ALIAS_COL -1
`endif
module sdram_tb;

real PERIOD = 10.0, PHASE_NS = 2.5, TCO = 1.0;
reg clk = 0, clk_sdr = 0;
always #(PERIOD / 2) clk = ~clk;
initial begin
	if ($value$plusargs("phase=%f", PHASE_NS)) ;
	#(PHASE_NS);
	forever #(PERIOD / 2) clk_sdr = ~clk_sdr;
end

reg         rst = 1, start = 0;
reg   [2:0] t_cl = 3;
reg   [3:0] t_rcd = 2, t_rp = 2, t_ras = 4, t_wr = 2, t_rfc = 6, rd_extra = 1, bl = 8;
reg  [25:0] wa_start = 26'h1FFFF00;
reg  [26:0] n_words = 27'd512;
reg   [6:0] pat_mask = 7'h7F;
reg   [7:0] passes = 0;
reg         emrs_en = 1;
wire        busy, done;
wire  [2:0] cur_pat, n_first;
wire [31:0] err_all, err_c0, err_c1, words_wr, words_rd, refreshes, run_cycles;
wire [111:0] err_pat;
wire [15:0] dq_fail;
wire [255:0] first_err;
wire        cke, dqml, dqmh, ncs, nras, ncas, nwe;
wire [12:0] a;
wire  [1:0] ba;
wire [15:0] dq_c;   // the controller's pins
wire [15:0] dq_m;   // the chips' pins

sdram_tester #(.INIT_CYC(40), .REFI_DEF(780)) dut
(
	.clk(clk), .rst(rst), .start(start),
	.t_cl(t_cl), .t_rcd(t_rcd), .t_rp(t_rp), .t_ras(t_ras), .t_wr(t_wr), .t_rfc(t_rfc), .t_mrd(4'd3),
	.rd_extra(rd_extra), .bl(bl), .refi(16'd200), .emrs_en(emrs_en), .emrs_val(13'h0021),
	.wa_start(wa_start), .n_words(n_words), .pat_mask(pat_mask), .passes(passes), .seed(32'h1234_5678),
	.busy(busy), .done(done), .cur_pat(cur_pat), .err_all(err_all), .err_c0(err_c0), .err_c1(err_c1),
	.err_pat(err_pat), .dq_fail(dq_fail), .first_err(first_err), .n_first(n_first), .words_wr(words_wr),
	.words_rd(words_rd), .refreshes(refreshes), .run_cycles(run_cycles),
	.SDRAM_CKE(cke), .SDRAM_A(a), .SDRAM_BA(ba), .SDRAM_DQ(dq_c), .SDRAM_DQML(dqml), .SDRAM_DQMH(dqmh),
	.SDRAM_nCS(ncs), .SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_nWE(nwe)
);

// the board: TCO on every controller output, the read data straight back
wire        cke_d, ncs_d, nras_d, ncas_d, nwe_d, dqml_d, dqmh_d;
wire [12:0] a_d;
wire  [1:0] ba_d;
assign #(TCO) {cke_d, ncs_d, nras_d, ncas_d, nwe_d, dqml_d, dqmh_d, a_d, ba_d} = {cke, ncs, nras, ncas, nwe, dqml, dqmh, a, ba};
wire        oe_d;
wire [15:0] o_d;
assign #(TCO) oe_d = dut.dq_oe;
assign #(TCO) o_d = dut.dq_o;
assign dq_m = oe_d ? o_d : 16'hzzzz;
assign dq_c = dut.dq_oe ? 16'hzzzz : dq_m;

sdram_model #(.TRCD_NS(`TRCD_NS), .STUCK_MASK(`STUCK_MASK), .STUCK_VAL(`STUCK_MASK), .ALIAS_COL(`ALIAS_COL)) chip0
	(.clk(clk_sdr), .cke(cke_d), .cs_n(ncs_d), .ras_n(nras_d), .cas_n(ncas_d), .we_n(nwe_d), .ba(ba_d), .a(a_d),
	 .dq(dq_m), .dqml(dqml_d), .dqmh(dqmh_d));
sdram_model #(.TRCD_NS(`TRCD_NS), .STUCK_MASK(`STUCK_MASK), .STUCK_VAL(`STUCK_MASK), .ALIAS_COL(`ALIAS_COL)) chip1
	(.clk(clk_sdr), .cke(cke_d), .cs_n(~ncs_d), .ras_n(nras_d), .cas_n(ncas_d), .we_n(nwe_d), .ba(ba_d), .a(a_d),
	 .dq(dq_m), .dqml(dqml_d), .dqmh(dqmh_d));

reg [8*16-1:0] cs = "clean";
integer fails = 0;
reg [8*80-1:0] why = "";
task fail(input [8*80-1:0] w); begin if (fails == 0) why = w; fails = fails + 1; $display("  check failed: %0s", w); end endtask

task run_once;
	integer guard;
	begin
		@(posedge clk) start <= 1;
		@(posedge clk) start <= 0;
		guard = 0;
		while (!done && guard < 4000000) begin @(posedge clk); guard = guard + 1; end
		if (!done) fail("no done");
		@(posedge clk);
	end
endtask

integer np;
initial begin
	if (!$value$plusargs("case=%s", cs)) cs = "clean";
	repeat (5) @(posedge clk);
	rst <= 0;
	repeat (5) @(posedge clk);
	if (cs == "clean") begin
		run_once;
		np = 7;
		if (err_all != 0) begin
			fail("errors on a clean run");
			$display("  err_all %0d c0 %0d c1 %0d pat %h dq %h first %h", err_all, err_c0, err_c1, err_pat, dq_fail, first_err);
			$display("  viol %0d %0d", chip0.viol, chip1.viol);
		end
		if (words_wr != np * 512 || words_rd != np * 512) fail("word counts");
		if (chip0.writes != np * 256 || chip1.writes != np * 256) fail("each chip takes half the region's writes");
		if (chip0.viol != 0 || chip1.viol != 0) fail("timing violations");
		if (chip0.cl != 3 || chip0.bl != 8 || chip1.cl != 3 || chip1.bl != 8) fail("mode register");
		if (chip0.emrs !== 13'h0021 || chip1.emrs !== 13'h0021) fail("EMRS");
		if (refreshes < 5 || chip0.refs < 13 || chip1.refs < 13) fail("refreshes");
		if (chip0.ref_gap_max > 2600.0 || chip1.ref_gap_max > 2600.0) fail("refresh gap above refi + a burst");
		$display("  run_cycles %0d refreshes %0d gap %0.1f ns", run_cycles, refreshes, chip0.ref_gap_max);
		// a second run on the same chips: counters restart
		pat_mask <= 7'h10; passes <= 2;
		run_once;
		if (err_all != 0 || words_wr != 2 * 512) fail("second run: LFSR twice");
	end
	else if (cs == "cl2bl1") begin
		t_cl <= 2; bl <= 1; wa_start <= 26'h1FFFFC0; n_words <= 27'd128; emrs_en <= 0;
		run_once;
		if (err_all != 0) fail("errors at CL2 BL1");
		if (chip0.cl != 2 || chip0.bl != 1) fail("mode register CL2 BL1");
		if (chip0.writes != 7 * 64 || chip1.writes != 7 * 64) fail("BL1 writes per chip");
		if (chip0.viol != 0 || chip1.viol != 0) fail("timing violations");
		if (chip0.emrs_n != 0) fail("EMRS written though not asked");
	end
	else if (cs == "bl4") begin
		bl <= 4; t_cl <= 3; n_words <= 27'd256; wa_start <= 26'h1FFFF80;
		run_once;
		if (err_all != 0 || chip0.viol != 0 || chip1.viol != 0) begin
			fail("BL4");
			$display("  err_all %0d pat %h dq %h first %h viol %0d %0d", err_all, err_pat, dq_fail, first_err, chip0.viol, chip1.viol);
		end
	end
	else if (cs == "stuck") begin
		run_once;
		if (err_all == 0) fail("a stuck DQ5 read no errors");
		if (dq_fail != 16'h0020) fail("dq_fail names DQ5 alone");
		if (n_first != 4) fail("four first errors");
		if (first_err[5] !== 1'b1) fail("the first error's got has DQ5 set");
		if (err_c0 == 0 || err_c1 == 0) fail("both chips fail");
	end
	else if (cs == "alias") begin
		run_once;
		if (err_pat[2 * 16 +: 16] == 0) fail("address-low pattern misses an aliased column bit");
	end
	else if (cs == "trcd") begin
		run_once;
		if (chip0.viol == 0) fail("the model saw no tRCD violation");
		if (err_all == 0) fail("tRCD short read no errors");
	end
	else if (cs == "capture") begin
		rd_extra <= 0;
		run_once;
		if (err_all == 0) fail("a capture a cycle early read no errors");
		rd_extra <= 2;
		run_once;
		if (err_all == 0) fail("a capture a cycle late read no errors");
	end
	else begin fail("unknown case"); end
	if (fails == 0) $display("PROBE SD %0s: PASS", cs);
	else $display("PROBE SD %0s: FAIL (%0s)", cs, why);
	$finish;
end
initial begin #200_000_000; $display("PROBE SD %0s: FAIL (timeout)", cs); $finish; end

endmodule
