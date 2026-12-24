#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Does this timing report say that timing is met? sh and awk only: build.sh runs it in the Quartus container too.
# usage: sh de25/tools/sta-verdict.sh STA_RPT
# exit:  0 met   3 not met   2 no such report, not a whole one, or one without a readable verdict
# Not met: Warning 332148, or Fail on "Timing Closure" or a row indented below it in the Design Closure Summary.
# That panel's other rows (Design Closure, Design Assistant, Unconstrained Paths) read Fail on good cores.
set -eu
[ $# -eq 1 ] || { echo "usage: sta-verdict.sh STA_RPT" >&2; exit 2; }
[ -f "$1" ] || { echo "sta-verdict: no timing report $1"; exit 2; }
awk -v rpt="$1" '
function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
function indent(s) { match(s, /^ */); return RLENGTH }
NR == 1 && /^Timing Analyzer report for / { head = 1 }
/^Info: Quartus Prime Timing Analyzer was successful\./ { whole = 1 }
/^[ \t]*(Critical )?Warning \(332148\)/ { missed = 1 }
/^;/ { n = split($0, f, ";") } !/^;/ { n = 0 }
/^[ \t\r]*$/ { panel = "" }
n == 3 { panel = trim(f[2]); next }
panel == "Design Closure Summary" && n == 4 {
	if (trim(f[2]) == "Timing Closure") { closure = trim(f[3]); at = indent(f[2]); below = 1 }
	else if (below && indent(f[2]) <= at) below = 0
	if (below && trim(f[3]) == "Fail") fails = fails (fails == "" ? "" : ", ") trim(f[2])
}
END {
	if (!head || !whole) { print "sta-verdict: " rpt " is not a whole timing report (its first line, or \"was successful\", is missing)"; exit 2 }
	if (closure != "Pass" && closure != "Fail") { print "sta-verdict: " rpt " has no readable Timing Closure row"; exit 2 }
	if (missed || fails != "") {
		print "timing NOT MET (" (missed ? "332148" : "") (missed && fails != "" ? "; " : "") (fails == "" ? "" : "Fail: " fails) ")"
		exit 3
	}
	print "timing met"
}' "$1"
