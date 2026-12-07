#!/usr/bin/env python3
"""MegaMac Quake: GCC's 68060 assembly -> 68040 assembly for a program whose FPCR is
round-to-zero.

- FINTRZ in front of FMOVE.L/W/B goes away (the FMOVE truncates by itself): "fintrz.x a,a"
  is dropped, any other form becomes the plain move. A FINTRZ whose result is used in the
  FPU is an error (write (float)(int)x through an int in the C), and so is anything else a
  68040 does not have in hardware.
- Data objects of four bytes and more are longword aligned (GCC's m68k default is a word)."""
import re, sys
fn = sys.argv[1]
L = open(fn).read().split('\n')
bad = re.compile(r'^\s+(fint|fintrz|fmovecr|fsgldiv|fsglmul|fsin|fcos|fsincos|ftan|fetox|flog|fmod|frem|'
                 r'fscale|fgetexp|fgetman|ftwotox|ftentox|fatan|fasin|facos)[.a-z0-9]*\s', re.I)
def nextuse(i, reg):
    for l in L[i + 1:]:
        if reg in l:
            return l
        if re.match(r'^\S+:', l) or re.match(r'^\s+(j(?!sr|bsr)|b(?!sr|f|clr|set|tst|chg)|fj|fb|rts|db)[a-z]*\b', l):
            return l               # the end of the basic block (a call keeps fp2-fp7)
    return ''
text = True
for i, l in enumerate(L):
    m = re.match(r'^\s+fintrz\.([a-z])\s+(.*?)(?:,\s*(%fp\d))?\s*$', l)
    if m:
        fmt, src, dst = m.group(1), m.group(2), m.group(3) or m.group(2)
        n = nextuse(i, dst)
        if not re.match(r'^\s+fmove\.[lwb]\s+' + re.escape(dst) + r',', n):
            sys.exit('%s:%d: fintrz whose result stays in the FPU: %s / %s' % (fn, i + 1, l.strip(), n.strip()))
        L[i] = None if src == dst else '\tfmove.%s %s,%s' % (fmt, src, dst)
        continue
    if bad.match(l):
        sys.exit('%s:%d: not in a 68040: %s' % (fn, i + 1, l.strip()))
    m = re.match(r'^\s+\.(text|data|bss|section\s+(\S+))', l)
    if m:
        text = m.group(1) == 'text' or (m.group(2) or '').startswith('.text')
    if not text and re.match(r'^\s+\.align\s+2\s*$', l):
        L[i] = '\t.align\t4'
    m = re.match(r'^(\s+\.comm\s+[^,]+,(\d+)),2\s*$', l)
    if m and int(m.group(2)) >= 4:
        L[i] = m.group(1) + ',4'
open(fn, 'w').write('\n'.join(l for l in L if l is not None))
