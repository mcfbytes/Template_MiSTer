#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Planted faults for the mailbox's feeder, request record, walker and master, and for the LW SECTOR feeder: each line
# of tb/de25/ocram_faults.txt is one edit of one file under sys/, built into one of the shapes below. A shape's bench
# must pass on sys/ as it is; then each mutant must change its file, compile, and end with a failed check.
# usage: tb/de25/ocram_faults.sh [NAME ...]    the named mutants, or all of them
#        tb/de25/ocram_faults.sh --list-only   only that each edit changes its file (sed alone, no simulator)
# env:   LW_TB_IMAGE as tb/run.sh, when the host has no iverilog; LW_TB_JOBS mutants at once (default 4);
#        OCF_OUT the logs (default tb/out/ocram_faults, inside the tree)
# exit:  0 every mutant caught; 1 not; 2 a tool is missing or a name is unknown
set -u
cd "$(dirname "$0")/../.." || exit 2
T=tb/de25/ocram_faults.txt
O=${OCF_OUT:-tb/out/ocram_faults}
LIST=0; if [ "${1:-}" = --list-only ]; then LIST=1; shift; fi
if [ $LIST = 0 ] && [ -z "${OCF_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	[ -n "${LW_TB_IMAGE:-}" ] || { echo "tb/de25/ocram_faults.sh: needs iverilog, or LW_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e OCF_INNER=1 -e OCF_OUT -e LW_TB_JOBS -v "$PWD:/w" -w /w \
		"$LW_TB_IMAGE" sh tb/de25/ocram_faults.sh "$@"
fi
mkdir -p "$O"

RX="sys/hps_ocram_rx.sv sys/ocram_xing.sv sys/ocram_ring_rd.sv sys/ocram_bind.sv sys/ocram_mnt_wr.sv sys/ocram_osd_wr.sv"
RX="$RX sys/ocram_blk_req.sv sys/lw_cdc.sv"
OC="sys/hps_ocram_master.sv sys/ocram_axi.sv sys/ocram_arb.sv sys/ocram_evt_wr.sv $RX"
SEC="-s ocram_tb -DOCRAM_TB_SYS_HP_PS=14762 -DMISTER_OCRAM -DMISTER_OCRAM_OSD -DMISTER_OCRAM_POLL=10"
SEC="$SEC -DMISTER_OCRAM_SECTOR_SLOT=2 -DMISTER_OCRAM_SECTOR_FRAME=588"
MNT="-DMISTER_OCRAM_MOUNT0_SLOT=3 -DMISTER_OCRAM_MOUNT1_SLOT=4 -DMISTER_OCRAM_MOUNT_FRAME=512"
SF="-s sfeed_tb -DMISTER_LW -DMISTER_LW_SECTOR_SLOT=1 -DMISTER_OCRAM -DMISTER_OCRAM_SECTOR_SLOT=1"
SFF="tb/sfeed_tb.sv tb/golden/gold_lw_sector.sv sys/lw_sector.sv $RX"
LWT="-DMISTER_LW -DLW_TB_PROBES -DMISTER_LW_PAD -DMISTER_LW_EVT -DMISTER_LW_OSD -DMISTER_LW_SECTOR_SLOT=1"
LWF="tb/lw_tb.sv tb/lw_stub_atom.sv sys/lw_cdc.sv sys/hps_lw_bridge.sv sys/lw_sys_window.sv sys/lw_pad.sv sys/lw_evt.sv"
LWF="$LWF sys/lw_sector.sv sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv sys/hps_io.sv sys/osd.v"
# shape NAME: D its macros and top, F its files
shape() {
	case $1 in
		sec)     D=$SEC; F="tb/ocram_tb.sv $OC sys/osd.v";;                              # tb/run.sh arm O's sec33
		secde25) D="$SEC -DMISTER_LW -DMISTER_DE25"; F="tb/ocram_tb.sv $OC sys/osd.v";;  # the same as the DE25 build
		mnt)     D="$SEC $MNT"; F="tb/ocram_tb.sv $OC sys/osd.v";;                       # arm O's mnt33
		g2w1)    D="$SF -DSFEED_TB_GAP=2 -DSFEED_TB_WIDE=1"; F=$SFF;;                    # arm C's
		g5w0)    D="$SF -DSFEED_TB_GAP=5 -DSFEED_TB_WIDE=0"; F=$SFF;;                    # arm C's
		lw0)     D=$LWT; F=$LWF;;                                                        # arm 0
		*) return 1;;
	esac
}
# build OUT [FILE COPY]: the shape set by shape(), with FILE read from COPY
build() {
	o=$1 g=$F
	[ $# -lt 3 ] || g=$(printf '%s' "$F" | sed "s#$2#$3#")
	# shellcheck disable=SC2086
	iverilog -g2012 $D -I sys -o "$o.vvp" $g > "$o.err" 2>&1
}

want=" $* " st=0 n=0 seen=" " bases=" "
: > "$O/jobs"
while IFS='|' read -r nm sh f sub; do
	case $nm in ''|\#*) continue;; esac
	[ $# -eq 0 ] || case $want in *" $nm "*) ;; *) continue;; esac
	n=$((n + 1)); seen="$seen$nm "
	if ! shape "$sh"; then echo "FAIL $nm: no shape $sh"; st=1; continue; fi
	case " $F " in *" sys/$f "*) ;; *) echo "FAIL $nm: shape $sh does not build sys/$f"; st=1; continue;; esac
	if ! sed -e "$sub" "sys/$f" > "$O/$nm.sv"; then echo "FAIL $nm: sed refused the edit"; st=1; continue; fi
	if cmp -s "sys/$f" "$O/$nm.sv"; then echo "FAIL $nm: the edit changes nothing in sys/$f"; st=1; continue; fi
	case $bases in *" $sh "*) ;; *) bases="$bases$sh ";; esac
	echo "$nm $sh sys/$f" >> "$O/jobs"
done < "$T"
for w in "$@"; do case $seen in *" $w "*) ;; *) echo "no mutant $w in $T" >&2; exit 2;; esac; done
[ $n -gt 0 ] || { echo "FAIL ocram_faults: no mutants in $T"; exit 1; }
if [ $LIST = 1 ]; then
	[ $st = 0 ] && echo "PASS ocram_faults: $n edits, each changes its file (nothing built)"
	exit $st
fi

J=${LW_TB_JOBS:-4}; k=0
for sh in $bases; do
	shape "$sh"; rm -f "$O/base_$sh.log"
	( build "$O/base_$sh" && vvp -n "$O/base_$sh.vvp" +lw_seed=1 > "$O/base_$sh.log" 2>&1 ) &
	k=$((k + 1)); if [ $k -ge "$J" ]; then wait; k=0; fi
done; wait; k=0
green=" "
for sh in $bases; do
	if grep -q '^PASSED: ' "$O/base_$sh.log" 2>/dev/null && ! grep -q '^FAIL' "$O/base_$sh.log"; then green="$green$sh "
	else echo "FAIL shape $sh: its bench does not pass on sys/ ($O/base_$sh.log, .err); its mutants are not judged"; st=1; fi
done
while read -r nm sh f; do
	case $green in *" $sh "*) ;; *) continue;; esac
	shape "$sh"; rm -f "$O/$nm.log" "$O/$nm.vvp"
	( build "$O/$nm" "$f" "$O/$nm.sv" && vvp -n "$O/$nm.vvp" +lw_seed=1 +first_fail > "$O/$nm.log" 2>&1 ) &
	k=$((k + 1)); if [ $k -ge "$J" ]; then wait; k=0; fi
done < "$O/jobs"; wait
c=0
while read -r nm sh f; do
	case $green in *" $sh "*) ;; *) echo "FAIL $nm: not judged, shape $sh"; continue;; esac
	if [ ! -f "$O/$nm.vvp" ]; then echo "FAIL $nm: does not compile ($O/$nm.err)"; st=1
	elif grep -q '^FAIL ' "$O/$nm.log"; then c=$((c + 1)); echo "pass $nm: caught by $sh ($(grep -m1 '^FAIL ' "$O/$nm.log" | cut -c6-120))"
	else echo "FAIL $nm: missed by $sh ($O/$nm.log)"; st=1; fi
done < "$O/jobs"
if [ $st = 0 ]; then echo "PASS ocram_faults: $n mutants, each caught; shapes that pass:$green"
else echo "FAIL ocram_faults: $c of $n mutants caught"; fi
exit $st
