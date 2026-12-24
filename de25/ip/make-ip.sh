#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the DE25 shell's own IP variants (.ip files) into de25/ip/ with Altera's ip-deploy. It runs INSIDE the
# Quartus container, from the project root, as the first part of the "ipgen" step of de25/tools/build.sh:
#   quartus-run.sh sh de25/ip/make-ip.sh [REF_MHZ [CORE_MHZ]]
# The .ip files it writes are generated (gitignored, never committed: this script is their source); quartus_ipgenerate
# then generates their RTL.
#
# REF_MHZ (default 50): the frequency of BF23 (CLOCK2_50: pll_ddr, pll_audio, a core's `pll`) and of V16 (CLOCK1_50:
# pll_pix alone, route A). The board manual says 50 for both; pll_pix's counters (M 297, N 5) need 50.
# CORE_MHZ (default "20", the Template's rtl/pll.v): the core's `pll` outputs, one frequency per outclk, in order. An
# entry may carry a phase, `F@Pps` (the clock at F MHz, P ps after the others' rising edge, whole ps; the IP takes
# the nearest step of its VCO): a core's SDRAM_CLK, e.g. "85.909091 85.909091@6747ps", 208 degrees (de25_sdram_clk.sv).
#
# The IOPLLs (altera_iopll, "IOPLL Altera IP"), each Integer-N, direct compensation, with a locked output and no
# reconfiguration port (the parameters are the baseline's sys_pll.ip's, its src/ip/), ports refclk, rst, outclk_N,
# locked. Their sites are the qsf's location assignments (Template_DE25.qsf), none in bank 3A; no CLOCK_SPINE.
#   de25_pll_ddr    100 MHz      clk_ddr: ddr_axi4, the F2SDRAM port, ascal's Avalon side, hps_io's clk_100 slot
#                   with the fabric EMIF also the HVIO reconfiguration port (de25_pll_guard)
#   de25_pll_pix    148.5 MHz    clk_hdmi: ascal's output, the osd, the ADV7513 pixel bus; M 297 N 5 C 20, with the
#                   HVIO reconfiguration port (gui_en_hvio_reconf): de25_pclk sets M/N/C per 0x20 frame;
#                   + 148.5 at PIX_TX_PS: HDMI_TX_CLK, forwarded from the PLL (not a LUT inversion of clk_hdmi)
#   de25_pll_audio  24.576 MHz   clk_audio: audio_out, ddr_svc, the ADV7513's MCLK; Integer-N from 50 MHz cannot make
#                                it exactly, so the IP's actual frequency (its .ip, gui_actual_output_clock_frequency0)
#                                is what the build reports
#   de25_pll_core   CORE_MHZ     the core's `pll` (de25/rtl/pll.sv wraps it)
#   de25_pll_up     de25/core_up the upstream of a core's cascaded `pll`, only when that file exists (below)
#   de25_pll_vid    de25/vid_mhz a core's second PLL, only when that file exists (the core's own module wraps it)
#   de25_pll_vid_alt  de25/vid_alt_mhz  a second fixed rate for that clock, only when that file exists (below)
#   de25_pll_vid_alt2 de25/vid_alt2_mhz a third fixed rate, with de25_clkmux4 in place of de25_clkmux (below)
#   de25_pll_rate   de25/rate_rows the other clock set of a core with several rates (docs/DE25-RATES.md), from the
#                   timed row, with the HVIO reconfiguration port when the file has more than one row; and de25_clksel
#
# de25/core_up (a core's, optional, in place of de25/core_mhz): `UM UN UC M N C0 C1 ...`, the core's `pll` cascaded
# from de25_pll_up on BF23 (docs/DE25_PLL.md, "A closer core clock"). de25/core_casc, from pll_pix, is refused.
# de25/vid_casc (in place of de25/vid_mhz): `S M N C0 ...`, de25_pll_vid cascaded from de25_pll_core's output S
# (docs/DE25_PLL.md, "A closer video clock"); de25_pll_core is then the upstream, so not with de25/core_up.
#
# Every input (REF_MHZ, CORE_MHZ, de25/core_mhz, core_up, vid_mhz, vid_casc, vid_alt_mhz, vid_alt2_mhz, core_casc) is
# checked before any IP is written. An optional IP whose input is absent (de25_pll_up; de25_pll_vid; de25_pll_vid_alt
# and de25_clkmux; de25_pll_vid_alt2 and de25_clkmux4; de25_pll_rate and
# de25_clksel; de25_emif_b) is removed with its generated RTL. The run deletes de25/ip/inputs.sha256 first and writes it last
# (de25/ip/inputs-stamp.sh: a sha256 over this script and those inputs), so a run that stops leaves none; build.sh's
# compile step refuses de25/ip when it is missing or is not the stamp of the inputs as they are now.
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
# de25_clkmux (only with de25/vid_alt_mhz): the same IP with two clock inputs, for a core that switches its second
# clock between two fixed rates, since no IOPLL here can be retuned: ports inclk0x, inclk1x, clkselect (1 = inclk1x),
# ena, outclk. It takes the place of that clock's de25_clkgate (the same enable settings).
#   NUM_CLOCKS 2                 two inputs
#   GLITCH_FREE_SWITCHOVER true  the select is taken into each input's own domain and the output stops low between
#                                the two, so clkselect may be asynchronous and no runt pulse reaches the core; the
#                                IP builds this from a few registers and gates ahead of the clock-control block
# de25_clkmux4 (only with de25/vid_alt2_mhz): NUM_CLOCKS 4, otherwise de25_clkmux's settings; ports inclk0x..inclk3x,
# clkselect[1:0] (n = inclknx), ena, outclk.
#
# de25_clksel (only with de25/rate_rows): de25_clkmux without ENABLE, so soft logic and no clock gate: the shell leaves
# a place for one selector with ENABLE, not for a set. Ports inclk0x, inclk1x, clkselect, outclk.
#
# PIX_TX_PS: HDMI_TX_CLK's phase, ps after clk_hdmi's rising edge, a TIME, kept in every mode (de25_pll_seq rounds it
# up to the VCO's 1/8 step); route A's site IOPLL_X106_Y53_N346 needs 5400..6000 (lint-a5.sh (T); docs/DE25-VIDEO-INTERFACE.md).
# 5555 = 16.5 VCO periods at 2970 MHz; it must equal de25_map.vh's DE25_PIX_TX_PS.
PIX_TX_PS=5555
set -eu
prog=${0##*/}
REF_MHZ=${1:-50}
CORE_MHZ=${2:-20}
die() { echo "$prog: $*" >&2; exit 1; }
ls *_DE25.qpf >/dev/null 2>&1 || die "run from the project root (no *_DE25.qpf here)"
set -f   # the frequency lists below are split on blanks, never globbed
# no stamp while this runs: a run that stops anywhere leaves none, and build.sh's compile step refuses de25/ip then
rm -f de25/ip/inputs.sha256

# ---- every input is checked here, before any IP is written
# num_ok S: S is ^[0-9]+(\.[0-9]+)?$, a frequency in MHz; freq_ok S: that, or that followed by @<digits>ps (F@Pps)
num_ok() { case $1 in ''|.*|*.|*.*.*|*[!0-9.]*) return 1;; esac; }
freq_ok() {
	case $1 in
		*@*ps) num_ok "${1%%@*}" || return 1; p=${1#*@}; p=${p%ps}
			case $p in ''|*[!0-9]*) return 1;; esac;;
		*) num_ok "$1";;
	esac
}
# freqs_ok WHAT LIST: LIST is one or more freq_ok tokens (CORE_MHZ, de25/vid_mhz, de25/vid_alt_mhz)
freqs_ok() {
	n=0
	for f in $2; do
		freq_ok "$f" || die "$1 entry '$f' is not a frequency in MHz, or F@Pps (MHz, whole ps)"
		n=$((n + 1))
	done
	[ "$n" -gt 0 ] || die "$1 lists no frequency"
}
num_ok "$REF_MHZ" || die "REF_MHZ '$REF_MHZ' is not a frequency in MHz"
[ "$REF_MHZ" = 50 ] || die "pll_pix's counters (M 297, N 5) need a 50 MHz V16 (REF_MHZ is $REF_MHZ)"
freqs_ok CORE_MHZ "$CORE_MHZ"
# route A: no core clock may come from pll_pix, which every mode change and Si5332 trim moves (the framework rule)
[ ! -e de25/core_casc ] ||
	die "de25/core_casc is refused on route A: a core clock would follow pll_pix; write de25/core_up (docs/DE25-VIDEO-INTERFACE.md, core ports)"
# a core's cascade (de25/core_up, above): exactly one line `UM UN UC M N C0 C1 ...`, each C optionally C@Pps
up=0
if [ -e de25/core_up ]; then
	up=1
	[ ! -e de25/core_mhz ] || die "de25/core_up and de25/core_mhz both exist: a core's pll takes one"
	{ [ -f de25/core_up ] && [ "$(grep -c '' de25/core_up)" = 1 ] && grep -q '[^[:space:]]' de25/core_up; } ||
		die "de25/core_up is not exactly one non-empty line"
	read -r up_m up_n up_c casc_m casc_n casc_cs < de25/core_up || :
	case $up_m$up_n$up_c$casc_m$casc_n in ''|*[!0-9]*) die "de25/core_up is not 'UM UN UC M N C0 C1 ...' in whole numbers";; esac
	[ -n "$casc_cs" ] || die "de25/core_up names no output counter"
	for c in $casc_cs; do
		case $c in *@*ps) cv=${c%%@*}; p=${c#*@}; p=${p%ps};; *) cv=$c; p=0;; esac
		case $cv$p in ''|*[!0-9]*) die "de25/core_up: output counter '$c' is not C or C@Pps (whole numbers)";; esac
		[ -n "$cv" ] && [ -n "$p" ] && [ "$cv" -ge 1 ] 2>/dev/null && [ "$cv" -le 510 ] ||
			die "de25/core_up: output counter '$c' is outside C 1..510"
	done
	# the IOPLL's limits (UG 813671): M 4..320, C 1..510, phase detector 10..325 MHz, VCO 600..3200 MHz
	up_ref=$(awk -v r="$REF_MHZ" -v m="$up_m" -v n="$up_n" -v c="$up_c" -v cm="$casc_m" -v cn="$casc_n" 'BEGIN {
		if (n < 1 || c < 1 || c > 510 || cn < 1 || m < 4 || m > 320 || cm < 4 || cm > 320) exit 1
		pfd = r / n; vco = pfd * m; f = vco / c; cpfd = f / cn; cvco = cpfd * cm
		if (pfd < 10 || pfd > 325 || vco < 600 || vco > 3200 || cpfd < 10 || cpfd > 325 || cvco < 600 || cvco > 3200) exit 1
		printf "%.6f", f }') || die "de25/core_up is outside an IOPLL's limits (M 4..320, C 1..510, phase detector 10..325 MHz, VCO 600..3200 MHz)"
fi
# a core's video PLL cascaded from its own pll (de25/vid_casc, above): `S M N C0 C1 ...`, each C optionally C@Pps
casc=0
if [ -e de25/vid_casc ]; then
	casc=1
	[ "$up" = 0 ] || die "de25/vid_casc and de25/core_up both exist: one cascade per project, and no IOPLL is both ends"
	[ ! -e de25/vid_mhz ] || die "de25/vid_casc and de25/vid_mhz both exist: the core's second PLL takes one"
	{ [ -f de25/vid_casc ] && [ "$(grep -c '' de25/vid_casc)" = 1 ] && grep -q '[^[:space:]]' de25/vid_casc; } ||
		die "de25/vid_casc is not exactly one non-empty line"
	read -r casc_s vc_m vc_n vc_cs < de25/vid_casc || :
	case $casc_s$vc_m$vc_n in ''|*[!0-9]*) die "de25/vid_casc is not 'S M N C0 C1 ...' in whole numbers";; esac
	[ -n "$vc_cs" ] || die "de25/vid_casc names no output counter"
	for c in $vc_cs; do
		case $c in *@*ps) cv=${c%%@*}; p=${c#*@}; p=${p%ps};; *) cv=$c; p=0;; esac
		case $cv$p in ''|*[!0-9]*) die "de25/vid_casc: output counter '$c' is not C or C@Pps (whole numbers)";; esac
		[ -n "$cv" ] && [ -n "$p" ] && [ "$cv" -ge 1 ] 2>/dev/null && [ "$cv" -le 510 ] ||
			die "de25/vid_casc: output counter '$c' is outside C 1..510"
	done
	# the reference is CORE_MHZ's output S, which must carry no phase
	casc_ref=$(printf '%s\n' "$CORE_MHZ" | awk -v s="$casc_s" '{ if (s + 1 <= NF) print $(s + 1) }')
	case $casc_ref in ''|*@*) die "de25/vid_casc: CORE_MHZ ($CORE_MHZ) has no output $casc_s without a phase";; esac
	awk -v r="$casc_ref" -v m="$vc_m" -v n="$vc_n" 'BEGIN { if (n < 1 || m < 4 || m > 320) exit 1
		pfd = r / n; vco = pfd * m; if (pfd < 10 || pfd > 325 || vco < 600 || vco > 3200) exit 1 }' ||
		die "de25/vid_casc is outside an IOPLL's limits on $casc_ref MHz (M 4..320, phase detector 10..325 MHz, VCO 600..3200 MHz)"
fi
# a core's second PLL and its second and third rates (below): each file a list as CORE_MHZ
vid=$casc vid_alt=0 vid_alt2=0
if [ -s de25/vid_mhz ]; then vid=1; vid_freqs=$(cat de25/vid_mhz); freqs_ok de25/vid_mhz "$vid_freqs"; fi
if [ -s de25/vid_alt_mhz ]; then
	[ "$vid" = 1 ] || die "de25/vid_alt_mhz without de25/vid_mhz or de25/vid_casc"
	vid_alt=1; alt_freqs=$(cat de25/vid_alt_mhz); freqs_ok de25/vid_alt_mhz "$alt_freqs"
fi
if [ -s de25/vid_alt2_mhz ]; then
	[ "$vid_alt" = 1 ] || die "de25/vid_alt2_mhz without de25/vid_alt_mhz"
	vid_alt2=1; alt2_freqs=$(cat de25/vid_alt2_mhz); freqs_ok de25/vid_alt2_mhz "$alt2_freqs"
fi
# a core with several clock rates (de25/rate_rows): the timed row makes de25_pll_rate; pll-rates.py has the full checks
rate=0
if [ -e de25/rate_rows ]; then
	rate=1
	rate_n=$(awk '{ sub(/#.*/, "") } $1 == "-" || $1 == "T" { n++ } END { print n + 0 }' de25/rate_rows)
	rate_row=$(awk -v n="$rate_n" '{ sub(/#.*/, "") } $1 == "T" || ($1 == "-" && n == 1) { $1 = $2 = $3 = ""; print }' de25/rate_rows)
	[ "$(printf '%s\n' "$rate_row" | grep -c '[^[:space:]]')" = 1 ] || die "de25/rate_rows has not exactly one timed row (T)"
	read -r rt_m rt_n rt_cs <<-EOF
		$rate_row
	EOF
	case $rt_m$rt_n in ''|*[!0-9]*) die "de25/rate_rows: the timed row's M or N is not a whole number";; esac
	[ -n "$rt_cs" ] || die "de25/rate_rows: the timed row names no output counter"
	awk -v r="$REF_MHZ" -v m="$rt_m" -v n="$rt_n" 'BEGIN { if (n < 1 || m < 4 || m > 320) exit 1
		pfd = r / n; vco = pfd * m; if (pfd < 10 || vco < 600 || vco > 3200) exit 1 }' ||
		die "de25/rate_rows: the timed row is outside an IOPLL's limits"
fi
# the fabric EMIF: only when the project's qsf lists its IP (the same test the input stamp makes); its memory clock
# is 1066.667 MHz, or de25/emif_b_mhz's 1333.333
emif=0; if sh de25/ip/inputs-stamp.sh --emif; then emif=1; fi
emif_mhz=1066.667
if [ -e de25/emif_b_mhz ]; then
	[ "$emif" = 1 ] || die "de25/emif_b_mhz without de25/ip/de25_emif_b.ip in the qsf"
	emif_mhz=$(cat de25/emif_b_mhz)
	case $emif_mhz in 1066.667|1333.333) ;; *) die "de25/emif_b_mhz: '$emif_mhz' is not 1066.667 or 1333.333";; esac
fi
command -v ip-deploy >/dev/null || PATH=/opt/altera/qsys/bin:$PATH
command -v ip-deploy >/dev/null || die "no ip-deploy (run inside the Quartus container)"
echo "$prog: PLL reference (BF23, and V16 for pll_pix) $REF_MHZ MHz"

# ---- the IP. An optional IP whose input is absent is removed, its .ip and its generated RTL, so none from an earlier
# run reaches the compile; de25_pll_core is removed in either form before it is written, so a switch between its two
# forms (CORE_MHZ, de25/core_up) leaves nothing of the other
drop() {
	for n in "$@"; do
		[ -e "de25/ip/$n.ip" ] || [ -e "de25/ip/$n" ] || continue
		rm -rf "de25/ip/$n.ip" "de25/ip/$n"
		echo "$prog: de25/ip/$n removed (its input is absent)"
	done
}
[ "$up" = 1 ] || drop de25_pll_up
[ "$vid" = 1 ] || drop de25_pll_vid
[ "$vid_alt" = 1 ] || drop de25_pll_vid_alt de25_clkmux
[ "$vid_alt2" = 1 ] || drop de25_pll_vid_alt2 de25_clkmux4
[ "$vid_alt2" = 0 ] || drop de25_clkmux
[ "$rate" = 1 ] || drop de25_pll_rate de25_clksel
[ "$emif" = 1 ] || drop de25_emif_b
rm -rf de25/ip/de25_pll_core.ip de25/ip/de25_pll_core

ip-deploy --component-name=intelclkctrl --output-name=de25_clkgate --output-directory=de25/ip \
	--family="Agilex 5" --part=A5EB013BB23BE4SCS \
	--component-parameter=NUM_CLOCKS=1 \
	--component-parameter=ENABLE=true \
	--component-parameter=ENABLE_TYPE=1 \
	--component-parameter=ENABLE_REGISTER_TYPE=1
[ -f de25/ip/de25_clkgate.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clkgate.ip" >&2; exit 1; }
echo "$prog: de25/ip/de25_clkgate.ip written"
# mkpll NAME [ip-deploy arguments]: one IOPLL on a REF_MHZ reference (BF23), outputs $freqs; F@Pps sets a phase in ps
mkpll() {
	name=$1; shift; n=0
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
# pll_ddr's second output (MISTER_DE25_DDRAM2_FAST): the fabric EMIF's AXI clock, one frequency its 3200 MHz VCO divides to
ddrf=
if [ -s de25/ddr_fast_mhz ]; then
	ddrf=$(cat de25/ddr_fast_mhz); freqs_ok de25/ddr_fast_mhz "$ddrf"
	case $ddrf in 200|266.666667|320) ;; *) die "de25/ddr_fast_mhz: '$ddrf' is not 200, 266.666667 or 320";; esac
fi
# with the fabric EMIF, the HVIO reconfiguration port: de25_pll_guard recalibrates a pll_ddr that does not lock at the start
freqs="100${ddrf:+ $ddrf}"
if [ "$emif" = 1 ]; then mkpll de25_pll_ddr --component-parameter=gui_en_hvio_reconf=true; else mkpll de25_pll_ddr; fi
# mkpll_adv NAME REF M N "C0[@Pps] C1 ..." [ip-deploy arguments]: an IOPLL as mkpll's, with its counters given
mkpll_adv() {
	name=$1; ref=$2; m=$3; nn=$4; cs=$5; shift 5; n=0
	for c in $cs; do
		case $c in
			*@*ps) ph=${c#*@}; ph=${ph%ps}; c=${c%@*}
				case $ph in ''|*[!0-9]*) echo "$prog: $name: phase '$ph' is not whole ps" >&2; exit 1;; esac
				set -- "$@" --component-parameter=gui_ps_units$n=ps --component-parameter=gui_phase_shift$n="$ph.0";;
		esac
		case $c$m$nn in ''|*[!0-9]*) echo "$prog: $name: '$c', M '$m' or N '$nn' is not a whole number" >&2; exit 1;; esac
		set -- "$@" --component-parameter=gui_divide_factor_c$n="$c"
		n=$((n + 1))
	done
	ip-deploy --component-name=altera_iopll --output-name="$name" --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=gui_pll_mode="Integer-N PLL" \
		--component-parameter=gui_operation_mode=direct \
		--component-parameter=gui_location_type="I/O Bank" \
		--component-parameter=gui_reference_clock_frequency="$ref" \
		--component-parameter=gui_use_locked=true \
		--component-parameter=gui_en_reconf=false \
		--component-parameter=gui_en_adv_params=true \
		--component-parameter=gui_multiply_factor="$m" \
		--component-parameter=gui_divide_factor_n="$nn" \
		--component-parameter=gui_number_of_clocks=$n "$@"
	[ -f "de25/ip/$name.ip" ] || { echo "$prog: ip-deploy wrote no de25/ip/$name.ip" >&2; exit 1; }
	echo "$prog: de25/ip/$name.ip written (reference $ref MHz, M $m, N $nn, C $cs)"
}
mkpll_adv de25_pll_pix 50 297 5 "20 20@${PIX_TX_PS}ps" --component-parameter=gui_en_hvio_reconf=true
freqs=24.576;    mkpll de25_pll_audio
# a core's cascade (de25/core_up, above): de25_pll_up on BF23 as the upstream, de25_pll_core on its one output
if [ "$up" = 1 ]; then
	mkpll_adv de25_pll_up "$REF_MHZ" "$up_m" "$up_n" "$up_c" --component-parameter=gui_enable_upstream_out_clk=true
	mkpll_adv de25_pll_core "$up_ref" "$casc_m" "$casc_n" "$casc_cs" --component-parameter=gui_enable_permit_cal=true
else
	freqs=$CORE_MHZ
	if [ "$casc" = 1 ]; then mkpll de25_pll_core --component-parameter=gui_enable_upstream_out_clk=true
	else mkpll de25_pll_core; fi
fi
# a core's second PLL, when it has a clock no output of de25_pll_core can make (one VCO): de25/vid_mhz, a list as
# CORE_MHZ, read here (build.sh passes only CORE_MHZ). At an HVIO site it takes emu's PLL_REFCLK and PLL_REFRST
# (sys/emu_ports.vh), and the core gates its outputs until CLK_50M runs (the PSX core's de25/rtl/pll2.sv).
if [ "$casc" = 1 ]; then
	mkpll_adv de25_pll_vid "$casc_ref" "$vc_m" "$vc_n" "$vc_cs" --component-parameter=gui_enable_permit_cal=true
elif [ "$vid" = 1 ]; then
	freqs=$vid_freqs; mkpll de25_pll_vid
fi
# a second fixed rate for that clock (the PSX core's PAL video clock): de25/vid_alt_mhz, the same form, and the
# two-input selector de25_clkmux (above) that the core's module puts after the two PLLs
if [ "$vid_alt" = 1 ]; then
	freqs=$alt_freqs; mkpll de25_pll_vid_alt
	mux=de25_clkmux nmux=2
	if [ "$vid_alt2" = 1 ]; then freqs=$alt2_freqs; mkpll de25_pll_vid_alt2; mux=de25_clkmux4 nmux=4; fi
	ip-deploy --component-name=intelclkctrl --output-name=$mux --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=NUM_CLOCKS=$nmux \
		--component-parameter=GLITCH_FREE_SWITCHOVER=true \
		--component-parameter=ENABLE=true \
		--component-parameter=ENABLE_TYPE=1 \
		--component-parameter=ENABLE_REGISTER_TYPE=1
	[ -f de25/ip/$mux.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/$mux.ip" >&2; exit 1; }
	echo "$prog: de25/ip/$mux.ip written"
fi

if [ "$rate" = 1 ]; then
	set --
	[ "$rate_n" = 1 ] || set -- --component-parameter=gui_en_hvio_reconf=true
	rm -rf de25/ip/de25_pll_rate.ip de25/ip/de25_pll_rate
	mkpll_adv de25_pll_rate "$REF_MHZ" "$rt_m" "$rt_n" "$rt_cs" "$@"
	ip-deploy --component-name=intelclkctrl --output-name=de25_clksel --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=NUM_CLOCKS=2 \
		--component-parameter=GLITCH_FREE_SWITCHOVER=true \
		--component-parameter=ENABLE=false
	[ -f de25/ip/de25_clksel.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clksel.ip" >&2; exit 1; }
	echo "$prog: de25/ip/de25_clksel.ip written"
fi

# de25_emif_b (only when the project lists it): the fabric-side LPDDR4's EMIF, "External Memory Interfaces
# (EMIF) IP - LPDDR4", with the parameters of Terasic's bank-B variant (RTL_LPDDR4_AXI4_Test, EMIF_Qsys_emif_ddr4a_0),
# except the two equalisation stages of calibration, which are off (as in the HPS's EMIF): with them the board took
# 5.75 s from user mode to "calibrated" on every core load, without them 1.19 s (docs/DE25.md, DDRAM2).
# At 1333.333 MHz: Terasic's 1333 MHz bank-B variant (LPDDR4_Test_NiosV, Qsys_emif_lpddr4a_0), docs/DE25-DDR-LATENCY.md.
if [ "$emif" = 1 ]; then
	case $emif_mhz in
	1066.667)
		set -- --component-parameter=PHY_REFCLK_FREQ_MHZ=166.6667 \
			--component-parameter=JEDEC_OVERRIDE_TABLE_PARAM_NAME=MEM_TRFCPB_NS,MEM_TCCD_NS,MEM_TCMDCKE_NS,MEM_TCKCKEH_NS,MEM_TZQCKE_NS,MEM_TESCKE_NS,MEM_RD_POSTAMBLE_CYC,MEM_WR_POSTAMBLE_CYC,MEM_TRFCAB_NS \
			--component-parameter=MEM_TCCD_NS=16.0 \
			--component-parameter=MEM_TCMDCKE_NS=2.81 \
			--component-parameter=MEM_TCKCKEH_NS=2.81 \
			--component-parameter=MEM_TZQCKE_NS=2.81 \
			--component-parameter=MEM_TESCKE_NS=2.81 \
			--component-parameter=MEM_RD_POSTAMBLE_CYC=0 \
			--component-parameter=MEM_WR_POSTAMBLE_CYC=0 \
			--component-parameter=MEM_TRFCPB_NS=90.0 \
			--component-parameter=MEM_TRFCAB_NS=180.0;;
	*)	set -- --component-parameter=PHY_REFCLK_FREQ_MHZ=166.6666 \
			--component-parameter=JEDEC_OVERRIDE_TABLE_PARAM_NAME=MEM_TCCD_NS \
			--component-parameter=MEM_TCCD_NS=8.0;;
	esac
	ip-deploy --component-name=emif_io96b_lpddr4 --output-name=de25_emif_b --output-directory=de25/ip \
		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
		--component-parameter=MEM_NUM_CHANNELS=1 \
		--component-parameter=MEM_CHANNEL_DATA_DQ_WIDTH=32 \
		--component-parameter=MEM_DIE_DENSITY_GBITS=4 \
		--component-parameter=MEM_CHANNEL_CS_WIDTH=1 \
		--component-parameter=MEM_OPERATING_FREQ_MHZ_AUTOSET_EN=false \
		--component-parameter=MEM_OPERATING_FREQ_MHZ="$emif_mhz" \
		--component-parameter=CTRL_DM_EN=true \
		--component-parameter=CTRL_RD_DBI_EN=true \
		--component-parameter=PHY_REFCLK_FREQ_MHZ_AUTOSET_EN=false \
		--component-parameter=PHY_REFCLK_ADVANCED_SELECT_EN=true \
		--component-parameter=PHY_AC_PLACEMENT=BOT \
		--component-parameter=DEBUG_TOOLS_EN=false \
		--component-parameter=INSTANCE_ID=1 \
		--component-parameter=ADV_CAL_ENABLE_REQ=false \
		--component-parameter=ADV_CAL_ENABLE_WEQ=false \
		"$@" \
		"--component-parameter=PHY_SWIZZLE_MAP=PIN_SWIZZLE_CH0_DQS0=0,1,6,7,2,4,5,3;PIN_SWIZZLE_CH0_DQS1=15,14,8,9,13,12,10,11;PIN_SWIZZLE_CH0_DQS2=18,17,21,19,20,16,22,23;PIN_SWIZZLE_CH0_DQS3=26,28,27,29,25,24,31,30;"
	[ -f de25/ip/de25_emif_b.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_emif_b.ip" >&2; exit 1; }
	echo "$prog: de25/ip/de25_emif_b.ip written (memory clock $emif_mhz MHz)"
fi

# the reference the PLLs were made for: de25.sdc checks it is 50, build.sh's manifest step records it as refclk_hz
echo "$REF_MHZ" > de25/ip/refclk_mhz
echo "$prog: de25/ip/refclk_mhz = $REF_MHZ"
# last: the stamp of every input this run read (de25/ip/inputs-stamp.sh), which build.sh's compile step checks
stamp=$(sh de25/ip/inputs-stamp.sh "$REF_MHZ" "$CORE_MHZ")
case $stamp in *[!0-9a-f]*|'') die "de25/ip/inputs-stamp.sh printed '$stamp', not a sha256";; esac
[ ${#stamp} -eq 64 ] || die "de25/ip/inputs-stamp.sh printed '$stamp', not a sha256"
echo "$stamp" > de25/ip/inputs.sha256
echo "$prog: de25/ip/inputs.sha256 = $stamp"
