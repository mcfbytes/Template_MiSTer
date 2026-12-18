# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's stage-1 check, after the fit: does stage 1 (clk_br, BF23 through gate_br: the shell page, the
# firewall, lw_gp's TICKS, the LW/H2F/F2H interfaces, and gate_fab's enable) meet 10 ns, whatever BF23 frequency the
# image was generated for? An image built for 50 MHz must still answer TICKS on a board whose BF23 is 100 MHz, so the
# host can measure it and refuse the image; stage 2 never runs there (the host never releases it).
# It reads the timing analyser's report (<rev>.sta.rpt; else the summary, for the whole BF23 domain only) and prints
# one line, PASS or NOT SHOWN, to DST and to stdout. Its verdict never fails the build: exit 0 either way; nonzero
# only when it cannot give one (2: no report; 1: its own error), which build.sh's reports step treats as fatal.
# BF23's clock is the Clocks table's base clock whose target is CLOCK2_50, whatever its name: clk_bf23 when de25.sdc
# was read before the IP's SDC files, else the IOPLL base clock that took the pad first (de25.sdc then warns); the
# line names it when it is not clk_bf23. The summary names no targets: there it must be clk_bf23.
#   - BF23 constrained at 10 ns or less: PASS, the image is timed at 100 MHz.
#   - Otherwise each reported setup and recovery path latched by BF23's clock is moved to 10 ns by its own relationship
#     R (slack - R * (1 - 10 / period): a same-edge path loses period - 10 ns, a half-cycle path half that) and
#     sorted into stage 1 (its launch clock path runs through gate_br, or through no gate: the pin's own latches)
#     or stage 2 (through gate_fab or gate_ddr, or another clock). The report lists only the worst N paths of each
#     kind; every unlisted path's slack is at least the last listed one's, so if that last one, moved by a whole
#     period, still meets 10 ns, no unlisted path can fail. An estimate from the reported slack, not a re-timing:
#     the clock uncertainty and on-chip variation at 10 ns are not recomputed.
#   - Missing evidence is NOT SHOWN, never PASS: a listed path without a parsable Launch Clock row, or panels whose
#     paths include no stage-1 path (stage 1 always has paths into BF23's clock).
# When the ten are all stage 2's, build.sh lists again with stage 2's launch registers left out (de25/tools/stage1.tcl)
# and runs this on that listing: its paths are sorted and bounded in the same way.
# usage: python3 -I de25/tools/stage1.py DST STA_RPT [STA_SUMMARY]
import os
import re
import sys

TARGET = 10.0
dst, rpt = sys.argv[1], sys.argv[2]
summ = sys.argv[3] if len(sys.argv) > 3 else ''
TAG = 'stage 1 at 10 ns'


def out(verdict, why):
    line = '%s: %s: %s' % (TAG, verdict, why)
    with open(dst, 'w') as f:
        f.write(line + '\n')
    print('build.sh: ' + line)
    sys.exit(0)


def num(s):
    try:
        return float(s)
    except ValueError:
        return None


def domain_only(text, period, how, clk='clk_bf23'):
    # the Setup and Recovery Summary rows of BF23's clock (the timing report's tables, or the summary file's Type/Slack
    # pairs): the whole BF23 domain, both stages
    got = {}
    q = re.escape(clk)
    for kind in ('Setup', 'Recovery'):
        m = None
        k = text.find('; %s Summary' % kind)
        if k >= 0:
            m = re.search(r'^;\s*%s\s*;\s*(-?[\d.]+)\s*;' % q, text[k:k + 4000], re.M)
        if not m:
            m = re.search(r"Type\s*:\s*%s '%s'\s*\nSlack\s*:\s*(-?[\d.]+)" % (kind, q), text)
        if m:
            got[kind] = float(m.group(1))
    if 'Setup' not in got:
        out('NOT SHOWN', '%s has no setup slack for %s' % (how, clk))
    moved = {k: v - (period - TARGET) for k, v in got.items()}
    worst = min(moved, key=moved.get)
    what = ', '.join('%s %.3f' % (k.lower(), got[k]) for k in got) + ' at %.3f ns' % period
    if 'Recovery' not in got:
        what += '; no recovery row for %s' % clk
    if moved[worst] >= 0:
        out('PASS', 'the whole BF23 domain (both stages: %s does not separate them) keeps %.3f ns at 10 ns (%s)'
            % (how, moved[worst], what))
    out('NOT SHOWN', 'the whole BF23 domain (both stages: %s does not separate them) would be %.3f ns at 10 ns in %s (%s)'
        % (how, moved[worst], worst.lower(), what))


if not os.path.exists(rpt):
    if summ and os.path.exists(summ):
        period = num(os.environ.get('DE25_STAGE1_PERIOD', ''))   # the summary names no period
        if period is None:
            out('NOT SHOWN', 'no %s, and %s names no period' % (rpt, summ))
        if period <= TARGET + 1e-6:
            out('PASS', 'clk_bf23 is constrained at %.3f ns (the image is timed at 100 MHz or faster)' % period)
        domain_only(open(summ, errors='replace').read(), period, summ)
    print('build.sh: %s: no %s' % (TAG, rpt))
    sys.exit(2)

text = open(rpt, errors='replace').read()
# the Clocks table's rows: name ; type ; period ; ... ; targets
pads = re.findall(r'^;\s*(\S[^;]*?)\s*;\s*Base\s*;\s*([\d.]+)\s*;[^\n]*;\s*\{\s*CLOCK2_50\s*\}\s*;\s*$', text, re.M)
if len(pads) != 1:
    out('NOT SHOWN', '%s has %s base clock on CLOCK2_50 in its Clocks table' % (rpt, 'no' if not pads else 'more than one'))
BF23, period = pads[0][0], float(pads[0][1])
VQ = re.escape(BF23)
NAMED = BF23 if BF23 == 'clk_bf23' else '%s (not clk_bf23: an IP\'s SDC took the pad first)' % BF23
if period <= TARGET + 1e-6:
    out('PASS', '%s is constrained at %.3f ns (the image is timed at 100 MHz or faster)' % (NAMED, period))

# the worst-case path panels latched by BF23's clock: a Command Info naming -setup or -recovery and -to_clock it,
# then its paths until the next Command Info
blocks = re.split(r'^; Command Info ;\s*$', text, flags=re.M)[1:]
paths, panels, LEFT = [], [], ''
for b in blocks:
    cmd = re.search(r'report_timing\s+(?:-append\s+)?(-setup|-recovery)\b[^\n]*-to_clock \[get_clocks \{%s\}\][^\n]*'
                    r'-npaths (\d+)' % VQ, b)
    if not cmd:
        continue
    if ' -from ' in cmd.group(0):   # stage1.tcl's listing: stage 2's launch registers are not in it
        LEFT = '; stage 2\'s launch registers left out of the listing (de25/tools/stage1.tcl)'
    kind, npaths = cmd.group(1)[1:], int(cmd.group(2))
    found = re.search(r'Found (\d+) %s paths' % kind, b)
    listed = []
    for p in re.split(r'^Path #\d+: \w+ slack is ', b, flags=re.M)[1:]:
        slack = num(p.split()[0])
        rel = re.search(r'^; (?:Setup|Recovery) Relationship\s*;\s*(-?[\d.]+)', p, re.M)
        frm = re.search(r'^; From Node\s*;\s*(.*?)\s*;\s*$', p, re.M)
        arr = p[p.find('; Data Arrival Path'):]
        clk = arr[:arr.find('; data path')] if '; data path' in arr else arr
        launch = re.search(r'^; Launch Clock\s*;\s*(\S[^;]*?)\s*;', p, re.M)
        if not launch:
            out('NOT SHOWN', 'a %s path in %s has no parsable Launch Clock row (slack %s): from %s'
                % (kind, rpt, p.split()[0] if p.split() else '?', frm.group(1) if frm else '?'))
        if 'gate_fab|' in clk or 'gate_ddr|' in clk:
            stage = 2
        elif launch.group(1) == BF23:
            stage = 1   # through gate_br, or the pin itself
        else:
            stage = 2   # launched by another clock: not stage 1's own timing
        if slack is None or not rel:
            if stage == 1:
                out('NOT SHOWN', 'a stage-1 %s path in %s did not parse (slack %s, relationship %s): from %s'
                    % (kind, rpt, p.split()[0] if p.split() else '?', 'found' if rel else 'missing',
                       frm.group(1) if frm else '?'))
            continue
        r = float(rel.group(1))
        listed.append((slack - r * (1 - TARGET / period), slack, r, stage, frm.group(1) if frm else '?'))
    panels.append((kind, npaths, int(found.group(1)) if found else len(listed), listed))

if not panels or not any(p[3] for p in panels):
    domain_only(text, period, rpt + ' (no path panel for %s)' % BF23, BF23)

worst1, unseen = None, []
for kind, npaths, found, listed in panels:
    for moved, slack, r, stage, frm in listed:
        if stage == 1 and (worst1 is None or moved < worst1[0]):
            worst1 = (moved, slack, r, kind, frm)
    if found >= npaths and listed:
        last = max(x[1] for x in listed)   # the panel is sorted worst first: its last path bounds the rest
        bound = last - (period - TARGET)
        if bound < 0:
            unseen.append('%s beyond the %d listed (the last at %.3f ns would be %.3f at 10 ns)' %
                          (kind, len(listed), last, bound))

if worst1 is None:   # stage 1 (clk_br) always has paths into BF23's clock: none classified is missing evidence
    out('NOT SHOWN', 'the %s path panels for %s list %d path(s), none classified as stage 1 (the report\'s format '
        'may have changed)' % (rpt, BF23, sum(len(p[3]) for p in panels)))
if worst1[0] < 0:
    out('NOT SHOWN', 'a stage-1 %s path would have %.3f ns at 10 ns (%.3f at %.3f ns, relationship %.3f): from %s'
        % (worst1[3], worst1[0], worst1[1], period, worst1[2], worst1[4]))
if unseen:
    out('NOT SHOWN', 'stage 1 is not separable: %s (listed stage-1 worst %s)%s' %
        ('; '.join(unseen), '%.3f ns at 10 ns' % worst1[0], LEFT))
out('PASS', 'every listed stage-1 setup/recovery path keeps slack at 10 ns (worst %s), and each panel\'s last path '
            'bounds the unlisted ones (%s at %.3f ns; an estimate from the reported slack)%s' %
    ('%.3f ns, from %s' % (worst1[0], worst1[4]), NAMED, period, LEFT))
