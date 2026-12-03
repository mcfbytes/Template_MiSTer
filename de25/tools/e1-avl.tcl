# SPDX-License-Identifier: GPL-3.0-or-later
# E1: does pll_pix's core_avl_* port have a driver from the stub? Run on the fitted project, before its qdb is cleaned:
#   de25/tools/quartus-run.sh quartus_sta -t de25/tools/e1-avl.tcl
project_open Template_DE25 -revision Template_DE25_E1
create_timing_netlist
read_sdc
update_timing_netlist
set regs [get_registers -nowarn {*e1_stub*avl_address*}]
puts "e1-avl: [get_collection_size $regs] stub avl_address registers"
foreach_in_collection p [get_timing_paths -from $regs -npaths 20 -nworst 1] {
	puts "e1-avl: path to [get_node_info -name [get_path_info $p -to]] slack [get_path_info $p -slack]"
}
set pins [get_pins -compatibility_mode -nowarn {*pll_pix*core_avl*}]
puts "e1-avl: [get_collection_size $pins] pll_pix core_avl pins"
foreach_in_collection n $pins { puts "e1-avl: pin [get_node_info -name $n]" }
delete_timing_netlist
project_close
