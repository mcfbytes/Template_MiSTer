#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a DE25-Nano core: the Quartus Prime Pro 26.3 flow of de25/README.md, run through de25/tools/quartus-run.sh
# (the pinned container), then the HPS IO hash and the core's manifest.
#
# usage: de25/tools/build.sh [--from STEP] [--to STEP] [--ipgen-only] [--no-asm] [--detached] [REVISION]
#   REVISION      the project revision, default Template_DE25 (the project is the .qpf of that name)
#   STEP          one of: check prep ipgen compile asm pfg info reports hash manifest (in this order)
#   --from/--to   run only the steps from/to STEP (inclusive)
#   --ipgen-only  = --to ipgen            --no-asm  = --to compile
#   --detached    print, and do not run, the detached `docker run -d` form of the container steps (check..info),
#                 for a run that must outlive this shell; finish with `de25/tools/build.sh --from reports REVISION`.
#                 It checks the baseline on the host first (fetch-baseline.sh --check) and needs the libudev stub
#                 built; --to, --ipgen-only, --no-asm and a --from past info are refused with it
# env (all from the caller; this script holds no licence path and no NIC ID):
#   QUARTUS_IMAGE    the pinned image, default de25/quartus-pro:26.3.0.114-agilex5 (`check` refuses another build)
#   QUARTUS_LICENSE  licence file(s), colon-separated, as quartus-run.sh takes them (a compile needs them)
#   QUARTUS_MAC      the NIC ID the licence was issued for, as quartus-run.sh takes it
#   QUARTUS_RUN      the container runner, default de25/tools/quartus-run.sh (used by the container steps)
#   DE25_EXPECT_HPS_IO_HASH  the HPS IO hash the build must measure, or it FAILS: default generation 1's (GEN1_HASH
#                    below, the boot image's; every core built so far has it); `any` accepts another
#   DE25_REFCLK_MHZ  BF23's frequency, make-ip.sh's one parameter: 50, the only value it accepts (default 50);
#                    recorded as the manifest's refclk_hz (the host measures BF23 with TICKS and refuses a mismatch)
#   DE25_IN_CONTAINER=1      run the Quartus commands directly (set by the detached form, inside the image)
#   DE25_BUILD_SLOTS how many builds may run at once on this machine (default 2, 0 = no limit); a build waits for
#                    a free slot, an flock on a file in DE25_BUILD_SLOT_DIR (default $XDG_RUNTIME_DIR/de25-build-slots)
#
# Steps. Before the container steps, on the host: de25/tools/port-check.py --pre, and before a compile lint-a5.sh on the
# sources (<rev>.prelint.txt); a failure, or no python3, stops the build. In a core's file an initial value that Quartus
# Prime Pro ignores (lint rule (1), Warning 16754) stops it too, here and after the fit, unless de25/init16754.allow
# lists it (FILE|TEXT, as the build prints it, a line for each register). check: the image's Quartus build. prep: the baseline is the pinned commit (fetch-baseline.sh --check) and
# build_id.v is written. ipgen: de25/ip/make-ip.sh DE25_REFCLK_MHZ (a PLL output
# that cannot have its frequency is a failure, unless de25/pll_accept lists it), then quartus_ipgenerate. compile: de25/ip must
# carry make-ip.sh's stamp of the inputs as they are now (de25/ip/inputs.sha256, de25/ip/inputs-stamp.sh), then
# quartus_sh --flow compile (the qsf disables the assembler). asm: quartus_asm. pfg: the HPS-first core image; the file
# quartus_pfg actually wrote (x.core.rbf, or x.core.core.rbf where the token doubles) is the one the loader is given,
# and output_files/<rev>.rbf-name records it. info: quartus_pfg -i on it. The last three steps are Python and run on
# the host (the image may have no python3; a --detached run stops after info). reports: only for this compile's
# image (the sof no older than the fit report, the fit report no older than the synthesis report), each report's
# first line its sof's sha256: <rev>.fwdref.txt (Warnings 16746, 16749, 16788: use before declaration),
# <rev>.powerup.txt (every register whose initial or power-up value synthesis reports ignored, don't-care or not
# implemented, Warning 16754 and its relatives; no synthesis or flow report is a failure), <rev>.clocks.txt (the
# PLLs and clock IP the design adds, hash-risk items; placed clock gates not the sources' count is a failure),
# lint-a5.sh's post-fit run, <rev>.lint.txt (a failure stops the build), port-check.py --post (likewise), and
# <rev>.stage1.txt (stage 1 at 10 ns: PASS or NOT SHOWN, repeated in the summary, never a stop; no line at all is
# one). hash: the HPS IO hash from every source that prints one (the assembler report, the pfg log's
# Info (19848), the info); sources that print none are not a mismatch, sources that disagree are a failure, and so
# is no source at all; then de25/tools/hps_io_hash.py PARSES the hash from the image (the IO section the u32 at 0x408
# points to, its magic and type checked, the hash at +0x374) and cross-checks it by a search for the reported value:
# a bad magic or type, a parsed value that is not the reported one, or a search that does not find it exactly once
# at the parsed offset is a failure; the offset is shown against generation 1's 0x6A374. manifest: <image name less
# .rbf>.json beside the image (DESIGN.md 2.9), with the hash and offset parsed again from the image, which must be
# the hash step's.
# Timing (de25/tools/sta-verdict.sh): the compile's <rev>.sta.rpt is read after compile, and again by every run that
# starts at asm, pfg, info or reports; one missing or older than the fit report is a failure. An SDC constraint that was
# not applied and that de25/sdc_messages.allow (a core's, optional) does not list, or a clock with no constraint, stops
# the build: those paths are not timed. Timing not met: the script carries on and exits 3 at the end. The reports step, once all its checks pass, writes <rev>.verdict (the sof's
# sha256, the timing verdict); hash and manifest refuse to run without this sof's, and exit 3 on "timing NOT MET".
# The image is tied to its sof: a compile or an asm first deletes the old sof and everything made from it, pfg
# records both sha256s in <rev>.image, and info, reports, hash and manifest stop if either file is another now.
# One build at a time: about 10 minutes and 7 GB; past DE25_BUILD_SLOTS builds at once (default
# 2), a build waits for a slot.
set -eu

prog=${0##*/}
die() { echo "$prog: FATAL: $*" >&2; exit 1; }
say() { echo "$prog: $*"; }

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"

STEPS="check prep ipgen compile asm pfg info reports hash manifest"
# the project: the one *_DE25.qpf in the root (Template_DE25 in the Template, <core>_DE25 in a core), a dual-SDRAM
# <core>_DS_DE25.qpf not counted: that one is built by its name, as REVISION
proj=$(ls *_DE25.qpf 2>/dev/null | grep -v '_DS_DE25\.qpf$' | sed 's/\.qpf$//'); [ "$(echo "$proj" | wc -w)" -eq 1 ] || proj=Template_DE25
from=check to=manifest to_set='' detached=0 rev=$proj
while [ $# -gt 0 ]; do
	case $1 in
		--from) [ $# -ge 2 ] || die "--from needs a step"; from=$2; shift 2;;
		--to) [ $# -ge 2 ] || die "--to needs a step"; to=$2; to_set=$1; shift 2;;
		--ipgen-only) to=ipgen; to_set=$1; shift;;
		--no-asm) to=compile; to_set=$1; shift;;
		--detached) detached=1; shift;;
		-h|--help) sed -n '3,/^# Steps\./p' "$0" | sed '$d'; exit 0;;
		-*) die "unknown option $1 (see --help)";;
		*) rev=$1; shift;;
	esac
done
[ ! -f "$rev.qpf" ] || proj=$rev
export DE25_PROJECT="$rev"               # lint-a5.sh's
idx() { i=0; for s in $STEPS; do i=$((i + 1)); [ "$s" = "$1" ] && { echo $i; return; }; done; die "no step '$1' ($STEPS)"; }
nf=$(idx "$from"); nt=$(idx "$to")
# --detached always runs the container steps up to info: an end of the caller's, or a host step to start from, is refused
if [ "$detached" = 1 ]; then
	[ -z "$to_set" ] || die "--detached runs the container steps up to info: $to_set is refused (run without --detached)"
	[ "$nf" -le "$(idx info)" ] ||
		die "--detached runs the container steps (check..info); --from $from is a host step: run de25/tools/build.sh --from $from $rev"
fi
[ "$nf" -le "$nt" ] || die "--from $from comes after --to $to"
want() { n=$(idx "$1"); [ "$n" -ge "$nf" ] && [ "$n" -le "$nt" ]; }

[ -f "$proj.qpf" ] || die "no $proj.qpf in $root"
[ -f "$rev.qsf" ] || die "no revision $rev ($rev.qsf)"
out=output_files
sof=$out/$rev.sof rbf=$out/$rev.core.rbf
# the image quartus_pfg wrote, once the pfg step has run (DESIGN.md 2.9: hps=ON may double the token)
[ -s "$out/$rev.rbf-name" ] && rbf=$out/$(cat "$out/$rev.rbf-name")
info=$rbf.info
fit=$out/$rev.fit.rpt sta=$out/$rev.sta.rpt
# the core's own `pll` frequencies, one per outclk (make-ip.sh's CORE_MHZ): de25/core_mhz if the core has one
core_mhz=; [ -s de25/core_mhz ] && core_mhz=$(cat de25/core_mhz)
ref_set=${DE25_REFCLK_MHZ:+1}
: "${DE25_REFCLK_MHZ:=50}"
GEN1_OFFSET=0x6A374
GEN1_HASH=DF9589F2122209AF6D453BEE8BA0DD18F3192FA556B0B6E245CD3CB1A8FE4B1F
# the SDC messages the core accepts (de25/tools/sta-verdict.sh's ALLOW), if it has any
sdc_file=de25/sdc_messages.allow sdc_allow=; [ ! -f "$sdc_file" ] || sdc_allow=$sdc_file

: "${QUARTUS_IMAGE:=de25/quartus-pro:26.3.0.114-agilex5}"
export QUARTUS_IMAGE
: "${QUARTUS_RUN:=$root/de25/tools/quartus-run.sh}"
PINNED_BUILD="Version 26.3.0 Build 114"

# core_init LINT_OUTPUT: the initial values in core files that Quartus Prime Pro ignores and init16754.allow does not
# list. One line of the list accepts one site: a second register with the same text in that file needs its own
core_init() {
	left=$(sed -n -e 's/^  LIST \([^:]*:[0-9]*\): (1) declared with an initial value inside [^:]*: /\1|/p' \
		-e 's/^  LIST \([^:]*:[0-9]*\): (1) Warning 16754 in [^:]*: /\1|/p' "$1" | sort -u |
		awk 'BEGIN { while ((getline l < "de25/init16754.allow") > 0) ok[l]++ }
			{ sub(/:[0-9]*[|]/, "|"); if (ok[$0]-- <= 0) print }')
	[ -z "$left" ] || { printf '%s\n' "$left" >&2
		die "a core file's register loses its initial value (above): Quartus Prime Pro ignores it or applies it on every clock. Fix it, or list the line in de25/init16754.allow, once for each register ($1 has the line numbers)"; }
}
# lint-a5.sh before the compile. It reads output_files/ when there is one, an older build's then, so it is run in a
# directory of links to everything else
lint_sources() {
	mkdir -p "$out"; links=$root/$out/.prelint; rm -rf "$links"; mkdir "$links"
	for f in "$root"/*; do [ "$f" = "$root/$out" ] || ln -s "$f" "$links/"; done
	lint_rc=0; "$links/de25/tools/lint-a5.sh" > "$out/$rev.prelint.txt" 2>&1 || lint_rc=$?
	rm -rf "$links"
	[ "$lint_rc" = 0 ] || { cat "$out/$rev.prelint.txt" >&2; die "de25/tools/lint-a5.sh fails on the sources (see $out/$rev.prelint.txt)"; }
	core_init "$out/$rev.prelint.txt"
	say "$(tail -1 "$out/$rev.prelint.txt") on the sources"
}

# porting checks before the container steps, on the host (the image may have no python3): a failure stops the build,
# and so does a host without python3, which would skip them unseen (the host steps need it too)
if [ "${DE25_IN_CONTAINER:-0}" != 1 ] && [ "$nf" -le "$(idx info)" ]; then
	command -v python3 >/dev/null || die "no python3 on the host: de25/tools/port-check.py --pre cannot run"
	python3 -I de25/tools/port-check.py --pre "$rev" >&2 || die "de25/tools/port-check.py --pre $rev fails (above)"
	if [ "$nf" -le "$(idx compile)" ] && [ "$nt" -ge "$(idx compile)" ]; then lint_sources; fi
fi

if [ "$detached" = 1 ]; then
	stub=$root/.quartus-run/libudev-stub.so
	# docker would create a directory at a missing mount source, so the stub must exist before the command is given
	[ -f "$stub" ] || die "no $stub: build it first with any quartus-run.sh call (e.g. '$QUARTUS_RUN true')"
	# the container's prep step only sees that de25/baseline_hps.tcl exists: the baseline is checked here, on the host
	de25/tools/fetch-baseline.sh --check >&2 || die "de25/tools/fetch-baseline.sh --check fails: the detached command is not given"
	mounts= lmf= n=0
	if [ -n "${QUARTUS_LICENSE:-}" ]; then
		old_ifs=$IFS; IFS=:
		for f in $QUARTUS_LICENSE; do n=$((n + 1)); mounts="$mounts -v $f:/opt/license-$n.dat:ro"; lmf="${lmf:+$lmf:}/opt/license-$n.dat"; done
		IFS=$old_ifs
	fi
	echo "# the container steps of a $rev build, detached (logs in $out/build-$rev.log); then, on the host:"
	echo "#   de25/tools/build.sh --from reports $rev"
	echo "mkdir -p $out && docker run -d --name de25-build-$rev ${QUARTUS_MAC:+--mac-address $QUARTUS_MAC} \\"
	# DE25_REFCLK_MHZ only when the caller set it: unset, an ipgen inside makes the default and a compile reads the
	# frequency de25/ip was generated for (de25.sdc, the manifest), so a later step is never refused or re-defaulted
	echo "  --user $(id -u):$(id -g) -e HOME=/tmp -e DE25_IN_CONTAINER=1 ${ref_set:+-e DE25_REFCLK_MHZ=$DE25_REFCLK_MHZ} \\"
	echo "  -v $root:/w -w /w \\"
	echo "  -v $stub:/usr/lib/x86_64-linux-gnu/libudev.so.1.7.8:ro$mounts ${lmf:+-e LM_LICENSE_FILE=$lmf} \\"
	echo "  $QUARTUS_IMAGE sh -c 'sh de25/tools/build.sh --from ${from} --to info $rev > $out/build-$rev.log 2>&1'"
	echo "# follow: docker logs -f de25-build-$rev; tail -f $out/build-$rev.log; remove after: docker rm de25-build-$rev"
	exit 0
fi

q() {
	if [ "${DE25_IN_CONTAINER:-0}" = 1 ]; then "$@"
	else [ -x "$QUARTUS_RUN" ] || die "no quartus-run.sh at $QUARTUS_RUN (set QUARTUS_RUN)"; "$QUARTUS_RUN" "$@"; fi
}
step() { say "== $1: $2"; }
# pix_ip_phase IP MAKE_IP: the generated de25_pll_pix IP carries the outclk1 phase make-ip.sh asks for
# (gui_ps_units1 ps, gui_phase_shift1 PIX_TX_PS.0); otherwise prints what it found and fails
pix_ip_phase() {
	want_ps=$(sed -n 's/^PIX_TX_PS=\([0-9][0-9]*\)$/\1/p' "$2")
	[ "$(printf '%s\n' "$want_ps" | grep -c .)" = 1 ] || { echo "$2: PIX_TX_PS is not set once, to whole ps"; return 1; }
	[ -f "$1" ] || { echo "no $1"; return 1; }
	got=$(awk '/parameterId="gui_ps_units1"/ { p = "u" } /parameterId="gui_phase_shift1"/ { p = "s" }
		p != "" && /<ipxact:value>/ { v = $0; sub(/.*<ipxact:value>/, "", v); sub(/<\/ipxact:value>.*/, "", v); r[p] = v; p = "" }
		END { print r["u"] " " r["s"] }' "$1")
	[ "$got" = "ps $want_ps.0" ] || { echo "$1: outclk1 phase '$got', make-ip.sh asks for 'ps $want_ps.0'"; return 1; }
}
# pll_exact LOG: no output of a PLL of the core's (or of pll_ddr) missed its frequency in ip-deploy's messages, or
# de25/pll_accept lists it. pll_audio's always does (24.576271 MHz); a phase to the nearest VCO step is normal
pll_exact() {
	sed -n 's/^.*Warning: \([A-Za-z0-9_]*\)\.[^:]*: .*Actual outclk frequency \([0-9][0-9]*\) differs from requested.*/\1|\2/p' "$1" |
		sort -u | grep -v '^de25_pll_audio|0$' | {
		miss=0
		while read -r o; do
			if [ -f de25/pll_accept ] && sed 's/[[:space:]]*|[[:space:]]*/|/g' de25/pll_accept | grep -q "^$o|[0-9]"; then say "note: $o misses its frequency, accepted in de25/pll_accept"
			else say "$o misses the frequency asked for" >&2; miss=1; fi
		done
		return $miss
	}
}
# the reports, the hash offset and the manifest are Python, run on the host (the Quartus image may have none)
if want reports || want hash || want manifest; then
	command -v python3 >/dev/null || die "no python3: the reports, hash and manifest steps need it (run them on the host: --from reports)"
fi
timing_failed=0 timing=''

sha() { sha256sum "$1" | cut -d' ' -f1; }
# everything pfg and the steps after it make from a sof
drop_image() {
	for f in core.rbf core.rbf.info core.json core.core.rbf core.core.rbf.info core.core.json rbf-name image pfg.log hash; do
		rm -f "${out:?}/${rev:?}.$f"
	done
}
drop_sof() { drop_image; for f in sof asm.rpt verdict; do rm -f "${out:?}/${rev:?}.$f"; done; }
# the image is the one pfg made from the sof that is there now
image_is_sofs() {
	[ -f "$sof" ] || die "no $sof: run asm (--from asm)"
	[ -s "$out/$rev.image" ] || die "no $out/$rev.image, so nothing ties an image to $sof: run pfg (--from pfg)"
	read -r i_sof i_rbf i_name < "$out/$rev.image"
	rbf=$out/$i_name info=$out/$i_name.info
	[ -f "$rbf" ] || die "no $rbf: run pfg (--from pfg)"
	[ "$(sha "$sof")" = "$i_sof" ] || die "$rbf was made from another $sof than the one there now: run pfg (--from pfg)"
	[ "$(sha "$rbf")" = "$i_rbf" ] || die "$rbf is not the image pfg wrote: run pfg (--from pfg)"
}
# this compile's timing verdict, from its timing report: sets timing_failed, or stops the build
timing_read() {
	[ -f "$fit" ] || die "no $fit: run from compile (--from compile)"
	[ -f "$sta" ] || die "no $sta, so the timing of this fit is not known: run from compile (--from compile)"
	[ -z "$(find "$fit" -prune -newer "$sta")" ] ||
		die "$sta is older than $fit (another fit since), so the timing of this fit is not known: run from compile (--from compile)"
	rc=0; words=$(sh de25/tools/sta-verdict.sh "$sta" $sdc_allow) || rc=$?
	timing=$(printf '%s\n' "$words" | sed -n '/^timing /p')
	printf '%s\n' "$words" | sed -n '/^note: /p'
	# latches and clocks without a constraint are named in the fit report too
	grep -h '(335091)' "$fit" "$sta" | sort -u || true
	case $rc in
		0) timing_failed=0; say "$timing ($sta)";;
		3) timing_failed=1; say "TIMING: $timing, see $sta; continuing";;
		1) printf '%s\n' "$words" >&2; grep -h '(332060)' "$fit" "$sta" | sort -u >&2 || true
			die "$sta: a constraint is not applied, or a clock has none (above): paths of this fit are not timed. A message the core accepts goes into $sdc_file, then --from asm";;
		*) die "$words";;
	esac
}
# the verdict the reports step left for this sof: sets timing_failed, or stops the build
verdict_read() {
	v=$out/$rev.verdict
	[ -s "$v" ] || die "no $v (the reports step writes it when all its checks pass): run reports (--from reports)"
	[ "$(sed -n '1s/^sof sha256 //p' "$v")" = "$(sha "$sof")" ] || die "$v is another $sof's: run reports (--from reports)"
	case $(sed -n 2p "$v") in
		"timing met") timing_failed=0;;
		"timing NOT MET"*) timing_failed=1; say "TIMING: $(sed -n 2p "$v"); continuing";;
		*) die "$v has no timing verdict: run reports (--from reports)";;
	esac
}

# a build holds one slot's flock (fd 9) until it exits; with every slot held it waits and names the holders
slot_wait() {
	n=${DE25_BUILD_SLOTS:-2}
	[ "$n" -gt 0 ] 2>/dev/null || return 0
	command -v flock >/dev/null || { say "note: no flock, so builds are not limited to $n at once"; return 0; }
	dir=${DE25_BUILD_SLOT_DIR:-${XDG_RUNTIME_DIR:-/tmp}/de25-build-slots}
	mkdir -p "$dir" || die "cannot create $dir"
	told=0
	while :; do
		i=1
		while [ "$i" -le "$n" ]; do
			exec 9>>"$dir/slot$i"
			if flock -n 9; then
				printf '%s %s %s\n' "$$" "$root" "$rev" > "$dir/slot$i.who"
				say "build slot $i of $n"
				return 0
			fi
			exec 9>&-
			i=$((i + 1))
		done
		if [ "$told" = 0 ]; then
			say "waiting for a build slot; all $n are held (pid, tree, revision):"
			cat "$dir"/slot*.who 2>/dev/null | sed "s|^|$prog:   |"
			told=1
		fi
		sleep 15
	done
}
# the slot covers the container steps (check..info); the host-only steps after them need none
if [ "${DE25_IN_CONTAINER:-0}" != 1 ] && [ "$nf" -le "$(idx info)" ]; then slot_wait; fi

if want check; then
	step check "the image's Quartus build"
	v=$(q quartus_sh --version 2>&1) || { echo "$v" >&2; die "quartus_sh --version failed"; }
	echo "$v" | grep -q "$PINNED_BUILD" || { echo "$v" >&2; die "the image is not $PINNED_BUILD (never mix Quartus versions)"; }
	mkdir -p "$out"; echo "$v" | grep 'Version' | head -1 > "$out/$rev.quartus-version"
fi

if want prep; then
	step prep "the baseline, build_id.v"
	if [ "${DE25_IN_CONTAINER:-0}" = 1 ]; then
		[ -f de25/baseline_hps.tcl ] || die "no de25/baseline_hps.tcl: run de25/tools/fetch-baseline.sh on the host first"
	else
		de25/tools/fetch-baseline.sh --check
	fi
	# Template.sv includes build_id.v (the DE10 build writes it from sys/build_id.tcl)
	printf '`define BUILD_DATE "%s"' "$(date +%y%m%d)" > build_id.v
fi

if want ipgen; then
	step ipgen "the shell's IP variants, then quartus_ipgenerate"
	mkdir -p "$out"
	q sh de25/ip/make-ip.sh "$DE25_REFCLK_MHZ" ${core_mhz:+"$core_mhz"} > "$out/$rev.ipgen.log" 2>&1 ||
		{ cat "$out/$rev.ipgen.log" >&2; die "de25/ip/make-ip.sh failed"; }
	cat "$out/$rev.ipgen.log"
	# the stamp stands only once quartus_ipgenerate has made the IP's RTL: a failed or interrupted run leaves none
	mv de25/ip/inputs.sha256 de25/ip/inputs.sha256.pending
	pll_exact "$out/$rev.ipgen.log" || { rm -f de25/ip/inputs.sha256.pending
		die "a PLL cannot make the frequency asked for (above), and the IP takes the nearest one: a core clock at another speed. Correct the frequency, or accept the nearest with '<IP>|<output>|<its MHz>|<reason>' in de25/pll_accept"; }
	q quartus_ipgenerate "$proj" -c "$rev" --synthesis=verilog --clear_ip_generation_dirs ||
		{ rm -f de25/ip/inputs.sha256.pending; die "quartus_ipgenerate failed"; }
	mv de25/ip/inputs.sha256.pending de25/ip/inputs.sha256
fi

# a run that starts after the compile: the timing of the fit it starts from
if [ "$nf" -gt "$(idx compile)" ] && [ "$nf" -le "$(idx reports)" ]; then rm -f "$out/$rev.verdict"; timing_read; fi

if want compile; then
	step compile "quartus_sh --flow compile"
	# de25.sdc checks de25/ip/refclk_mhz (50, the only reference make-ip.sh accepts): a DE25_REFCLK_MHZ given for a
	# compile without the ipgen step must be the one the IP was generated for
	[ -s de25/ip/refclk_mhz ] || die "no de25/ip/refclk_mhz: run the ipgen step first"
	[ -z "$ref_set" ] || [ "$(cat de25/ip/refclk_mhz)" = "$DE25_REFCLK_MHZ" ] ||
		die "DE25_REFCLK_MHZ is $DE25_REFCLK_MHZ but de25/ip was generated for $(cat de25/ip/refclk_mhz) MHz: run ipgen"
	# de25/ip is gitignored: IP made from other inputs than these (make-ip.sh, its arguments, de25/core_mhz, core_up,
	# vid_mhz, vid_casc, vid_alt*, core_casc, the qsf's de25_emif_b line) is caught by make-ip.sh's stamp, not after the fit
	[ -s de25/ip/inputs.sha256 ] ||
		die "no de25/ip/inputs.sha256 (make-ip.sh writes it last; a failed or older ipgen leaves none): run ipgen (--from ipgen)"
	stamp=$(sh de25/ip/inputs-stamp.sh "$(cat de25/ip/refclk_mhz)" ${core_mhz:+"$core_mhz"}) ||
		die "de25/ip/inputs-stamp.sh failed"
	[ "$(cat de25/ip/inputs.sha256)" = "$stamp" ] ||
		die "de25/ip was made from other inputs than the tree's (de25/ip/inputs.sha256 is not $stamp): run ipgen (--from ipgen)"
	pix_ip_phase de25/ip/de25_pll_pix.ip de25/ip/make-ip.sh >&2 ||
		die "de25/ip/de25_pll_pix.ip is not what de25/ip/make-ip.sh makes now (a stale IP): run from ipgen (--from ipgen)"
	# from here the old sof, image and timing report describe nothing: a compile that stops leaves none of them
	drop_sof; rm -f "$sta" "$out/$rev.sta.summary"
	q quartus_sh --flow compile "$proj" -c "$rev"
	timing_read
	[ -f "$out/$rev.sta.summary" ] && grep -B1 -A2 'Slack' "$out/$rev.sta.summary" | head -40 || true
fi


if want asm; then
	step asm "quartus_asm"
	drop_sof
	q quartus_asm "$proj" -c "$rev"
	[ -f "$sof" ] || die "the assembler wrote no $sof"
fi

if want pfg; then
	rbf=$out/$rev.core.rbf
	step pfg "the HPS-first core image $rbf"
	drop_image
	[ -f "$sof" ] || die "no $sof: run asm (--from asm)"
	[ -z "$(find "$fit" -prune -newer "$sof")" ] || die "$sof is older than $fit (another fit since its asm): run asm (--from asm)"
	sof_sha=$(sha "$sof")
	q quartus_pfg -c "$sof" "$rbf" -o hps=ON -o hps_core_only=ON > "$out/$rev.pfg.log" 2>&1 ||
		{ cat "$out/$rev.pfg.log" >&2; die "quartus_pfg failed"; }
	cat "$out/$rev.pfg.log"
	wrote=
	for f in "$out/$rev.core.rbf" "$out/$rev.core.core.rbf"; do [ -f "$f" ] && wrote="$wrote ${f##*/}"; done
	# shellcheck disable=SC2086
	set -- $wrote
	[ $# -eq 1 ] || die "quartus_pfg wrote ${wrote:-no image} (expected exactly one of $rev.core.rbf, $rev.core.core.rbf)"
	echo "$1" > "$out/$rev.rbf-name"
	rbf=$out/$1 info=$out/$1.info
	echo "$sof_sha $(sha "$rbf") $1" > "$out/$rev.image"
	if [ "$1" = "$rev.core.rbf" ]; then say "quartus_pfg wrote $1 (the name given)"
	else say "NOTE: quartus_pfg wrote $1, not $rev.core.rbf (the token doubled): the loader is given $1"; fi
fi

if want info; then
	image_is_sofs
	step info "quartus_pfg -i $rbf"
	q quartus_pfg -i "$rbf" > "$info" 2>&1 || { cat "$info" >&2; die "quartus_pfg -i failed"; }
fi

if want reports; then
	step reports "the forward-reference report, the power-up report, the clock IP, lint after the fit, stage 1"
	rm -f "$out/$rev.stage1.txt"
	# the reports are this compile's: the sof no older than the fit report, the fit report no older than synthesis's;
	# each report written here starts with the sof's sha256, the image it describes
	for f in "$sof" "$out/$rev.fit.rpt" "$out/$rev.syn.rpt" "$out/$rev.flow.rpt"; do
		[ -f "$f" ] || die "no $f: the reports need a compile and its asm (--from compile)"
	done
	[ -z "$(find "$out/$rev.fit.rpt" -prune -newer "$sof")" ] ||
		die "$sof is older than $out/$rev.fit.rpt (another fit since its asm): run asm (--from asm)"
	[ -z "$(find "$out/$rev.syn.rpt" -prune -newer "$out/$rev.fit.rpt")" ] ||
		die "$out/$rev.fit.rpt is older than $out/$rev.syn.rpt (a synthesis since that fit): run from compile (--from compile)"
	image_is_sofs
	sof_sha=$i_sof
	bind() { { echo "sof sha256 $sof_sha"; cat "$1"; } > "$1.tmp" && mv "$1.tmp" "$1"; }
	# Quartus Prime Pro's use-before-declaration warnings (16746 an implicit net, 16749, 16788 an undriven one in a
	# generate block), every one listed: a shared-file site the lead rules on
	grep -h -E '\((16746|16749|16788)\)' "$out/$rev.syn.rpt" | sort -u > "$out/$rev.fwdref.txt"
	bind "$out/$rev.fwdref.txt"
	say "$out/$rev.fwdref.txt: $(($(wc -l < "$out/$rev.fwdref.txt") - 1)) lines (Warnings 16746, 16749, 16788)"
	sed '1d; s/^/  /' "$out/$rev.fwdref.txt"
	# every 16788 must be one de25/tools/fwdref16788.allow lists (FILE SIGNAL: the file's basename, the net's name); a
	# new one, or one this cannot read, fails the build
	allow=de25/tools/fwdref16788.allow
	[ -f "$allow" ] || die "no $allow"
	new16788=$(awk 'FILENAME == ARGV[1] { sub(/#.*/, ""); if (NF == 2) ok[$1 " " $2] = 1; next }
		/\(16788\)/ { k = ""
			if (match($0, /Net "[^"]*"/)) { s = substr($0, RSTART + 5, RLENGTH - 6); r = substr($0, RSTART + RLENGTH)
				if (match(r, /^ does not have a driver at [^ ()]+\(/)) k = substr(r, 28, RLENGTH - 28) " " s }
			if (k == "" || !(k in ok)) print }' "$allow" "$out/$rev.fwdref.txt")
	[ -z "$new16788" ] || { printf '%s\n' "$new16788" >&2; die "a Warning 16788 that $allow does not list (above)"; }
	python3 -I de25/tools/powerup.py "$out/$rev.powerup.txt" "$out/$rev.syn.rpt" "$out/$rev.flow.rpt"
	bind "$out/$rev.powerup.txt"
	python3 -I de25/tools/clock-ip.py "$out/$rev.clocks.txt" "$out/$rev.fit.rpt" "$rev.qsf"
	bind "$out/$rev.clocks.txt"
	# every PLL and clock-control cell with its site and bank, and a location for each PLL of ours: lint-a5.sh's post-fit
	# mode; the synthesis report is named, and a missing or unrecognisable one fails it
	lint_rc=0
	de25/tools/lint-a5.sh --fit-report "$out/$rev.fit.rpt" --syn-report "$out/$rev.syn.rpt" > "$out/$rev.lint.txt" 2>&1 ||
		lint_rc=$?
	bind "$out/$rev.lint.txt"
	[ "$lint_rc" = 0 ] || { cat "$out/$rev.lint.txt" >&2; die "lint-a5.sh fails after the fit (see $out/$rev.lint.txt)"; }
	core_init "$out/$rev.lint.txt"
	grep '^lint-a5: (1) ' "$out/$rev.lint.txt" || true
	sed -n '/^lint-a5: (P)/,/^lint-a5: [0-9]* files/p' "$out/$rev.lint.txt" | sed '$d'
	# the porting checks after the fit (de25/tools/port-check.py): a failure stops the build
	python3 -I de25/tools/port-check.py --post "$rev" "$fit" "$sta" "$out/$rev.syn.rpt" ||
		die "de25/tools/port-check.py --post $rev fails (above)"
	# stage 1 (clk_br) at 10 ns whatever the board's BF23: PASS or NOT SHOWN, never a stop; stage1.py failing to
	# give either (no report, its own error) is one (de25/tools/stage1.py)
	python3 -I de25/tools/stage1.py "$out/$rev.stage1.txt" "$out/$rev.sta.rpt" "$out/$rev.sta.summary" ||
		die "de25/tools/stage1.py gave no stage-1 line"
	# a full device: stage 2's paths fill the report's ten per panel, so list again without stage 2's launch registers
	if grep -qs 'not separable' "$out/$rev.stage1.txt"; then
		if q quartus_sta -t de25/tools/stage1.tcl "$rev" "$out/$rev.stage1.rpt" > "$out/stage1.log" 2>&1; then
			python3 -I de25/tools/stage1.py "$out/$rev.stage1.txt" "$out/$rev.stage1.rpt" ||
				die "de25/tools/stage1.py gave no stage-1 line from $out/$rev.stage1.rpt"
		else say "de25/tools/stage1.tcl failed (see $out/stage1.log): the first stage-1 line stands"; fi
	fi
	bind "$out/$rev.stage1.txt"
	printf 'sof sha256 %s\n%s\n' "$sof_sha" "$timing" > "$out/$rev.verdict"
fi

hash_of() {   # every HPS IO hash a file prints, one per line
	[ -f "$1" ] || return 0
	sed -n -e 's/.*HPS IO hash is \([0-9A-Fa-f]\{64\}\).*/\1/p' -e 's/^HPS IO hash: *\([0-9A-Fa-f]\{64\}\).*/\1/p' \
	       -e 's/^; HPS IO hash *; *\([0-9A-Fa-f]\{64\}\).*/\1/p' "$1" | tr 'a-f' 'A-F' | sort -u
}
hps_hash= hash_off= hash_gen1= hash_count= hash_src=
[ -s "$out/$rev.hash" ] && read -r hps_hash hash_off hash_gen1 hash_count hash_src < "$out/$rev.hash"
if want hash || want manifest; then image_is_sofs; verdict_read; fi
if want hash; then
	step hash "the HPS IO hash, from every source"
	all=
	hash_src=
	for tag in asm pfg info; do   # the manifest's names for the three sources (DESIGN.md 2.9)
		case $tag in asm) src=$out/$rev.asm.rpt;; pfg) src=$out/$rev.pfg.log;; info) src=$info;; esac
		h=$(hash_of "$src")
		say "  $tag ${src}: ${h:-(prints none)}"
		[ -n "$h" ] && { all="$all$h
"; hash_src="${hash_src:+$hash_src,}$tag"; }
	done
	uniq=$(printf '%s' "$all" | sed '/^$/d' | sort -u)
	[ -n "$uniq" ] || die "no source printed an HPS IO hash"
	[ "$(printf '%s\n' "$uniq" | wc -l)" -eq 1 ] || { printf '%s\n' "$uniq" >&2; die "the sources disagree on the HPS IO hash"; }
	hps_hash=$uniq
	say "HPS IO hash (measured): $hps_hash"
	exp=$(echo "${DE25_EXPECT_HPS_IO_HASH:-$GEN1_HASH}" | tr 'a-z' 'A-Z')
	case $exp in
		ANY) say "NOTE: any HPS IO hash is accepted (DE25_EXPECT_HPS_IO_HASH)";;
		"$hps_hash") say "HPS IO hash: the expected one";;
		*) die "HPS IO hash $hps_hash is not the expected $exp: the image does not pair with the boot image, and loading it can hang the board's FPGA service. A PLL in bank 3A changes it. DE25_EXPECT_HPS_IO_HASH names another expected value";;
	esac
	[ -f "$rbf" ] || die "no $rbf to parse the hash from"
	parsed=$(python3 -I de25/tools/hps_io_hash.py "$rbf" "$hps_hash") ||
		die "the HPS IO hash parsed from ${rbf##*/} fails its checks (above)"
	# shellcheck disable=SC2086
	set -- $parsed
	[ $# -eq 3 ] || die "de25/tools/hps_io_hash.py printed '$parsed', not HASH OFFSET COUNT"
	hps_hash=$1 hash_off=$2 hash_count=$3 hash_gen1=no
	[ $((hash_off)) -eq $((GEN1_OFFSET)) ] && hash_gen1=yes
	say "HPS IO hash parsed from ${rbf##*/} at $hash_off, the search agrees (generation 1's $GEN1_OFFSET: $hash_gen1)"
	printf '%s %s %s %s %s\n' "$hps_hash" "$hash_off" "$hash_gen1" "$hash_count" "$hash_src" > "$out/$rev.hash"
fi

if want manifest; then
	man=${rbf%.rbf}.json
	step manifest "$man"
	command -v python3 >/dev/null || die "python3 not on PATH (run the manifest step on the host)"
	[ -f "$rbf" ] || die "no $rbf"
	[ -n "$hps_hash" ] && [ -n "$hash_off" ] || die "the manifest needs the hash step (run with --from hash)"
	[ -f "$out/$rev.quartus-version" ] || die "no $out/$rev.quartus-version (the check step writes it)"
	[ -s de25/ip/refclk_mhz ] || die "no de25/ip/refclk_mhz (make-ip.sh, the ipgen step, writes it)"
	# the hash and its offset are this image's: parsed again from it, they must be the hash step's ($out/$rev.hash)
	reparsed=$(python3 -I de25/tools/hps_io_hash.py "$rbf" "$hps_hash") ||
		die "the HPS IO hash parsed again from ${rbf##*/} fails its checks (above): run from hash (--from hash)"
	[ "$reparsed" = "$hps_hash $hash_off $hash_count" ] ||
		die "${rbf##*/} parses as '$reparsed', not the hash step's '$hps_hash $hash_off $hash_count': run from hash (--from hash)"
	baseline=$(git -C de25/baseline rev-parse HEAD)
	python3 -I de25/tools/manifest.py "$rev" "$rbf" "$man" "$(cat "$out/$rev.quartus-version")" "$baseline" \
		"$hps_hash" sys/de25/de25_map.vh "$hash_off" "$hash_count" "$hash_src" "$(cat de25/ip/refclk_mhz)"
	say "hps_io_hash_offset $hash_off (generation 1's $GEN1_OFFSET: $hash_gen1; count $hash_count)"
fi

if grep -qs 'NOT SHOWN' "$out/$rev.stage1.txt"; then
	say "NOTE: $(grep -v '^sof sha256 ' "$out/$rev.stage1.txt") (do not run this image on a board whose BF23 is unmeasured)"
fi
if [ "$timing_failed" = 1 ]; then
	say "DONE with TIMING NOT MET (see $sta)"; exit 3
fi
say "DONE ($from..$to)"
