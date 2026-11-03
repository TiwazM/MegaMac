#!/bin/bash
# MegaMac 2026-11-02: random FP/integer sequences (funimp_asm/gen_rand.py) under tb_funimp.sv
# on this tree's RTL and, with OLD=<commit>, that commit's FPU/EA-fetch/pipe_core: the
# checksum of the architectural state and the F-line log must agree between the RTLs and
# between interrupt periods.   run_rand.sh [seeds]   SEEDS="1 2 3" PERIODS="0 53 97" N=300
set -e
cd "$(dirname "$0")"
W=$PWD/work; mkdir -p $W/rand
SEEDS=${SEEDS:-$(seq 1 ${1:-12})}
PERIODS=${PERIODS:-0 53 97}
N=${N:-300}
fail=0
for S in $SEEDS; do
	python3 funimp_asm/gen_rand.py $S $N > $W/rand/r$S.s
	( cd funimp_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/rand/r$S.bin $W/rand/r$S.s )
	python3 - $W/rand/r$S.bin $W/rand/r$S.hex <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
if len(d) % 2: d += b"\0"
open(sys.argv[2], "w").write("".join("%02x%02x\n" % (d[i], d[i+1]) for i in range(0, len(d), 2)))
PY
	ref=""
	for T in head ${OLD:+old}; do for P in $PERIODS; do
		out=$W/rand/r${S}_${T}_p$P.txt
		timeout 600 vvp $W/funimp/tb_${T}_p$P.vvp +prog=$W/rand/r$S.hex +mode=0 > $out 2>&1 || true
		st=$(grep -E "^HALT|^HANG" $out | cut -c1-40)
		pr=$(grep -E "^program:" $out | sed -E 's/irqs=[0-9]+ irq_idle=[0-9]+ irq_unimp=[0-9]+ irq_other=[0-9]+ irq_null=[0-9]+ //')
		lg=$(grep -E "^  log" $out | sed -E 's/sr [0-9a-f]+//' | md5 | cut -c1-8)
		key="$pr log=$lg"
		if [ -z "$ref" ]; then ref="$key"; printf "seed %-3s %s\n" $S "$key"; fi
		if [ "$key" != "$ref" ] || [ "${st:0:4}" != "HALT" ]; then echo "  MISMATCH $T irq=$P: $st $key"; fail=1; fi
	done; done
done
exit $fail
