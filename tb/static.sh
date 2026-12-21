#!/bin/sh
# Static checks on the preprocessed top level, arm N of tb/run.sh, and the net lists arm E checks.
#   tb/static.sh            the checks below, for every configuration of --configs; "-- " headings, a FAIL line
#                           per failed check, then PASSED/FAILED with the counts (tb/run.sh's verdict)
#   tb/static.sh --configs  one "name|macros" line per configuration arm E elaborates: off and each of the 32 LW
#                           tier sets of {PAD, EVT, SECTOR, LANE, OSD}, each with no upstream macro, with
#                           MISTER_DEBUG_NOHDMI and with MISTER_DUAL_SDRAM; and MISTER_OCRAM alone, with
#                           MISTER_OCRAM_DIAG, with MISTER_OCRAM_OSD, with both, and beside every LW tier (with
#                           and without the OSD tier), the SECTOR tier's two, and the download tier's three (alone,
#                           with the OSD tier and DIAG, beside the SECTOR tier and the LW tiers but the lane),
#                           the mount slots, the lean disc set, and the events/UIO/lane set, each with no upstream
#                           macro and with MISTER_DEBUG_NOHDMI (129 configurations)
#   tb/static.sh --nets FILE MACRO...
#                           FILE gets one Verilog check call per LW net of that configuration, for tb/top_tb.sv
# A floor net is a net sys_top.v declares in this configuration whose declaration the off configuration of the
# same upstream variant does not have word for word (the LW wires, the OCRAM bundle's, and every stock net a
# floor's text re-declares, such as the link nets the lane takes over), and every port of osd, hps_io and emu
# that the configuration declares differently from off, at each of their instances. Arm E fails if one reads z.
# The checks, each in every configuration, on sys_top.v as Icarus preprocesses it:
#   1. The LW terms of GPI and the two LW instances come together or not at all: gp_in[25] is the net lw_present,
#      gp_in[24] the net lw_idle and gp_in[22] the net lw_held in exactly the configurations that instantiate both
#      hps_lw_bridge and lw_sys_window, and those are exactly the ones with MISTER_LW; each net is declared with no
#      value, assigned nowhere, and connected to its instance's output of its name (the firewall's present and
#      idle, the window's held). Every other bit of gp_in[27:21] is a constant 0 (all of them without MISTER_LW),
#      and gp_in is 32 bits wide. Once, in hps_lw_bridge.sv: present is assigned the constant 1 and nothing else,
#      and idle is lw_axi_regbus's idle_q, a register assigned only on posedge clk. Once, in lw_sys_window.sv
#      (check 8): held is en_q alone, a register assigned only on posedge clk. Under MISTER_OCRAM, gp_in[26] is
#      the net ocram_present in exactly those configurations and 0 otherwise, declared with no value, assigned
#      nowhere, connected to hps_ocram_master.present; that module's present is the constant 1 alone once.
#   2. f2h_irq: bits 1:0 are upstream's; bits 10:8 are the 3-bit net lw_sys_window's lines output drives, line
#      ordinal k at bit 7+k, declared with no value and assigned nowhere else; every other bit is a constant 0.
#      Under MISTER_OCRAM, bit 11 is the net ocram_line in exactly those configurations and 0 otherwise,
#      connected to hps_ocram_master.line, a register assigned only on posedge clk; bit 12 likewise the net
#      ocram_mline, connected to hps_ocram_master.mark_line, and the constant ocram_mline is a net in every OCRAM
#      configuration (0 there without MISTER_OCRAM_FIO).
#   3. Every floor configuration has floor nets to check; the off configuration has none.
# Then, once, the crossing structure, on every framework-only file (hps_lw_*, lw_*, hps_ocram_*, ocram_*) and the
# floors' text of the stock files, with every tier:
#   4. The cell registers (lws0_, lws1_, lwa0_, lwa1_, lwq_, lwsrc_, lwtg_) are named only in sys/lw_cdc.sv, and
#      the synchroniser attribute is on its two-flop stages alone (SYNC_ALLOW lists no exception).
#      lw_qstat is built only inside lw_xfer, whose capture enable comes from no lwsrc_ register and whose D is
#      its hold register; an lw_arst input is hps_rst_n, a gp_out bit (31, 28, 27 or 26) or, in ocram_xing alone,
#      ~gp_out25, whose lw_arst alone drives the DIAG freeze (frz) there.
#   5. The D of every lw_sync is a plain reference (names, selects, a concatenation of them) to registers of the
#      same module, clocked there and not on the destination clock, named *_lwx (GRAY 0) or *_lwgray (GRAY 1),
#      each declared with a preserve attribute (in lw_cdc.sv, also a cell's own toggles, and lw_arst's chain,
#      whose rise is asynchronous, into its own clock); every register so named feeds one. An lw_xfer's s_go and s_d are on its s_clk.
#      An lw_fence's hen, take, drain and fin are on its clk and its rest on its clk_sys.
#   6. Every *_lwgray register is one of the Gray buses, the list sys/lw_bridge.sdc's set_max_skew loop walks, and
#      is assigned once, unconditionally, as g <= b ^ (b >> 1); every bus on that list has its *_lwgray register.
#   7. No clocked block outside the cells reads, directly or through nets, a register or an input on another
#      clock (input and inout clocks from PORTDOM) other than through a cell's output, beside the listed reads
#      (XREAD_ALLOW) and the presence bits' nets (PRESENCE, each a constant select of its port), each of which must
#      still exist; and no register is assigned on two clocks.
#      hps_ocram_rx's pieces: ocram_xing holds every cell of the consumer and is its one module on two clocks; every
#      other module of hps_ocram_rx.sv and sys/ocram_{ring_rd,bind,mnt_wr,osd_wr,blk_req}.sv is on one clock, with
#      no cell, its pieces on its clock; hps_ocram_rx holds no clocked block, and each input of each piece it
#      connects reads only nets of that piece's clock (ports of it, outputs of pieces on it, ocram_xing's outputs of
#      that side, constants), and no net is driven on two clocks.
# Then, once, the directory's lines, in sys/lw_sys_window.sv with every tier:
#   8. Every entry is one ent() call whose kind and LINE word are the localparams <B>_KIND and <B>_LINE of one
#      block B, each localparam in one call; WORDS (kind 6, NOLINE), which never signals, alone has no <B>_LINE: its
#      one call passes 0 for CAUSE, LINE, CAUSE_BITS and the kind word, and nothing names a level of it. The LINE
#      words name each non-zero ordinal once, a framework kind's ordinal (kind below 0x8000) in 1-15 and a private
#      kind's in 16-31. line_d is one OR of terms {3{<b>_lvl & line_en[e_<b>]}} & line_bit(<B>_LINE), one per
#      non-zero ordinal, and line_bit(k) is bit k-1;
#      PENDING's terms put the same <b>_lvl on its entry's bit e_<b>. The lines and the host enable are registers:
#      lines is line_q alone, line_q is assigned once, on posedge clk, as {3{en_q}} & line_d, and held is
#      en_q alone, a register assigned only on posedge clk.
# Then, once, the wording:
#   9. No line of an LW-only file, of a file under tb/, of the LW text of a stock file (a branch that a MISTER_LW*
#      or LW_* macro opens) or of docs/LW_BRIDGE.md names a device of the reference core the framework was cut from
#      (the words are listed in the check, in pieces): the framework's names are its own ("slot", "save slot",
#      "image"). And the guide, docs/LW_BRIDGE.md, names no register, verb or field the host interface no longer
#      has (a lease and its TTL, timebase, renew, release, claim, owner and epoch), no planning label (a finding,
#      rule or step id, a section sign) and no IPv4 address. Its drain rules end on a level a drain brings to 0:
#      the lane's on RSTAT's replies field, never on RSTAT whole (its reply_drops field is never cleared). Its
#      enable-fall contract promises no queued frame, committed or not: only a frame already playing completes.
# Then, once, the constraints, sys/lw_bridge.sdc against the LW modules with every tier and MISTER_LW_DIAG:
#  10. Every set_net_delay and set_max_skew carries -from and -to, each a collection the file builds; every
#      get_keepers or get_registers name pattern (the Gray loop's expanded per bus, its sources get_registers:
#      17.0.2 ignores the keeper form there) matches a register of an LW module, as a keeper name <hierarchy>|<register>; the collection lw_x is exactly the registers that feed an lw_sync, and
#      lw_s0, lw_a, lw_q and lw_src exactly the cells' first stages, asynchronous chain, bundle captures and
#      hold registers. It prints the source bits into first stages and the bundle bits, per block at its
#      default parameters (one instance each, every generate branch), for the post-fit pair count to compare.
# Then, once, the OCRAM floor's addresses, in hps_ocram_master.sv and its layers (ocram_axi.sv, ocram_arb.sv,
# ocram_evt_wr.sv) with both OCRAM macros:
#  11. Every araddr and awaddr is one assignment of {16'hFFFF, off_q} (ocram_axi; {16'h0000, off_q} with MISTER_DE25,
#      the DE25's base, the offset checks below run on that text too); off_q's one source is t_off,
#      which ocram_arb assigns only from its ports' offsets; every port offset the master connects is a control
#      localparam (all below 0x100, every declaration of one the same value), hj_off(hj_k) or poll_off (each a control
#      localparam), a consumer's offset, or the writer's off, which is C_IDX3 or evt_off, whose one assignment is
#      EVT_BASE + ((evt_index & (EVT_WORDS - 1)) << 2); EVT_BASE + 4*EVT_WORDS is below 0xF000. A new address
#      form fails the check.
# Needs Icarus Verilog (for its preprocessor) and python3.
cd "$(dirname "$0")/.." || exit 2
O=${LW_TB_OUT:-tb/out}/static; mkdir -p "$O" || exit 2
command -v iverilog >/dev/null 2>&1 || { echo "FAILED: no iverilog on PATH"; exit 1; }
exec python3 -I - "$O" "$@" <<'EOF'
import fnmatch, os, re, subprocess, sys
O, args = sys.argv[1], sys.argv[2:]

# off, then each of the 32 tier sets (the floor MISTER_LW alone first, every tier last)
TIER_MACROS = [('pad', 'MISTER_LW_PAD'), ('evt', 'MISTER_LW_EVT'), ('sec', 'MISTER_LW_SECTOR_SLOT=1'),
               ('lane', 'MISTER_LW_LANE'), ('osd', 'MISTER_LW_OSD')]
TIERS = [('off', [])] + [('-'.join(['lw'] + [n for k, (n, _) in enumerate(TIER_MACROS) if m >> k & 1]),
                          ['MISTER_LW'] + [d for k, (_, d) in enumerate(TIER_MACROS) if m >> k & 1])
                         for m in range(32)]
VARIANTS = [('', []), ('.nohdmi', ['MISTER_DEBUG_NOHDMI']), ('.dual', ['MISTER_DUAL_SDRAM'])]
UPSTREAM = {'MISTER_DEBUG_NOHDMI', 'MISTER_DUAL_SDRAM'}
CONFIGS = [(t + v, td + vd) for v, vd in VARIANTS for t, td in TIERS]
# the OCRAM floor's configurations: alone, with the diagnostic counters, with the OSD tier, with both, and
# beside every LW tier (with and without the OSD tier)
OCRAM_TIERS = [('ocram', ['MISTER_OCRAM']),
               ('ocram-diag', ['MISTER_OCRAM', 'MISTER_OCRAM_DIAG']),
               ('ocram-osd', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD']),
               ('ocram-osd-diag', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_DIAG']),
               ('ocram-lw-all', ['MISTER_OCRAM', 'MISTER_LW'] + [d for _, d in TIER_MACROS]),
               ('ocram-osd-lw-all', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_LW'] +
                                    [d for _, d in TIER_MACROS]),
               # the SECTOR tier needs MISTER_LW (its HPS_BUS bits) and excludes the LW SECTOR block and DIAG
               ('ocram-sec-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_SECTOR_SLOT=1', 'MISTER_LW']),
               # with the three removals: the Template's hps_io has VDNUM 3, its slots 0 and 1 unused
               ('ocram-osd-sec-lw-spioff', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=2',
                                            'MISTER_OCRAM_SECTOR_FRAME=588', 'MISTER_OCRAM_BLKSZ=3', 'MISTER_LW',
                                            'MISTER_LW_PAD', 'MISTER_LW_EVT', 'MISTER_LW_OSD', 'MISTER_DISABLE_SPI_PAD',
                                            'MISTER_DISABLE_SPI_OSD', 'MISTER_DISABLE_SPI_BLK',
                                            'MISTER_DISABLE_SPI_BLK_UNUSED=3']),
               # the download tier: alone, with the OSD tier and DIAG, beside the SECTOR tier and every LW tier but
               # the lane (the lane and the download player cannot share the link)
               ('ocram-fio', ['MISTER_OCRAM', 'MISTER_OCRAM_FIO']),
               ('ocram-osd-fio-diag', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_FIO', 'MISTER_OCRAM_DIAG']),
               ('ocram-osd-sec-fio-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=2',
                                         'MISTER_OCRAM_FIO', 'MISTER_OCRAM_FIO_GAP=7', 'MISTER_LW', 'MISTER_LW_PAD',
                                         'MISTER_LW_EVT', 'MISTER_LW_OSD']),
               # the mount slots beside the SECTOR tier: both, and one beside the download tier
               ('ocram-osd-sec-mnt-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=1',
                                         'MISTER_OCRAM_MOUNT0_SLOT=2', 'MISTER_OCRAM_MOUNT1_SLOT=3',
                                         'MISTER_OCRAM_MOUNT_FRAME=256', 'MISTER_OCRAM_BLKSZ=3', 'MISTER_LW',
                                         'MISTER_LW_PAD', 'MISTER_LW_EVT', 'MISTER_LW_OSD']),
               ('ocram-sec-mnt1-fio-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_SECTOR_SLOT=2', 'MISTER_OCRAM_MOUNT1_SLOT=4',
                                          'MISTER_OCRAM_FIO', 'MISTER_LW']),
               # the lean disc profile's set, its slots permuted (the core's: SECTOR 1, mount 2 and 3): the
               # Template's hps_io has VDNUM = the SECTOR slot + 1, so the SECTOR slot is the highest, slot 0 unused
               ('ocram-lean-disc', ['MISTER_LW', 'MISTER_LW_PAD', 'MISTER_OCRAM', 'MISTER_OCRAM_OSD',
                                   'MISTER_OCRAM_SECTOR_SLOT=3', 'MISTER_OCRAM_SECTOR_FRAME=588',
                                   'MISTER_OCRAM_SECTOR_GAP=2', 'MISTER_OCRAM_BLKSZ=3', 'MISTER_OCRAM_MOUNT0_SLOT=1',
                                   'MISTER_OCRAM_MOUNT1_SLOT=2', 'MISTER_OCRAM_MOUNT_FRAME=256', 'MISTER_OCRAM_FIO',
                                   'MISTER_DISABLE_SPI_PAD', 'MISTER_DISABLE_SPI_OSD', 'MISTER_DISABLE_SPI_BLK',
                                   'MISTER_DISABLE_SPI_BLK_UNUSED=1']),
               # the events tier, the UIO player and the capture lane through sys_top: its EVT take and lane nets
               ('ocram-evt-uio-lane-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=2',
                                         'MISTER_OCRAM_FIO', 'MISTER_OCRAM_UIO', 'MISTER_OCRAM_LANE',
                                         'MISTER_OCRAM_EVT', 'MISTER_LW', 'MISTER_LW_PAD']),
               # the WORDS block beside the download tier: its role ports at emu and its fence into the player
               ('ocram-fio-words-lw', ['MISTER_OCRAM', 'MISTER_OCRAM_FIO', 'MISTER_LW', 'MISTER_LW_PAD',
                                       'MISTER_LW_EVT', 'MISTER_LW_WORDS=3'])]
OCRAM_VARIANTS = [('', []), ('.nohdmi', ['MISTER_DEBUG_NOHDMI'])]
CONFIGS += [(t + v, td + vd) for t, td in OCRAM_TIERS for v, vd in OCRAM_VARIANTS]
# f2h_irq bits -> the lw_sys_window output that must drive them, its bit k-1 being line ordinal k at bit 7+k
LINES_LO, LINES_W, LINES_PORT = 8, 3, 'lines'
# gp_in bit -> (the net, the instance and its output that must drive it); the rest of gp_in[27:21] is 0
GPI = {25: ('lw_present', 'hps_lw_bridge', 'present'), 24: ('lw_idle', 'hps_lw_bridge', 'idle'),
       22: ('lw_held', 'lw_sys_window', 'held')}
# the master's lines: framework ordinal k -> f2h_irq[7 + k], {bit: (net, the master's output, the macro that builds
# it)}; the EVT ring's line is ordinal 4, the download ring's mark line ordinal 5
OCRAM_LINES = {11: ('ocram_line', 'line', None), 12: ('ocram_mline', 'mark_line', 'MISTER_OCRAM_FIO')}
OCMACS = ['MISTER_OCRAM', 'MISTER_OCRAM_DIAG', 'MISTER_OCRAM_OSD']
# the SECTOR tier's text (its record writer is the EVT writer of a build without DIAG), with both mount slots
OCMACS_SEC = ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=1', 'MISTER_OCRAM_MOUNT0_SLOT=2',
              'MISTER_OCRAM_MOUNT1_SLOT=3']

if args[:1] == ['--configs']:
    for n, d in CONFIGS:
        print('%s|%s' % (n, ' '.join('-D' + x for x in d)))
    sys.exit(0)

_b = os.path.join(O, 'build_id.%d.v' % os.getpid())
open(_b, 'w').write('`define BUILD_DATE "000000"\n')
os.replace(_b, os.path.join(O, 'build_id.v'))   # whole, for the runs beside this one

def pp(path, defs):
    out = os.path.join(O, 'pp.%d.v' % os.getpid())   # one file per process: arm E runs several at once
    r = subprocess.run(['iverilog', '-E', '-I', 'sys', '-I', O, '-o', out] + ['-D' + d for d in defs] + [path],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode:
        sys.exit('tb/static.sh: cannot preprocess %s with %s: %s' % (path, ' '.join(defs), r.stdout.strip()))
    t = open(out, errors='replace').read()
    os.remove(out)
    return t

TOK = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|[A-Za-z_$][\w$]*|\d+\s*\'\s*[sS]?[bodhBODH]\s*[\w?]+|'
                 r'\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|\S', re.S)
def tokens(text):
    return [t for t in TOK.findall(text) if not t.startswith('//') and not t.startswith('/*')]

def module(toks, name):
    for i in range(len(toks) - 1):
        if toks[i] == 'module' and toks[i + 1] == name:
            return toks[i:toks.index('endmodule', i)]
    sys.exit('tb/static.sh: no module %s' % name)

OPEN = {'begin', 'fork', 'case', 'casez', 'casex', 'function', 'task', 'generate'}
CLOSE = {'end', 'join', 'endcase', 'endfunction', 'endtask', 'endgenerate'}
NETKW = {'wire', 'reg', 'logic', 'tri', 'tri0', 'tri1', 'wand', 'wor'}

def statements(body):
    """Module-level statements (outside begin/end, functions and the like), as token lists."""
    out, cur, depth, par = [], [], 0, 0
    for t in body:
        if t in OPEN:
            depth += 1; cur = []; continue
        if t in CLOSE:
            depth -= 1; cur = []; continue
        if depth:
            continue
        par += t in '([{'
        par -= t in ')]}'
        if t == ';' and par == 0:
            out.append(cur); cur = []
        else:
            cur.append(t)
    return out

def split_top(toks, sep=','):
    parts, cur, par = [], [], 0
    for t in toks:
        if t in '([{': par += 1
        if t in ')]}': par -= 1
        if t == sep and par == 0:
            parts.append(cur); cur = []
        else:
            cur.append(t)
    parts.append(cur)
    return parts

def decls(body):
    """name -> (declaration text, range tokens, initialiser tokens or None) for every module-level net."""
    r = {}
    for s in statements(body):
        if not s or s[0] not in NETKW:
            continue
        i = 1
        while i < len(s) and s[i] in {'signed', 'unsigned'} | NETKW:
            i += 1
        rng = []
        if i < len(s) and s[i] == '[':
            j = s.index(']', i); rng = s[i:j + 1]; i = j + 1
        for part in split_top(s[i:]):
            if not part:
                continue
            name = part[0]
            init = part[part.index('=') + 1:] if '=' in part else None
            r[name] = (' '.join([s[0]] + rng + part), rng, init)
    return r

def ports(body):
    """name -> declaration text for an ANSI port list."""
    i = body.index('(')
    if body[i - 1] == '#':
        d = 0
        for j in range(i, len(body)):
            d += body[j] == '('; d -= body[j] == ')'
            if d == 0:
                break
        i = body.index('(', j + 1)
    d, j = 0, i
    for j in range(i, len(body)):
        d += body[j] == '('; d -= body[j] == ')'
        if d == 0:
            break
    r, last = {}, []
    for part in split_top(body[i + 1:j]):
        if not part:
            continue
        if part[0] in ('input', 'output', 'inout'):
            last = [x for x in part[:-1]]
        r[part[-1]] = ' '.join(last + [part[-1]])
    return r

def instances(body, mod):
    """[(instance name, {port: connection tokens})] for every instance of mod."""
    r = []
    for i in range(len(body) - 2):
        if body[i] != mod or (i and body[i - 1] in ('module', '.')):
            continue
        j = i + 1
        if body[j] == '#':
            d = 0
            for j in range(j + 1, len(body)):
                d += body[j] == '('; d -= body[j] == ')'
                if d == 0:
                    break
            j += 1
        if not re.match(r'[A-Za-z_]\w*$', body[j]) or body[j + 1] != '(':
            continue
        name, k, d = body[j], j + 1, 0
        for e in range(k, len(body)):
            d += body[e] == '('; d -= body[e] == ')'
            if d == 0:
                break
        conn = {}
        for part in split_top(body[k + 1:e]):
            if len(part) >= 3 and part[0] == '.':
                conn[part[1]] = part[3:-1]
        r.append((name, conn))
    return r

def lit_width(t):
    m = re.match(r"(\d+)\s*'", t)
    return int(m.group(1)) if m else None

def lit_value(t):
    m = re.match(r"(\d+)\s*'\s*[sS]?([bodhBODH])\s*([\w?]+)$", t)
    if not m:
        return None
    try:
        return int(m.group(3).replace('_', ''), {'b': 2, 'o': 8, 'd': 10, 'h': 16}[m.group(2).lower()])
    except ValueError:
        return None

def rng_width(rng):
    try:
        a, b = ''.join(rng[1:-1]).split(':')
        return abs(int(a) - int(b)) + 1
    except ValueError:
        return None

def width(e, W):
    """Self-determined width of a simple expression (names, selects, sized literals, bitwise and ?:), or None."""
    for op in ('?', '|', '^', '&'):
        parts = split_top(e, op)
        if len(parts) > 1:
            if op == '?':
                alts = split_top(parts[1], ':') if len(parts) == 2 else []
                ws = [width(a, W) for a in alts]
            else:
                ws = [width(p, W) for p in parts]
            return None if not ws or None in ws else max(ws)
    if e[:1] == ['~']:
        return width(e[1:], W)
    if e[:1] == ['('] and e[-1:] == [')']:
        return width(e[1:-1], W)
    if len(e) == 1 and lit_width(e[0]):
        return lit_width(e[0])
    if e and re.match(r'[A-Za-z_]\w*$', e[0]):
        if len(e) == 1:
            return W.get(e[0])
        if e[1] == '[' and e[-1] == ']':
            s = e[2:-1]
            if ':' in s:
                return rng_width(['['] + s + [']'])
            return 1
    return None

def bitmap(init, W):
    """LSB-first list of (term tokens, bit within term) for a concatenation, or None if a term has no width."""
    if not init or init[0] != '{' or init[-1] != '}':
        return None
    bits = []
    for term in reversed(split_top(init[1:-1])):
        w = width(term, W)
        if w is None:
            return None
        bits += [(term, k) for k in range(w)]
    return bits

checks = fails = 0
def check(ok, what):
    global checks, fails
    checks += 1
    if not ok:
        fails += 1
        print('FAIL ' + what)
    return ok

def analyse(defs):
    lw = 'MISTER_LW' in defs
    ocram = 'MISTER_OCRAM' in defs
    off = [d for d in defs if d in UPSTREAM]
    top = module(tokens(pp('sys/sys_top.v', defs)), 'sys_top')
    top0 = module(tokens(pp('sys/sys_top.v', off)), 'sys_top')
    D, D0 = decls(top), decls(top0)
    nets = [n for n in D if D0.get(n, (None,))[0] != D[n][0]]
    lwports = []
    for mod, src, path in (('osd', 'sys/osd.v', None), ('emu', 'Template.sv', None),
                           ('hps_io', 'sys/hps_io.sv', 'emu')):
        P = ports(module(tokens(pp(src, defs)), mod))
        P0 = ports(module(tokens(pp(src, off)), mod))
        changed = [p for p in P if P0.get(p) != P[p]]
        if not changed:
            continue
        host = top if path is None else module(tokens(pp('Template.sv', defs)), 'emu')
        for inst, _ in instances(host, mod):
            lwports += [('.'.join(x for x in (path, inst, p) if x)) for p in changed]
    return lw, ocram, top, D, nets, lwports

def write_nets(path, nets, lwports):
    with open(path, 'w') as f:
        f.write('// generated by tb/static.sh --nets: the LW nets and ports of this configuration\n')
        for n in nets:
            f.write('lw_net("%s", zc(dut.%s), $bits(dut.%s));\n' % (n, n, n))
        for p in lwports:
            f.write('lw_port("%s", zc(dut.%s), $bits(dut.%s));\n' % (p, p, p))

if args[:1] == ['--nets']:
    defs = [a[2:] for a in args[2:] if a.startswith('-D')]
    _, _, _, _, nets, lwports = analyse(defs)
    write_nets(args[1], nets, lwports)
    sys.exit(0)

for name, defs in CONFIGS:
    lw, ocram, top, D, nets, lwports = analyse(defs)
    print('-- %s: the GPI terms, the lines and the floor nets (%s)' % (name, ' '.join(defs) or 'no macro'))
    W = {}
    for n, (_, rng, _) in D.items():
        W[n] = rng_width(rng) if rng else 1
    for p, txt in ports(top).items():
        t = txt.split()
        W[p] = rng_width(t[t.index('['):t.index(']') + 1]) if '[' in t else 1
    inst = {m: instances(top, m) for m in ('hps_lw_bridge', 'lw_sys_window', 'hps_ocram_master')}
    fw, win = len(inst['hps_lw_bridge']) == 1, len(inst['lw_sys_window']) == 1
    oc = inst['hps_ocram_master']
    gp = bitmap(D.get('gp_in', (0, 0, None))[2], W)
    if check(gp is not None and len(gp) == 32, '%s: gp_in is not a 32-bit concatenation of sized terms' % name):
        terms = []
        for b, (net, mod, port) in sorted(GPI.items(), reverse=True):
            t = gp[b][0]
            terms.append(t == [net])
            conn = inst[mod][0][1] if len(inst[mod]) == 1 else {}
            if t == [net]:
                ok = W.get(net) == 1 and D.get(net, (0, 0, 0))[2] is None and conn.get(port) == [net] and \
                     not any(s[:1] == ['assign'] and net in s[1:s.index('=')] for s in statements(top) if '=' in s)
                check(ok, '%s: gp_in[%d] is %s, not a 1-bit net driven by %s.%s alone'
                      % (name, b, net, mod, port))
            else:
                check(len(t) == 1 and lit_value(t[0]) == 0, '%s: gp_in[%d] is %s, neither %s nor 0'
                      % (name, b, ' '.join(t), net))
        both = all(terms)
        check(both == any(terms) and both == fw == win == lw,
              "%s: gp_in[25] lw_present %s, gp_in[24] lw_idle %s, gp_in[22] lw_held %s, hps_lw_bridge %s, "
              "lw_sys_window %s, MISTER_LW %s" % (name, terms[0], terms[1], terms[2], fw, win, lw))
        t = gp[26][0]
        if ocram:
            check(t == ['ocram_present'], '%s: gp_in[26] is %s, not ocram_present' % (name, ' '.join(t)))
            conn = oc[0][1] if len(oc) == 1 else {}
            ok = W.get('ocram_present') == 1 and D.get('ocram_present', (0, 0, 0))[2] is None and \
                 conn.get('present') == ['ocram_present'] and \
                 not any(s[:1] == ['assign'] and 'ocram_present' in s[1:s.index('=')]
                         for s in statements(top) if '=' in s)
            check(ok, '%s: ocram_present is not a 1-bit net connected to hps_ocram_master.present alone' % name)
        else:
            check(len(t) == 1 and lit_value(t[0]) == 0, '%s: gp_in[26] is %s, not 0' % (name, ' '.join(t)))
        check(len(oc) == (1 if ocram else 0),
              '%s: %d hps_ocram_master instances, MISTER_OCRAM %s' % (name, len(oc), ocram))
        zero = all(lit_value(gp[b][0][0]) == 0 and len(gp[b][0]) == 1 for b in range(21, 28)
                   if b not in GPI and not (b == 26 and ocram))
        check(zero, '%s: gp_in[27], gp_in[23] or gp_in[21] is not constant 0, or gp_in[26] is neither' % name)
    irq = bitmap(D.get('f2h_irq', (0, 0, None))[2], W)
    if check(irq is not None and len(irq) <= 64, '%s: f2h_irq is not a concatenation of sized terms' % name):
        irq += [(["1'b0"], 0)] * (64 - len(irq))
        check([' '.join(t) for t, _ in irq[:2]] == ['HDMI_TX_VS', 'video_sync'],
              '%s: f2h_irq[1:0] is not upstream\'s' % name)
        conn = inst['lw_sys_window'][0][1] if win else {}
        conno = oc[0][1] if len(oc) == 1 else {}
        for b in range(2, 64):
            t, k = irq[b]
            if LINES_LO <= b < LINES_LO + LINES_W and lw:
                ok = len(t) == 1 and k == b - LINES_LO and conn.get(LINES_PORT) == t and W.get(t[0]) == LINES_W and \
                     D.get(t[0], (0, 0, 0))[2] is None and not any(s[:2] == ['assign', t[0]] for s in statements(top))
                check(ok, '%s: f2h_irq[%d] is bit %d of %s, not bit %d of a %d-bit net driven by lw_sys_window.%s alone'
                      % (name, b, k, ' '.join(t), b - LINES_LO, LINES_W, LINES_PORT))
            elif b in OCRAM_LINES and ocram:
                net, port, mac = OCRAM_LINES[b]
                ok = t == [net] and k == 0 and conno.get(port) == t and \
                     W.get(t[0]) == 1 and D.get(t[0], (0, 0, 0))[2] is None and \
                     not any(s[:2] == ['assign', t[0]] for s in statements(top))
                check(ok, '%s: f2h_irq[%d] is %s, not the net driven by hps_ocram_master.%s alone'
                      % (name, b, ' '.join(t), port))
            else:
                check(len(t) == 1 and lit_value(t[0]) == 0, '%s: f2h_irq[%d] is %s, not 0' % (name, b, ' '.join(t)))
    check(bool(nets) == (lw or ocram), '%s: %d floor nets for arm E' % (name, len(nets)))
    print('%s: %d floor nets (%s), %d floor ports (%s)'
          % (name, len(nets), ' '.join(nets), len(lwports), ' '.join(lwports)))
    write_nets(os.path.join(O, name + '.nets.vh'), nets, lwports)

# ---- The crossing structure: every crossing register in sys/lw_cdc.sv's cells, every source named ----
LWALL = ['MISTER_LW', 'MISTER_LW_PAD', 'MISTER_LW_EVT', 'MISTER_LW_SECTOR_SLOT=1', 'MISTER_LW_LANE', 'MISTER_LW_OSD',
         'MISTER_LW_DIAG', 'MISTER_OCRAM', 'MISTER_OCRAM_DIAG', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_SECTOR_SLOT=1',
         'MISTER_OCRAM_FIO', 'MISTER_LW_WORDS=2']
CDC = 'sys/lw_cdc.sv'
CELLREG = ('lws0_', 'lws1_', 'lwa0_', 'lwa1_', 'lwq_', 'lwsrc_', 'lwtg_')
CELLSYNC = {'lws0_q', 'lws1_q', 'lwa0_q', 'lwa1_q'}
SYNATTR = 'SYNCHRONIZER_IDENTIFICATION'
# The stock files' LW text holds no synchroniser: the list is empty
SYNC_ALLOW = {}
SDC = 'sys/lw_bridge.sdc'
SDCTXT = open(SDC).read() if os.path.exists(SDC) else ''
# the Gray buses: the list the SDC's set_max_skew loop walks
_gl = re.findall(r'^\s*foreach g \[list ([\w ]+)\] \{$', SDCTXT, re.M)
GRAYBUS = _gl[0].split() if len(_gl) == 1 else []
# Reads across clocks outside the cells, as (module, register, source); each must still be there. None is left.
XREAD_ALLOW = set()
# The input and inout ports on a block's second clock. Every other one is on the block's port clk, or on the one clock
# of a block that has no clk port.
PORTDOM = {'lw_sector': ('clk_sys', 'c_reset c_req c_lba hps_ack c_commit c_wide x_rd x_wr x_lba x_hps_ack'),
           'lw_evt': ('clk_sys', 'st ev lvl'),
           'lw_lane': ('clk_sys', 'l_busy l_wait l_dout'),
           'lw_osd': ('clk_sys', 'sel view'),
           # lw_words' role descriptors are the core's constants, read on clk; its read words are on clk_sys
           'lw_words': ('clk_sys', 'rd'),
           'hps_ocram_rx': ('clk_sys', 'sel view x_reset x_hps_ack x_req x_lba x_commit x_wide l_busy l_wait l_dout '
                                       'xm_hps_ack xm_rd xm_wr xm_lba xm_cnt w_tick'),
           'ocram_xing': ('clk_sys', 'o_go o_rest f_go f_code f_dat f_rest p_go p_dat p_rest rc_go rc_d mrc_go mrc_d '
                                     'q_rest x_en xm_en x_wide'),
           'lw_sys_window': ('clk_sys', 'lane_busy lane_wait lane_dout osd_sel osd_view hps_lw io_wide xsec_en '
                                        'xsec_ack xsec_wr xsec_dat xsec_adr xmnt_en xmnt_ack words_rd')}
# The presence bits, read on the window's clk as constants: each core-side piece ties its bit to 1, and an absent
# piece leaves it to the pull-down. Only these nets, each assigned exactly this select, are exempt; every other bit
# of hps_lw is on clk_sys and crosses through a cell.
PRESENCE = {'lw_sys_window': {'pres_pad': 'hps_lw [ 375 ]', 'pres_evt': 'hps_lw [ 376 ]',
                              'pres_sec': 'hps_lw [ 379 : 377 ]', 'pres_cmt': 'hps_lw [ 381 ]'}}

TOK2 = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|[A-Za-z_$][\w$]*|\d+\s*\'\s*[sS]?[bodhBODH]\s*[\w?]+|'
                  r'\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|===|!==|<<<|>>>|<=|>=|==|!=|<<|>>|&&|\|\||\S', re.S)
IDENT = re.compile(r'[A-Za-z_]\w*$')
KW = set('module endmodule input output inout wire reg logic integer genvar parameter localparam assign always '
         'begin end if else case casez casex endcase default for while repeat forever posedge negedge or initial '
         'function endfunction task endtask generate endgenerate automatic signed unsigned string real'.split())
OPENER = {'(': ')', '[': ']', '{': '}'}

def toks2(text):
    return [t for t in TOK2.findall(text) if not t.startswith('//') and not t.startswith('/*')]

def idents(ts):
    r, i = [], 0
    while i < len(ts):
        t = ts[i]
        if t == '.' and i + 1 < len(ts):
            i += 2; continue
        if IDENT.match(t) and t not in KW:
            r.append(t)
        i += 1
    return r

def skip_group(t, i):
    o, c, d = t[i], OPENER[t[i]], 0
    for j in range(i, len(t)):
        if t[j] == o: d += 1
        elif t[j] == c:
            d -= 1
            if d == 0: return j + 1
    raise ValueError('unbalanced %s' % o)

def stmt_end(t, i):
    k = t[i]
    if k == 'begin':
        d = 0
        for j in range(i, len(t)):
            if t[j] in ('begin', 'fork'): d += 1
            elif t[j] in ('end', 'join'):
                d -= 1
                if d == 0: return j + 1
    if k == 'if':
        j = stmt_end(t, skip_group(t, i + 1))
        return stmt_end(t, j + 1) if j < len(t) and t[j] == 'else' else j
    if k in ('case', 'casez', 'casex'):
        d = 0
        for j in range(i, len(t)):
            if t[j] in ('case', 'casez', 'casex'): d += 1
            elif t[j] == 'endcase':
                d -= 1
                if d == 0: return j + 1
    if k in ('for', 'while', 'repeat'):
        return stmt_end(t, skip_group(t, i + 1))
    d = 0
    for j in range(i, len(t)):
        if t[j] in OPENER: d += 1
        elif t[j] in (')', ']', '}'): d -= 1
        elif t[j] == ';' and d == 0: return j + 1
    raise ValueError('no end of statement at %s' % ' '.join(t[i:i + 8]))

def walk(t, i, j, cond, unc, out):
    """Every assignment in t[i:j]: (lhs tokens, rhs tokens, condition identifiers, unconditional)."""
    while i < j:
        k = t[i]
        if k == ';':
            i += 1
        elif k == 'begin':
            e = stmt_end(t, i)
            s = i + 3 if t[i + 1] == ':' else i + 1
            walk(t, s, e - 1, cond, unc, out); i = e
        elif k == 'if':
            pe = skip_group(t, i + 1)
            c = cond + idents(t[i + 2:pe - 1])
            e = stmt_end(t, pe)
            walk(t, pe, e, c, False, out)
            if e < j and t[e] == 'else':
                e2 = stmt_end(t, e + 1); walk(t, e + 1, e2, c, False, out); e = e2
            i = e
        elif k in ('case', 'casez', 'casex'):
            pe = skip_group(t, i + 1)
            c = cond + idents(t[i + 2:pe - 1])
            e, m = stmt_end(t, i), pe
            while t[m] != 'endcase':
                n, d = m, 0
                while not (t[n] == ':' and d == 0) and not (n == m + 1 and t[m] == 'default'):
                    d += t[n] in OPENER; d -= t[n] in (')', ']', '}'); n += 1
                n -= t[n] != ':'
                se = stmt_end(t, n + 1)
                walk(t, n + 1, se, c + idents(t[m:n]), False, out); m = se
            i = e
        elif k in ('for', 'while', 'repeat'):
            pe = skip_group(t, i + 1); e = stmt_end(t, pe)
            walk(t, pe, e, cond + idents(t[i + 2:pe - 1]), False, out); i = e
        else:
            e = stmt_end(t, i); s, d = t[i:e - 1], 0
            for n, x in enumerate(s):
                d += x in OPENER; d -= x in (')', ']', '}')
                if d == 0 and x in ('<=', '='):
                    out.append((s[:n], s[n + 1:], cond, unc)); break
            i = e

def lhs_names(lhs):
    """(target names, identifiers read in their selects) of an assignment's left-hand side."""
    names, reads, i = [], [], 0
    while i < len(lhs):
        t = lhs[i]
        if t == '[':
            e = skip_group(lhs, i); reads += idents(lhs[i + 1:e - 1]); i = e; continue
        if IDENT.match(t) and t not in KW: names.append(t)
        i += 1
    return names, reads

def conns_of(t, i):
    """{port: tokens} of the connection list whose '(' is t[i]."""
    e, r = skip_group(t, i), {}
    for part in split_top(t[i + 1:e - 1]):
        if len(part) >= 4 and part[0] == '.' and part[2] == '(':
            r[part[1]] = part[3:-1]
    return r, e

def parse_module(t):
    """A module's items: ports, regs, nets, memories, constants, clocked and combinational blocks, instances."""
    name, i = t[1], 2
    if t[i] == '#': i = skip_group(t, i + 1)
    pe = skip_group(t, i)
    M = {'name': name, 'ports': {}, 'regs': {}, 'mems': set(), 'consts': set(), 'comb': {}, 'combrhs': {},
         'blocks': [], 'insts': []}
    for part in split_top(t[i + 1:pe - 1]):
        if part:
            if part[0] in ('input', 'output', 'inout'): last = part[0]
            M['ports'][part[-1]] = last
    i, attr = pe + 1, []
    while i < len(t):
        k = t[i]
        if k == '(' and t[i + 1] == '*':
            j = i + 2
            while not (t[j] == '*' and t[j + 1] == ')'): j += 1
            attr = t[i + 2:j]; i = j + 2; continue
        if k in ('function', 'task'):
            j, h = t.index('end' + k, i), t[i + 1:t.index(';', i)]
            M['consts'].add(h[h.index('(') - 1] if '(' in h else [x for x in h if IDENT.match(x)][-1])
            i = j + 1; continue
        if k in ('generate', 'endgenerate', 'else', 'end'):
            i += 1; continue
        if k == 'begin':
            i += 3 if t[i + 1] == ':' else 1; continue
        if k == 'if':
            i = skip_group(t, i + 1); continue
        if k in ('parameter', 'localparam', 'genvar'):
            e = stmt_end(t, i)
            for part in split_top(t[i + 1:e - 1]):
                head = part[:part.index('=')] if '=' in part else part
                ns = [x for x in head if IDENT.match(x) and x not in KW]
                if ns: M['consts'].add(ns[-1])
            i = e; continue
        if k in ('wire', 'reg', 'logic', 'integer', 'string', 'real', 'tri'):
            e = stmt_end(t, i); s = t[i + 1:e - 1]; n = 0
            while n < len(s) and s[n] in ('signed', 'unsigned', 'wire', 'reg', 'logic'): n += 1
            if n < len(s) and s[n] == '[': n = skip_group(s, n)
            for part in split_top(s[n:]):
                if not part: continue
                nm = part[0]
                if len(part) > 1 and part[1] == '[': M['mems'].add(nm)
                elif k == 'wire' and '=' in part:
                    M['comb'][nm] = idents(part[part.index('=') + 1:])
                    M['combrhs'][nm] = ' '.join(part[part.index('=') + 1:])
                if k in ('reg', 'logic', 'integer'):
                    M['regs'][nm] = {'attr': attr, 'kind': k}
                elif k == 'wire' and nm not in M['comb']:
                    M['comb'].setdefault(nm, [])
            attr = []; i = e; continue
        if k == 'assign':
            e = stmt_end(t, i)
            for part in split_top(t[i + 1:e - 1]):
                q = part.index('=')
                ln, lr = lhs_names(part[:q])
                for nm in ln: M['comb'][nm] = M['comb'].get(nm, []) + idents(part[q + 1:]) + lr
            i = e; continue
        if k == 'always':
            pe = skip_group(t, i + 2); sens = t[i + 3:pe - 1]
            e = stmt_end(t, pe); out = []
            walk(t, pe, e, [], True, out)
            clk = None
            for edge in ('posedge', 'negedge'):
                if clk is None and edge in sens: clk = sens[sens.index(edge) + 1]
            if clk is None:
                rd = idents(t[pe:e])
                for lhs, _, _, _ in out:
                    for nm in lhs_names(lhs)[0]: M['comb'][nm] = M['comb'].get(nm, []) + rd
            else:
                M['blocks'].append((clk, out))
            i = e; continue
        if k == 'initial':
            i = stmt_end(t, i + 1); continue
        if IDENT.match(k) and k not in KW and i + 1 < len(t) and (t[i + 1] == '#' or
                                                                   (IDENT.match(t[i + 1]) and t[i + 2] == '(')):
            j, par = i + 1, {}
            if t[j] == '#':
                par, j = conns_of(t, j + 1)
            con, e = conns_of(t, j + 1)
            M['insts'].append((k, t[j], par, con))
            i = e + 1; continue
        i = stmt_end(t, i)
    return M

def modules_of(path, defs):
    t = toks2(pp(path, defs))
    r, i = {}, 0
    while i < len(t):
        if t[i] == 'module':
            j = t.index('endmodule', i)
            r[t[i + 1]] = parse_module(t[i:j])
            i = j
        i += 1
    return r

def attr_regs(t):
    """Names of the registers declared under a synchroniser attribute."""
    r = set()
    for i, x in enumerate(t):
        if x.startswith('"') and SYNATTR in x:
            j = i
            while not (t[j] == '*' and t[j + 1] == ')'): j += 1
            j += 2
            e = stmt_end(t, j); s = t[j + 1:e - 1]; n = 0
            if s and s[0] == '[': n = skip_group(s, 0)
            r |= {p[0] for p in split_top(s[n:]) if p}
    return r

def domains(M):
    """Register -> clocks of the blocks assigning it; net -> its drivers; and each cell output's clock."""
    reg = {}
    for clk, out in M['blocks']:
        for lhs, _, _, _ in out:
            for nm in lhs_names(lhs)[0]:
                if nm not in M['mems']: reg.setdefault(nm, set()).add(clk)
    cell = {}
    for mod, _, _, con in M['insts']:
        outs = {'lw_sync': [('q', 'clk')], 'lw_xfer': [('d_q', 'd_clk'), ('d_v', 'd_clk'), ('s_busy', 's_clk')],
                'lw_arst': [('q', 'clk')],
                'lw_fence': [('hen_s', 'clk_sys'), ('hgo_s', 'clk_sys'), ('open', 'clk'), ('owned', 'clk'),
                             ('idle', 'clk'), ('lvl', 'clk'), ('fall', 'clk')]}.get(mod, [])
        for o, c in outs:
            for nm in lhs_names(con.get(o, []))[0]: cell[nm] = ''.join(con.get(c, []))
    clocks = {c for c, _ in M['blocks']}
    deflt = 'clk' if 'clk' in M['ports'] else (sorted(clocks)[0] if len(clocks) == 1 else None)
    second = PORTDOM.get(M['name'], (None, ''))
    port = {p: (second[0] if p in second[1].split() else deflt) for p, d in M['ports'].items()
            if d in ('input', 'inout')}
    return reg, cell, port

def sources(M, reg, cell, port, n, seen=None):
    """(leaf, clock) pairs a read of n reaches through the module's nets; leaves of no known clock are left out."""
    seen = set() if seen is None else seen
    if n in seen or n in M['consts'] or n in M['mems']: return set()
    if PRESENCE.get(M['name'], {}).get(n, 0) == M['combrhs'].get(n) and len(M['comb'][n]) == 1: return set()
    seen.add(n)
    if n in reg: return {(n, c) for c in reg[n]}
    if n in cell: return {(n, cell[n])}
    if n in port: return {(n, port[n])} if port[n] else set()
    r = set()
    for m in M['comb'].get(n, []): r |= sources(M, reg, cell, port, m, seen)
    return r

def plain_ref(ts):
    """The names of a plain reference (a name, a select of one, or a concatenation of them), or None."""
    if ts[:1] == ['{'] and ts[-1:] == ['}']:
        terms = split_top(ts[1:-1])
    else:
        terms = [ts]
    r = []
    for term in terms:
        if not term or not IDENT.match(term[0]): return None
        if len(term) > 1 and (term[1] != '[' or skip_group(term, 1) != len(term)): return None
        r.append(term[0])
    return r

print('-- crossing structure: the cells hold every crossing register, and every source has its name')
lwfiles = sorted('sys/' + x for x in os.listdir('sys')
                 if re.match(r'(hps_lw_|lw_|hps_ocram_|ocram_)\w*\.s?v$', x))
stock = ['sys/sys_top.v', 'sys/hps_io.sv', 'sys/osd.v', 'sys/sysmem.sv']
check(CDC in lwfiles, '%s: no such file' % CDC)
# rule 1: cell register names and the synchroniser attribute
for f in sorted(os.listdir('sys')):
    p = 'sys/' + f
    if p == CDC or not re.search(r'\.(s?v|vh)$', f): continue
    bad = sorted({x for x in toks2(open(p, errors='replace').read()) if x.startswith(CELLREG)})
    check(not bad, '%s: declares or names a cell register outside %s: %s' % (p, CDC, ' '.join(bad)))
for p in lwfiles:
    a = attr_regs(toks2(pp(p, LWALL)))
    if p == CDC:
        check(a == CELLSYNC, '%s: the synchroniser attribute is on %s, not exactly %s' %
              (p, ' '.join(sorted(a)), ' '.join(sorted(CELLSYNC))))
    else:
        check(not a, '%s: a register with the synchroniser attribute outside the cells: %s' % (p, ' '.join(sorted(a))))
for p in stock:
    a = attr_regs(toks2(pp(p, LWALL))) - attr_regs(toks2(pp(p, [])))
    check(a == SYNC_ALLOW.get(p, set()), '%s: the LW text puts the synchroniser attribute on %s, the list says %s' %
          (p, ' '.join(sorted(a)) or 'nothing', ' '.join(sorted(SYNC_ALLOW.get(p, set()))) or 'nothing'))
mods = {}
for p in lwfiles:
    for n, M in modules_of(p, LWALL).items():
        M['file'] = p; mods[n] = M
for p in stock[:3]:
    for n, M in modules_of(p, LWALL).items():
        if n in ('sys_top', 'hps_io', 'osd'):
            M['file'] = p; mods[n] = M
xfer = mods.get('lw_xfer')
if check(xfer is not None, '%s: no lw_xfer' % CDC):
    q = [x for x in xfer['insts'] if x[0] == 'lw_qstat']
    if check(len(q) == 1, 'lw_xfer: %d lw_qstat instances, not one' % len(q)):
        reg, cell, port = domains(xfer)
        en = {s for n in idents(q[0][3].get('en', [])) for s, _ in sources(xfer, reg, cell, port, n)}
        en |= {n for n in idents(q[0][3].get('en', [])) if n in xfer['regs']}
        check(en and not any(s.startswith('lwsrc_') for s in en), 'lw_xfer: the capture enable comes from %s' %
              (' '.join(sorted(en)) or 'nothing'))
        d = plain_ref(q[0][3].get('d', []))
        check(d is not None and len(d) == 1 and d[0].startswith('lwsrc_') and d[0] in reg,
              'lw_xfer: the capture\'s D is %s, not a source hold register' % ' '.join(q[0][3].get('d', [])))
# rule 2: every lw_sync's D is a named source register of its own module; lw_qstat only in lw_xfer; lw_arst inputs
nsrc, nsync, nfence, fed = 0, 0, 0, set()
for n, M in sorted(mods.items()):
    reg, cell, port = domains(M)
    for mod, inst, par, con in M['insts']:
        where = '%s: %s %s' % (n, mod, inst)
        if mod == 'lw_qstat':
            check(n == 'lw_xfer', '%s: lw_qstat outside lw_xfer' % where)
        if mod == 'lw_arst':
            rx_ = r'(?:hps_rst_n|gp_out \[ (?:31|28|27|26) \]%s)' % ('|~ gp_out25' if n == 'ocram_xing' else '')
            check(re.fullmatch(rx_, ' '.join(con.get('rst_n', []))) is not None,
                  '%s: rst_n is %s, not hps_rst_n, gp_out[31], [28], [27] or [26]%s'
                  % (where, ' '.join(con.get('rst_n', [])), ', or ~gp_out25' if n == 'ocram_xing' else ''))
        if mod == 'lw_xfer':
            c = ''.join(con.get('s_clk', []))
            src = {s for x in ('s_go', 's_d') for m in idents(con.get(x, [])) for s in sources(M, reg, cell, port, m)}
            far = sorted('%s (%s)' % s for s in src if s[1] != c)
            check(not far, '%s: s_go and s_d read %s, not on s_clk %s' % (where, ' '.join(far), c))
        if mod == 'lw_fence':
            nfence += 1
            for side, ins in (('clk', ('hen', 'take', 'drain', 'fin')), ('clk_sys', ('rest',))):
                c = ''.join(con.get(side, []))
                src = {x for p_ in ins for m in idents(con.get(p_, [])) for x in sources(M, reg, cell, port, m)}
                far = sorted('%s (%s)' % x for x in src if x[1] != c)
                check(not far, '%s: the inputs on its %s side read %s, not on %s' % (where, side, ' '.join(far), c))
        if mod != 'lw_sync': continue
        nsync += 1
        d, dst = plain_ref(con.get('d', [])), ''.join(con.get('clk', []))
        if not check(d is not None, '%s: d is %s, not a plain reference' % (where, ' '.join(con.get('d', [])))):
            continue
        gray = ''.join(par.get('GRAY', ['0'])) not in ('0', "1'b0")
        for s in d:
            nsrc += 1; fed.add((n, s))
            # in the cells: a handshake's toggles, and the asynchronously set chain, whose rise has no clock
            chain = n == 'lw_arst' and s.startswith('lwa1_')
            okname = s.endswith('_lwx') or s.endswith('_lwgray') or chain or (n in ('lw_xfer', 'lw_fence') and
                                                                              s.startswith(('lwtg_', 'lwa1_')))
            check(okname, '%s: source %s is not named *_lwx or *_lwgray' % (where, s))
            check(s in M['regs'] and s in reg, '%s: source %s is not a register clocked in %s' % (where, s, n))
            check(chain or s not in reg or dst not in reg[s],
                  '%s: source %s is on the destination clock %s' % (where, s, dst))
            if s.endswith(('_lwx', '_lwgray')):
                check('preserve' in M['regs'].get(s, {}).get('attr', []),
                      '%s: source %s is declared without a preserve attribute' % (where, s))
            check(gray == s.endswith('_lwgray'), '%s: GRAY %d with source %s' % (where, gray, s))
for n, M in sorted(mods.items()):
    for r in M['regs']:
        if r.endswith(('_lwx', '_lwgray')):
            check((n, r) in fed, '%s: %s is named as a crossing source and feeds no lw_sync' % (n, r))
# rule 3: Gray sources, recomputed from their binary pointers in every cycle
for n, M in sorted(mods.items()):
    for r in sorted(x for x in M['regs'] if x.endswith('_lwgray')):
        bus = r[:-len('_lwgray')]
        check(bus in GRAYBUS, '%s: %s is not one of the Gray buses %s lists: %s' %
              (n, r, SDC, ' '.join(GRAYBUS)))
        asg = [(clk, rhs, unc) for clk, out in M['blocks'] for lhs, rhs, _, unc in out if lhs_names(lhs)[0] == [r]]
        asg += [(None, [], False)] * (r in M['comb'])
        ok = len(asg) == 1 and asg[0][2] and len(asg[0][1]) == 7 and IDENT.match(asg[0][1][0]) and \
             asg[0][1][1:] == ['^', '(', asg[0][1][0], '>>', '1', ')']
        check(ok, '%s: %s is not assigned once, unconditionally, as g <= b ^ (b >> 1): %s' %
              (n, r, ' / '.join(' '.join(a[1]) for a in asg) or 'never'))
check(GRAYBUS, '%s: no Gray-bus list (one line foreach g [list ...] {)' % SDC)
for bus in GRAYBUS:
    check(any(bus + '_lwgray' in M['regs'] for M in mods.values()),
          '%s: the Gray bus %s has no %s_lwgray register' % (SDC, bus, bus))
# every read across clocks goes through a cell: a clocked block reads nothing of another clock but a cell's output
seen_allow = set()
for n, M in sorted(mods.items()):
    if M['file'] == CDC or n in ('sys_top', 'hps_io', 'osd'): continue
    reg, cell, port = domains(M)
    for r, cs in sorted(reg.items()):
        check(len(cs) == 1, '%s: %s is assigned on %s' % (n, r, ' and '.join(sorted(cs))))
    found = set()
    for clk, out in M['blocks']:
        for lhs, rhs, cond, _ in out:
            names, sel = lhs_names(lhs)
            for m in idents(rhs) + cond + sel:
                for s, c in sources(M, reg, cell, port, m):
                    if c != clk:
                        for t in names: found.add((n, t, s, c, clk))
    for n_, t, s, c, clk in sorted(found):
        if (n_, t, s) in XREAD_ALLOW:
            seen_allow.add((n_, t, s)); continue
        check(False, '%s: %s on %s reads %s on %s with no cell between' % (n_, t, clk, s, c))
for a in sorted(XREAD_ALLOW - seen_allow):
    check(False, '%s: the listed read of %s by %s is gone; take it off the list' % (a[0], a[2], a[1]))
for n, nets in sorted(PRESENCE.items()):
    for net, sel in sorted(nets.items()):
        got = mods[n]['combrhs'].get(net) if n in mods and len(mods[n]['comb'].get(net, [])) == 1 else None
        check(got == sel, '%s: the presence net %s is %s, not %s' % (n, net, got or 'gone', sel))
# the consumer's split: ocram_xing holds every cell of hps_ocram_rx and is its one module on two clocks; each other
# module is on one clock, and hps_ocram_rx, which holds no logic, connects each input of each piece to a net of the
# piece's own clock (a port of that clock, an output of a piece on it, an ocram_xing output of that side, a constant)
RXFILES = {'sys/hps_ocram_rx.sv'} | {'sys/ocram_%s.sv' % x for x in ('xing', 'ring_rd', 'bind', 'mnt_wr', 'osd_wr',
                                                                     'blk_req')}
XCELL = {'lw_sync', 'lw_xfer', 'lw_fence', 'lw_arst', 'lw_qstat'}
RXMODS = sorted(n for n, M in mods.items() if M['file'] in RXFILES)
check(set(f for f in RXFILES if os.path.exists(f)) == RXFILES and 'ocram_xing' in RXMODS and 'hps_ocram_rx' in RXMODS,
      'hps_ocram_rx: its pieces are not all there: %s' % ' '.join(RXMODS))
# the clk_sys side of ocram_xing's ports (inputs from PORTDOM) and of hps_ocram_rx's outputs
XSYS = set(PORTDOM['ocram_xing'][1].split()) | set('hen_s frz bind_s w_d w_wr w_k o_v o_head s_v s_head f_v f_head '
                                                    'rc_busy mrc_busy'.split())
RXSYS_OUT = set('we addr dbyte x_en x_ack x_wr x_dat x_adr xm_en xm_ack l_own l_hold l_sel l_strobe l_din'.split())
def one_clock(n):
    cs = {c for c, _ in mods[n]['blocks']}
    return cs.pop() if len(cs) == 1 else None
for n in RXMODS:
    M = mods[n]
    cs = {c for c, _ in M['blocks']}
    cells = sorted(i_ for m_, i_, _, _ in M['insts'] if m_ in XCELL)
    if n == 'ocram_xing':
        check(cs == {'clk', 'clk_sys'} and 'clk' in M['ports'] and 'clk_sys' in M['ports'],
              'ocram_xing: its blocks are on %s, not clk and clk_sys' % ' '.join(sorted(cs)))
        check(sorted(m_ for m_, _, _, _ in M['insts'] if m_ in XCELL).count('lw_fence') == 1,
              'ocram_xing: not one lw_fence')
        # 3.1.17: the DIAG freeze is the q of the one lw_arst on ~gp_out25, on clk_sys; nothing else drives frz
        fa = [(i_, con) for m_, i_, _, con in M['insts'] if m_ == 'lw_arst']
        check(len(fa) == 1 and ' '.join(fa[0][1].get('rst_n', [])) == '~ gp_out25' and
              fa[0][1].get('q') == ['frz'] and fa[0][1].get('clk') == ['clk_sys'],
              'ocram_xing: the DIAG freeze is not one lw_arst on ~gp_out25, clk_sys, q frz')
        xt = ' '.join(toks2(pp('sys/ocram_xing.sv', LWALL)))
        check(not re.search(r'\bfrz\b(?: \[[^]]*\])? (?:<=|=)', xt) and 'frz_lwx' not in xt and
              'gp_out25' in xt and len(re.findall(r'\bgp_out25\b', xt)) == 2,
              'ocram_xing: frz assigned, a frz_lwx register, or gp_out25 read beside its lw_arst')
        continue
    check(not cells, '%s: crossing cells outside ocram_xing: %s' % (n, ' '.join(cells)))
    if n == 'hps_ocram_rx':
        check(not cs, 'hps_ocram_rx: a clocked block of its own on %s' % ' '.join(sorted(cs)))
        continue
    check(len(cs) == 1 and cs <= set(M['ports']), '%s: on clocks %s, not one clock port' % (n, ' '.join(sorted(cs))))
    for m_, i_, _, con in M['insts']:
        if m_ in mods and mods[m_]['file'] in RXFILES:
            c_ = one_clock(m_)
            check(c_ is not None and con.get(c_) == [one_clock(n)],
                  '%s: %s %s is clocked by %s, not by %s' % (n, m_, i_, ' '.join(con.get(c_ or '', [])), one_clock(n)))
W_ = mods.get('hps_ocram_rx')
if W_ is not None:
    wsys = set(PORTDOM['hps_ocram_rx'][1].split()) | RXSYS_OUT
    dom = {p_: ('clk_sys' if p_ in wsys else 'clk') for p_ in W_['ports'] if p_ not in ('clk', 'clk_sys')}
    drv, pins = {}, []
    for m_, i_, _, con in W_['insts']:
        if m_ not in mods: continue
        if m_ == 'ocram_xing':
            pd = lambda p_: 'clk_sys' if p_ in XSYS else 'clk'
            check(con.get('clk') == ['clk'] and con.get('clk_sys') == ['clk_sys'],
                  'hps_ocram_rx: ocram_xing %s is not on clk and clk_sys' % i_)
        else:
            c_ = one_clock(m_)
            cn = con.get(c_ or '', [])
            check(cn in (['clk'], ['clk_sys']), 'hps_ocram_rx: %s %s is clocked by %s' % (m_, i_, ' '.join(cn)))
            pd = (lambda d_: (lambda p_: d_))(cn[0] if cn else None)
        for p_, ts in con.items():
            if p_ in ('clk', 'clk_sys') or p_ == one_clock(m_): continue
            d_ = pd(p_)
            if mods[m_]['ports'].get(p_) == 'output':
                for nm in lhs_names(ts)[0]: drv.setdefault(nm, set()).add((d_, '%s.%s' % (i_, p_)))
            else:
                pins.append((i_, p_, d_, idents(ts)))
    for nm, ds in sorted(drv.items()):
        check(len({d for d, _ in ds}) == 1 and (nm not in dom or dom[nm] == next(iter(ds))[0]),
              'hps_ocram_rx: %s is driven on %s (%s) and is a port on %s' %
              (nm, ' '.join(sorted({d for d, _ in ds})), ' '.join(sorted(w for _, w in ds)), dom.get(nm, '-')))
    for i_, p_, d_, ns in pins:
        for nm in ns:
            if nm in W_['consts'] or nm in W_['mems']: continue
            got = {d for d, _ in drv[nm]} if nm in drv else ({dom[nm]} if nm in dom else
                  (set() if nm in W_['comb'] and not W_['comb'][nm] else {'?'}))
            check(got <= {d_}, 'hps_ocram_rx: %s.%s on %s reads %s on %s' % (i_, p_, d_, nm, ' '.join(sorted(got))))
print('crossing structure: %d lw_sync instances, %d source registers, %d enable links, %d listed reads across '
      'clocks' % (nsync, nsrc, nfence, len(seen_allow)))
check(nfence == 4, 'enable links: %d lw_fence instances, not one each in lw_sector, lw_osd, lw_lane and '
      'ocram_xing' % nfence)

# ---- The firewall's two GPI outputs: present is the constant 1, idle a clk register ----
print('-- hps_lw_bridge: present is the constant 1 and idle the register idle_q')
fwt = tokens(pp('sys/hps_lw_bridge.sv', ['MISTER_LW']))
fwm, rbm = module(fwt, 'hps_lw_bridge'), module(fwt, 'lw_axi_regbus')
FWM = modules_of('sys/hps_lw_bridge.sv', ['MISTER_LW'])
def assigns(body, net):
    return [st[st.index('=') + 1:] for st in statements(body)
            if st[:1] == ['assign'] and '=' in st and st[1:st.index('=')] == [net]]
check(ports(fwm).get('present', '').split()[:2] == ['output', 'wire'], 'hps_lw_bridge: present is not an output wire')
check(assigns(fwm, 'present') == [["1'b1"]], 'hps_lw_bridge: present is %s, not the constant 1 alone'
      % assigns(fwm, 'present'))
check(not any('present' in idents(sum(con.values(), [])) for _, _, _, con in FWM['hps_lw_bridge']['insts']),
      'hps_lw_bridge: present is connected to an instance')
check([c.get('idle') for _, c in instances(fwm, 'lw_axi_regbus')] == [['idle']] and not assigns(fwm, 'idle'),
      'hps_lw_bridge: idle is not lw_axi_regbus.idle alone')
check(assigns(rbm, 'idle') == [['idle_q']], 'lw_axi_regbus: idle is %s, not idle_q' % assigns(rbm, 'idle'))
RB = FWM['lw_axi_regbus']
idq = [clk for clk, out in RB['blocks'] if any('idle_q' in lhs_names(lhs)[0] for lhs, _, _, _ in out)]
check('idle_q' in RB['regs'] and idq == ['clk'] and 'idle_q' not in RB['comb'],
      'lw_axi_regbus: idle_q is not a register assigned only on posedge clk (blocks on %s)' % idq)

# ---- The OCRAM floor's top-level outputs: present is the constant 1, line and mark_line clk registers ----
print('-- hps_ocram_master: present is the constant 1, line and mark_line clk registers')
OMTOK = module(tokens(pp('sys/hps_ocram_master.sv', OCMACS)), 'hps_ocram_master')
OM = modules_of('sys/hps_ocram_master.sv', OCMACS)['hps_ocram_master']
check(ports(OMTOK).get('present', '').split()[:2] == ['output', 'wire'],
      'hps_ocram_master: present is not an output wire')
check(assigns(OMTOK, 'present') == [["1'b1"]], 'hps_ocram_master: present is %s, not the constant 1 alone'
      % assigns(OMTOK, 'present'))
check(not any('present' in idents(sum(con.values(), [])) for _, _, _, con in OM['insts']),
      'hps_ocram_master: present is connected to an instance')
for _, ln, _ in sorted(OCRAM_LINES.values()):
    check(ports(OMTOK).get(ln, '') == 'output reg ' + ln, 'hps_ocram_master: %s is not an output reg' % ln)
    check(assigns(OMTOK, ln) == [], 'hps_ocram_master: %s has a continuous assignment' % ln)
    lq = [clk for clk, out in OM['blocks'] for lhs, _, _, _ in out if lhs_names(lhs)[0] == [ln]]
    check(lq == ['clk'] and ln not in OM['comb'],
          'hps_ocram_master: %s is not a register assigned once on posedge clk (blocks on %s)' % (ln, lq))

# ---- hps_ocram_*: every address is {16'hFFFF, off}; off a control localparam, an EVT word or a consumer's
# ---- ring word from a localparam base and a masked index ----
print('-- hps_ocram_master.sv, its layers and hps_ocram_rx.sv: the constant upper address half, every offset bounded')
OCFILES = ['sys/hps_ocram_master.sv', 'sys/ocram_axi.sv', 'sys/ocram_arb.sv', 'sys/ocram_evt_wr.sv']
OTXT = ' '.join(' '.join(tokens(pp(f_, OCMACS))) for f_ in OCFILES)
OSTXT = ' '.join(' '.join(tokens(pp(f_, OCMACS_SEC))) for f_ in OCFILES)
RXTFILES = ['sys/hps_ocram_rx.sv', 'sys/ocram_ring_rd.sv', 'sys/ocram_xing.sv', 'sys/ocram_bind.sv',
            'sys/ocram_mnt_wr.sv', 'sys/ocram_osd_wr.sv', 'sys/ocram_blk_req.sv']
ODTXT = ' '.join(' '.join(tokens(pp(f_, OCMACS_SEC))) for f_ in RXTFILES)
ALLT = OTXT + ' ' + OSTXT + ' ' + ODTXT
CTRL = {'H_HELLO': 0x00, 'H_BIND': 0x04, 'H_LINE': 0x08, 'H_SECTOR': 0x0c, 'H_IDX0': 0x10, 'H_IDX1': 0x14,
        'H_IDX2': 0x18, 'H_IDX3': 0x1c, 'H_IDX4': 0x20, 'H_MARK1': 0x34, 'C_HELLO': 0x80, 'C_VERSION': 0x84,
        'C_CAPS': 0x88, 'C_STATE': 0x8c, 'C_IDX0': 0x90, 'C_IDX1': 0x94, 'C_IDX2': 0x98, 'C_IDX3': 0x9c,
        'C_IDX4': 0xa0, 'C_BIND': 0xa4, 'C_RING0': 0xb0, 'C_RING1': 0xb4, 'C_RING2': 0xb8, 'C_RING3': 0xbc,
        'C_RING4': 0xc0, 'C_K0': 0xd0, 'C_K1': 0xd4, 'C_K2': 0xd8, 'C_K4': 0xe0, 'C_K5': 0xe4, 'C_K8': 0xf0,
        'C_K9': 0xf4, 'C_K10': 0xf8, 'C_K11': 0xfc}
LITS = dict(re.findall(r"localparam \[ 15 : 0 \] (\w+) = 16'h([0-9A-Fa-f]+) ;", ALLT))
for n_, v_ in sorted(CTRL.items()):
    vs_ = set(int(x, 16) for x in re.findall(r"localparam \[ 15 : 0 \] %s = 16'h([0-9A-Fa-f]+) ;" % n_, ALLT))
    check(vs_ == {v_} and v_ < 0x100, 'hps_ocram_*: %s is not 16''h%02X below 0x100 in every declaration' % (n_, v_))
for b_, w_, bv, wv in (('EVT_BASE', 'EVT_WORDS', 0x4000, 2048), ('TS_BASE', 'TS_WORDS', 0x7000, 8192),
                       ('OSD_BASE', 'OSD_WORDS', 0x2000, 2048), ('SEC_BASE', 'SEC_WORDS', 0x7000, 8192),
                       ('MNT_BASE', 'MNT_WORDS', 0x6000, 1024)):
    ews_ = set(int(x) for x in re.findall(r"localparam \[ 15 : 0 \] %s = 16'd(\d+) ;" % w_, ALLT))
    bvs_ = set(int(x, 16) for x in re.findall(r"localparam \[ 15 : 0 \] %s = 16'h([0-9A-Fa-f]+) ;" % b_, ALLT))
    ew = ews_.pop() if len(ews_) == 1 else -1
    check(bvs_ == {bv} and ew == wv,
          'hps_ocram_*: %s/%s are not 16''h%04X/%d' % (b_, w_, bv, wv))
    check(ew > 0 and bv + 4 * ew <= 0xF000,
          'hps_ocram_*: %s + 4*%s (%s) is not below 0xF000' % (b_, w_, bv + 4 * ew if ew > 0 else '?'))
# the download ring: 2^FIO_RING words at 0x1000, or 8,192 at 0x7000, the geometry guard holding FIO_RING to 2-10 or
# 13: 0x1000 + 4 * 1024 and 0x7000 + 4 * 8192 are each at most 0xF000
check(re.search(r"localparam \[ 15 : 0 \] FIO_BASE = \( FIO_RING = = 32'd13 \) \? 16'h7000 : 16'h1000 ;", ODTXT) and
      re.search(r"localparam \[ 15 : 0 \] FIO_WORDS = 16'd1 < < FIO_RING \[ 3 : 0 \] ;", ODTXT) and
      re.search(r"FIO_RING > = 2 & & FIO_RING < = 10 \) \| \| FIO_RING = = 13 \) \) \) begin : g_fio_geometry",
                ODTXT),
      'hps_ocram_rx: FIO_BASE/FIO_WORDS are not 0x1000 or 0x7000 and 2^FIO_RING under the 2-10-or-13 guard')
# 3.1.15: a mount block's words, (cnt + 1) << (BLKSZ + 5) at 19 bits, written once in each of ring_rd (mwn), rx
# (mwn) and blk_req (mwords) with a 6-bit count, and MW_0 the same shift of 1
print('-- hps_ocram_rx: the block-word formulas, W_TAB and AV_MASK by ring id, the master\'s ring descriptors')
BW_ = r"\( \{ 13'd0 , CNT \} \+ 19'd1 \) < < \( \{ 1'b0 , BLKSZ \} \+ 4'd5 \) ;"
for f_, lhs_, cnt_ in (('sys/ocram_ring_rd.sv', r"w =", 'cnt'),
                       ('sys/hps_ocram_rx.sv', r"wire \[ 18 : 0 \] mwn =", 'k2 ? m_cnt [ 11 : 6 ] : m_cnt [ 5 : 0 ]'),
                       ('sys/ocram_blk_req.sv', r"mwords =", 'cnt')):
    t_ = ' '.join(tokens(pp(f_, OCMACS_SEC)))
    ops_ = re.findall(r"\{ 13'd0 , ([^{}]*?) \}", t_)
    n_ = re.sub(r"\{ 13'd0 , [^{}]*? \}", "{ 13'd0 , CNT }", t_)
    check(ops_ == [cnt_] and len(re.findall(r"(?:^| )%s %s" % (lhs_, BW_), n_)) == 1 and
          len(re.findall(BW_[:-2], n_)) == 1,
          '%s: the block words are not one %s (cnt + 1) << (BLKSZ + 5) of the 6-bit count %s' % (f_, lhs_, cnt_))
check(re.search(r"function automatic \[ 10 : 0 \] mwn \( input \[ 5 : 0 \] cnt \) ; reg \[ 18 : 0 \] w ;", ODTXT) and
      re.search(r"function automatic \[ 18 : 0 \] mwords \( input \[ 5 : 0 \] cnt \) ;", ODTXT),
      'ocram_ring_rd / ocram_blk_req: the block-word functions are not a 6-bit count into 19 bits')
check(len(re.findall(r"localparam \[ 18 : 0 \] MW_0 = 19'd1 < < \( \{ 1'b0 , BLKSZ \} \+ 4'd5 \) ;", ODTXT)) == 1,
      'ocram_ring_rd: MW_0 is not 19\'d1 << (BLKSZ + 5)')
# the ring ids, the size table and the avail masks, by ring id {3 mount, 2 download, 1 SECTOR, 0 OSD}
RGID = {'OSD': 0, 'SEC': 1, 'FIO': 2, 'MNT': 3}
rg_ = re.findall(r"\bRG_(\w+) = 2'd(\d)", ODTXT)
check(rg_ and all(RGID.get(a_) == int(b_) for a_, b_ in rg_) and {a_ for a_, _ in rg_} == set(RGID),
      'hps_ocram_rx: the ring ids are not OSD 0, SEC 1, FIO 2, MNT 3 in every declaration: %s' % rg_)
ORD_ = sorted(RGID, key=RGID.get, reverse=True)
WT_ = ' , '.join(x + '_WORDS' for x in ORD_)
check(len(re.findall(r"localparam \[ 63 : 0 \] W_TAB = \{ %s \} ;" % WT_, ODTXT)) == 1 and
      len(re.findall(r"\bW_TAB = ", ODTXT)) == 1,
      'ocram_ring_rd: W_TAB is not {MNT_WORDS, FIO_WORDS, SEC_WORDS, OSD_WORDS}')
# each avail width holds head - tail up to twice the ring's largest size: 2 * words - 1 (the download ring's largest
# is 8,192, FIO_RING 13)
WMAX = {'OSD': 2048, 'SEC': 8192, 'FIO': 8192, 'MNT': 1024}
avm_ = re.findall(r"localparam \[ 63 : 0 \] AV_MASK = \{ 16'h(\w+) , 16'h(\w+) , 16'h(\w+) , 16'h(\w+) \} ;", ODTXT)
check(len(avm_) == 1 and [int(x, 16) for x in avm_[0]] == [2 * WMAX[x] - 1 for x in ORD_] and
      len(re.findall(r"\bAV_MASK = ", ODTXT)) == 1,
      'ocram_ring_rd: AV_MASK is not {16\'h%s} (2 * words - 1, by ring id)'
      % ', 16\'h'.join('%04X' % (2 * WMAX[x] - 1) for x in ORD_))
# the master's descriptors {.., log2 words, 0, base / 4} agree with the consumer's bases and sizes
for d_, w_, b_ in (('C_RING2_OSD', 2048, 0x2000), ('C_RING4_SEC', 8192, 0x7000), ('C_RING0_MNT', 1024, 0x6000)):
    m_ = re.findall(r"localparam \[ 31 : 0 \] %s = \{ 5'd\d+ , 5'd\d+ , 4'd(\d+) , 4'd0 , 14'h(\w+) \} ;" % d_, OSTXT)
    check(len(m_) == 1 and 1 << int(m_[0][0]) == w_ and int(m_[0][1], 16) * 4 == b_,
          'hps_ocram_master: %s is not %d words at 0x%04X' % (d_, w_, b_))
check(re.search(r"localparam \[ 13 : 0 \] FIO_OFF = \( FIO_RING = = 32'd13 \) \? 14'h1C00 : 14'h0400 ;", OSTXT) and
      re.search(r"localparam \[ 31 : 0 \] C_RING1_FIO = \{ 5'd5 , 5'd5 , FIO_RING \[ 3 : 0 \] , 4'd0 , FIO_OFF \} ;",
                OSTXT),
      'hps_ocram_master: FIO_OFF is not FIO_BASE / 4 (0x7000 or 0x1000), or C_RING1_FIO not 2^FIO_RING words there')
# the DE25 build (MISTER_DE25): the same files, the mailbox's base 0x0 behind sys/de25/de25_f2h_ocram.sv
O25TXT = ' '.join(' '.join(tokens(pp(f_, OCMACS + ['MISTER_DE25']))) for f_ in OCFILES)
O25STXT = ' '.join(' '.join(tokens(pp(f_, OCMACS_SEC + ['MISTER_DE25']))) for f_ in OCFILES)
for OT_, OWHO, HI_ in ((OTXT, 'DIAG', 'FFFF'), (OSTXT, 'SECTOR', 'FFFF'), (O25TXT, 'DE25 DIAG', '0000'),
                       (O25STXT, 'DE25 SECTOR', '0000')):
    for r_ in ('araddr', 'awaddr'):
        check(len(re.findall(r"assign %s = \{ 16'h%s , off_q \} ;" % (r_, HI_), OT_)) == 1 and
              len(re.findall(r"\b%s = " % r_, OT_)) == 1,
              'hps_ocram_master (%s): ' % OWHO + '%s is not one {16''h%s, off_q} assignment' % (r_, HI_))
    check(re.findall(r"off_q < = (\w+) ;", OT_) == ['t_off'],
          'hps_ocram_master (%s): ' % OWHO + 'off_q has another source than t_off: %s' % re.findall(r"off_q < = (\w+) ;", OT_))
    # ocram_arb: t_off is its idle default or one port's own offset
    TSRC = re.findall(r"(?<![A-Za-z0-9_.])t_off = ([^;]*) ;", OT_)
    check(TSRC and set(TSRC) <= {"16'h0000", 'off [ 16 * i + : 16 ]'},
          'hps_ocram_master (%s): ' % OWHO + 'ocram_arb\'s t_off is not its ports\' offsets: %s' % TSRC)
    # the master's ports: each offset a control localparam, a table of them, a consumer's or the writer's
    PORTS_ = re.findall(r"\. off \( \{ ([^}]*) \} \)", OT_)
    PSRC = [x.strip() for x in PORTS_[0].split(',')] if len(PORTS_) == 1 else []
    check(PSRC and set(PSRC) <= set(CTRL) | {'c0_off', 'c1_off', 'w_off', 'poll_off', 'hj_off ( hj_k )'},
          'hps_ocram_master (%s): ' % OWHO + 'an arbiter port\'s offset that is not a control localparam, a table, a '
          'consumer\'s or the writer\'s: %s' % ' / '.join(PSRC or PORTS_))
    check(set(re.findall(r"poll_off = (\w+) ;", OT_)) <= set(CTRL) and re.findall(r"poll_off = (\w+) ;", OT_),
          'hps_ocram_master (%s): ' % OWHO + 'poll_off is not a table of control localparams')
    # the writer: its off is C_IDX3 or evt_off, connected to w_off alone
    WOFF_ = re.findall(r"assign off = ([^;]*) ;", OT_)
    check(len(WOFF_) == 1 and set(re.findall(r"\w+", WOFF_[0])) <= {'rec_go', 'last_q', 'C_IDX3', 'evt_off'} and
          len(re.findall(r"\. off \( w_off \)", OT_)) == 1 and not re.search(r"(?<![A-Za-z0-9_.])w_off = ", OT_),
          'hps_ocram_master (%s): ' % OWHO + 'ocram_evt_wr\'s off is not C_IDX3 or evt_off into w_off: %s' % WOFF_)
    check(set(re.findall(r"hj_off = (\w+) ;", OT_)) <= set(CTRL),
          'hps_ocram_master (%s): ' % OWHO + 'hj_off returns a value that is not a control localparam')
    check(len(re.findall(r"wire \[ 15 : 0 \] evt_off = EVT_BASE \+ \( \( evt_index & \( EVT_WORDS - 1 \) \) < < 2 \) ;", OT_)) == 1
          and len(re.findall(r"evt_off = ", OT_)) == 1,
          'hps_ocram_master (%s): ' % OWHO + 'evt_off is not one EVT_BASE + ((index & (EVT_WORDS-1)) << 2) assignment')
    check(len(re.findall(r"wire \[ 15 : 0 \] evt_index = head_q \+ \{ (?:10|5)'d0 , rec_k \} ;", OT_)) == 1,
          'hps_ocram_master (%s): ' % OWHO + 'evt_index is not head_q + rec_k')
# The consumers' own offsets: a control localparam or a ring word, hdr_off/pay1_off/pay2_off, each one
# base + ((index & (words - 1)) << 2) of a localparam base and the ring's size.
def consumer_offsets(text, who):
    # one name, or one entry (16 bits at a ring id) of a table: a 64-bit concatenation of four names
    asg = re.findall(r"req_off < = (\w+) (\[ \{ \w+ , 4'd0 \} \+ : 16 \] )?;", text)
    check(len(asg) == len(re.findall(r"req_off < = ", text)),
          '%s: a req_off assignment that is not one name or one table entry' % who)
    named = set(re.findall(r"wire \[ 15 : 0 \] (\w+) = [A-Za-z_]\w* \+ \( \( \w+ & \( \w+ - 1 \) \) < < 2 \) ;",
                           text))
    src = set(n_ for n_, t_ in asg if not t_)
    for tab in sorted(set(n_ for n_, t_ in asg if t_)):
        d_ = re.findall(r"(?:localparam|wire) \[ 63 : 0 \] %s = \{ (\w+) , (\w+) , (\w+) , (\w+) \} ;" % tab, text)
        check(len(d_) == 1, '%s: the offset table %s is not one concatenation of four names' % (who, tab))
        src |= set(d_[0]) if len(d_) == 1 else {tab}
    check(src and src <= set(CTRL) | named,
          '%s: an offset that is not a control localparam or a ring word: %s' % (who, ' '.join(sorted(src))))
    check(len(re.findall(r"assign c_off = req_off ;", text)) == 1, '%s: c_off is not req_off alone' % who)
    return named
def ring_wires(text, base, words, who):
    got = set(re.findall(r"wire \[ 15 : 0 \] (\w+) = %s \+ \( \( \w+ & \( %s - 1 \) \) < < 2 \) ;"
                         % (base, words), text))
    check(got, '%s: no %s + ((index & (%s - 1)) << 2) ring word' % (who, base, words))
    return got
rx_named = consumer_offsets(ODTXT, 'hps_ocram_rx')
rx_rings = ring_wires(ODTXT, 'OSD_BASE', 'OSD_WORDS', 'hps_ocram_rx') | \
           ring_wires(ODTXT, 'SEC_BASE', 'SEC_WORDS', 'hps_ocram_rx') | \
           ring_wires(ODTXT, 'FIO_BASE', 'FIO_WORDS', 'hps_ocram_rx') | \
           ring_wires(ODTXT, 'MNT_BASE', 'MNT_WORDS', 'hps_ocram_rx')
check(rx_named == rx_rings, 'hps_ocram_rx: an offset wire is not an OSD, SEC, FIO or MNT_BASE ring word: %s'
      % (rx_named ^ rx_rings))
ts_named = consumer_offsets(OTXT, 'hps_ocram_tsink') - {'evt_off'}
check(ts_named == ring_wires(OTXT, 'TS_BASE', 'TS_WORDS', 'hps_ocram_tsink'),
      'hps_ocram_tsink: an offset wire is not a TS_BASE ring word: %s' % (ts_named ^
      ring_wires(OTXT, 'TS_BASE', 'TS_WORDS', 'hps_ocram_tsink')))
# the generate-time guards: a span above 0xF000 or a control constant above 0xFF stops elaboration
for pat, who in ((r"OSD_BASE \+ OSD_WORDS \* 4 > 16'hF000", 'hps_ocram_rx'),
                 (r"SEC_BASE \+ SEC_WORDS \* 4 > 16'hF000", 'hps_ocram_rx'),
                 (r"FIO_BASE \+ FIO_WORDS \* 4 > 16'hF000", 'hps_ocram_rx'),
                 (r"MNT_BASE \+ MNT_WORDS \* 4 > 16'hF000", 'hps_ocram_rx'),
                 (r"H_IDX0 > = 16'h0100", 'hps_ocram_rx'),
                 (r"C_IDX0 > = 16'h0100", 'hps_ocram_rx'),
                 (r"C_K11 > = 16'h0100", 'hps_ocram_master'),
                 (r"H_IDX1 > = 16'h0100", 'hps_ocram_rx'),
                 (r"C_IDX1 > = 16'h0100", 'hps_ocram_rx'),
                 (r"H_IDX2 > = 16'h0100", 'hps_ocram_rx'),
                 (r"C_IDX2 > = 16'h0100", 'hps_ocram_rx'),
                 (r"H_SECTOR > = 16'h0100", 'hps_ocram_master'),
                 (r"H_MARK1 > = 16'h0100", 'hps_ocram_master'),
                 (r"TS_BASE \+ TS_WORDS \* 4 > 16'hF000", 'hps_ocram_tsink'),
                 (r"H_IDX4 > = 16'h0100", 'hps_ocram_tsink'),
                 (r"C_IDX4 > = 16'h0100", 'hps_ocram_tsink'),
                 (r"EVT_BASE \+ EVT_WORDS \* 4 > 16'hF000", 'hps_ocram_master')):
    check(re.search(pat, ALLT) is not None, '%s: no generate-time guard %s' % (who, pat))

# ---- The directory's lines: one ordinal per entry, each driving its own bit of lines ----
print('-- lw_sys_window: each LINE word an entry\'s own ordinal, and the same localparam picks its bit of lines')
wtxt = ' '.join(toks2(pp('sys/lw_sys_window.sv', LWALL)))
def lp(suffix, width):
    r = {}
    for m in re.finditer(r"localparam \[ %d : 0 \] (\w+)_%s = %d'd(\d+) ;" % (width - 1, suffix, width), wtxt):
        r[m.group(1)] = int(m.group(2))
    return r
KINDS, ORDS = lp('KIND', 16), lp('LINE', 8)
# The one kind with no LINE localparam: WORDS (kind 6) never signals (reads and stores only, no CAUSE), so its one
# ent() call passes literal zeros for CAUSE, LINE, CAUSE_BITS and the kind word, and no line or PENDING term names it
NOLINE = {'WRD': 6}
for b, k in sorted(NOLINE.items()):
    check(KINDS.get(b) == k and b not in ORDS and
          len(re.findall(r"\bent \( \w+ , %s_KIND , " % b, wtxt)) == 1 and
          len(re.findall(r"\bent \( \w+ , %s_KIND , %s_VER , %s_OFF , %s_SIZE , 21'd0 , 8'd0 , 16'd0 , 32'd0 \)"
                         % (b, b, b, b), wtxt)) == 1 and
          not re.search(r'\b%s_lvl\b' % b.lower(), wtxt),
          'lw_sys_window: %s, the kind without a line, is not kind %d with one ent() call of zero CAUSE, LINE, '
          'CAUSE_BITS and kind word, and no level' % (b, k))
    KINDS.pop(b, None)
check(KINDS and set(KINDS) == set(ORDS), 'lw_sys_window: the blocks with a kind (%s) and with a LINE localparam (%s) '
      'differ' % (' '.join(sorted(KINDS)), ' '.join(sorted(ORDS))))
calls = re.findall(r'\bent \( \w+ , (\w+)_KIND , [^;]*?, (\w+)_LINE ,', wtxt)
check(len(calls) == len(KINDS) and all(a == b for a, b in calls) and sorted(a for a, _ in calls) == sorted(KINDS),
      'lw_sys_window: the entries are not one ent() call per block with its own _KIND and _LINE: %s' % calls)
nz = sorted(ORDS[b] for b in ORDS if ORDS[b])
check(len(nz) == len(set(nz)), 'lw_sys_window: an ordinal is named by two entries: %s' % ORDS)
for b, o in sorted(ORDS.items()):
    if o:
        lo, hi = (1, 15) if KINDS.get(b, 0) < 0x8000 else (16, 31)
        check(lo <= o <= hi, 'lw_sys_window: %s_LINE = %d, outside %d-%d for kind %s' % (b, o, lo, hi, KINDS.get(b)))
m = re.search(r'wire \[ 2 : 0 \] line_d = (.*?) ;', wtxt)
LT = r"\( \{ 3 \{ (\w+)_lvl & line_en \[ e_(\w+) \] \} \} & line_bit \( (\w+)_LINE \) \)"
terms3 = re.findall(LT, m.group(1)) if m else []
terms = [(l, b) for l, e, b in terms3]
rest = re.sub(LT, '', m.group(1)).replace('|', '').strip() if m else 'none'
check(m is not None and not rest and len(terms) == len(set(t for _, t in terms)) and
      all(l.upper() == e.upper() == b for l, e, b in terms3) and
      sorted(b for _, b in terms) == sorted(b for b in ORDS if ORDS[b]),
      'lw_sys_window: line_d is not one term {3{<b>_lvl & line_en[e_<b>]}} & line_bit(<B>_LINE) per non-zero '
      'ordinal: %s %s' % (terms3, rest))
WM = modules_of('sys/lw_sys_window.sv', LWALL)['lw_sys_window']
def asg(M, r):
    return [(clk, ' '.join(rhs)) for clk, out in M['blocks'] for lhs, rhs, _, _ in out if lhs_names(lhs)[0] == [r]]
check(re.search(r'assign lines = line_q ;', wtxt) is not None and len(re.findall(r'assign lines =', wtxt)) == 1,
      'lw_sys_window: lines is not line_q alone')
check(asg(WM, 'line_q') == [('clk', '{ 3 { en_q } } & line_d')] and 'line_q' in WM['regs'] and
      'line_q' not in WM['comb'], 'lw_sys_window: line_q is not assigned once, on posedge clk, as {3{en_q}} & line_d: '
      '%s' % asg(WM, 'line_q'))
check(re.search(r'assign held = en_q ;', wtxt) is not None and len(re.findall(r'assign held =', wtxt)) == 1,
      'lw_sys_window: held is not en_q alone')
lq = asg(WM, 'en_q')
check(lq and all(c == 'clk' for c, _ in lq) and 'en_q' in WM['regs'] and 'en_q' not in WM['comb'],
      'lw_sys_window: en_q is not a register assigned only on posedge clk: %s' % lq)
check(re.search(r"line_bit = \( ord >= 8'd1 && ord <= 8'd3 \) \? \( 3'd1 << \( ord - 8'd1 \) \) : 3'd0 ;",
                wtxt) is not None, 'lw_sys_window: line_bit(k) is not bit k-1 of the 3 lines')
pm = re.search(r'wire \[ 31 : 0 \] pending = (.*?) ;', wtxt)
pt = re.findall(r"\( \{ 31'd0 , (\w+)_lvl \} << e_(\w+) \)", pm.group(1)) if pm else []
check(pm is not None and
      sorted(l.upper() for l, _ in pt) == sorted(b.upper() for _, b in pt) == sorted(b for _, b in terms),
      'lw_sys_window: PENDING does not put each line\'s level on its own entry\'s bit: %s' % pt)
print('directory lines: %s' % ', '.join('%s ordinal %d' % (b, ORDS[b]) for b in sorted(ORDS) if ORDS[b]))
# the mailbox's descriptors: each C_RING line ordinal its ring's own, none an LW entry's, and each one f2h_irq bit of
# the f2h_irq check above (ordinal k at bit 7 + k)
OFTXT = ' '.join(tokens(pp('sys/hps_ocram_master.sv', ['MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_FIO'])))
ORING = {m.group(1): int(m.group(2)) for m in
         re.finditer(r"localparam \[ 31 : 0 \] (C_RING\d_\w+) = \{ 5'd\d+ , 5'd(\d+) ,", OFTXT)}
onz = sorted(o for o in ORING.values() if o)
check(len(onz) == len(set(onz)) and not set(onz) & set(o for o in ORDS.values() if o) and
      sorted(7 + o for o in onz) == sorted(OCRAM_LINES),
      'hps_ocram_master: the descriptors\' line ordinals %s are not one a ring, apart from the LW entries\' %s, each '
      'at its f2h_irq bit %s' % (ORING, ORDS, sorted(OCRAM_LINES)))
print('mailbox lines: %s' % ', '.join('%s ordinal %d' % (r, o) for r, o in sorted(ORING.items()) if o))

# ---- The wording: no word of the reference core's own devices in the framework's text ----
print('-- wording: no reference-core device word in the LW files, the LW text of the stock files, tb/ or the guide; the guide in its own terms')
# (spelled in pieces, so this file passes its own check)
RCW = re.compile(r'(?i)mem' + r'ca' + r'rd|(?<![a-z])c' + r'ard|ps' + r'x|play' + r'station')
def lw_lines(path):
    """(line number, text) of each line inside a branch that MISTER_LW* or LW_* opens."""
    out, stack = [], []
    for n, l in enumerate(open(path, errors='replace').read().split('\n'), 1):
        m = re.match(r'\s*`(ifdef|ifndef|elsif|else|endif)\b\s*(\w*)', l)
        if m:
            d, mac = m.groups()
            lw = mac.startswith('MISTER_LW') or mac.startswith('LW_')
            if d in ('ifdef', 'ifndef'): stack.append([d == 'ifdef' and lw, lw])
            elif d == 'elsif' and stack: stack[-1] = [lw, stack[-1][1] or lw]
            elif d == 'else' and stack: stack[-1][0] = stack[-1][1] and not stack[-1][0]
            elif d == 'endif' and stack: stack.pop()
            continue
        if any(b for b, _ in stack): out.append((n, l))
    return out
wfiles = [(p, None) for p in lwfiles + [SDC] * os.path.exists(SDC)] + [(p, 'lw') for p in stock + ['sys/emu_ports.vh']]
wfiles += [(d + '/' + x, None) for d in ('tb', 'tb/hps', 'tb/golden') if os.path.isdir(d)
           for x in sorted(os.listdir(d)) if re.search(r'\.(s?v|sh|c|h)$', x)]
GUIDE = 'docs/LW_BRIDGE.md'
wfiles += [(GUIDE, None)]
for p, how in wfiles:
    txt = lw_lines(p) if how else list(enumerate(open(p, errors='replace').read().split('\n'), 1))
    bad = [(n, l) for n, l in txt if RCW.search(l)]
    for n, l in bad[:8]: print('     %s:%d: %s' % (p, n, l.strip()[:100]))
    check(not bad, '%s: %d lines with a reference-core device word' % (p, len(bad)))
# the guide: no retired term of the host interface, no planning label, no address
GRET = re.compile(r'(?i:\blease|\bepoch\b|\bowner\b|\btimebase\b)|\b(?:TTL|RENEW|RELEASE|CLAIM)\b')
GLAB = re.compile(r'\b(?:F|D|O|Q|R[0-3]?|[CH]-W|T-[A-Z]+)-?\d{1,2}\b|\u00a7')
GIP = re.compile(r'(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.])')
gtxt = list(enumerate(open(GUIDE, encoding='utf-8', errors='replace').read().split('\n'), 1))
for rx, what in ((GRET, 'a retired term of the host interface'), (GLAB, 'a planning label'), (GIP, 'an IPv4 address')):
    bad = [(n, l) for n, l in gtxt if rx.search(l)]
    for n, l in bad[:8]: print('     %s:%d: %s' % (GUIDE, n, l.strip()[:100]))
    check(not bad, '%s: %d lines with %s' % (GUIDE, len(bad), what))
# a drain ends on a level the drain brings to 0: RSTAT's reply_drops is never cleared, so RSTAT whole is no such level
GDRN = re.compile(r'\bRSTAT\s+(?:reads|is|==|equals)\s+0\b')
bad = [(n, l) for n, l in gtxt if GDRN.search(l)]
for n, l in bad[:8]: print('     %s:%d: %s' % (GUIDE, n, l.strip()[:100]))
check(not bad, '%s: %d lines that drain the lane until RSTAT reads 0, not its replies field' % (GUIDE, len(bad)))
check(any(re.search(r'RPOP until RSTAT', l) and re.search(r'\[15:0\]', l) for n, l in gtxt),
      '%s: no lane drain rule names RSTAT[15:0]' % GUIDE)
# at the enable's fall only a frame already playing completes; queued entries, committed or not, are discarded
GWHOLE = re.compile(r'(?i)delivered whole|plays out whole, whatever follows')
bad = [(n, l) for n, l in gtxt if GWHOLE.search(l)]
for n, l in bad[:8]: print('     %s:%d: %s' % (GUIDE, n, l.strip()[:100]))
check(not bad, '%s: %d lines that promise a queued frame plays at the enable\'s fall' % (GUIDE, len(bad)))
gall = '\n'.join(l for n, l in gtxt)
fall = re.search(r'\*\*When the enable falls\*\*(.*?)\n\n', gall, re.S)
check(fall is not None and re.search(r'committed\s+or\s+not', fall.group(1)) is not None and
      re.search(r'already\s+playing\s+completes', fall.group(1)) is not None,
      '%s: "When the enable falls" does not say that only a frame already playing completes and that queued '
      'entries, committed or not, are discarded' % GUIDE)

# ---- The constraints: every bound names both ends, every pattern matches, every source is covered ----
print('-- lw_bridge.sdc: -from and -to on every bound, every name pattern matched, every lw_sync source covered')
sdcl = [l.strip() for l in SDCTXT.split('\n') if l.strip() and not l.strip().startswith('#')]
check(sdcl, '%s: no such file, or no command in it' % SDC)
# the collections: name -> patterns; the Gray loop's query is expanded per bus
COLL, pats = {}, []
for l in sdcl:
    for v, q, a in re.findall(r'\bset (\w+) +\[get_(?:keepers|registers) -nowarn (\{([^{}]*)\}|"[^"]*")\]', l):
        ps = a.split() if a else [q[1:-1].replace('${g}', b) for b in GRAYBUS]
        COLL.setdefault(v, []).extend(ps); pats += ps
    n = len(re.findall(r'\bget_(?:keepers|registers|pins|nets|cells)\b', l))
    check(n == len(re.findall(r'\bset \w+ +\[get_(?:keepers|registers) -nowarn (?:\{[^{}]*\}|"[^"]*")\]', l)),
          '%s: a query this check cannot read: %s' % (SDC, l))
nbound = 0
for l in sdcl:
    for cmd in ('set_net_delay', 'set_max_skew'):
        if re.search(r'\b%s\b' % cmd, l):
            nbound += 1
            fr, to = re.search(r' -from \$(\w+)\b', l), re.search(r' -to \$(\w+)\b', l)
            check(fr is not None and to is not None, '%s: %s without both -from and -to: %s' % (SDC, cmd, l))
            for m in (fr, to):
                if m:
                    check(m.group(1) in COLL, '%s: %s names $%s, which no get_keepers builds' % (SDC, cmd, m.group(1)))
            if cmd == 'set_max_skew' and fr:
                check(re.search(r'\bset %s +\[get_registers -nowarn ' % fr.group(1), SDCTXT) is not None,
                      '%s: set_max_skew source $%s is not a get_registers query (the fallback form)' %
                      (SDC, fr.group(1)))
# every register of every LW module as a keeper name; a pattern's * matches across the hierarchy bars too
KEEP = {('%s|%s:inst|%s' % ('sys_top', n, r)): (n, r) for n, M in mods.items() for r in M['regs']}
def matched(ps):
    return {KEEP[k] for k in KEEP for p_ in ps if fnmatch.fnmatchcase(k, p_)}
for p_ in pats:
    check(matched([p_]), '%s: the pattern %s matches no register of an LW module' % (SDC, p_))
CELLS = {'lw_s0': {('lw_sync', 'lws0_q')}, 'lw_a': {('lw_arst', 'lwa0_q'), ('lw_arst', 'lwa1_q')},
         'lw_q': {('lw_qstat', 'lwq_d')}, 'lw_src': {('lw_xfer', 'lwsrc_d')}, 'lw_x': fed}
for v, want in sorted(CELLS.items()):
    got = matched(COLL.get(v, []))
    check(got == want, '%s: $%s also matches [%s] and misses [%s]' % (SDC, v,
          ' '.join(sorted('%s.%s' % x for x in got - want)), ' '.join(sorted('%s.%s' % x for x in want - got))))
# the bits, for the post-fit pair count: per block at its default parameters, every generate branch, one each
LIT = re.compile(r"(\d*)\s*'\s*[sS]?([bodhBODH])\s*([\w?]+)$")
def veval(ts, env):
    out = []
    for t in ts:
        m = LIT.match(t)
        if m: out.append(str(int(m.group(3).replace('_', ''), {'b': 2, 'o': 8, 'd': 10, 'h': 16}[m.group(2).lower()])))
        elif IDENT.match(t): out.append(str(env[t]))
        elif re.match(r'\d+$', t) or t in ('+', '-', '*', '<<', '>>', '(', ')'): out.append(t)
        else: raise ValueError(t)
    return eval(' '.join(out), {'__builtins__': {}})
def defaults(path, name):
    t, env = toks2(pp(path, LWALL)), {}
    b = t.index('module', next(i for i in range(len(t)) if t[i] == 'module' and t[i + 1] == name))
    t = t[b:t.index('endmodule', b)]
    for i, k in enumerate(t):
        if k in ('parameter', 'localparam'):
            j = i + 1
            while t[j] in ('signed', 'integer') or t[j] == '[':
                j = skip_group(t, j) if t[j] == '[' else j + 1
            if t[j + 1] != '=': continue
            e, d = j + 2, 0
            while d or t[e] not in (',', ';', ')'):
                d += t[e] in OPENER; d -= t[e] in (')', ']', '}'); e += 1
            try: env[t[j]] = veval(t[j + 2:e], env)
            except (ValueError, KeyError, SyntaxError): pass
    return env
CELLMOD = {'lw_sync', 'lw_xfer', 'lw_fence', 'lw_arst', 'lw_qstat'}
def bits(n, env):
    sb = qb = 0
    for mod, inst, par, con in mods[n]['insts']:
        if mod not in CELLMOD: continue
        ce = defaults(mods[mod]['file'], mod)
        ce.update({k: veval(v, env) for k, v in par.items()})
        if mod == 'lw_sync': sb += ce['W']
        elif mod == 'lw_qstat': qb += ce['W']
        else:
            a, b = bits(mod, ce); sb += a; qb += b
    return sb, qb
per, tot = [], [0, 0]
for n in sorted(mods):
    if n in CELLMOD: continue
    try: a, b = bits(n, defaults(mods[n]['file'], n))
    except (ValueError, KeyError, SyntaxError) as e:
        check(False, '%s: cannot count its crossing bits at its defaults (%s)' % (n, e)); continue
    if a or b:
        per.append('%s %d+%d' % (n, a, b)); tot[0] += a; tot[1] += b
print('constraints: %d bounds; %d source bits into first stages and %d bundle bits, one instance of each block at '
      'its defaults (%s)' % (nbound, tot[0], tot[1], ', '.join(per)))

print('%s: %d checks, %d failures' % ('FAILED' if fails else 'PASSED', checks, fails))
sys.exit(1 if fails else 0)
EOF
