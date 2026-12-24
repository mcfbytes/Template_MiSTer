// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/shared.sh arm S: sys/sd_card.sv between a model of hps_io's sector port and an SPI master that reads and
// writes blocks with CMD17, CMD18, CMD24 and CMD25. Every byte is checked on the side it arrives at, and every output
// goes into a hash per clock that the script compares between the DE10's text (on the altsyncram below) and the DE25's.
// -P WIDE 0/1; +same=1 one clock for both sides, else +hs/+hp the half periods in ps of clk_sys and clk_spi;
// +sh=N clk_spi clocks in half an SCK period
`timescale 1ps/1ps
module sd_card_tb;
parameter WIDE = 0;
localparam AW = WIDE ? 7 : 8, DW = WIDE ? 15 : 7;

integer same = 0, hs = 10000, hp = 10000, sh = 3;
reg     k1 = 0, k2 = 0;
initial begin
	if ($value$plusargs("same=%d", same)) ;
	if ($value$plusargs("hs=%d", hs)) ;
	if ($value$plusargs("hp=%d", hp)) ;
	if ($value$plusargs("sh=%d", sh)) ;
	fork
		forever #(hs) k1 = ~k1;
		forever #(hp) k2 = ~k2;
	join
end
wire clk_sys = k1;
wire clk_spi = (same != 0) ? k1 : k2;

reg         reset = 1, mounted = 0;
wire [31:0] lba;
wire        rd, wr, miso;
reg         ack = 0, bwr = 0;
reg  [AW:0] ba = 0;
reg  [DW:0] bd = 0;
wire [DW:0] bq;
reg         ss = 1, sck = 0, mosi = 1;
sd_card #(.WIDE(WIDE)) dut(.clk_sys(clk_sys), .reset(reset), .sdhc(1'b1), .img_mounted(mounted), .img_size(64'h4000_0000),
	.sd_lba(lba), .sd_rd(rd), .sd_wr(wr), .sd_ack(ack), .sd_buff_addr(ba), .sd_buff_dout(bd), .sd_buff_din(bq),
	.sd_buff_wr(bwr), .clk_spi(clk_spi), .ss(ss), .sck(sck), .mosi(mosi), .miso(miso));

reg [63:0] h1 = 64'hcbf29ce484222325, h2 = 64'hcbf29ce484222325;   // the hashes of the outputs, below
integer errs = 0, nrd = 0, nwr = 0, busy_host = 0;
task automatic say(input [8*60-1:0] m, input integer a, input integer b); begin
	errs = errs + 1;
	if (errs <= 10) $display("FAIL sd_card_tb: %0s: %h, want %h (%0t)", m, a, b, $time);
end endtask
// the disk's byte I of block L, and the byte the card's user writes there
function automatic [7:0] disk(input integer l, input integer i); disk = (i * 7) ^ (i >> 8) ^ (l * 29) ^ 8'h35; endfunction
function automatic [7:0] user(input integer l, input integer i); user = (i * 13) ^ (i >> 7) ^ (l * 71) ^ 8'hC2; endfunction

// the host: one request at a time, as hps_io serves it: ack, 512 bytes, ack low
integer    i, l;
reg        was_wr;
reg [15:0] v;
always begin : host
	@(posedge clk_sys);
	if (rd === 1'b1 || wr === 1'b1) begin
		busy_host = 1;
		was_wr = wr === 1'b1;
		repeat (20) @(posedge clk_sys);
		l = lba;
		ack <= 1;
		repeat (12) @(posedge clk_sys);
		for (i = 0; i < 512; i = i + (WIDE ? 2 : 1)) begin
			ba <= WIDE ? i / 2 : i;
			if (!was_wr) begin
				bd  <= WIDE ? {disk(l, i + 1), disk(l, i)} : disk(l, i);
				bwr <= 1;
				@(posedge clk_sys);
				bwr <= 0;
				@(posedge clk_sys);
			end
			else begin
				repeat (3) @(posedge clk_sys);   // the address settles, the RAM answers one clock later
				v = bq;
				if (WIDE) begin if (v !== {user(l, i + 1), user(l, i)}) say("a word the host read", v, {user(l, i + 1), user(l, i)}); end
				else if (v[7:0] !== user(l, i)) say("a byte the host read", v[7:0], user(l, i));
			end
		end
		repeat (12) @(posedge clk_sys);
		// another drive's data strobes on the shared bus as this ack ends: not this card's
		ack <= 0; bwr <= 1; ba <= 0; bd <= ~bd;
		@(posedge clk_sys); ba <= 1;
		@(posedge clk_sys); bwr <= 0;
		if (was_wr) nwr = nwr + 1; else nrd = nrd + 1;
		repeat (20) @(posedge clk_sys);
		busy_host = 0;
	end
end

// the SPI master, mode 0
reg [7:0] in;
task automatic spi(input [7:0] o); integer k; begin
	for (k = 7; k >= 0; k = k - 1) begin
		mosi <= o[k];
		repeat (sh) @(posedge clk_spi);
		in[k] = miso;
		sck <= 1;
		repeat (sh) @(posedge clk_spi);
		sck <= 0;
	end
end endtask
task automatic cmd(input [5:0] c, input [31:0] a, input [7:0] r1); integer k; begin
	spi(8'hFF);
	spi({2'b01, c}); spi(a[31:24]); spi(a[23:16]); spi(a[15:8]); spi(a[7:0]); spi(8'h01);
	k = 0; spi(8'hFF);
	while (in === 8'hFF && k < 16) begin spi(8'hFF); k = k + 1; end
	if (in !== r1) say("a command's answer", {c, in}, {c, r1});
end endtask
task automatic get(input integer lb); integer k; begin   // a data token and 512 bytes
	k = 0; spi(8'hFF);
	while (in === 8'hFF && k < 20000) begin spi(8'hFF); k = k + 1; end
	if (in !== 8'hFE) say("no data token", in, 8'hFE);
	else for (k = 0; k < 512; k = k + 1) begin
		spi(8'hFF);
		if (in !== disk(lb, k)) say("a byte the card sent", in, disk(lb, k));
	end
end endtask
task automatic put(input [7:0] token, input integer lb); integer k; begin   // a block, its answer, the busy time
	spi(8'hFF); spi(token);
	for (k = 0; k < 512; k = k + 1) spi(user(lb, k));
	spi(8'h12); spi(8'h34);
	spi(8'hFF);
	if (in !== 8'hE5) say("the write's answer", in, 8'hE5);
	k = 0; spi(8'hFF);
	while (in !== 8'hFF && k < 20000) begin spi(8'hFF); k = k + 1; end
	if (in !== 8'hFF) say("busy for ever", in, 8'hFF);
end endtask
task automatic idle; begin                               // the host has served what is asked for
	repeat (200) @(posedge clk_spi);
	while (busy_host != 0 || rd !== 1'b0 || wr !== 1'b0) repeat (100) @(posedge clk_spi);
	repeat (200) @(posedge clk_spi);
end endtask

integer b;
initial begin
	repeat (20) @(posedge clk_sys);
	reset <= 0; mounted <= 1;
	repeat (4) @(posedge clk_sys);
	mounted <= 0;
	repeat (20) @(posedge clk_spi);
	ss <= 0;
	cmd(0, 0, 8'h01);
	cmd(16, 512, 8'h00);
	cmd(17, 32'd1234, 8'h00); get(1234); spi(8'hFF); spi(8'hFF);
	idle;
	// six blocks: the four buffers wrap
	cmd(18, 32'd77, 8'h00);
	for (b = 0; b < 6; b = b + 1) begin get(77 + b); spi(8'hFF); spi(8'hFF); end
	cmd(12, 0, 8'h00);
	idle;
	cmd(24, 32'd9001, 8'h00); put(8'hFE, 9001);
	idle;
	cmd(25, 32'd300, 8'h00);
	for (b = 0; b < 6; b = b + 1) put(8'hFC, 300 + b);
	spi(8'hFD); spi(8'hFF); spi(8'hFF);
	idle;
	// a read after writes: what the card's user wrote is not in the way
	cmd(17, 32'd9001, 8'h00); get(9001); spi(8'hFF); spi(8'hFF);
	idle;
	if (nrd < 8 || nwr != 7) say("blocks served: reads and writes", nrd, nwr);
	$display("sd_card_tb WIDE %0d same %0d hs %0d hp %0d sh %0d: %0d blocks read, %0d written, %0d errors, hash %h %h",
		WIDE, same, hs, hp, sh, nrd, nwr, errs, h1, h2);
	if (errs == 0) $display("PASS sd_card_tb"); else $display("FAIL sd_card_tb: %0d errors", errs);
	$finish;
end
initial begin #(64'd400_000_000_000); $display("FAIL sd_card_tb: time out"); $finish; end

// the outputs, clock by clock. sd_buff_din counts only while the host reads it: at other times it shows the host's own
// data in the DE10's one RAM and the card's in the DE25's two
function automatic [63:0] fold(input [63:0] h, input [35:0] x); integer j; reg [35:0] y; begin
	for (j = 0; j < 36; j = j + 1) y[j] = x[j] === 1'b1;
	fold = (h ^ {28'd0, y}) * 64'h100000001b3;
end endfunction
always @(posedge clk_spi) h1 = fold(h1, {1'b0, miso, rd, wr, lba});
always @(posedge clk_sys) if (ack && was_wr) h2 = fold(h2, bq);

endmodule

`ifdef SDC_ALTSYNCRAM
// what sys/sd_card.sv's DE10 text asks of altsyncram: two ports, two clocks, registered addresses, each port reading
// the new data of its own write; port A one or two bytes wide, the low byte at the even address
module altsyncram #(
	parameter numwords_a = 2048, widthad_a = 11, width_a = 8, numwords_b = 2048, widthad_b = 11, width_b = 8,
	parameter address_reg_b = "", clock_enable_input_a = "", clock_enable_input_b = "", clock_enable_output_a = "",
	parameter clock_enable_output_b = "", indata_reg_b = "", intended_device_family = "", lpm_type = "",
	parameter operation_mode = "", outdata_aclr_a = "", outdata_aclr_b = "", outdata_reg_a = "", outdata_reg_b = "",
	parameter power_up_uninitialized = "", read_during_write_mode_port_a = "", read_during_write_mode_port_b = "",
	parameter width_byteena_a = 1, width_byteena_b = 1, wrcontrol_wraddress_reg_b = ""
) (
	input                      clock0, clock1,
	input      [widthad_a-1:0] address_a,
	input        [width_a-1:0] data_a,
	input                      wren_a,
	output reg   [width_a-1:0] q_a,
	input      [widthad_b-1:0] address_b,
	input        [width_b-1:0] data_b,
	input                      wren_b,
	output reg   [width_b-1:0] q_b,
	input                      aclr0, aclr1, addressstall_a, addressstall_b, byteena_a, byteena_b,
	input                      clocken0, clocken1, clocken2, clocken3, rden_a, rden_b,
	output                     eccstatus
);
localparam R = width_a / 8;
reg [7:0] mem [0:2047];
integer   i, j, k;
initial for (i = 0; i < 2048; i = i + 1) mem[i] = 8'd0;
always @(posedge clock0) for (j = 0; j < R; j = j + 1) begin
	if (wren_a) mem[address_a * R + j] <= data_a[8*j +: 8];
	q_a[8*j +: 8] <= wren_a ? data_a[8*j +: 8] : mem[address_a * R + j];
end
always @(posedge clock1) begin
	if (wren_b) mem[address_b] <= data_b;
	q_b <= wren_b ? data_b : mem[address_b];
end
assign eccstatus = 1'b0;
initial if (numwords_a * width_a != 16384 || numwords_b * width_b != 16384 || operation_mode != "BIDIR_DUAL_PORT")
	$display("FAIL altsyncram: not the RAM this model is");
endmodule
`endif
