# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's manifest step: the core's <image less .rbf>.json, DESIGN.md 2.9's fields, from the image, the
# measured hash and its offset, de25_map.vh and the reference frequency make-ip.sh generated the PLLs for.
# usage: python3 -I de25/tools/manifest.py REV RBF DST QUARTUS_VERSION_LINE BASELINE HASH MAP_VH OFFSET GEN1 ONCE
#                                          SOURCES REFCLK_MHZ
import hashlib
import json
import re
import sys

rev, rbf, dst, qver, baseline, hps_hash, mapvh, off, gen1, once, src, mhz = sys.argv[1:13]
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


m = re.search(r'Version (\d+\.\d+\.\d+) Build (\d+)', qver)
if not m:
    sys.exit('build.sh: cannot read the Quartus version from %r' % qver)
base = define('DE25_WIN_BASE')
manifest = {
    # BuildGeneration: what this image was built from, the HPS IO hash it measured, which sources printed it, and
    # where its 32 bytes sit in the image
    'build_generation': {
        'quartus': '%s.%s' % m.groups(),
        'baseline': baseline,
        'hps_io_hash': hps_hash,
        'hps_io_hash_offset': off,
        'hps_io_hash_source': [x for x in src.split(',') if x],
        'hps_io_hash_offset_is_generation_1': gen1 == 'yes',
        'hps_io_hash_occurs_once': once == 'yes',
    },
    'sha256': hashlib.sha256(open(rbf, 'rb').read()).hexdigest(),
    'image': rbf.split('/')[-1],
    # LwMapGeneration: the LW register map this shell implements (SHELL_GEN's generation field)
    'lw_map_generation': define('DE25_LW_MAP_GENERATION'),
    'shell_version': define('DE25_SHELL_VERSION'),
    'lw_map': {
        'shell': define('DE25_SHELL_BASE'),
        'pair': define('DE25_SHELL_BASE') + define('DE25_SH_GPO'),
        'window': [base, define('DE25_WIN_SIZE')],   # [base, size], as CONF_STR's AXI:40000:80000:LW
    },
    # the V16 frequency the PLLs were generated for: the host measures V16 by TICKS and refuses a mismatch
    'refclk_hz': int(round(float(mhz) * 1e6)),
    'scanout': 'by_core',
    'core': re.sub(r'_DE25$', '', rev),
}
with open(dst, 'w') as f:
    json.dump(manifest, f, indent=2)
    f.write('\n')
print(json.dumps(manifest, indent=2))
