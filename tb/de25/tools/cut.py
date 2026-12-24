# SPDX-License-Identifier: GPL-3.0-or-later
# Cuts a Quartus 26.3 report down to what de25/tools reads, as a fixture for tb/de25/tools.sh: its first line, whole
# panels by title, single table rows and message lines. The cells' trailing blanks and the EMIF IPs' clocks go;
# nothing else is changed.
# usage: python3 -I tb/de25/tools/cut.py sta|fit|syn REPORT > FIXTURE   (REPORT may be .xz)
#        python3 -I tb/de25/tools/cut.py log LOG   the last Timing Analyzer run's messages in a build log
import lzma
import re
import sys

kind, path = sys.argv[1:3]
if kind == 'log':
    with open(path, errors='replace') as fh:
        run = fh.read().split('Info: Running Quartus Prime Timing Analyzer\n')[-1].split('\n')
    end = next(i for i, x in enumerate(run) if x.startswith('Info: Quartus Prime Timing Analyzer was successful'))
    print('\n'.join(x for x in run[:end + 1] if re.match(r'\s*(Critical Warning|Error|Warning)\b|Info: Quartus Prime', x)))
    sys.exit(0)
PANELS = {'sta': ('Design Closure Summary', 'Clocks', 'Unconstrained Paths Summary'), 'syn': (),
          'fit': ('PLL Usage Summary', 'Output Pins', 'Bidir Pins')}[kind]
# the rows kept of a panel that is not kept whole, or of a long one
ROWS = {'sta': re.compile(r'; \S*ddrf_\w+_lwgray\S* +; [^\[]'), 'fit': None, 'syn': None}[kind]
ONLY = {'Output Pins': re.compile(r'; (Name|SDRAM_)'), 'Bidir Pins': re.compile(r'; (Name|SDRAM_)'),
        'Clocks': re.compile(r'; (?!hps\||sys_top\|lp4b\|emif_b\|)')}
LINES = re.compile({
    'sta': r'\s*(Critical Warning|Error|Warning|Info \(13166\))\b(?! \(3321(25|26)\))|Info: Quartus Prime',
    'fit': r'Info: Quartus Prime Fitter was|Warning \(335091\)|; Total PLLs',
    'syn': r'\s*(Critical )?Warning \((13410|16754|16746)\)|\s*Warning \(13010\): Node "sys_top\|emu\|SDRAM_|Info: Quartus Prime Synthesis was'}[kind])


def tidy(line):
    line = re.sub(r'\s+;', ' ;', line) if line.startswith(';') else line
    return re.sub(r'-{4,}', '---', line) if line.startswith('+') else line


with (lzma.open(path, 'rt', errors='replace') if path.endswith('.xz') else open(path, errors='replace')) as fh:
    lines = fh.read().split('\n')
print(lines[0])
panel = None
for i, line in enumerate(lines[1:], 1):
    if line.startswith(';') and line.count(';') == 2 and lines[i - 1].startswith('+'):
        t = line.strip('; ')
        panel = t if t in PANELS else None
        if panel:
            print('\n+---+')
    if not line.strip():
        panel = None
    if panel and not (panel in ONLY and line.startswith(';') and line.strip('; ') != panel and
                      not ONLY[panel].match(line)):
        print(tidy(line))
    elif ROWS and ROWS.match(line):
        print('\n' + tidy(line))
    elif LINES.match(line):
        print('\n' + line if not line.startswith(' ') else line)
