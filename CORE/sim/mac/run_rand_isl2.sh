#!/bin/bash
# MegaMac 2026-11-04 (fline2): funimp_asm/gen_rand2.py's random register-dependency sequences on the
# island under tb_funimp_isl2.sv (built into work/fline2r/ by run_funimp_isl2.sh's recipe), this
# tree's RTL against OLD=<commit>: the checksum (FP0-FP7, D0-D5, A4, A5, A7, the work region and
# the ring), the checkpoint count and the F-line count must agree between the RTLs and the
# interrupt variants.   run_rand_isl2.sh [nseeds]   SEEDS="..." IRQS="noirq seed=1" N=300 PAR=10
set -e
cd "$(dirname "$0")"
W=$PWD/work; WD=${WD:-fline2r}; mkdir -p $W/$WD
GEN=${GEN:-}   # extra gen_rand2.py options: --head=rand3_head_isl.inc --stk=\$03C3E000 --stack
SEEDS=${SEEDS:-$(seq 1 ${1:-8})}
IRQS=${IRQS:-noirq seed=1}
N=${N:-300}; PAR=${PAR:-10}; TMO=${TMO:-1500}
if [ -z "$GENONLY" ] && { [ -z "$NOBUILD" ] || [ ! -s $W/$WD/isl_head.vvp ]; }; then
	WD=$WD OLD=$OLD STACKS=2 MODES=0 PAR=1 ./run_funimp_isl2.sh noirq > $W/$WD/build.txt 2>&1 || { cat $W/$WD/build.txt; exit 1; }
	grep -E "iverilog|FAILED" $W/$WD/build.txt
fi
gen() {    # $1 = seed, or the name of a hand-written body funimp_asm/<name>.s (gen_rand2.py --body)
	if [[ "$1" =~ ^[0-9]+$ ]]; then python3 funimp_asm/gen_rand2.py $GEN $1 $N > $W/$WD/r$1.s0
	else python3 funimp_asm/gen_rand2.py $GEN --body=funimp_asm/$1.s > $W/$WD/r$1.s0; fi
	sed "s/#STK,sp/#\$3E002,sp/; s/#MODEV,/#0,/" $W/$WD/r$1.s0 > $W/$WD/r$1.s
	( cd funimp_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/$WD/r$1.bin $W/$WD/r$1.s -L $W/$WD/r$1.lst )
	local HLO=$(grep -E "^h_fline " $W/$WD/r$1.lst | sed -E 's/.*=0x([0-9a-f]+)\).*/\1/')
	local HHI=$(grep -E "^nest_fail " $W/$WD/r$1.lst | sed -E 's/.*=0x([0-9a-f]+)\).*/\1/')
	echo "+hlo=408$(printf %05x $((0x$HLO))) +hhi=408$(printf %05x $((0x$HHI)))" > $W/$WD/r$1.hrange
	python3 - $W/$WD/r$1.bin $W/$WD/r$1.hex <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4)
open(sys.argv[2], 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')
PY
}
one() {    # $1 = tag, $2 = seed, $3 = variant
	local out=$W/$WD/r$2_$1_$3.txt args
	args="$(echo "$3" | sed 's/,/ +/g; s/^/+/') $(cat $W/$WD/r$2.hrange) +nolog"
	timeout $TMO vvp $W/$WD/isl_$1.vvp +hex=$W/$WD/r$2.hex $args > $out 2>&1 || echo "  (timeout/abort $?)" >> $out
}
export -f one; export W WD TMO
for S in $SEEDS; do gen $S; done
[ -n "$GENONLY" ] && { echo "generated: $SEEDS in $W/$WD"; exit 0; }   # (the PC runs them: run_pc.sh)
TAGS=head; [ -n "$OLD" ] && TAGS="head old"
jobs=$W/$WD/jobs.txt; : > $jobs
for S in $SEEDS; do for T in $TAGS; do for Q in $IRQS; do echo "$T $S $Q" >> $jobs; done; done; done
xargs -P $PAR -L 1 bash -c 'one $0 $1 $2' < $jobs
fail=0
for S in $SEEDS; do
	ref=""
	for T in $TAGS; do for Q in $IRQS; do
		out=$W/$WD/r${S}_${T}_$Q.txt
		st=$(grep -E "^PASS|^FAIL" $out | head -1 | cut -c1-120)
		pr=$(grep -E "^program:" $out | sed -E 's/irqs=[0-9]+ irq_idle=[0-9]+ irq_unimp=[0-9]+ irq_other=[0-9]+ irq_null=[0-9]+ //')
		cn=$(grep -E "^counts:" $out | sed -E 's/.*(unimp_lost=[0-9]+).*(hold_set=[0-9]+ hold_taken=[0-9]+ recursion=[0-9]+).*/\1 \2/')
		key="$pr"
		if [ -z "$ref" ]; then ref="$key"; printf "seed %-3s %s | %s\n" $S "$key" "$cn"; fi
		if [ "$key" != "$ref" ] || [ "${st:0:4}" != "PASS" ]; then echo "  MISMATCH $T $Q: $st | $key | $cn"; fail=1; fi
	done; done
done
exit $fail
