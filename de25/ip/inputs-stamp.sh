#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The input stamp of de25/ip: one sha256 over everything de25/ip/make-ip.sh reads, so a compile can tell whether the
# IP in de25/ip was made from the inputs as they are now. Run from the project root, in or out of the Quartus
# container (sh, grep, sha256sum; no python3):
#   sh de25/ip/inputs-stamp.sh [REF_MHZ [CORE_MHZ]]   prints the stamp (make-ip.sh's defaults: 50, 20)
#   sh de25/ip/inputs-stamp.sh --emif                 exit 0 when the project's qsf lists de25/ip/de25_emif_b.ip
# make-ip.sh writes the stamp to de25/ip/inputs.sha256 at the end of a run; build.sh's compile step recomputes it and
# refuses a missing or different one. Covered: make-ip.sh's bytes, REF_MHZ, CORE_MHZ, the bytes or absence of
# de25/core_mhz, core_up, vid_mhz, vid_casc, vid_alt_mhz, vid_alt2_mhz, core_casc, rate_rows, ddr_fast_mhz and emif_b_mhz, and whether the qsf lists the fabric EMIF.
set -eu
prog=${0##*/}
# the qsf's IP_FILE line for the fabric EMIF as Quartus reads it: leading blanks, a "quoted" or {braced} path, ./
EMIF_ERE='^[[:space:]]*set_global_assignment[[:space:]]+-name[[:space:]]+IP_FILE[[:space:]]+["{]?(\./)?de25/ip/de25_emif_b\.ip["}]?[[:space:]]*$'
emif() { grep -Eqs "$EMIF_ERE" ./*_DE25.qsf; }
if [ "${1:-}" = --emif ]; then if emif; then exit 0; fi; exit 1; fi

ls ./*_DE25.qpf >/dev/null 2>&1 || { echo "$prog: run from the project root (no *_DE25.qpf here)" >&2; exit 1; }
REF_MHZ=${1:-50}
CORE_MHZ=${2:-20}
h() { sha256sum | cut -d' ' -f1; }
# part FILE: its bytes' sha256, or that it is absent
part() {
	if [ -f "$1" ]; then echo "$1 $(h < "$1")"
	elif [ -e "$1" ]; then echo "$1 not-a-file"
	else echo "$1 absent"; fi
}
{
	echo "de25/ip inputs 1"
	part de25/ip/make-ip.sh
	echo "REF_MHZ $(printf '%s' "$REF_MHZ" | h)"
	echo "CORE_MHZ $(printf '%s' "$CORE_MHZ" | h)"
	for f in de25/core_mhz de25/core_up de25/vid_mhz de25/vid_casc de25/vid_alt_mhz de25/vid_alt2_mhz de25/core_casc de25/rate_rows de25/ddr_fast_mhz de25/emif_b_mhz; do
		part "$f"
	done
	if emif; then echo "de25_emif_b listed"; else echo "de25_emif_b not listed"; fi
} | h
