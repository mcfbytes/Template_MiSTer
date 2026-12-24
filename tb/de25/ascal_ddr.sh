#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The real scaler against the real DDR bridge (tb/de25/ascal_ddr_tb.sv; DESIGN.md 2.5, FC2 item 8).
#   tb/de25/ascal_ddr.sh [ARM ...]     ARM = name of a row below (default: all)
# sys/ascal.vhd, unedited, is translated to a Verilog netlist by GHDL's synthesis (ghdl --synth --out=verilog) with
# the build's generics and N_BURST 2048 or 256; verilator builds it with ddr_axi4 (RD_OUT/WR_OUT/MAXB as the top
# instantiates it) and the bench; each arm runs at port latencies 8 16 32 64 and, as its picture reference, 2.
# fbd-*: ascal on a plain in-order Avalon memory, no bridge; fbj-*: the bridge against a slave whose latency per
# burst is LAT plus 0..32. A latency's picture is "ok" when every output line of the last frame equals the reference's; else the count of
# lines that differ. Prints one table, writes $O/table.txt.
# env: ASCAL_DDR_OUT (default tb/out/ascal_ddr), ASCAL_DDR_JOBS (8), ASCAL_DDR_LATS ("8 16 32 64"),
#      GHDL (ghdl on the host: the container has none), ASCAL_DDR_IMAGE (verilator with docker, when the host's PATH
#      has none; default r513-vl:local). The C++ is compiled and run on the host, whose g++ the container lacks,
#      TB_RD_OUT TB_WR_OUT TB_MAXB (ddr_axi4's parameters, default 4 4 16)
set -eu
cd "$(dirname "$0")/../.."
O=${ASCAL_DDR_OUT:-tb/out/ascal_ddr}
JOBS=${ASCAL_DDR_JOBS:-8}
LATS=${ASCAL_DDR_LATS:-8 16 32 64}
IMG=${ASCAL_DDR_IMAGE:-r513-vl:local}
RO=${TB_RD_OUT:-4} WO=${TB_WR_OUT:-4} MB=${TB_MAXB:-16}
GHDL=${GHDL:-ghdl}
# name | N_BURST | plusargs (the core's input is NES-sized, 256x224 at NES timing, or 1920x1080p60; the frame
# measured is the last, after the input picture has reached DDR)
ARMS_ALL="nn1-2048|2048|+mode=0 +inp=nes +nframes=4
poly3-2048|2048|+mode=12 +inp=nes +nframes=4
nn1-256|256|+mode=0 +inp=nes +nframes=4
poly3-256|256|+mode=12 +inp=nes +nframes=4
fb-2048|2048|+mode=0 +fb=1 +inp=nes +nframes=2
fb-256|256|+mode=0 +fb=1 +inp=nes +nframes=2
fb-poly-2048|2048|+mode=12 +fb=1 +inp=nes +nframes=2
fbd-2048|2048|+mode=0 +fb=1 +direct=1 +inp=nes +nframes=2
fbj-2048|2048|+mode=0 +fb=1 +jit=32 +inp=nes +nframes=2
fb-s8192-2048|2048|+mode=0 +fb=1 +stride=8192 +inp=nes +nframes=2
fb640-2048|2048|+mode=0 +fb=1 +fbw=640 +fbh=480 +inp=nes +nframes=2
fb640-s4096-2048|2048|+mode=0 +fb=1 +fbw=640 +fbh=480 +stride=4096 +inp=nes +nframes=2
full-poly3-2048|2048|+mode=12 +inp=nes +full=1 +nframes=4
hd-nn1-2048|2048|+mode=0 +inp=hd +nframes=3
hd-poly3-2048|2048|+mode=12 +inp=hd +nframes=3
hd-nn1-256|256|+mode=0 +inp=hd +nframes=3
hd-poly3-256|256|+mode=12 +inp=hd +nframes=3"
want=${*:-$(echo "$ARMS_ALL" | cut -d'|' -f1)}
mkdir -p "$O"

command -v "$GHDL" >/dev/null || { echo "ascal_ddr.sh: needs GHDL with synthesis on the host (GHDL=...)" >&2; exit 2; }
HOSTVL=$(command -v verilator || true)
if [ -n "$HOSTVL" ]; then VLROOT=$(verilator --getenv VERILATOR_ROOT)
elif command -v docker > /dev/null; then VLROOT=$PWD/$O/vlroot
else echo "ascal_ddr.sh: needs verilator on PATH, or docker with ASCAL_DDR_IMAGE" >&2; exit 2; fi
for nb in 2048 256; do
	echo "$want" | tr ' ' '\n' | while read -r a; do echo "$ARMS_ALL" | grep "^$a|$nb|"; done | grep -c . > /dev/null || continue
	# RAMBASE 0x1E00_0000 and RAMSIZE 0x0080_0000 (DESIGN 2.5), the generics sys_top_de25 gives it
	"$GHDL" --synth --std=08 -frelaxed -Wno-hide --out=verilog -gRAMBASE=00011110000000000000000000000000 \
		-gRAMSIZE=00000000100000000000000000000000 -gN_BURST=$nb -gN_AW=28 -gN_DW=128 -gFRAC=8 -gPALETTE2=false \
		sys/ascal.vhd -e ascal > "$O/ascal_nb$nb.v" 2> "$O/synth_nb$nb.log" ||
		{ echo "ascal_ddr.sh: GHDL synthesis failed (N_BURST $nb)"; tail -5 "$O/synth_nb$nb.log"; exit 1; }
	rm -rf "${O:?}/obj_nb$nb"
	VA="--cc --exe --main --timing -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style
		-Wno-MULTIDRIVEN -Wno-COMBDLY -Wno-TIMESCALEMOD -Wno-INITIALDLY -DMISTER_LW
		-DTB_RD_OUT=$RO -DTB_WR_OUT=$WO -DTB_MAXB=$MB --top-module ascal_ddr_tb -Mdir $O/obj_nb$nb -o vsim
		sys/lw_cdc.sv sys/de25/ddr_axi4.sv $O/ascal_nb$nb.v tb/de25/ascal_ddr_tb.sv"
	# the container's verilator has no compiler: its own runtime is copied once into $O/vlroot for the host's
	if [ -n "$HOSTVL" ]; then verilator $VA > "$O/build_nb$nb.log" 2>&1
	else docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/w" -w /w "$IMG" sh -c "
		[ -d $O/vlroot/include ] || { mkdir -p $O/vlroot && cp -r /usr/share/verilator/* $O/vlroot/; }
		verilator $(echo $VA)" > "$O/build_nb$nb.log" 2>&1
	fi ||
		{ echo "ascal_ddr.sh: verilator failed (N_BURST $nb, $O/build_nb$nb.log)"; grep -m5 '%Error' "$O/build_nb$nb.log"; exit 1; }
	nice make -s -C "$O/obj_nb$nb" -f Vascal_ddr_tb.mk -j "$JOBS" VERILATOR_ROOT="$VLROOT" OPT_FAST=-O2 \
		>> "$O/build_nb$nb.log" 2>&1 || { echo "ascal_ddr.sh: the C++ build failed (N_BURST $nb)"; exit 1; }
done

jobs=$O/jobs.txt
: > "$jobs"
for a in $want; do
	row=$(echo "$ARMS_ALL" | grep "^$a|") || { echo "unknown arm $a"; exit 2; }
	nb=$(echo "$row" | cut -d'|' -f2); pa=$(echo "$row" | cut -d'|' -f3)
	for l in 2 $LATS; do echo "$a $nb $l $pa" >> "$jobs"; done
done
W=$PWD
xargs -P "$JOBS" -L 1 sh -c 'd='"$O"'/run/$0-$2; mkdir -p $d; cd $d; nice '"$W/$O"'/obj_nb$1/vsim +lat=$2 $3 $4 $5 $6 > run.log 2>&1; echo $0 $2 rc=$?' < "$jobs" > "$O/runs.log" 2>&1 || true

{
printf '%-14s %4s %14s %8s %8s %4s %6s %6s %6s %5s %s\n' arm lat 'rd words/brst' 'rd MB/s' 'wr MB/s' 'inf' 'owed' 'busy%' 'worst' 'lit%' 'picture'
for a in $want; do
	ref=$O/run/$a-2/lines.txt
	for l in 2 $LATS; do
		d=$O/run/$a-$l
		t=$(cat "$d/tb.txt" 2>/dev/null || echo "")
		if [ -z "$t" ]; then echo "$a $l: NO RESULT ($(tail -2 "$d/run.log" 2>/dev/null | tr '\n' ' '))"; continue; fi
		set -- $t
		pic=ref
		if [ "$l" != 2 ]; then
			n=$(diff "$ref" "$d/lines.txt" | grep -c '^>' || true)
			[ "$n" = 0 ] && pic=ok || pic="UNDERRUN $n"
		fi
		[ "${19}" = 0 ] || pic="$pic, ${19} OUT OF RANGE"
		[ "${21}" = 0 ] || pic="$pic, rerr"
		# the framebuffer arms carry their own ground truth: lines with a wrong pixel, against fb_pix
		case $a in fb*) [ "${29}" = 0 ] && pic="$pic; every pixel right" || pic="$pic; ${31} WRONG PIXELS on ${29} lines from line ${30}";; esac
		lit=$(( ${27} * 100 / (${25} + 1) ))
		printf '%-14s %4s %14s %8s %8s %4s %6s %6s %6s %5s %s\n' "$a" "$l" "$3/$2" "$8" "${10}" "${12}" "${13}" "${15}" "${17}" "$lit" "$pic"
	done
done
} > "$O/table.txt"
cat "$O/table.txt"
grep -q 'NO RESULT\|OUT OF RANGE' "$O/table.txt" && exit 1
exit 0
