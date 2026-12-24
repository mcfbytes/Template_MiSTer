#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The disk lane (tb/de25/disk_tb.sv; docs/DE25-DISK.md). It works on a scratch copy of sys/, with the patch of
# tb/de25/OWED-disk.md applied when the tree does not have it yet.
#   run    every arm, or those named: A 8-bit, 2 slots; B 16-bit, 14.3 MHz, the shortest gaps; C 10 slots, 106 MHz;
#          D, H, I 8,192-byte blocks, the cases in three parts; E the longest gaps; G the crossings' delay models and
#          a slow on-chip RAM. Not in the default list: K, arm A's cases 6 (half) and 7 alone, for the faults seen there
#   F      each fault of tb/de25/disk_faults.txt, or those named, must turn its arm red; the run ends at the first
#          failure. One that does not compile or changes nothing fails
#   ports  no simulator: the patch applies; every fault changes its files. run and F start with it
# usage: tb/de25/disk.sh [run] [ARM...], tb/de25/disk.sh F [FAULT...], tb/de25/disk.sh ports
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12 when the host has none
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/disk
MODE=${1:-run}; [ $# -eq 0 ] || shift
case $MODE in run|F|ports) ;; *) echo "usage: tb/de25/disk.sh [run] [ARM...], F [FAULT...], ports" >&2; exit 2;; esac

mutate() {   # DIR FILES SCRIPT: 1 when a file does not change
	for f in $2; do
		sed "$3" "sys/de25/$f" > "$1/$f.mut"
		if cmp -s "sys/de25/$f" "$1/$f.mut"; then return 1; fi
	done
}

if [ -z "${DE25_TB_INNER:-}" ]; then
	rm -rf "$O/tree"; mkdir -p "$O/tree/tb/de25"
	cp -r sys "$O/tree/"; cp tb/de25/disk_tb.sv "$O/tree/tb/de25/"
	if ! grep -q MISTER_OCRAM_DISK sys/hps_ocram_master.sv; then
		mkdir -p "$O/tree/de25" "$O/tree/docs"; cp de25/de25.qip "$O/tree/de25/"
		cp tb/de25/parity.allow tb/de25/all.sh "$O/tree/tb/de25/"; cp docs/OCRAM_MAILBOX.md "$O/tree/docs/"
		sed -n '/^```diff/,/^```/p' tb/de25/OWED-disk.md | sed '1d;$d' > "$O/disk.patch"
		(cd "$O/tree" && GIT_CEILING_DIRECTORIES=$(dirname "$PWD") git apply ../disk.patch) || { echo "FAIL disk ports: the patch does not apply"; exit 1; }
	fi
	n=0
	while IFS='|' read -r name a files scr; do
		case $name in ''|'#'*) continue;; esac
		mutate "$O" "$files" "$scr" || { echo "FAIL disk ports: fault $name changes nothing"; exit 1; }
		n=$((n + 1))
	done < tb/de25/disk_faults.txt
	echo "ok   disk ports: $n faults change their files"
	[ "$MODE" = ports ] && exit 0
	if ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
		[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/disk.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
		exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
			-v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/disk.sh "$MODE" "$@"
	fi
fi

arm() {      # ARM: its macros and parameters, in $D and $P
	D="-DMISTER_DE25=1 -DMISTER_LW=1 -DMISTER_OCRAM=1 -DMISTER_OCRAM_DISK=1" P=
	case $1 in
	A) P="VD=2 BLKSZ=1 HPS=15625 DLY=6";;
	K) P="VD=2 BLKSZ=1 HPS=15625 DLY=6 PART=2";;
	B) P="VD=1 WIDE=1 BLKSZ=2 HPS=34921 DLY=1 SEED=2"; D="$D -DMISTER_OCRAM_DISK_GAP=3 -DMISTER_OCRAM_DISK_WGAP=3";;
	C) P="VD=10 BLKSZ=2 HPS=4717 DLY=2 SEED=3";;
	D) P="VD=3 WIDE=1 BLKSZ=6 HPS=15625 DLY=2 SEED=4 PART=1";;
	H) P="VD=3 WIDE=1 BLKSZ=6 HPS=15625 DLY=2 SEED=4 PART=2";;
	I) P="VD=3 WIDE=1 BLKSZ=6 HPS=15625 DLY=2 SEED=4 PART=3";;
	E) P="VD=2 BLKSZ=0 HPS=17857 DLY=29 SEED=5"; D="$D -DMISTER_OCRAM_DISK_GAP=15 -DMISTER_OCRAM_DISK_WGAP=31";;
	G) P="VD=4 BLKSZ=1 HPS=11640 DLY=3 LAT=60 SEED=6"; D="$D -DLW_TB_CDC";;
	*) echo "tb/de25/disk.sh: no arm $1" >&2; exit 2;;
	esac
}
build() {    # TREE OUT ARM [PARAMETER]: compiled inside the tree, so that its sys/ocram_cfg.vh is the one read
	arm "$3"; P="$P ${4:-}"
	out=$PWD/$O/$2; case $O in /*) out=$O/$2;; esac
	src=$1
	case $P in VD=1\ *)      # Icarus 12 refuses a one-element array port: a spare element that nothing drives
		src=$O/one; rm -rf "$src"; cp -r "$1" "$src"
		sed -i -E 's/^(.*\b(sd_lba|sd_blk_cnt|sd_buff_din) *\[VDNUM)\]/\1+1]/' "$src/sys/hps_io.sv" "$src/sys/de25/de25_disk_sys.sv"
		sed -i -E 's/^(wire .* (lba|cnt|din) \[VD)\];/\1+1];/' "$src/tb/de25/disk_tb.sv";;
	esac
	# shellcheck disable=SC2046,SC2086
	(cd "$src" && iverilog -g2012 -Wimplicit $D $(for p in $P; do echo "-Pdisk_tb.$p"; done) -I . -s disk_tb -o "$out.vvp" \
		tb/de25/disk_tb.sv sys/lw_cdc.sv sys/ocram_axi.sv sys/ocram_arb.sv sys/ocram_evt_wr.sv sys/hps_ocram_master.sv \
		sys/hps_io.sv sys/de25/de25_disk.sv sys/de25/de25_disk_ring.sv sys/de25/de25_disk_sys.sv) > "$O/$2.err" 2>&1 < /dev/null
}
play() {     # OUT
	vvp -n "$O/$1.vvp" > "$O/$1.log" 2>&1 < /dev/null || true
	grep -q '^PASSED' "$O/$1.log" && ! grep -q '^FAIL' "$O/$1.log"
}

bad=0 n=0
if [ "$MODE" = F ]; then
	while IFS='|' read -r name a files scr; do
		case $name in ''|'#'*) continue;; esac
		case " $* " in "  "|*" $name "*) ;; *) continue;; esac
		n=$((n + 1)); T=$O/mut
		rm -rf "$T"; cp -r "$O/tree" "$T"
		mutate "$O" "$files" "$scr" || { echo "FAIL F $name: changes nothing"; bad=$((bad + 1)); continue; }
		for f in $files; do cp "$O/$f.mut" "$T/sys/de25/$f"; done
		if ! build "$T" "mut_$name" "$a" STOP=1; then echo "FAIL F $name: does not compile ($O/mut_$name.err)"; bad=$((bad + 1))
		elif play "mut_$name" || ! grep -q '^FAIL ' "$O/mut_$name.log"; then echo "FAIL F $name: arm $a stays green"; bad=$((bad + 1))
		else echo "ok   F $name: arm $a red ($(grep -m1 '^FAIL ' "$O/mut_$name.log"))"; fi
	done < tb/de25/disk_faults.txt
	[ $n -gt 0 ] || { echo "FAIL F: no such fault: $*"; bad=1; }
else
	for a in ${*:-A B C D E G H I}; do
		n=$((n + 1))
		if ! build "$O/tree" "$a" "$a"; then echo "FAIL disk $a: compile ($O/$a.err)"; tail -5 "$O/$a.err"; bad=$((bad + 1)); continue; fi
		if grep -q 'implicit definition' "$O/$a.err"; then echo "FAIL disk $a: an implicit net ($O/$a.err)"; bad=$((bad + 1)); fi
		if play "$a"; then echo "ok   disk $a: $(grep '^PASSED' "$O/$a.log")"
		else echo "FAIL disk $a ($O/$a.log): $(grep -m1 '^FAIL' "$O/$a.log" || echo no verdict)"; bad=$((bad + 1)); fi
	done
fi
[ $bad -eq 0 ] && echo "PASS tb/de25/disk.sh $MODE: $n" || { echo "FAIL tb/de25/disk.sh $MODE: $bad of $n"; exit 1; }
