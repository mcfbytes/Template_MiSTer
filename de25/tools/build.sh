#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a DE25-Nano core: the Quartus Prime Pro 26.3 flow of de25/README.md, run through the Buildroot tree's
# quartus-run.sh (called, never copied), then the HPS IO hash and the core's manifest.
#
# usage: de25/tools/build.sh [--from STEP] [--to STEP] [--ipgen-only] [--no-asm] [--detached] [REVISION]
#   REVISION      the project revision, default Template_DE25 (the project is the .qpf of that name)
#   STEP          one of: check prep ipgen compile asm pfg info hash manifest (in this order)
#   --from/--to   run only the steps from/to STEP (inclusive)
#   --ipgen-only  = --to ipgen            --no-asm  = --to compile
#   --detached    print, and do not run, the detached `docker run -d` form of the container steps (check..info),
#                 for a run that must outlive this shell; finish with `de25/tools/build.sh --from hash REVISION`
# env (all from the caller; this script holds no licence path and no NIC ID):
#   QUARTUS_IMAGE    the pinned image, default de25/quartus-pro:26.3.0.114-agilex5 (`check` refuses another build)
#   QUARTUS_LICENSE  licence file(s), colon-separated, as quartus-run.sh takes them (a compile needs them)
#   QUARTUS_MAC      the NIC ID the licence was issued for, as quartus-run.sh takes it
#   QUARTUS_RUN      quartus-run.sh, default /mnt/source/Buildroot_MiSTer/fpga/de25-base/tools/quartus-run.sh
#   DE25_EXPECT_HPS_IO_HASH  if set, the build FAILS when the measured HPS IO hash differs (no default: the
#                    hash is a measurement until the base generation's value is confirmed)
#   DE25_IN_CONTAINER=1      run the Quartus commands directly (set by the detached form, inside the image)
#
# Steps. check: the image's Quartus build. prep: the baseline is the pinned commit (fetch-baseline.sh --check) and
# build_id.v is written. ipgen: de25/ip/make-ip.sh, then quartus_ipgenerate. compile: quartus_sh --flow compile
# (the qsf disables the assembler). asm: quartus_asm. pfg: the HPS-first core image <rev>.core.rbf. info:
# quartus_pfg -i on it. hash: the HPS IO hash from every source that prints one (the assembler report, the pfg
# log, the info); sources that print none are not a mismatch, sources that disagree are a failure, and so is no
# source at all. manifest: output_files/<rev>.core.json. Timing is reported after compile and, if any requirement
# is not met, the script carries on and exits 3 at the end. One build at a time: about 10 minutes and 7 GB.
set -eu

prog=${0##*/}
die() { echo "$prog: FATAL: $*" >&2; exit 1; }
say() { echo "$prog: $*"; }

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"

STEPS="check prep ipgen compile asm pfg info hash manifest"
from=check to=manifest detached=0 rev=Template_DE25
while [ $# -gt 0 ]; do
	case $1 in
		--from) [ $# -ge 2 ] || die "--from needs a step"; from=$2; shift 2;;
		--to) [ $# -ge 2 ] || die "--to needs a step"; to=$2; shift 2;;
		--ipgen-only) to=ipgen; shift;;
		--no-asm) to=compile; shift;;
		--detached) detached=1; shift;;
		-h|--help) sed -n '3,30p' "$0"; exit 0;;
		-*) die "unknown option $1 (see --help)";;
		*) rev=$1; shift;;
	esac
done
idx() { i=0; for s in $STEPS; do i=$((i + 1)); [ "$s" = "$1" ] && { echo $i; return; }; done; die "no step '$1' ($STEPS)"; }
nf=$(idx "$from"); nt=$(idx "$to")
[ "$nf" -le "$nt" ] || die "--from $from comes after --to $to"
want() { n=$(idx "$1"); [ "$n" -ge "$nf" ] && [ "$n" -le "$nt" ]; }

proj=Template_DE25
[ -f "$proj.qpf" ] || die "no $proj.qpf in $root"
[ -f "$rev.qsf" ] || die "no revision $rev ($rev.qsf)"
out=output_files
sof=$out/$rev.sof rbf=$out/$rev.core.rbf info=$out/$rev.core.rbf.info

: "${QUARTUS_IMAGE:=de25/quartus-pro:26.3.0.114-agilex5}"
export QUARTUS_IMAGE
: "${QUARTUS_RUN:=/mnt/source/Buildroot_MiSTer/fpga/de25-base/tools/quartus-run.sh}"
PINNED_BUILD="Version 26.3.0 Build 114"

if [ "$detached" = 1 ]; then
	stub=$root/.quartus-run/libudev-stub.so
	[ -f "$stub" ] || say "note: $stub does not exist yet; any quartus-run.sh call builds it (e.g. '$QUARTUS_RUN true')"
	mounts= lmf= n=0
	if [ -n "${QUARTUS_LICENSE:-}" ]; then
		old_ifs=$IFS; IFS=:
		for f in $QUARTUS_LICENSE; do n=$((n + 1)); mounts="$mounts -v $f:/opt/license-$n.dat:ro"; lmf="${lmf:+$lmf:}/opt/license-$n.dat"; done
		IFS=$old_ifs
	fi
	echo "# the container steps of a $rev build, detached (logs in $out/build-$rev.log); then, on the host:"
	echo "#   de25/tools/build.sh --from hash $rev"
	echo "mkdir -p $out && docker run -d --name de25-build-$rev ${QUARTUS_MAC:+--mac-address $QUARTUS_MAC} \\"
	echo "  --user $(id -u):$(id -g) -e HOME=/tmp -e DE25_IN_CONTAINER=1 -v $root:/w -w /w \\"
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
timing_failed=0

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
	q sh de25/ip/make-ip.sh
	q quartus_ipgenerate "$proj" -c "$rev" --synthesis=verilog --clear_ip_generation_dirs
fi

if want compile; then
	step compile "quartus_sh --flow compile"
	q quartus_sh --flow compile "$proj" -c "$rev"
	if grep -qs 'Critical Warning (332148)\|Warning (332148)' "$out/$rev.sta.rpt"; then
		timing_failed=1; say "TIMING: requirements not met (332148), see $out/$rev.sta.rpt; continuing"
	fi
	[ -f "$out/$rev.sta.summary" ] && grep -B1 -A2 'Slack' "$out/$rev.sta.summary" | head -40 || true
fi

if want asm; then
	step asm "quartus_asm"
	q quartus_asm "$proj" -c "$rev"
	[ -f "$sof" ] || die "the assembler wrote no $sof"
fi

if want pfg; then
	step pfg "the HPS-first core image $rbf"
	rm -f "$rbf" "$info"
	q quartus_pfg -c "$sof" "$rbf" -o hps=ON -o hps_core_only=ON 2>&1 | tee "$out/$rev.pfg.log"
	[ -f "$rbf" ] || die "quartus_pfg wrote no $rbf"
fi

if want info; then
	step info "quartus_pfg -i $rbf"
	q quartus_pfg -i "$rbf" > "$info" 2>&1 || { cat "$info" >&2; die "quartus_pfg -i failed"; }
fi

hash_of() {   # every HPS IO hash a file prints, one per line
	[ -f "$1" ] || return 0
	sed -n -e 's/.*HPS IO hash is \([0-9A-Fa-f]\{64\}\).*/\1/p' -e 's/^HPS IO hash: *\([0-9A-Fa-f]\{64\}\).*/\1/p' \
	       -e 's/^; HPS IO hash *; *\([0-9A-Fa-f]\{64\}\).*/\1/p' "$1" | tr 'a-f' 'A-F' | sort -u
}
hps_hash=
if want hash; then
	step hash "the HPS IO hash, from every source"
	all=
	for src in "$out/$rev.asm.rpt" "$out/$rev.pfg.log" "$info"; do
		h=$(hash_of "$src")
		say "  ${src}: ${h:-(prints none)}"
		[ -n "$h" ] && all="$all$h
"
	done
	uniq=$(printf '%s' "$all" | sed '/^$/d' | sort -u)
	[ -n "$uniq" ] || die "no source printed an HPS IO hash"
	[ "$(printf '%s\n' "$uniq" | wc -l)" -eq 1 ] || { printf '%s\n' "$uniq" >&2; die "the sources disagree on the HPS IO hash"; }
	hps_hash=$uniq
	say "HPS IO hash (measured): $hps_hash"
	if [ -n "${DE25_EXPECT_HPS_IO_HASH:-}" ]; then
		exp=$(echo "$DE25_EXPECT_HPS_IO_HASH" | tr 'a-f' 'A-F')
		[ "$hps_hash" = "$exp" ] || die "HPS IO hash $hps_hash is not the expected $exp (DE25_EXPECT_HPS_IO_HASH)"
		say "HPS IO hash matches DE25_EXPECT_HPS_IO_HASH"
	fi
fi

if want manifest; then
	step manifest "$out/$rev.core.json"
	command -v python3 >/dev/null || die "python3 not on PATH (run the manifest step on the host)"
	[ -f "$rbf" ] || die "no $rbf"
	[ -n "$hps_hash" ] || die "the manifest needs the hash step (run with --from hash)"
	[ -f "$out/$rev.quartus-version" ] || die "no $out/$rev.quartus-version (the check step writes it)"
	baseline=$(git -C de25/baseline rev-parse HEAD)
	python3 -I - "$rev" "$rbf" "$out/$rev.core.json" "$(cat "$out/$rev.quartus-version")" "$baseline" "$hps_hash" \
		sys/de25/de25_map.vh <<'PYEOF'
import hashlib, json, re, sys
rev, rbf, dst, qver, baseline, hps_hash, mapvh = sys.argv[1:8]
vh = open(mapvh).read()
def define(name):
    m = re.search(r'`define\s+%s\s+(\S+)' % name, vh)
    if not m:
        sys.exit('build.sh: %s has no %s' % (mapvh, name))
    v = m.group(1)
    m = re.fullmatch(r"(?:\d+)?'([dhb])([0-9a-fA-F_]+)", v)
    if m:
        return int(m.group(2).replace('_', ''), {'d': 10, 'h': 16, 'b': 2}[m.group(1)])
    return int(v, 0)
manifest = {
    'core': re.sub(r'_DE25$', '', rev),
    'rbf': rbf.split('/')[-1],
    'rbf_sha256': hashlib.sha256(open(rbf, 'rb').read()).hexdigest(),
    # BuildGeneration: what this image was built from, and the HPS IO hash it measured
    'build_generation': {
        'quartus_build': qver.strip(),
        'baseline_commit': baseline,
        'hps_io_hash': hps_hash,
        'hps_io_hash_status': 'measured',
    },
    # LwMapGeneration: the LW register map this shell implements (SHELL_GEN's generation field)
    'lw_map_generation': define('DE25_LW_MAP_GENERATION'),
    'shell_version': define('DE25_SHELL_VERSION'),
    'lw_map': {
        'shell': '0x%05X' % define('DE25_SHELL_BASE'),
        'pair': '0x%05X' % (define('DE25_SHELL_BASE') + define('DE25_SH_GPO')),
        'window': 'AXI:%X:%X:LW' % (define('DE25_WIN_BASE'), define('DE25_WIN_SIZE')),
    },
    'scanout': 'by_core',
}
with open(dst, 'w') as f:
    json.dump(manifest, f, indent=2)
    f.write('\n')
print(json.dumps(manifest, indent=2))
PYEOF
fi

if [ "$timing_failed" = 1 ]; then
	say "DONE with TIMING NOT MET (see $out/$rev.sta.rpt)"; exit 3
fi
say "DONE ($from..$to)"
