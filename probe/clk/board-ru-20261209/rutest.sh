#!/bin/sh
# Board test of route A's reconfigurable pll_pix (fit 10): load, lock, counter changes measured against BF23.
set -u
P=0x20012200   # pll_cfg_de25 debug window
S="sh /media/fat/rutest/si5332.sh"
r() { devmem $(printf '0x%08X' $((P + 4 * $1))) 32; }
w() { devmem $(printf '0x%08X' $((P + 4 * $1))) 32 $2; }
cyc() { t=$1; h=$(( (t + 1) / 2 )); l=$(( t / 2 )); printf '0x%X' $(( (t & 1) << 17 | h << 8 | l )); }
st() { s=$(( $(r 0) )); printf 'pll_cfg status 0x%08X: busy %d locked %d timeout %d verifyfail %d state %d; counts 0x%08X\n' $s $((s&1)) $((s>>1&1)) $((s>>2&1)) $((s>>3&1)) $((s>>4&15)) $(( $(r 11) )); }
mode() {   # M N C expected-MHz
	echo "== M $1 N $2 C $3 (expect $4 MHz)"
	w 8 $(cyc $1); w 9 $(cyc $2); w 10 $(cyc $3); w 12 1
	i=0; while [ $(( $(r 0) & 1 )) -eq 1 ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done
	sleep 0.5; st
	$S measure 24 2>&1 | sed 's/V16 = /pll_pix = /'
}
echo "## load"; killall MiSTer 2>/dev/null; sleep 1
cp /media/fat/rutest/Probe_CLK_RU_DE25.core.rbf /run/fpga/ru.core.rbf
echo ru.core.rbf > /sys/class/misc/de25-fpga-load/load; sleep 5
cat /sys/class/fpga_manager/fpga0/state; devmem 0x20010000; devmem 0x20010014 32 1; sleep 2
$S status
echo "## initial (compiled 297/5/20 = 148.5)"; st; $S locks; $S measure 24 2>&1 | sed 's/V16 = /pll_pix = /'
mode 297 5 40 74.25
mode 216 4 100 27
mode 208 4 40 65
mode 192 4 32 75
mode 297 5 20 148.5
echo "## end"; $S locks; $S status | grep -E 'bus writes|identity|plan|trim'
