#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pll (docs/DE25-PLL-PROBES.md): a Probe_PLL_* revision's PLL IP, after de25/ip/make-ip.sh (build.sh ipgen).
# usage, in the container: sh probe/pll/make-ip.sh REVISION [REF_MHZ]; arrangement C or B from the revision's name
set -eu
mkdir -p output_files
prog=${0##*/}
REV=${1:?"usage: $prog REVISION [REF_MHZ]"}
REF=${2:-50}
[ "$REF" = 50 ] || { echo "$prog: the probes are written for a 50 MHz V16" >&2; exit 1; }
command -v ip-deploy >/dev/null || PATH=/opt/altera/qsys/bin:$PATH
# HDMI_TX_CLK's phase at the HVIO site (E1's 5260 ps); a revision named ..._TX<ps> carries its own
TX_PS=5260
case $REV in *_TX[0-9]*) TX_PS=${REV##*_TX}; TX_PS=${TX_PS%%_*};; esac
iopll() {   # iopll NAME [ip-deploy arguments]: an Integer-N IOPLL as make-ip.sh's
	name=$1; shift
	ip-deploy --component-name=altera_iopll --output-name="$name" --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=gui_pll_mode="Integer-N PLL" --component-parameter=gui_operation_mode=direct \
		--component-parameter=gui_location_type="I/O Bank" --component-parameter=gui_use_locked=true \
		--component-parameter=gui_en_reconf=false "$@" > "output_files/ip-$name.log" 2>&1 ||
		{ cat "output_files/ip-$name.log" >&2; echo "$prog: ip-deploy failed on $name" >&2; exit 1; }
	grep -h 'Able to implement\|differs\|Warning' "output_files/ip-$name.log" | sed "s|^|$prog: $name: |" | head -5 || true
	[ -f "de25/ip/$name.ip" ] || { echo "$prog: ip-deploy wrote no de25/ip/$name.ip" >&2; exit 1; }
}
adv() {     # adv NAME REF M N C0 C1 ... [-- ip-deploy arguments]: counters given; C@Pps sets a phase
	name=$1 ref=$2 m=$3 n=$4; shift 4; i=0; args=
	while [ $# -gt 0 ] && [ "$1" != -- ]; do
		c=${1%@*}; args="$args --component-parameter=gui_divide_factor_c$i=$c"
		case $1 in *@*ps) p=${1#*@}; args="$args --component-parameter=gui_ps_units$i=ps --component-parameter=gui_phase_shift$i=${p%ps}.0";; esac
		i=$((i + 1)); shift
	done
	[ $# -eq 0 ] || shift
	# shellcheck disable=SC2086
	iopll "$name" --component-parameter=gui_reference_clock_frequency="$ref" --component-parameter=gui_en_adv_params=true \
		--component-parameter=gui_multiply_factor="$m" --component-parameter=gui_divide_factor_n="$n" \
		--component-parameter=gui_number_of_clocks=$i $args "$@"
}
case $REV in
	Probe_PLL_C*) adv de25_pll_casc 50 297 5 20 20@5008ps 57 -- --component-parameter=gui_enable_upstream_out_clk=true
		adv de25_pll_core 52.105263 39 1 60 30 20 20@4921ps -- --component-parameter=gui_enable_permit_cal=true;;
	Probe_PLL_B*) adv de25_pll_up 50 237 4 110 -- --component-parameter=gui_enable_upstream_out_clk=true
		adv de25_pll_core 26.931818 83 1 66 33 22 22@4921ps -- --component-parameter=gui_enable_permit_cal=true;;
	*) echo "$prog: no arrangement for revision $REV" >&2; exit 1;;
esac
iopll de25_pll_vid --component-parameter=gui_reference_clock_frequency=50 --component-parameter=gui_number_of_clocks=1 \
	--component-parameter=gui_output_clock_frequency0=53.693182
iopll de25_pll_vid_alt --component-parameter=gui_reference_clock_frequency=50 --component-parameter=gui_number_of_clocks=1 \
	--component-parameter=gui_output_clock_frequency0=53.205128
ip-deploy --component-name=intelclkctrl --output-name=de25_clkmux --output-directory=de25/ip \
	--family="Agilex 5" --part=A5EB013BB23BE4SCS --component-parameter=NUM_CLOCKS=2 \
	--component-parameter=GLITCH_FREE_SWITCHOVER=true --component-parameter=ENABLE=true \
	--component-parameter=ENABLE_TYPE=1 --component-parameter=ENABLE_REGISTER_TYPE=1 > output_files/ip-de25_clkmux.log 2>&1
[ -f de25/ip/de25_clkmux.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clkmux.ip" >&2; exit 1; }
iopll de25_pll_hdmi --component-parameter=gui_reference_clock_frequency=50 --component-parameter=gui_en_hvio_reconf=true \
	--component-parameter=gui_number_of_clocks=2 --component-parameter=gui_output_clock_frequency0=148.5 \
	--component-parameter=gui_output_clock_frequency1=148.5 --component-parameter=gui_ps_units1=ps \
	--component-parameter=gui_phase_shift1="$TX_PS.0"
echo "$prog: $REV: IP written (HDMI_TX_CLK at $TX_PS ps)"
