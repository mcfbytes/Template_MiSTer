#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Read-only Si5332 test on a DE25-Nano: loads the probe core, runs status + dump + compare, saves the results.
# Run as root on the de25-test card from the kit's folder on /media/fat. Reboot afterwards to get the Menu back.
set -eu
kit=$(cd "$(dirname "$0")" && pwd)
rbf=I2C_Probe2_20261208.rbf
out=$kit/results-$(date +%Y%m%d-%H%M%S)
die() { echo "run.sh: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root"
[ -w /sys/class/misc/de25-fpga-load/load ] || die "no /sys/class/misc/de25-fpga-load: boot the de25-test card"
cd "$kit"
si=$kit/si5332.sh; [ -f "$si" ] || si=$kit/../si5332.sh
[ -f "$rbf" ] || die "no $rbf in $kit"
[ ! -f SHA256SUMS ] || sha256sum -c SHA256SUMS >/dev/null 2>&1 || die "SHA256SUMS does not match the kit files; download the kit again"
mkdir -p "$out"

echo "stopping the Menu and loading the probe core..."
killall MiSTer 2>/dev/null || true; sleep 1
cp "$rbf" /run/fpga/si5332kit.core.rbf
echo si5332kit.core.rbf > /sys/class/misc/de25-fpga-load/load
sleep 5
st=$(cat /sys/class/fpga_manager/fpga0/state)
[ "$st" = operating ] || die "FPGA state is '$st', not operating"
[ $(( $(devmem 0x20010000 32) )) -eq $((0x41355348)) ] || die "the shell did not answer (0x20010000); reboot and retry"
devmem 0x20010014 32 1
sleep 1

SI_DIR=$out sh "$si" status | tee "$out/si5332-status.txt"
SI_DIR=$out sh "$si" dump "$out/si5332-dump.txt" >/dev/null
echo
sh "$kit/compare.sh" "$out/si5332-dump.txt" | tee "$out/compare.txt" || true
{ uname -a; cat /etc/os-release 2>/dev/null | head -2; date; } > "$out/board.txt"
sync
echo
echo "results: $out"
echo "please post si5332-status.txt, si5332-dump.txt and compare.txt on the issue, then reboot"
