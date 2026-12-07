#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetches Altera's Agilex 5 HPS baseline, the build input of every DE25 core (de25/README.md), at the pinned tag
# into de25/baseline/ (gitignored), checks it, and writes de25/baseline_hps.tcl (gitignored) from its .qsf.
#
# usage: de25/tools/fetch-baseline.sh [--from URL_OR_PATH] [--check]
#   --from   clone from here instead of $DE25_BASELINE_URL (a local clone of the same repository will do)
#   --check  clone nothing: check an existing de25/baseline/ and rewrite de25/baseline_hps.tcl from it
# env:      DE25_BASELINE_URL  (default https://github.com/altera-fpga/agilex5-ed-hps-baseline)
#
# Contract: de25/baseline_hps.tcl holds, byte for byte as Altera's .qsf spells them, the baseline's device and
# configuration assignments, every pin and I/O assignment it makes to the HPS I/O and the EMIF (the ports named
# hps_* and emif_hps_*: the HPS and EMIF banks), and the source-file lines of the HPS subsystem, the EMIF IP and the reset-release IP, with two mechanical
# rewrites only: "-entity baseline_a55" names our top, "de25_top", and each source path is prefixed with the
# baseline's directory under de25/baseline/. Nothing is retyped. The baseline's fabric pins (its clock, which it names
# pll_refclk_100, and its LEDs, keys and switches) are left out: de25/de25_pins.tcl assigns them under the board
# manual's names. A clone that is not the pinned commit, or whose
# tracked files differ from it, is refused, and so is a .qsf that lacks any line this script expects.
set -eu

TAG=QPDS26.3_REL_BASELINE_PR
COMMIT=8d88fc5aaa426942f63684d2a7cbc8acab82bb73
SUB=terasic-de25-nano-devkit/baseline-a55

prog=${0##*/}
die() { echo "$prog: FATAL: $*" >&2; exit 1; }
say() { echo "$prog: $*"; }

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
dst="$root/de25/baseline"
out="$root/de25/baseline_hps.tcl"
src=${DE25_BASELINE_URL:-https://github.com/altera-fpga/agilex5-ed-hps-baseline}
check_only=0
while [ $# -gt 0 ]; do
	case $1 in
		--from) [ $# -ge 2 ] || die "--from needs a URL or a path"; src=$2; shift 2;;
		--check) check_only=1; shift;;
		*) die "usage: $prog [--from URL_OR_PATH] [--check]";;
	esac
done
command -v git >/dev/null || die "git not on PATH"
command -v python3 >/dev/null || die "python3 not on PATH"

if [ ! -e "$dst" ]; then
	[ $check_only -eq 0 ] || die "no $dst to check"
	say "cloning $src at $TAG (only $SUB is checked out)"
	# a local source may itself be a partial clone: its upload-pack must be told it may serve a filtered clone
	case $src in
		*://*) url=$src; up=;;
		*) url=file://$(CDPATH='' cd -- "$src" && pwd) || die "no repository at $src"
		   up='git -c uploadpack.allowfilter=true upload-pack';;
	esac
	git clone --quiet --no-checkout --depth 1 --filter=blob:none ${up:+--upload-pack="$up"} --branch "$TAG" \
		"$url" "$dst" || die "clone of $src at $TAG failed"
	git -C "$dst" sparse-checkout set "$SUB" || die "sparse checkout of $SUB failed"
	git -C "$dst" checkout --quiet "$TAG" || die "checkout of $TAG failed"
fi

# The clone must be the pinned commit, its tag must name that commit, and its tracked files must be unmodified.
[ -d "$dst/.git" ] || die "$dst exists and is not a git clone; remove it and run again"
head=$(git -C "$dst" rev-parse HEAD) || die "cannot read HEAD of $dst"
[ "$head" = "$COMMIT" ] || die "$dst is at $head, not the pinned $COMMIT ($TAG)"
tagc=$(git -C "$dst" rev-parse --verify -q "$TAG^{commit}" || true)
[ "$tagc" = "$COMMIT" ] || die "tag $TAG in $dst names '${tagc:-nothing}', not $COMMIT"
dirty=$(git -C "$dst" status --porcelain --untracked-files=normal -- "$SUB")
[ -z "$dirty" ] || { echo "$dirty" | head -20 >&2; die "$dst has local changes or untracked files (above)"; }
qsf="$dst/$SUB/baseline_a55.qsf"
[ -f "$qsf" ] || die "no $SUB/baseline_a55.qsf in $dst"

say "writing ${out#$root/} from $SUB/baseline_a55.qsf"
python3 -I - "$qsf" "$out" "de25/baseline/$SUB" "$COMMIT" <<'PYEOF' || die "cannot write ${out#$root/}"
import re, sys
qsf, out, base, commit = sys.argv[1:5]
lines = open(qsf, newline='').read().splitlines()
# the baseline's global settings that make the HPS, its boot and the device what the base generation is
GLOBAL = ['FAMILY', 'DEVICE', 'DEVICE_FILTER_PACKAGE', 'USE_CONF_DONE', 'USE_HPS_COLD_RESET',
          'STRATIXV_CONFIGURATION_SCHEME', 'ACTIVE_SERIAL_CLOCK', 'DEVICE_INITIALIZATION_CLOCK', 'QSPI_OWNERSHIP',
          'HPS_INITIALIZATION', 'HPS_DAP_SPLIT_MODE', 'HPS_DAP_NO_CERTIFICATE', 'PWRMGT_VOLTAGE_OUTPUT_FORMAT',
          'PWRMGT_LINEAR_FORMAT_N', 'PROJECT_IP_REGENERATION_POLICY', 'BOARD']
PIN = ['IO_STANDARD', 'INPUT_TERMINATION', 'CURRENT_STRENGTH_NEW', 'SLEW_RATE']
# the sources kept: the HPS subsystem (HPS and EMIF instances), the EMIF IP it references, the reset-release IP
SRC = [r'VDS_IP_FILE src/vds/hps_subsys/ip/agilex_hps\.ip -tag "vds::hps_subsys"',
       r'IP_FILE src/ip/emif_io96b_hps\.ip',
       r'VDS_FILE src/vds/hps_subsys/hps_subsys\.vds -tag "vds::hps_subsys"',
       r'IP_FILE src/ip/user_rst_clkgate\.ip']
glob = {}; pins = []; fabric = []; srcs = {}
for l in lines:
    s = l.strip()
    if not s or s.startswith('#'):
        continue
    m = re.match(r'set_global_assignment -name (\w+) ', s)
    if m and m.group(1) in GLOBAL:
        if m.group(1) in glob:
            sys.exit('fetch-baseline: %s is assigned twice in the .qsf' % m.group(1))
        glob[m.group(1)] = s
        continue
    hps = re.search(r' -to (hps_|emif_hps_)', s) is not None
    if s.startswith('set_location_assignment PIN_'):
        (pins if hps else fabric).append(s); continue
    m = re.match(r'set_instance_assignment -name (\w+) ', s)
    if m and m.group(1) in PIN:
        (pins if hps else fabric).append(s); continue
    for i, p in enumerate(SRC):
        if re.fullmatch('set_global_assignment -name ' + p, s):
            srcs[i] = s
bad = [g for g in GLOBAL if g not in glob] + ['source line /%s/' % SRC[i] for i in range(len(SRC)) if i not in srcs]
if bad:
    sys.exit('fetch-baseline: the .qsf lacks: ' + ', '.join(bad))
if glob['HPS_INITIALIZATION'] != 'set_global_assignment -name HPS_INITIALIZATION "HPS FIRST"':
    sys.exit('fetch-baseline: the baseline is not HPS-first: ' + glob['HPS_INITIALIZATION'])
if glob['DEVICE'] != 'set_global_assignment -name DEVICE A5EB013BB23BE4SCS':
    sys.exit('fetch-baseline: unexpected device: ' + glob['DEVICE'])
emif = [p for p in pins if p.startswith('set_location_assignment') and ' -to emif_hps_' in p]
if len(emif) != 57:
    sys.exit('fetch-baseline: %d EMIF pin locations, expected 57' % len(emif))
rw = []
for p in pins:
    if ' -entity ' in p and not p.endswith(' -entity baseline_a55'):
        sys.exit('fetch-baseline: an assignment names an entity other than the baseline top: ' + p)
    rw.append(p.replace(' -entity baseline_a55', ' -entity de25_top'))
def path(s):
    return re.sub(r'(-name \w+ )(src/\S+)', lambda m: m.group(1) + base + '/' + m.group(2), s)
with open(out, 'w', newline='\n') as f:
    f.write('# GENERATED by de25/tools/fetch-baseline.sh from %s/baseline_a55.qsf at %s.\n' % (base, commit))
    f.write('# Altera\'s assignments, as its .qsf spells them; "-entity baseline_a55" reads "-entity de25_top" and\n')
    f.write('# each source path is prefixed with the baseline directory. Do not edit; never commit (.gitignore).\n\n')
    f.write('# device and configuration\n')
    for g in GLOBAL:
        f.write(glob[g] + '\n')
    f.write('\n# every pin and I/O assignment of the baseline to the HPS I/O and the EMIF\n')
    for p in rw:
        f.write(p + '\n')
    f.write('\n# the HPS subsystem, the EMIF IP it references, the reset-release IP\n')
    for i in range(len(SRC)):
        f.write(path(srcs[i]) + '\n')
print('fetch-baseline: %d global, %d HPS and EMIF pin and I/O, %d source assignments; %d fabric pin assignments '
      'left to de25_pins.tcl' % (len(glob), len(rw), len(srcs), len(fabric)))
PYEOF
for f in src/vds/hps_subsys/hps_subsys.vds src/vds/hps_subsys/ip/agilex_hps.ip src/ip/emif_io96b_hps.ip \
         src/ip/user_rst_clkgate.ip; do
	[ -f "$dst/$SUB/$f" ] || die "the baseline has no $SUB/$f"
done
say "baseline $COMMIT ($TAG) ready in ${dst#$root/}"
