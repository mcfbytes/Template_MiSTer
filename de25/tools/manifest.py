# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's manifest step: the core's <image less .rbf>.json, schema 1 of DESIGN.md 2.9 exactly (the
# fixture de25/manifest.example.json is this script's output on the baseline's own reports), from the image, the
# measured hash and its offset, de25_map.vh and the reference frequency make-ip.sh generated the PLLs for.
# usage: python3 -I de25/tools/manifest.py REV RBF DST QUARTUS_VERSION_LINE BASELINE HASH MAP_VH OFFSET COUNT
#                                          SOURCES REFCLK_MHZ
#        python3 -I de25/tools/manifest.py --check FILE...   each FILE has exactly schema 1's keys and types
import hashlib
import json
import re
import sys

# schema 1: every key, and each value's type (a dict is a nested key set)
SCHEMA = {
    'manifest': int,
    'core': str,
    'rbf': str,
    'rbf_sha256': str,
    'base_generation': {
        'quartus_build': str,
        'baseline_commit': str,
        'hps_io_hash': str,
        'hps_io_hash_offset': int,
        'hps_io_hash_count': int,
        'hps_io_hash_source': list,
    },
    'refclk_hz': int,
    'lw_map_generation': int,
    'shell_version': int,
    'lw_map': {
        'shell': int,
        'pair': int,
        'window': {'base': int, 'size': int},
    },
}
SOURCES = {'asm', 'pfg', 'info'}


def check(obj, schema, where='manifest'):
    errs = []
    if set(obj) != set(schema):
        errs.append('%s: keys %s, schema 1 has %s' % (where, sorted(obj), sorted(schema)))
    for k, t in schema.items():
        if k not in obj:
            continue
        if isinstance(t, dict):
            errs += check(obj[k], t, where + '.' + k) if isinstance(obj[k], dict) else \
                ['%s.%s: not an object' % (where, k)]
        elif not isinstance(obj[k], t) or isinstance(obj[k], bool):
            errs.append('%s.%s: %r is not a %s' % (where, k, obj[k], t.__name__))
    return errs


def validate(m):
    errs = check(m, SCHEMA)
    if not errs:
        b = m['base_generation']
        if m['manifest'] != 1:
            errs.append('manifest: %r, not 1' % m['manifest'])
        if not re.fullmatch(r'[0-9A-F]{64}', b['hps_io_hash']):
            errs.append('base_generation.hps_io_hash: not 64 upper-case hex digits')
        if not re.fullmatch(r'[0-9a-f]{64}', m['rbf_sha256']):
            errs.append('rbf_sha256: not 64 lower-case hex digits')
        if not b['hps_io_hash_source'] or not set(b['hps_io_hash_source']) <= SOURCES:
            errs.append('base_generation.hps_io_hash_source: %r, not a non-empty subset of %s' %
                        (b['hps_io_hash_source'], sorted(SOURCES)))
        if b['hps_io_hash_count'] < 1:
            errs.append('base_generation.hps_io_hash_count: < 1')
    return errs


if sys.argv[1:2] == ['--check']:
    bad = 0
    for f in sys.argv[2:]:
        errs = validate(json.load(open(f)))
        for e in errs:
            print('FAIL %s: %s' % (f, e))
        print('%s %s: manifest schema 1' % ('FAIL' if errs else 'ok  ', f))
        bad += bool(errs)
    sys.exit(1 if bad else 0)

rev, rbf, dst, qver, baseline, hps_hash, mapvh, off, count, src, mhz = sys.argv[1:12]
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
manifest = {
    'manifest': 1,
    'core': re.sub(r'_DE25$', '', rev),
    'rbf': rbf.split('/')[-1],
    'rbf_sha256': hashlib.sha256(open(rbf, 'rb').read()).hexdigest(),
    # BaseGeneration: matched by the hash and its offset, both MEASURED from this file; quartus_build is informational
    'base_generation': {
        'quartus_build': 'Quartus Pro %s Build %s' % m.groups(),
        'baseline_commit': baseline,
        'hps_io_hash': hps_hash.upper(),
        'hps_io_hash_offset': int(off, 0),
        'hps_io_hash_count': int(count),
        'hps_io_hash_source': [x for x in src.split(',') if x],
    },
    # the BF23 frequency the PLLs were generated for (50): the host measures BF23 by TICKS and refuses a mismatch
    'refclk_hz': int(round(float(mhz) * 1e6)),
    # LwMapGeneration: the LW register map this shell implements (SHELL_GEN's generation field)
    'lw_map_generation': define('DE25_LW_MAP_GENERATION'),
    'shell_version': define('DE25_SHELL_VERSION'),
    'lw_map': {
        'shell': define('DE25_SHELL_BASE'),
        'pair': define('DE25_SHELL_BASE') + define('DE25_SH_GPO'),
        'window': {'base': define('DE25_WIN_BASE'), 'size': define('DE25_WIN_SIZE')},
    },
}
errs = validate(manifest)
if errs:
    sys.exit('build.sh: the manifest is not schema 1: ' + '; '.join(errs))
with open(dst, 'w') as f:
    json.dump(manifest, f, indent=2)
    f.write('\n')
print(json.dumps(manifest, indent=2))
