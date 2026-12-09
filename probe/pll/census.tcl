# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pll: every IOPLL location of the device and its properties, from a fitted revision's snapshot (Interface
# Planner). quartus_fit -t probe/pll/census.tcl REVISION
set rev [lindex $quartus(args) 0]
project_open Template_DE25 -revision $rev
load_package periph
blueprint::initialize -load_compiler_snapshot
puts "== location types"
catch {periph::report_location_types} r; puts $r
foreach t {IOPLL iopll PLL} {
	if {[catch {periph::report_locations $t} r]} { puts "report_locations $t: $r"; continue }
	puts "== report_locations $t"; puts $r
}
blueprint::shutdown
project_close
