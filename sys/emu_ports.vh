`ifndef SYS_LW_CAPS
// CONF_STR field-1 token for the LW window sys_top builds with MISTER_LW, with its trailing comma, then a
// concatenation comma: write `"NAME;", `SYS_LW_CAPS "rest of field 1;"`. Without MISTER_LW it expands to nothing,
// so CONF_STR is the stock string byte for byte. The token is the same whatever blocks are built: the window's
// directory lists the blocks and declares their lines.
`ifdef MISTER_LW
`define SYS_LW_CAPS "AXI:40000:80000:LW,",
`else
`define SYS_LW_CAPS
`endif
`endif

//Master input clock
input         CLK_50M,

`ifdef MISTER_DE25
// BF23 running from user mode (CLK_50M starts at the release) and the reset of an IOPLL that takes it.
// An IOPLL at an HVIO site takes this pair, its outputs gated until CLK_50M runs (de25/CLAUDE.md).
input         PLL_REFCLK,
input         PLL_REFRST,
`ifdef MISTER_DE25_CASC
// A core pll referenced from pll_pix (de25/core_casc): refused on route A, sys_top_de25 stops elaboration (a core
// clock may not follow V16's trims); a cascaded core clock comes from pll_up on BF23 (MISTER_DE25_UP, de25/core_up).
input         PLL_CASCCLK,
input         PLL_CASCLOCKED,
`endif
`ifdef MISTER_DE25_UP
// A core whose pll is cascaded from the framework's pll_up on BF23 (de25/core_up): its reference, and pll_up's
// locked for the core IOPLL's permit_cal. Both PLLs sit at IO96B sites (docs/DE25_PLL.md, "A closer core clock").
input         PLL_UPCLK,
input         PLL_UPLOCKED,
`endif
`ifdef MISTER_DE25_RATES
// de25_rates' four shell signals, all on CLK_50M: the turn to reconfigure a PLL, its status page, the bench's word
output        RATE_REQ,
input         RATE_GNT,
output [223:0] RATE_STAT,
input  [31:0] RATE_CTL,
`endif
`endif

//Async reset from top-level module.
//Can be used as initial reset.
input         RESET,

//Must be passed to hps_io module
`ifdef MISTER_LW
inout [383:0] HPS_BUS,
`else
inout  [45:0] HPS_BUS,
`endif

`ifdef MISTER_LW_WORDS
// WORDS block (lw_words.sv), MISTER_LW_WORDS = N roles: each role's descriptor {dir[24], protocol[23:16], use[15:0]}
// (constants) and read value, role i at [32i +: 32]; a write role's store as one pulse, all on clk_sys
output [32*`MISTER_LW_WORDS-1:0] LW_WORDS_ROLE,
output [32*`MISTER_LW_WORDS-1:0] LW_WORDS_RD,
input         LW_WORDS_WE,
input   [3:0] LW_WORDS_WI,
input  [31:0] LW_WORDS_WD,
`endif

//Base video clock. Usually equals to CLK_SYS.
output        CLK_VIDEO,

//Multiple resolutions are supported using different CE_PIXEL rates.
//Must be based on CLK_VIDEO
output        CE_PIXEL,

//Video aspect ratio for HDMI. Most retro systems have ratio 4:3.
//if VIDEO_ARX[12] or VIDEO_ARY[12] is set then [11:0] contains scaled size instead of aspect ratio.
output [12:0] VIDEO_ARX,
output [12:0] VIDEO_ARY,

output  [7:0] VGA_R,
output  [7:0] VGA_G,
output  [7:0] VGA_B,
output        VGA_HS,
output        VGA_VS,
output        VGA_DE,    // = ~(VBlank | HBlank)
output        VGA_F1,
output [1:0]  VGA_SL,
output        VGA_SCALER, // Force VGA scaler
output        VGA_DISABLE, // analog out is off

input  [11:0] HDMI_WIDTH,
input  [11:0] HDMI_HEIGHT,
output        HDMI_FREEZE,
output        HDMI_BLACKOUT,
output        HDMI_BOB_DEINT,

input   [5:0] LFB_FMT,
input  [31:0] LFB_BASE,
input  [11:0] LFB_WIDTH,
input  [11:0] LFB_HEIGHT,
input  [13:0] LFB_STRIDE,

`ifdef MISTER_FB
// Use framebuffer in DDRAM
// FB_FORMAT:
//    [2:0] : 011=8bpp(palette) 100=16bpp 101=24bpp 110=32bpp
//    [3]   : 0=16bits 565 1=16bits 1555
//    [4]   : 0=RGB  1=BGR (for 16/24/32 modes)
//
// FB_STRIDE either 0 (rounded to 256 bytes) or multiple of pixel size (in bytes)
output        FB_EN,
output  [4:0] FB_FORMAT,
output [11:0] FB_WIDTH,
output [11:0] FB_HEIGHT,
output [31:0] FB_BASE,
output [13:0] FB_STRIDE,
input         FB_VBL,
input         FB_LL,
output        FB_FORCE_BLANK,

`ifdef MISTER_FB_PALETTE
// Palette control for 8bit modes.
// Ignored for other video modes.
output        FB_PAL_CLK,
output  [7:0] FB_PAL_ADDR,
output [23:0] FB_PAL_DOUT,
input  [23:0] FB_PAL_DIN,
output        FB_PAL_WR,
`endif
`endif

output        LED_USER,  // 1 - ON, 0 - OFF.

// b[1]: 0 - LED status is system status OR'd with b[0]
//       1 - LED status is controled solely by b[0]
// hint: supply 2'b00 to let the system control the LED.
output  [1:0] LED_POWER,
output  [1:0] LED_DISK,

// I/O board button press simulation (active high)
// b[1]: user button
// b[0]: osd button
output  [1:0] BUTTONS,

input         CLK_AUDIO, // 24.576 MHz
output [15:0] AUDIO_L,
output [15:0] AUDIO_R,
output        AUDIO_S,   // 1 - signed audio samples, 0 - unsigned
output  [1:0] AUDIO_MIX, // 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

//ADC
inout   [3:0] ADC_BUS,

//SD-SPI
output        SD_SCK,
output        SD_MOSI,
input         SD_MISO,
output        SD_CS,
input         SD_CD,

//High latency DDR3 RAM interface
//Use for non-critical time purposes
output        DDRAM_CLK,
input         DDRAM_BUSY,
output  [7:0] DDRAM_BURSTCNT,
output [28:0] DDRAM_ADDR,
input  [63:0] DDRAM_DOUT,
input         DDRAM_DOUT_READY,
output        DDRAM_RD,
output [63:0] DDRAM_DIN,
output  [7:0] DDRAM_BE,
output        DDRAM_WE,

`ifdef MISTER_DE25
`ifdef MISTER_DE25_DDRAM2
//DE25: a second port of DDRAM's shape on the board's fabric-side LPDDR4 (1 GiB), which the core has to itself.
//DDRAM2_ADDR counts 8-byte words from that memory's start. BUSY is high until the memory has calibrated.
output        DDRAM2_CLK,
input         DDRAM2_BUSY,
output  [7:0] DDRAM2_BURSTCNT,
output [28:0] DDRAM2_ADDR,
input  [63:0] DDRAM2_DOUT,
input         DDRAM2_DOUT_READY,
output        DDRAM2_RD,
output [63:0] DDRAM2_DIN,
output  [7:0] DDRAM2_BE,
output        DDRAM2_WE,
`endif
`endif

//SDRAM interface with lower latency
output        SDRAM_CLK,
output        SDRAM_CKE,
output [12:0] SDRAM_A,
output  [1:0] SDRAM_BA,
inout  [15:0] SDRAM_DQ,
output        SDRAM_DQML,
output        SDRAM_DQMH,
output        SDRAM_nCS,
output        SDRAM_nCAS,
output        SDRAM_nRAS,
output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
//Secondary SDRAM
//Set all output SDRAM_* signals to Z ASAP if SDRAM2_EN is 0
input         SDRAM2_EN,
output        SDRAM2_CLK,
output [12:0] SDRAM2_A,
output  [1:0] SDRAM2_BA,
inout  [15:0] SDRAM2_DQ,
output        SDRAM2_nCS,
output        SDRAM2_nCAS,
output        SDRAM2_nRAS,
output        SDRAM2_nWE,
`endif

input         UART_CTS,
output        UART_RTS,
input         UART_RXD,
output        UART_TXD,
output        UART_DTR,
input         UART_DSR,

// Open-drain User port.
// 0 - D+/RX
// 1 - D-/TX
// 2..6 - USR2..USR6
// Set USER_OUT to 1 to read from USER_IN.
input   [6:0] USER_IN,
output  [6:0] USER_OUT,

input         OSD_STATUS
