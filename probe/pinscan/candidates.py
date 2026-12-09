#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# The pin-scan candidates (probe/pinscan/README.md). candidates.py [PIN_REPORT ...]: the strict list; --scan: the
# relaxed scan list, written to pinscan_pins.tcl and pinscan_names.txt beside this script.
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


SKIP_GOLDEN = {'CAM_CLK_p': 'D-PHY receiver pin', 'CAM_CLK_n': 'D-PHY receiver pin', 'CAM_D_p': 'D-PHY receiver pin',
               'CAM_D_n': 'D-PHY receiver pin', 'CAM_RZQ1': 'the D-PHY calibration resistor, not a signal'}
CONTROLS = [('BF23', 'CLOCK2_50'), ('DJ35', 'CLOCK0_50')]


def scan_list(pinfile):
    pins, vccio = read_pins(pinfile)
    golden, gstd = read_locs(GOLDEN)
    fw = {}
    for f in FRAMEWORK:
        fw.update(read_locs(f)[0])
    inv = {v: k for k, v in golden.items()}
    rows, skipped = [], []
    for p, s in CONTROLS:
        assert golden.get(p) == s and p not in fw
        rows.append((p, 'control', s, gstd[s]))
    for p, d in sorted(pins.items(), key=lambda x: (x[1]['bank'], x[0])):
        b = d['bank']
        if b in ('2A_T', '2A_B') and p not in golden and p not in fw and not d['name'].startswith('VCCIO'):
            if p == 'DJ39':
                skipped.append((p, 'LPDDR4B_REFCLK_n, OUT7B'))
                continue
            assert vccio[b] == '1.1V'
            rows.append((p, 'spare-2A', '-', '1.1-V'))
    order = ['FAN_ALERT_n', 'CAM_GPIO', 'FPGA_UART_RX', 'FPGA_UART_TX', 'ADC_', 'GPIO0_D', 'GPIO1_D']
    def key(s):
        base = re.sub(r'\[.*', '', s)
        rank = next((i for i, o in enumerate(order) if base.startswith(o)), len(order))
        m = re.search(r'\[(\d+)\]', s)
        return (rank, int(m.group(1)) if m else 0, s)
    for p, s in sorted(golden.items(), key=lambda x: key(x[1])):
        base = re.sub(r'\[.*', '', s)
        b = pins[p]['bank']
        if p in fw or b in DEDICATED_BANKS or s.startswith('LPDDR4') or (p, s) in CONTROLS:
            continue
        if base in SKIP_GOLDEN:
            skipped.append((p, '%s: %s' % (s, SKIP_GOLDEN[base])))
            continue
        cls = 'gpio-header' if base.startswith('GPIO') else 'named-unused'
        rows.append((p, cls, s, gstd[s]))
    for p, cls, s, std in rows:
        b = pins[p]['bank']
        want = {'3.3V': '3.3-V LVCMOS', '1.1V': '1.1-V'}[vccio[b]]
        assert std == want, (p, s, std, want)
    return pins, vccio, rows, skipped


def write_scan(pinfile):
    pins, vccio, rows, skipped = scan_list(pinfile)
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, 'pinscan_names.txt'), 'w') as f:
        f.write('# Written by candidates.py --scan: index pin bank VCCIO standard class signal\n')
        for i, (p, cls, s, std) in enumerate(rows):
            f.write('%d %s %s %s %s %s %s\n' % (i, p, pins[p]['bank'], vccio[pins[p]['bank']], std.replace(' ', '_'),
                                                cls, s))
        f.write('%d - - - - internal V16(CLOCK1_50,clk_lw)\n' % len(rows))
    with open(os.path.join(here, 'pinscan_pins.tcl'), 'w') as f:
        f.write('# Written by probe/pinscan/candidates.py --scan: do not edit. Input-only, no pull, no bus-hold,\n'
                '# no termination; each pin clocks its own prescaler on local routing (GLOBAL_SIGNAL OFF).\n')
        for i, (p, cls, s, std) in enumerate(rows):
            port = 'PSCAN[%d]' % i
            f.write('set_location_assignment PIN_%s -to %s\n' % (p, port))
            f.write('set_instance_assignment -name IO_STANDARD "%s" -to %s\n' % (std, port))
            for a in ('INPUT_TERMINATION OFF', 'WEAK_PULL_UP_RESISTOR OFF', 'ENABLE_BUS_HOLD_CIRCUITRY OFF',
                      'GLOBAL_SIGNAL OFF'):
                f.write('set_instance_assignment -name %s -to %s\n' % (a, port))
    print('%d channels (+ V16 internal); skipped:' % len(rows))
    for p, why in skipped:
        print('   %s %s' % (p, why))
    print(collections.Counter(r[1] for r in rows))


def main():
    if sys.argv[1:2] == ['--scan']:
        os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
        write_scan(sys.argv[2] if len(sys.argv) > 2 else RP + '/FPGA/HDMI_TX/output_files/golden_top.pin')
        return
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
