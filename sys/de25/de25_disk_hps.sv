// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_disk_hps.sv -- part of the DE25-Nano framework (sys/de25)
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

`ifdef MISTER_OCRAM_DISK

// hps_io with the disk lane behind its slots (docs/DE25-DISK.md): sys/hps_io.sv's module is hps_io_link in this
// build. Parameters and ports are hps_io's, in its order (tb/de25/disk.sh ports compares them).

module hps_io #(parameter CONF_STR, CONF_STR_BRAM=0, PS2DIV=0, WIDE=0, VDNUM=1, BLKSZ=2, PS2WE=0, STRLEN=$size(CONF_STR)>>3, F12KEYMOD=0, FFB=0)
(
	input             clk_sys,
	inout     [383:0] HPS_BUS,
	output     [31:0] joystick_0,
	output     [31:0] joystick_1,
	output     [31:0] joystick_2,
	output     [31:0] joystick_3,
	output     [31:0] joystick_4,
	output     [31:0] joystick_5,
	output     [15:0] joystick_l_analog_0,
	output     [15:0] joystick_l_analog_1,
	output     [15:0] joystick_l_analog_2,
	output     [15:0] joystick_l_analog_3,
	output     [15:0] joystick_l_analog_4,
	output     [15:0] joystick_l_analog_5,
	output     [15:0] joystick_r_analog_0,
	output     [15:0] joystick_r_analog_1,
	output     [15:0] joystick_r_analog_2,
	output     [15:0] joystick_r_analog_3,
	output     [15:0] joystick_r_analog_4,
	output     [15:0] joystick_r_analog_5,
	output      [7:0] joystick_lt_analog_0,
	output      [7:0] joystick_lt_analog_1,
	output      [7:0] joystick_lt_analog_2,
	output      [7:0] joystick_lt_analog_3,
	output      [7:0] joystick_lt_analog_4,
	output      [7:0] joystick_lt_analog_5,
	output      [7:0] joystick_rt_analog_0,
	output      [7:0] joystick_rt_analog_1,
	output      [7:0] joystick_rt_analog_2,
	output      [7:0] joystick_rt_analog_3,
	output      [7:0] joystick_rt_analog_4,
	output      [7:0] joystick_rt_analog_5,
	input      [15:0] joystick_0_rumble,
	input      [15:0] joystick_1_rumble,
	input      [15:0] joystick_2_rumble,
	input      [15:0] joystick_3_rumble,
	input      [15:0] joystick_4_rumble,
	input      [15:0] joystick_5_rumble,
	input      [55:0] joystick_0_ffb,
	input      [55:0] joystick_1_ffb,
	input      [55:0] joystick_2_ffb,
	input      [55:0] joystick_3_ffb,
	input      [55:0] joystick_4_ffb,
	input      [55:0] joystick_5_ffb,
	output      [7:0] paddle_0,
	output      [7:0] paddle_1,
	output      [7:0] paddle_2,
	output      [7:0] paddle_3,
	output      [7:0] paddle_4,
	output      [7:0] paddle_5,
	output      [8:0] spinner_0,
	output      [8:0] spinner_1,
	output      [8:0] spinner_2,
	output      [8:0] spinner_3,
	output      [8:0] spinner_4,
	output      [8:0] spinner_5,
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
	output     [10:0] ps2_key,
	output     [24:0] ps2_mouse,
	output     [15:0] ps2_mouse_ext,
	output      [1:0] buttons,
	output            forced_scandoubler,
	output            direct_video,
	input             video_rotated,
	input             new_vmode,
	inout      [21:0] gamma_bus,
	output     [127:0] status,
	input      [127:0] status_in,
	input              status_set,
	input       [15:0] status_menumask,
	input             info_req,
	input       [7:0] info,
	output     [VD:0] img_mounted,
	output            img_readonly,
	output     [63:0] img_size,
	input      [31:0] sd_lba[VDNUM],
	input       [5:0] sd_blk_cnt[VDNUM],
	input      [VD:0] sd_rd,
	input      [VD:0] sd_wr,
	output     [VD:0] sd_ack,
	output     [AW:0] sd_buff_addr,
	output     [DW:0] sd_buff_dout,
	input      [DW:0] sd_buff_din[VDNUM],
	output            sd_buff_wr,
	output            ioctl_download,
	output     [15:0] ioctl_index,
	output            ioctl_wr,
	output     [26:0] ioctl_addr,
	output     [DW:0] ioctl_dout,
	output            ioctl_upload,
	input             ioctl_upload_req,
	input       [7:0] ioctl_upload_index,
	input      [DW:0] ioctl_din,
	output            ioctl_rd,
	output     [31:0] ioctl_file_ext,
	input             ioctl_wait,
	output     [15:0] sdram_sz,
	output     [64:0] RTC,
	output     [32:0] TIMESTAMP,
	output      [7:0] uart_mode,
	output     [31:0] uart_speed,
	inout      [35:0] EXT_BUS
);

localparam DW = (WIDE) ? 15 : 7;
localparam AW = (WIDE) ? 12 : 13;
localparam VD = VDNUM-1;

`ifndef MISTER_OCRAM
ocram_disk_needs_MISTER_OCRAM ocram_guard();
`endif
`ifdef MISTER_DISABLE_SPI_BLK
ocram_disk_needs_the_link_block_commands blk_guard();   // a cut transfer ends over the link
`endif

wire [VD:0] l_rd, l_wr, l_ack;
wire [AW:0] l_addr;
wire [DW:0] l_dout;
wire        l_buff_wr;
wire        reply_v;
wire [15:0] reply;
wire [36:0] t_lane;
wire [86:0] f_lane;
wire [35:0] ext;

assign t_lane = HPS_BUS[131:95];
assign HPS_BUS[218:132] = f_lane;

// EXT_BUS goes through; while a cut transfer waits, the lane's reply to GET_SDSTAT takes the core's place on it
assign EXT_BUS[31:16] = ext[31:16];
assign EXT_BUS[35:33] = ext[35:33];
assign ext[32]        = reply_v | EXT_BUS[32];
assign ext[15:0]      = reply_v ? reply : EXT_BUS[15:0];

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
localparam integer BLKSZ_I = BLKSZ;

de25_disk_sys #(.VDNUM(VDNUM), .WIDE(WIDE), .BLKSZ(BLKSZ_I[2:0]), .GAP(DISK_GAP), .WGAP(DISK_WGAP)) disk
(
	.clk_sys(clk_sys),
	.sd_lba(sd_lba), .sd_blk_cnt(sd_blk_cnt), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_din(sd_buff_din), .sd_buff_wr(sd_buff_wr),
	.l_rd(l_rd), .l_wr(l_wr), .l_ack(l_ack), .l_addr(l_addr), .l_dout(l_dout), .l_buff_wr(l_buff_wr),
	.l_mounted(img_mounted),
	.io_enable(HPS_BUS[34]), .io_strobe(HPS_BUS[33]), .io_din(HPS_BUS[31:16]),
	.reply_v(reply_v), .reply(reply),
	.t_lane(t_lane), .f_lane(f_lane)
);

hps_io_link #(.CONF_STR(CONF_STR), .CONF_STR_BRAM(CONF_STR_BRAM), .PS2DIV(PS2DIV), .WIDE(WIDE), .VDNUM(VDNUM),
              .BLKSZ(BLKSZ), .PS2WE(PS2WE), .STRLEN(STRLEN), .F12KEYMOD(F12KEYMOD), .FFB(FFB)) link
(
	.sd_rd(l_rd), .sd_wr(l_wr), .sd_ack(l_ack),
	.sd_buff_addr(l_addr), .sd_buff_dout(l_dout), .sd_buff_wr(l_buff_wr),
	.EXT_BUS(ext),
	.*
);

endmodule

`endif
