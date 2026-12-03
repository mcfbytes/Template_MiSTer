#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# EXPERIMENT E1 (adr011-logs/de25-pixclk/SCOPE.md, section 4): the pixel-clock IOPLL with the HVIO reconfiguration port
# (gui_en_hvio_reconf), written as de25/ip/de25_pll_pix_e1.ip beside make-ip.sh's own IP; Template_DE25_E1 lists this
# one in place of de25_pll_pix.ip. de25/tools/build.sh runs it in the ipgen step of that revision, after make-ip.sh.
# Same parameters as make-ip.sh's de25_pll_pix (148.5 MHz, and 148.5 MHz at PIX_TX_PS), plus gui_en_hvio_reconf=true.
#   quartus-run.sh sh de25/ip/make-ip.Template_DE25_E1.sh [REF_MHZ]          writes de25/ip/de25_pll_pix_e1.ip
#   quartus-run.sh sh de25/ip/make-ip.Template_DE25_E1.sh [REF_MHZ] --e2 DIR  E2 instead: the Fractional-N request into DIR
set -eu
prog=${0##*/}
REF_MHZ=${1:-50}
mode=e1 e2dir=
if [ "${2:-}" = --e2 ]; then mode=e2; e2dir=${3:?"$prog: --e2 needs a scratch directory"}; fi
ls *_DE25.qpf >/dev/null 2>&1 || { echo "$prog: run from the project root (no *_DE25.qpf here)" >&2; exit 1; }
command -v ip-deploy >/dev/null || PATH=/opt/altera/qsys/bin:$PATH
command -v ip-deploy >/dev/null || { echo "$prog: no ip-deploy (run inside the Quartus container)" >&2; exit 1; }
# its own phase, not make-ip.sh's 4840: the compile of this revision (pll_pix at IOPLL_X106_Y2_N346) failed hdmi_tx_clk setup
# by 0.200 ns at 4840 ps with 0.992 ns of hold slack; +420 ps (10 steps of 1/8 VCO) moves both by about that much.
# lint-a5.sh (T) checks it against 180 degrees + 0.8..1.95 ns for this revision.
PIX_TX_PS=5260
if [ $mode = e1 ]; then
	ip-deploy --component-name=altera_iopll --output-name=de25_pll_pix_e1 --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=gui_pll_mode="Integer-N PLL" \
		--component-parameter=gui_operation_mode=direct \
		--component-parameter=gui_location_type="I/O Bank" \
		--component-parameter=gui_reference_clock_frequency="$REF_MHZ" \
		--component-parameter=gui_use_locked=true \
		--component-parameter=gui_en_reconf=false \
		--component-parameter=gui_en_hvio_reconf=true \
		--component-parameter=gui_number_of_clocks=2 \
		--component-parameter=gui_output_clock_frequency0=148.5 \
		--component-parameter=gui_output_clock_frequency1=148.5 \
		--component-parameter=gui_ps_units1=ps --component-parameter=gui_phase_shift1="$PIX_TX_PS.0"
	[ -f de25/ip/de25_pll_pix_e1.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_pll_pix_e1.ip" >&2; exit 1; }
	echo "$prog: de25/ip/de25_pll_pix_e1.ip written (148.5 MHz and 148.5 MHz at $PIX_TX_PS ps from $REF_MHZ MHz, HVIO reconfiguration)"
else
	mkdir -p "$e2dir"
	# expected: an error (no fractional mode on Agilex 5 E-series); a success is the finding
	ip-deploy --component-name=altera_iopll --output-name=e2_frac --output-directory="$e2dir" \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=gui_pll_mode="Fractional-N PLL" \
		--component-parameter=gui_use_fractional_division=true \
		--component-parameter=gui_operation_mode=direct \
		--component-parameter=gui_location_type="I/O Bank" \
		--component-parameter=gui_reference_clock_frequency="$REF_MHZ" \
		--component-parameter=gui_use_locked=true \
		--component-parameter=gui_en_reconf=false \
		--component-parameter=gui_en_hvio_reconf=true \
		--component-parameter=gui_number_of_clocks=1 \
		--component-parameter=gui_output_clock_frequency0=148.352 && echo "$prog: E2: ip-deploy ACCEPTED a fractional request ($e2dir)" ||
		echo "$prog: E2: ip-deploy refused it (rc $?)"
fi
