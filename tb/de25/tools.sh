#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools' checks on saved reports, on the host: no Quartus, no container, no simulator (sh, awk, python3).
#   A1  build.sh's timing verdict and the image tied to its sof, through every --from step
#   A2  an SDC constraint that was not applied, and a clock without one, stop the build
# The project is made up (scratch); Quartus is a stub that hands out tb/de25/tools/*.txt, cut from real 26.3 reports
# by tools/cut.py. psx-casc5 is a PSX fit that missed recovery timing; minimig-g1e.log is the last timing run of a
# Minimig build whose SDC matched nothing (only its log was kept), added to the NES's panels.
# usage: tb/de25/tools.sh [A1 ...]    the cases (default all)
#        tb/de25/tools.sh F [NAME ...] each planted fault of tb/de25/tools_faults.txt: its cases must FAIL
# env:   DE25_TB_OUT (default tb/out/de25), DE25_TOOLS (the tools under test, default de25/tools; F sets it)
set -u
cd "$(dirname "$0")/../.." || exit 2
command -v python3 >/dev/null || { echo "tools.sh: no python3" >&2; exit 2; }
R=$(pwd)
FX=$R/tb/de25/tools
T=${DE25_TOOLS:-$R/de25/tools}
O=${DE25_TB_OUT:-tb/out/de25}/tools
mkdir -p "$O"; O=$(cd "$O" && pwd)
n=0 fails=0

if [ "${1:-}" = F ]; then
	shift; bad=0; tried=0
	while IFS='|' read -r name arm file scr; do
		case $name in ''|\#*) continue;; esac
		if [ $# -gt 0 ]; then case " $* " in *" $name "*) ;; *) continue;; esac; fi
		tried=$((tried + 1))
		D=$O/fault; rm -rf "$D"; mkdir -p "$D"; cp -r "$T/." "$D/"
		sed -e "$scr" "$T/$file" > "$D/$file"
		if cmp -s "$T/$file" "$D/$file"; then echo "FAIL fault $name: the edit changes nothing"; bad=$((bad + 1)); continue; fi
		if DE25_TOOLS=$D DE25_TB_OUT=$O/f sh tb/de25/tools.sh "$arm" > "$O/fault.$name.log" 2>&1; then
			echo "FAIL fault $name: $arm still passes"; bad=$((bad + 1))
		elif grep -Eiq 'syntax error|SyntaxError|unexpected (newline|token|end)|parameter not set|NameError' "$O/fault.$name.log"; then
			echo "FAIL fault $name: the edit breaks the tool, it plants no fault"; bad=$((bad + 1))
		else echo "ok   fault $name: $(grep -c '^FAIL ' "$O/fault.$name.log") line(s), $(grep -m1 '^FAIL ' "$O/fault.$name.log" | cut -c6-110)"; fi
	done < tb/de25/tools_faults.txt
	[ $bad -eq 0 ] && [ $tried -gt 0 ] && { echo "PASS tb/de25/tools.sh F: $tried faults, each caught"; exit 0; }
	echo "FAIL tb/de25/tools.sh F: $bad of $tried faults not caught"; exit 1
fi

ok() { n=$((n + 1)); echo "ok   $*"; }
no() { n=$((n + 1)); fails=$((fails + 1)); echo "FAIL $*"; }
# want RC TEXT WHAT COMMAND...: the command's exit status, and an extended regular expression its output must match
want() {
	w_rc=$1 w_re=$2 w_what=$3; shift 3
	w_got=0; "$@" > "$O/log" 2>&1 < /dev/null || w_got=$?
	if [ "$w_got" != "$w_rc" ]; then no "$w_what: exit $w_got, not $w_rc: $(tail -1 "$O/log")"
	elif [ -n "$w_re" ] && ! grep -Eq -- "$w_re" "$O/log"; then no "$w_what: exit $w_got, but no line matches '$w_re'"
	else ok "$w_what (exit $w_got)"; fi
}

# ---- the made-up project P: the real build.sh, make-ip.sh, inputs-stamp.sh, manifest.py, hps_io_hash.py, powerup.py
P=$O/proj
HASH=DF9589F2122209AF6D453BEE8BA0DD18F3192FA556B0B6E245CD3CB1A8FE4B1F
project() {
	rm -rf "$P"; mkdir -p "$P/de25/ip" "$P/sys/de25" "$P/bin" "$P/output_files" "$P/slots"
	cp -r "$T" "$P/de25/tools"
	cp de25/ip/*.sh "$P/de25/ip/"; cp sys/de25/de25_map.vh "$P/sys/de25/"
	: > "$P/T_DE25.qpf"; : > "$P/T_DE25.qsf"; : > "$P/de25/baseline_hps.tcl"
	# the checks other cases cover: here they say what the files lint.txt and port.txt tell them to
	printf '#!/bin/sh\nexit 0\n' > "$P/de25/tools/fetch-baseline.sh"
	printf '#!/bin/sh\ncat lint.txt\n! grep -q ERROR lint.txt\n' > "$P/de25/tools/lint-a5.sh"
	printf 'import sys\nt = open("port.txt").read()\nprint(t)\nsys.exit("FAILED" in t)\n' > "$P/de25/tools/port-check.py"
	printf 'import sys\nopen(sys.argv[1], "w").write("stub\\n")\n' | tee "$P/de25/tools/clock-ip.py" > "$P/de25/tools/stage1.py"
	echo "lint-a5: PASS" > "$P/lint.txt"; echo "port-check: passed" > "$P/port.txt"
	printf '#!/bin/sh\necho 8d88fc5aaa426942f63684d2a7cbc8acab82bb73\n' > "$P/bin/git"
	cp "$FX/fake-ip-deploy.sh" "$P/bin/ip-deploy"; cp "$FX/fake-quartus.sh" "$P/bin/q"
	chmod +x "$P/bin/"* "$P/de25/tools/"*.sh
	fit nes
}
# fit CORE: the reports the stub's next compile hands out
fit() { for k in syn fit sta; do cp "$FX/$1.$k.txt" "$P/next.$k"; done; }
build() { ( cd "$P" && PATH="$P/bin:$PATH" QUARTUS_RUN="$P/bin/q" DE25_BUILD_SLOTS=0 HASH="${H:-$HASH}" sh de25/tools/build.sh "$@" ); }
U=$P/output_files/T_DE25

a1() {
	V="sh $T/sta-verdict.sh"
	for c in menu memtest nes snes n64; do want 0 '^timing met$' "A1 $c's timing report" $V "$FX/$c.sta.txt"; done
	want 3 'NOT MET \(332148; Fail: Timing Closure, Recovery Summary\)' "A1 psx-casc5's" $V "$FX/psx-casc5.sta.txt"
	# each sign of a miss alone
	grep -v 332148 "$FX/psx-casc5.sta.txt" > "$O/v"; want 3 'NOT MET \(Fail: ' "A1 a miss with no 332148 line" $V "$O/v"
	sed 's/^\(;   Timing Closure\) ; Fail/\1 ; Pass/' "$O/v" > "$O/v2"
	want 3 'NOT MET \(Fail: Recovery Summary\)' "A1 a miss in an indented row alone" $V "$O/v2"
	{ cat "$FX/nes.sta.txt"; echo 'Critical Warning (332148): Timing requirements not met'; } > "$O/v"
	want 3 'NOT MET \(332148\)' "A1 a 332148 line alone" $V "$O/v"
	# a report that cannot say
	head -40 "$FX/nes.sta.txt" > "$O/v"; want 2 'not a whole' "A1 a truncated report" $V "$O/v"
	grep -v 'Timing Closure' "$FX/nes.sta.txt" > "$O/v"; want 2 'no readable Timing Closure' "A1 no Timing Closure row" $V "$O/v"
	want 2 'no timing report' "A1 no report" $V "$O/none"

	project
	want 0 'DONE \(check\.\.manifest\)' "A1 a build that meets timing" build
	for c in menu memtest snes n64 nes; do
		cp "$FX/$c.sta.txt" "$U.sta.rpt"; want 0 'timing met' "A1 --from reports, $c's timing" build --from reports
	done
	cp "$U.sta.rpt" "$O/sta"; rm "$U.sta.rpt"
	want 1 'the timing of this fit is not known' "A1 no timing report" build --from reports
	touch -d '2 hours ago' "$O/sta"; cp -p "$O/sta" "$U.sta.rpt"
	want 1 'is older than .*fit\.rpt' "A1 a timing report older than the fit" build --from reports
	want 1 'no .*T_DE25\.verdict' "A1 hash after a failed reports step" build --from hash

	project; cp "$FX/psx-casc5.sta.txt" "$P/next.sta"
	want 3 'TIMING NOT MET' "A1 a build that misses timing" build
	for s in asm pfg info reports hash manifest; do want 3 'TIMING NOT MET' "A1 --from $s after a miss" build --from $s; done
	want 3 'TIMING NOT MET' "A1 --from asm --to asm after a miss" build --from asm --to asm
	want 3 'TIMING NOT MET' "A1 --no-asm on a miss" build --from compile --no-asm

	# the image and its sof: K keeps the first build's files
	project; K=$O/keep; rm -rf "$K"
	build > "$O/log" 2>&1 || no "A1 the first build"
	cp -rp "$P/output_files" "$K"
	want 0 '' "A1 a second compile, stopped at asm" build --from compile --to asm
	want 1 'nothing ties an image|run pfg' "A1 --from reports then has no image" build --from reports
	for f in core.rbf rbf-name core.rbf.info pfg.log hash core.json; do
		[ ! -e "$U.$f" ] || no "A1 a new compile leaves T_DE25.$f"
	done
	cp -p "$K"/T_DE25.core.* "$K/T_DE25.rbf-name" "$K/T_DE25.pfg.log" "$K/T_DE25.hash" "$P/output_files/"
	want 1 'nothing ties an image' "A1 last week's image put back" build --from reports
	cp -p "$K/T_DE25.image" "$K/T_DE25.verdict" "$P/output_files/"
	for s in info reports hash manifest; do
		want 1 'was made from another' "A1 last week's image and its record, --from $s" build --from $s
	done
	want 0 'DONE' "A1 --from pfg makes a new one" build --from pfg
	printf x >> "$U.core.rbf"
	for s in info reports hash manifest; do want 1 'is not the image pfg wrote' "A1 a changed image, --from $s" build --from $s; done
	build --from pfg > "$O/log" 2>&1 || no "A1 --from pfg again"
	sed 's/^sof sha256 ./sof sha256 _/' "$U.verdict" > "$O/v"; cp "$O/v" "$U.verdict"
	want 1 "is another .*sof's" "A1 another sof's verdict" build --from hash
	echo "port-check: FAILED" > "$P/port.txt"
	want 1 'port-check.py --post .* fails' "A1 a failing check in the reports step" build --from reports
	want 1 'no .*T_DE25\.verdict' "A1 hash after it" build --from hash
	echo "port-check: passed" > "$P/port.txt"
	: > "$P/fail-compile"
	want 1 '' "A1 a compile that stops" build --from compile
	[ ! -e "$U.core.rbf" ] && [ ! -e "$U.sof" ] && ok "A1 it leaves no sof and no image" || no "A1 it leaves a sof or an image"
}

a2() {
	V="sh $T/sta-verdict.sh"; M=$O/minimig
	cat "$FX/nes.sta.txt" "$FX/minimig-g1e.log.txt" > "$M"
	for c in menu memtest nes snes n64; do
		$V "$FX/$c.sta.txt" > "$O/log" 2>&1
		if [ "$(cat "$O/log")" = "timing met" ]; then ok "A2 $c: no message, no clock without a constraint"; else no "A2 $c: $(sed -n 2p "$O/log")"; fi
	done
	want 1 'NOT APPLIED: 46 message' "A2 minimig-g1e's 46 lines" $V "$M"
	cp "$O/log" "$O/mlog"
	{ echo '# every one of them, with a comment'; sed -n 's/^  //p' "$O/mlog"; } > "$O/allow"
	want 0 '^timing met$' "A2 all 46 in the allow file" $V "$M" "$O/allow"
	sed '20d' "$O/allow" > "$O/allow1"; want 1 'NOT APPLIED: 1 message' "A2 45 of them" $V "$M" "$O/allow1"
	want 0 'note: .* lists a message this report does not have' "A2 an allow file with lines of no use" $V "$FX/nes.sta.txt" "$O/allow"
	want 2 'no allow file' "A2 an allow file that is not there" $V "$M" "$O/none"
	cat "$FX/psx-casc5.sta.txt" "$FX/minimig-g1e.log.txt" > "$O/v"
	want 1 'timing NOT MET' "A2 a miss and messages: the messages decide" $V "$O/v"
	# Quartus's own words for a constraint it dropped, and an SDC error
	one() { { cat "$FX/nes.sta.txt"; echo "$1"; } > "$O/v"; }
	one 'Warning (332174): Ignored filter at X_DE25.sdc(12): *|emu|gone* could not be matched with a register File: /w/X_DE25.sdc Line: 12'
	want 1 '^  Ignored filter at X_DE25\.sdc: \*\|emu\|gone\* could not be matched with a register$' "A2 332174" $V "$O/v"
	sed -n 's/^  //p' "$O/log" > "$O/allow1"; want 0 '' "A2 332174, allowed" $V "$O/v" "$O/allow1"
	one 'Warning (332049): Ignored set_false_path at X_DE25.sdc(9): Argument <from> is an empty collection File: /w/X_DE25.sdc Line: 9'
	want 1 'Ignored set_false_path' "A2 332049" $V "$O/v"
	one 'Error: de25.sdc: made up'; want 1 'de25.sdc: made up' "A2 an error an SDC posts" $V "$O/v"
	# clocks
	for k in Illegal Unconstrained; do
		sed "s/^; $k Clocks ; 0 ; 0 ;/; $k Clocks ; 1 ; 1 ;/" "$FX/nes.sta.txt" > "$O/v"
		want 1 "NOT CONSTRAINED: $k Clocks 1" "A2 one $k clock" $V "$O/v"
		grep -v "^; $k Clocks" "$FX/nes.sta.txt" > "$O/v"; want 2 'no Illegal Clocks or no' "A2 no $k Clocks row" $V "$O/v"
	done
	NODE='Warning (332060): Node: sys_top|emu|ce_pix was determined to be a clock but was found without an associated clock assignment.'
	one "$NODE"; want 1 '^  Node: sys_top\|emu\|ce_pix was' "A2 a 332060 line" $V "$O/v"

	project; cp "$M" "$P/next.sta"
	want 1 'a constraint is not applied' "A2 a build with minimig-g1e's messages" build
	want 1 'a constraint is not applied' "A2 --from asm after it" build --from asm
	want 1 'no .*T_DE25.sof' "A2 --from hash after it" build --from hash
	cp "$O/allow" "$P/de25/sdc_messages.allow"
	want 0 'DONE' "A2 --from asm with de25/sdc_messages.allow" build --from asm
	project; sed 's/^; Unconstrained Clocks ; 0 ; 0 ;/; Unconstrained Clocks ; 1 ; 1 ;/' "$FX/nes.sta.txt" > "$P/next.sta"
	echo "$NODE" >> "$P/next.fit"
	want 1 'Node: sys_top\|emu\|ce_pix was' "A2 a build with a clock that has no constraint" build
	project; fit n64; want 0 '335091' "A2 latches are listed, not a stop" build
}

[ $# -gt 0 ] || set -- A1 A2
for arm in "$@"; do
	case $arm in
		A1) a1;;
		A2) a2;;
		*) echo "usage: tb/de25/tools.sh [A1 ...] | F [NAME ...]" >&2; exit 2;;
	esac
done
if [ $fails -eq 0 ]; then echo "PASS tb/de25/tools.sh $*: $n cases"; else echo "FAIL tb/de25/tools.sh $*: $fails of $n"; exit 1; fi
