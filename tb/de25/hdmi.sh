#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The ADV7513 arm: tb/de25/hdmi_tb.sv (sys/de25/de25_hdmi_out.sv with de25_fb_regs and tb/de25/adv7513_model.sv).
# The first walk must be the revision before the ADV7513 words, byte for byte (tb/de25/golden/adv7513_walk.txt) and
# edge for edge (adv7513_walk_edges.txt: each SCL/SDA change in ps from the first, to the walk's last STOP); then the
# bench's rows (HDMI_ST, sweeps, requests during a walk, re-plug, INT glitch and stuck, periodic readback, NACK).
# Owed: the edges golden must be regenerated after the I2C timing change (QDIV 62, START, repeated START and STOP two
# quarters each), which moves every edge: tb/de25/hdmi.sh --golden HEAD. Until then this arm fails on the edges row.
# usage: tb/de25/hdmi.sh [ROOT]        the arm on ROOT (default this tree; logs in $DE25_TB_OUT/hdmi, or ROOT/out/hdmi)
#        tb/de25/hdmi.sh --golden REV  rewrite the golden files from REV's de25_hdmi_out.sv (git; HDMI_BASE): the
#                                      capture goes to $DE25_TB_OUT/hdmi-golden, and only a run with no FAIL line
#                                      and both files written is copied into tb/de25/golden. A module with the LW
#                                      side (lw_ba) is built with HDMI_BASE_LW, that side idle; its writes must be
#                                      tb/de25/golden/adv7513_walk.txt byte for byte, and only the edges are copied
# env:   DE25_TB_OUT (default tb/out/de25, relative or absolute); DE25_TB_IMAGE as tb/de25/top.sh, when the host has
#        no iverilog. Exit 1: a check failed; 3: the bench does not compile (tb/de25/top.sh F: not a kill)
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}
mkdir -p "$O"
if [ "${1:-}" = --golden ]; then
	REV=${2:?tb/de25/hdmi.sh --golden REV}
	if [ -z "${DE25_TB_INNER:-}" ]; then
		mkdir -p "$O/hdmi-golden"
		git show "$REV:sys/de25/de25_hdmi_out.sv" > "$O/hdmi-golden/de25_hdmi_out.sv"
	fi
fi
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/hdmi.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
	# under the repository the directory is already in the /w mount: name it there; elsewhere mount it as itself
	OA=$(cd "$O" && pwd)
	case $OA in "$PWD") V=""; OI=/w;; "$PWD"/*) V=""; OI=/w/${OA#"$PWD"/};; *) V="-v $OA:$OA"; OI=$OA;; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" $V -e DE25_TB_INNER=1 -e DE25_TB_OUT="$OI" -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/hdmi.sh "$@"
fi
O=$(cd "$O" && pwd)
D="-DMISTER_LW=1 -DMISTER_DE25=1"
if [ "${1:-}" = --golden ]; then
	# the capture into a scratch directory; tb/de25/golden changes only when it is clean
	g=$O/hdmi-golden
	[ -s "$g/de25_hdmi_out.sv" ] || { echo "tb/de25/hdmi.sh: no $g/de25_hdmi_out.sv (git show of $2)" >&2; exit 2; }
	rm -f "$g/adv7513_walk.txt" "$g/adv7513_walk_edges.txt"
	B=-DHDMI_BASE; lw=0
	if grep -q '\<lw_ba\>' "$g/de25_hdmi_out.sv"; then B="-DHDMI_BASE -DHDMI_BASE_LW"; lw=1; fi
	# shellcheck disable=SC2086
	iverilog -g2012 -Wimplicit $D $B -I sys/de25 -o "$g/base.vvp" -s hdmi_tb tb/de25/hdmi_tb.sv tb/de25/adv7513_model.sv \
		"$g/de25_hdmi_out.sv" sys/lw_cdc.sv > "$g/base.err" 2>&1 || { cat "$g/base.err"; exit 3; }
	vvp -n "$g/base.vvp" +wlog="$g/adv7513_walk.txt" +edges="$g/adv7513_walk_edges.txt" > "$g/base.log" 2>&1 || true
	cat "$g/base.log"
	if grep -q '^FAIL' "$g/base.log" || ! grep -q '^hdmi_tb base:' "$g/base.log" || [ ! -s "$g/adv7513_walk.txt" ] ||
			[ ! -s "$g/adv7513_walk_edges.txt" ]; then
		echo "FAIL hdmi --golden: the capture from $2 is not clean ($g/base.log); tb/de25/golden unchanged"; exit 1
	fi
	if [ $lw -eq 1 ]; then
		# the table stays the pre-ADV7513 revision's: a module with the LW side may move the edges, never the writes
		cmp -s "$g/adv7513_walk.txt" tb/de25/golden/adv7513_walk.txt || {
			echo "FAIL hdmi --golden: $2's walk writes differ from tb/de25/golden/adv7513_walk.txt; tb/de25/golden unchanged"
			exit 1; }
		cp "$g/adv7513_walk_edges.txt" tb/de25/golden/
	else
		cp "$g/adv7513_walk.txt" "$g/adv7513_walk_edges.txt" tb/de25/golden/
	fi
	echo "tb/de25/hdmi.sh: golden files written from $2: $(wc -l < tb/de25/golden/adv7513_walk.txt) writes, $(wc -l < tb/de25/golden/adv7513_walk_edges.txt) edges"
	exit 0
fi
R=${1:-.}
# this tree's run writes to $O/hdmi, a mutant tree's (tb/de25/top.sh F) to its own out/hdmi
if [ "$R" = . ]; then o=$O/hdmi; else o=$(cd "$R" && pwd)/out/hdmi; fi
mkdir -p "$o"
if ! (cd "$R" && iverilog -g2012 -Wimplicit $D -I sys/de25 -o "$o/hdmi.vvp" -s hdmi_tb tb/de25/hdmi_tb.sv tb/de25/adv7513_model.sv \
		sys/de25/de25_hdmi_out.sv sys/de25/de25_fb_regs.sv sys/lw_cdc.sv) > "$o/hdmi.err" 2>&1; then
	echo "FAIL hdmi: compile ($o/hdmi.err)"; tail -10 "$o/hdmi.err"; exit 3
fi
if grep -q 'implicit definition' "$o/hdmi.err"; then echo "FAIL hdmi: an implicit net"; grep 'implicit definition' "$o/hdmi.err"; exit 3; fi
# hdmi_tb reads tb/de25/golden/adv7513_walk.txt from the directory it runs in: the tree's own
(cd "$R" && vvp -n "$o/hdmi.vvp" +edges="$o/edges.txt") > "$o/hdmi.log" 2>&1 || true
fail=0
grep -q '^PASS hdmi_tb' "$o/hdmi.log" && ! grep -q '^FAIL' "$o/hdmi.log" || fail=1
# the first walk's edges: the golden file is a prefix of this run's (the readback follows it)
ng=$(wc -l < "$R/tb/de25/golden/adv7513_walk_edges.txt")
if head -n "$ng" "$o/edges.txt" | cmp -s - "$R/tb/de25/golden/adv7513_walk_edges.txt"; then
	echo "  ok the first walk's $ng SCL/SDA edges are the golden walk's, to the picosecond" >> "$o/hdmi.log"
else
	echo "FAIL the first walk's bus edges differ from the golden walk's: $(head -n "$ng" "$o/edges.txt" | cmp - "$R/tb/de25/golden/adv7513_walk_edges.txt" | head -1)" >> "$o/hdmi.log"
	fail=1
fi
if [ $fail -eq 0 ]; then echo "PASS hdmi: $(grep '^PASS hdmi_tb' "$o/hdmi.log")"; exit 0; fi
grep '^FAIL' "$o/hdmi.log" | grep -v '^FAIL hdmi_tb: [0-9]' | head -20; echo "FAIL hdmi ($o/hdmi.log)"; exit 1
