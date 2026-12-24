#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools' checks on saved reports, on the host: no Quartus, no container, no simulator (sh, awk, python3).
#   A1  build.sh's timing verdict and the image tied to its sof, through every --from step
#   A2  an SDC constraint that was not applied, and a clock without one, stop the build
#   A3  the expected HPS IO hash, a PLL site in bank 3A, lint before the compile, initial values in core files
#   A4  the DE10 project's SDC files and macros, PLL frequencies, the SDRAM pins' registers, the DDR ports' clocks
#   A5  Verilog that Quartus Prime Pro refuses in elaboration, against tools/elab.txt, and pll_audio's site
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
	I='Warning (332049): Ignored set_false_path at X_DE25.sdc(N): Argument <from> is an empty collection'
	{ cat "$FX/nes.sta.txt"; echo "$I" | sed 's/(N)/(9)/'; echo "$I" | sed 's/(N)/(9)/'; } > "$O/v"
	want 1 'NOT APPLIED: 1 message' "A2 one SDC line's message twice" $V "$O/v"
	sed -n 's/^  //p' "$O/log" > "$O/allow1"
	want 0 '^timing met$' "A2 the same, one line in the allow file" $V "$O/v" "$O/allow1"
	echo "$I" | sed 's/(N)/(90)/' >> "$O/v"
	want 1 'NOT APPLIED: 1 message' "A2 another SDC line with the same words" $V "$O/v" "$O/allow1"
	cat "$O/allow1" >> "$O/allow1.2"; cat "$O/allow1" >> "$O/allow1.2"
	want 0 '^timing met$' "A2 both, a line each" $V "$O/v" "$O/allow1.2"; rm "$O/allow1.2"
	# Quartus's own words for a constraint it dropped, and an SDC error
	one() { { cat "$FX/nes.sta.txt"; echo "$1"; } > "$O/v"; }
	one 'Warning (332174): Ignored filter at X_DE25.sdc(12): *|emu|gone* could not be matched with a register File: /w/X_DE25.sdc Line: 12'
	want 1 '^  Ignored filter at X_DE25\.sdc: \*\|emu\|gone\* could not be matched with a register$' "A2 332174" $V "$O/v"
	sed -n 's/^  //p' "$O/log" > "$O/allow1"; want 0 '' "A2 332174, allowed" $V "$O/v" "$O/allow1"
	one 'Warning (332049): Ignored set_false_path at X_DE25.sdc(9): Argument <from> is an empty collection File: /w/X_DE25.sdc Line: 9'
	want 1 'Ignored set_false_path' "A2 332049" $V "$O/v"
	one 'Warning (332054): Assignment set_clock_groups is accepted but has some problems at X_DE25.sdc(13): Argument -group with value [get_clocks { spi_sck}] contains zero elements File: /w/X_DE25.sdc Line: 13'
	want 1 '^  Assignment set_clock_groups is accepted .* at X_DE25\.sdc: Argument -group with value .* zero elements$' "A2 332054" $V "$O/v"
	# an SDC file not read to its end (these three texts are from memory: no saved 26.3 log has one)
	one 'Error (332000): ERROR: invalid command name "gone"'; want 1 '^  ERROR: invalid command' "A2 332000, a Tcl error" $V "$O/v"
	one 'Critical Warning (332008): Read_sdc failed due to errors in the SDC file'; want 1 '^  Read_sdc failed' "A2 332008" $V "$O/v"
	one "Critical Warning (332012): Synopsys Design Constraints File file not found: 'X_DE25.sdc'."; want 1 '^  .*file not found' "A2 332012" $V "$O/v"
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

a3() {
	project
	want 0 'HPS IO hash: the expected one' "A3 generation 1's hash" build
	B=BDC9C0E4${HASH#DF9589F2}
	H=$B; want 1 'is not the expected DF9589F2' "A3 another hash" build
	[ ! -e "$U.core.json" ] && ok "A3 and no manifest" || no "A3 a manifest for another hash"
	export DE25_EXPECT_HPS_IO_HASH="$B"; want 0 '' "A3 another hash, expected by name" build
	export DE25_EXPECT_HPS_IO_HASH=any; want 0 'any HPS IO hash is accepted' "A3 another hash, any accepted" build
	export DE25_EXPECT_HPS_IO_HASH="$HASH"; want 1 'is not the expected' "A3 another hash, generation 1's by name" build
	unset DE25_EXPECT_HPS_IO_HASH; H=$HASH

	# lint before the compile: on the sources, never on the reports of the build before
	project
	printf '#!/bin/sh\ncd "${0%%/*}/../.."; [ ! -e output_files ] || echo "lint-a5: read output_files"\ncat lint.txt\n! grep -q ERROR lint.txt\n' > "$P/de25/tools/lint-a5.sh"
	build --from check --to compile > "$O/log" 2>&1
	if [ -s "$U.prelint.txt" ] && ! grep -q 'read output_files' "$U.prelint.txt"; then ok "A3 lint runs before the compile, without output_files"
	else no "A3 lint before the compile: none, or it saw output_files"; fi
	[ ! -e "$P/output_files/.prelint" ] || no "A3 the directory of links is left"
	rm "$U.sof" "$U.syn.rpt" 2>/dev/null
	echo '  ERROR sys/x.sv:1: made up' > "$P/lint.txt"
	want 1 'lint-a5.sh fails on the sources' "A3 a lint error" build
	[ ! -e "$U.syn.rpt" ] && ok "A3 it stops before the compile" || no "A3 a compile ran after a lint error"
	want 0 '' "A3 a run without a compile does not lint" build --from check --to ipgen
	S='  LIST rtl/cpu.sv:93: (1) declared with an initial value inside an always/initial block: reg [2:0] st = 3'"'"'d4;'
	echo "$S" > "$P/lint.txt"
	want 1 '^rtl/cpu\.sv\|reg \[2:0\] st = 3' "A3 an ignored initial value in a core file" build
	echo '  LIST rtl/cpu.sv:93: (3) array m is written under 2 clocks (a, b)' > "$P/lint.txt"
	want 0 '' "A3 another listed rule does not stop it" build
	echo '  LIST rtl/cpu.sv:93: (1) Warning 16746 in output_files/T_DE25.syn.rpt: q is already implicitly declared' > "$P/lint.txt"
	want 0 '' "A3 nor does 16746" build --from reports
	W='  LIST rtl/cpu.sv:93: (1) Warning 16754 in output_files/T_DE25.syn.rpt: ignoring initial value of st'
	echo "$W" > "$P/lint.txt"
	want 1 '^rtl/cpu\.sv\|ignoring initial value of st$' "A3 a 16754 in a core file after synthesis" build --from reports
	printf '# why\nrtl/cpu.sv|ignoring initial value of st\n' > "$P/de25/init16754.allow"
	want 0 '' "A3 the same, allowed" build --from reports
	echo "$W 2" > "$P/lint.txt"
	want 1 'st 2$' "A3 another one, not allowed" build --from reports

	# two registers with the same text in one file, as many core tops have
	L=$(echo "$S" | sed 's/:93:/:900:/')
	printf '%s\n' "$S" "$L" "$S" > "$P/lint.txt"; A=$(echo "$S" | sed 's/^  LIST \([^:]*\):.*block: /\1|/')
	echo "$A" > "$P/de25/init16754.allow"
	want 1 '^rtl/cpu\.sv\|reg \[2:0\] st = 3' "A3 two registers with the same text, one line in the allow file" build --from check --to compile
	echo "$A" >> "$P/de25/init16754.allow"
	want 0 '' "A3 a line each (one site, listed twice, is one)" build --from check --to compile

	# the real lint-a5.sh's lines have the form build.sh reads them by (its other findings here are the missing baseline's)
	copy "$O/lint"; mkdir "$O/lint/output_files"
	sed -n '/^core_init() {/,/^}/p' "$O/lint/de25/tools/build.sh" > "$O/fn"
	cat >> "$O/lint/rtl/lfsr.v" <<'EOV'
module planted(input c, output reg q);
always @(posedge c) begin : b
	reg [2:0] st = 3'd4;
	st <= st + 1'd1; q <= st[2];
end
endmodule
EOV
	{ echo "Synthesis report"; echo "; Synthesis Messages ;"
		echo 'Warning (16754): Verilog HDL warning at lfsr.v(99): ignoring initial value of st File: /w/rtl/lfsr.v Line: 99'
		echo "Info: Quartus Prime Synthesis was successful. 0 errors, 1 warning"; } > "$O/lint/s.rpt"
	( cd "$O/lint" && de25/tools/lint-a5.sh --allow-missing --syn-report s.rpt > lint.out 2>&1 )
	want 1 '^rtl/lfsr\.v\|reg \[2:0\] st = 3.d4;?$' "A3 the real lint's line for a source" \
		sh -c 'die() { exit 1; }; . "$1"; cd "$2" && core_init lint.out' - "$O/fn" "$O/lint"
	grep -q '^rtl/lfsr\.v|ignoring initial value of st$' "$O/log" && ok "A3 the real lint's line for a 16754" || no "A3 the real lint's line for a 16754: $(cat "$O/log")"

	# a PLL site in bank 3A: the real port-check.py on the Template
	copy "$O/tpl"
	want 0 'passed, 0 findings' "A3 the Template" python3 -I "$O/tpl/de25/tools/port-check.py" --pre Template_DE25
	for s in N0 N84; do
		sed "s/IOPLL_X63_Y0_N91 /IOPLL_X63_Y53_$s /" Template_DE25.qsf > "$O/tpl/Template_DE25.qsf"
		want 1 "IOPLL_X63_Y53_$s -> .*bank 3A" "A3 a PLL at IOPLL_X63_Y53_$s" python3 -I "$O/tpl/de25/tools/port-check.py" --pre Template_DE25
	done
}
# copy DIR: this tree's sources (without tb and docs) with the tools under test
copy() {
	rm -rf "$1"; mkdir -p "$1/de25"
	cp -r sys rtl files.qip Template* "$1/"
	for f in de25/*; do case $f in de25/tools|de25/baseline) ;; *) cp -r "$f" "$1/de25/";; esac; done
	cp -r "$T" "$1/de25/tools"
}

# post CORE [FILE=TEXT ...]: port-check.py --post on the Template's sources with CORE's PLL files and saved reports, each
# FILE then holding TEXT; $E edits a report: "KIND:sed script" (fit, sta or syn)
post() {
	c=$1; shift; D=$O/post; copy "$D"; for k in fit sta syn; do cp "$FX/$c.$k.txt" "$D/r.$k.rpt"; done
	ips=
	case $c in
		nes) echo "85.909091 42.954545 21.477273 85.909091@6747ps" > "$D/de25/core_mhz";;
		snes) echo "85.909091 42.954545 21.477273 85.909091@6747ps" > "$D/de25/core_mhz";;
		menu) echo "100 100" > "$D/de25/core_mhz";;
		template) ;;
		minimig) echo "37 1 127 187 1 24 96 24@6000ps" > "$D/de25/core_up"
			echo "114.545455 28.636364 114.545455@6000ps" > "$D/de25/vid_mhz"; ips="up vid";;
		memtest) echo "249 4 110 79 1 22 22@4921ps" > "$D/de25/core_up"; echo 27 > "$D/de25/vid_mhz"; ips="up vid";;
		n64) echo "62.500000 93.750000 125.000000 62.500000@11500ps" > "$D/de25/core_mhz"; echo "0 229 6 49" > "$D/de25/vid_casc"
			echo 49.655172 > "$D/de25/vid_alt_mhz"; echo 48.627451 > "$D/de25/vid_alt2_mhz"
			echo 266.666667 > "$D/de25/ddr_fast_mhz"; ips="vid vid_alt vid_alt2";;
	esac
	for i in $ips; do echo "set_global_assignment -name IP_FILE de25/ip/de25_pll_$i.ip" >> "$D/Template_DE25.qsf"; done
	for x in "$@"; do printf '%b\n' "${x#*=}" > "$D/${x%%=*}"; done
	if [ -n "${E:-}" ]; then sed "${E#*:}" "$D/r.${E%%:*}.rpt" > "$D/e"; cmp -s "$D/e" "$D/r.${E%%:*}.rpt" && echo "tools.sh: the edit $E changes nothing" && return 9; cp "$D/e" "$D/r.${E%%:*}.rpt"; fi
	python3 -I "$D/de25/tools/port-check.py" --post Template_DE25 "$D/r.fit.rpt" "$D/r.sta.rpt"
}
# pre [FILE=TEXT ...]: port-check.py --pre on the Template with TEXT added to each FILE ("-FILE": removed first)
pre() {
	D=$O/pre; copy "$D"
	for x in "$@"; do f=${x%%=*}; case $f in -*) f=${f#-}; rm "$D/$f";; esac
		# Template.qsf has no newline at its end
		case $x in *=*) printf '\n%s\n' "${x#*=}" >> "$D/$f";; esac; done
	python3 -I "$D/de25/tools/port-check.py" --pre Template_DE25
}

a4() {
	# (a) the DE10 project
	Q=Template.qsf; M=de25/macro_disposition; V=de25/de10_revision; G="set_global_assignment -name"
	want 0 'Template.qsf, 4 files read' "A4 the Template" pre
	want 1 'no de25/de10_revision: .*\(one of: Template\)' "A4 no de10_revision" pre "-$V"
	want 1 'not one revision name' "A4 two names in it" pre "$V=Other"
	want 1 'Gone.qsf is not there' "A4 a revision that is not there" pre "-$V=Gone"
	want 1 'is the DE25 project' "A4 the DE25 project named as the DE10's" pre "-$V=Template_DE25"
	want 1 'extra.sdc \(Template.qsf:[0-9]+\): a DE10 SDC_FILE' "A4 an SDC file in the DE10 qsf (PC88's case)" pre "$Q=$G SDC_FILE extra.sdc"
	want 0 'extra.sdc dropped' "A4 the same, with its line" pre "$Q=$G SDC_FILE extra.sdc" "de25/sdc_disposition=extra.sdc|dropped|a test"
	want 1 'extra.sdc is not an SDC_FILE of the DE10 project' "A4 a stale SDC line" pre "de25/sdc_disposition=extra.sdc|dropped|a test"
	want 1 'more/c.sdc \(more.qip:' "A4 an SDC file of a qip the qsf lists" pre "$Q=$G QIP_FILE more.qip" "more.qip=$G SDC_FILE [file join \$::quartus(qip_path) more c.sdc ]"
	want 0 'Template.sdc dropped' "A4 a DE10 source file under Quartus's own directory (Jaguar's case)" pre "$Q=$G VERILOG_FILE [file join \$::quartus(quartus_rootpath) .. ip x.v]"
	want 1 'files_de25.qip:[0-9]+: lists the SDC file de25/gone.sdc, which is not there' "A4 an SDC file the DE25 lists, not there" pre "de25/files_de25.qip=$G SDC_FILE [file join \$::quartus(qip_path) gone.sdc]"
	want 1 'sets the macro CHEAT=1, the DE25 build does not' "A4 a DE10 macro left out (MegaDrive's case)" pre "$Q=$G VERILOG_MACRO \"CHEAT=1\""
	want 1 'sets the macro CHEAT=1' "A4 one in a sourced file" pre "$Q=source conf.tcl" "conf.tcl=$G VERILOG_MACRO \"CHEAT=1\""
	want 0 'CHEAT not set' "A4 a DE10 macro with its line" pre "$Q=$G VERILOG_MACRO \"CHEAT=1\"" "$M=CHEAT|not set|a test"
	want 0 'CHEAT set' "A4 a DE10 macro the DE25 qsf sets" pre "$Q=$G VERILOG_MACRO \"CHEAT=1\"" "Template_DE25.qsf=$G VERILOG_MACRO CHEAT"
	want 1 'DE25 build sets 2: ' "A4 set to another value" pre "$Q=$G VERILOG_MACRO \"N=1\"" "Template_DE25.qsf=$G VERILOG_MACRO \"N=2\""
	want 0 'N other value' "A4 another value, with its line" pre "$Q=$G VERILOG_MACRO \"N=1\"" "Template_DE25.qsf=$G VERILOG_MACRO \"N=2\"" "$M=N|other value|a test"
	want 1 'CHEAT is not a macro of the DE10 project' "A4 a stale macro line" pre "$M=CHEAT|not set|a test"
	want 1 'is neither "not set" nor' "A4 a macro line with another word" pre "$Q=$G VERILOG_MACRO CHEAT" "$M=CHEAT|dropped|a test"
	want 1 'names a file this cannot work out' "A4 a source line with a variable (PCXT's case)" pre "$Q=source \$prof" "prof.tcl=$G VERILOG_MACRO \"CHEAT=1\""
	want 1 'sets the macro CHEAT=1' "A4 the same, its file named in de10_revision" pre "$Q=source \$prof" "prof.tcl=$G VERILOG_MACRO \"CHEAT=1\"" "$V=source prof.tcl"
	want 1 'a line this cannot read: source a.tcl b' "A4 a source line it cannot read" pre "$Q=source a.tcl b"
	want 1 'a line this cannot read: if ' "A4 a macro inside a one-line if" pre "$Q=if {1} { $G VERILOG_MACRO \"CHEAT=1\" }"
	want 1 'reads gone.tcl, which is not there' "A4 a sourced file that is not there" pre "$Q=source gone.tcl"

	# (d) to (f) on the seven saved builds, then doctored
	E=
	for c in "nes:5 PLL:36 driven:DDRAM_CLK 21.48" "snes:5 PLL:36 driven:DDRAM_CLK 85.91" "memtest:5 PLL:38 driven:no DDR port" \
		"n64:9 PLL:38 driven:DDRAM2_CLK \(ddr_ll\) 125.00" "menu:3 PLL:does not use the SDRAM:DDRAM_CLK 100.00" \
		"template:2 PLL:does not use the SDRAM:no DDR port" \
		"minimig:8 PLL:driven:DDRAM_CLK 113.50 MHz, DDRAM_CLK 114.55 MHz, DDRAM2_CLK 113.50 MHz, DDRAM2_CLK 114.55"; do
		core=${c%%:*} l=${c#*:}; want 0 'passed, 0 findings' "A4 $core's fit" post "$core"
		for t in "${l%%:*}" "$(echo "$l" | cut -d: -f2)" "${l##*:}"; do
			grep -Eq -- "info \([def]\).*$t" "$O/log" || no "A4 $core: no info line with '$t'"; done
	done
	A=de25/pll_accept; I=de25/sdram_io.allow; C=de25/core_mhz
	N="85.909091 42.954545 21.477273 85.909091"
	want 1 'output 1 is 42.954545 MHz .* asks for 42.984545' "A4 a mistyped digit" post nes "$C=85.909091 42.984545 21.477273 85.909091@6747ps"
	want 0 'passed' "A4 the nearest one accepted" post nes "$C=85.909091 42.984545 21.477273 85.909091@6747ps" "$A=de25_pll_core | 1 | 42.954545 | a test"
	want 1 'asks for 42.900000' "A4 another one accepted than the fit has" post nes "$C=85.909091 42.984545 21.477273 85.909091@6747ps" "$A=de25_pll_core|1|42.9|a test"
	want 1 'no output 7' "A4 an accepted output that is not there" post nes "$A=de25_pll_core|7|42.9|a test"
	want 1 'output 3 is .* at 6746 ps, .* at 5747 ps' "A4 another phase" post nes "$C=$N@5747ps"
	want 0 'passed' "A4 a phase one period on" post nes "$C=$N@18387ps"
	want 1 'has 4 outputs in the fit report, de25/ asks for 3' "A4 an output too many" post nes "$C=85.909091 42.954545 21.477273"
	want 0 'passed' "A4 an output nothing uses, left out of the fit report" post nes "$C=85.909091 60 42.954545 21.477273 85.909091@6747ps"
	want 1 'de25_pll_core output 0 is 101.606406' "A4 a cascade with another counter" post memtest "de25/core_up=249 4 110 79 1 23 22@4921ps"
	want 1 'de25_pll_vid output 0 is 48.681972' "A4 a video cascade with another M" post n64 "de25/vid_casc=0 230 6 49"

	E='fit:/^; SDRAM_DQ\[3\] /s/ yes ; yes ; yes / no ; yes ; yes /'
	want 1 'SDRAM_DQ\[3\] has no input register in' "A4 a DQ pin without its input register" post nes
	want 0 '1 without a register and allowed' "A4 the same, allowed" post nes "$I=SDRAM_DQ[3]|a test"
	E='fit:/^; SDRAM_DQ\[3\] /s/ yes ; yes ; yes / yes ; yes ; no /'
	want 1 'SDRAM_DQ\[3\] has no output enable register' "A4 a DQ pin without its enable register" post nes
	E='fit:/^; SDRAM_A\[10\] /s/ ; yes ; no ; / ; no ; no ; /'
	want 1 'SDRAM_A\[10\] has no output register' "A4 an address pin without its output register" post nes
	E='syn:/SDRAM_nCS"/d'
	want 1 'SDRAM_nCS has no output register' "A4 a pin with no register that synthesis does not call constant" post nes
	E='fit:/^; SDRAM_DQ\[3\] /d'
	want 1 '15 SDRAM_DQ pins' "A4 a pin table without a DQ pin" post nes
	E='syn:/SDRAM_CLK/d'
	want 1 'SDRAM_DQ\[0\] has no input' "A4 a running SDRAM_CLK with 16 idle DQ pins" post menu
	E='syn:/SDRAM_CLK"/d'
	want 1 'SDRAM_DQ\[0\] has no input' "A4 16 idle DQ pins, and synthesis does not call SDRAM_CLK disabled" post template
	E='fit:/^; SDRAM_CLK /s/ no ; no ; 2 ; no ; yes ; / no ; no ; 2 ; no ; no ; /'
	want 1 'SDRAM_DQ\[0\] has no input' "A4 16 idle DQ pins, and an SDRAM_CLK the fit drives" post template
	E='fit:/^; SDRAM_DQ\[3\] /s/ ; 0 ; 0 ; no ; / ; 1 ; 0 ; no ; /'
	want 1 'SDRAM_DQ\[3\] has no input and' "A4 a disabled SDRAM_CLK, and a DQ pin the core reads" post template
	E=''
	want 1 'a stale line' "A4 an allowed pin that has its registers" post nes "$I=SDRAM_DQ[3]|a test"

	E='sta:/de25_pll_core_outclk0 ; Generated/s/ 85.91 MHz/ 171.82 MHz/'
	want 1 'DDRAM_CLK is .*outclk0 at 171.82 MHz: above 160' "A4 a DDRAM_CLK too fast" post snes
	E='sta:/de25_pll_core_outclk2 ; Generated/s/ 125.0 MHz/ 266.67 MHz/'
	want 1 'above 160 MHz' "A4 266.67 MHz: too fast for ddr_axi4 ..." post n64
	grep -q 'above 266' "$O/log" && no "A4 ... and not for ddr_ll" || ok "A4 ... and not for ddr_ll"
	E='sta:/de25_pll_core_outclk2 ; Generated/s/ 125.0 MHz/ 300.0 MHz/'
	want 1 'DDRAM2_CLK \(ddr_ll\) is .* at 300.00 MHz: above 266' "A4 300 MHz on ddr_ll" post n64
	E='sta:/p_ram1|f_cmd|g_x.ddrf_w_lwgray/s/ ; sys_top|emu|pll[^ ]* ; / ; ; /'
	want 1 'no CDC row' "A4 a port whose clock no row names" post snes
	# Minimig's DDRAM_CLK comes from a clock switch (PAL, NTSC): two clocks in one cell
	E='sta:/de25_pll_vid_outclk0 ; Generated/s/ 114.55 MHz/ 171.82 MHz/'
	want 1 ' DDRAM_CLK is .*pll_vid_outclk0 at 171.82 MHz: above 160' "A4 only the second of a switched port's clocks too fast" post minimig
	E='sta:/de25_pll_core_outclk0 ; Generated/s/ 113.5 MHz/ 171.82 MHz/'
	want 1 ' DDRAM_CLK is .*pll_core_outclk0 at 171.82 MHz: above 160' "A4 only the first" post minimig
	E='sta:/p_ram1|f_cmd|g_x.ddrf_w_lwgray/s/de25_pll_vid_outclk0/gone_outclk0/'
	want 1 'gone_outclk0 in the CDC row, which the Clocks panel does not list' "A4 one of them unknown" post minimig
	E=''

	# the IP's own message, before the compile
	project; cp "$FX/nes.ipgen.txt" "$P/ipgen.txt"
	want 0 'DONE' "A4 nes's IP messages: phases, and pll_audio" build --from check --to compile
	echo '2026.12.24.04:25:30 Warning: de25_pll_core.de25_pll_core: Able to implement PLL - Actual outclk frequency 2 differs from requested setting' >> "$P/ipgen.txt"
	want 1 '^build.sh: de25_pll_core\|2 misses' "A4 a core frequency the PLL cannot make" build --from check --to ipgen
	want 1 'no de25/ip/inputs.sha256' "A4 a compile after it" build --from compile
	echo 'de25_pll_core | 1 | 42.9 | another output' > "$P/de25/pll_accept"
	want 1 'de25_pll_core\|2 misses' "A4 with another output accepted" build --from check --to ipgen
	echo 'de25_pll_core | 2 | 21.4 | a test' >> "$P/de25/pll_accept"
	want 0 'de25_pll_core\|2 misses its frequency, accepted' "A4 with this one accepted" build --from check --to ipgen
}

# lint LINE FILE...: the real lint-a5.sh on a copy of the Template with LINE added to each FILE
lint() {
	D=$O/lint5; copy "$D"; l=$1; shift
	for f in "$@"; do printf '\n%b\n' "$l" >> "$D/$f"; done
	"$D/de25/tools/lint-a5.sh" --allow-missing
}
a5() {
	want 0 '^187 modules, 0 wrong$' "A5 the rules against what Quartus said of each module" python3 -I "$FX/elab.py" "$T" "$FX/elab.txt"
	C='always @(posedge clk) begin x[0] = d; x[1] <= x[0]; x[2] <= x[1]; end'
	V='module planted #(parameter P = 0) (input clk, input d, input r, output reg [2:0] x);'
	want 0 'lint-a5: PASS' "A5 the Template" lint '' rtl/lfsr.v
	want 1 'ERROR rtl/lfsr.v:[0-9]+: \(E\) x has = \(line [0-9]+\) and <= .* 13361$' "A5 a mixed variable in a core file" lint "$V\n$C\nendmodule" rtl/lfsr.v
	want 1 'ERROR sys/osd.v:[0-9]+: \(E\)' "A5 one in a shared file" lint "$V\n$C\nendmodule" sys/osd.v
	want 0 'lint-a5: PASS' "A5 one the build does not read" lint "\`ifndef MISTER_DE25\n$V\n$C\nendmodule\n\`endif" rtl/lfsr.v
	want 1 '\(E\).* 13361$' "A5 one a macro with arguments writes" lint "\`define SHIFT(a,b) a[1] <= b[0]; a[2] <= b[1];\n$V\nalways @(posedge clk) begin x[0] = d; \`SHIFT(x,x) end\nendmodule" rtl/lfsr.v
	want 0 'LIST rtl/lfsr.v:[0-9]+: \(E\).* 13361, if the parameter' "A5 one under a parameter is listed" \
		lint "$V\nalways @(posedge clk) begin if (P) x = 0; else x <= d; x[2] <= x[0]; end\nendmodule" rtl/lfsr.v
	want 1 '\(E\).* 13224$' "A5 an assignment above the reset test" lint "$V\nreg y;\nalways @(posedge clk or negedge r) begin y = d; if (!r) x <= 0; else x <= y; end\nendmodule" rtl/lfsr.v
	want 1 '\(E\) a net.* 25542$' "A5 a register named NULL" lint "$V\nreg NULL;\nendmodule" rtl/lfsr.v
	want 0 'LIST rtl/lfsr.v:[0-9]+: an always block it cannot read .*: \(E\) not checked|LIST rtl/lfsr.v: a file it cannot read' "A5 what it cannot read is listed" \
		lint "$V\nalways @(posedge clk) begin do x <= d; while (r); end\nendmodule" rtl/lfsr.v

	# pll_audio: the Template's site, an HVIO site on CLK_50M, and the same with the fabric memory (its reference is clk_br)
	S='set_location_assignment IOPLL_X121_Y6_N846 -to'
	want 1 '\(P\) Template_DE25.qsf places pll_audio at IOPLL_X121_Y6_N846' "A5 pll_audio at an HVIO site" lint "$S \"sys_top|pll_audio|de25_pll_audio|tennm_ph2_iopll\"" Template_DE25.qsf
	want 1 '\(P\) Template_DE25.qsf places pll_audio' "A5 the same with a wildcard" lint "$S {*pll_audio*}" Template_DE25.qsf
	want 0 'lint-a5: PASS' "A5 another PLL there" lint "$S \"sys_top|emu|pll2|x\"" Template_DE25.qsf
	want 0 'lint-a5: PASS' "A5 pll_audio at an IO96B site" lint 'set_location_assignment IOPLL_X63_Y0_N84 -to "sys_top|pll_audio|x"' Template_DE25.qsf
	for m in DDRAM2 DDRAM2_CPU LP4B_PROBE; do
		want 0 'lint-a5: PASS' "A5 pll_audio at an HVIO site with MISTER_DE25_$m" lint "$S \"sys_top|pll_audio|x\"\nset_global_assignment -name VERILOG_MACRO \"MISTER_DE25_$m=1\"" Template_DE25.qsf
	done
}

[ $# -gt 0 ] || set -- A1 A2 A3 A4 A5
for arm in "$@"; do
	case $arm in
		A1) a1;;
		A2) a2;;
		A3) a3;;
		A4) a4;;
		A5) a5;;
		*) echo "usage: tb/de25/tools.sh [A1 ...] | F [NAME ...]" >&2; exit 2;;
	esac
done
if [ $fails -eq 0 ]; then echo "PASS tb/de25/tools.sh $*: $n cases"; else echo "FAIL tb/de25/tools.sh $*: $fails of $n"; exit 1; fi
