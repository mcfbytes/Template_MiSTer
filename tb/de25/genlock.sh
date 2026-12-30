#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Genlock, vsync_adjust=2 at a fixed pixel clock (docs/DE25-GENLOCK.md): sys/de25/de25_genlock.sv and de25_pclk's choice.
#   T  genlock_tb, full-scale frames on ascal's sweep: the modes, +-1000 ppm, a stop, a rate step, mode changes, refusals
#   A  ascal_gl_tb, the real scaler (GHDL's netlist): the sweep model equals it, and no frame is torn with one buffer
#   P  pclk_gen_tb (Icarus): the way's choice, the register words, three buffers at every stop
#   N  without MISTER_DE25_GENLOCK, de25_pclk and sys_top_de25 are BASE's token for token (iverilog -E); BASE has no Genlock
#   F  planted faults, each of which must turn its run red
# usage: tb/de25/genlock.sh [T|A|P|N|F ...]   (default all)   T alone may be followed by scenarios: T vga p480,+ph=450
# env:   DE25_VL_IMAGE (default genlock-vl:local) an image with verilator >= 5, a C++ compiler, iverilog >= 12 and python3;
#        DE25_TB_JOBS (4); DE25_TB_MUT, the faults of F by name (an extended regular expression); BASE (ce70f9a). A needs ghdl on the host, or tb/out/genlock/ascal_nl.v from an earlier run
set -eu
cd "$(dirname "$0")/../.."
O=tb/out/genlock
mkdir -p "$O"
if [ -z "${DE25_TB_INNER:-}" ]; then
	if command -v ghdl >/dev/null && { [ ! -f "$O/ascal_nl.v" ] || [ sys/ascal.vhd -nt "$O/ascal_nl.v" ]; }; then
		ghdl --synth --std=08 -frelaxed -Wno-hide --out=verilog -gRAMBASE=00000000000000000000000000000000 \
			-gRAMSIZE=00000000100000000000000000000000 -gN_BURST=256 -gOHRES=2048 -gN_AW=28 -gN_DW=128 -gFRAC=8 \
			-gPALETTE2=false sys/ascal.vhd -e ascal > "$O/nl.tmp" 2> "$O/ghdl.log" && mv "$O/nl.tmp" "$O/ascal_nl.v"
	fi
	for f in de25_pclk sys_top_de25; do git show "${BASE:-ce70f9a}:sys/de25/$f.sv" > "$O/base_$f.sv"; done
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_JOBS="${DE25_TB_JOBS:-4}" -e DE25_TB_MUT="${DE25_TB_MUT:-}" -v "$PWD:/w" -w /w \
		"${DE25_VL_IMAGE:-genlock-vl:local}" sh tb/de25/genlock.sh "$@"
fi
J=${DE25_TB_JOBS:-4}
G=tb/de25/genlock
D="-DMISTER_DE25=1 -DMISTER_LW=1"
SCS="rf_fp rf_nb rf_rate rf_fast rf_vrr vga,+ph=450 svga xga sxga p576 p480 p720 rb p60 p60i p60hi,+ph=850 p60pal,+ph=280 p50 p50i full box
 m1000,+ph=450 p1000,+ph=550 stop rate mode step ppm"
[ -f "$O/board.memh" ] || sed -n 's/^[0-9A-F][0-9A-F]: //p' tb/de25/si5332/board-dump-100k.txt | tr ' ' '\n' | grep -v '^$' > "$O/board.memh"
vl() {   # top directory genlock-source tb-source extra: a verilated bench in $O/directory
	verilator --cc --exe --build --timing -j "$J" -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
		-Wno-MULTIDRIVEN -Wno-COMBDLY -Wno-INITIALDLY $D --top-module "$1" -Mdir "$O/$2" -o vsim \
		-MAKEFLAGS "OPT_FAST=-O3 OPT_SLOW=-O1 OPT_GLOBAL=-O3" -CFLAGS "-DTB_TOP=V$1 -DTB_TOP_H='<V$1.h>'" \
		sys/lw_cdc.sv "$3" $G/sweep_model.sv "$4" ${5:-} $G/main.cpp > "$O/$2.build" 2>&1
}
pg() {   # scenario name genlock-source pclk-source: pclk_gen_tb's run
	iverilog -g2012 -Wimplicit $D -DMISTER_DE25_GENLOCK=1 -DSC_"$1"=1 -DBOARD_MEMH="\"$O/board.memh\"" -I sys/de25 -o "$O/$2.vvp" \
		-s pclk_gen_tb $G/pclk_gen_tb.sv $G/sweep_model.sv tb/de25/pclk/iopll_avl_model.sv tb/de25/si5332/si5332_model.sv \
		tb/de25/si5332/i2c_slave_model.sv "$3" "$4" sys/de25/de25_pll_seq.sv sys/de25/de25_vadj.sv sys/de25/de25_i2c_host.sv \
		sys/de25/de25_i2c_guard.sv sys/de25/de25_i2c_tguard.sv sys/de25/de25_fcount.sv sys/lw_cdc.sv > "$O/$2.log" 2>&1 &&
		! grep -q 'implicit definition' "$O/$2.log" && vvp -n "$O/$2.vvp" >> "$O/$2.log" 2>&1
}
good() { grep -q '^PASS' "$1" && ! grep -q 'FAIL' "$1"; }
fail=0
verdict() {   # name log
	if good "$2"; then grep -v '^- \|finish' "$2"; else echo "FAIL $1 ($2)"; grep 'FAIL\|rror' "$2" | head -8; fail=1; fi
}

# each: name | run | file | sed script
faults() { cat <<'EOT'
visible|vga|sys/de25/de25_genlock.sv|s/t <= vb ?/t <= 1'b1 ?/
extraline|vga|tb/de25/genlock/genlock_tb.sv|s/\.vtotal(vt0)/.vtotal(vt0 + 12'(lock))/
sign|vga|sys/de25/de25_genlock.sv|s/co <= e >>> 2;/co <= -(e >>> 2);/
nophase|vga|sys/de25/de25_genlock.sv|s/f_near <= .*/f_near <= 1'b1; f_big <= 1'b0;/
hsync|vga|sys/de25/de25_genlock.sv|s/ln : cur_h) - hb;/cur_h : cur_h) - hb;/
porch|p60hi,+ph=850|sys/de25/de25_genlock.sv|s/^wire        nclamp = .*/wire nclamp = 1'b0;/
remainder|vga|sys/de25/de25_genlock.sv|s/22'(r2 >>> 1) + 22'(co)/22'(co)/
nostop|stop|sys/de25/de25_genlock.sv|s/if ((i_lost || !ofr_ok)/if ((1'b0)/
norate|rate|sys/de25/de25_genlock.sv|s/if (f_jump || f_out)/if (1'b0)/
nomode|mode|sys/de25/de25_genlock.sv|s/raw_q != raw_s/1'b0/
nostep|step|sys/de25/de25_genlock.sv|s/m_step == 7'd0 ? STEP_DEF : m_step; end/STEP_DEF; end/
novrr|rf_vrr|sys/de25/de25_genlock.sv|s/m_vrr ? W_VRR/1'b0 ? W_VRR/
nolimit|rf_fast|sys/de25/de25_genlock.sv|s/|| fp < \$signed({2'b00, FP_MIN})/|| 1'b0/;s/if (sel \&\& nclamp)/if (1'b0)/
torn|A|sys/de25/de25_genlock.sv|s/e_a <= \$signed({1'b0, cap}) -/e_a <= -24'sd16000 + $signed({1'b0, cap}) -/;s/e <= e_wrap ? e_a : \$signed({1'b0, cap});/e <= e_wrap ? e_a : $signed({1'b0, cap}) - 24'sd16000;/
notgated|GEN_ABSENT|sys/de25/de25_pclk.sv|s/pix_s && g_lkd));/pix_s));/
wayreset|GEN_ABSENT|sys/de25/de25_pclk.sv|s/if (rst) begin g_way <= 2'd0;/if (rst) begin g_way <= g_way;/
nowhy|GEN_ABSENT|sys/de25/de25_pclk.sv|s/n_frm, 1'b0, g_why,/n_frm, 1'b0, 4'd0,/
nofallback|GEN_ABSENT|sys/de25/de25_pclk.sv|s/adj_req \& !lowlat \& !g_can,/1'b0,/
gluedway|GEN_CHIP|sys/de25/de25_pclk.sv|s/wire        w_clk = g_way != 2'd2 \&\&/wire        w_clk =/
EOT
}
[ $# -gt 0 ] || set -- T A P N F
while [ $# -gt 0 ]; do
	arm=$1; shift
	case $arm in
	T)
		scs=""; while [ $# -gt 0 ] && [ "${#1}" -gt 1 ]; do scs="$scs $1"; shift; done
		vl genlock_tb obj sys/de25/de25_genlock.sv $G/genlock_tb.sv || { echo "FAIL T: build ($O/obj.build)"; exit 1; }
		echo ${scs:-$SCS} | tr ' ' '\n' | xargs -P "$J" -I{} sh -c \
			'n=$(echo {} | cut -d, -f1); p=$(echo {}, | cut -d, -f2); '"$O"'/obj/vsim +sc=$n $p > '"$O"'/$n.log 2>&1 || true'
		for s in ${scs:-$SCS}; do verdict "T $s" "$O/${s%%,*}.log"; done;;
	A)
		[ -f "$O/ascal_nl.v" ] || { echo "FAIL A: DID NOT RUN: no $O/ascal_nl.v (ghdl on the host makes it)"; fail=1; continue; }
		vl ascal_gl_tb obj_a sys/de25/de25_genlock.sv $G/ascal_gl_tb.sv "$O/ascal_nl.v" || { echo "FAIL A: build ($O/obj_a.build)"; exit 1; }
		"$O/obj_a/vsim" > "$O/ascal.log" 2>&1 || true; verdict A "$O/ascal.log";;
	P)
		for s in GEN_ABSENT GEN_CHIP; do pg $s $s sys/de25/de25_genlock.sv sys/de25/de25_pclk.sv & done; wait
		for s in GEN_ABSENT GEN_CHIP; do verdict "P $s" "$O/$s.log"; done;;
	N)
		for f in de25_pclk sys_top_de25; do
			for m in "" "-DMISTER_DE25_VIDEO=1" "-DMISTER_DE25_VIDEO=1 -DMISTER_DE25_SI5332=1" "-DMISTER_DE25_VIDEO=1 -DMISTER_DE25_SI5332=1 -DMISTER_OCRAM=1 -DMISTER_DE25_RATES=1"; do
				for v in base new; do
					src=sys/de25/$f.sv; [ $v = base ] && src=$O/base_$f.sv
					iverilog -E $D $m -DDE25_PIX_TX_PS=5555 -I. -Isys/de25 -o "$O/$v.e" "$src" 2> "$O/$v.err" || true
					grep -v '^`line' "$O/$v.e" | tr -s ' \t\n' '\n' > "$O/$v.tok"
				done
				if [ -s "$O/base.tok" ] && cmp -s "$O/base.tok" "$O/new.tok"; then echo "PASS N $f [$m]: $(wc -l < "$O/new.tok") words, the base's"
				else echo "FAIL N $f [$m]: differs without the macro"; fail=1; fi
			done
		done;;
	F)
		faults | grep -E "^(${DE25_TB_MUT:-.*})\|" > "$O/faults.txt"; : > "$O/faults.res"
		one() {   # one line of the list
			n=$(echo "$1" | cut -d'|' -f1); run=$(echo "$1" | cut -d'|' -f2); f=$(echo "$1" | cut -d'|' -f3); scr=$(echo "$1" | cut -d'|' -f4-)
			m=$O/F_$n.sv; sed -e "$scr" "$f" > "$m"
			if cmp -s "$m" "$f"; then echo "FAIL F $n: the mutation changes nothing"; return; fi
			g=sys/de25/de25_genlock.sv t=$G/genlock_tb.sv p=sys/de25/de25_pclk.sv
			case $f in *genlock_tb.sv) t=$m;; *pclk.sv) p=$m;; *) g=$m;; esac
			case $run in
				GEN_*) pg "$run" "F_$n" "$g" "$p" || true;;
				A) J=1; vl ascal_gl_tb "F_$n" "$g" $G/ascal_gl_tb.sv "$O/ascal_nl.v" && "$O/F_$n/vsim" > "$O/F_$n.log" 2>&1 || true;;
				*) J=1; vl genlock_tb "F_$n" "$g" "$t" && timeout 900 "$O/F_$n/vsim" +sc="${run%%,*}" "${run#*,}" > "$O/F_$n.log" 2>&1 || true;;
			esac
			if [ ! -s "$O/F_$n.log" ] || grep -q 'rror' "$O/F_$n.log"; then echo "FAIL F $n: did not build or run"
			elif grep -q '^  FAIL' "$O/F_$n.log"; then echo "ok   F $n: red in $run: $(grep -m1 '^  FAIL' "$O/F_$n.log" | cut -c8-150)"
			else echo "FAIL F $n: SURVIVED $run"; fi
		}
		i=0
		while IFS= read -r l; do
			one "$l" >> "$O/faults.res" & i=$((i + 1)); [ $((i % J)) -eq 0 ] && wait
		done < "$O/faults.txt"
		wait; sort "$O/faults.res"; grep -q '^FAIL' "$O/faults.res" && fail=1;;
	*) echo "usage: tb/de25/genlock.sh [T [scenario...]|A|P|N|F ...]" >&2; exit 2;;
	esac
done
[ $fail -eq 0 ] && echo "PASS tb/de25/genlock.sh" || { echo "FAIL tb/de25/genlock.sh"; exit 1; }
