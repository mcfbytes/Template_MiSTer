#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The I2C probe's bench (probe/i2c/README.md): four scenarios of tb/i2cprobe/i2c_probe_tb.sv, one line each.
# usage: tb/i2cprobe/run.sh    env: DE25_TB_IMAGE (default de25-tb-iv:local) when the host has no iverilog
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/i2cprobe
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -v "$PWD:/w" -w /w \
		"${DE25_TB_IMAGE:-de25-tb-iv:local}" sh tb/i2cprobe/run.sh "$@"
fi
mkdir -p "$O"
fail=0
for sc in FULL SC_CAM_LOW SC_CAM_STUCK SC_RATE; do
	if ! iverilog -g2012 -Wimplicit -DMISTER_LW=1 -DMISTER_DE25=1 -DMISTER_DE25_I2C_PROBE=1 -D"$sc"=1 -o "$O/$sc.vvp" -s i2c_probe_tb \
		tb/i2cprobe/i2c_probe_tb.sv tb/i2cprobe/i2c_slave_model.sv tb/i2cprobe/i2c_mon.sv \
		sys/de25/de25_i2c_probe.sv sys/de25/de25_hdmi_out.sv sys/lw_cdc.sv > "$O/$sc.err" 2>&1; then
		echo "FAIL $sc: compile ($O/$sc.err)"; tail -10 "$O/$sc.err"; fail=1; continue
	fi
	if grep -q 'implicit definition' "$O/$sc.err"; then echo "FAIL $sc: an implicit net"; fail=1; continue; fi
	vvp -n "$O/$sc.vvp" +dump="$O/$sc.words" > "$O/$sc.log" 2>&1 || true
	if grep -q '^PASS i2c_probe_tb' "$O/$sc.log" && ! grep -q 'FAIL' "$O/$sc.log"; then
		echo "PASS $sc: $(grep '^PASS' "$O/$sc.log")"
	else
		grep 'FAIL' "$O/$sc.log" | head -20; echo "FAIL $sc ($O/$sc.log)"; fail=1
	fi
done
exit $fail
