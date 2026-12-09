#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The v2 host-driven master's bench (probe/i2c/README.md): five scenarios of tb/i2cprobe/i2c_host_tb.sv.
# usage: tb/i2cprobe/run-host.sh    env: DE25_TB_IMAGE (default de25-tb-iv:local) when the host has no iverilog
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/i2chost
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -v "$PWD:/w" -w /w \
		"${DE25_TB_IMAGE:-de25-tb-iv:local}" sh tb/i2cprobe/run-host.sh "$@"
fi
mkdir -p "$O"
fail=0
for sc in HOST SC_LOCK SC_ID_BAD SC_SDA_STUCK SC_SCL_LOW; do
	if ! iverilog -g2012 -Wimplicit -DMISTER_LW=1 -DMISTER_DE25=1 -DMISTER_DE25_I2C_HOST=1 -D"$sc"=1 -o "$O/$sc.vvp" -s i2c_host_tb \
		tb/i2cprobe/i2c_host_tb.sv tb/i2cprobe/si5332_model.sv tb/i2cprobe/i2c_slave_model.sv \
		sys/de25/de25_i2c_host.sv sys/de25/de25_i2c_guard.sv sys/de25/de25_i2c_tguard.sv sys/de25/de25_fcount.sv sys/lw_cdc.sv > "$O/$sc.err" 2>&1; then
		echo "FAIL $sc: compile ($O/$sc.err)"; tail -10 "$O/$sc.err"; fail=1; continue
	fi
	if grep -q 'implicit definition' "$O/$sc.err"; then echo "FAIL $sc: an implicit net"; fail=1; continue; fi
	vvp -n "$O/$sc.vvp" > "$O/$sc.log" 2>&1 || true
	if grep -q '^PASS i2c_host_tb' "$O/$sc.log" && ! grep -q 'FAIL' "$O/$sc.log"; then
		echo "PASS $sc: $(grep '^PASS' "$O/$sc.log")"
	else
		grep 'FAIL' "$O/$sc.log" | head -20; echo "FAIL $sc ($O/$sc.log)"; fail=1
	fi
done
exit $fail
