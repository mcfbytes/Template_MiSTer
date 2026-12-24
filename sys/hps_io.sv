//
// hps_io.v
//
// Copyright (c) 2014 Till Harbaum <till@harbaum.org>
// Copyright (c) 2017-2026 Alexey Melnikov
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
///////////////////////////////////////////////////////////////////////
// altera message_off 10665

//
// Use buffer to access SD card. It's time-critical part.
//
// WIDE=1 for 16 bit file I/O
// VDNUM 1..10
// BLKSZ 0..7: 0 = 128, 1 = 256, 2 = 512(default), .. 7 = 16384

// F12KEYMOD - is modifier key requested to raise fremework menu? 
//  0 - no, F12 bring framework menu
//  1 - F12 is passed to core, F12 + (L/R)GUI key bring framework menu

// FFB - force feedback request from the core (joystick_N_ffb)
//  0 - not used, Main never polls it (default)
//  1 - core drives joystick_N_ffb, read by Main with UIO_GET_FFB

`ifdef MISTER_LW
`ifdef MISTER_LW_EVT
// LW_EVT_X: the events tier (MISTER_LW_EVT, with MISTER_LW) exports uio_block's core->host flags.
`define LW_EVT_X
`endif
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_EVT
// LW_OCRAM_EVT_X: the OCRAM events tier (MISTER_OCRAM_EVT) offers them on one event port in the same span.
`define LW_OCRAM_EVT_X
`endif
`endif
`endif
// LW_UIO_FLAGS_X: uio_block's flag registers are declared at module scope, for either tier's exports.
`ifdef LW_EVT_X
`define LW_UIO_FLAGS_X
`endif
`ifdef LW_OCRAM_EVT_X
`ifndef LW_UIO_FLAGS_X
`define LW_UIO_FLAGS_X
`endif
`endif
`ifdef MISTER_DE25
// MISTER_DE25 (the Agilex 5 build): uio_block's flag registers at module scope in every build, since Agilex 5
// ignores an initial value declared inside an always block.
`ifndef LW_UIO_FLAGS_X
`define LW_UIO_FLAGS_X
`endif
`endif

// LW_SD(a, b): a block signal as the link's code below uses it. b with the disk lane (MISTER_OCRAM_DISK), whose
// de25_disk_sys stands between the link and the core's sd_* ports; else a, the port itself.
`ifdef MISTER_OCRAM_DISK
`define LW_SD(a, b) b
`else
`define LW_SD(a, b) a
`endif

//
module hps_io #(parameter CONF_STR, CONF_STR_BRAM=0, PS2DIV=0, WIDE=0, VDNUM=1, BLKSZ=2, PS2WE=0, STRLEN=$size(CONF_STR)>>3, F12KEYMOD=0, FFB=0)
(
	input             clk_sys,
`ifdef MISTER_LW
	inout     [383:0] HPS_BUS,
`else
	inout      [45:0] HPS_BUS,
`endif

	// buttons up to 32
	output reg [31:0] joystick_0,
	output reg [31:0] joystick_1,
	output reg [31:0] joystick_2,
	output reg [31:0] joystick_3,
	output reg [31:0] joystick_4,
	output reg [31:0] joystick_5,

	// analog -127..+127, Y: [15:8], X: [7:0]
	output reg [15:0] joystick_l_analog_0,
	output reg [15:0] joystick_l_analog_1,
	output reg [15:0] joystick_l_analog_2,
	output reg [15:0] joystick_l_analog_3,
	output reg [15:0] joystick_l_analog_4,
	output reg [15:0] joystick_l_analog_5,

	output reg [15:0] joystick_r_analog_0,
	output reg [15:0] joystick_r_analog_1,
	output reg [15:0] joystick_r_analog_2,
	output reg [15:0] joystick_r_analog_3,
	output reg [15:0] joystick_r_analog_4,
	output reg [15:0] joystick_r_analog_5,

	// Analog triggers 0..255, released at power-up.
	output reg  [7:0] joystick_lt_analog_0 = 0,
	output reg  [7:0] joystick_lt_analog_1 = 0,
	output reg  [7:0] joystick_lt_analog_2 = 0,
	output reg  [7:0] joystick_lt_analog_3 = 0,
	output reg  [7:0] joystick_lt_analog_4 = 0,
	output reg  [7:0] joystick_lt_analog_5 = 0,
	output reg  [7:0] joystick_rt_analog_0 = 0,
	output reg  [7:0] joystick_rt_analog_1 = 0,
	output reg  [7:0] joystick_rt_analog_2 = 0,
	output reg  [7:0] joystick_rt_analog_3 = 0,
	output reg  [7:0] joystick_rt_analog_4 = 0,
	output reg  [7:0] joystick_rt_analog_5 = 0,

	input      [15:0] joystick_0_rumble, // 15:8 - 'large' rumble motor magnitude, 7:0 'small' rumble motor magnitude
	input      [15:0] joystick_1_rumble,
	input      [15:0] joystick_2_rumble,
	input      [15:0] joystick_3_rumble,
	input      [15:0] joystick_4_rumble,
	input      [15:0] joystick_5_rumble,

	// force feedback request, read by Main with UIO_GET_FFB (0x45). Used only with FFB=1.
	// [55:48] flags: bit 48 - active, bit 49 - core provides the centring spring, others 0
	// [47:32] constant force, signed, positive pushes the wheel right
	// [31:24] spring, [23:16] damper, [15:8] friction, [7:0] vibration (0..255)
	input      [55:0] joystick_0_ffb,
	input      [55:0] joystick_1_ffb,
	input      [55:0] joystick_2_ffb,
	input      [55:0] joystick_3_ffb,
	input      [55:0] joystick_4_ffb,
	input      [55:0] joystick_5_ffb,

	// paddle 0..255
	output reg  [7:0] paddle_0,
	output reg  [7:0] paddle_1,
	output reg  [7:0] paddle_2,
	output reg  [7:0] paddle_3,
	output reg  [7:0] paddle_4,
	output reg  [7:0] paddle_5,

	// spinner [7:0] -128..+127, [8] - toggle with every update
	output reg  [8:0] spinner_0,
	output reg  [8:0] spinner_1,
	output reg  [8:0] spinner_2,
	output reg  [8:0] spinner_3,
	output reg  [8:0] spinner_4,
	output reg  [8:0] spinner_5,

	// ps2 keyboard emulation
	output            ps2_kbd_clk_out,
	output            ps2_kbd_data_out,
	input             ps2_kbd_clk_in,
	input             ps2_kbd_data_in,

	input       [2:0] ps2_kbd_led_status,
	input       [2:0] ps2_kbd_led_use,

	output            ps2_mouse_clk_out,
	output            ps2_mouse_data_out,
	input             ps2_mouse_clk_in,
	input             ps2_mouse_data_in,

	// ps2 alternative interface.

	// [8] - extended, [9] - pressed, [10] - toggles with every press/release
	output reg [10:0] ps2_key = 0,

	// [24] - toggles with every event
	output reg [24:0] ps2_mouse = 0,
	output reg [15:0] ps2_mouse_ext = 0, // 15:8 - reserved(additional buttons), 7:0 - wheel movements

	output      [1:0] buttons,
	output            forced_scandoubler,
	output            direct_video,
	input             video_rotated,

	//toggle to force notify of video mode change
	input             new_vmode,

	inout      [21:0] gamma_bus,

	output reg [127:0] status,
	input      [127:0] status_in,
	input              status_set,
	input       [15:0] status_menumask,

	input             info_req,
	input       [7:0] info,

	// SD config
	output reg [VD:0] img_mounted,  // signaling that new image has been mounted
	output reg        img_readonly, // mounted as read only. valid only for active bit in img_mounted
	output reg [63:0] img_size,     // size of image in bytes. valid only for active bit in img_mounted

	// SD block level access
	input      [31:0] sd_lba[VDNUM],
	input       [5:0] sd_blk_cnt[VDNUM], // number of blocks-1, total size ((sd_blk_cnt+1)*(1<<(BLKSZ+7))) must be <= 16384!
	input      [VD:0] sd_rd,
	input      [VD:0] sd_wr,
`ifdef MISTER_OCRAM_DISK
	output     [VD:0] sd_ack,
	output     [AW:0] sd_buff_addr,
	output     [DW:0] sd_buff_dout,
	input      [DW:0] sd_buff_din[VDNUM],
	output            sd_buff_wr,
`else
	output reg [VD:0] sd_ack,

	// SD byte level access. Signals for 2-PORT altsyncram.
	output reg [AW:0] sd_buff_addr,
	output reg [DW:0] sd_buff_dout,
	input      [DW:0] sd_buff_din[VDNUM],
	output reg        sd_buff_wr,
`endif

	// ARM -> FPGA download
	output reg        ioctl_download = 0, // signal indicating an active download
	output reg [15:0] ioctl_index,        // menu index used to upload the file
	output reg        ioctl_wr,
	output reg [26:0] ioctl_addr,         // in WIDE mode address will be incremented by 2
	output reg [DW:0] ioctl_dout,
	output reg        ioctl_upload = 0,   // signal indicating an active upload
	input             ioctl_upload_req,   // request to save (must be supported on HPS side for specific core)
	input       [7:0] ioctl_upload_index,
	input      [DW:0] ioctl_din,
	output reg        ioctl_rd,
	output reg [31:0] ioctl_file_ext,
	input             ioctl_wait,

`ifdef MISTER_DE25
	// 1: no write to the core's save memory (SAVE_STAT, docs/DE25.md) in this clk_sys cycle. Left open it reads
	// 0, a write in every cycle, and the host is told that nothing is known.
	input             save_idle,
`endif

	// [15]: 0 - unset, 1 - set. [1:0]: 0 - none, 1 - 32MB, 2 - 64MB, 3 - 128MB
	// [14]: debug mode: [8]: 1 - phase up, 0 - phase down. [7:0]: amount of shift.
	output reg [15:0] sdram_sz,

	// RTC MSM6242B layout
	output reg [64:0] RTC,

	// Seconds since 1970-01-01 00:00:00
	output reg [32:0] TIMESTAMP,

	// UART flags
	output reg  [7:0] uart_mode,
	output reg [31:0] uart_speed,

	// for core-specific extensions
	inout      [35:0] EXT_BUS
);

assign EXT_BUS[31:16] = HPS_BUS[31:16];
assign EXT_BUS[35:33] = HPS_BUS[35:33];

localparam DW = (WIDE) ? 15 : 7;
localparam AW = (WIDE) ? 12 : 13;
localparam VD = VDNUM-1;

wire        io_strobe= HPS_BUS[33];
wire        io_enable= HPS_BUS[34];
wire        fp_enable= HPS_BUS[35];
wire        io_wide  = (WIDE) ? 1'b1 : 1'b0;
wire [15:0] io_din   = HPS_BUS[31:16];
reg  [15:0] io_dout;

`ifdef MISTER_OCRAM_DISK
// The disk lane (docs/DE25-DISK.md). sd_*_l: the block signals on the link's side of it. HPS_BUS[131:95] and
// [218:132], the LW and OCRAM block slots' bits, carry it to and from de25_disk in sys_top_de25.
wire [VD:0] sd_rd_l, sd_wr_l;
reg  [VD:0] sd_ack_l = 0;
reg  [AW:0] sd_buff_addr_l;
reg  [DW:0] sd_buff_dout_l;
reg         sd_buff_wr_l = 0;
wire        disk_reply_v;              // GET_SDSTAT's answer while a cut transfer waits
wire [15:0] disk_reply;
`ifdef MISTER_OCRAM_DISK_GAP
localparam [31:0] DISK_GAP  = `MISTER_OCRAM_DISK_GAP;
`else
localparam [31:0] DISK_GAP  = 32'd4;
`endif
`ifdef MISTER_OCRAM_DISK_WGAP
localparam [31:0] DISK_WGAP = `MISTER_OCRAM_DISK_WGAP;
`else
localparam [31:0] DISK_WGAP = 32'd8;
`endif
localparam integer DISK_BLKSZ = BLKSZ;
de25_disk_sys #(.VDNUM(VDNUM), .WIDE(WIDE), .BLKSZ(DISK_BLKSZ[2:0]), .GAP(DISK_GAP), .WGAP(DISK_WGAP)) disk_lane
(
	.clk_sys(clk_sys),
	.sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din), .sd_buff_wr(sd_buff_wr),
	.l_rd(sd_rd_l), .l_wr(sd_wr_l), .l_ack(sd_ack_l),
	.l_addr(sd_buff_addr_l), .l_dout(sd_buff_dout_l), .l_buff_wr(sd_buff_wr_l), .l_mounted(img_mounted),
	.io_enable(io_enable), .io_strobe(io_strobe), .io_din(io_din), .reply_v(disk_reply_v), .reply(disk_reply),
	.t_lane(HPS_BUS[131:95]), .f_lane(HPS_BUS[218:132])
);
`endif

`ifdef MISTER_LW
// LW tiers (docs/LW_BRIDGE.md): each piece below, and SECTOR's commit mark before uio_block, drives a constant 1
// on its own presence bit of HPS_BUS, so the window lists its block only when the wide bus reaches this instance.
`ifdef MISTER_LW_PAD
// LW pad stores from sys_top (lw_pad.sv), already on clk_sys; HPS_BUS[375]: this write arm is present
wire        lw_we    = HPS_BUS[94];
wire  [7:0] lw_op    = HPS_BUS[93:86];
wire  [7:0] lw_idx   = HPS_BUS[85:78];
wire [31:0] lw_dat   = HPS_BUS[77:46];
assign HPS_BUS[375] = 1'b1;
`ifdef MISTER_LW_KBM
// MISTER_LW_KBM (PROVISIONAL): a key frame store holds the frame's bytes as ps2_key_raw would, last byte lowest
wire        lw_pressed  = (lw_dat[15:8] != 8'hf0);
wire        lw_extended = (~lw_pressed ? (lw_dat[23:16] == 8'he0) : (lw_dat[15:8] == 8'he0));
`endif
`endif

`ifdef MISTER_DE25
// to de25_save_dirty (sys/de25): a mount counts as a write, since the core loads the new image's save after it
assign HPS_BUS[383] = save_idle & ~|img_mounted;
`endif

`ifdef LW_UIO_FLAGS_X
// uio_block's own registers, declared here so the exports can read them:
reg   [3:0] stflg = 0;
reg [127:0] status_req = 0;
reg         old_upload_req = 0;
reg         upload_req = 0;
reg         old_info = 0;
reg   [7:0] info_n = 0;
`endif
`ifdef LW_EVT_X
// The core->host flags, exported to sys_top's LW EVT block (lw_evt.sv): HPS_BUS[239:237] one-cycle pulses
// {upload, info, blk} from the edges uio_block uses, [371:240] the 0x29 flag and snapshot {status_req, stflg},
// [374:372] the levels {upload pending, info pending, a block request stands}, [376] the exports are present.
// blk: a rise of a slot's request, or a fall of its SPI ack that leaves the request raised
wire [VD:0] ev_rq = `LW_SD(sd_rd, sd_rd_l) | `LW_SD(sd_wr, sd_wr_l);
reg  [VD:0] ev_rq_d = 0, ev_ack_d = 0;
always @(posedge clk_sys) begin
	ev_rq_d  <= ev_rq;
	ev_ack_d <= `LW_SD(sd_ack, sd_ack_l);
end
assign HPS_BUS[239:237] = {~old_upload_req & ioctl_upload_req, ~old_info & info_req,
                           |((ev_rq & ~ev_rq_d) | (ev_ack_d & ~`LW_SD(sd_ack, sd_ack_l) & ev_rq))};
assign HPS_BUS[371:240] = {status_req, stflg};
assign HPS_BUS[374:372] = {upload_req, info_n != 8'd0, |ev_rq};
assign HPS_BUS[376] = 1'b1;
`endif
`ifdef LW_OCRAM_EVT_X
// The OCRAM events tier's event port (hps_ocram_evt, sys/hps_ocram_master.sv): one offer at a time, the rotor's
// item, HPS_BUS[374:333] = {kind[1:0], arg[7:0], data[31:0]}: ev_rot 0-3 STATUS (kind 0) word ev_rot, arg
// {word[1:0], 0, stflg}, data status_req's word; 4 INFO (1), arg info_n (0: no notice); 5 UPLOAD (2), arg
// ioctl_upload_index, or INFO with arg 0 while none is pending; 6-11 RUMBLE (3) pad ev_rot - 6, data its level.
// HPS_BUS[382] (sys_top's take, the cycle the offer is captured) steps the rotor and spends a taken notice (in
// uio_block; an edge in that cycle still latches). [376]: the port is present.
wire        ev_take = HPS_BUS[382];
reg   [3:0] ev_rot = 4'd0;
always @(posedge clk_sys) if (ev_take) ev_rot <= (ev_rot == 4'd11) ? 4'd0 : ev_rot + 4'd1;
reg  [15:0] ev_rum;
always @(*) begin
	case (ev_rot)
		4'd6:    ev_rum = joystick_0_rumble;
		4'd7:    ev_rum = joystick_1_rumble;
		4'd8:    ev_rum = joystick_2_rumble;
		4'd9:    ev_rum = joystick_3_rumble;
		4'd10:   ev_rum = joystick_4_rumble;
		default: ev_rum = joystick_5_rumble;
	endcase
end
wire  [3:0] ev_pad  = ev_rot - 4'd6;
wire  [1:0] ev_kind = (ev_rot < 4'd4) ? 2'd0 : (ev_rot == 4'd4 || (ev_rot == 4'd5 && !upload_req)) ? 2'd1 :
                      (ev_rot == 4'd5) ? 2'd2 : 2'd3;
wire  [7:0] ev_arg  = (ev_rot < 4'd4) ? {ev_rot[1:0], 2'b00, stflg} : (ev_rot == 4'd4) ? info_n :
                      (ev_rot == 4'd5) ? (upload_req ? ioctl_upload_index : 8'd0) : {4'd0, ev_pad};
wire [31:0] ev_data = (ev_rot < 4'd4) ? status_req[{ev_rot[1:0], 5'd0} +: 32] :
                      (ev_rot >= 4'd6) ? {16'd0, ev_rum} : 32'd0;
assign HPS_BUS[374:333] = {ev_kind, ev_arg, ev_data};
assign HPS_BUS[376] = 1'b1;
`endif
`else
// A tier macro without MISTER_LW: the build stops here, naming the guard.
`ifdef MISTER_LW_PAD
lw_tier_needs_MISTER_LW pad_guard();
`endif
`ifdef MISTER_LW_EVT
lw_tier_needs_MISTER_LW evt_guard();
`endif
`ifdef MISTER_LW_SECTOR_SLOT
lw_tier_needs_MISTER_LW sector_guard();
`endif
`ifdef MISTER_LW_LANE
lw_tier_needs_MISTER_LW lane_guard();
`endif
`ifdef MISTER_LW_OSD
lw_tier_needs_MISTER_LW osd_guard();
`endif
// The OCRAM SECTOR tier drives the LW sector bits of HPS_BUS, which only MISTER_LW builds.
`ifdef MISTER_OCRAM_SECTOR_SLOT
ocram_sector_needs_MISTER_LW ocram_sector_guard();
`endif
`endif
// An OCRAM tier macro without the floor, MISTER_OCRAM: the build stops here, naming the guard.
`ifndef MISTER_OCRAM
`ifdef MISTER_OCRAM_OSD
ocram_tier_needs_MISTER_OCRAM ocram_osd_floor_guard();
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
ocram_tier_needs_MISTER_OCRAM ocram_sector_floor_guard();
`endif
`ifdef MISTER_OCRAM_MOUNT0_SLOT
ocram_tier_needs_MISTER_OCRAM ocram_mount0_floor_guard();
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
ocram_tier_needs_MISTER_OCRAM ocram_mount1_floor_guard();
`endif
`ifdef MISTER_OCRAM_FIO
ocram_tier_needs_MISTER_OCRAM ocram_fio_floor_guard();
`endif
`ifdef MISTER_OCRAM_DIAG
ocram_tier_needs_MISTER_OCRAM ocram_diag_floor_guard();
`endif
`endif
// The LW SECTOR block reports MISTER_LW_BLKSZ (default 2) as the slot's block size, so it must be this instance's
// BLKSZ, or the build stops here.
`ifdef MISTER_LW
`ifdef MISTER_LW_SECTOR_SLOT
`ifdef MISTER_LW_BLKSZ
localparam integer LW_BLKSZ_DECL = `MISTER_LW_BLKSZ;
`else
localparam integer LW_BLKSZ_DECL = 2;
`endif
generate
	if (LW_BLKSZ_DECL != BLKSZ) begin : lw_blksz
		lw_blksz_differs_from_hps_io guard();
	end
endgenerate
`endif
`endif
// LW_OCRAM_CFG_HPS: the OCRAM floor's macros as localparams (ocram_cfg.vh), for its tiers' checks below.
`ifdef MISTER_OCRAM
`define LW_OCRAM_CFG_HPS
`endif
`ifdef MISTER_DISABLE_SPI_BLK
`ifndef LW_OCRAM_CFG_HPS
`define LW_OCRAM_CFG_HPS
`endif
`endif
`ifdef LW_OCRAM_CFG_HPS
`include "sys/ocram_cfg.vh"
`undef LW_OCRAM_CFG_HPS
`endif
// The DE25 build always defines MISTER_LW (Template_DE25.qsf), and hps_io's DE25 text reads registers declared
// under it, so MISTER_DE25 without MISTER_LW stops the build here.
`ifdef MISTER_DE25
`ifndef MISTER_LW
de25_needs_MISTER_LW de25_lw_guard();
`endif
`endif
// The disk lane's files are the DE25's alone.
`ifdef MISTER_OCRAM_DISK
`ifndef MISTER_DE25
ocram_disk_needs_MISTER_DE25 ocram_disk_guard();
`endif
`ifndef MISTER_OCRAM
ocram_disk_needs_MISTER_OCRAM ocram_disk_floor_guard();
`endif
`ifdef MISTER_DISABLE_SPI_BLK
ocram_disk_needs_the_link_block_commands ocram_disk_blk_guard();   // a cut transfer ends over the link
`endif
`endif
// The OCRAM mount slots share the SECTOR tier's feeder and EVT writer, and take the LW save-slot bits.
`ifdef MISTER_OCRAM_MOUNT0_SLOT
`ifndef MISTER_OCRAM_SECTOR_SLOT
ocram_mount_needs_MISTER_OCRAM_SECTOR_SLOT ocram_mount0_guard();
`endif
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
`ifndef MISTER_OCRAM_SECTOR_SLOT
ocram_mount_needs_MISTER_OCRAM_SECTOR_SLOT ocram_mount1_guard();
`endif
`endif
// LW_OCRAM_MNT_HPS: the OCRAM mount slots are built (either mount macro, with MISTER_OCRAM).
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_MOUNT0_SLOT
`define LW_OCRAM_MNT_HPS
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
`ifndef LW_OCRAM_MNT_HPS
`define LW_OCRAM_MNT_HPS
`endif
`endif
`endif
// LW_OCRAM_BLK_HPS: an OCRAM block tier is built (the SECTOR tier or a mount slot, with MISTER_OCRAM). Its block
// length is MISTER_OCRAM_BLKSZ's (ocram_cfg.vh, default 2; the SECTOR tier declares it in C_K[1]), so it must be this
// instance's BLKSZ, or the build stops here.
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_SECTOR_SLOT
`define LW_OCRAM_BLK_HPS
`endif
`ifdef MISTER_OCRAM_MOUNT0_SLOT
`ifndef LW_OCRAM_BLK_HPS
`define LW_OCRAM_BLK_HPS
`endif
`endif
`ifdef MISTER_OCRAM_MOUNT1_SLOT
`ifndef LW_OCRAM_BLK_HPS
`define LW_OCRAM_BLK_HPS
`endif
`endif
`endif
`ifdef LW_OCRAM_BLK_HPS
generate
	if (OCRAM_BLKSZ_DECL != BLKSZ) begin : ocram_blksz
		ocram_blksz_differs_from_hps_io guard();
	end
endgenerate
`endif
// The OCRAM block tiers' slots are 0-9 and VDNUM at most 10 (1..10 above), so no tier slot is shifted out of the
// 16-bit slot masks below; an enabled slot above 9, or VDNUM above 10, stops the build here.
`ifdef MISTER_OCRAM
generate
	if (VDNUM > 10 || (OCRAM_SEC_EN && OCRAM_SEC_SLOT > 9) || (OCRAM_MNT0_EN && OCRAM_MNT0_SLOT > 9) ||
	    (OCRAM_MNT1_EN && OCRAM_MNT1_SLOT > 9)) begin : ocram_slot_range
		ocram_slot_outside_0_to_9 guard();
	end
endgenerate
`endif
// MISTER_DISABLE_SPI_PAD compiles out the link's pad arms; without the LW pad tier a core would have no pad path.
`ifdef MISTER_DISABLE_SPI_PAD
`ifndef MISTER_LW_PAD
spi_pad_off_needs_MISTER_LW_PAD spi_pad_guard();
`endif
`endif
// MISTER_LW_KBM (PROVISIONAL) puts the keys, the mouse and the analog triggers on the LW PAD block, so it needs that
// block; a PS2DIV core's keys and mouse are byte streams into its PS/2 devices, which a store cannot feed.
`ifdef MISTER_LW_KBM
`ifndef MISTER_LW_PAD
lw_kbm_needs_MISTER_LW_PAD lw_kbm_guard();
`endif
generate
	if (PS2DIV != 0) begin : lw_kbm_ps2div
		lw_kbm_on_a_PS2DIV_core guard();
	end
endgenerate
`endif
// MISTER_DISABLE_SPI_KBM (PROVISIONAL) compiles out the link's 0x04, 0x05 and 0x46 arms and ps2_key_raw; without the
// LW key tier a core would have no key, mouse or trigger path.
`ifdef MISTER_DISABLE_SPI_KBM
`ifndef MISTER_LW_KBM
spi_kbm_off_needs_MISTER_LW_KBM spi_kbm_guard();
`endif
`endif
// MISTER_DISABLE_SPI_BLK compiles out the link's block arms (0x16-0x18). Every slot below VDNUM is on a mailbox block
// tier (BLK_TIER: the OCRAM SECTOR and mount slots; the LW SECTOR family is not counted) or named in
// MISTER_DISABLE_SPI_BLK_UNUSED (a slot mask, default 0), and no slot is both, or the build stops naming its guard.
`ifdef MISTER_DISABLE_SPI_BLK
`ifdef MISTER_DISABLE_SPI_BLK_UNUSED
localparam [15:0] BLK_UNUSED = `MISTER_DISABLE_SPI_BLK_UNUSED;
`else
localparam [15:0] BLK_UNUSED = 16'd0;
`endif
`ifdef MISTER_OCRAM
localparam [15:0] BLK_TIER = (OCRAM_SEC_EN ? 16'd1 << OCRAM_SEC_SLOT : 16'd0) |
                             (OCRAM_MNT0_EN ? 16'd1 << OCRAM_MNT0_SLOT : 16'd0) |
                             (OCRAM_MNT1_EN ? 16'd1 << OCRAM_MNT1_SLOT : 16'd0);
`else
localparam [15:0] BLK_TIER = 16'd0;
`endif
localparam [15:0] BLK_ALL = (16'd1 << VDNUM) - 16'd1;
generate
	if (BLK_TIER == 16'd0) begin : spi_blk_tier
		spi_blk_off_needs_a_block_tier guard();
	end
	if (((BLK_TIER | BLK_UNUSED) & BLK_ALL) != BLK_ALL) begin : spi_blk_slots
		spi_blk_off_slot_without_a_tier guard();
	end
	if ((BLK_TIER & BLK_UNUSED) != 16'd0) begin : spi_blk_unused
		spi_blk_off_unused_slot_on_a_tier guard();
	end
	// a tier slot at or above VDNUM: the core has no such slot, and BLK_ALL would leave it out unseen
	if ((BLK_TIER & ~BLK_ALL) != 16'd0) begin : spi_blk_vdnum
		spi_blk_off_tier_slot_outside_vdnum guard();
	end
endgenerate
`endif
// The LW frame lane and the OCRAM download tier each put a player on the link nets through lw_link: one a build.
`ifdef MISTER_LW_LANE
`ifdef MISTER_OCRAM
`ifdef MISTER_OCRAM_FIO
link_on_two_players link_guard();
`endif
`endif
`endif
// MISTER_OCRAM_EVT: its port takes the LW events tier's span of HPS_BUS (so MISTER_LW, and never beside
// MISTER_LW_EVT) and its records are the OCRAM floor's (so MISTER_OCRAM). MISTER_DISABLE_SPI_EVT compiles out the
// link's event replies (0x29, 0x36, 0x3C, 0x3F); without the OCRAM events tier they would have no path.
`ifdef MISTER_OCRAM_EVT
`ifndef MISTER_LW
ocram_evt_needs_MISTER_LW ocram_evt_lw_guard();
`endif
`ifdef MISTER_LW_EVT
evt_on_two_tiers ocram_evt_two_guard();
`endif
`ifndef MISTER_OCRAM
ocram_evt_needs_MISTER_OCRAM ocram_evt_floor_guard();
`endif
`endif
`ifdef MISTER_DISABLE_SPI_EVT
`ifndef LW_OCRAM_EVT_X
spi_evt_off_needs_MISTER_OCRAM_EVT spi_evt_guard();
`endif
`endif
// MISTER_OCRAM_UIO widens the OCRAM download tier's player to the UIO and OSD selects: without it there is no player.
`ifdef MISTER_OCRAM_UIO
`ifdef MISTER_OCRAM
`ifndef MISTER_OCRAM_FIO
ocram_uio_needs_MISTER_OCRAM_FIO ocram_uio_guard();
`endif
`else
ocram_uio_needs_MISTER_OCRAM_FIO ocram_uio_guard();
`endif
`endif
// MISTER_OCRAM_FIO_SELS replaces the player's select mask (a core whose FPGA select is not hps_io's): only with UIO.
`ifdef MISTER_OCRAM_FIO_SELS
`ifndef MISTER_OCRAM_UIO
ocram_fio_sels_needs_MISTER_OCRAM_UIO ocram_fio_sels_guard();
`endif
`endif
// MISTER_OCRAM_LANE captures the replies of the download tier's frames into REPLY records on the EVT ring: without
// that tier there is no frame.
`ifdef MISTER_OCRAM_LANE
`ifdef MISTER_OCRAM
`ifndef MISTER_OCRAM_FIO
ocram_lane_needs_MISTER_OCRAM_FIO ocram_lane_guard();
`endif
`else
ocram_lane_needs_MISTER_OCRAM_FIO ocram_lane_guard();
`endif
`endif

assign HPS_BUS[37]   = ioctl_wait;
assign HPS_BUS[36]   = clk_sys;
assign HPS_BUS[32]   = io_wide;
assign HPS_BUS[15:0] =
`ifdef MISTER_OCRAM_DISK
                       disk_reply_v ? disk_reply :
`endif
                       EXT_BUS[32] ? EXT_BUS[15:0] : fp_enable ? fp_dout : io_dout;

reg [15:0] cfg;
assign buttons = cfg[1:0];
//cfg[2] - vga_scaler handled in sys_top
//cfg[3] - csync handled in sys_top
assign forced_scandoubler = cfg[4];
//cfg[5] - ypbpr handled in sys_top
assign direct_video = cfg[10];

reg [3:0] sdn;
reg [3:0] sd_rrb = 0;
always_comb begin
	int n, i;

	sdn = 0;
   for(i = VDNUM - 1; i >= 0; i = i - 1) begin
		n = i + sd_rrb;
		if(n >= VDNUM) n = n - VDNUM;
		if(`LW_SD(sd_wr, sd_wr_l)[n] | `LW_SD(sd_rd, sd_rd_l)[n]) sdn = n[3:0];
   end
end

/////////////////////////////////////////////////////////

wire [15:0] vc_dout;
video_calc video_calc
(
	.clk_100(HPS_BUS[43]),
	.clk_vid(HPS_BUS[42]),
	.clk_sys(clk_sys),
	.ce_pix(HPS_BUS[41]),
	.de(HPS_BUS[40]),
	.hs(HPS_BUS[39]),
	.vs(HPS_BUS[38]),
	.vs_hdmi(HPS_BUS[44]),
	.f1(HPS_BUS[45]),
	.new_vmode(new_vmode),
	.video_rotated(video_rotated),

	.par_num(byte_cnt[4:0]),
	.dout(vc_dout)
);

/////////////////////////////////////////////////////////

localparam MAX_W = $clog2((64 > (STRLEN+2)) ? 64 : (STRLEN+2))-1;

`ifdef MISTER_DE25
// MISTER_DE25: declared before the generate below reads it (Quartus Prime Pro binds a forward reference inside a
// generate block to an undriven implicit net, Warning 16788).
reg [MAX_W:0] byte_cnt;
`endif
wire [7:0] conf_byte;
generate
	if(CONF_STR_BRAM) begin
		confstr_rom #(CONF_STR, STRLEN) confstr_rom(.*, .conf_addr(byte_cnt - 1'd1));
	end
	else begin
		assign conf_byte = CONF_STR[{(STRLEN - byte_cnt),3'b000} +:8];
	end
endgenerate

assign     gamma_bus[20:0] = {clk_sys, gamma_en, gamma_wr, gamma_wr_addr, gamma_value};
reg        gamma_en;
reg        gamma_wr;
reg  [9:0] gamma_wr_addr;
reg  [7:0] gamma_value;

`ifndef MISTER_DISABLE_SPI_KBM
reg [31:0] ps2_key_raw = 0;
wire       pressed  = (ps2_key_raw[15:8] != 8'hf0);
wire       extended = (~pressed ? (ps2_key_raw[23:16] == 8'he0) : (ps2_key_raw[15:8] == 8'he0));
`endif

`ifndef MISTER_DE25
reg [MAX_W:0] byte_cnt;
`endif
reg   [3:0] sdn_ack;
wire [15:0] disk = 16'd1 << io_din[11:8];

`ifdef MISTER_LW
`ifdef MISTER_LW_SECTOR_SLOT
`define LW_COMMIT_MARK
`endif
`ifdef MISTER_OCRAM_SECTOR_SLOT
`define LW_COMMIT_MARK
`endif
`endif
`ifdef LW_COMMIT_MARK
// The commit mark for sys_top's LW SECTOR block (lw_sector.sv) or OCRAM SECTOR feeder (hps_ocram_rx.sv), either
// SECTOR macro: "the SPI host has been shown a block request and
// has not finished it". A GET_SDSTAT answer sets it if it shows a request and clears it if it shows none; the end
// of a block transfer command (the fall of sd_ack) clears it. HPS_BUS[380] is the mark with the answer cycle ORed
// in, so the cycle that shows a request already reads 1; while it reads 1 no slot's mux moves to the LW side.
// HPS_BUS[381]: the mark is present. uio_block is unchanged: the mark only watches the commands.
`ifdef MISTER_DISABLE_SPI_BLK
// MISTER_DISABLE_SPI_BLK: the link shows no request, so the mark holds none and reads 0 (a 0x16 poll that met a
// raised request would set it with no sd_ack to clear it, and no slot's mux would ever move).
assign HPS_BUS[380] = 1'b0;
assign HPS_BUS[381] = 1'b1;
`else
reg  sd_commit = 0;
wire sd_answer = io_enable & io_strobe & ~|byte_cnt & (io_din == 16'h0016);
wire sd_shown  = sd_rd[sdn] | sd_wr[sdn];
always @(posedge clk_sys) begin
	if (sd_answer) sd_commit <= sd_shown;
	else if (~io_enable & |sd_ack) sd_commit <= 0;
end
assign HPS_BUS[380] = sd_commit | (sd_answer & sd_shown);
assign HPS_BUS[381] = 1'b1;
`endif
`undef LW_COMMIT_MARK
`endif

`ifdef MISTER_DISABLE_SPI_BLK
// The core's word under MISTER_DISABLE_SPI_BLK, which elaboration cannot check, checked in simulation: a slot named
// unused never requests, the SECTOR slot never raises sd_wr, and no mount request is longer than
// MISTER_OCRAM_MOUNT_FRAME words. A mount request its mux hides from this module is read off the save mux's core rd
// and wr bits (HPS_BUS[169:168] for MOUNT0, [204:203] for MOUNT1). Each is reported once a slot.
// synthesis translate_off
localparam integer BLK_SEC = OCRAM_SEC_EN ? OCRAM_SEC_SLOT : 16;
localparam integer BLK_M0 = OCRAM_MNT0_EN ? OCRAM_MNT0_SLOT : 16;
localparam integer BLK_M1 = OCRAM_MNT1_EN ? OCRAM_MNT1_SLOT : 16;
localparam integer BLK_MFRAME = OCRAM_MNT_FRAME;
`ifdef MISTER_LW
wire [1:0] blk_mrq = {HPS_BUS[204] | HPS_BUS[203], HPS_BUS[169] | HPS_BUS[168]};
`else
wire [1:0] blk_mrq = 2'b00;
`endif
reg [VD:0] blk_said_u = 0, blk_said_w = 0, blk_said_m = 0;
always @(posedge clk_sys) begin : blk_word
	integer i, words;
	for (i = 0; i < VDNUM; i = i + 1) begin
		words = (sd_blk_cnt[i] + 1) << (BLKSZ + 5);
		if (BLK_UNUSED[i] && (sd_rd[i] | sd_wr[i]) === 1'b1 && !blk_said_u[i]) begin
			blk_said_u[i] <= 1'b1;
			$display("FAIL hps_io: MISTER_DISABLE_SPI_BLK: slot %0d is named unused and requests", i);
		end
		if (i == BLK_SEC && sd_wr[i] === 1'b1 && !blk_said_w[i]) begin
			blk_said_w[i] <= 1'b1;
			$display("FAIL hps_io: MISTER_DISABLE_SPI_BLK: the SECTOR slot %0d raises sd_wr", i);
		end
		if ((i == BLK_M0 || i == BLK_M1) && words > BLK_MFRAME && !blk_said_m[i] &&
		    ((sd_rd[i] | sd_wr[i]) === 1'b1 || (i == BLK_M0 && blk_mrq[0] === 1'b1) ||
		     (i == BLK_M1 && blk_mrq[1] === 1'b1))) begin
			blk_said_m[i] <= 1'b1;
			$display({"FAIL hps_io: MISTER_DISABLE_SPI_BLK: mount slot %0d asks %0d words, more than %0d ",
			          "(MISTER_OCRAM_MOUNT_FRAME)"}, i, words, BLK_MFRAME);
		end
	end
end
// synthesis translate_on
`endif

`ifdef LW_OCRAM_MNT_HPS
// The mount slots carry no blk_cnt to the mailbox (sys_top.v ties xm_cnt to 0): a request of more than one block is
// served as one. Checked in simulation, with or without MISTER_DISABLE_SPI_BLK: a mount slot below VDNUM requests
// only with sd_blk_cnt 0, on this module's view and on the save mux's core rd and wr bits. Reported once a slot.
// synthesis translate_off
localparam integer MNT_S0 = OCRAM_MNT0_EN ? OCRAM_MNT0_SLOT : 16;
localparam integer MNT_S1 = OCRAM_MNT1_EN ? OCRAM_MNT1_SLOT : 16;
`ifdef MISTER_LW
wire [1:0] mnt_mrq = {HPS_BUS[204] | HPS_BUS[203], HPS_BUS[169] | HPS_BUS[168]};
`else
wire [1:0] mnt_mrq = 2'b00;
`endif
reg [VD:0] mnt_said = 0;
always @(posedge clk_sys) begin : mnt_word
	integer i;
	for (i = 0; i < VDNUM; i = i + 1)
		if ((i == MNT_S0 || i == MNT_S1) && sd_blk_cnt[i] != 6'd0 && !mnt_said[i] &&
		    ((sd_rd[i] | sd_wr[i]) === 1'b1 || (i == MNT_S0 && mnt_mrq[0] === 1'b1) ||
		     (i == MNT_S1 && mnt_mrq[1] === 1'b1))) begin
			mnt_said[i] <= 1'b1;
			$display({"FAIL hps_io: MISTER_OCRAM_MOUNT_SLOT: mount slot %0d requests with sd_blk_cnt %0d; a mount ",
			          "request is one block"}, i, sd_blk_cnt[i]);
		end
end
// synthesis translate_on
`undef LW_OCRAM_MNT_HPS
`endif

`ifdef MISTER_DE25
// MISTER_DE25: uio_block's registers with initial values, at module scope (Agilex 5 ignores an initial value
// declared inside an always block).
`ifndef MISTER_DISABLE_SPI_KBM
reg        ps2skip = 0;
`endif
reg        old_status_set = 0;
// MISTER_DE25: the PS/2 devices' nets uio_block reads and writes, at module scope: with PS2DIV = 0 the generate
// block below that declares them is not built, and Quartus Prime Pro resolves the names in uio_block anyway.
reg  [7:0] kbd_data, mouse_data;
reg        kbd_we, mouse_we, kbd_rd, mouse_rd;
wire [8:0] kbd_data_host, mouse_data_host;
`endif
always@(posedge clk_sys) begin : uio_block
	reg [15:0] cmd;
	reg  [2:0] b_wr;
	reg  [3:0] stick_idx;
`ifndef MISTER_DISABLE_SPI_KBM
	reg  [7:0] atrig_idx;
`endif
	reg  [3:0] pdsp_idx;
`ifndef MISTER_DE25
`ifndef MISTER_DISABLE_SPI_KBM
	reg        ps2skip = 0;
`endif
`endif
`ifndef LW_UIO_FLAGS_X
	reg  [3:0] stflg = 0;
	reg[127:0] status_req;
`endif
`ifndef MISTER_DE25
	reg        old_status_set = 0;
`endif
`ifndef LW_UIO_FLAGS_X
	reg        old_upload_req = 0;
`endif
	reg [47:0] ffb_data;
`ifndef LW_UIO_FLAGS_X
	reg        upload_req = 0;
	reg        old_info = 0;
	reg  [7:0] info_n = 0;
`endif
	reg [15:0] tmp1;
	reg  [7:0] tmp2;
	reg  [3:0] sdn_r;

	old_status_set <= status_set;
	if(~old_status_set & status_set) begin
		stflg <= stflg + 1'd1;
		status_req <= status_in;
	end

`ifdef LW_OCRAM_EVT_X
	// the event port took this notice; an edge in the same cycle latches the next one below
	if(ev_take && ev_rot == 4'd5) upload_req <= 0;
	if(ev_take && ev_rot == 4'd4) info_n <= 0;
`endif
	old_upload_req <= ioctl_upload_req;
	if(~old_upload_req & ioctl_upload_req) upload_req <= 1;

	old_info <= info_req;
	if(~old_info & info_req) info_n <= info;

	`LW_SD(sd_buff_wr, sd_buff_wr_l) <= b_wr[0];
	if(b_wr[2] && (~&`LW_SD(sd_buff_addr, sd_buff_addr_l))) `LW_SD(sd_buff_addr, sd_buff_addr_l) <= `LW_SD(sd_buff_addr, sd_buff_addr_l) + 1'b1;
	b_wr <= (b_wr<<1);

	if(PS2DIV) {kbd_rd,kbd_we,mouse_rd,mouse_we} <= 0;

	gamma_wr <= 0;

	if(~io_enable) begin
`ifndef MISTER_DISABLE_SPI_KBM
		if(cmd == 4 && !ps2skip) ps2_mouse[24] <= ~ps2_mouse[24];
		if(cmd == 5 && !ps2skip) begin
			ps2_key <= {~ps2_key[10], pressed, extended, ps2_key_raw[7:0]};
			if(ps2_key_raw == 'hE012E07C) ps2_key[9:0] <= 'h37C; // prnscr pressed
			if(ps2_key_raw == 'h7CE0F012) ps2_key[9:0] <= 'h17C; // prnscr released
			if(ps2_key_raw == 'hF014F077) ps2_key[9:0] <= 'h377; // pause  pressed
		end
`endif
		if(cmd == 'h22) RTC[64] <= ~RTC[64];
		if(cmd == 'h24) TIMESTAMP[32] <= ~TIMESTAMP[32];
		cmd <= 0;
		byte_cnt <= 0;
		`LW_SD(sd_ack, sd_ack_l) <= 0;
		io_dout <= 0;
`ifndef MISTER_DISABLE_SPI_KBM
		ps2skip <= 0;
`endif
		img_mounted <= 0;
	end
	else if(io_strobe) begin

		io_dout <= 0;
		if(~&byte_cnt) byte_cnt <= byte_cnt + 1'd1;

		if(byte_cnt == 0) begin
			cmd <= io_din;

			casex(io_din)
`ifndef MISTER_DISABLE_SPI_BLK
				  'h16: begin io_dout <= {1'b1, sd_blk_cnt[sdn], BLKSZ[2:0], sdn, `LW_SD(sd_wr, sd_wr_l)[sdn], `LW_SD(sd_rd, sd_rd_l)[sdn]}; sdn_r <= sdn; end
				'h0X17,
				'h0X18: begin `LW_SD(sd_ack, sd_ack_l) <= disk[VD:0]; sdn_ack <= io_din[11:8]; end
`endif
`ifndef MISTER_DISABLE_SPI_EVT
				  'h29: io_dout <= {4'hA, stflg};
`endif
				  'h32: io_dout <= gamma_bus[21];
`ifndef MISTER_DISABLE_SPI_EVT
				  'h36: begin io_dout <= info_n; info_n <= 0; end
				  'h3C: if(upload_req) begin io_dout <= {ioctl_upload_index, 8'd1}; upload_req <= 0; end				  
`endif
				  'h43: io_dout <= |F12KEYMOD;
`ifndef MISTER_DISABLE_SPI_EVT
				'h003F: io_dout <= joystick_0_rumble;
				'h013F: io_dout <= joystick_1_rumble;
				'h023F: io_dout <= joystick_2_rumble;
				'h033F: io_dout <= joystick_3_rumble;
				'h043F: io_dout <= joystick_4_rumble;
				'h053F: io_dout <= joystick_5_rumble;
`endif
				'h0045: if(FFB) begin io_dout <= {8'hFB, joystick_0_ffb[55:48]}; ffb_data <= joystick_0_ffb[47:0]; end
				'h0145: if(FFB) begin io_dout <= {8'hFB, joystick_1_ffb[55:48]}; ffb_data <= joystick_1_ffb[47:0]; end
				'h0245: if(FFB) begin io_dout <= {8'hFB, joystick_2_ffb[55:48]}; ffb_data <= joystick_2_ffb[47:0]; end
				'h0345: if(FFB) begin io_dout <= {8'hFB, joystick_3_ffb[55:48]}; ffb_data <= joystick_3_ffb[47:0]; end
				'h0445: if(FFB) begin io_dout <= {8'hFB, joystick_4_ffb[55:48]}; ffb_data <= joystick_4_ffb[47:0]; end
				'h0545: if(FFB) begin io_dout <= {8'hFB, joystick_5_ffb[55:48]}; ffb_data <= joystick_5_ffb[47:0]; end
			endcase

			`LW_SD(sd_buff_addr, sd_buff_addr_l) <= 0;
`ifndef MISTER_DISABLE_SPI_KBM
			if(io_din == 5) ps2_key_raw <= 0;
`endif
		end else begin

			casex(cmd)
				// buttons and switches
				'h01: cfg <= io_din;
`ifndef MISTER_DISABLE_SPI_PAD
				'h02: if(byte_cnt==1) joystick_0[15:0] <= io_din; else joystick_0[31:16] <= io_din;
				'h03: if(byte_cnt==1) joystick_1[15:0] <= io_din; else joystick_1[31:16] <= io_din;
				'h10: if(byte_cnt==1) joystick_2[15:0] <= io_din; else joystick_2[31:16] <= io_din;
				'h11: if(byte_cnt==1) joystick_3[15:0] <= io_din; else joystick_3[31:16] <= io_din;
				'h12: if(byte_cnt==1) joystick_4[15:0] <= io_din; else joystick_4[31:16] <= io_din;
				'h13: if(byte_cnt==1) joystick_5[15:0] <= io_din; else joystick_5[31:16] <= io_din;
`endif

				// force feedback request, snapshot taken with the command word
				'h0X45: if(FFB) case(byte_cnt)
							1: io_dout <= ffb_data[47:32];
							2: io_dout <= ffb_data[31:16];
							3: io_dout <= ffb_data[15:0];
						endcase

`ifndef MISTER_DISABLE_SPI_KBM
				// store incoming ps2 mouse bytes
				'h04: begin
							if(PS2DIV) begin
								mouse_data <= io_din[7:0];
								mouse_we   <= 1;
							end
							if(&io_din[15:8]) ps2skip <= 1;
							if(~&io_din[15:8] && ~ps2skip && !byte_cnt[MAX_W:2]) begin
								case(byte_cnt[1:0])
									1: ps2_mouse[7:0]   <= io_din[7:0];
									2: ps2_mouse[15:8]  <= io_din[7:0];
									3: ps2_mouse[23:16] <= io_din[7:0];
								endcase
								case(byte_cnt[1:0])
									1: ps2_mouse_ext[7:0]  <= {io_din[14], io_din[14:8]};
									2: ps2_mouse_ext[11:8] <= io_din[11:8];
									3: ps2_mouse_ext[15:12]<= io_din[11:8];
								endcase
							end
						end

				// store incoming ps2 keyboard bytes
				'h05: begin
							if(&io_din[15:8]) ps2skip <= 1;
							if(~&io_din[15:8] & ~ps2skip) ps2_key_raw[31:0] <= {ps2_key_raw[23:0], io_din[7:0]};
							if(PS2DIV) begin
								kbd_data <= io_din[7:0];
								kbd_we <= 1;
							end
						end
`endif

				// reading config string, returning a byte from string
				'h14: if(byte_cnt <= STRLEN) io_dout[7:0] <= conf_byte;

`ifndef MISTER_DISABLE_SPI_BLK
				// reading sd card status
				'h16: if(!byte_cnt[MAX_W:2]) begin
							case(byte_cnt[1:0])
								1: sd_rrb  <= (sd_rrb == VD) ? 4'd0 : (sd_rrb + 1'd1);
								2: io_dout <= sd_lba[sdn_r][15:0];
								3: io_dout <= sd_lba[sdn_r][31:16];
							endcase
						end

				// send sector IO -> FPGA
				// flag that download begins
				'h0X17: begin
							`LW_SD(sd_buff_dout, sd_buff_dout_l) <= io_din[DW:0];
							b_wr <= 1;
						end

				// reading sd card write data
				'h0X18: begin
							if(~&`LW_SD(sd_buff_addr, sd_buff_addr_l)) `LW_SD(sd_buff_addr, sd_buff_addr_l) <= `LW_SD(sd_buff_addr, sd_buff_addr_l) + 1'b1;
							io_dout <= sd_buff_din[sdn_ack];
						end
`endif

`ifndef MISTER_DISABLE_SPI_PAD
				// joystick left analog
				'h1a: if(!byte_cnt[MAX_W:2]) begin
							case(byte_cnt[1:0])
								1: {pdsp_idx,stick_idx} <= io_din[7:0]; // first byte is joystick index
								2: case(stick_idx)
										 0: joystick_l_analog_0 <= io_din;
										 1: joystick_l_analog_1 <= io_din;
										 2: joystick_l_analog_2 <= io_din;
										 3: joystick_l_analog_3 <= io_din;
										 4: joystick_l_analog_4 <= io_din;
										 5: joystick_l_analog_5 <= io_din;
										15: case(pdsp_idx)
												 0: paddle_0 <= io_din[7:0];
												 1: paddle_1 <= io_din[7:0];
												 2: paddle_2 <= io_din[7:0];
												 3: paddle_3 <= io_din[7:0];
												 4: paddle_4 <= io_din[7:0];
												 5: paddle_5 <= io_din[7:0];
												 8: spinner_0 <= {~spinner_0[8],io_din[7:0]};
												 9: spinner_1 <= {~spinner_1[8],io_din[7:0]};
												10: spinner_2 <= {~spinner_2[8],io_din[7:0]};
												11: spinner_3 <= {~spinner_3[8],io_din[7:0]};
												12: spinner_4 <= {~spinner_4[8],io_din[7:0]};
												13: spinner_5 <= {~spinner_5[8],io_din[7:0]};
											endcase
									endcase
							endcase
						end

				// joystick right analog
				'h3d: if(!byte_cnt[MAX_W:2]) begin
							case(byte_cnt[1:0])
								1: stick_idx <= io_din[3:0]; // first byte is joystick index
								2: case(stick_idx)
										 0: joystick_r_analog_0 <= io_din;
										 1: joystick_r_analog_1 <= io_din;
										 2: joystick_r_analog_2 <= io_din;
										 3: joystick_r_analog_3 <= io_din;
										 4: joystick_r_analog_4 <= io_din;
										 5: joystick_r_analog_5 <= io_din;
									endcase
							endcase
						end
`endif

`ifndef MISTER_DISABLE_SPI_KBM
				// 0x46: player, {RT, LT}
				'h46: case(byte_cnt)
							1: atrig_idx <= io_din[7:0];
							2: case(atrig_idx)
									0: {joystick_rt_analog_0, joystick_lt_analog_0} <= io_din;
									1: {joystick_rt_analog_1, joystick_lt_analog_1} <= io_din;
									2: {joystick_rt_analog_2, joystick_lt_analog_2} <= io_din;
									3: {joystick_rt_analog_3, joystick_lt_analog_3} <= io_din;
									4: {joystick_rt_analog_4, joystick_lt_analog_4} <= io_din;
									5: {joystick_rt_analog_5, joystick_lt_analog_5} <= io_din;
								endcase
						endcase
`endif

				// notify image selection
				'h1c: begin
`ifdef MISTER_DE25
							// bit 7 is the read-only flag: slot k above 6 comes as bit k+1, or cut to 8 bits by the host (docs/DE25.md, site U)
							if (VD >= 7) begin
								if (io_din[15:8] != 8'd0) img_mounted <= {io_din[15:8], 7'd0};
								else if (io_din[6:0] != 7'd0) img_mounted <= io_din[6:0];
								else if (io_din[7]) img_mounted <= 8'h80;
								else img_mounted <= (VD >= 8) ? 9'h100 : 1'b1;
							end
							else img_mounted <= io_din[VD:0] ? io_din[VD:0] : 1'b1;
							img_readonly <= io_din[7];
`else
							img_mounted  <= io_din[VD:0] ? io_din[VD:0] : 1'b1;
							img_readonly <= io_din[7];
`endif
						end

				// send image info
				'h1d: if(byte_cnt<5) img_size[{byte_cnt-1'b1, 4'b0000} +:16] <= io_din;

				// status, 128bit version
				'h1e: if(!byte_cnt[MAX_W:4]) begin
							case(byte_cnt[3:0])
								1: status[15:00]   <= io_din;
								2: status[31:16]   <= io_din;
								3: status[47:32]   <= io_din;
								4: status[63:48]   <= io_din;
								5: status[79:64]   <= io_din;
								6: status[95:80]   <= io_din;
								7: status[111:96]  <= io_din;
								8: status[127:112] <= io_din;
							endcase
						end

				// reading keyboard LED status
				'h1f: io_dout <= {|PS2WE, 2'b01, ps2_kbd_led_status[2], ps2_kbd_led_use[2], ps2_kbd_led_status[1], ps2_kbd_led_use[1], ps2_kbd_led_status[0], ps2_kbd_led_use[0]};

				// reading ps2 keyboard/mouse control
				'h21: if(PS2DIV) begin
							if(byte_cnt == 1) begin
								io_dout <= kbd_data_host;
								kbd_rd <= 1;
							end
							else
							if(byte_cnt == 2) begin
								io_dout <= mouse_data_host;
								mouse_rd <= 1;
							end
						end

				//RTC
				'h22: RTC[(byte_cnt-6'd1)<<4 +:16] <= io_din;

				//Video res.
				'h23: if(!byte_cnt[MAX_W:5]) io_dout <= vc_dout;

				//RTC
				'h24: TIMESTAMP[(byte_cnt-6'd1)<<4 +:16] <= io_din;

`ifndef MISTER_DISABLE_SPI_EVT
				//status set
				'h29: if(!byte_cnt[MAX_W:4]) begin
							case(byte_cnt[3:0])
								1: io_dout <= status_req[15:00];
								2: io_dout <= status_req[31:16];
								3: io_dout <= status_req[47:32];
								4: io_dout <= status_req[63:48];
								5: io_dout <= status_req[79:64];
								6: io_dout <= status_req[95:80];
								7: io_dout <= status_req[111:96];
								8: io_dout <= status_req[127:112];
							endcase
						end
`endif

				//menu mask
				'h2E: if(byte_cnt == 1) io_dout <= status_menumask;

				//sdram size set
				'h31: if(byte_cnt == 1) sdram_sz <= io_din;

				// Gamma
				'h32: gamma_en <= io_din[0];
				'h33: begin
							gamma_wr_addr <= {(byte_cnt[1:0]-1'b1),io_din[15:8]};
							{gamma_wr, gamma_value} <= {1'b1,io_din[7:0]};
							if (byte_cnt[1:0] == 3) byte_cnt <= 1;
						end

				// UART
				'h3b: if(!byte_cnt[MAX_W:2]) begin
							case(byte_cnt[1:0])
								1: tmp2 <= io_din[7:0];
								2: tmp1 <= io_din;
								3: {uart_speed, uart_mode} <= {io_din, tmp1, tmp2};
							endcase
						end
			endcase
		end
	end

`ifdef MISTER_LW
`ifdef MISTER_LW_PAD
	// LW second write path: the same registers the link writes, one full word per store.
	if(lw_we) begin
		case(lw_op)
			'h02: if(!lw_idx) joystick_0 <= lw_dat;
			'h03: if(!lw_idx) joystick_1 <= lw_dat;
			'h10: if(!lw_idx) joystick_2 <= lw_dat;
			'h11: if(!lw_idx) joystick_3 <= lw_dat;
			'h12: if(!lw_idx) joystick_4 <= lw_dat;
			'h13: if(!lw_idx) joystick_5 <= lw_dat;
			'h1a: case(lw_idx[3:0])
					 0: joystick_l_analog_0 <= lw_dat[15:0];
					 1: joystick_l_analog_1 <= lw_dat[15:0];
					 2: joystick_l_analog_2 <= lw_dat[15:0];
					 3: joystick_l_analog_3 <= lw_dat[15:0];
					 4: joystick_l_analog_4 <= lw_dat[15:0];
					 5: joystick_l_analog_5 <= lw_dat[15:0];
					15: case(lw_idx[7:4])
							 0: paddle_0 <= lw_dat[7:0];
							 1: paddle_1 <= lw_dat[7:0];
							 2: paddle_2 <= lw_dat[7:0];
							 3: paddle_3 <= lw_dat[7:0];
							 4: paddle_4 <= lw_dat[7:0];
							 5: paddle_5 <= lw_dat[7:0];
							 8: spinner_0 <= {~spinner_0[8],lw_dat[7:0]};
							 9: spinner_1 <= {~spinner_1[8],lw_dat[7:0]};
							10: spinner_2 <= {~spinner_2[8],lw_dat[7:0]};
							11: spinner_3 <= {~spinner_3[8],lw_dat[7:0]};
							12: spinner_4 <= {~spinner_4[8],lw_dat[7:0]};
							13: spinner_5 <= {~spinner_5[8],lw_dat[7:0]};
						endcase
				endcase
			'h3d: case(lw_idx[3:0])
					 0: joystick_r_analog_0 <= lw_dat[15:0];
					 1: joystick_r_analog_1 <= lw_dat[15:0];
					 2: joystick_r_analog_2 <= lw_dat[15:0];
					 3: joystick_r_analog_3 <= lw_dat[15:0];
					 4: joystick_r_analog_4 <= lw_dat[15:0];
					 5: joystick_r_analog_5 <= lw_dat[15:0];
				endcase
`ifdef MISTER_LW_KBM
			// the key frame, formed and toggled as the link's frame end forms it; the mouse's extension, then its
			// packet with bit 24's toggle; a trigger pair, a level
			'h05: if(!lw_idx) begin
					ps2_key <= {~ps2_key[10], lw_pressed, lw_extended, lw_dat[7:0]};
					if(lw_dat == 'hE012E07C) ps2_key[9:0] <= 'h37C; // prnscr pressed
					if(lw_dat == 'h7CE0F012) ps2_key[9:0] <= 'h17C; // prnscr released
					if(lw_dat == 'hF014F077) ps2_key[9:0] <= 'h377; // pause  pressed
				end
			'h04: case(lw_idx)
					0: ps2_mouse <= {~ps2_mouse[24], lw_dat[23:0]};
					1: ps2_mouse_ext <= lw_dat[15:0];
				endcase
			'h46: case(lw_idx)
					0: {joystick_rt_analog_0, joystick_lt_analog_0} <= lw_dat[15:0];
					1: {joystick_rt_analog_1, joystick_lt_analog_1} <= lw_dat[15:0];
					2: {joystick_rt_analog_2, joystick_lt_analog_2} <= lw_dat[15:0];
					3: {joystick_rt_analog_3, joystick_lt_analog_3} <= lw_dat[15:0];
					4: {joystick_rt_analog_4, joystick_lt_analog_4} <= lw_dat[15:0];
					5: {joystick_rt_analog_5, joystick_lt_analog_5} <= lw_dat[15:0];
				endcase
`endif
		endcase
	end
`endif
`endif
end


///////////////////////////////   PS2   ///////////////////////////////
generate
	if(PS2DIV) begin
		reg clk_ps2;
		always @(posedge clk_sys) begin
			integer cnt;
			cnt <= cnt + 1'd1;
			if(cnt == PS2DIV) begin
				clk_ps2 <= ~clk_ps2;
				cnt <= 0;
			end
		end

`ifndef MISTER_DE25
		reg  [7:0] kbd_data;
		reg        kbd_we;
		wire [8:0] kbd_data_host;
		reg        kbd_rd;
`endif

		ps2_device keyboard
		(
			.clk_sys(clk_sys),

			.wdata(kbd_data),
			.we(kbd_we),

			.ps2_clk(clk_ps2),
			.ps2_clk_out(ps2_kbd_clk_out),
			.ps2_dat_out(ps2_kbd_data_out),

			.ps2_clk_in(ps2_kbd_clk_in  || !PS2WE),
			.ps2_dat_in(ps2_kbd_data_in || !PS2WE),

			.rdata(kbd_data_host),
			.rd(kbd_rd)
		);

`ifndef MISTER_DE25
		reg  [7:0] mouse_data;
		reg        mouse_we;
		wire [8:0] mouse_data_host;
		reg        mouse_rd;
`endif

		ps2_device mouse
		(
			.clk_sys(clk_sys),

			.wdata(mouse_data),
			.we(mouse_we),

			.ps2_clk(clk_ps2),
			.ps2_clk_out(ps2_mouse_clk_out),
			.ps2_dat_out(ps2_mouse_data_out),

			.ps2_clk_in(ps2_mouse_clk_in  || !PS2WE),
			.ps2_dat_in(ps2_mouse_data_in || !PS2WE),

			.rdata(mouse_data_host),
			.rd(mouse_rd)
		);
	end
	else begin
		assign ps2_kbd_clk_out = 0;
		assign ps2_kbd_data_out = 0;
		assign ps2_mouse_clk_out = 0;
		assign ps2_mouse_data_out = 0;
`ifdef MISTER_DE25
		assign kbd_data_host = 0;
		assign mouse_data_host = 0;
`endif
	end
endgenerate

///////////////////////////////   DOWNLOADING   ///////////////////////////////

localparam FIO_FILE_TX      = 8'h53;
localparam FIO_FILE_TX_DAT  = 8'h54;
localparam FIO_FILE_INDEX   = 8'h55;
localparam FIO_FILE_INFO    = 8'h56;

reg [15:0] fp_dout;
always@(posedge clk_sys) begin : fio_block
	reg [15:0] cmd;
	reg  [2:0] cnt;
	reg        has_cmd;
	reg        wr;
	reg  [1:0] req_io;
	reg        skip_add;

	ioctl_rd <= 0;
	ioctl_wr <= wr;
	wr <= 0;

	if(~fp_enable) begin
		if(has_cmd && (cmd == FIO_FILE_TX)) begin
			{ioctl_upload, ioctl_download} <= req_io;
			{ioctl_rd, skip_add} <= req_io;
		end
		has_cmd <= 0;
	end
	else begin
		if(io_strobe) begin

			if(!has_cmd) begin
				cmd <= io_din;
				has_cmd <= 1;
				cnt <= 0;
				req_io <= 0;
			end else begin

				case(cmd)
					FIO_FILE_INFO:
						if(~cnt[1]) begin
							case(cnt)
								0: ioctl_file_ext[31:16] <= io_din;
								1: ioctl_file_ext[15:00] <= io_din;
							endcase
							cnt <= cnt + 1'd1;
						end

					FIO_FILE_INDEX:
						begin
							ioctl_index <= io_din[15:0];
						end

					FIO_FILE_TX:
						begin
							cnt <= cnt + 1'd1;
							case(cnt)
								0:	if(io_din[7:0]) begin
										ioctl_addr <= 0;
										req_io <= (io_din[7:0] == 8'hAA) ? 2'b10 : 2'b01;
									end
									else begin
										if(ioctl_download) ioctl_addr <= ioctl_addr + (WIDE ? 2'd2 : 2'd1);
										ioctl_download <= 0;
										ioctl_upload <= 0;
									end
								1: ioctl_addr[15:0]  <= io_din;
								2: ioctl_addr[26:16] <= io_din[10:0];
							endcase
						end

					FIO_FILE_TX_DAT:
						begin
							if(!skip_add) ioctl_addr <= ioctl_addr + (WIDE ? 2'd2 : 2'd1);
							skip_add <= 0;
							
							if(ioctl_download) begin
								ioctl_dout <= io_din[DW:0];
								wr <= 1;
							end
							else begin
								fp_dout <= ioctl_din;
								ioctl_rd <= 1;
							end
						end
				endcase
			end
		end
	end
end

endmodule

`undef LW_SD
`ifdef LW_EVT_X
`undef LW_EVT_X
`endif
`ifdef LW_OCRAM_EVT_X
`undef LW_OCRAM_EVT_X
`endif
`ifdef LW_UIO_FLAGS_X
`undef LW_UIO_FLAGS_X
`endif
`ifdef LW_OCRAM_BLK_HPS
`undef LW_OCRAM_BLK_HPS
`endif

//////////////////////////////////////////////////////////////////////////////////


module ps2_device #(parameter PS2_FIFO_BITS=5)
(
	input        clk_sys,

	input  [7:0] wdata,
	input        we,

	input        ps2_clk,
	output reg   ps2_clk_out,
	output reg   ps2_dat_out,
	output reg   tx_empty,

	input        ps2_clk_in,
	input        ps2_dat_in,

	output [8:0] rdata,
	input        rd
);


(* ramstyle = "logic" *) reg [7:0] fifo[1<<PS2_FIFO_BITS];

reg [PS2_FIFO_BITS-1:0] wptr;
reg [PS2_FIFO_BITS-1:0] rptr;

reg [2:0] rx_state = 0;
reg [3:0] tx_state = 0;

reg       has_data;
reg [7:0] data;
assign    rdata = {has_data, data};

always@(posedge clk_sys) begin
	reg [7:0] tx_byte;
	reg parity;
	reg r_inc;
	reg old_clk;
	reg [1:0] timeout;

	reg [3:0] rx_cnt;

	reg c1,c2,d1;

	tx_empty <= ((wptr == rptr) && (tx_state == 0));

	if(we && !has_data) begin
		fifo[wptr] <= wdata;
		wptr <= wptr + 1'd1;
	end

	if(rd) has_data <= 0;

	c1 <= ps2_clk_in;
	c2 <= c1;
	d1 <= ps2_dat_in;
	if(!rx_state && !tx_state && ~c2 && c1 && ~d1) begin
		rx_state <= rx_state + 1'b1;
		ps2_dat_out <= 1;
	end

	old_clk <= ps2_clk;
	if(~old_clk & ps2_clk) begin

		if(rx_state) begin
			case(rx_state)
				1: begin
						rx_state <= rx_state + 1'b1;
						rx_cnt <= 0;
					end

				2: begin
						if(rx_cnt <= 7) data <= {d1, data[7:1]};
						else rx_state <= rx_state + 1'b1;
						rx_cnt <= rx_cnt + 1'b1;
					end

				3: if(d1) begin
						rx_state <= rx_state + 1'b1;
						ps2_dat_out <= 0;
					end

				4: begin
						ps2_dat_out <= 1;
						has_data <= 1;
						rx_state <= 0;
						rptr     <= 0;
						wptr     <= 0;
					end
			endcase
		end else begin

			// transmitter is idle?
			if(tx_state == 0) begin
				// data in fifo present?
				if(c2 && c1 && d1 && wptr != rptr) begin

					timeout <= timeout - 1'd1;
					if(!timeout) begin
						tx_byte <= fifo[rptr];
						rptr <= rptr + 1'd1;

						// reset parity
						parity <= 1;

						// start transmitter
						tx_state <= 1;

						// put start bit on data line
						ps2_dat_out <= 0;			// start bit is 0
					end
				end
			end else begin

				// transmission of 8 data bits
				if((tx_state >= 1)&&(tx_state < 9)) begin
					ps2_dat_out <= tx_byte[0];	          // data bits
					tx_byte[6:0] <= tx_byte[7:1]; // shift down
					if(tx_byte[0])
						parity <= !parity;
				end

				// transmission of parity
				if(tx_state == 9) ps2_dat_out <= parity;

				// transmission of stop bit
				if(tx_state == 10) ps2_dat_out <= 1;    // stop bit is 1

				// advance state machine
				if(tx_state < 11) tx_state <= tx_state + 1'd1;
					else tx_state <= 0;
			end
		end
	end

	if(~old_clk & ps2_clk) ps2_clk_out <= 1;
	if(old_clk & ~ps2_clk) ps2_clk_out <= ((tx_state == 0) && (rx_state<2));

end

endmodule


///////////////// calc video parameters //////////////////
module video_calc
(
	input clk_100,
	input clk_vid,
	input clk_sys,

	input ce_pix,
	input de,
	input hs,
	input vs,
	input vs_hdmi,
	input f1,
	input new_vmode,
	input video_rotated,

	input       [4:0] par_num,
	output reg [15:0] dout
);

always @(posedge clk_sys) begin
	case(par_num)
		1: dout <= {video_rotated, |vid_int, vid_nres};
		2: dout <= vid_hcnt[15:0];
		3: dout <= vid_hcnt[31:16];
		4: dout <= vid_vcnt[15:0];
		5: dout <= vid_vcnt[31:16];
		6: dout <= vid_htime[15:0];
		7: dout <= vid_htime[31:16];
		8: dout <= vid_vtime[15:0];
		9: dout <= vid_vtime[31:16];
	  10: dout <= vid_pix[15:0];
	  11: dout <= vid_pix[31:16];
	  12: dout <= vid_vtime_hdmi[15:0];
	  13: dout <= vid_vtime_hdmi[31:16];
	  14: dout <= vid_ccnt[15:0];
	  15: dout <= vid_ccnt[31:16];
	  16: dout <= vid_pixrep;
	  17: dout <= vid_de_h;
	  18: dout <= vid_de_v;
	  19: dout <= vid_fclks[15:0];
	  20: dout <= {8'd0, vid_fclks[23:16]};
	  default dout <= 0;
	endcase
end

reg [31:0] vid_hcnt = 0;
reg [31:0] vid_vcnt = 0;
reg [31:0] vid_ccnt = 0;
reg  [7:0] vid_nres = 0;
reg  [1:0] vid_int  = 0;
reg  [7:0] vid_pixrep;
reg [15:0] vid_de_h;
reg  [7:0] vid_de_v;

// Exact clk_vid edges in one complete frame.
// Count once after startup or a timing change, then hold the result.
reg [23:0] vid_fclks = 0;

`ifdef MISTER_DE25
// MISTER_DE25: this block's registers with initial values, in a scope of the block's own outside it (Agilex 5
// ignores an initial value declared inside an always block); the scope keeps the names apart from the next block's.
if (1) begin : de25_vid_calc
reg old_vs = 0, old_hs = 0, old_hs_vclk = 0, old_de = 0, old_de_vclk = 0, old_de1 = 0, old_vmode = 0;
reg [3:0] resto = 0;
reg calch = 0;
`endif
always @(posedge clk_vid) begin
	integer hcnt;
	integer vcnt;
	integer ccnt;
	reg [7:0] pcnt;
	reg [7:0] de_v;
	reg [15:0] de_h;
`ifndef MISTER_DE25
	reg old_vs = 0, old_hs = 0, old_hs_vclk = 0, old_de = 0, old_de_vclk = 0, old_de1 = 0, old_vmode = 0;
	reg [3:0] resto = 0;
	reg calch = 0;
`endif

	if(resto == 1) vid_fclks <= vid_fclks + 1'd1;
	if(calch & de) ccnt <= ccnt + 1;
	pcnt <= pcnt + 1'd1;

	old_hs_vclk <= hs;
	de_h <= de_h + 1'd1;
	if(old_hs_vclk & ~hs) de_h <= 1;

	old_de_vclk <= de;
	if(calch & ~old_de_vclk & de) vid_de_h <= de_h;

	if(ce_pix) begin
		old_vs <= vs;
		old_hs <= hs;
		old_de <= de;
		old_de1 <= old_de;
		pcnt <= 1;

		if(~vs & ~old_de & de) vcnt <= vcnt + 1;
		if(calch & de) hcnt <= hcnt + 1;
		if(old_de & ~de) calch <= 0;
		if(~old_de1 & old_de) vid_pixrep <= pcnt;
		if(old_hs & ~hs) de_v <= de_v + 1'd1;
		if(calch & ~old_de & de) vid_de_v <= de_v;

		if(old_vs & ~vs) begin
			vid_int <= {vid_int[0],f1};
			if(~f1) begin
				// !f1 selects the same boundary once per complete frame.
				if(hcnt && vcnt) begin
					old_vmode <= new_vmode;

					//report new resolution after timeout
					if(resto) resto <= resto + 1'd1;
					if(vid_hcnt != hcnt || vid_vcnt != vcnt || old_vmode != new_vmode) begin
						resto <= 1;
						vid_fclks <= 0;
					end
					if(&resto) vid_nres <= vid_nres + 1'd1;
					vid_hcnt <= hcnt;
					vid_vcnt <= vcnt;
					vid_ccnt <= ccnt;
				end
				vcnt <= 0;
				hcnt <= 0;
				ccnt <= 0;
				calch <= 1;
				de_v <= 0;
			end
		end
	end
end
`ifdef MISTER_DE25
end
`endif

reg [31:0] vid_htime = 0;
reg [31:0] vid_vtime = 0;
reg [31:0] vid_pix = 0;

`ifdef MISTER_DE25
// MISTER_DE25: as de25_vid_calc, for this block's calch.
if (1) begin : de25_vid_time
reg calch = 0;
`endif
always @(posedge clk_100) begin
	integer vtime, htime, hcnt;
	reg old_vs, old_hs, old_vs2, old_hs2, old_de, old_de2;
`ifndef MISTER_DE25
	reg calch = 0;
`endif

	old_vs <= vs;
	old_hs <= hs;

	old_vs2 <= old_vs;
	old_hs2 <= old_hs;

	vtime <= vtime + 1'd1;
	htime <= htime + 1'd1;

	if(~old_vs2 & old_vs) begin
		vid_pix <= hcnt;
		vid_vtime <= vtime;
		vtime <= 0;
		hcnt <= 0;
	end

	if(old_vs2 & ~old_vs) calch <= 1;

	if(~old_hs2 & old_hs) begin
		vid_htime <= htime;
		htime <= 0;
	end

	old_de   <= de;
	old_de2  <= old_de;

	if(calch & old_de) hcnt <= hcnt + 1;
	if(old_de2 & ~old_de) calch <= 0;
end
`ifdef MISTER_DE25
end
`endif

reg [31:0] vid_vtime_hdmi;
always @(posedge clk_100) begin
	integer vtime;
	reg old_vs, old_vs2;

	old_vs <= vs_hdmi;
	old_vs2 <= old_vs;

	vtime <= vtime + 1'd1;

	if(~old_vs2 & old_vs) begin
		vid_vtime_hdmi <= vtime;
		vtime <= 0;
	end
end

endmodule

module confstr_rom #(parameter CONF_STR, STRLEN)
(
	input      clk_sys,
	input      [$clog2(STRLEN+1)-1:0] conf_addr,
	output reg [7:0] conf_byte
);

reg [7:0] rom[STRLEN];

initial begin
	if( CONF_STR=="" )
		$readmemh("cfgstr.hex",rom);
	else
		for(int i = 0; i < STRLEN; i++) rom[i] = CONF_STR[((STRLEN-i)*8)-1 -:8];
end

always @ (posedge clk_sys) conf_byte <= rom[conf_addr];

endmodule
