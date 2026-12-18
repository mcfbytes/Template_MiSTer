// de25_h2f_ram.sv -- part of the DE25 framework. SPDX-License-Identifier: GPL-3.0-or-later
// The HPS-to-FPGA bridge (AXI4, 128-bit) as a master of one memory port: the CPU's view of the core's RAM.
// Its contract:
//  * Every access is answered OKAY, whatever the memory does not do: with `en` low when the address is taken,
//    a write is dropped and a read returns zeros, and the memory port is not used (axi4_answer_all's answer).
//  * With `en` high, each 16-byte beat is one two-word command on the memory port (64-bit words, the shape of
//    sysmem_lite's ram ports): a write with the beat's strobes as byte enables, a read of both words. A narrow
//    beat reads its whole 16-byte lane. The memory address is the bridge address's low 30 bits, and only the
//    first GiB is the memory: a transaction whose address has a bit at 30 or above (the bridge's larger windows)
//    is answered as with `en` low and never reaches the port. An INCR burst cannot leave the GiB (AXI4 keeps a
//    burst inside 4 KiB), so its first address decides.
//  * One transaction at a time, reads and writes in the order they are taken; when both wait, they alternate.
//    INCR and FIXED bursts; a WRAP burst is answered as INCR (the bridge issues none).
//  * `en` should hold while a transaction it enabled is in flight. A memory port that does not answer within
//    2^WD cycles (a held command, or read data owed) is given up for good: `dead` rises, the transaction is
//    answered as if `en` were low, and until rst the memory port is not used again. So the CPU never hangs here.
//  * `nr_ev` is high for one cycle for each transaction answered without the memory, one beyond the first GiB
//    included (for a sticky status bit).
// rst: synchronous, every register; the valids and readys are low while it is high.

`default_nettype none

module de25_h2f_ram #(parameter AW = 38, parameter IW = 4, parameter WD = 22)
(
	input  wire          clk,
	input  wire          rst,
	input  wire          en,
	output reg           nr_ev = 1'b0,
	output reg           dead = 1'b0,

	input  wire [IW-1:0] awid,
	input  wire [AW-1:0] awaddr,
	input  wire    [7:0] awlen,
	input  wire    [2:0] awsize,
	input  wire    [1:0] awburst,
	input  wire          awvalid,
	output wire          awready,
	input  wire  [127:0] wdata,
	input  wire   [15:0] wstrb,
	input  wire          wlast,
	input  wire          wvalid,
	output wire          wready,
	output wire [IW-1:0] bid,
	output wire    [1:0] bresp,
	output wire          bvalid,
	input  wire          bready,
	input  wire [IW-1:0] arid,
	input  wire [AW-1:0] araddr,
	input  wire    [7:0] arlen,
	input  wire    [2:0] arsize,
	input  wire    [1:0] arburst,
	input  wire          arvalid,
	output wire          arready,
	output wire [IW-1:0] rid,
	output wire  [127:0] rdata,
	output wire    [1:0] rresp,
	output wire          rlast,
	output wire          rvalid,
	input  wire          rready,

	// the memory port: 64-bit words, the word address within 1 GiB
	output wire   [26:0] ram_address,
	output wire    [7:0] ram_burstcount,
	input  wire          ram_waitrequest,
	input  wire   [63:0] ram_readdata,
	input  wire          ram_readdatavalid,
	output wire          ram_read,
	output wire   [63:0] ram_writedata,
	output wire    [7:0] ram_byteenable,
	output wire          ram_write
);

localparam [3:0] S_IDLE = 4'd0, S_WDATA = 4'd1, S_WB0 = 4'd2, S_WB1 = 4'd3, S_BRESP = 4'd4,
                 S_RCMD = 4'd5, S_RD0 = 4'd6, S_RD1 = 4'd7, S_RDATA = 4'd8;

reg    [3:0] st = S_IDLE;
reg          prio_r = 1'b0;      // the last transaction was a write: a waiting read goes first
reg          en_t = 1'b0;        // en, as the transaction's address found it
reg [IW-1:0] id_q = {IW{1'b0}};
reg   [29:0] addr = 30'd0;
reg    [2:0] size = 3'd0;
reg          fixed = 1'b0;
reg    [7:0] left = 8'd0;        // read beats after this one
reg  [127:0] data = 128'd0;
reg   [15:0] strb = 16'd0;
reg          last = 1'b0;
reg   [WD:0] wd = {(WD+1){1'b0}};   // cycles the memory port has kept this state waiting

wire pick_w = awvalid & ~(arvalid & prio_r);
wire pick_r = arvalid & ~pick_w;
// the next beat's address: the size boundary above this one
wire [29:0] step   = 30'd1 << size;
wire [29:0] addr_n = fixed ? addr : ((addr & ~(step - 1'd1)) + step);
wire        use_m  = en & ~dead;
wire        aw_in  = (awaddr >> 30) == {AW{1'b0}};   // the first GiB (any AW, 30 and up)
wire        ar_in  = (araddr >> 30) == {AW{1'b0}};
wire        waits  = (st == S_WB0) | (st == S_WB1) | ((st == S_RCMD) & en_t) | (st == S_RD0) | (st == S_RD1);
wire        late   = wd[WD];

assign awready = (st == S_IDLE) & pick_w & ~rst;
assign arready = (st == S_IDLE) & pick_r & ~rst;
assign wready  = (st == S_WDATA);
assign bvalid  = (st == S_BRESP);
assign bid     = id_q;
assign bresp   = 2'b00;
assign rvalid  = (st == S_RDATA);
assign rid     = id_q;
assign rdata   = data;
assign rresp   = 2'b00;
assign rlast   = (left == 8'd0);

assign ram_address    = {addr[29:4], 1'b0};
assign ram_burstcount = 8'd2;
assign ram_write      = (st == S_WB0) | (st == S_WB1);
assign ram_read       = (st == S_RCMD) & en_t;
assign ram_writedata  = (st == S_WB1) ? data[127:64] : data[63:0];
assign ram_byteenable = (st == S_WB1) ? strb[15:8]   : strb[7:0];

always @(posedge clk) begin
	if (rst) begin
		st <= S_IDLE; prio_r <= 1'b0; en_t <= 1'b0; id_q <= {IW{1'b0}}; addr <= 30'd0; size <= 3'd0;
		fixed <= 1'b0; left <= 8'd0; data <= 128'd0; strb <= 16'd0; last <= 1'b0;
		wd <= {(WD+1){1'b0}}; nr_ev <= 1'b0; dead <= 1'b0;
	end
	else begin
	nr_ev <= 1'b0;
	wd <= waits ? wd + 1'd1 : {(WD+1){1'b0}};
	if (waits & late) begin
		// the memory port did not answer: finish this beat without it, and never use the port again
		dead <= 1'b1; en_t <= 1'b0; nr_ev <= 1'b1; wd <= {(WD+1){1'b0}};
		if (st == S_WB0 || st == S_WB1) begin
			if (last) st <= S_BRESP;
			else begin st <= S_WDATA; addr <= addr_n; end
		end
		else begin data <= 128'd0; st <= S_RDATA; end
	end
	else case (st)
		S_IDLE: begin
			if (pick_w) begin
				st <= S_WDATA; prio_r <= 1'b1; en_t <= use_m & aw_in; nr_ev <= ~(use_m & aw_in);
				id_q <= awid; addr <= awaddr[29:0]; size <= awsize; fixed <= (awburst == 2'b00);
			end
			else if (pick_r) begin
				st <= S_RCMD; prio_r <= 1'b0; en_t <= use_m & ar_in; nr_ev <= ~(use_m & ar_in);
				id_q <= arid; addr <= araddr[29:0]; size <= arsize; fixed <= (arburst == 2'b00); left <= arlen;
				data <= 128'd0;
			end
		end

		S_WDATA: if (wvalid) begin
			data <= wdata; strb <= wstrb; last <= wlast;
			if (en_t && wstrb != 16'd0) st <= S_WB0;
			else if (wlast) st <= S_BRESP;
			else addr <= addr_n;
		end
		S_WB0: if (!ram_waitrequest) st <= S_WB1;
		S_WB1: if (!ram_waitrequest) begin
			if (last) st <= S_BRESP;
			else begin st <= S_WDATA; addr <= addr_n; end
		end
		S_BRESP: if (bready) st <= S_IDLE;

		S_RCMD: begin
			if (!en_t) st <= S_RDATA;
			else if (!ram_waitrequest) st <= S_RD0;
		end
		S_RD0: if (ram_readdatavalid) begin data[63:0] <= ram_readdata; st <= S_RD1; end
		S_RD1: if (ram_readdatavalid) begin data[127:64] <= ram_readdata; st <= S_RDATA; end
		S_RDATA: if (rready) begin
			if (left == 8'd0) st <= S_IDLE;
			else begin left <= left - 1'd1; addr <= addr_n; st <= S_RCMD; end
		end

		default: st <= S_IDLE;
	endcase
	end
end

endmodule

`default_nettype wire
