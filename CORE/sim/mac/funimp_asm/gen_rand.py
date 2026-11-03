#!/usr/bin/env python3
"""gen_rand.py SEED [N] > rand.s - MegaMac 2026-11-02: a random instruction sequence for
tb_funimp.sv (the core alone with the real FPU): quiet integer ops, hardware FP ops
(register and memory operands, stores, conditionals), unimplemented ones (FSIN, FMOVECR,
FINT, FINTRZ), FMOVEM pairs, FSAVE/FRESTORE pairs and NULL restores, data-dependent short
branches, with a checkpoint every few instructions that folds FP0-FP7 and D0-D5 into a
checksum (D7, stored at $7030 at the end). The F-line handler and the interrupt handler are
funimp.s's (the log at $7100, the counters at $7000). The checksum and the log must be the
same on every RTL and under every interrupt period."""
import random, sys

isl = '--isl' in sys.argv
args = [a for a in sys.argv[1:] if not a.startswith('--')]
seed = int(args[0]); n = int(args[1]) if len(args) > 1 else 300
rng = random.Random(seed)
lab = 0
def label():
    global lab; lab += 1; return ".r%d" % lab

D = ['d0', 'd1', 'd2', 'd3', 'd4', 'd5']
F = ['fp0', 'fp1', 'fp2', 'fp3', 'fp4', 'fp5', 'fp6', 'fp7']
def dn(): return rng.choice(D)
def fn(): return rng.choice(F)

def ins():
    k = rng.random()
    # quiet integer work (no store, no SR): the fpu-quiet class
    if k < 0.22:
        return rng.choice([
            lambda: "\tmoveq\t#%d,%s" % (rng.randint(-8, 8), dn()),
            lambda: "\tadd.l\t%s,%s" % (dn(), dn()),
            lambda: "\taddq.l\t#%d,%s" % (rng.randint(1, 8), dn()),
            lambda: "\tlsl.l\t#1,%s" % dn(),
            lambda: "\texg\t%s,%s" % (dn(), dn()),
            lambda: "\tlea\t%d(a0),a5" % (rng.randint(0, 15) * 4),
            lambda: "\tand.l\t#$3F,%s" % dn(),
            lambda: "\tneg.l\t%s" % dn(),
            lambda: "\ttst.l\t%s" % dn(),
            lambda: "\tbtst\t#3,%s" % dn(),
            lambda: "\tseq\t%s" % dn(),
        ])()
    # memory and other classes (live)
    if k < 0.32:
        return rng.choice([
            lambda: "\tmove.l\t%s,%d(a0)" % (dn(), rng.randint(0, 15) * 4),
            lambda: "\tmove.l\t%d(a0),%s" % (rng.randint(0, 15) * 4, dn()),
            lambda: "\tmulu.w\t%s,%s" % (dn(), dn()),
            lambda: "\tnop",
            lambda: "\tpea\t4(a0)\n\taddq.l\t#4,sp",
            lambda: "\tmove.l\t%s,-(sp)\n\tmove.l\t(sp)+,%s" % (dn(), dn()),
            lambda: "\tmoveq\t#%d,%s\n\tdivu.l\t%s,%s" % (rng.randint(1, 7), 'd5', 'd5', dn()),
            lambda: "\tmulu.l\t%s,%s" % (dn(), dn()),
            lambda: "\tmovem.l\td0-d2,-(sp)\n\tmovem.l\t(sp)+,d0-d2",
            lambda: "\tmove.l\t%s,%s" % (dn(), dn()),
        ])()
    # a data-dependent short branch (redirects), sometimes mispredicted
    if k < 0.38:
        l = label()
        return "\ttst.l\t%s\n\tb%s.s\t%s\n\tmoveq\t#%d,%s\n%s:" % (dn(), rng.choice(['eq', 'ne', 'pl', 'mi']), l, rng.randint(0, 7), dn(), l)
    # hardware FP ops
    if k < 0.62:
        return rng.choice([
            lambda: "\tfadd.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfsub.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmove.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfabs.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfneg.x\t%s" % fn(),
            lambda: "\tftst.x\t%s" % fn(),
            lambda: "\tfcmp.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmove.l\t%s,%s" % (dn(), fn()),
            lambda: "\tfmove.l\t%s,%s" % (fn(), dn()),
            lambda: "\tfmove.w\t%s,%s" % (fn(), dn()),
            lambda: "\tfmove.d\t(a1),%s" % fn(),
            lambda: "\tfmove.x\t%s,(a0)" % fn(),
            lambda: "\tfmove.d\t%s,8(a0)" % fn(),
            lambda: "\tfmove.s\t%s,16(a0)" % fn(),
            lambda: "\tfmove.l\t#%d,%s" % (rng.randint(-5, 5), fn()),
            lambda: "\tfadd.d\t(a1),%s" % fn(),
            lambda: "\tfmove.l\t#0,fpcr",
            lambda: "\tfmove.l\tfpsr,%s" % dn(),
            lambda: "\tfmove.l\t%s,fpiar" % dn(),
            lambda: "\tfmove.l\tfpiar,%s" % dn(),
            lambda: "\tfmove.l\tfpcr,%s" % dn(),
            lambda: "\tfmovem.l\tfpsr/fpiar,-(sp)\n\tmovem.l\t(sp)+,%s/%s" % ('d1', 'd3'),
            lambda: (lambda l: "\tmoveq\t#%d,d5\n%s:\tfadd.x\t%s,%s\n\tdbf\td5,%s" % (rng.randint(0, 2), l, fn(), fn(), l))(label()),
        ])()
    # unimplemented ones: the F-line route
    if k < 0.76:
        return rng.choice([
            lambda: "\tfsin.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfmovecr\t#0,%s" % fn(),
            lambda: "\tfint.l\t%s,%s" % (dn(), fn()),
            lambda: "\tfintrz.x\t%s,%s" % (fn(), fn()),
            lambda: "\tfsin.d\t(a1),%s" % fn(),
            lambda: "\tfetox.x\t%s" % fn(),
        ])()
    # conditionals on the FPU
    if k < 0.84:
        l = label()
        return "\tfb%s.w\t%s\n\tmoveq\t#%d,%s\n%s:" % (rng.choice(['eq', 'ne', 'gt', 'lt', 'un', 'or']), l, rng.randint(0, 7), dn(), l)
    if k < 0.87:
        return "\tfs%s\t%s" % (rng.choice(['eq', 'ne', 'gt']), dn())
    # FMOVEM pairs, FSAVE/FRESTORE pairs, a NULL restore
    if k < 0.93:
        return rng.choice([
            lambda: "\tfmovem.x\tfp0-fp3,-(sp)\n\t%s\n\tfmovem.x\t(sp)+,fp0-fp3" % ins_simple(),
            lambda: "\tfmovem.l\tfpcr/fpsr/fpiar,-(sp)\n\tfmovem.l\t(sp)+,fpcr/fpsr/fpiar",
            lambda: "\tfmovem.x\t%s,(a0)\n\tfmovem.x\t(a0),%s" % (fn(), fn()),
        ])()
    if k < 0.98:
        return rng.choice([
            lambda: "\tfsave\t-(sp)\n\t%s\n\tfrestore\t(sp)+" % ins_simple(),
            lambda: "\tfsave\t(a2)\n\tfrestore\t(a2)",
            lambda: "\tfsave\t-(sp)\n\tfmovem.x\tfp0-fp7,-(sp)\n\tfrestore\t(NULLF).l\n\t%s\n\tfmovem.x\t(sp)+,fp0-fp7\n\tfrestore\t(sp)+" % ins_simple(),
        ])()
    return "\tfrestore\t(NULLF).l\n\tfmovem.x\t(TBL).l,fp0-fp7"

def ins_simple():
    return rng.choice(["\tfadd.x\tfp1,fp0", "\tfsin.x\tfp1,fp2", "\tmoveq\t#3,d1", "\tfmove.l\td1,fp3", "\tnop", "\tfcmp.x\tfp0,fp1"])

out = []
out.append("; rand.s - GENERATED by gen_rand.py %d %d (MegaMac 2026-11-02): see there" % (seed, n))
out.append(open(__file__.replace('gen_rand.py', 'rand_head_isl.inc' if isl else 'rand_head.inc')).read())
for i in range(n):
    out.append(ins())
    if i % rng.randint(4, 9) == 0:
        out.append("\tbsr.w\tckpt")
    if i % 40 == 39:
        out.append("\tfmovem.x\t(TBL).l,fp0-fp7\t\t; the registers back to small values")
tail = open(__file__.replace('gen_rand.py', 'rand_tail.inc')).read()
if isl:
    tail = tail.replace("\tmove.l\td7,CHK\n\tbra.w\thalt", "\tmove.l\td7,CHK\n\tmove.l\tNIRQ,d0\n\tcpusha\tdc\n\tmove.l\td0,$50F3DFF8\n\tmove.w\t#$600D,$50F3DFF2\nhalt:\tbra\thalt")
    tail = tail.replace(".nofp:\tfrestore (sp)+\n", ".nofp:\tfrestore (sp)+\n\tmove.w\t#1,$50F3DFF6\t\t; the device withdraws (the bench)\n")
    tail = tail.replace("\tmove.l\ta0,LOGP\n\tbra.w\thalt", "\tmove.l\ta0,LOGP\n\tcpusha\tdc\n\tmove.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA38,$50F3DFF2\n\tbra.w\thalt")
    tail += "spur:\trte\nfault8:\tmove.l\t2(sp),$50F3DFF8\n\tmove.l\t8(sp),$50F3DFFC\n\tmove.w\t#$FA08,$50F3DFF2\n\tbra\thalt\nfaultC:\tmove.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA0C,$50F3DFF2\n\tbra\thalt\nfault10: move.l\t2(sp),$50F3DFF8\n\tmove.w\t#$FA10,$50F3DFF2\n\tbra\thalt\nptab:\tmoveq\t#31,d1\n.pt:\tmove.l\td0,(a0)+\n\tadd.l\t#$2000,d0\n\tdbra\td1,.pt\n\trts\n"
out.append(tail)
print("\n".join(out))
