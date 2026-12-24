# SPDX-License-Identifier: GPL-3.0-or-later
# MiSTer's SDRAM module on the GPIO 1 header (JP2) as the second SDRAM bus (MISTER_DUAL_SDRAM; docs/DE25.md, "A second
# SDRAM bus"). A dual-SDRAM qsf sources this after de25_pins.tcl and sets the macro itself (lint-a5.sh (G) checks both).
# Header pin n carries what sys/sys.tcl puts on the DE10-Nano's GPIO 0 pin n (FPGA pins: manual table 3-12).
set_location_assignment PIN_BV14 -to SDRAM2_DQ[0]
set_location_assignment PIN_CG26 -to SDRAM2_DQ[1]
set_location_assignment PIN_DM2 -to SDRAM2_DQ[3]
set_location_assignment PIN_CD23 -to SDRAM2_DQ[2]
set_location_assignment PIN_CG23 -to SDRAM2_DQ[5]
set_location_assignment PIN_CE14 -to SDRAM2_DQ[4]
set_location_assignment PIN_CA23 -to SDRAM2_DQ[7]
set_location_assignment PIN_CH16 -to SDRAM2_DQ[6]
set_location_assignment PIN_CV16 -to SDRAM2_DQ[14]
set_location_assignment PIN_CH14 -to SDRAM2_DQ[15]
set_location_assignment PIN_CR6 -to SDRAM2_DQ[13]
set_location_assignment PIN_CH11 -to SDRAM2_DQ[12]
set_location_assignment PIN_CV6 -to SDRAM2_DQ[11]
set_location_assignment PIN_CR14 -to SDRAM2_DQ[10]
set_location_assignment PIN_CR19 -to SDRAM2_DQ[9]
set_location_assignment PIN_CR11 -to SDRAM2_DQ[8]
set_location_assignment PIN_CV19 -to SDRAM2_A[12]
set_location_assignment PIN_CV11 -to SDRAM2_CLK
set_location_assignment PIN_CV14 -to SDRAM2_A[9]
set_location_assignment PIN_DJ3 -to SDRAM2_A[11]
set_location_assignment PIN_DF3 -to SDRAM2_A[7]
set_location_assignment PIN_DN2 -to SDRAM2_A[8]
set_location_assignment PIN_CV4 -to SDRAM2_A[5]
set_location_assignment PIN_DD3 -to SDRAM2_A[6]
set_location_assignment PIN_CE11 -to SDRAM2_nWE
set_location_assignment PIN_CE8 -to SDRAM2_A[4]
set_location_assignment PIN_DE1 -to SDRAM2_nCAS
set_location_assignment PIN_DH1 -to SDRAM2_nRAS
set_location_assignment PIN_DH2 -to SDRAM2_nCS
set_location_assignment PIN_CH4 -to SDRAM2_BA[0]
set_location_assignment PIN_DC2 -to SDRAM2_BA[1]
set_location_assignment PIN_DC1 -to SDRAM2_A[10]
set_location_assignment PIN_BV19 -to SDRAM2_A[0]
set_location_assignment PIN_CE6 -to SDRAM2_A[1]
set_location_assignment PIN_BV11 -to SDRAM2_A[2]
set_location_assignment PIN_BV16 -to SDRAM2_A[3]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_CLK
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_A[*]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_BA[*]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_DQ[*]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_nCS
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_nWE
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_nCAS
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to SDRAM2_nRAS
# 6 mA: the errata (825514, 2.7.4) allows 15 to 20 switching 3.3 V outputs a bank at 6 mA, 9 to 12 at 12 mA; JP2 has 18
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_A[*]
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_BA[*]
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_DQ[*]
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_nCS
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_nWE
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_nCAS
set_instance_assignment -name CURRENT_STRENGTH_NEW 6MA -to SDRAM2_nRAS
# the I/O cells' registers, as sys/sys_dual_sdram.tcl: a controller relies on them
set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to SDRAM2_*
set_instance_assignment -name FAST_OUTPUT_ENABLE_REGISTER ON -to SDRAM2_DQ[*]
set_instance_assignment -name FAST_INPUT_REGISTER ON -to SDRAM2_DQ[*]
set_instance_assignment -name ALLOW_SYNCH_CTRL_USAGE OFF -to *|SDRAM2_*
# the data pins alone, as sys/sys_dual_sdram.tcl: a bus nobody drives reads all ones (HVIO pulls up input buffers only)
set_instance_assignment -name WEAK_PULL_UP_RESISTOR ON -to SDRAM2_DQ[*]
