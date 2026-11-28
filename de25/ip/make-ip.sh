#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the DE25 shell's own IP variants (.ip files) into de25/ip/ with Altera's ip-deploy. It runs INSIDE the
# Quartus container, from the project root, as the first part of the "ipgen" step of de25/tools/build.sh:
#   quartus-run.sh sh de25/ip/make-ip.sh [REF_MHZ]
# The .ip files it writes are generated (gitignored, never committed: this script is their source); quartus_ipgenerate
# then generates their RTL.
#
# REF_MHZ (default 50): the frequency of V16 (CLOCK1_50), the reference of every PLL the shell adds (pll_ddr, pll_pix
# and pll_audio, in a later revision) and of a core's `pll`. The board manual says 50; Altera's baseline sets its own
# PLL for 100. It is the one number to change if the pin is measured otherwise; the clock gate below does not use it.
#
# de25_clkgate: one clock input through an Agilex 5 clock-control block with a clock enable (intelclkctrl,
# "Clock Control Altera IP"): ports inclk, ena (active high), outclk. de25_top puts each fabric clock pin that feeds
# the shell or a shared sys/ module through one, enabled once the reset-release IP reports the whole fabric in
# user mode, so no register in those modules sees a clock edge before then (docs: de25/README.md, "Clocks").
#   NUM_CLOCKS 1            one input, no switchover logic
#   ENABLE true             the gate
#   ENABLE_TYPE 1           "Root Level": the gate at the clock network's root, so the whole network is stopped
#   ENABLE_REGISTER_TYPE 1  "Negative Latch": the enable is latched while the clock is low, so the asynchronous
#                           enable cannot make a runt pulse (root-level gating requires it)
set -eu
prog=${0##*/}
REF_MHZ=${1:-50}
case $REF_MHZ in ''|*[!0-9.]*) echo "$prog: REF_MHZ '$REF_MHZ' is not a frequency in MHz" >&2; exit 1;; esac
echo "$prog: PLL reference (V16) $REF_MHZ MHz"
[ -f Template_DE25.qpf ] || { echo "$prog: run from the project root (no Template_DE25.qpf here)" >&2; exit 1; }
command -v ip-deploy >/dev/null || PATH=/opt/altera/qsys/bin:$PATH
command -v ip-deploy >/dev/null || { echo "$prog: no ip-deploy (run inside the Quartus container)" >&2; exit 1; }

ip-deploy --component-name=intelclkctrl --output-name=de25_clkgate --output-directory=de25/ip \
	--family="Agilex 5" --part=A5EB013BB23BE4SCS \
	--component-parameter=NUM_CLOCKS=1 \
	--component-parameter=ENABLE=true \
	--component-parameter=ENABLE_TYPE=1 \
	--component-parameter=ENABLE_REGISTER_TYPE=1
[ -f de25/ip/de25_clkgate.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clkgate.ip" >&2; exit 1; }
echo "$prog: de25/ip/de25_clkgate.ip written"
# the reference the PLLs were made for (none in this revision; the clock gate does not use it): build.sh's
# manifest step records it as refclk_hz
echo "$REF_MHZ" > de25/ip/refclk_mhz
echo "$prog: de25/ip/refclk_mhz = $REF_MHZ"
