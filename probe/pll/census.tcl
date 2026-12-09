# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pll: every IOPLL location of the device, from the Interface Planner on a synthesized probe revision.
# quartus_fit -t probe/pll/census.tcl REVISION
set rev [lindex $quartus(args) 0]
project_open Template_DE25 -revision $rev
load_package periph
if {[catch {blueprint::initialize} r]} { puts "initialize: $r"; catch {blueprint::initialize -read_settings_files on} r; puts "retry: $r" }
if {[catch {periph::update_plan} r]} { puts "update_plan: $r" }
# each IOPLL location: its name, type, placed cells and properties (CAN_CASCADE among them, if listed)
if {[catch {periph::get_locations -type IOPLL} ids] && [catch {periph::get_placements} ids]} { puts "no ids: $ids"; set ids {} }
puts "ids: $ids"
foreach id $ids {
	set n [periph::get_location_info -name $id]; set t [periph::get_location_info -type $id]
	catch {periph::get_location_info -placed_cells $id} pc
	puts "== $id $n type=$t placed=$pc"
	if {![catch {periph::get_location_info -properties $id} pr]} { puts $pr }
}
catch {blueprint::shutdown}
project_close
