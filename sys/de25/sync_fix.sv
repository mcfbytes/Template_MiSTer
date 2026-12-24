// SPDX-License-Identifier: GPL-3.0-or-later
// sys_top.v's sync_fix (the sync polarity normaliser), for sys/arcade_video.v and cores that use it: sys_top.v is not
// in the DE25 build. Its ports in its order (they are connected by position); the registers are at module scope.
`default_nettype none

module sync_fix
(
	input  wire clk,

	input  wire sync_in,
	output wire sync_out
);

reg        pol = 1'b0;
reg [31:0] cnt = 32'd0;
reg        s1  = 1'b0;
reg        s2  = 1'b0;

assign sync_out = sync_in ^ pol;

always @(posedge clk) begin
	s1 <= sync_in;
	s2 <= s1;
	cnt <= s2 ? (cnt - 1'd1) : (cnt + 1'd1);

	if(~s2 & s1) begin
		cnt <= 0;
		pol <= cnt[31];
	end
end

endmodule

`default_nettype wire
