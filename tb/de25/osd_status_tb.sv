// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/osd_status.sh's bench: de25_osd_status against sys/osd.v's own osd_status, both on the analog select, over
// directed and random link commands; a second osd.v on the HDMI select shows the HD menu's case.
`timescale 1ns/1ps
module osd_status_tb;
reg clk = 0; always #5 clk = ~clk;
reg vga = 0, hdmi = 0, strobe = 0; reg [15:0] din = 0;
wire st, ref_v, ref_h;
de25_osd_status dut(.clk_sys(clk), .io_osd(vga), .io_strobe(strobe), .io_din(din), .osd_status(st));
osd osd_v(.clk_sys(clk), .io_osd(vga),  .io_strobe(strobe), .io_din(din), .clk_video(1'b0), .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0),
	.dout(), .de_out(), .vs_out(), .hs_out(), .osd_status(ref_v));
osd osd_h(.clk_sys(clk), .io_osd(hdmi), .io_strobe(strobe), .io_din(din), .clk_video(1'b0), .din(24'd0), .de_in(1'b0), .vs_in(1'b0), .hs_in(1'b0),
	.dout(), .de_out(), .vs_out(), .hs_out(), .osd_status(ref_h));
integer fails = 0, checks = 0, i, k, n, armed = 0;
always @(negedge clk) if (armed) begin
	checks = checks + 1;
	if (st !== ref_v) begin fails = fails + 1; if (fails < 4) $display("FAIL at %0t: status %b, osd.v's %b", $time, st, ref_v); end
end
task word(input [15:0] w); begin
	din = w; repeat (1 + $urandom_range(2)) @(negedge clk); strobe = 1; repeat (1 + $urandom_range(3)) @(negedge clk); strobe = 0; @(negedge clk);
end endtask
task sel(input v, input h); begin @(negedge clk); vga = v; hdmi = h; repeat (2) @(negedge clk); end endtask
task want(input e, input [8*24-1:0] what); begin
	checks = checks + 1;
	if (st !== e) begin fails = fails + 1; $display("FAIL %0s: status %b, not %b", what, st, e); end
end endtask
initial begin
	sel(1, 1); word(16'h40); sel(0, 0); armed = 1;
	sel(0, 1); word(16'h40); sel(0, 0); sel(1, 0); word(16'h43); sel(0, 0); want(1, "HD menu opens");
	if (ref_h !== 0) begin fails = fails + 1; $display("FAIL the HDMI osd is not off in the HD case"); end
	sel(1, 0); word(16'h28); for (i = 0; i < 20; i = i + 1) word($urandom); sel(0, 0); want(1, "rows written");
	sel(1, 0); word(16'h40); sel(0, 0); want(0, "HD menu closes");
	sel(1, 1); word(16'h43); sel(0, 0); want(1, "classic menu opens");
	sel(0, 1); word(16'h40); sel(0, 0); want(1, "HDMI select alone");
	sel(1, 1); word(16'h49); sel(0, 0); want(0, "a message");
	sel(1, 1); word(16'h41); sel(0, 0); want(1, "0x41"); sel(1, 1); word(16'h45); sel(0, 0); want(0, "an info box");
	for (k = 0; k < 20000; k = k + 1) begin
		n = $urandom_range(7); sel(n[0], n[1]);
		word($urandom_range(3) ? 16'h40 | $urandom_range(15) : $urandom); n = $urandom_range(4); for (i = 0; i < n; i = i + 1) word($urandom_range(1) ? 16'h43 : $urandom);
		if ($urandom_range(7)) sel(0, 0);
	end
	if (fails == 0) $display("PASS osd_status_tb: %0d checks", checks); else $display("FAIL osd_status_tb: %0d of %0d", fails, checks);
	$finish;
end
endmodule
