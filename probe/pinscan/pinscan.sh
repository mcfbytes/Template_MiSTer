#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25 pin scan's host tool (probe/pinscan/README.md): edge counts per pin, as MHz against BF23 (CLOCK2_50).
# Root on the board, busybox sh + devmem, with the pin-scan core loaded and released.
# usage: pinscan.sh status | scan [file] | raw | watch [n] [seconds] [file]
#   pinscan_names.txt beside this script names the channels; outputs go to /media/fat/i2cprobe/ (/root is read-only)
set -eu
B=$((0x20012100))          # LW bridge 0x2000_0000 + scan-out page 0x1_2000 + 0x100
OUT=${PS_OUT:-/media/fat/i2cprobe}
NAMES=${PS_NAMES:-$(dirname "$0")/pinscan_names.txt}
REF_MHZ=${PS_REF_MHZ:-50}  # BF23's nominal frequency
TOL_PPM=${PS_TOL_PPM:-1000}

rd() { v=$(devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32); echo $((v)); }
wr() { devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32 "$(printf '0x%08X' $(($2)))"; }
die() { echo "pinscan.sh: $*" >&2; exit 1; }
hex8() { printf '%08X' $(($1)); }

present() {
	s=$(cat "${PS_FPGA_STATE:-/sys/class/fpga_manager/fpga0/state}" 2>/dev/null || echo unknown)
	[ "$s" = operating ] || die "the FPGA is not configured (fpga0 state: $s)"
	m=$(( $(devmem 0x20010000 32) ))
	[ $m -eq $((0x41355348)) ] || die "no DE25 shell answers (SHELL_MAGIC 0x$(hex8 $m), not 0x41355348)"
	r=$(( $(devmem 0x2001000C 32) ))
	[ $(( (r >> 2) & 1 )) -eq 1 ] || die "the fabric is not released (SHELL_STAT 0x$(hex8 $r)); see RUN.md"
	m=$(rd 0)
	[ $m -eq $((0x5053434E)) ] || die "no pin scan answers: word 0 reads 0x$(hex8 $m), not 0x5053434E (\"PSCN\")"
	INFO=$(rd 1)
	[ $(( INFO >> 24 )) -eq 1 ] || die "INFO 0x$(hex8 $INFO): not version 1"
	NC=$(( INFO >> 16 & 255 )); REF=$(( INFO >> 8 & 255 )); GL=$(( INFO & 255 ))
}

# waits until gate n has completed (each gate is 2^GL BF23 cycles, 0.34 s at 50 MHz)
wait_seq() {
	i=0
	while [ "$(rd 2)" -lt "$1" ]; do
		i=$((i + 1)); [ $i -lt 100 ] || die "no gate completed in 10 s (SEQ $(rd 2), STATUS $(rd 3))"; sleep 0.1
	done
}

# one consistent read of channel $1's three gates: C0 C1 C2 (newest first), from one SEQ
chan() {
	t=0
	while :; do
		s0=$(rd 2); wr 4 "$1"; C0=$(rd 5); C1=$(rd 6); C2=$(rd 7); s1=$(rd 8)
		[ "$s0" -eq "$s1" ] && [ "$(rd 4)" -eq "$1" ] && break
		t=$((t + 1)); [ $t -lt 20 ] || die "channel $1: SEQ kept moving"
	done
}

# all channels, as "index c0 c1 c2" lines
snapshot() {
	wait_seq 4
	c=0
	while [ $c -lt "$NC" ]; do chan $c; echo "$c $C0 $C1 $C2"; c=$((c + 1)); done
}

# the table: joins the counts with the names and turns them into MHz against BF23
table() {
	awk -v names="$NAMES" -v refch="$REF" -v gl="$GL" -v nc="$NC" -v ref="$REF_MHZ" -v tol="$TOL_PPM" -v tmo="$1" '
	BEGIN {
		while ((getline l < names) > 0) { if (l ~ /^#/) continue; split(l, f, " "); pin[f[1]] = f[2]; bank[f[1]] = f[3]
			cls[f[1]] = f[6]; sig[f[1]] = f[7] }
		g = 2 ^ gl; v16 = nc - 1
		printf "%-3s %-5s %-5s %-12s %-14s %9s %9s %9s %12s %9s  %s\n", "ch", "pin", "bank", "class", "signal", \
			"gate0", "gate1", "gate2", "MHz", "+-ppm", "verdict"
	}
	{
		ch = $1; c0 = $2; c1 = $3; c2 = $4
		mx = c0; if (c1 > mx) mx = c1; if (c2 > mx) mx = c2
		mn = c0; if (c1 < mn) mn = c1; if (c2 < mn) mn = c2
		mult = (ch == v16) ? 1 : 16
		mhz = c0 * mult * ref / g
		ppm = (c0 > 0) ? 1e6 / c0 : 0
		stable = (mx - mn <= 2)
		if (mx == 0) v = "quiet"
		else if (!stable) v = sprintf("UNSTABLE (spread %d)", mx - mn)
		else {
			v = "clock"
			if (mhz > 0 && (mhz / 50 - 1) * 1e6 < tol && (1 - mhz / 50) * 1e6 < tol) v = "HIT ~50.000"
			if ((mhz / 125 - 1) * 1e6 < tol && (1 - mhz / 125) * 1e6 < tol) v = "HIT ~125.000"
			v = v sprintf(" (%+.1f ppm)", ((mhz > 87.5 ? mhz / 125 : mhz / 50) - 1) * 1e6)
		}
		if (ch == v16) v = v " [V16 itself]"
		if (ch == refch) v = v " [the gate reference]"
		if (tmo) v = v " GATE-TIMEOUT"
		printf "%-3d %-5s %-5s %-12s %-14s %9d %9d %9d %12.6f %9.2f  %s\n", ch, pin[ch], bank[ch], cls[ch], sig[ch], \
			c0, c1, c2, mhz, ppm, v
	}'
}

stamp() { date +%Y%m%d-%H%M%S; }

case "${1:-scan}" in
status)
	present
	st=$(rd 3)
	echo "pin scan v1: $((NC - 1)) pins + V16, gate 2^$GL cycles of channel $REF (BF23), timeout 2^$(rd 9) V16 cycles"
	echo "gates completed: $(rd 2); last gate timed out: $((st & 1)); a gate has timed out: $((st >> 1 & 1))"
	;;
scan)
	present
	mkdir -p "$OUT"
	f=${2:-$OUT/pinscan-$(stamp).txt}
	snap=$(snapshot)
	tmo=$(( $(rd 3) & 1 ))
	{
		echo "# pin scan $(date '+%F %T'), gates $(rd 2), BF23 nominal $REF_MHZ MHz, hit tolerance $TOL_PPM ppm"
		echo "$snap" | table "$tmo"
		echo "$snap" | table "$tmo" | awk 'NR > 1 && /HIT|clock|UNSTABLE/ { n++ } END { printf "# channels with edges: %d\n", n }'
	} | tee "$f"
	echo "# written to $f"
	;;
raw)
	present
	snapshot
	;;
watch)
	# repeats the scan, one line per round: V16's ppm against BF23, then every clocked pin's ppm (for a V16 trim)
	present
	mkdir -p "$OUT"
	n=${2:-20}; d=${3:-5}; f=${4:-$OUT/pinscan-watch-$(stamp).txt}
	k=0
	while [ $k -lt "$n" ]; do
		snap=$(snapshot)
		line=$(echo "$snap" | table "$(( $(rd 3) & 1 ))" | awk -v t="$(date +%T)" '
			NR > 1 && /HIT|clock/ { m = $9; if (m > 0) { nom = (m > 87.5) ? 125 : 50
				s = s sprintf(" %s=%.6f(%+.2fppm)", ($2 == "-" ? "V16" : $2), m, (m / nom - 1) * 1e6) } }
			END { print t s }')
		echo "$line" | tee -a "$f"
		k=$((k + 1)); [ $k -lt "$n" ] && sleep "$d"
	done
	echo "# written to $f"
	;;
*)
	sed -n '5,6p' "$0" | sed 's/^# //'; exit 2
	;;
esac
