#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# What a timing report says about its own worth: is timing met, was every SDC constraint applied, has every clock a
# constraint? sh and awk only: build.sh runs it in the Quartus container too.
# usage: sh de25/tools/sta-verdict.sh STA_RPT [ALLOW]
#   ALLOW  a core's accepted SDC messages, one per line as this script prints them (# starts a comment line); a line
#          accepts the message of one SDC line, so the same words from two need two
# exit:  0 all three   3 timing not met   1 a constraint not applied or a clock without one (timing met or not)
#        2 no such report, not a whole one, or one without a readable verdict
# Timing is not met: Warning 332148, or Fail on "Timing Closure" or a row indented below it in the Design Closure
# Summary. That panel's other rows (Design Closure, Design Assistant, Unconstrained Paths) read Fail on good cores.
# A constraint is not applied: a Critical Warning or Error an SDC file posts itself ("<name>.sdc: ..."), or Quartus's
# "Ignored ..." or "... accepted but has some problems at <name>.sdc(LINE)" (332049, 332174; 332054), or an SDC file it
# did not read to its end: a Tcl error (332000), Read_sdc failed (332008), no such file (332012). A clock has none: Illegal or Unconstrained Clocks not 0; the
# nodes are Warning 332060's.
set -eu
[ $# -eq 1 ] || [ $# -eq 2 ] || { echo "usage: sta-verdict.sh STA_RPT [ALLOW]" >&2; exit 2; }
[ -f "$1" ] || { echo "sta-verdict: no timing report $1"; exit 2; }
[ $# -eq 1 ] || [ -f "$2" ] || { echo "sta-verdict: no allow file $2"; exit 2; }
awk -v rpt="$1" -v allow="${2:-}" '
function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
function indent(s) { match(s, /^ */); return RLENGTH }
BEGIN {
	while (allow != "" && (getline line < allow) > 0) { line = trim(line); if (line != "" && line !~ /^#/) ok[line]++ }
}
NR == 1 && /^Timing Analyzer report for / { head = 1 }
/^Info: Quartus Prime Timing Analyzer was successful\./ { whole = 1 }
/^[ \t]*(Critical )?Warning \(332148\)/ { missed = 1 }
/^[ \t]*(Critical Warning|Error)( \([0-9]+\))?: [^ ]+\.sdc: / || /^[ \t]*(Critical )?Warning \(332(049|054|174)\): .*\.sdc\([0-9]+\)/ ||
/^[ \t]*(Error|(Critical )?Warning) \(332(000|008|012)\): / {
	m = trim($0); sub(/^[A-Z][A-Za-z ]*(\([0-9]+\))?: /, "", m)
	sub(/ File: [^ ]+ Line: [0-9]+$/, "", m); site = m; sub(/\.sdc\([0-9]+\)/, ".sdc", m)
	if (!(site in seen)) { seen[site] = 1; if (used[m] < ok[m]) used[m]++; else msg[++nmsg] = m }
}
/^[ \t]*(Critical )?Warning \(332060\): / { m = trim($0); sub(/^[^:]*: /, "", m); node[++nnode] = m }
/^;/ { n = split($0, f, ";") } !/^;/ { n = 0 }
/^[ \t\r]*$/ { panel = "" }
n == 3 { panel = trim(f[2]); next }
panel == "Design Closure Summary" && n == 4 {
	if (trim(f[2]) == "Timing Closure") { closure = trim(f[3]); at = indent(f[2]); below = 1 }
	else if (below && indent(f[2]) <= at) below = 0
	if (below && trim(f[3]) == "Fail") fails = fails (fails == "" ? "" : ", ") trim(f[2])
}
panel == "Unconstrained Paths Summary" && trim(f[2]) ~ /^(Illegal|Unconstrained) Clocks$/ {
	k = trim(f[2]); rows[k] = 1
	for (i = 3; i < n; i++) if (trim(f[i]) != "0") bad[k] = trim(f[i])
}
END {
	if (!head || !whole) { print "sta-verdict: " rpt " is not a whole timing report (its first line, or \"was successful\", is missing)"; exit 2 }
	if (closure != "Pass" && closure != "Fail") { print "sta-verdict: " rpt " has no readable Timing Closure row"; exit 2 }
	if (!("Illegal Clocks" in rows) || !("Unconstrained Clocks" in rows)) { print "sta-verdict: " rpt " has no Illegal Clocks or no Unconstrained Clocks row"; exit 2 }
	rc = 0
	if (missed || fails != "") {
		print "timing NOT MET (" (missed ? "332148" : "") (missed && fails != "" ? "; " : "") (fails == "" ? "" : "Fail: " fails) ")"
		rc = 3
	} else print "timing met"
	if (nmsg) {
		print "constraints NOT APPLIED: " nmsg " message(s) of the SDC files" (allow == "" ? "" : " that " allow " does not list")
		for (i = 1; i <= nmsg; i++) print "  " msg[i]
		rc = 1
	}
	for (k in bad) { print "clocks NOT CONSTRAINED: " k " " bad[k] ", not 0"; rc = 1 }
	if (nnode) { print "clocks NOT CONSTRAINED: " nnode " node(s)"; for (i = 1; i <= nnode; i++) print "  " node[i]; rc = 1 }
	for (m in ok) if (used[m] < ok[m]) print "note: " allow " lists a message this report does not have: " m
	exit rc
}' "$1"
