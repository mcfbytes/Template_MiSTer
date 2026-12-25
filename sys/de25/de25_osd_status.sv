// SPDX-License-Identifier: GPL-3.0-or-later
//
//  de25_osd_status.sv -- part of the DE25-Nano framework (sys/de25)
//
// emu's OSD_STATUS, as the DE10-Nano gives it: sys/osd.v's osd_status bit of the analog osd, which this board has not.
// The host's HD menu switches the HDMI osd off and leaves the analog one on, so the HDMI osd's bit does not serve.
module de25_osd_status
(
	input             clk_sys,
	input             io_osd,       // the analog osd's select
	input             io_strobe,
	input      [15:0] io_din,
	output reg        osd_status = 0
);
reg has_cmd = 0, old_strobe = 0;
always @(posedge clk_sys) begin
	old_strobe <= io_strobe;
	if (~io_osd) has_cmd <= 0;
	else if (~old_strobe & io_strobe & ~has_cmd) begin
		has_cmd <= 1;
		if (io_din[7:4] == 4'd4) osd_status <= io_din[0] & ~io_din[2] & ~io_din[3];
	end
end
endmodule
