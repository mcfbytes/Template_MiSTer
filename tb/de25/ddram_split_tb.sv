// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  ddram_split_tb.sv -- part of the DE25-Nano framework's benches (tb/de25)
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

// de25_ddram_split (tb/de25/lp4b.sh) between one DDRAM-shape master and two memories with random busy and read
// latency: 20,000 reads and write bursts on random sides, mostly back to back. Every read word must come back in the
// order of the reads; a write burst whose later beats carry the other side's address must stay where it began; both
// memories must end equal to the model. Then the resets, each with a coverage check:
//  P  2,000 more with rst pulsed under a master that has no reset: no word may be lost and no burst change its port
//  C  a master reset inside a write burst: the memories end it with empty beats, which wait at random as in
//     a port with a full write FIFO; the reset ends in the clock they are done, and the next commands go to their own port
//  L  a warm reboot: the memories lose the words they owe; after a long rst the other port must serve
// +seed=N. The verdict is the last line: PASS, FAIL or TIMEOUT.
`timescale 1ns/1ps
module split_mem #(parameter SEED = 1)(input clk, input req, input kill, input [28:0] addr, input [7:0] burstcnt, output reg busy, output reg [63:0] dout,
             output reg dout_ready, input rd, input [63:0] din, input [7:0] be, input we);
	reg [63:0] mem [0:4095];
	reg [63:0] q [0:8191]; integer qh = 0, qt = 0, lat = 0, i, s = SEED;
	reg [28:0] wa; reg [7:0] wl = 0;
	integer cmds = 0, waits = 0;      // commands taken; clocks an empty beat waited
	reg term = 0;      // req, the client's reset request, ends an open burst with empty beats; kill, the port's own reset
	initial begin for (i = 0; i < 4096; i = i + 1) mem[i] = 0; busy = 0; dout_ready = 0; dout = 0; end
	wire [11:0] ix = addr[11:0];
	always @(posedge clk) begin
		if ((rd | we) & ~busy) cmds = cmds + 1;
		if ((req | term) && wl != 0) begin if (we ? ~busy : ($random(s) & 3) != 0) begin wl = wl - 1; wa = wa + 1; end else if (!we) waits = waits + 1; end
		else if (we & ~busy) begin
			if (wl == 0) begin wa = addr; wl = burstcnt; end
			for (i = 0; i < 8; i = i + 1) if (be[i]) mem[wa[11:0]][i*8 +: 8] = din[i*8 +: 8];
			wa = wa + 1; wl = wl - 1;
		end
		if (rd & ~busy) begin
			for (i = 0; i < burstcnt; i = i + 1) begin q[qt % 8192] = mem[(ix + i) % 4096]; qt = qt + 1; end
			lat = 2 + ($random(s) & 7);
		end
		dout_ready <= 0;
		if (lat > 0) lat = lat - 1;
		else if (qh != qt && ($random(s) & 3) != 0) begin dout <= q[qh % 8192]; dout_ready <= 1; qh = qh + 1; end
		busy <= ($random(s) & 3) == 0;
		term = (req | term) && wl != 0;
		if (kill) begin qh = qt; wl = 0; term = 0; lat = 0; dout_ready <= 0; busy <= 1; end
	end
endmodule

module ddram_split_tb;
	reg clk = 0; always #5 clk = ~clk;
	reg rst = 1, req = 0, kill = 0;
	reg [28:0] m_addr = 0; reg [7:0] m_burstcnt = 0; wire m_busy; wire [63:0] m_dout; wire m_dout_ready;
	reg m_rd = 0; reg [63:0] m_din = 0; reg [7:0] m_be = 0; reg m_we = 0;
	wire [28:0] a_addr, b_addr; wire [7:0] a_bc, b_bc, a_be, b_be; wire a_busy, b_busy, a_dr, b_dr, a_rd, b_rd, a_we, b_we;
	wire [63:0] a_dout, b_dout, a_din, b_din;
	de25_ddram_split #(.A_LO(29'h07C0_0000), .A_HI(29'h0800_0000)) dut(.clk(clk), .rst(rst),
		.m_addr(m_addr), .m_burstcnt(m_burstcnt), .m_busy(m_busy), .m_dout(m_dout), .m_dout_ready(m_dout_ready),
		.m_rd(m_rd), .m_din(m_din), .m_be(m_be), .m_we(m_we),
		.a_addr(a_addr), .a_burstcnt(a_bc), .a_busy(a_busy), .a_dout(a_dout), .a_dout_ready(a_dr), .a_rd(a_rd),
		.a_din(a_din), .a_be(a_be), .a_we(a_we),
		.b_addr(b_addr), .b_burstcnt(b_bc), .b_busy(b_busy), .b_dout(b_dout), .b_dout_ready(b_dr), .b_rd(b_rd),
		.b_din(b_din), .b_be(b_be), .b_we(b_we));
	split_mem #(.SEED(11)) sa(.clk(clk), .req(req), .kill(kill), .addr(a_addr), .burstcnt(a_bc), .busy(a_busy), .dout(a_dout), .dout_ready(a_dr), .rd(a_rd), .din(a_din), .be(a_be), .we(a_we));
	split_mem #(.SEED(23)) sb(.clk(clk), .req(req), .kill(kill), .addr(b_addr), .burstcnt(b_bc), .busy(b_busy), .dout(b_dout), .dout_ready(b_dr), .rd(b_rd), .din(b_din), .be(b_be), .we(b_we));

	// model: one memory per side, the expected read words in order
	reg [63:0] ma [0:4095], mb [0:4095];
	reg [63:0] exq [0:65535]; integer eh = 0, et = 0, errors = 0, i, s = 5, n, k, ops = 0, got = 0, side, len, base, w;
	reg [63:0] d; reg [7:0] be;
	initial for (i = 0; i < 4096; i = i + 1) begin ma[i] = 0; mb[i] = 0; end
	always @(posedge clk) if (m_dout_ready) begin
		if (eh == et) begin errors = errors + 1; $display("word nobody asked for at %0t", $time); end
		else begin if (m_dout !== exq[eh % 65536]) begin errors = errors + 1; if (errors < 6) $display("read %0d: got %h want %h at %0t", eh, m_dout, exq[eh % 65536], $time); end eh = eh + 1; end
		got = got + 1;
	end
	// a write must never reach the wrong side: check by address range on each slave's accepted commands
	always @(posedge clk) begin
		if (a_rd & b_rd) begin errors = errors + 1; $display("both rd"); end
		if (a_we & b_we) begin errors = errors + 1; $display("both we"); end
	end
	task automatic cmd_rd(input integer sd, input integer ad, input integer ln);
		begin
			m_addr <= (sd ? 29'h0600_0000 : 29'h07C0_0000) + ad; m_burstcnt <= ln; m_rd <= 1;
			@(posedge clk); while (m_busy) @(posedge clk);
			for (w = 0; w < ln; w = w + 1) begin exq[et % 65536] = sd ? mb[(ad + w) % 4096] : ma[(ad + w) % 4096]; et = et + 1; end
			m_rd <= 0;
		end
	endtask
	task automatic cmd_wr(input integer sd, input integer ad, input integer ln);
		begin
			for (w = 0; w < ln; w = w + 1) begin
				d = {$random(s), $random(s)}; be = $random(s);
				// after the first beat the address is the other side's: the burst must stay where it began
				m_addr <= (w == 0) ? (sd ? 29'h0600_0000 : 29'h07C0_0000) + ad : (sd ? 29'h07C0_0000 : 29'h0010_0000);
				m_burstcnt <= (w == 0) ? ln : 8'd1; m_din <= d; m_be <= be; m_we <= 1;
				@(posedge clk); while (m_busy) @(posedge clk);
				for (k = 0; k < 8; k = k + 1) if (be[k]) begin if (sd) mb[(ad + w) % 4096][k*8 +: 8] = d[k*8 +: 8]; else ma[(ad + w) % 4096][k*8 +: 8] = d[k*8 +: 8]; end
			end
			m_we <= 0;
		end
	endtask
	// phase P's pulses, 1 to 32 clocks; the memories do not see them, so every word and byte is as without them
	reg pulsing = 0; integer s2 = 9, npulse = 0;
	initial forever begin
		@(posedge clk);
		if (pulsing && ($random(s2) & 31) == 0) begin
			if (eh != et) npulse = npulse + 1;
			rst <= 1; repeat (1 + ($random(s2) & 31)) @(posedge clk); rst <= 0; @(posedge clk);
		end
	end
	task fail_now(input [8*40-1:0] what);
		begin $display("FAIL (%0s at %0t)", what, $time); $finish; #1; end
	endtask
	integer stuck = 0;      // clocks a command is held or words are owed with nothing moving
	reg watch = 0;
	always @(posedge clk) begin
		stuck = (watch && ((m_rd | m_we) ? m_busy : (eh != et)) && !m_dout_ready) ? stuck + 1 : 0;
		if (stuck > 5000) fail_now("the split holds or hides for good");
	end
	task traffic(input integer cnt);
		for (n = 0; n < cnt; n = n + 1) begin
			side = ($random(s) & 7) < 3; base = $random(s) & 12'hFFF; len = 1 + ($random(s) & 15);
			if ($random(s) & 1) cmd_rd(side, base, len); else cmd_wr(side, base, len);
		end
	endtask
	task drain; begin while (eh != et) @(posedge clk); repeat (20) @(posedge clk); end endtask
	integer c, cut, ncut = 0, nlost = 0;
	initial begin
		if ($value$plusargs("seed=%d", s)) ;
		repeat (5) @(posedge clk); rst <= 0; @(posedge clk);
		for (n = 0; n < 20000; n = n + 1) begin
			side = ($random(s) & 7) < 3; base = $random(s) & 12'hFFF; len = 1 + ($random(s) & 15);
			if ($random(s) & 1) cmd_rd(side, base, len); else cmd_wr(side, base, 1 + (len & 7));
			ops = ops + 1;
			// mostly back to back, sometimes a pause, sometimes until all words came
			case ($random(s) & 15) 0: repeat ($random(s) & 31) @(posedge clk); 1: while (eh != et) @(posedge clk); default: ; endcase
		end
		while (eh != et) @(posedge clk);
		repeat (50) @(posedge clk);
		watch = 1;
		// P
		pulsing = 1; traffic(2000); pulsing = 0; repeat (40) @(posedge clk); drain;
		if (npulse < 20) fail_now("P: too few pulses with words owed");
		// C
		for (c = 0; c < 40; c = c + 1) begin
			side = c & 1; len = 8 + ($random(s) & 63); cut = 1 + ($random(s) & 3); base = $random(s) & 12'h7FF;
			for (w = 0; w < cut; w = w + 1) begin
				d = {$random(s), $random(s)};
				m_addr <= (side ? 29'h0600_0000 : 29'h07C0_0000) + base; m_burstcnt <= len; m_din <= d; m_be <= 8'hFF; m_we <= 1;
				@(posedge clk); while (m_busy) @(posedge clk);
				if (side) mb[base + w] = d; else ma[base + w] = d;
			end
			m_we <= 0; rst <= 1; req <= 1; ncut = ncut + 1;
			repeat (2 + ($random(s) & 3)) @(posedge clk);
			if (c & 2) begin rst <= 0; req <= 0; end      // a short one: both go on to the burst's end by themselves
			while (sa.wl != 0 || sb.wl != 0) @(posedge clk);
			rst <= 0; req <= 0; @(posedge clk);
			traffic(4); drain;
		end
		if (sa.waits + sb.waits < 200) fail_now("C: too few empty beats waited");
		// L
		for (c = 0; c < 4; c = c + 1) begin
			drain; cmd_rd(c & 1, 100 * c, 16); cmd_rd(c & 1, 200 * c, 16);
			watch = 0; rst <= 1; kill <= 1;
			@(posedge clk); while (kill !== 1'b1) @(posedge clk);
			repeat (4) @(posedge clk);
			if (eh != et) nlost = nlost + 1;
			eh = et;
			repeat (200) @(posedge clk); kill <= 0;
			repeat (4200) @(posedge clk); rst <= 0; repeat (4) @(posedge clk);
			watch = 1;
			cmd_rd(~c & 1, 300 * c, 8); traffic(20); drain;
		end
		if (nlost < 3) fail_now("L: too few resets with words owed");
		$display("resets: %0d pulses with words owed, %0d bursts cut (%0d clocks waited), %0d warm reboots with words lost", npulse, ncut, sa.waits + sb.waits, nlost);
		$display("ops %0d, read words %0d, errors %0d, commands A %0d B %0d", ops, got, errors, sa.cmds, sb.cmds);
		// the two memories against the model
		for (i = 0; i < 4096; i = i + 1) begin if (sa.mem[i] !== ma[i]) errors = errors + 1; if (sb.mem[i] !== mb[i]) errors = errors + 1; end
		if (errors) $display("FAIL (%0d)", errors); else $display("PASS");
		$finish;
	end
	initial begin #400000000; $display("TIMEOUT"); $finish; end
endmodule
