#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The optional shared files a core lists itself, in the text this board's build reads. One ok/FAIL line a run.
#   tb/de25/shared.sh [V] [R] [S] [E] [F]      (default: V R S E)
#   V  sync polarity: sys/video_cleaner.sv and sys/arcade_video.v (with sys/de25/sync_fix.sv) on tb/de25/sync_tb.sv, both
#      syncs active high and low; the DE10's text gives the same outputs on every clock
#   R  sys/arcade_video.v's screen_rotate on tb/de25/rotate_tb.sv: every pixel of a frame at its rotated address, with a
#      memory that is never busy (both texts), and that takes a write every 72, 40 or 29 ns (DDRAM; between; _LL's target)
#   S  sys/sd_card.sv on tb/de25/sd_card_tb.sv: CMD17, 18, 24, 25, 8 and 16 bits wide, equal and unequal clocks; the
#      DE10's text (on a model of its altsyncram) gives the same outputs on every clock
#   E  elaboration with the real video_mixer chain (verilator --lint-only): every DW and GAMMA of arcade_video,
#      screen_rotate, video_cleaner, sd_card; without sync_fix.sv it must fail
#   F  planted faults: each must turn its run red. "pro" is Quartus Prime Pro's reading of an initial value declared in
#      an always block (Warning 16754: assigned on every clock), written out for Icarus, which assigns it once. The
#      DE10's text must fail under it; arms V and R also run the DE25's text under it, which must pass
# env: DE25_TB_OUT (tb/out/de25); DE25_TB_IMAGE, an image with Icarus Verilog >= 12, verilator and python3 when the host
#      lacks them. Exit 1: a check failed; 2: a tool is missing.
set -u
cd "$(dirname "$0")/../.." || exit 2
if [ -z "${DE25_TB_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/shared.sh: needs Icarus Verilog >= 12, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm --cpus 1 --memory 6g -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/shared.sh "$@"
fi
O=${DE25_TB_OUT:-tb/out/de25}/shared
rm -rf "$O"; mkdir -p "$O"
bad=0
no() { echo "FAIL $*"; bad=$((bad + 1)); }

# text SRC DST de10|de25 as|pro [MODULE]: the file (or one module of it) as that build reads it, every register without
# a value starting at 0 as the device's do; "pro" as above. Prints how many always-local initial values it has.
cat > "$O/text.py" <<'PYEOF'
import re, sys
sys.path.insert(0, 'de25/tools')
import qfiles
src, dst, build, how = sys.argv[1:5]
s = open(src, encoding='latin1').read().replace('\r', '')
if len(sys.argv) > 5:
    s = re.search(r'^module %s\b.*?^endmodule\b' % sys.argv[5], s, re.S | re.M).group(0) + '\n'
s = qfiles.preprocess(s, {'MISTER_DE25'} if build == 'de25' else set())
out, todo, sites, inside = [], [], 0, False
for l in s.split('\n'):
    if re.match(r'always\b', l): inside = True
    if re.match(r'end(module)?\b', l): inside = False
    m = inside and re.match(r'(\s+(?:reg|integer|logic)\s+(?:signed\s+)?(?:\[[^\]]*\]\s*)?)([^;]*);', l)
    if m and '=' in m.group(2):
        names = [p.partition('=') for p in m.group(2).split(',')]
        sites += sum(1 for n in names if n[1])
        if how == 'pro':
            todo += ['%s = %s;' % (n[0].strip(), n[2].strip()) for n in names if n[1]]
            l = m.group(1) + ', '.join(n[0].strip() for n in names) + ';'
    elif todo and not m and l.strip():
        out.append('\t' + ' '.join(todo)); todo = []
    out.append(l)
def z(m):
    names = [n.strip() for n in m.group(2).split(',')]
    return m.group(0) if '' in names else m.group(1) + ', '.join(n + ' = 0' for n in names) + ';'
s = re.sub(r'^(\s*reg\s+(?:signed\s+)?(?:\[[^\]]+\]\s*)?)([\w\s,]+);', z, '\n'.join(out), flags=re.M)
open(dst, 'w', encoding='latin1').write(s)
print(sites)
PYEOF
text() { python3 -I -B "$O/text.py" "$@"; }

# the DE10's text uses names above their declaration, which Icarus 13 and later refuse unless told; the DE25's may not
printf 'module probe; endmodule\n' > "$O/probe.v"
RELAX=-DDE10_TEXT
iverilog -g2012 -gno-strict-declaration -Wno-declaration-after-use -t null "$O/probe.v" >/dev/null 2>&1 &&
	RELAX="-DDE10_TEXT -gno-strict-declaration -Wno-declaration-after-use"
comp() {   # OUT TOP FLAGS FILES...: an implicit net fails the DE25's text only (-DDE10_TEXT marks the other)
	co=$1 ct=$2 cf=$3; shift 3
	# shellcheck disable=SC2086
	iverilog -g2012 -Wimplicit $cf -s "$ct" -o "$O/$co.vvp" "$@" > "$O/$co.err" 2>&1 || return 1
	case $cf in *DE10_TEXT*) return 0;; esac
	! grep -q 'implicit' "$O/$co.err"
}
go() {     # BUILD LOG PLUSARGS...: 0 when the bench printed PASS and no FAIL
	gb=$1 gl=$2; shift 2
	vvp -n "$O/$gb.vvp" "$@" > "$O/$gl.log" 2>&1
	grep -q '^PASS' "$O/$gl.log" && ! grep -q '^FAIL' "$O/$gl.log"
}

sync_build() {   # OUT CLN|ARC de10|de25 as|pro [SYNC_FIX]: sync_tb on that text; sets sites
	sf=; rx=; [ "$3" = de10 ] && rx=$RELAX
	if [ "$2" = CLN ]; then sites=$(text sys/video_cleaner.sv "$O/$1.v" "$3" "$4")
	else
		sites=$(text sys/arcade_video.v "$O/$1.v" "$3" "$4")
		sf=${5:-sys/de25/sync_fix.sv}
		if [ "$3" = de10 ]; then sf=$O/$1.sf.v; text sys/sys_top.v "$sf" de10 as sync_fix >/dev/null; fi
	fi
	# shellcheck disable=SC2086
	comp "$1" sync_tb "-DDUT_$2 $rx" tb/de25/sync_tb.sv "$O/$1.v" $sf
}
rot_build() {    # OUT de10|de25 as|pro [FILE]: rotate_tb on that text; sets sites
	rx=-DROTATE_WQ; [ "$2" = de10 ] && rx=$RELAX
	sites=$(text "${4:-sys/arcade_video.v}" "$O/$1.v" "$2" "$3" screen_rotate)
	comp "$1" rotate_tb "$rx" tb/de25/rotate_tb.sv "$O/$1.v"
}

sdc_build() {    # OUT WIDE de10|de25 [FILE]: sd_card_tb on that text (its port list uses localparams of the body: both relaxed)
	rx=${RELAX#-DDE10_TEXT}; [ "$3" = de10 ] && rx="$RELAX -DSDC_ALTSYNCRAM"
	text "${4:-sys/sd_card.sv}" "$O/$1.v" "$3" as >/dev/null
	comp "$1" sd_card_tb "$rx -Psd_card_tb.WIDE=$2" tb/de25/sd_card_tb.sv "$O/$1.v"
}

arm_V() {
	for d in CLN ARC; do
		up=1
		for b in de10 de25; do sync_build V_${d}_$b $d $b as || { no "V $d $b: compile ($O/V_${d}_$b.err)"; up=0; }; done
		[ "$sites" = 0 ] || no "V $d de25: $sites always-local initial values in the DE25's text"
		sync_build V_${d}_pro $d de25 pro || { no "V $d de25 pro: compile"; up=0; }
		[ $up = 1 ] || continue
		for p in "0 0" "1 0" "0 1" "1 1"; do
			n=${p% *}${p#* }; ok=1
			for b in de10 de25 pro; do
				go V_${d}_$b V_${d}_$b.$n +hlow="${p% *}" +vlow="${p#* }" || { no "V $d $b hlow vlow $p: $(grep -m1 '^FAIL' "$O/V_${d}_$b.$n.log")"; ok=0; }
			done
			cmp -s "$O/V_${d}_de10.$n.log" "$O/V_${d}_de25.$n.log" || { no "V $d hlow vlow $p: the outputs differ from the DE10's text"; ok=0; }
			[ $ok = 0 ] || echo "ok   V $d hlow vlow $p: $(grep '^sync_tb' "$O/V_${d}_de25.$n.log")"
		done
	done
}

# name|builds|plusargs. The bench's port takes a write every 7 clocks at 72 ns, 4 at 40 ns and 3 at 29 ns: a write waits only
# where a pixel (+ce) comes faster, and +wait=1 checks that it does
rot_cases() { cat <<'EOF'
cw|de10 de25 pro|+mode=0
ccw|de10 de25 pro|+mode=1
flip|de10 de25 pro|+mode=2
two_buffers|de10 de25|+mode=0 +ll=1
odd_height|de10 de25|+mode=1 +h=30 +ce=4
6MHz_1x|de25|+mode=0 +ce=16 +tw=72
6MHz_2x|de25|+mode=0 +ce=8 +tw=72
8MHz_2x|de25|+mode=0 +w=384 +ce=6 +tw=72 +wait=1
8MHz_2x_ccw|de25|+mode=1 +w=384 +ce=6 +tw=72 +wait=1
8MHz_2x_flip|de25|+mode=2 +w=384 +ce=6 +tw=72 +wait=1
6MHz_hq2x_29ns|de25|+mode=0 +w=512 +hb=256 +ce=4 +tw=29
8MHz_hq2x_29ns|de25|+mode=0 +w=768 +hb=256 +ce=3 +tw=29
8MHz_hq2x_40ns|de25|+mode=0 +w=768 +hb=256 +ce=3 +tw=40 +wait=1
6MHz_hq2x_72ns|de25|+mode=0 +w=512 +hb=256 +ce=4 +tw=72 +heavy=7 +lose=1
random_busy|de25|+mode=1 +ce=4 +rnd=1 +ll=1
EOF
}
arm_R() {
	rot_build R_de10 de10 as || no "R de10: compile ($O/R_de10.err)"
	rot_build R_de25 de25 as || no "R de25: compile ($O/R_de25.err)"
	[ "$sites" = 0 ] || no "R de25: $sites always-local initial values in the DE25's text"
	rot_build R_pro de25 pro || no "R de25 pro: compile ($O/R_pro.err)"
	rot_cases > "$O/rot.lst"
	while IFS='|' read -r n bs a; do
		for b in $bs; do
			# shellcheck disable=SC2086
			if go R_$b R_$b.$n $a; then echo "ok   R $n $b: $(grep '^rotate_tb:' "$O/R_$b.$n.log")"
			else no "R $n $b: $(grep -m1 '^FAIL' "$O/R_$b.$n.log")"; fi
		done
	done < "$O/rot.lst"
}

# name|plusargs: one clock (most cores), MSX's 21.5 and 85.9 MHz, no common phase, a slow SPI side
sdc_cases() { cat <<'EOF'
one_clock|+same=1 +sh=3
spi_4x|+hs=23280 +hp=5820 +sh=2
unrelated|+hs=10000 +hp=15625 +sh=2
spi_slow|+hs=10000 +hp=40000 +sh=2
EOF
}
arm_S() {
	sdc_cases > "$O/sdc.lst"
	for wd in 0 1; do
		up=1
		for b in de10 de25; do sdc_build S_$b$wd $wd $b || { no "S $b WIDE $wd: compile ($O/S_$b$wd.err)"; up=0; }; done
		[ $up = 1 ] || continue
		while IFS='|' read -r n a; do
			ok=1
			for b in de10 de25; do
				# shellcheck disable=SC2086
				go S_$b$wd S_$b$wd.$n $a || { no "S $n $b WIDE $wd: $(grep -m1 '^FAIL' "$O/S_$b$wd.$n.log")"; ok=0; }
			done
			cmp -s "$O/S_de10$wd.$n.log" "$O/S_de25$wd.$n.log" || { no "S $n WIDE $wd: the outputs differ from the DE10's text"; ok=0; }
			[ $ok = 0 ] || echo "ok   S $n: $(grep '^sd_card_tb' "$O/S_de25$wd.$n.log")"
		done < "$O/sdc.lst"
	done
}

arm_E() {
	command -v verilator >/dev/null || { echo "tb/de25/shared.sh: arm E: no verilator" >&2; exit 2; }
	SEEN='^%Error|^%Warning-(IMPLICIT|MULTIDRIVEN).*(arcade_video|sync_fix|video_cleaner|sd_card)'
	MIX="sys/video_mixer.sv sys/gamma_corr.sv sys/scandoubler.v sys/hq2x.sv sys/video_freezer.sv"
	lint() {   # LOG TOP FLAGS FILES...
		ll=$1 lt=$2 lf=$3; shift 3
		# shellcheck disable=SC2086
		verilator --lint-only --no-timing -Wall -Wno-fatal -Wno-DECLFILENAME -DMISTER_DE25=1 $lf --top-module "$lt" "$@" > "$O/$ll.log" 2>&1
		! grep -qE "$SEEN" "$O/$ll.log"
	}
	for g in 0 1; do for w in 6 8 9 12 18 24; do
		# shellcheck disable=SC2086
		if lint "E_arc_${w}_$g" arcade_video "-GDW=$w -GGAMMA=$g" sys/de25/sync_fix.sv sys/arcade_video.v $MIX; then echo "ok   E arcade_video DW $w GAMMA $g"
		else no "E arcade_video DW $w GAMMA $g: $(grep -m1 -E "$SEEN" "$O/E_arc_${w}_$g.log")"; fi
	done; done
	if lint E_rot screen_rotate "" sys/arcade_video.v; then echo "ok   E screen_rotate"; else no "E screen_rotate ($O/E_rot.log)"; fi
	if lint E_cln video_cleaner "" sys/video_cleaner.sv; then echo "ok   E video_cleaner"; else no "E video_cleaner ($O/E_cln.log)"; fi
	for p in "0 0" "1 0" "0 1"; do
		if lint "E_sdc_${p% *}${p#* }" sd_card "-GWIDE=${p% *} -GOCTAL=${p#* }" sys/sd_card.sv; then echo "ok   E sd_card WIDE OCTAL $p"
		else no "E sd_card WIDE OCTAL $p: $(grep -m1 -E "$SEEN" "$O/E_sdc_${p% *}${p#* }.log")"; fi
	done
	# the control: the fault as it was, no sync_fix in the build
	# shellcheck disable=SC2086
	if lint E_nosf arcade_video "" sys/arcade_video.v $MIX || ! grep -q "'sync_fix'" "$O/E_nosf.log"; then no "E control: arcade_video without sync_fix.sv did not fail on sync_fix"
	else echo "ok   E control: without sync_fix.sv: $(grep -m1 "'sync_fix'" "$O/E_nosf.log")"; fi
}

mutant() {   # FILE SED DST: a changed copy
	sed -e "$2" "$1" > "$3"; ! cmp -s "$1" "$3"
}
red() {      # NAME BUILD PLUSARGS...: the run must fail, by the bench's own words
	rn=$1 rb=$2; shift 2
	if go "$rb" "F_$rn" "$@"; then no "F $rn: stays green"
	elif ! grep -q '^FAIL' "$O/F_$rn.log"; then no "F $rn: no verdict ($O/F_$rn.log)"
	else echo "ok   F $rn: red ($(grep -m1 '^FAIL' "$O/F_$rn.log"))"; fi
}
arm_F() {
	# the DE10's text as Quartus Prime Pro reads it: the picture black (C16's active-low sync), the rotation wrong
	if sync_build F_cln CLN de10 pro && [ "$sites" = 3 ]; then red cleaner_pro F_cln +hlow=1; else no "F cleaner_pro: not built, or not the 3 sites ($sites)"; fi
	if rot_build F_rot de10 pro && [ "$sites" = 3 ]; then red rotate_pro F_rot +mode=0; else no "F rotate_pro: not built, or not the 3 sites ($sites)"; fi
	# the DE10's text on this board's memory (a pixel every 6 clocks, a write every 7), and the queue's own faults
	slow="+mode=0 +w=384 +ce=6 +tw=72" hq="+mode=0 +w=512 +hb=256 +ce=4 +tw=72 +heavy=7 +lose=1"
	# shellcheck disable=SC2086
	if rot_build F_busy de10 as; then red rotate_busy F_busy $slow; else no "F rotate_busy: not built"; fi
	while IFS='|' read -r n p s; do
		# shellcheck disable=SC2086
		if mutant sys/arcade_video.v "$s" "$O/F_$n.src" && rot_build "F_$n" de25 as "$O/F_$n.src"; then red "$n" "F_$n" $p
		else no "F $n: not built"; fi
	done <<EOF
wq_ignores_busy|$slow|s/ & (~wq_v | ~DDRAM_BUSY);/;/
wq_buffer_now|$slow|s/{MEM_BASE, wq_q\[46:25\]}/{MEM_BASE, i_fb, wq_q[44:25]}/
wq_never_full|$hq|s/wq_full = wq_wp == .*/wq_full = 1'b0;/
wq_no_flag|$hq|s/if(ram_wr &  wq_full) wq_lost <= 1;//
EOF
	# sd_card's two RAMs: the byte lanes, the buffer number, the other drive's strobes
	while IFS='|' read -r n wd s; do
		if mutant sys/sd_card.sv "$s" "$O/F_$n.src" && sdc_build "F_$n" "$wd" de25 "$O/F_$n.src"; then red "$n" "F_$n" +same=1
		else no "F $n: not built"; fi
	done <<'EOF'
sdc_read_lane|1|s/(WIDE && h2s_hi)/(WIDE \&\& ~h2s_hi)/
sdc_write_lane|1|s/if(buffer_wr && (!WIDE || buffer_ptr\[0\] == n))/if(buffer_wr)/
sdc_host_buffer|0|s/host_addr = {sd_buf,/host_addr = {spi_buf,/
sdc_any_ack|0|s/if(sd_ack & sd_buff_wr) h2s/if(sd_buff_wr) h2s/
EOF
	m=$O/F_sf.sv
	if mutant sys/de25/sync_fix.sv "s/^\t\tpol <= cnt\[31\];/\t\tpol <= 1'b0;/" "$m" && sync_build F_sf_pol ARC de25 as "$m"; then red sync_fix_pol F_sf_pol +hlow=1
	else no "F sync_fix_pol: not built"; fi
	if mutant sys/de25/sync_fix.sv 's/^\tinput  wire sync_in,/\tinput  wire sync_x,/; s/^\tinput  wire clk,/\tinput  wire sync_in,/; s/sync_x/clk/' "$m" &&
		sync_build F_sf_ports ARC de25 as "$m"; then red sync_fix_ports F_sf_ports
	else no "F sync_fix_ports: not built"; fi
}

for a in ${*:-V R S E}; do
	case $a in V|R|S|E|F) "arm_$a";; *) echo "tb/de25/shared.sh: no arm $a" >&2; exit 2;; esac
done
if [ $bad -eq 0 ]; then echo "PASS tb/de25/shared.sh (${*:-V R S E})"; else echo "FAIL tb/de25/shared.sh: $bad"; exit 1; fi
