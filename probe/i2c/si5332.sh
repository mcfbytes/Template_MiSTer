#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25 I2C probe v2's host tool (probe/i2c/README.md): register reads of the Si5332 on CAM_I2C, and the
# scratch-register write test. Root on the board, busybox sh + devmem, with the v2 probe core loaded and released.
# usage: si5332.sh status | read <reg> [n] | dump [file] [--multi] [--full] | scratch-test | guard-test | recover
#   env: SI_ADDR (default 0x6A), SI_SLOW=1 for 50 kHz (default 100 kHz)
set -eu
B=$((0x20012100))          # LW bridge 0x2000_0000 + scan-out page 0x1_2000 + 0x100
KEY=0x53435257             # "SCRW": arms the next transaction's data writes; every transaction relocks
A=$(( ${SI_ADDR:-0x6A} ))
SLOW=${SI_SLOW:-0}

rd() { v=$(devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32); echo $((v)); }
wr() { devmem "$(printf '0x%08X' $((B + 4 * $1)))" 32 "$(printf '0x%08X' $(($2)))"; }
die() { echo "si5332.sh: $*" >&2; exit 1; }
hex2() { printf '%02X' $(($1)); }
hex8() { printf '%08X' $(($1)); }

# the core must be loaded, the fabric released, and this core the v2 probe, before any bridge access
present() {
	s=$(cat "${SI_FPGA_STATE:-/sys/class/fpga_manager/fpga0/state}" 2>/dev/null || echo unknown)
	[ "$s" = operating ] || die "the FPGA is not configured (fpga0 state: $s)"
	m=$(( $(devmem 0x20010000 32) ))
	[ $m -eq $((0x41355348)) ] || die "no DE25 shell answers (SHELL_MAGIC 0x$(hex8 $m), not 0x41355348)"
	r=$(( $(devmem 0x2001000C 32) ))
	[ $(( (r >> 2) & 1 )) -eq 1 ] || die "the fabric is not released (SHELL_STAT 0x$(hex8 $r)); see RUN.md"
	m=$(rd 0)
	[ $m -eq $((0x49324350)) ] && die "this is the v1 probe (I2CP); load I2C_Probe2"
	[ $m -eq $((0x49324348)) ] || die "no I2C probe v2 answers: word 0 reads 0x$(hex8 $m), not 0x49324348"
	[ $(( $(rd 1) >> 24 )) -eq 2 ] || die "INFO 0x$(hex8 "$(rd 1)"): not version 2"
	i=0   # the identity latch runs once, 10 ms after the release; GO is ignored until it is done
	while [ $(( $(rd 11) >> 31 )) -eq 0 ]; do
		i=$((i + 1)); [ $i -lt 50 ] || die "the identity latch never finished (IDENT 0x$(hex8 "$(rd 11)"))"; sleep 0.1
	done
}

# xact op reg n: op 0 read, 1 write (WDATA), 2 pointer only, 3 bus recovery; sets ST to STATUS
xact() {
	wr 2 $(( (SLOW << 28) | ($1 << 24) | (($3 - 1) << 16) | ($2 << 8) | A ))
	wr 3 1
	i=0
	while :; do
		ST=$(rd 5)
		[ $(( ST & 1 )) -eq 0 ] && break
		i=$((i + 1)); [ $i -lt 2000 ] || die "transaction still busy after 2000 polls (STATUS 0x$(hex8 "$ST"))"
	done
}
ok() { [ $(( ST & 7 )) -eq 6 ]; }
bit() { [ $(( ST >> $1 & 1 )) -eq 1 ]; }
flags() {
	f=
	bit 0 && f="$f busy"; bit 1 && f="$f done"; bit 2 && f="$f ok"
	bit 3 && f="$f NACK-address+write"; bit 4 && f="$f NACK-pointer"; bit 5 && f="$f NACK-data"
	bit 6 && f="$f NACK-address+read"; bit 7 && f="$f STRETCH-TIMEOUT"; bit 8 && f="$f SDA-MISMATCH"
	bit 9 && f="$f BUS-STUCK"; bit 10 && f="$f REFUSED-not-whitelisted"; bit 11 && f="$f REFUSED-no-key"
	bit 12 && f="$f recovery-issued"; bit 13 && f="$f armed"; bit 14 && f="$f 50kHz"; bit 15 && f="$f GO-ignored"
	bit 26 && f="$f REFUSED-identity-not-latched"; bit 27 && f="$f REFUSED-violation-latched"
	bit 21 && f="$f identity-done"; bit 22 && f="$f identity-ok"; bit 23 && f="$f VIOLATION(writes-off)"
	echo "STATUS 0x$(hex8 "$ST"):$f, bytes $(( ST >> 16 & 31 )), op $(( ST >> 24 & 3 ))"
}
byte() { w=$(rd $((16 + $1 / 4))); echo $(( (w >> (8 * ($1 % 4))) & 0xFF )); }   # RDATA byte i

# read reg n (1-16): RB = the bytes in hex, or returns 1 (ST tells why)
rdn() {
	RB=
	xact 0 "$1" "$2"
	ok || return 1
	j=0
	while [ $j -lt "$2" ]; do RB="$RB $(hex2 "$(byte $j)")"; j=$((j + 1)); done
	RB=${RB# }
}

ident() {
	d=$(rd 11)
	if [ $(( d >> 31 )) -eq 0 ]; then echo "identity latch: running"
	elif [ $(( d >> 30 & 1 )) -eq 1 ]; then echo "identity latch: OK (0x0E 0x0F 0x10 0x11 0x12 0x21 0x07 read 21 01 38 66 01 6A 02)"
	else echo "identity latch: FAILED, mask 0x$(hex2 $(( d >> 8 & 0x7F ))) (bit i = the i-th of 0x0E 0x0F 0x10 0x11 0x12 0x21 0x07): writes are off"
	fi
}

cmd_status() {
	present
	ST=$(rd 5); c=$(rd 6); w=$(rd 7); l=$(rd 10); g=$(rd 12)
	echo "I2C probe v2 at 0x$(hex8 $B): INFO 0x$(hex8 "$(rd 1)"), rates $(rd 8) / $(rd 9) Hz"
	echo "whitelist range 0: slave 0x$(hex2 $(( g >> 16 & 0x7F ))), registers 0x$(hex2 $(( g >> 8 & 0xFF )))-0x$(hex2 $(( g & 0xFF ))), one data byte per write"
	ident
	if bit 23; then echo "VIOLATION latched: a write was refused since the load; writes stay off until the core is reloaded"; fi
	echo "armed $(rd 4); host transactions $(( c & 0xFFFF )), refused $(( c >> 16 ))"
	echo "bus writes since load: data bytes $(( w & 0xFFFF )), pointer bytes $(( w >> 16 )) (the identity latch's 7 included)"
	echo "lines: SCL $(( l & 1 )) SDA $(( l >> 1 & 1 )), pulls SCL $(( l >> 2 & 1 )) SDA $(( l >> 3 & 1 ))"
	echo "last transaction: $(flags)"
}

cmd_read() {
	present
	r=$(( $1 )); n=$(( ${2:-1} ))
	[ $r -ge 0 ] && [ $r -le 255 ] && [ $n -ge 1 ] && [ $((r + n)) -le 256 ] || die "read <reg 0-255> [n, reg+n <= 256]"
	while [ $n -gt 0 ]; do
		k=$n; [ $k -gt 16 ] && k=16
		if rdn $r $k; then echo "0x$(hex2 $r): $RB"; else echo "0x$(hex2 $r): failed, $(flags)"; exit 1; fi
		r=$((r + k)); n=$((n - k))
	done
}

# one pass over 0..$2-1 into P<pass>_<reg> (hex, or NA); per register by default, 16 at a time with --multi
pass() {
	p=$1 end=$2 r=0
	while [ $r -lt $end ]; do
		if [ $multi = 1 ]; then
			k=$((end - r)); [ $k -gt 16 ] && k=16
			if rdn $r $k; then
				j=0; for b in $RB; do eval "P${p}_$((r + j))=$b"; j=$((j + 1)); done
			else
				j=0; while [ $j -lt $k ]; do eval "P${p}_$((r + j))=NA"; j=$((j + 1)); done
				fails="$fails pass$p:0x$(hex2 $r)+$k:$(hex8 "$ST")"
			fi
			r=$((r + k))
		else
			if rdn $r 1; then eval "P${p}_$r=$RB"; else eval "P${p}_$r=NA"; fails="$fails pass$p:0x$(hex2 $r):$(hex8 "$ST")"; fi
			r=$((r + 1))
		fi
	done
}

cmd_dump() {
	present
	f= multi=0 end=$((0xC2))
	for x in "$@"; do case $x in --multi) multi=1;; --full) end=256;; -*) die "dump [file] [--multi] [--full]";; *) f=$x;; esac; done
	[ -n "$f" ] || f=/root/si5332-dump-$(date +%Y%m%d-%H%M%S).txt
	c0=$(rd 7) fails=
	pass 1 $end
	pass 2 $end
	c1=$(rd 7)
	{
		echo "# Si5332 at 0x$(hex2 $A) on CAM_I2C, registers 0x00-0x$(hex2 $((end - 1))), two passes, $(date)"
		echo "# $([ $multi = 1 ] && echo '16-register reads (auto-increment assumed)' || echo 'one register per transaction: pointer write, repeated START, one byte'), $([ "$SLOW" = 1 ] && echo 50 || echo 100) kHz"
		echo "# NA = NACKed or failed (STATUS below); * = pass 2 differs (both values below)"
		echo "#   00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F"
		r=0 diffs= line=
		while [ $r -lt $end ]; do
			[ $((r % 16)) -eq 0 ] && line="$(hex2 $r):"
			eval "a=\$P1_$r b=\$P2_$r"
			if [ "$a" = "$b" ]; then line="$line $a"; else line="$line $a*"; diffs="$diffs 0x$(hex2 $r):$a/$b"; fi
			r=$((r + 1))
			if [ $((r % 16)) -eq 0 ] || [ $r -eq $end ]; then echo "$line"; fi
		done
		echo "# registers that differ between the passes (pass1/pass2):${diffs:- none}"
		echo "# failed reads (pass:register:STATUS):${fails:- none}"
		echo "# bus data-byte writes during the dump: $(( (c1 & 0xFFFF) - (c0 & 0xFFFF) )) (must be 0)"
	} > "$f"
	cat "$f"
	echo "written to $f"
}

# one keyed scratch byte: WDATA, the key, a one-byte write (the RTL refuses anything but 0x6A 0x09-0x0C)
wr1() { wr 20 $(( $2 & 0xFF )); wr 4 $KEY; xact 1 $1 1; }

writable() {
	ST=$(rd 5)
	[ $(( $(rd 11) >> 30 & 1 )) -eq 1 ] || { ident; die "writes are off: the identity latch failed"; }
	if bit 23; then die "writes are off: a violation is latched (a refused write since the load); reload the core"; fi
	[ $A -eq $((0x6A)) ] || die "writes are for the Si5332 at 0x6A only"
}

cmd_scratch_test() {
	present; writable
	c0=$(rd 7)
	rdn 9 4 || die "reading 0x09-0x0C failed: $(flags)"
	orig=$RB
	echo "USER_SCRATCH0-3 (0x09-0x0C) before: $orig"
	set -- $orig
	o0=0x$1 o1=0x$2 o2=0x$3 o3=0x$4
	res=PASS
	for p in "0xA5 0x5A 0xC3 0x3C" "$(printf '0x%02X 0x%02X 0x%02X 0x%02X' $((~o0 & 255)) $((~o1 & 255)) $((~o2 & 255)) $((~o3 & 255)))" "$o0 $o1 $o2 $o3"; do
		set -- $p
		r=9
		for b in "$@"; do wr1 $r $b; ok || { echo "write 0x$(hex2 $r) = $b failed: $(flags)"; res=FAIL; }; r=$((r + 1)); done
		if rdn 9 4; then got=$RB; else got="(read failed: $(flags))"; res=FAIL; fi
		want=$(printf '%02X %02X %02X %02X' $(($1)) $(($2)) $(($3)) $(($4)))
		echo "wrote $want, read back $got"
		[ "$got" = "$want" ] || { echo "MISMATCH"; res=FAIL; }
	done
	echo "(the last pattern is the restore of the values found)"
	d=$(( ($(rd 7) & 0xFFFF) - (c0 & 0xFFFF) ))
	echo "data bytes put on the bus: $d (expected 12: three patterns of four one-byte writes)"
	[ $d -eq 12 ] || res=FAIL
	echo "scratch-test: $res"
	[ $res = PASS ]
}

# the refusals, live: they latch the violation bit, so writes stay off until the core is reloaded
cmd_guard_test() {
	present; writable
	echo "guard-test: after this, every write is refused until the core is reloaded"
	c0=$(rd 7) res=PASS
	wr 20 0; xact 1 9 1
	if bit 11 && ! bit 10; then echo "unkeyed scratch write: refused (no key)"; else echo "unkeyed write: $(flags)"; res=FAIL; fi
	wr 4 $KEY; xact 1 $((0x08)) 1
	if bit 10 && bit 27; then echo "keyed write to 0x08 (UDRV_OE_ENA): refused (not whitelisted, violation latched)"; else echo "0x08: $(flags)"; res=FAIL; fi
	wr1 9 0x5A
	if bit 27 && ! bit 10 && ! bit 11; then echo "keyed scratch write afterwards: refused (violation latched)"; else echo "scratch after the violation: $(flags)"; res=FAIL; fi
	d=$(( ($(rd 7) & 0xFFFF) - (c0 & 0xFFFF) ))
	echo "data bytes put on the bus: $d (must be 0)"
	[ $d -eq 0 ] || res=FAIL
	echo "guard-test: $res"
	[ $res = PASS ]
}

cmd_recover() { present; xact 3 0 1; flags; }

case ${1:-} in
	status) cmd_status;;
	read) shift; [ $# -ge 1 ] || die "read <reg> [n]"; cmd_read "$@";;
	dump) shift; cmd_dump "$@";;
	scratch-test) cmd_scratch_test;;
	guard-test) cmd_guard_test;;
	recover) cmd_recover;;
	*) echo "usage: $0 status | read <reg> [n] | dump [file] [--multi] [--full] | scratch-test | guard-test | recover" >&2
	   echo "  env: SI_ADDR (default 0x6A), SI_SLOW=1 for 50 kHz" >&2; exit 2;;
esac
