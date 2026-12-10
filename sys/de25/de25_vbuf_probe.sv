// de25_vbuf_probe.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// Bench instrument: the scaler's (vbuf) read timing on clk_ddr, for the scan-out block's words 16-19.
// One read burst at a time is assumed (ascal issues one); a second accept restarts the measurement.
//  lat:   cycles from the read's accept to its first data word
//  burst: cycles from the read's accept to its last data word
//  gap:   cycles from a burst's last word to the next accept (the scaler's own wait), below 4096 only
// Outputs hold max, min and a 256-burst average; a clr level change on clk_lw clears them.
// w_span times a line's fetch, first accept to last accept: a line is line_bursts bursts at following addresses.
// w_lines counts the lines timed and w_slow those of span >= 1280, both saturating at 32 bits (w_span's two are 8 bits).

`default_nettype none

module de25_vbuf_probe
(
	input  wire        clk,
	input  wire        rst,
	input  wire [27:0] address,
	input  wire        read,
	input  wire        waitrequest,
	input  wire  [7:0] burstcount,
	input  wire  [7:0] line_bursts,      // another clock's level: the framebuffer's bursts per line
	input  wire        readdatavalid,
	input  wire        clr_tgl,          // another clock's toggle: each change clears the statistics

	output reg  [31:0] w_max  = 32'd0,   // {burst_max, lat_max}
	output reg  [31:0] w_min  = 32'hFFFF_FFFF, // {burst_min, lat_min}
	output reg  [31:0] w_avg  = 32'd0,   // {gap_max, lat_avg (last 256 bursts)}
	output reg  [31:0] w_span = 32'd0,   // {lines of span >= 2560, lines of span >= 1280, span_max}
	output reg  [31:0] w_slow = 32'd0,   // lines of span >= 1280
	output reg  [31:0] w_lines = 32'd0   // lines timed
);

reg  [2:0] clr_s = 3'd0;
always @(posedge clk) clr_s <= {clr_s[1:0], clr_tgl};
wire clr = clr_s[2] ^ clr_s[1];

reg        busy = 1'b0, first = 1'b0, gap_on = 1'b0;
reg [15:0] cnt = 16'd0, lat = 16'd0, gap = 16'd0;
reg  [7:0] left = 8'd0;
reg [23:0] lsum = 24'd0;
reg  [7:0] nsum = 8'd0;
reg        open = 1'b0;
reg [15:0] t = 16'd0, span = 16'd0;
reg [27:0] nxt = 28'd0;
reg  [7:0] k = 8'd0;

wire acc = read & ~waitrequest;

always @(posedge clk) begin
	if (rst || clr) begin
		busy <= 0; first <= 0; gap_on <= 0; cnt <= 0; lat <= 0; gap <= 0; left <= 0; lsum <= 0; nsum <= 0;
		open <= 0; t <= 0; span <= 0; nxt <= 0; k <= 0; w_span <= 32'd0; w_slow <= 32'd0; w_lines <= 32'd0;
		w_max <= 32'd0; w_min <= 32'hFFFF_FFFF; w_avg <= 32'd0;
	end
	else begin
		if (cnt != 16'hFFFF) cnt <= cnt + 1'd1;
		if (gap_on && gap != 16'hFFFF) gap <= gap + 1'd1;
		if (t != 16'hFFFF) t <= t + 1'd1;
		if (acc) begin
			nxt <= address + burstcount;
			if (open && address == nxt && k != line_bursts) begin span <= t; k <= k + 1'd1; end
			else begin
				open <= 1; t <= 16'd1; span <= 16'd0; k <= 8'd1;
				if (span > w_span[15:0]) w_span[15:0] <= span;
				if (span >= 16'd1280 && w_span[23:16] != 8'hFF) w_span[23:16] <= w_span[23:16] + 1'd1;
				if (span >= 16'd2560 && w_span[31:24] != 8'hFF) w_span[31:24] <= w_span[31:24] + 1'd1;
				if (span >= 16'd1280 && ~&w_slow) w_slow <= w_slow + 1'd1;
				if (open && ~&w_lines) w_lines <= w_lines + 1'd1;
			end
		end
		if (acc) begin
			busy <= 1; first <= 1; cnt <= 16'd1; left <= burstcount;
			if (gap_on && gap < 16'd4096 && gap > w_avg[31:16]) w_avg[31:16] <= gap;
			gap_on <= 0;
		end
		else if (busy && readdatavalid) begin
			if (first) begin
				first <= 0;
				lat   <= cnt;
				if (cnt > w_max[15:0]) w_max[15:0] <= cnt;
				if (cnt < w_min[15:0]) w_min[15:0] <= cnt;
			end
			left <= left - 1'd1;
			if (left == 8'd1) begin
				busy <= 0; gap_on <= 1; gap <= 16'd0;
				if (cnt > w_max[31:16]) w_max[31:16] <= cnt;
				if (cnt < w_min[31:16]) w_min[31:16] <= cnt;
				lsum <= lsum + (first ? cnt : lat);
				nsum <= nsum + 1'd1;
				if (nsum == 8'd255) begin
					w_avg[15:0] <= (lsum + (first ? cnt : lat)) >> 8;
					lsum <= 0;
				end
			end
		end
	end
end

endmodule

`default_nettype wire
