#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The pin scan's bench (probe/pinscan/README.md). env: DE25_TB_IMAGE (default de25-tb-iv:local) when no iverilog.
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/pinscan
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -v "$PWD:/w" -w /w \
		"${DE25_TB_IMAGE:-de25-tb-iv:local}" sh tb/pinscan/run.sh "$@"
fi
mkdir -p "$O"
iverilog -g2012 -Wimplicit -o "$O/tb.vvp" -s pin_scan_tb tb/pinscan/pin_scan_tb.sv sys/de25/de25_pin_scan.sv \
	> "$O/tb.err" 2>&1 || { cat "$O/tb.err"; echo "FAIL compile"; exit 1; }
if grep -q 'implicit definition' "$O/tb.err"; then cat "$O/tb.err"; echo "FAIL an implicit net"; exit 1; fi
vvp -n "$O/tb.vvp" > "$O/tb.log" 2>&1 || true
cat "$O/tb.log"
grep -q '^PASS pin_scan_tb' "$O/tb.log" && ! grep -q '^FAIL' "$O/tb.log"
