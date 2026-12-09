#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Derives the pin-scan candidates (probe/pinscan/README.md): every user I/O of the package, minus the exclusions.
# Usage: candidates.py [PIN_REPORT ...]; default: Terasic's HDMI_TX golden_top.pin from the rev B resource package.
import collections, os, re, sys

RP = os.path.expanduser('~/de25-resource-packages/DE25-Nano_revB_v.1.0.0_ResourcePackage/Demonstration')
GOLDEN = RP + '/SoC_FPGA/GHRD/golden_top.qsf'
FRAMEWORK = ['de25/de25_pins.tcl', 'de25/de25_lp4b_pins.tcl']
EMIF_BANKS = {'2A_T': 'LPDDR4B (Terasic; fabric EMIF under DE25_LP4B_PINS)', '2A_B': 'LPDDR4B (Terasic; fabric EMIF)',
              '3A_T': 'LPDDR4A (Terasic; the HPS EMIF, always built)', '3A_B': 'LPDDR4A (Terasic; the HPS EMIF)'}
DEDICATED_BANKS = {'HPS': 'HPS-dedicated I/O', 'SDM': 'SDM, configuration and JTAG'}


def read_pins(path):
    pins, vccio = {}, {}
    for line in open(path):
        m = re.match(r'\s*--\s+Bank (\w+):\s+([\d.]+V)', line)
        if m:
            vccio[m.group(1)] = m.group(2)
        f = [x.strip() for x in line.strip().strip(';').replace(';', ' : ').split(' : ')]
        if len(f) >= 7 and re.match(r'^[A-Z]+\d+$', f[1]):
            pins[f[1]] = dict(name=f[0], bank=f[5])
    return pins, vccio


def read_locs(path):
    locs, std = {}, {}
    for line in open(path):
        line = line.split('#')[0]
        m = re.search(r'set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', line)
        if m:
            locs[m.group(1)] = m.group(2)
        m = re.search(r'IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)', line)
        if m:
            std[m.group(2)] = m.group(1)
    return locs, std


def classify(pinfile):
    pins, vccio = read_pins(pinfile)
    golden, gstd = read_locs(GOLDEN)
    fw = {}
    for f in FRAMEWORK:
        fw.update(read_locs(f)[0])
    cls, out = collections.OrderedDict(), []
    def add(k, p):
        cls.setdefault(k, []).append(p)
    for p, d in sorted(pins.items()):
        n, b = d['name'], d['bank']
        if not b:
            add('power, ground, NC, DNU and other bankless pins', p)
        elif n.startswith('VCCIO'):
            add('bank supply pins (VCCIO_*)', p)
        elif b in DEDICATED_BANKS:
            add(DEDICATED_BANKS[b] + ' (bank %s)' % b, p)
        elif p in golden:
            add("in Terasic's golden_top list" + (' (framework uses it too)' if p in fw else ''), p)
        elif p in fw:
            add('framework pin outside the golden_top list', p)
        elif b in EMIF_BANKS:
            add('IO96B bank %s, %s, not named by golden_top' % (b, EMIF_BANKS[b]), p)
        else:
            out.append((p, b, vccio.get(b, '?')))
    return pins, golden, gstd, cls, out


def main():
    files = sys.argv[1:] or [RP + '/FPGA/HDMI_TX/output_files/golden_top.pin']
    os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
    for f in files:
        pins, golden, gstd, cls, out = classify(f)
        print('# %s: %d package pins' % (f, len(pins)))
        for k, v in cls.items():
            print('%4d  %s' % (len(v), k))
            if k.startswith('IO96B') or 'dedicated' in k or 'SDM' in k:
                print('      ' + ' '.join(sorted(v)))
        print('%4d  CANDIDATES' % len(out))
        for p, b, v in out:
            print('      %s bank %s VCCIO %s' % (p, b, v))
        hv = collections.Counter(pins[p]['bank'] for p in golden if p in pins and pins[p]['bank'].startswith('6'))
        tot = collections.Counter(d['bank'] for p, d in pins.items()
                                  if d['bank'].startswith('6') and not d['name'].startswith('VCCIO'))
        print('# HVIO banks, golden_top pins / user pins: ' + ', '.join('%s %d/%d' % (b, hv[b], tot[b]) for b in sorted(tot)))


if __name__ == '__main__':
    main()
