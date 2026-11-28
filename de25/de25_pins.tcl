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
# BF23  CLOCK2_50    CLOCK2_50, 50 MHz, 3.3V  not assigned                          6E    verified by the manual alone
#                                                                                         (also the third-party qsf)
# C8    KEY[0]       KEY[0], 3.3-V LVCMOS     fpga_user_push_buttons[0]             6D    verified
# C11   KEY[1]       KEY[1], 3.3-V LVCMOS     fpga_user_push_buttons[1]             6D    verified
# DK24..DF27 SW[3:0] SW[0..3], 1.1V           fpga_user_switches[0..3], 1.1-V       2A_T  verified
# DF35..DP30 LED[7:0] LEDR[0..7], 1.1V        fpga_user_leds[0..7], 1.1-V           2A_T  verified
#
# Not assigned in this revision: CLOCK0_50 (DJ35), the HDMI transmitter and its I2S/I2C, the on-board SDRAM (two
# chips; its pins sit in banks 6G/6H, which the baseline leaves unassigned, and a third-party port measured them
# moving the HPS IO hash), the GPIO headers, the fabric LPDDR4B.

# the clocks (manual table 3-6)
set_location_assignment PIN_V16 -to CLOCK1_50
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK1_50
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK1_50
set_location_assignment PIN_BF23 -to CLOCK2_50
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK2_50
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK2_50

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
