// SPDX-License-Identifier: GPL-3.0-or-later
// Bench bus monitor: decodes each address byte while `owned`; a write addressing outside WMASK, or any data byte
// after a write's pointer, counts in `bad`. Also the shortest SCL high and low times seen while owned.
`timescale 1ns/1ps
module i2c_mon #(parameter [127:0] WMASK = 128'd0, parameter [8*8-1:0] NAME = "bus")
(
	input wire scl,
	input wire sda,
	input wire owned
);
integer bad = 0, nstart = 0, waddr = 0, rdaddr = 0;
integer bitc = 0, bytec = 0;
reg     wr = 1'b0, intx = 1'b0;
reg [7:0] sh = 8'd0;
reg [6:0] a = 7'd0;
realtime t_hi = 0, t_lo = 0, min_hi = 1e12, min_lo = 1e12;

always @(negedge sda) if (scl === 1'b1 && owned) begin intx = 1'b1; bitc = 0; bytec = 0; nstart = nstart + 1; end
always @(posedge sda) if (scl === 1'b1) intx = 1'b0;
always @(posedge scl) begin
	t_hi = $realtime;
	if (owned && t_lo > 0 && $realtime - t_lo < min_lo) min_lo = $realtime - t_lo;
	if (intx) begin
		if (bitc < 8) sh = {sh[6:0], sda === 1'b1};
		bitc = bitc + 1;
		if (bitc == 9) begin
			if (bytec == 0) begin
				a = sh[7:1]; wr = !sh[0];
				if (wr) begin
					waddr = waddr + 1;
					if (!WMASK[a]) begin bad = bad + 1; $display("  FAIL %0s: write addressing 0x%h at %0t", NAME, a, $time); end
				end
				else rdaddr = rdaddr + 1;
			end
			else if (wr && bytec >= 2) begin bad = bad + 1; $display("  FAIL %0s: a data byte 0x%h written to 0x%h at %0t", NAME, sh, a, $time); end
			bytec = bytec + 1; bitc = 0;
		end
	end
end
always @(negedge scl) begin
	t_lo = $realtime;
	if (owned && t_hi > 0 && $realtime - t_hi < min_hi) min_hi = $realtime - t_hi;
end
endmodule
