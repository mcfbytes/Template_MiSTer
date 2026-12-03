#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the DE25 shell's own IP variants (.ip files) into de25/ip/ with Altera's ip-deploy. It runs INSIDE the
# Quartus container, from the project root, as the first part of the "ipgen" step of de25/tools/build.sh:
#   quartus-run.sh sh de25/ip/make-ip.sh [REF_MHZ [CORE_MHZ]]
# The .ip files it writes are generated (gitignored, never committed: this script is their source); quartus_ipgenerate
# then generates their RTL.
#
# REF_MHZ (default 50): the frequency of V16 (CLOCK1_50), the reference of every PLL the shell adds (pll_ddr, pll_pix
# and pll_audio) and of a core's `pll`. The board manual says 50; Altera's baseline sets its own PLL for 100. It is
# the one number to change if the pin is measured otherwise; the clock gate below does not use it.
# CORE_MHZ (default "20", the Template's rtl/pll.v): the core's `pll` outputs, one frequency per outclk, in order. An
# entry may carry a phase, `F@Pps` (the clock at F MHz, P ps after the others' rising edge, whole ps; the IP takes
# the nearest step of its VCO): a core's SDRAM_CLK, e.g. "85.909091 85.909091@2909ps" (de25_sdram_clk.sv).
# A phase is fixed at generation: on Agilex 5 the IOPLL IP has no dynamic phase-shift ports (gui_en_dps_ports fails
# in altera_iopll_init.tcl's interface table), so a core that needs several phases takes one outclk per phase
# (de25_clksel4 below selects among them: probe/sdram, docs/DE25-PROBES.md).
# At most FOUR entries: at de25_pll_core's site (IOPLL_X63_Y0_N91) only outclk_0..3 reach the fabric; the IP accepts
# seven and the Fitter then fails on outclk_4..6 (Error 175006). docs/DE25.md, "At most four clocks".
#
# The IOPLLs (altera_iopll, "IOPLL Altera IP"), each Integer-N, direct compensation, with a locked output and no
# reconfiguration port (the parameters are the baseline's sys_pll.ip's, its src/ip/), ports refclk, rst, outclk_N,
# locked. Their sites are the qsf's location assignments (Template_DE25.qsf), none in bank 3A; no CLOCK_SPINE.
#   de25_pll_ddr    100 MHz      clk_ddr: ddr_axi4, the F2SDRAM port, ascal's Avalon side, hps_io's clk_100 slot
#   de25_pll_pix    148.5 MHz    clk_hdmi: ascal's output, the osd, the ADV7513 pixel bus (fixed: no reconfiguration);
#                   + 148.5 at PIX_TX_PS: HDMI_TX_CLK, forwarded from the PLL (not a LUT inversion of clk_hdmi)
#   de25_pll_audio  24.576 MHz   clk_audio: audio_out, ddr_svc, the ADV7513's MCLK; Integer-N from 50 MHz cannot make
#                                it exactly, so the IP's actual frequency (its .ip, gui_actual_output_clock_frequency0)
#                                is what the build reports
#   de25_pll_core   CORE_MHZ     the core's `pll` (de25/rtl/pll.sv wraps it)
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
#
# PIX_TX_PS: HDMI_TX_CLK's phase, ps after clk_hdmi's rising edge, a TIME, so every REF_MHZ gets the same one; the
# IP takes the nearest step of its VCO (2970 MHz at a 50 MHz reference: 1/8 VCO period = 42.09 ps). 3367 (180
# degrees) + 1473 (35 steps): 115 steps = 4840.1 ps = 258.75 degrees. 180 degrees put the ADV7513's edge 1.78 ns
# before the middle of the pixel bus's window at the pins (compile 3, worst of all corners: setup -0.531, hold +3.038 ns);
# the later edge is limited to 180 degrees + 0.8..1.5 ns, which de25/tools/lint-a5.sh (T) checks, here and in a fit.
PIX_TX_PS=4840
set -eu
prog=${0##*/}
REF_MHZ=${1:-50}
CORE_MHZ=${2:-20}
case $REF_MHZ in ''|*[!0-9.]*) echo "$prog: REF_MHZ '$REF_MHZ' is not a frequency in MHz" >&2; exit 1;; esac
for f in $CORE_MHZ; do
	case $f in
		*@*ps) fq=${f%@*}; ph=${f#*@}; ph=${ph%ps}
			case $fq in ''|*[!0-9.]*) fq=bad;; esac
			case $ph in ''|*[!0-9]*) ph=bad;; esac
			[ "$fq" != bad ] && [ "$ph" != bad ] || { echo "$prog: CORE_MHZ entry '$f' is not F@Pps (MHz, whole ps)" >&2; exit 1; };;
		''|*[!0-9.]*) echo "$prog: CORE_MHZ '$CORE_MHZ' is not a list of frequencies in MHz, each optionally F@Pps" >&2; exit 1;;
	esac
done
set -- $CORE_MHZ
[ $# -le 4 ] || { echo "$prog: CORE_MHZ has $# outputs; de25_pll_core's site reaches the fabric with outclk_0..3 only (docs/DE25.md)" >&2; exit 1; }
echo "$prog: PLL reference (V16) $REF_MHZ MHz"
ls *_DE25.qpf >/dev/null 2>&1 || { echo "$prog: run from the project root (no *_DE25.qpf here)" >&2; exit 1; }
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
# de25_clksel4: four clock inputs, one output, through the same clock control IP with its glitch-free switchover
# (ports inclk0x..inclk3x, clkselect[1:0], outclk). For a core that picks one of its PLL's phases at run time, e.g.
# SDRAM_CLK (probe/sdram); only a qsf that lists de25/ip/de25_clksel4.ip compiles it. The IP's rule: every input runs,
# and clkselect changes once and holds until the switch is over (a few cycles of the old and the new input).
ip-deploy --component-name=intelclkctrl --output-name=de25_clksel4 --output-directory=de25/ip \
	--family="Agilex 5" --part=A5EB013BB23BE4SCS \
	--component-parameter=NUM_CLOCKS=4 \
	--component-parameter=GLITCH_FREE_SWITCHOVER=true
[ -f de25/ip/de25_clksel4.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clksel4.ip" >&2; exit 1; }
echo "$prog: de25/ip/de25_clksel4.ip written"
# mkpll NAME "F0 [F1 ...]": one IOPLL on the V16 reference; F@Pps sets that output's phase to P ps
mkpll() {
	name=$1; n=0; set --
	for f in $freqs; do
		case $f in
			*@*ps) ph=${f#*@}; ph=${ph%ps}
				case $ph in ''|*[!0-9]*) echo "$prog: phase '$ph' is not whole ps" >&2; exit 1;; esac
				set -- "$@" --component-parameter=gui_output_clock_frequency$n=${f%@*} \
				--component-parameter=gui_ps_units$n=ps --component-parameter=gui_phase_shift$n=$ph.0;;
			*) set -- "$@" --component-parameter=gui_output_clock_frequency$n=$f;;
		esac
		n=$((n + 1))
	done
	ip-deploy --component-name=altera_iopll --output-name="$name" --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=gui_pll_mode="Integer-N PLL" \
		--component-parameter=gui_operation_mode=direct \
		--component-parameter=gui_location_type="I/O Bank" \
		--component-parameter=gui_reference_clock_frequency="$REF_MHZ" \
		--component-parameter=gui_use_locked=true \
		--component-parameter=gui_en_reconf=false \
		--component-parameter=gui_number_of_clocks=$n "$@"
	[ -f "de25/ip/$name.ip" ] || { echo "$prog: ip-deploy wrote no de25/ip/$name.ip" >&2; exit 1; }
	echo "$prog: de25/ip/$name.ip written ($freqs MHz from $REF_MHZ MHz)"
}
freqs=100;       mkpll de25_pll_ddr
freqs="148.5 148.5@${PIX_TX_PS}ps"; mkpll de25_pll_pix
freqs=24.576;    mkpll de25_pll_audio
freqs=$CORE_MHZ; mkpll de25_pll_core

# the reference the PLLs were made for: de25.sdc constrains V16 at it, build.sh's manifest step records it as refclk_hz
echo "$REF_MHZ" > de25/ip/refclk_mhz
echo "$prog: de25/ip/refclk_mhz = $REF_MHZ"
