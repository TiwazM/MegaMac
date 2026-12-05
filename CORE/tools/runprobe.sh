#!/bin/sh
# MegaMac: profile a long-running job on the Mac (2026-12-05, the unstuff on M8-r3b-R6): rounds
# of [trace counters] -> pcprof.py -b 16 for SECS seconds -> [trace counters], the counter
# differences per second printed after each round (fi = line fills, wr = writes, wk = walks
# (0 since walk-l2), or = other fast-port reads, l2 = L2 hits, vw/vr = video). One serial reader
# at a time: nothing else may use the port while this runs.
#   CORE/tools/runprobe.sh <outdir> [rounds=6] [secs=25]
OUT=${1:?outdir}; ROUNDS=${2:-6}; SECS=${3:-25}
T=$(dirname "$0"); mkdir -p "$OUT"
r=1
while [ $r -le $ROUNDS ]; do
  python3 "$T/tracedump.py" -o "$OUT/c${r}a.txt" >/dev/null 2>&1
  python3 "$T/pcprof.py" -t "$SECS" -b 16 -n 30 -o "$OUT/pc$r.txt" > "$OUT/prof$r.txt" 2>&1
  python3 "$T/tracedump.py" -o "$OUT/c${r}b.txt" >/dev/null 2>&1
  python3 - "$OUT/c${r}a.txt" "$OUT/c${r}b.txt" "$SECS" <<'PY'
import sys,re
def cnt(f):
    d={}
    for l in open(f).read().split('\n')[1:4]:
        for k,v in re.findall(r'(\w+)=([0-9A-Fa-f]+)', l): d[k]=int(v,16)
    return d
a,b=cnt(sys.argv[1]),cnt(sys.argv[2]); s=float(sys.argv[3])+3
print('round: ' + ' '.join('%s=%.0fk/s'%(k,((b[k]-a[k])&0xFFFFFFFF)/s/1000) for k in ('fp','fi','wr','wk','or','l2','vw','vr') if k in a and k in b))
PY
  head -12 "$OUT/prof$r.txt"
  r=$((r+1))
done
