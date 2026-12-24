# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano fabric pins the shell uses, read by Template_DE25.qsf (SOURCE_TCL_SCRIPT_FILE). The HPS I/O and EMIF
# pins are NOT here: they come from Altera's baseline, unchanged, through de25/baseline_hps.tcl.
#
# Every fact is checked against two sources: the board manual (Terasic DE25-Nano User Manual rev B, table 3-6 for
# the clocks and §3.7.1 for the keys, switches and LEDs) and Altera's baseline (baseline_a55.qsf, which assigns
# the same locations and I/O standards under its own port names). The I/O banks are listed by de25/tools/lint-a5.sh,
# which refuses any pin in an HPS or EMIF bank. The electrical settings beyond the I/O standard (current strength,
# slew rate, input termination) are the baseline's, so the pins are configured as the baseline configures them.
#
# pin   port         manual                  baseline                              bank  status
# V16   CLOCK1_50    CLOCK1_50, 50 MHz, 3.3V  pll_refclk_100 (100 MHz), 3.3-V LVCMOS  6C    location verified; FREQUENCY
#                                                                                         UNMEASURED (the two sources
#                                                                                         disagree), constrained at 10 ns
# C8    KEY[0]       KEY[0], 3.3-V LVCMOS     fpga_user_push_buttons[0]             6D    verified; active low (manual)
# C11   KEY[1]       KEY[1], 3.3-V LVCMOS     fpga_user_push_buttons[1]             6D    verified; active low (manual)
# DK24..DF27 SW[3:0] SW[0..3], 1.1V           fpga_user_switches[0..3], 1.1-V       2A_T  verified
# DF35..DP30 LED[7:0] LEDR[0..7], 1.1V        fpga_user_leds[0..7], 1.1-V           2A_T  verified; POLARITY UNMEASURED
#                                                                                         (sys_top_de25 drives the DE10's
#                                                                                         map, high = lit assumed)
# R11..BL2 SDRAM_*     DRAM_*, 1.8V (golden_top)  - (unused)                          6G/6H locations agree in two golden_top
#                                                                                         copies; manual table UNCHECKED
# CH6..CE19 ADC_BUS[3:0]  ADC_*, 3.3-V LVCMOS   - (unused)                          6A/6B manual table 3-17, golden_top and
#                                                                                         Terasic's ADC_RTL demo agree
#
# Route A (docs/DE25-VIDEO-INTERFACE.md): BF23 (CLOCK2_50) is the bridge clock, the core's CLK_50M and the
# reference of every PLL but pll_pix; V16 (CLOCK1_50) is pll_pix's alone. Not assigned: CLOCK0_50 (DJ35), the GPIO
# headers, the fabric LPDDR4B.

# the clocks (manual table 3-6): BF23 in bank 6E, V16 in 6C
set_location_assignment PIN_BF23 -to CLOCK2_50
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK2_50
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK2_50
set_location_assignment PIN_V16 -to CLOCK1_50
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK1_50
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK1_50

# the push-buttons, active low and debounced on the board (manual §3.7.1)
set_location_assignment PIN_C8 -to KEY[0]
set_location_assignment PIN_C11 -to KEY[1]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to KEY[*]
set_instance_assignment -name INPUT_TERMINATION OFF -to KEY[*]

# the slide switches (manual §3.7.1)
set_location_assignment PIN_DK24 -to SW[0]
set_location_assignment PIN_DD24 -to SW[1]
set_location_assignment PIN_DD27 -to SW[2]
set_location_assignment PIN_DF27 -to SW[3]
set_instance_assignment -name IO_STANDARD "1.1-V" -to SW[*]
set_instance_assignment -name INPUT_TERMINATION OFF -to SW[*]

# the LEDs (manual §3.7.1: LEDR[0..7])
set_location_assignment PIN_DF35 -to LED[0]
set_location_assignment PIN_DJ32 -to LED[1]
set_location_assignment PIN_DN22 -to LED[2]
set_location_assignment PIN_DP23 -to LED[3]
set_location_assignment PIN_DN25 -to LED[4]
set_location_assignment PIN_DP25 -to LED[5]
set_location_assignment PIN_DJ27 -to LED[6]
set_location_assignment PIN_DP30 -to LED[7]
set_instance_assignment -name IO_STANDARD "1.1-V" -to LED[*]
set_instance_assignment -name CURRENT_STRENGTH_NEW "MAXIMUM CURRENT" -to LED[*]
set_instance_assignment -name SLEW_RATE 1 -to LED[*]

# The ADV7513 (manual tables 3-7 and 3-13): every pin 3.3 V LVCMOS in banks 6E/6F (compile 1's pin report), except
# HDMI_TX_CLK, DJ24, "1.1-V" in bank 2A_T, against the manual's "3.3 V": the bank's supply in our pin report, the
# vendor's own project qsf and Buildroot's docs/de25-base-image.md agree (unverified on a board: S6, the ADV7513 and a
# 1.1 V clock swing). HDMI_TX_INT is an input (the ADV7513 drives it open-drain). The pixel outputs' last register is
# the I/O cell's.
set_location_assignment PIN_AV19 -to HDMI_TX_D[0]
set_location_assignment PIN_AT11 -to HDMI_TX_D[1]
set_location_assignment PIN_BE11 -to HDMI_TX_D[2]
set_location_assignment PIN_AV14 -to HDMI_TX_D[3]
set_location_assignment PIN_AT19 -to HDMI_TX_D[4]
set_location_assignment PIN_AT14 -to HDMI_TX_D[5]
set_location_assignment PIN_AV16 -to HDMI_TX_D[6]
set_location_assignment PIN_AV11 -to HDMI_TX_D[7]
set_location_assignment PIN_BH11 -to HDMI_TX_D[8]
set_location_assignment PIN_BE14 -to HDMI_TX_D[9]
set_location_assignment PIN_BE19 -to HDMI_TX_D[10]
set_location_assignment PIN_BH14 -to HDMI_TX_D[11]
set_location_assignment PIN_BV6 -to HDMI_TX_D[12]
set_location_assignment PIN_BJ23 -to HDMI_TX_D[13]
set_location_assignment PIN_BV4 -to HDMI_TX_D[14]
set_location_assignment PIN_BU23 -to HDMI_TX_D[15]
set_location_assignment PIN_BH16 -to HDMI_TX_D[16]
set_location_assignment PIN_DA1 -to HDMI_TX_D[17]
set_location_assignment PIN_BH19 -to HDMI_TX_D[18]
set_location_assignment PIN_CP2 -to HDMI_TX_D[19]
set_location_assignment PIN_CM1 -to HDMI_TX_D[20]
set_location_assignment PIN_DA2 -to HDMI_TX_D[21]
set_location_assignment PIN_CP1 -to HDMI_TX_D[22]
set_location_assignment PIN_CU2 -to HDMI_TX_D[23]
set_location_assignment PIN_CJ2 -to HDMI_TX_DE
set_location_assignment PIN_BR11 -to HDMI_TX_HS
set_location_assignment PIN_BR14 -to HDMI_TX_VS
set_location_assignment PIN_CF2 -to HDMI_TX_INT
set_location_assignment PIN_CB2 -to HDMI_I2S
set_location_assignment PIN_CF1 -to HDMI_MCLK
set_location_assignment PIN_BR6 -to HDMI_LRCLK
set_location_assignment PIN_BW1 -to HDMI_SCLK
set_location_assignment PIN_BT1 -to HDMI_I2C_SCL
set_location_assignment PIN_BW2 -to HDMI_I2C_SDA
set_location_assignment PIN_DJ24 -to HDMI_TX_CLK
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_TX_D[*]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_TX_DE
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_TX_HS
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_TX_VS
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_TX_INT
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_I2S
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_MCLK
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_LRCLK
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_SCLK
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_I2C_SCL
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to HDMI_I2C_SDA
# the MIPI connector's I2C (manual table 3-7, bank 6F), the Si5332's at 0x6A: driven with MISTER_DE25_SI5332
set_location_assignment PIN_BP2 -to CAM_I2C_SCL
set_location_assignment PIN_BP1 -to CAM_I2C_SDA
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CAM_I2C_SCL
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CAM_I2C_SDA
set_instance_assignment -name IO_STANDARD "1.1-V" -to HDMI_TX_CLK
set_instance_assignment -name INPUT_TERMINATION OFF -to HDMI_TX_INT
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to HDMI_TX_D[*]
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to HDMI_TX_DE
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to HDMI_TX_HS
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to HDMI_TX_VS

# the on-board SDRAM: two 64 MB IS42VM16320G chips, 1.8 V, banks 6G and 6H, unused by the baseline. Locations agree
# across two independent ports' copies of Terasic's golden_top.qsf (DRAM_* there; DRAM_CS_n[1] is SDRAM_nCS2).
# The I/O registers are MiSTer's sys.tcl: a core's SDRAM controller relies on registers in the I/O block, not on an
# SDC for these pins.
set_location_assignment PIN_R11 -to SDRAM_CLK
set_location_assignment PIN_AE8 -to SDRAM_CKE
set_location_assignment PIN_AC1 -to SDRAM_A[0]
set_location_assignment PIN_AH6 -to SDRAM_A[1]
set_location_assignment PIN_AC2 -to SDRAM_A[2]
set_location_assignment PIN_R8 -to SDRAM_A[3]
set_location_assignment PIN_AE11 -to SDRAM_A[4]
set_location_assignment PIN_AH14 -to SDRAM_A[5]
set_location_assignment PIN_V4 -to SDRAM_A[6]
set_location_assignment PIN_AG26 -to SDRAM_A[7]
set_location_assignment PIN_AG23 -to SDRAM_A[8]
set_location_assignment PIN_V11 -to SDRAM_A[9]
set_location_assignment PIN_BE8 -to SDRAM_A[10]
set_location_assignment PIN_R6 -to SDRAM_A[11]
set_location_assignment PIN_AH11 -to SDRAM_A[12]
set_location_assignment PIN_AT6 -to SDRAM_BA[0]
set_location_assignment PIN_AV4 -to SDRAM_BA[1]
set_location_assignment PIN_AU1 -to SDRAM_DQ[0]
set_location_assignment PIN_AJ1 -to SDRAM_DQ[1]
set_location_assignment PIN_BA1 -to SDRAM_DQ[2]
set_location_assignment PIN_AP1 -to SDRAM_DQ[3]
set_location_assignment PIN_AM2 -to SDRAM_DQ[4]
set_location_assignment PIN_BL1 -to SDRAM_DQ[5]
set_location_assignment PIN_AJ2 -to SDRAM_DQ[6]
set_location_assignment PIN_AP2 -to SDRAM_DQ[7]
set_location_assignment PIN_BH4 -to SDRAM_DQ[8]
set_location_assignment PIN_AH4 -to SDRAM_DQ[9]
set_location_assignment PIN_BH6 -to SDRAM_DQ[10]
set_location_assignment PIN_AU2 -to SDRAM_DQ[11]
set_location_assignment PIN_BE6 -to SDRAM_DQ[12]
set_location_assignment PIN_BD2 -to SDRAM_DQ[13]
set_location_assignment PIN_BG2 -to SDRAM_DQ[14]
set_location_assignment PIN_BL2 -to SDRAM_DQ[15]
set_location_assignment PIN_BD1 -to SDRAM_DQML
set_location_assignment PIN_AT8 -to SDRAM_DQMH
set_location_assignment PIN_AF1 -to SDRAM_nCS
set_location_assignment PIN_AE14 -to SDRAM_nCS2
set_location_assignment PIN_AV6 -to SDRAM_nWE
set_location_assignment PIN_AE6 -to SDRAM_nCAS
set_location_assignment PIN_V6 -to SDRAM_nRAS
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_CLK
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_CKE
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_A[*]
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_BA[*]
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_DQ[*]
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_DQML
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_DQMH
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_nCS
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_nCS2
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_nWE
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_nCAS
set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to SDRAM_nRAS
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to SDRAM_*
set_instance_assignment -name FAST_OUTPUT_ENABLE_REGISTER ON -to SDRAM_DQ[*]
set_instance_assignment -name FAST_INPUT_REGISTER ON -to SDRAM_DQ[*]
set_instance_assignment -name ALLOW_SYNCH_CTRL_USAGE OFF -to *|SDRAM_*

# the ADC, a TLA2518 on header J5 (docs/DE25-ADC.md): SCK, SDO (from the chip), SDI (to the chip), CS_n
set_location_assignment PIN_CH6 -to ADC_BUS[3]
set_location_assignment PIN_CH19 -to ADC_BUS[2]
set_location_assignment PIN_CR8 -to ADC_BUS[1]
set_location_assignment PIN_CE19 -to ADC_BUS[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to ADC_BUS[*]
