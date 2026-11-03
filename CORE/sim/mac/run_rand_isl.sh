#!/bin/bash
# MegaMac 2026-11-03: the random FP/integer sequences (funimp_asm/gen_rand.py --isl) on the REAL
# ISLAND (tb_funimp_isl.sv, built by run_funimp_isl.sh: work/funimp/isl_head.vvp and, with
# OLD=<commit>, isl_old.vvp): checksum and F-line log must agree between the RTLs, the interrupt
# seeds and no interrupts.   run_rand_isl.sh [nseeds]   SEEDS, IRQS="1 2 noirq", N=300
set -e
cd "$(dirname "$0")"
W=$PWD/work; mkdir -p $W/rand
SEEDS=${SEEDS:-$(seq 1 ${1:-4})}
IRQS=${IRQS:-1 2 noirq}
N=${N:-300}
fail=0
for S in $SEEDS; do
	python3 funimp_asm/gen_rand.py --isl $S $N | sed "s/#STK,sp/#\$3E002,sp/; s/#MODEV,/#0,/" > $W/rand/i$S.s
	( cd funimp_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/rand/i$S.bin $W/rand/i$S.s )
	python3 - $W/rand/i$S.bin $W/rand/i$S.hex <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4)
open(sys.argv[2], 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')
PY
	ref=""
	for T in head ${OLD:+old}; do for Q in $IRQS; do
		out=$W/rand/i${S}_${T}_$Q.txt
		if [ $Q = noirq ]; then args="+noirq"; else args="+seed=$Q"; fi
		timeout 1800 vvp $W/funimp/isl_$T.vvp +hex=$W/rand/i$S.hex $args +nolog > $out 2>&1 || true
		st=$(grep -E "^PASS|^FAIL" $out | head -1 | cut -c1-30)
		pr=$(grep -E "^program:" $out | sed -E 's/irqs=[0-9]+ irq_idle=[0-9]+ irq_unimp=[0-9]+ irq_other=[0-9]+ irq_null=[0-9]+ //')
		key="$pr"
		if [ -z "$ref" ]; then ref="$key"; printf "seed %-3s %s\n" $S "$key"; fi
		if [ "$key" != "$ref" ] || [ "${st:0:4}" != "PASS" ]; then echo "  MISMATCH $T irq=$Q: $st $key"; fail=1; fi
	done; done
done
exit $fail
