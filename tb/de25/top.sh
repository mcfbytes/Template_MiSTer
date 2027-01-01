#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano top-level arm (tb/de25/top_tb.sv): de25_top with the Template's emu against a bench HPS.
#   x50   the bridge clock at 50 MHz, the shell's registers and every reset cell starting at X (DE25_TB_XSTART)
#   x100  the same at 100 MHz (the clocks are 50 MHz by the board manual; Altera's baseline says 100)
#   u50   x50 with MISTER_DE25_UART: the page, CAPS bit 10, f2h_irq[22] and a byte in loopback (docs/DE25-UART.md)
#   r50   v50 with MISTER_DE25_RATES and its bench word: the page, CAPS bit 9, the grant (docs/DE25-RATES.md)
#   s50   v50 with MISTER_DE25_STREAM: CAPS bit 12, the header and the ring in the F2SDRAM model (docs/DE25-STREAM.md)
#   d50   o50 with MISTER_OCRAM_DISK: the mailbox's session with the disk lane built and no disk (docs/DE25-DISK.md)
#   z50   50 MHz with the reset cells and the stage-2 gate's enable starting at 0 (DE25_TB_RS0), the rest at X:
#         with x50, no reset rests on a flop's power-up value while its clock is stopped
#   i50   50 MHz with the declaration initial values, as Quartus builds it
#   every arm drives the PAD block as a host does (top_tb steps 3, 8, 10, 11): presence before the release, the
#         enable and OPEN, pad stores reaching hps_io's joystick ports, a pad store beside a pair word, the enable
#         gone after a warm reboot
#   v50   x50 with the video macro (MISTER_DE25_VIDEO, Template_DE25.qsf's): ascal (sys/ascal.vhd as GHDL's netlist,
#         N_BURST 256 as the Template builds it), ddr_axi4 against the bench's F2SDRAM slave, the scan-out block,
#         de25_hdmi_out and audio_out, the PLL models of de25_stubs.sv; a small video mode set by the bench, an
#         ADV7513 on the I2C pins that ACKs and records the table
#   v100  v50 at 100 MHz, and DDRAM_CLK running (clk_sys; DE25_TB_RAMCLK) so DDR_STAT shows ram1's port open and
#         an out-of-window DDRAM read moves oob; no ADV7513 (the walk NACKs)
#   l50   v50 with MISTER_DE25_FB_LONG_BURST: N_BURST 2048, ascal's netlist, the framebuffer's reads and its bound
#   vl100 v100 with MISTER_DE25_DDRAM_LL (ddr_ll and de25_axi_join on the F2SDRAM port); by name only
#   o50   v50 with the OCRAM floor and OSD tier (MISTER_OCRAM, MISTER_OCRAM_OSD): GPI[26], f2h_irq[12:11], and a
#         mailbox hello through de25_f2h_ocram to the bench's OCRAM model, then RUN dropped and the stop proof (top_tb 12)
#   o100  v100 with every OCRAM tier the Template takes beside its LW blocks (SECTOR slot 2, the download player, UIO)
#   h     tb/de25/hdmi.sh: de25_hdmi_out with the scan-out block's registers and an ADV7513 model; the first walk is
#         the golden one byte for byte (the revision before the ADV7513 words) and edge for edge (tb/de25/hdmi.sh's
#         --golden; owed after the I2C timing change), then HDMI_CTL and
#         HDMI_ST: sweeps, requests during a walk, re-plug, INT glitch and stuck, periodic readback, a NACKing chip
#   e     tb/de25/same16754.sh: osd.v, audio_out.sv and mt32pi.sv, with MISTER_DE25 and without, give the same outputs on every
#         clock (Warning 16754's sites moved out of their always blocks); Icarus's own warning for the construct is
#         absent from the DE25 build's text
#   lint  verilator --lint-only -Wall over the same design, without and with the video macro, with o100's OCRAM
#         tiers, with MISTER_DE25_UP (pll_up and emu's two ports), with MISTER_DUAL_SDRAM, with the clock-rate block, with the disk
#         lane, with every lane at once (lanes), and lint only (no top_tb run has them), each on
#         the video macro: MISTER_DE25_DDRAM2 alone, with _CPU, with _FB (de25_lp4b and its parts on
#         tb/de25/lp4b_emif_stub.sv), MISTER_DE25_LP4B_PROBE, MISTER_FB, MISTER_DE25_FB_LONG_BURST, MISTER_DE25_PCLK_DIAG, MISTER_DE25_FULL_HRES, MISTER_DE25_STREAM: any %Error, and any
#         implicit net (%Warning-IMPLICIT), in any file is a FAILURE; so is an Icarus implicit-net warning
#   legacy  compile only: Icarus elaborates video_mixer (GAMMA and HALF_DEPTH 0 and 1: gamma_corr, scandoubler,
#         Hq2x), video_freak and video_freezer with MISTER_DE25, the DE25 branches no Quartus build has elaborated;
#         an Icarus error the DE10 text's build does not also report is a FAILURE (shared ones pass, counted)
#   F     (tb/de25/top.sh F) fault injection: each run a mutant of tb/de25/top_faults.txt names runs once on the clean
#         tree first and must PASS, else its mutants are not judged and the arm fails. Each mutant is then built into
#         a scratch copy of the tree (the generated files are this invocation's, which those runs just used) and
#         is KILLED when it compiles and its run fails (a ^FAIL line, FAILED: timeout, or no PASS verdict); one that
#         does not compile or elaborate is COMPILE, reported and not a kill, and fails the arm, as do a SURVIVED
#         mutant and a mutation that does not change its file; DE25_TB_JOBS (default 4, at most 8) run at a time
#   S     (tb/de25/top.sh S) tb/de25/start_tb.sv: a load whose pll_ddr or fabric EMIF does not start, as a host sees it
#         (MISTER_DE25_DDRAM2; cases DE25_TB_CASES, default 0 to 9)
# rtl/cos.sv is replaced by de25_stubs.sv's constant (Icarus cannot read its table), as arm E of tb/run.sh does.
#   SF    a few mutants, each of which must turn the arm S case it names red
# usage: tb/de25/top.sh [F|S|SF]
# env:   DE25_TB_OUT    logs and build products (default tb/out/de25), relative to the repository or absolute; a
#                       directory outside the repository is mounted into the container as itself
#        DE25_TB_RUNS   which top_tb runs (default: x50 x100 z50 i50 u50 v50 l50 r50 s50 v100 o50 d50 o100). It selects top_tb runs
#                       only: the hdmi, same16754, lint and legacy steps still run, and need iverilog and verilator
#        DE25_TB_MUT    arm F: only the mutants whose name matches this extended regular expression
#        DE25_TB_SEED   the seed of the bench HPS's random waits (+bfm_seed, default 1)
#        DE25_TB_DEFS   more macros for every build, e.g. "-DMISTER_DUAL_SDRAM=1 -DDE25_SDRAM2_PINS=1"
#        DE25_TB_IMAGE  an image with Icarus Verilog >= 12 and verilator, when the host has none (docker run)
# The video arms need sys/ascal.vhd as Verilog: GHDL (>= 4, on the host, outside the image) synthesises it to
# $O/ascal_nl.v with the build's generics ($O/ascal_nl2048.v for l50); without GHDL and without that file the arms are DID NOT RUN (exit 2).
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}
ARM=${1:-}
mkdir -p "$O"
for b in 256 2048; do
nl=$O/ascal_nl.v; [ $b = 256 ] || nl=$O/ascal_nl$b.v
if [ -z "${DE25_TB_INNER:-}" ] && command -v ghdl >/dev/null && { [ ! -f "$nl" ] || [ sys/ascal.vhd -nt "$nl" ]; }; then
	# RAMBASE 0x1E000000, RAMSIZE 0x00800000, N_BURST 256 (l50: 2048), OHRES 2048 (sys_top_de25 default), N_DW 128, N_AW 28, FRAC 8, PALETTE2 false
	ghdl --synth --std=08 -frelaxed -Wno-hide --out=verilog -gRAMBASE=00011110000000000000000000000000 \
		-gRAMSIZE=00000000100000000000000000000000 -gN_BURST=$b -gOHRES=2048 -gN_AW=28 -gN_DW=128 -gFRAC=8 -gPALETTE2=false \
		sys/ascal.vhd -e ascal > "$nl.tmp" 2> "$O/ascal_nl.err" && mv "$nl.tmp" "$nl"
fi
done

if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/top.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	# under the repository the directory is already in the /w mount: name it there; elsewhere mount it as itself
	OA=$(cd "$O" && pwd)
	case $OA in "$PWD") V=""; OI=/w;; "$PWD"/*) V=""; OI=/w/${OA#"$PWD"/};; *) V="-v $OA:$OA"; OI=$OA;; esac
	# shellcheck disable=SC2086
	exec docker run --rm -u "$(id -u):$(id -g)" $V -e DE25_TB_INNER=1 -e DE25_TB_OUT="$OI" -e DE25_TB_JOBS="${DE25_TB_JOBS:-4}" \
		-e DE25_TB_RUNS="${DE25_TB_RUNS:-}" -e DE25_TB_SEED="${DE25_TB_SEED:-}" -e DE25_TB_CASES="${DE25_TB_CASES:-}" -e DE25_TB_MUT="${DE25_TB_MUT:-}" -e DE25_TB_DEFS="${DE25_TB_DEFS:-}" -v "$PWD:/w" -w /w "$DE25_TB_IMAGE" sh tb/de25/top.sh $ARM
fi

for f in hps_lw_bridge_a5.sv axi4_answer_all.sv lw_gp.sv de25_save_dirty.sv de25_map.vh de25_rst_sync.sv de25_fb_regs.sv; do
	[ -f "sys/de25/$f" ] || { echo "tb/de25/top.sh: no sys/de25/$f" >&2; exit 2; }
done
# $O absolute from here on, so a run in a mutant's tree (cd there) names the same files; hdmi.sh and same16754.sh
# take it too
O=$(cd "$O" && pwd)
export DE25_TB_OUT="$O"
SEED=${DE25_TB_SEED:-1}
case $SEED in ''|*[!0-9]*) echo "tb/de25/top.sh: DE25_TB_SEED must be a number" >&2; exit 2;; esac
printf '`define BUILD_DATE "000000"' > "$O/build_id.v"

# xcheck.vh: every register the shell's own files declare with `DE25_I, by clock domain (the always block that
# assigns it), checked for X just after its domain's reset ends. A domain whose reset never ends is a FAIL unless
# SKIP_OK lists it for the run (rst_ram without DE25_TB_RAMCLK: the core ties DDRAM_CLK low), which is reported and
# skipped; and a run that checks no register at all fails (xn 0).
python3 -I - "$O/xcheck.vh" de25/de25_top.sv sys/de25/sys_top_de25.sv sys/de25/de25_fb_scan.sv <<'PYEOF'
import re, sys
dst, top, sysf, scanf = sys.argv[1:5]
BASE = {'MISTER_DE25', 'MISTER_LW', 'MISTER_LW_PAD', 'MISTER_LW_EVT'}   # top.sh's DEFS
def pre(src, defs):
    # the `ifdef/`ifndef/`elsif/`else/`endif lines, evaluated against defs (only these decide what is kept)
    out, stack = [], []   # stack: (this branch live, some branch taken, parent live)
    live = True
    for l in src.split('\n'):
        m = re.match(r'\s*`(ifdef|ifndef|elsif|else|endif)\b\s*(\w*)', l)
        if not m: out.append(l if live else ''); continue
        k, name = m.groups()
        if k in ('ifdef', 'ifndef'):
            c = (name in defs) == (k == 'ifdef')
            stack.append((live and c, c, live)); live = live and c
        elif k == 'elsif':
            a, taken, par = stack.pop(); c = (not taken) and name in defs
            stack.append((par and c, taken or c, par)); live = par and c
        elif k == 'else':
            a, taken, par = stack.pop(); stack.append((par and not taken, True, par)); live = par and not taken
        else:
            a, taken, par = stack.pop(); live = par
        out.append('')
    return '\n'.join(out)
DEFS = BASE
def body(path, module):
    src = pre(re.sub(r'//[^\n]*', '', open(path).read()), DEFS)
    return re.search(r'\bmodule\s+%s\b(.*?)\bendmodule\b' % module, src, re.S).group(1)
def domains(text):
    regs = set(re.findall(r'\breg\b\s*(?:\[[^\]]*\]\s*)?(\w+)\s*`DE25_I', text))
    regs |= set(n for l in re.findall(r'\breg\b\s*(?:\[[^\]]*\]\s*)?([\w\s,`()\'.]+);', text)
                for n in re.findall(r'(\w+)\s*`DE25_I', l))
    dom = {}
    for m in re.finditer(r'always\s*@\s*\(\s*posedge\s+(\w+)\s*\)', text):
        i, depth, j = m.end(), 0, m.end()
        if not re.match(r'\s*begin\b', text[i:]):   # one statement, no begin: the block ends at its ';'
            j = text.index(';', i) + 1
        else:
            for t in re.finditer(r'\b(begin|end)\b', text[i:]):
                depth += 1 if t.group(1) == 'begin' else -1
                if depth == 0:
                    j = i + t.end(); break
        blk = text[i:j]
        names = set(re.findall(r'\b(\w+)\s*(?:\[[^\]]*\])*\s*<=', blk))
        for c in re.findall(r'\{([^}]*)\}\s*<=', blk):
            names |= set(re.findall(r'\w+', c))
        for n in names & regs:
            dom.setdefault(m.group(1), set()).add(n)
    left = regs - set().union(*dom.values()) if dom else regs
    if left:
        sys.exit('top.sh: registers with no clocked always block: ' + ', '.join(sorted(left)))
    return dom
RST = {'clk_br': 'rst_br', 'clk_lw': 'rst_lw', 'clk50': 'rst_50', 'clk_sys': 'rst_sys', 'clk_vid': 'rst_vid', 'ram_clk': 'rst_ram',
       'clk': 'rst', 'clk_f2s': 'rst_f2s', 'clk_f2h': 'rst_f2h', 'clk_ddr': 'rst_ddr', 'clk_ddr_f': 'rst_ddr', 'clk_hdmi': 'rst_hdmi', 'clk_audio': 'rst_aud'}
def collect():
    groups = []   # (reset net, [registers])
    for clk, regs in domains(body(top, 'de25_top')).items():
        groups.append(('dut.' + RST[clk], ['dut.' + r for r in sorted(regs)]))
    for clk, regs in domains(body(sysf, 'sys_top_de25')).items():
        groups.append(('dut.sys_top.' + RST[clk], ['dut.sys_top.' + r for r in sorted(regs)]))
    if 'MISTER_DE25_VIDEO' in DEFS:   # the scan-out block's registers on pll_ddr's free clock (DE25_I)
        for clk, regs in domains(body(scanf, 'de25_fb_scan')).items():
            p = 'dut.sys_top.fb_scan.'
            groups.append((p + RST[clk], [p + r for r in sorted(regs)]))
    for inst in ('sync_v', 'sync_h'):
        for clk, regs in domains(body(sysf, 'de25_sync_fix')).items():
            p = 'dut.sys_top.%s.' % inst
            groups.append((p + RST[clk], [p + r for r in sorted(regs)]))
    return groups
DEFS = BASE; plain = collect()
DEFS = BASE | {'MISTER_DE25_VIDEO'}; video = collect()
# each group once: in both builds, or under the video macro, or without it
allg = [(g, 'both' if g in video else 'plain') for g in plain] + [(g, 'video') for g in video if g not in plain]
# the resets whose clock may never run in a run: the reset's name -> the define with which it runs (and must end)
SKIP_OK = {'rst_ram': 'DE25_TB_RAMCLK'}
# the link front's own registers, absent when lw_link plays a lane (DE25_LANE_LINK: o100's MISTER_OCRAM_FIO)
DEFS = BASE | {'MISTER_DE25_VIDEO', 'DE25_LANE_LINK'}
nolane = set(r for g, regs in video for r in regs) - set(r for g, regs in collect() for r in regs)
n = sum(len(g[1]) for g, w in allg)
with open(dst, 'w') as f:
    f.write('// generated by tb/de25/top.sh: %d registers in %d domain groups (both builds together)\n' % (n, len(allg)))
    f.write('task automatic xcheck_run;\n\tbegin\n\t\tfork\n')
    for k, ((rst, regs), which) in enumerate(allg):
        if which != 'both': f.write('`ifdef MISTER_DE25_VIDEO\n' if which == 'video' else '`ifndef MISTER_DE25_VIDEO\n')
        f.write('\t\tbegin : xd%d\n\t\t\tinteger t;\n\t\t\twait (dut.ninit_done === 1\'b0);\n\t\t\tt = 0;\n' % k)
        f.write('\t\t\twhile (%s !== 1\'b0 && t < 400000) begin #0.5; t = t + 1; end\n' % rst)
        f.write('\t\t\tif (%s !== 1\'b0) begin\n' % rst)
        ok = SKIP_OK.get(rst.rsplit('.', 1)[-1])
        if ok:
            f.write('`ifndef %s\n\t\t\t\t$display("  -- xcheck: %s never ends (its clock does not run without %s): '
                    '%d registers skipped");\n`else\n' % (ok, rst, ok, len(regs)))
        f.write('\t\t\t\t$display("FAIL xcheck: %s never ends (its clock does not run): %d registers unchecked"); '
                'xbad = xbad + 1;\n' % (rst, len(regs)))
        if ok: f.write('`endif\n')
        f.write('\t\t\tend\n\t\t\telse begin\n')
        for r in regs:
            if r in nolane: f.write('`ifndef MISTER_OCRAM_FIO\n')
            f.write('\t\t\t\txn = xn + 1;\n\t\t\t\tif ((^%s) === 1\'bx) begin $display("FAIL X after the reset: %s"); '
                    'xbad = xbad + 1; end\n' % (r, r))
            if r in nolane: f.write('`endif\n')
        f.write('\t\t\tend\n\t\tend\n')
        if which != 'both': f.write('`endif\n')
    f.write('\t\tjoin\n')
    f.write('\t\tif (xn == 0) begin $display("FAIL xcheck: no register checked"); xbad = xbad + 1; end\n')
    f.write('\t\txdone = 1\'b1;\n\tend\nendtask\n')
print('top.sh: xcheck over %d registers in %d groups (both builds)' % (n, len(allg)))
PYEOF

SRC="tb/de25/top_tb.sv tb/de25/hps_subsys_bfm.sv tb/de25/de25_stubs.sv de25/de25_top.sv sys/de25/sys_top_de25.sv
 sys/de25/de25_rst_sync.sv sys/de25/de25_fb_regs.sv
 sys/de25/hps_lw_bridge_a5.sv sys/de25/axi4_answer_all.sv sys/de25/lw_gp.sv sys/de25/de25_save_dirty.sv sys/de25/de25_osd_status.sv sys/lw_cdc.sv sys/lw_sys_window.sv
 sys/de25/de25_uart.sv sys/lw_pad.sv sys/lw_evt.sv sys/lw_sector.sv sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv sys/hps_io.sv
 Template.sv rtl/lfsr.v rtl/mycore.v de25/rtl/pll.sv tb/de25/adv7513_model.sv"
# HDMI_TX_CLK's phase as de25/ip/make-ip.sh makes pll_pix: the stub delays its outclk_1 by it, the v arms expect it
TXPS=$(sed -n 's/^PIX_TX_PS=\([0-9][0-9]*\)$/\1/p' de25/ip/make-ip.sh)
[ "$(echo "$TXPS" | wc -w)" = 1 ] || { echo "tb/de25/top.sh: no single PIX_TX_PS in de25/ip/make-ip.sh" >&2; exit 2; }
DEFS="-DMISTER_DE25=1 -DMISTER_LW=1 -DMISTER_LW_PAD=1 -DMISTER_LW_EVT=1 -DDE25_PIX_TX_PS=$TXPS ${DE25_TB_DEFS:-}"
VIDEO="-DMISTER_DE25_VIDEO=1 -DMISTER_DE25_SI5332=1"
# the OCRAM arms: the mailbox floor and its OSD tier (o50), and every tier the Template's hps_io takes beside the LW
# PAD and EVT blocks (o100: SECTOR on slot 2, the mount slots, the download player with UIO); a short poll period
OCRAM="-DMISTER_OCRAM=1 -DMISTER_OCRAM_OSD=1 -DMISTER_OCRAM_POLL=8"
OCRAM_ALL="$OCRAM -DMISTER_OCRAM_SECTOR_SLOT=2 -DMISTER_OCRAM_FIO=1 -DMISTER_OCRAM_UIO=1"
OSRC="sys/de25/de25_f2h_ocram.sv sys/hps_ocram_master.sv sys/ocram_axi.sv sys/ocram_arb.sv sys/ocram_evt_wr.sv
 sys/hps_ocram_rx.sv sys/ocram_xing.sv sys/ocram_ring_rd.sv sys/ocram_bind.sv sys/ocram_mnt_wr.sv sys/ocram_osd_wr.sv
 sys/ocram_blk_req.sv"
DISK="-DMISTER_OCRAM_DISK=1 -DMISTER_OCRAM_FIO=1 -DMISTER_OCRAM_UIO=1"
DSRC="sys/de25/de25_disk.sv sys/de25/de25_disk_ring.sv sys/de25/de25_disk_sys.sv de25/rtl/tpl_disk_user.sv"
VSRC="sys/de25/de25_fb_scan.sv sys/de25/de25_hdmi_out.sv sys/de25/ddr_axi4.sv sys/de25/ddr_ll.sv sys/de25/de25_axi_join.sv sys/scanlines.v sys/shadowmask.sv
 sys/de25/de25_pclk.sv sys/de25/de25_pll_seq.sv sys/de25/de25_pll_guard.sv sys/de25/de25_vadj.sv sys/de25/de25_i2c_host.sv
 sys/de25/de25_i2c_guard.sv sys/de25/de25_i2c_tguard.sv sys/de25/de25_fcount.sv
 $O/osd_tb.v sys/math.sv $O/ddr_svc_tb.sv tb/de25/audio_out_stub.sv
 $O/ascal_wrap.sv $O/ascal_nl.v"
# sys/ddr_svc.sv assigns its output ram_bcnt in an always block, which Quartus takes and Icarus does not: the bench
# builds a copy with that one port declared reg, nothing else changed (as tb/de25/run_ddr.sh does)
sed 's/^\(\toutput\)  \[7:0\] ram_bcnt,/\1 reg [7:0] ram_bcnt,/' sys/ddr_svc.sv > "$O/ddr_svc_tb.sv"
[ "$(diff sys/ddr_svc.sv "$O/ddr_svc_tb.sv" | grep -c '^[<>]')" = 2 ] || { echo "tb/de25/top.sh: the ddr_svc copy is not the one-line change" >&2; exit 1; }
# sys/osd.v (upstream's) relies on the device's power-up 0 in about forty registers with no initial value or reset
# (its pixel-enable divider among them), which Icarus holds at X forever: the bench builds a copy in which every
# register declared without a value is given 0, nothing else changed
python3 -I - sys/osd.v "$O/osd_tb.v" <<'PYEOF'
import re, sys
src, dst = sys.argv[1:3]
def z(m):
    names = [n.strip() for n in m.group(3).split(',')]
    if any('=' in n or '[' in n for n in names): return m.group(0)
    return m.group(1) + m.group(2) + ', '.join(n + ' = 0' for n in names) + ';'
out = re.sub(r'^(\s*(?:\(\*[^*]*\*\)\s*)?reg\s+)((?:\[[^\]]+\]\s*)?)([\w\s,]+);', z, open(src).read(), flags=re.M)
open(dst, 'w').write(out)
PYEOF
[ -f "$O/ascal_nl.v" ] || { echo "tb/de25/top.sh: DID NOT RUN: no $O/ascal_nl.v (GHDL on the host makes it)" >&2; exit 2; }
# the netlist under the name ascal_nl, and an `ascal` taking sys_top_de25's generics, checking them against it
for b in 256 2048; do
nl=$O/ascal_nl.v; wr=$O/ascal_wrap.sv; [ $b = 256 ] || { nl=$O/ascal_nl$b.v; wr=$O/ascal_wrap$b.sv; }
[ -f "$nl" ] || continue   # l50 then does not compile, and fails
python3 -I - "$nl" "$wr" $b <<'PYEOF'
import re, sys
nl, wrap, nb = sys.argv[1:4]
s = open(nl).read()
if re.search(r'^module ascal\b', s, re.M):
    # every register and memory of the netlist starts at 0, as the device's registers and M20K blocks power up and
    # as the VHDL's integer signals start (their range's left bound); GHDL writes them uninitialised, which Icarus
    # holds at X forever (tb/de25/ascal_ddr.sh's Verilator runs use --x-initial 0 for the same thing)
    s = re.sub(r'^module ascal\b', 'module ascal_nl', s, count=1, flags=re.M)
    s = re.sub(r'^(\s*reg\s+(?:\[[^\]]+\]\s*)?\w+)\s*;', r'\1 = 0;', s, flags=re.M)
    # GHDL's don't-cares (N'bX) are 0, as Verilator's --x-assign 0 makes them
    s = re.sub(r"(\d+)'b[Xx]\b", r"\1'b0", s)
    mems = re.findall(r'reg\s+\[[^\]]+\]\s+(\w+)\[(\d+):0\]\s*;\s*// memory', s)
    init = ''.join('  integer zi_%s;\n  initial for (zi_%s = 0; zi_%s <= %s; zi_%s = zi_%s + 1) %s[zi_%s] = 0;\n'
                   % ((m,) * 3 + (n,) + (m,) * 2 + (m, m)) for m, n in mems)
    s = re.sub(r'^endmodule', init + 'endmodule', s, count=1, flags=re.M)
    open(nl, 'w').write(s)
hdr = re.search(r'^module ascal_nl\s*\((.*?)\);', s, re.M | re.S).group(1)
ports = [(m.group(1), m.group(2) or '', m.group(3)) for m in re.finditer(r'(input|output)\s+(\[[^]]+\])?\s*(\w+)', hdr)]
w = ['// generated by tb/de25/top.sh from %s' % nl, '`timescale 1ns/1ps',
     'module ascal #(parameter RAMBASE = 0, RAMSIZE = 0, PALETTE2 = "", ADAPTIVE = "", DOWNSCALE_NN = "",',
     '  DOWNSCALE = "", FRAC = 0, N_BURST = 0, N_DW = 0, N_AW = 0, OHRES = 2304) (']
w.append(',\n'.join('  %s wire %s %s' % (d, r, n) for d, r, n in ports))
w.append(');')
w.append('initial if (RAMBASE != 32\'h1E000000 || RAMSIZE != 32\'h00800000 || N_BURST != %s || N_DW != 128 || N_AW != 28 || OHRES != 2048 ||' % nb)
w.append('  FRAC != 8) $display("FAIL ascal: sys_top_de25 generics differ from the netlist\'s (%h %h %0d %0d %0d %0d %0d)",')
w.append('  RAMBASE, RAMSIZE, N_BURST, N_DW, N_AW, FRAC, OHRES);')
# every input reaches the netlist with X read as 0: in the XSTART arms reset_na (~reset_req) and the core's
# video are X until their domains' first edges, and one X cycle on a hold mux would leave the netlist's
# never-reset registers X for the rest of the run, where the device has some defined value (reset_na X
# read as 0 is the reset asserted); the netlist is upstream's ascal, not what the XSTART arms test
w.append('function automatic [127:0] d0(input [127:0] v); integer i; begin')
w.append('  for (i = 0; i < 128; i = i + 1) d0[i] = (v[i] === 1\'b1); end endfunction')
for d, r, n in ports:
    if d == 'input': w.append('wire %s x0_%s = d0(%s);' % (r, n, n))
w.append('ascal_nl nl(%s);' % ', '.join('.%s(%s%s)' % (n, 'x0_' if d == 'input' else '', n) for d, r, n in ports))
w.append('endmodule')
open(wrap, 'w').write('\n'.join(w) + '\n')
PYEOF
done
L50SRC=$(echo "$VSRC" | sed 's/ascal_wrap\.sv/ascal_wrap2048.sv/;s/ascal_nl\.v/ascal_nl2048.v/')

run() {   # root name half_ps extra-defines [quiet]: 0 when the run passes, 1 when it ran and failed, 3 when it
	# does not compile or elaborate (an implicit net included). Root "." writes to $O, a mutant's tree to its own out/
	r=$1 n=$2
	if [ "$r" = . ]; then o=$O; else o=$r/out; fi
	mkdir -p "$o"
	SS="$SRC ${XSRC:-}"
	# shellcheck disable=SC2086
	if ! (cd "$r" && iverilog -g2012 -Wimplicit $DEFS $4 -I . -I "$O" -I sys/de25 -I sys -s top_tb \
			-Ptop_tb.BR_HALF_PS=$3 -o "$o/top_$n.vvp" $SS) > "$o/top_$n.err" 2>&1; then
		[ -n "${5:-}" ] || { echo "FAIL top $n: compile ($o/top_$n.err)"; tail -20 "$o/top_$n.err"; }
		return 3
	fi
	if grep -q 'implicit definition' "$o/top_$n.err"; then
		[ -n "${5:-}" ] || { echo "FAIL top $n: an implicit net:"; grep 'implicit definition' "$o/top_$n.err" | sort -u | sed 's/^/  /'; }
		return 3
	fi
	(cd "$r" && vvp -n "$o/top_$n.vvp" +bfm_seed="$SEED") > "$o/top_$n.log" 2>&1 || true
	if grep -q '^PASS top_tb' "$o/top_$n.log" && ! grep -q '^FAIL' "$o/top_$n.log"; then
		[ -n "${5:-}" ] || echo "PASS top $n (seed $SEED): $(grep '^PASS top_tb' "$o/top_$n.log")"
		return 0
	fi
	[ -n "${5:-}" ] || { echo "FAIL top $n (seed $SEED; $o/top_$n.log)"; grep -E '^FAIL' "$o/top_$n.log" | head -20; }
	return 1
}
arg() {   # the run of a name: half_ps defines
	case $1 in
		x50) echo "10000 -DDE25_TB_XSTART";;
		x100) echo "5000 -DDE25_TB_XSTART";;
		u50) echo "10000 -DDE25_TB_XSTART -DMISTER_DE25_UART=1";;
		z50) echo "10000 -DDE25_TB_XSTART -DDE25_TB_RS0";;
		i50) echo "10000";;
		v50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO";;
		l50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO -DMISTER_DE25_FB_LONG_BURST=1 -DDE25_TB_BURST=2048";;
		v100) echo "5000 -DDE25_TB_XSTART -DDDR_TB_XSTART -DDE25_TB_RAMCLK $VIDEO";;
		r50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO -DMISTER_DE25_RATES=1 -DMISTER_DE25_RATES_BENCH=1";;
		s50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO -DMISTER_DE25_STREAM=1";;
		d50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO $OCRAM $DISK";;
		vl100) echo "5000 -DDE25_TB_XSTART -DDDR_TB_XSTART -DDE25_TB_RAMCLK $VIDEO -DMISTER_DE25_DDRAM_LL=1";;
		o50) echo "10000 -DDE25_TB_XSTART -DDDR_TB_XSTART $VIDEO $OCRAM";;
		o100) echo "5000 -DDE25_TB_XSTART -DDDR_TB_XSTART -DDE25_TB_RAMCLK $VIDEO $OCRAM_ALL";;
	esac
}

fail=0
# the fabric-side LPDDR4's shell on the bench's EMIF (ddr_axi4.sv is in VSRC): arm S, and the lint-only arms
LSRC="sys/de25/de25_lp4b.sv sys/de25/de25_vbuf_route.sv sys/de25/de25_h2f_ram.sv sys/de25/de25_ddram_split.sv
 tb/de25/lp4b_emif_stub.sv"
if [ "$ARM" = S ] || [ "$ARM" = SF ]; then
	start() {   # NAME [OLD NEW]: start_tb's build, with source file OLD replaced by NEW
		so=$1; ss="${SRC#tb/de25/top_tb.sv} $VSRC $LSRC"
		[ $# -lt 3 ] || ss=$(printf '%s' "$ss" | sed "s@$2@$3@")
		# shellcheck disable=SC2086
		iverilog -g2012 -Wimplicit $DEFS $VIDEO -DMISTER_DE25_DDRAM2=1 -DDE25_TB_GUARD_MODEL -I . -I "$O" -I sys/de25 -I sys \
			-s start_tb -o "$O/$so.vvp" tb/de25/start_tb.sv tb/de25/pll_guard_model.sv $ss > "$O/$so.err" 2>&1 &&
			! grep -q 'implicit definition' "$O/$so.err"
	}
	startok() { grep -q '^PASS start_tb' "$1" && ! grep -q FAIL "$1"; }
	if [ "$ARM" = S ]; then
		start start || { echo "FAIL top S: compile ($O/start.err)"; tail -20 "$O/start.err"; exit 1; }
		for c in ${DE25_TB_CASES:-0 1 2 3 4 5 6 7 8 9}; do
			vvp -n "$O/start.vvp" +c="$c" > "$O/start_$c.log" 2>&1 < /dev/null || true
			if startok "$O/start_$c.log"; then grep '^PASS' "$O/start_$c.log"
			else echo "FAIL top S case $c ($O/start_$c.log)"; grep FAIL "$O/start_$c.log" | head -10; fail=1; fi
		done
	else
		while IFS='|' read -r name c file sedscr; do
			sed -e "$sedscr" "$file" > "$O/sf_$name.sv"
			if cmp -s "$file" "$O/sf_$name.sv"; then echo "FAIL SF $name: the mutation does not change $file"; fail=1; continue; fi
			if ! start "sf_$name" "$file" "$O/sf_$name.sv" < /dev/null; then echo "FAIL SF $name: does not compile"; fail=1; continue; fi
			vvp -n "$O/sf_$name.vvp" +c="$c" > "$O/sf_$name.log" 2>&1 < /dev/null || true
			if startok "$O/sf_$name.log"; then echo "FAIL SF $name: case $c stays green"; fail=1
			else echo "ok   SF $name: case $c red ($(grep -m1 FAIL "$O/sf_$name.log"))"; fi
			rm -f "$O/sf_$name.vvp"
		done <<'LIST'
idle_of_a_dead_master|2|sys/de25/sys_top_de25.sv|s@ddr_idle_s | (run0_n\[6\] & ~ddr_ran_s)@ddr_idle_s@
idle_after_it_ran|4|sys/de25/sys_top_de25.sv|s@(run0_n\[6\] & ~ddr_ran_s)@run0_n[6]@
pll_dead_unread|2|sys/de25/de25_lp4b.sv|s@pll_dead ? 3'd6 : @@
idle_unmasked_after_a_reboot|9|sys/de25/sys_top_de25.sv|s@\.ddr_idle(ddr_idle | ~released),@.ddr_idle(ddr_idle),@
no_port_pulse|6|sys/de25/de25_lp4b.sv|s@noport & n_init != 2'd3@1'b0@
LIST
	fi
	[ $fail -eq 0 ] && echo "PASS tb/de25/top.sh $ARM" || echo "FAIL tb/de25/top.sh $ARM"
	exit $fail
fi
if [ "$ARM" = F ]; then
	# arm F: each run a mutant names is first run clean and must PASS (else its mutants are not judged); then each
	# mutant must be KILLED; DE25_TB_JOBS (default 4, at most 8) runs at a time
	J=${DE25_TB_JOBS:-4}
	[ "$J" -ge 1 ] && [ "$J" -le 8 ] || { echo "tb/de25/top.sh: DE25_TB_JOBS must be 1..8" >&2; exit 2; }
	rm -rf "$O/mut" && mkdir -p "$O/mut"
	one() {   # root run [quiet]: the run on a tree, as the default runs do; 0 PASS, 1 failed when run, 3 COMPILE
		case $2 in
			h|e)   # the unit arms: their scripts on the tree (exit 3: does not compile); output in <tree>/<run>.unit.out
				sc=hdmi; [ "$2" = e ] && sc=same16754
				uo=$1/$2.unit.out; [ "$1" = . ] && uo=$O/mut/$2.unit.out
				rc=0; DE25_TB_INNER=1 sh tb/de25/$sc.sh "$1" > "$uo" 2>&1 || rc=$?
				[ -n "${3:-}" ] || cat "$uo"
				return $rc;;
		esac
		# shellcheck disable=SC2046
		set -- "$1" "$2" "${3:-}" $(arg "$2")
		[ $# -ge 4 ] || { echo "FAIL F: no run $2" >&2; return 3; }
		r=$1 rn=$2 qt=$3 hp=$4; shift 4
		XSRC=; case $rn in v*) XSRC=$VSRC;; l*) XSRC=$L50SRC;; r*) XSRC="$VSRC sys/de25/de25_rate_shell.sv";; s*) XSRC="$VSRC sys/de25/de25_stream.sv";; o*) XSRC="$VSRC $OSRC";; d*) XSRC="$VSRC $OSRC $DSRC";; esac
		rc=0; run "$r" "$rn" "$hp" "$*" "$qt" || rc=$?
		return $rc
	}
	# the baselines: every run the list names, once, on this tree; their exit codes in $O/mut/base.<run>
	FL=$O/mut/list; grep -v '^#' tb/de25/top_faults.txt | grep -E "^(${DE25_TB_MUT:-.*})[|]" > "$FL" || true
	runs=$(grep -v '^#' "$FL" | grep -v '^$' | cut -d'|' -f2 | sort -u | tr '\n' ' ')
	nj=0
	for rn in $runs; do
		{ rc=0; one . "$rn" > "$O/mut/base_$rn.out" 2>&1 || rc=$?; echo $rc > "$O/mut/base.$rn"; } &
		nj=$((nj + 1))
		[ $nj -lt "$J" ] || { wait; nj=0; }
	done
	wait
	green=" "
	for rn in $runs; do
		cat "$O/mut/base_$rn.out"
		if [ "$(cat "$O/mut/base.$rn" 2>/dev/null)" = 0 ]; then green="$green$rn "
		else echo "FAIL F: baseline $rn not green; its mutants not judged"; fi
	done
	mut_one() {   # name run file sedscript: one mutant; its verdict line in $O/mut/<name>.res
		name=$1 rn=$2 file=$3 sedscr=$4
		m=$O/mut/$name
		rm -rf "$m" && mkdir -p "$m/tb"
		cp -R de25 sys rtl Template.sv "$m/" && cp -R tb/de25 "$m/tb/"
		rm -rf "$m/de25/baseline"
		# the generated files ($O/xcheck.vh, ascal_nl.v ...) are not copied: the run names this invocation's, the ones
		# the baseline run above used
		sed -e "$sedscr" "$file" > "$m/$file"
		if cmp -s "$file" "$m/$file"; then echo "FAIL F $name: the mutation does not change $file" > "$m.res"; rm -rf "$m"; return; fi
		rc=0; one "$m" "$rn" quiet || rc=$?
		case $rc in
			0) echo "FAIL F $name: run $rn SURVIVED (stays green with the mutant)" > "$m.res";;
			3) why=$(grep -h -m1 -i 'error\|implicit definition\|does not compile' "$m/out/top_$rn.err" "$m/$rn.unit.out" 2>/dev/null | head -1)
			   echo "FAIL F $name: run $rn COMPILE, not a kill (does not compile or elaborate: $why)" > "$m.res";;
			*) why=$(grep -h -m1 '^FAIL\|FAILED' "$m/out/top_$rn.log" "$m/$rn.unit.out" 2>/dev/null | head -1)
			   [ -n "$why" ] || why="no PASS verdict"
			   echo "ok   F $name: run $rn KILLED ($why)" > "$m.res";;
		esac
		rm -rf "$m"
	}
	nm=0 nj=0
	while IFS='|' read -r name rn file sedscr; do
		case $name in ''|'#'*) continue;; esac
		nm=$((nm + 1))
		case $green in *" $rn "*) ;; *) echo "FAIL F $name: not judged (baseline $rn not green)" > "$O/mut/$name.res"; continue;; esac
		mut_one "$name" "$rn" "$file" "$sedscr" &
		nj=$((nj + 1))
		[ $nj -lt "$J" ] || { wait; nj=0; }
	done < "$FL"
	wait
	nk=0 nc=0 ns=0 nx=0
	while IFS='|' read -r name rn file sedscr; do
		case $name in ''|'#'*) continue;; esac
		if [ -f "$O/mut/$name.res" ]; then
			cat "$O/mut/$name.res"
			case $(cat "$O/mut/$name.res") in
				'ok '*) nk=$((nk + 1));;
				*' COMPILE, '*) nc=$((nc + 1));;
				*' SURVIVED '*) ns=$((ns + 1));;
				*) nx=$((nx + 1));;
			esac
		else echo "FAIL F $name: no verdict"; nx=$((nx + 1)); fi
	done < "$FL"
	if [ $nk -eq "$nm" ] && [ "$nm" -gt 0 ]; then echo "PASS tb/de25/top.sh F: $nm mutants, every one KILLED (baselines green: ${runs% })"
	else echo "FAIL tb/de25/top.sh F: of $nm mutants $nk KILLED, $nc COMPILE, $ns SURVIVED, $nx not applied or not judged"; exit 1; fi
	exit 0
fi

for rn in ${DE25_TB_RUNS:-x50 x100 z50 i50 u50 v50 l50 r50 s50 v100 o50 d50 o100}; do
	set -- $(arg "$rn")
	hp=$1; shift
	XSRC=; case $rn in v*) XSRC=$VSRC;; l*) XSRC=$L50SRC;; r*) XSRC="$VSRC sys/de25/de25_rate_shell.sv";; s*) XSRC="$VSRC sys/de25/de25_stream.sv";; o*) XSRC="$VSRC $OSRC";; d*) XSRC="$VSRC $OSRC $DSRC";; esac
	run . "$rn" "$hp" "$*" || fail=1
done
DE25_TB_INNER=1 sh tb/de25/hdmi.sh || fail=1
DE25_TB_INNER=1 sh tb/de25/same16754.sh || fail=1

if command -v verilator >/dev/null; then
	vsl=$(echo "$VSRC" | sed "s|$O/osd_tb.v|sys/osd.v|")
	for v in plain uart video rates ocram disk diskonly lanes up dual ddram2 ddram2cpu ddram2fb ddrll ddrllfb ddrllfast lp4bprobe fb fblong diag fullhres stream; do
		case $v in
			plain) vd=; vs=;;
			uart) vd=-DMISTER_DE25_UART=1; vs=sys/de25/de25_uart.sv;;
			video) vd=$VIDEO; vs=$vsl;;
			up) vd="$VIDEO -DMISTER_DE25_UP=1"; vs=$vsl;;
			dual) vd="$VIDEO -DMISTER_DUAL_SDRAM=1 -DDE25_SDRAM2_PINS=1"; vs=$vsl;;
			rates) vd="$VIDEO -DMISTER_DE25_RATES=1"; vs="$vsl sys/de25/de25_rate_shell.sv";;
			ocram) vd="$VIDEO $OCRAM_ALL"; vs="$vsl $OSRC";;
			disk) vd="$VIDEO $OCRAM $DISK"; vs="$vsl $OSRC $DSRC";;
			diskonly) vd="$VIDEO $OCRAM $DISK -DMISTER_DISABLE_SPI_BLK=1"; vs="$vsl $OSRC $DSRC";;
			lanes) vd="$VIDEO $OCRAM $DISK -DMISTER_DE25_UART=1 -DMISTER_DE25_RATES=1 -DMISTER_DUAL_SDRAM=1 -DDE25_SDRAM2_PINS=1 -DMISTER_DE25_DDRAM2=1"
				vs="$vsl $OSRC $DSRC $LSRC sys/de25/de25_uart.sv sys/de25/de25_rate_shell.sv";;
			ddram2) vd="$VIDEO -DMISTER_DE25_DDRAM2=1"; vs="$vsl $LSRC";;
			ddram2cpu) vd="$VIDEO -DMISTER_DE25_DDRAM2=1 -DMISTER_DE25_DDRAM2_CPU=1"; vs="$vsl $LSRC";;
			ddram2fb) vd="$VIDEO -DMISTER_DE25_DDRAM2=1 -DMISTER_DE25_DDRAM2_FB=1"; vs="$vsl $LSRC";;
			ddrll) vd="$VIDEO -DMISTER_DE25_DDRAM_LL=1"; vs="$vsl $LSRC";;
			ddrllfb) vd="$VIDEO -DMISTER_DE25_DDRAM2=1 -DMISTER_DE25_DDRAM2_FB=1 -DMISTER_DE25_DDRAM2_LL=1"; vs="$vsl $LSRC";;
			ddrllfast) vd="$VIDEO -DMISTER_DE25_DDRAM_LL=1 -DMISTER_DE25_DDRAM2=1 -DMISTER_DE25_DDRAM2_LL=1"
			           vd="$vd -DMISTER_DE25_DDRAM2_FAST=1 -DMISTER_DE25_DDRAM2_AP=1"; vs="$vsl $LSRC";;
			lp4bprobe) vd="$VIDEO -DMISTER_DE25_LP4B_PROBE=1"
			           vs="$vsl sys/de25/de25_lp4b_probe.sv sys/de25/de25_h2f_ram.sv tb/de25/lp4b_emif_stub.sv";;
			fb) vd="$VIDEO -DMISTER_FB=1"; vs=$vsl;;
			fblong) vd="$VIDEO -DMISTER_DE25_FB_LONG_BURST=1"; vs=$vsl;;
			diag) vd="$VIDEO -DMISTER_DE25_PCLK_DIAG=1"; vs=$vsl;;
			fullhres) vd="$VIDEO -DMISTER_DE25_FULL_HRES=1"; vs=$vsl;;
			stream) vd="$VIDEO -DMISTER_DE25_STREAM=1"; vs="$vsl sys/de25/de25_stream.sv";;
		esac
		# shellcheck disable=SC2086
		verilator --lint-only --no-timing -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
			-Wno-PINCONNECTEMPTY $DEFS $vd -I. -I"$O" -Isys/de25 -Isys --top-module de25_top \
			tb/de25/hps_subsys_bfm.sv tb/de25/de25_stubs.sv de25/de25_top.sv sys/de25/sys_top_de25.sv \
			sys/de25/de25_rst_sync.sv sys/de25/de25_fb_regs.sv sys/de25/hps_lw_bridge_a5.sv sys/de25/axi4_answer_all.sv \
			sys/de25/lw_gp.sv sys/de25/de25_save_dirty.sv sys/de25/de25_osd_status.sv sys/lw_cdc.sv sys/lw_sys_window.sv sys/lw_pad.sv sys/lw_evt.sv sys/lw_sector.sv \
			sys/lw_lane.sv sys/lw_osd.sv sys/lw_blk_mux.sv sys/hps_io.sv Template.sv rtl/lfsr.v rtl/mycore.v \
			de25/rtl/pll.sv $vs > "$O/lint_$v.log" 2>&1 || true
		errs=$(grep -E '^%Error|^%Warning-IMPLICIT' "$O/lint_$v.log" || true)
		ours=$(grep -E '^%Warning' "$O/lint_$v.log" | grep -E 'de25/de25_top.sv|sys/de25/(sys_top_de25|de25_rst_sync|de25_fb_regs|de25_fb_scan|de25_hdmi_out|de25_f2h_ocram|de25_lp4b|de25_lp4b_probe|de25_vbuf_route|de25_h2f_ram|de25_ddram_split|de25_pll_guard|de25_uart|de25_disk|de25_disk_ring|de25_disk_sys|de25_rate_shell|de25_save_dirty|de25_stream).sv|de25/rtl/pll.sv' || true)
		echo "lint $v: verilator -Wall: $(grep -c '^%Warning' "$O/lint_$v.log" || true) warnings, $(grep -c '^%Error' "$O/lint_$v.log" || true) errors"
		if [ -n "$errs" ]; then echo "FAIL lint $v: errors or implicit nets:"; echo "$errs" | sed 's/^/  /'; fail=1; fi
		if [ -n "$ours" ]; then echo "  warnings in the shell's files (listed):"; echo "$ours" | sed 's/^/    /'; fi
	done
else
	echo "FAIL lint: no verilator"; fail=1
fi

# legacy: the DE25 branches of the shared video chain elaborate (compile only; the DE10 text's result is the control)
LEG="sys/video_mixer.sv sys/gamma_corr.sv sys/scandoubler.v sys/hq2x.sv sys/video_freak.sv sys/video_freezer.sv sys/math.sv"
for g in 0 1; do for h in 0 1; do
	for b in de25 de10; do
		m=; [ $b = de25 ] && m=-DMISTER_DE25=1
		st=0
		# shellcheck disable=SC2086
		iverilog -g2012 $m -s video_mixer -s video_freak -s video_freezer -Pvideo_mixer.GAMMA=$g \
			-Pvideo_mixer.HALF_DEPTH=$h -o "$O/legacy_$b$g$h.vvp" $LEG > "$O/legacy_$b$g$h.err" 2>&1 || st=1
		if [ $b = de25 ]; then st_de25=$st; else st_de10=$st; fi
	done
	# an Icarus error the DE10 text also gets is the shared text's or the tool's, not the DE25 branch's
	grep -E ': (error|sorry):' "$O/legacy_de10$g$h.err" | sort -u > "$O/legacy_de10$g$h.errs" || true
	own=$(grep -E ': (error|sorry):' "$O/legacy_de25$g$h.err" | sort -u | comm -23 - "$O/legacy_de10$g$h.errs")
	shared=$(grep -E ': (error|sorry):' "$O/legacy_de25$g$h.err" | sort -u | comm -12 - "$O/legacy_de10$g$h.errs" | wc -l)
	if [ "$st_de25" = 0 ]; then echo "PASS legacy GAMMA $g HALF_DEPTH $h: video_mixer, video_freak, video_freezer elaborate with MISTER_DE25"
	elif [ -z "$own" ] && grep -qE ': (error|sorry):' "$O/legacy_de25$g$h.err"; then
		echo "PASS legacy GAMMA $g HALF_DEPTH $h: MISTER_DE25 adds no Icarus error ($shared the DE10 text gets too, $O/legacy_de25$g$h.err)"
	else
		echo "FAIL legacy GAMMA $g HALF_DEPTH $h: does not elaborate with MISTER_DE25 ($O/legacy_de25$g$h.err; the DE10 text $([ "$st_de10" = 0 ] && echo elaborates || echo fails too))"
		echo "${own:-$(head -5 "$O/legacy_de25$g$h.err")}" | head -5 | sed 's/^/  /'; fail=1
	fi
done; done

[ $fail -eq 0 ] && echo "PASS tb/de25/top.sh" || { echo "FAIL tb/de25/top.sh"; exit 1; }
