#!/usr/bin/env python3
"""gen_rand2.py SEED [N] > rand.s - MegaMac 2026-11-04 (fline2): gen_rand.py for the ISLAND with the
register-dependency shapes around FP instructions that the fpu-quiet cut (21521a6: an FP
instruction waits for older_live + ex_haz instead of older_busy) could get wrong:
  (a) an address register loaded by an OLDER LOAD (movea.l (a4),a4 / movea.l 4(a4),a5 /
      movea.l (sp)+,a5 / move.l dN,a5), then an FP instruction whose EA uses it (fmove.x to/from
      (a5), fmovem.x -(a5)/(a5)+, fsin.d (a5), fsave -(sp)/frestore (sp)+ behind a pop), the load
      sometimes missing the cache (cpusha dc in front); a Dn loaded by an older instruction and
      read by the FP instruction (move.l X(a0),dN; fmove.l dN,fpN / fint.l dN,fpN);
  (b) the (An)+ / -(An) register of the FP instruction also written by an older instruction or
      popped behind a posted store (move.l dN,-(sp); fmove.x fpN,-(sp); fmove.x (sp)+,fpM;
      move.l (sp)+,dM, and the integer-pop variants);
  (c) the EA register written by a QUIET ALU op right in front (lea/addq/subq on a5, then the
      FP store/load through a5);
  (d) a mispredicted data-dependent branch with such an op in its shadow, then the FP instruction.
The checkpoint (ckpt, rand2_tail.inc) folds FP0-FP7, D0-D5, A4, A5, A7 and the memory (the work
region OUT, 256 bytes, and the ring RING, 64 bytes) into D7; the checksum, the checkpoint count
and the F-line log must be the same on every RTL and with every interrupt seed. a4 walks the
pointer ring (RING: cell i = {next cell, OUT+128+8i}), a5 is a slot pointer in OUT+104..OUT+200,
re-anchored from the ring before every shape."""
import random, sys

args = [a for a in sys.argv[1:] if not a.startswith('--')]
body = None   # --body FILE: a hand-written body (directed shapes) instead of the random one
head = 'rand2_head_isl.inc'   # --head=rand3_head_isl.inc: the data and the stack in the high (bus-only) region
stk = None                    # --stk=$03C3E000: the stack top (STKTOP) of that head
stack_mix = False             # --stack: the LINK/UNLK/MOVEM/PEA/FMOVE.X -(sp) shapes (shape_s) in the mix
for a in sys.argv[1:]:
    if a.startswith('--body='): body = a[7:]
    if a.startswith('--head='): head = a[7:]
    if a.startswith('--stk='): stk = a[6:]
    if a == '--stack': stack_mix = True
seed = int(args[0]) if args and body is None else 0; n = int(args[1]) if len(args) > 1 else 300
rng = random.Random(seed)
lab = 0
def label():
    global lab; lab += 1; return ".r%d" % lab

D = ['d0', 'd1', 'd2', 'd3', 'd4', 'd5']
F = ['fp0', 'fp1', 'fp2', 'fp3', 'fp4', 'fp5', 'fp6', 'fp7']
def dn(): return rng.choice(D)
def fn(): return rng.choice(F)
def miss(): return "\tcpusha\tdc\n" if rng.random() < 0.3 else ""
def anchor():
    # a4 one step along the ring, a5 = that cell's slot (a load into an address register)
    return miss() + "\tmovea.l\t(a4),a4\n\tmovea.l\t4(a4),a5"

# FP instructions through a5 (hardware and unimplemented), the slot is 8 bytes at a5, with
# 24 bytes below and 12 above it still inside OUT. Every .x/.d LOAD is paired with a store of
# the same format right in front of it, and the registers are only ever loaded from well-formed
# values: a garbage (unnormalized/denormalized) operand would trap a hardware op in the F-line
# handler itself to vector 55 (as the real 68040 does) - a nested entry that is not the bug.
def fp_via_a5():
    return rng.choice([
        lambda: "\tfmove.x\t%s,(a5)\n\tfmove.x\t(a5),%s" % (fn(), fn()),
        lambda: "\tfmove.d\t%s,(a5)\n\tfmove.d\t(a5),%s" % (fn(), fn()),
        lambda: "\tfmove.x\t%s,(a5)" % fn(),
        lambda: "\tfmove.l\t%s,(a5)" % fn(),
        lambda: "\tfmove.l\t(a5),%s" % fn(),
        lambda: "\tfmovem.x\t%s,-(a5)\n\tfmovem.x\t(a5)+,%s" % (fn(), fn()),
        lambda: "\tfmovem.x\tfp0-fp1,-(a5)\n\tfmovem.x\t(a5)+,fp0-fp1",
        lambda: "\tfmove.x\t%s,-(a5)\n\tfmove.x\t(a5)+,%s" % (fn(), fn()),
        lambda: "\tfmove.d\t%s,(a5)\n\tfsin.d\t(a5),%s" % (fn(), fn()),
        lambda: "\tfint.l\t(a5),%s" % fn(),
        lambda: "\tfmove.d\t%s,(a5)\n\tfadd.d\t(a5),%s" % (fn(), fn()),
        lambda: "\tfsave\t(a5)\n\tfrestore\t(a5)",
        lambda: "\tfmovem.l\tfpcr/fpsr/fpiar,(a5)\n\tfmovem.l\t(a5),fpcr/fpsr/fpiar",
        lambda: "\tfs%s\t(a5)" % rng.choice(['eq', 'ne', 'gt']),
    ])()

def shape_a():
    k = rng.random()
    if k < 0.35:
        return anchor() + "\n" + fp_via_a5()
    if k < 0.5:
        # the pointer popped from the stack behind a push (a posted store, then the load)
        return anchor() + "\n\tmove.l\ta5,-(sp)\n\tmovea.l\t(sp)+,a5\n" + fp_via_a5()
    if k < 0.6:
        # the pointer through a data register
        return anchor() + "\n\tmove.l\ta5,%s\n\tmovea.l\t%s,a5\n" % ('d5', 'd5') + fp_via_a5()
    if k < 0.8:
        # a Dn loaded by an older instruction, read by the FP instruction
        d = dn()
        return miss() + rng.choice([
            "\tmove.l\t%d(a0),%s\n\tfmove.l\t%s,%s" % (rng.randint(0, 15) * 4, d, d, fn()),
            "\tmove.l\t%d(a0),%s\n\tfint.l\t%s,%s" % (rng.randint(0, 15) * 4, d, d, fn()),
            "\tmove.l\t%d(a0),%s\n\tfmove.w\t%s,%s" % (rng.randint(0, 15) * 4, d, d, fn()),
            "\tmove.l\t%s,-(sp)\n\tmove.l\t(sp)+,%s\n\tfmove.l\t%s,%s" % (dn(), d, d, fn()),
            "\tmove.l\t%d(a0),%s\n\tfmove.l\t%s,fpcr\n\tfmove.l\t#0,fpcr" % (rng.randint(0, 15) * 4, d, d),
            "\tmove.l\t%d(a0),%s\n\tfmove.l\t%s,fpiar" % (rng.randint(0, 15) * 4, d, d),
        ])
    # FSAVE/FRESTORE on the stack behind a pop (the SP written by the older load's An update)
    return "\tmove.l\t%s,-(sp)\n\tmove.l\t(sp)+,%s\n\tfsave\t-(sp)\n\tfrestore\t(sp)+" % (dn(), dn())

def shape_b():
    k = rng.random()
    if k < 0.3:
        return "\tmove.l\t%s,-(sp)\n\tfmove.x\t%s,-(sp)\n\tfmove.x\t(sp)+,%s\n\tmove.l\t(sp)+,%s" % (dn(), fn(), fn(), dn())
    if k < 0.5:
        return "\tmove.l\t%s,-(sp)\n\tfmove.x\t%s,-(sp)\n\tmove.l\t(sp)+,%s\n\taddq.l\t#8,sp\n\tmove.l\t(sp)+,%s" % (dn(), fn(), dn(), dn())
    if k < 0.65:
        return "\tfmovem.x\tfp0-fp1,-(sp)\n\tmovem.l\t(sp)+,d0-d5"
    if k < 0.8:
        return "\tmovem.l\td0-d5,-(sp)\n\tfmovem.x\t(sp)+,%s/%s\n\tfmovem.x\t(TBL).l,fp0-fp7" % ('fp2', 'fp3')
    if k < 0.9:
        return anchor() + "\n\taddq.l\t#8,a5\n\tfmove.x\t%s,-(a5)\n\tfmove.x\t(a5)+,%s" % (fn(), fn())
    return anchor() + "\n\tsubq.l\t#8,a5\n\tfmove.d\t%s,(a5)\n\tfmove.d\t(a5)+,%s\n\tfmove.d\t%s,-(a5)" % (fn(), fn(), fn())

def shape_c():
    k = rng.random()
    op = rng.choice(["\taddq.l\t#8,a5", "\tsubq.l\t#8,a5", "\tlea\t8(a5),a5", "\tlea\t-16(a5),a5",
                     "\tmove.l\ta5,d5\n\tmovea.l\td5,a5", "\tadda.w\t#8,a5", "\tsuba.l\t#8,a5", "\tlea\t4(a4),a5\n\tmovea.l\t(a5),a5"])
    if k < 0.7:
        return anchor() + "\n" + op + "\n" + fp_via_a5()
    # two quiet ops, then the FP instruction
    return anchor() + "\n" + op + "\n\taddq.l\t#%d,%s\n" % (rng.randint(1, 8), dn()) + fp_via_a5()

def shape_d():
    l = label()
    cc = rng.choice(['eq', 'ne', 'pl', 'mi'])
    k = rng.random()
    if k < 0.5:
        return anchor() + "\n\ttst.l\t%s\n\tb%s.s\t%s\n\taddq.l\t#8,a5\n%s:\n" % (dn(), cc, l, l) + fp_via_a5()
    if k < 0.75:
        d = dn()
        return "\ttst.l\t%s\n\tb%s.s\t%s\n\tmove.l\t%d(a0),%s\n%s:\tfmove.l\t%s,%s" % (dn(), cc, l, rng.randint(0, 15) * 4, d, l, d, fn())
    return anchor() + "\n\ttst.l\t%s\n\tb%s.s\t%s\n\tmovea.l\t(a4),a4\n\tmovea.l\t4(a4),a5\n%s:\n" % (dn(), cc, l, l) + fp_via_a5()

# (rand3) the stack shapes: LINK/UNLK, MOVEM to/from the stack, pushes and pops of address registers,
# PEA, with FP register ops, FMOVE.X/FMOVEM.X/FSAVE through the stack and FMOVE.L Dn,fp0 between, with
# and without a mispredicted branch in front of the FP instruction
def shape_s():
    k = rng.random()
    fpop = rng.choice(["\tfadd.x\t%s,%s" % (fn(), fn()), "\tfmul.x\t%s,%s" % (fn(), fn()),
                       "\tfmove.l\t%s,fp0" % dn(), "\tfmove.x\tfp0,-(sp)\n\tfmove.x\t(sp)+,%s" % fn(),
                       "\tfmovem.x\tfp0-fp2,-(sp)\n\tfmovem.x\t(sp)+,fp0-fp2", "\tfsave\t-(sp)\n\tfrestore\t(sp)+",
                       "\tfsin.x\tfp1,fp2", "\tfmove.l\tfp0,%s" % dn()])
    if rng.random() < 0.3:
        l = label()
        fpop = "\ttst.l\t%s\n\tb%s.s\t%s\n\taddq.l\t#1,%s\n%s:\n" % (dn(), rng.choice(['eq', 'ne', 'pl', 'mi']), l, dn(), l) + fpop
    if k < 0.25:
        return "\tlink\ta6,#-%d\n%s\n\tmove.l\ta5,-(sp)\n\tmove.l\t(sp)+,a5\n\tunlk\ta6" % (rng.choice([8, 16, 32]), fpop)
    if k < 0.45:
        return "\tmovem.l\td0-d5/a4-a5,-(sp)\n%s\n\tmovem.l\t(sp)+,d0-d5/a4-a5" % fpop
    if k < 0.6:
        return "\tmove.l\ta4,-(sp)\n\tmove.l\ta5,-(sp)\n%s\n\tmovea.l\t(sp)+,a5\n\tmovea.l\t(sp)+,a4" % fpop
    if k < 0.75:
        return "\tpea\t8(a5)\n%s\n\tmovea.l\t(sp)+,a5\n\tsubq.l\t#8,a5" % fpop
    if k < 0.9:
        return "\tlink\ta6,#-16\n\tmovem.l\td0-d1/a4-a5,-(sp)\n\tfmovem.x\tfp0-fp3,-(sp)\n%s\n\tfmovem.x\t(sp)+,fp0-fp3\n\tmovem.l\t(sp)+,d0-d1/a4-a5\n\tunlk\ta6" % fpop
    return "\tmove.l\t%s,-(sp)\n\tmove.l\ta5,-(sp)\n%s\n\tfmove.x\tfp1,-(sp)\n\tfmove.x\t(sp)+,fp2\n\tmovea.l\t(sp)+,a5\n\tmove.l\t(sp)+,%s" % (dn(), fpop, dn())

def ins():
    k = rng.random()
    if stack_mix and k < 0.3:
        return (("\tcpusha\tdc\n" if rng.random() < 0.5 else "") + shape_s())
    if k < 0.15:
        return rng.choice([
            lambda: "\tmoveq\t#%d,%s" % (rng.randint(-8, 8), dn()),
            lambda: "\tadd.l\t%s,%s" % (dn(), dn()),
            lambda: "\taddq.l\t#%d,%s" % (rng.randint(1, 8), dn()),
            lambda: "\tlsl.l\t#1,%s" % dn(),
            lambda: "\texg\t%s,%s" % (dn(), dn()),
            lambda: "\tand.l\t#$3F,%s" % dn(),
            lambda: "\tneg.l\t%s" % dn(),
            lambda: "\tmove.l\t%s,%d(a0)" % (dn(), rng.randint(0, 15) * 4),
            lambda: "\tmove.l\t%d(a0),%s" % (rng.randint(0, 15) * 4, dn()),
            lambda: "\tmulu.l\t%s,%s" % (dn(), dn()),
            lambda: "\tmoveq\t#%d,d5\n\tdivu.l\td5,%s" % (rng.randint(1, 7), dn()),
            lambda: "\tmove.w\t%s,$50F3DFF0" % dn(),          # a Macintosh-bus store
        ])()
    if k < 0.35: return shape_a()
    if k < 0.5:  return shape_b()
    if k < 0.65: return shape_c()
    if k < 0.75: return shape_d()
    if k < 0.9:
        return rng.choice([
            lambda: "\tfadd.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmul.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmove.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfcmp.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmove.l\t%s,%s" % (fn(), dn()),
            lambda: "\tfmove.l\t%s,%s" % (dn(), fn()),
            lambda: "\tfmove.d\t(a1),%s" % fn(),
            lambda: "\tfsin.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmovecr\t#0,%s" % fn(),
            lambda: "\tfintrz.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfetox.x\t%s" % fn(),
            lambda: "\tfmove.l\tfpsr,%s" % dn(),
            lambda: (lambda l: "\tfb%s.w\t%s\n\tmoveq\t#%d,%s\n%s:" % (rng.choice(['eq', 'ne', 'gt', 'un']), l, rng.randint(0, 7), dn(), l))(label()),
        ])()
    return rng.choice([
        lambda: "\tfsave\t-(sp)\n\tfmovem.x\tfp0-fp7,-(sp)\n\tfrestore\t(NULLF).l\n\tfadd.x\tfp1,fp0\n\tfmovem.x\t(sp)+,fp0-fp7\n\tfrestore\t(sp)+",
        lambda: "\tfmovem.x\tfp0-fp3,-(sp)\n\tfsin.x\tfp1,fp2\n\tfmovem.x\t(sp)+,fp0-fp3",
        lambda: "\tfrestore\t(NULLF).l\n\tfmovem.x\t(TBL).l,fp0-fp7",
    ])()

out = []
out.append("; rand2.s - GENERATED by gen_rand2.py %d %d (MegaMac 2026-11-04): see there" % (seed, n))
hd = open(__file__.replace('gen_rand2.py', head)).read()
if stk is not None: hd = hd.replace("STKTOP\tequ\t$03C3E002", "STKTOP\tequ\t" + stk)
out.append(hd)
if body is not None:
    out.append(open(body).read())
else:
  for i in range(n):
    out.append(ins())
    if i % rng.randint(3, 7) == 0:
        out.append("\tbsr.w\tckpt")
    if i % 40 == 39:
        out.append("\tfmovem.x\t(TBL).l,fp0-fp7\t\t; the registers back to small values")
tail = open(__file__.replace('gen_rand2.py', 'rand2_tail.inc')).read()
tail = tail.replace("\tmove.l\td7,CHK\n\tbra.w\thalt", "\tmove.l\td7,CHK\n\tmove.l\tNIRQ,d0\n\tcpusha\tdc\n\tmove.l\td0,$50F3DFF8\n\tmove.w\t#$600D,$50F3DFF2\nhalt:\tbra\thalt")
tail = tail.replace(".nofp:\tfrestore (sp)+\n", ".nofp:\tfrestore (sp)+\n\tmove.w\t#1,$50F3DFF6\t\t; the device withdraws (the bench)\n")
tail = tail.replace("\tmove.l\ta0,LOGP\n\tbra.w\thalt", "\tmove.l\ta0,LOGP\n\tcpusha\tdc\n\tmove.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA38,$50F3DFF2\n\tbra.w\thalt")
tail += "spur:\trte\nfault8:\tmove.l\t2(sp),$50F3DFF8\n\tmove.l\t8(sp),$50F3DFFC\n\tmove.w\t#$FA08,$50F3DFF2\n\tbra\thalt\nfaultC:\tmove.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA0C,$50F3DFF2\n\tbra\thalt\nfault10: move.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA10,$50F3DFF2\n\tbra\thalt\nptab:\tmoveq\t#31,d1\n.pt:\tmove.l\td0,(a0)+\n\tadd.l\t#$2000,d0\n\tdbra\td1,.pt\n\trts\n"
out.append(tail)
print("\n".join(out))
