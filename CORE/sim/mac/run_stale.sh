#!/bin/bash
# MegaMac 2026-11-05: stale_asm/gen_stale.py's self-checking memory programs on the island under
# tb_stale.sv, one RTL in several cache configurations (every run must PASS by itself: the programs
# carry their expected values).
#   run_stale.sh prep                  the bench's RTL copy (work/stale/rtl/work/rtl, hoisted for Icarus 13;
#                                      the prefetch gets a bench-only switch: +nopf) and the reference build
#   run_stale.sh gen "<seeds>" [N] [gen options]     programs work/stale/p<seed>[_tag].hex  (TAG=..., e.g. nc with --cacr=0)
#   run_stale.sh build <cfg>           work/stale/tb_<cfg>.vvp; cfg = board14 board15 l2s6 l2s8 l2s10 nol2 cb0 ms0 l1k16 l1k8
#   run_stale.sh run <cfg> <prog> [plusargs]         one run in the foreground (prints PASS/FAIL)
#   run_stale.sh race [cfg ...]        the L2 allocation race's minimal program (red without the fix, green with it)
#   run_stale.sh prepfix               the FIXED copy (work/stalefix/applyfix.py); configurations <cfg>fix build from it
# Batches: work/stale_pc.sh on the PC (jobs file), at most 2 simulations at a time on the Mac.
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work/stale; D=$W/rtl/work/rtl
mkdir -p $W
cfgp() {   # the island parameters of a configuration
	case $1 in
		board14) echo "-Ptb_stale.P_L2_IDX=14" ;;
		board15) echo "-Ptb_stale.P_L2_IDX=15" ;;
		l2s6)    echo "-Ptb_stale.P_L2_IDX=6" ;;
		l2s8)    echo "-Ptb_stale.P_L2_IDX=8" ;;
		l2s10)   echo "-Ptb_stale.P_L2_IDX=10" ;;
		nol2)    echo "-Ptb_stale.P_L2=0" ;;
		cb0)     echo "-Ptb_stale.P_COPYBACK=0" ;;
		ms0)     echo "-Ptb_stale.P_MISPLIT=0" ;;
		l1k16)   echo "-Ptb_stale.P_L2_IDX=14 -Ptb_stale.P_L1_KB=16" ;;   # (l1-size, 2026-12-11) the board's 16 KB first-level caches
		l1k8)    echo "-Ptb_stale.P_L2_IDX=14 -Ptb_stale.P_L1_KB=8" ;;
		*) echo "unknown configuration $1" >&2; exit 1 ;;
	esac
}
case $1 in
prep)
	mkdir -p $D
	for f in $R/ap040_*.v $R/../ap040_island.v $R/../../vhdl/mac_rammap.v; do cp "$f" $D/; done
	sed -i.bak \
		-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
		-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
		$D/ap040_decode.v && rm -f $D/ap040_decode.v.bak
	# bench-only: +nopf switches the next-line prefetch off (both arming sites)
	python3 - $D/ap040_island.v <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
k = "!pf_pend && !pf_alloc && !pf_req &&"
assert s.count(k) == 2, s.count(k)
s = s.replace(k, "pf_en && !pf_pend && !pf_alloc && !pf_req &&")
a = "reg          pf_req;                      // armed: queue the prefetch entry"
assert a in s
s = s.replace(a, "reg          pf_en = 1'b1;                // (BENCH ONLY, run_stale.sh: +nopf)\ninitial if ($test$plusargs(\"nopf\")) pf_en = 1'b0;\n" + a)
open(p, 'w').write(s)
PY
	python3 hoist_iverilog13.py iverilog -g2012 $(cfgp board14) -I $R -o $W/tb_board14.vvp tb_stale.sv $R/ap040_pipe_pkg.sv $(ls $D/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
	ls -la $W/tb_board14.vvp ;;
build)   # (a configuration name ending in "fix" builds from the FIXED copy work/stale/rtlfix/work/rtl: run_stale.sh prepfix)
	case $2 in *fix) D=$W/rtlfix/work/rtl; B=${2%fix} ;; *) B=$2 ;; esac
	iverilog -g2012 $(cfgp $B) -I $R -o $W/tb_$2.vvp tb_stale.sv $R/ap040_pipe_pkg.sv $(ls $D/*.v) 2>&1 | grep -v warning | head -5
	ls -la $W/tb_$2.vvp ;;
prepfix) # the bench's RTL copy with work/stalefix/l2_alloc_race.patch's change applied to its island
	mkdir -p $W/rtlfix/work/rtl && cp $D/*.v $W/rtlfix/work/rtl/
	python3 work/stalefix/applyfix.py $W/rtlfix/work/rtl/ap040_island.v
	diff $D/ap040_island.v $W/rtlfix/work/rtl/ap040_island.v | head -8 ;;
gen)
	for S in $2; do
		n=p$S${TAG:+_$TAG}
		python3 stale_asm/gen_stale.py $S ${3:-300} "${@:4}" > $W/$n.s
		( cd stale_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/$n.bin $W/$n.s -L $W/$n.lst )
		python3 - $W/$n.bin $W/$n.hex <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4)
assert len(d) < 250000, "the program is larger than the mapped code (256 KB): %d" % len(d)
open(sys.argv[2], 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')
PY
		echo "$n: $(wc -c < $W/$n.bin) bytes, $(grep -c 'bsr.l.fail' $W/$n.s) checks"
	done ;;
run)
	timeout ${TMO:-3000} vvp $W/tb_$2.vvp +hex=$W/$3.hex "${@:4}" 2>&1 | grep -E "^PASS|^FAIL|^counts|^program|interrupts:" | cut -c1-240 ;;
race)    # the directed regression for the L2 allocation race (l2-alloc-race, 2026-11-05): the minimal program
	# on the board configuration - FAIL on an island without the fix (the check reads the store's bytes
	# in the prefetched line), PASS with it;  run_stale.sh race [cfg ...]   default: board14
	TAG=race "$0" gen 900 0 --l2race --romcode --nosweep > /dev/null
	for c in $( [ $# -gt 1 ] && echo "${@:2}" || echo board14 ); do
		[ -s $W/tb_$c.vvp ] || "$0" build $c > /dev/null
		printf "%-12s " $c; timeout 600 vvp $W/tb_$c.vvp +hex=$W/p900_race.hex +noirq 2>&1 | grep -E "^PASS|^FAIL|L2 RACE" | head -2 | cut -c1-200 | tr '\n' ' '; echo
	done ;;
*) sed -n 2,14p "$0" ;;
esac
