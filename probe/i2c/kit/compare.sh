#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Compares a si5332.sh dump with the reference board's (reference-dump.txt); busybox sh + awk, or any POSIX host.
# usage: compare.sh <your-dump.txt> [reference-dump.txt]; exit 0 = same identity and plan, 1 = differences, 2 = error
set -eu
dir=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { echo "usage: $0 <your-dump.txt> [reference-dump.txt]" >&2; exit 2; }
mine=$1; ref=${2:-$dir/reference-dump.txt}
[ -r "$mine" ] || { echo "compare.sh: cannot read $mine" >&2; exit 2; }
[ -r "$ref" ] || { echo "compare.sh: cannot read $ref" >&2; exit 2; }

awk -v REF="$ref" -v MINE="$mine" '
function load(f, a,   line, n, i, row, k) {
	n = 0
	while ((getline line < f) > 0) {
		if (line !~ /^[0-9A-Fa-f]0: /) continue
		row = toupper(substr(line, 1, 1)); k = split(substr(line, 5), b, " ")
		for (i = 1; i <= k; i++) { a[row substr(H, i, 1)] = toupper(b[i]); n++ }
	}
	close(f); return n
}
function cls(r) {
	if (r ~ /^(07|0E|0F|10|11|12|21)$/) return "identity"
	if (r ~ /^(09|0A|0B|0C)$/) return "scratch"
	if (r ~ /^(35|4E|4F|50|51|52|53|5A|5B|5C|5D|5E|5F)$/) return "ID1 bank/trim"
	if (r ~ /^(00|01|02|03|04|05)$/) return "status/undocumented"
	return "clock plan"
}
BEGIN {
	H = "0123456789ABCDEF"
	nr = load(REF, R); nm = load(MINE, M)
	if (nm == 0) { print "compare.sh: no register rows (\"00: ..\") in " MINE; exit 2 }
	if (nm < nr) printf "note: your dump has %d registers, the reference %d; only common ones are compared\n", nm, nr
	idbad = 0; idna = 0; plan = 0; other = 0; na = 0
	for (i = 1; i <= 16; i++) for (j = 1; j <= 16; j++) {
		r = substr(H, i, 1) substr(H, j, 1)
		if (!(r in R) || !(r in M)) continue
		if (M[r] == "NA") { na++; if (cls(r) == "identity") idna++; printf "  0x%s  read failed (NA)\n", r; continue }
		if (M[r] == R[r]) continue
		c = cls(r); printf "  0x%s  yours %s  reference %s  (%s)\n", r, M[r], R[r], c
		if (c == "identity") idbad++
		else if (c == "clock plan") plan++
		else if (c != "scratch") other++
	}
	print ""
	if (na > 0) printf "READ FAILURES: %d registers did not read; the bus or the chip did not answer them\n", na
	if (idna > 0) { print "IDENTITY NOT READ: no Si5332 answered at 0x6A on CAM_I2C on this board (see si5332-status.txt)"; print "RESULT: NOT FOUND (useful: please post all files)"; exit 1 }
	if (idbad > 0) { print "IDENTITY DIFFERS: this is not the same Si5332 part/revision at 0x6A as the reference board"; exit 1 }
	print "identity: SAME (a Si5332B at 0x6A on CAM_I2C, same part and revision as the reference board)"
	if (plan == 0 && other == 0 && na == 0) { print "clock plan: SAME, byte for byte (scratch registers ignored)"; print "RESULT: PASS"; exit 0 }
	if (plan > 0) printf "clock plan: %d register(s) differ: a different factory plan; please post the dump\n", plan
	if (other > 0) printf "status/bank registers differ in %d place(s): post the dump; a trim since power-up changes 0x35/0x4E-0x5F\n", other
	print "RESULT: DIFFERENT (still useful, please post both files)"; exit 1
}'
