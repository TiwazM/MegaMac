#!/usr/bin/env python3
"""gen_stale.py SEED [N] [options] > prog.s - MegaMac 2026-11-05: self-checking memory programs for
tb_stale.sv (the island's memory path against known answers; the board's stale read of 2026-11-04/05).

The generator keeps a byte model of every location it stores to (and of the registers it uses), so
every load is followed by a compare with an IMMEDIATE expected value; a mismatch calls `fail`
(report $FA5A, the check's return address, the value read). Every store writes a fresh random value,
so a load that returns the location's OLD content (or another line's) cannot pass by accident.

Memory layout (the RAM is mapped 1:1, copyback, by the bench):
  LOW   $0900-$0AFF   low-memory globals (the board's $9E2, $9D6 ...), also as abs.w
  ALIAS bases $00200000, $03A80000, $03B00000 + the same offsets: the same L2 index (IDX <= 15)
  STACK top $03AB1F02 (2 mod 4, --stk for another), growing down to about $03AB1A00
  SAL   $31A00-$31FFF at bases 0, $00200000, $03A00000: the stack lines' L2 aliases
  SEQ   $00300000 (+ $03B40000): sequential read/write streams (the next-line prefetch)
  IRQP  $01A80900.. / $01A31A00..: the interrupt handler's private data (aliases again)
Registers: d0-d5, a0-a3 hold values the model knows; d6, d7, a4, a5 are scratch; a6 = LINK.

Shapes (weights in SHAPES): the Process Manager's $BA9C8 routine and its neighbour
(`move.l G.w,(sp)` / `movea.l (sp)+,a4` on a 2-mod-4 stack through JSR/LINK), push/pop bursts,
MOVEM push/pop, LINK frames with locals and a nested JSR, direct stores and loads in every EA form,
size and alignment (store then load of the same or an overlapping location), cache flushes (CPUSHA
dc/bc, CPUSHL), sequential read streams with stores into the lines just ahead (posted stores next
to a prefetch), write streams, the ROM's region walk (add.w dn,(a0)+ over hundreds of words),
alias ping-pong, cold-stack bursts (flush, pushes that go out as posted stores, loads of those
lines at once), and full sweeps of everything the model knows.

Options: --cacr=HEX (default 80008000; 0 = caches off: the reference), --stk=HEX, --noirqcode
(no flush in the interrupt handler), --only=shape1,shape2 (restrict the mix), --sweep=N."""
import random, sys

args = [a for a in sys.argv[1:] if not a.startswith('--')]
opt = {a[2:].split('=')[0]: (a.split('=', 1)[1] if '=' in a else '1') for a in sys.argv[1:] if a.startswith('--')}
seed = int(args[0]) if args else 1
N = int(args[1]) if len(args) > 1 else 300
CACR = int(opt.get('cacr', '80008000'), 16)
STK = int(opt.get('stk', '03AB1F02'), 16)
ONLY = opt.get('only')
rng = random.Random(seed)

# the program copies itself into the RAM and runs there (as the Process Manager's and the
# application's code does: instruction fills through the L2 and the prefetch, their lines on the
# same L2 indices as the data's); --romcode keeps it in the ROM area ($40800000: no L2, no prefetch)
CODEBASE = int(opt.get('codebase', '00500000'), 16)
RAMCODE = "" if 'romcode' in opt else """	lea	start(pc),a0
	suba.l	#$400,a0		; the image's base in the ROM area
	lea	($%08X).l,a1
	move.l	#(imgend+3)/4,d0
.cpy:	move.l	(a0)+,(a1)+
	subq.l	#1,d0
	bne.s	.cpy
	cpusha	bc			; the copy into the SDRAM, both caches empty
	jmp	($%08X+ramgo).l
ramgo:
	lea	realA(pc),a0		; the Process Manager's routine at its own address, $BA9C8,
	lea	($000BA9C8).l,a1
	moveq	#(realAend-realA)/2-1,d0
.rla:	move.w	(a0)+,(a1)+
	dbra	d0,.rla
	lea	realB(pc),a0		; and its caller's JSR at $BD586 (then RTS instead of the layer code)
	lea	($000BD586).l,a1
	moveq	#(realBend-realB)/2-1,d0
.rlb:	move.w	(a0)+,(a1)+
	dbra	d0,.rlb
	cpusha	bc
""" % (CODEBASE, CODEBASE)

LOW_OFF = (0x900, 0xB00)
LOW_BASES = [0x0, 0x00200000, 0x03A80000, 0x03B00000]
SAL_OFF = (0x31A00, 0x32000)
SAL_BASES = [0x0, 0x00200000, 0x03A00000]
SEQ_BASES = [0x00300000, 0x03B40000]
SEQ_LINES = 96
STK_LOW = STK - 0x480

out = []
lab = [0]
nchk = [0]
def L():
    lab[0] += 1
    return ".L%d" % lab[0]
def emit(s): out.append(s)

# ------------------------------------------------------------------ the model
mem = {}            # address -> byte (known)
stackdead = set()   # (unused) placeholder
def in_stack(a): return STK_LOW - 0x400 <= a < STK + 0x100
def mw(a, size, v):
    for i in range(size):
        mem[a + i] = (v >> (8 * (size - 1 - i))) & 0xFF
def mknown(a, size):
    for i in range(size):
        if (a + i) not in mem:
            if in_stack(a + i): return False
    return True
def mr(a, size):
    v = 0
    for i in range(size):
        v = (v << 8) | mem.get(a + i, 0)
    return v
def mkill(lo, hi):
    for a in range(lo, hi):
        mem.pop(a, None)

regs = {}           # 'd0'..'d5', 'a0'..'a3' -> known value
sp = [STK]
DREGS = ['d0', 'd1', 'd2', 'd3', 'd4', 'd5']
AREGS = ['a0', 'a1', 'a2', 'a3']
def fresh():
    while True:
        v = rng.getrandbits(32)
        if v & 0xFFFF not in (0, 0xFFFF) and (v >> 16) not in (0, 0xFFFF): return v
def szc(size): return {1: 'b', 2: 'w', 4: 'l'}[size]
def imm(v, size): return "#$%0*X" % (size * 2, v & ((1 << (8 * size)) - 1))

def setd(r, v=None):
    if v is None: v = fresh()
    regs[r] = v & 0xFFFFFFFF
    emit("\tmove.l\t#$%08X,%s" % (regs[r], r))
    return regs[r]
def seta(r, v):
    regs[r] = v & 0xFFFFFFFF
    emit("\tlea\t($%08X).l,%s" % (regs[r], r))

def chk():
    """the branch after a compare: equal -> on, else fail (the return address names the check)"""
    l = L()
    nchk[0] += 1
    emit("\tbeq.s\t%s\n\tbsr.l\tfail\n%s:" % (l, l))

# ------------------------------------------------------------------ effective addresses
def ea(a, size, mode=None):
    """an EA text for address a; may emit a LEA and update a pointer register. mode: None = random"""
    forms = ['absl', 'ind', 'disp', 'post', 'pre']
    if a < 0x8000: forms += ['absw', 'absw', 'absw']
    m = mode or rng.choice(forms)
    if m == 'absw': return "($%04X).w" % a
    if m == 'absl': return "($%08X).l" % a
    r = rng.choice(AREGS)
    if m == 'ind':
        if regs.get(r) != a: seta(r, a)
        return "(%s)" % r
    if m == 'disp':
        if r not in regs or not (-0x7000 < a - regs[r] < 0x7000) or regs[r] == a:
            seta(r, a - rng.choice([-0x94, 0x7A, 0x4A, 0x82, 4, 2, -2, 0x10, -0x10, 0x100]))
        return "%d(%s)" % (a - regs[r], r)
    if m == 'post':
        if regs.get(r) != a: seta(r, a)
        regs[r] = (a + size) & 0xFFFFFFFF
        return "(%s)+" % r
    if regs.get(r) != a + size: seta(r, a + size)
    regs[r] = a
    return "-(%s)" % r

def store(a, size, v=None, mode=None):
    """a store of a fresh (or given) value; the source an immediate, a register or another location"""
    if v is None: v = fresh()
    v &= (1 << (8 * size)) - 1
    k = rng.random()
    if k < 0.45:
        e = ea(a, size, mode)
        emit("\tmove.%s\t%s,%s" % (szc(size), imm(v, size), e))
    elif k < 0.8:
        r = rng.choice(DREGS)
        setd(r, (fresh() & ~((1 << (8 * size)) - 1)) | v if size < 4 else v)
        e = ea(a, size, mode)
        emit("\tmove.%s\t%s,%s" % (szc(size), r, e))
    else:
        # memory to memory: the value goes through a low-memory global first (the board's shape)
        g = pick_low(size, base=0)
        mw(g, size, v)
        emit("\tmove.%s\t%s,($%04X).w" % (szc(size), imm(v, size), g))
        e = ea(a, size, mode)
        emit("\tmove.%s\t($%04X).w,%s" % (szc(size), g, e))
    mw(a, size, v)

def check(a, size, mode=None):
    """a load of a known location and the compare"""
    if not mknown(a, size): return
    v = mr(a, size)
    k = rng.random()
    e = ea(a, size, mode)
    if k < 0.4:
        emit("\tcmpi.%s\t%s,%s" % (szc(size), imm(v, size), e))
    elif k < 0.8 or size != 4:
        emit("\tmoveq\t#0,d7\n\tmove.%s\t%s,d7\n\tcmpi.l\t#$%08X,d7" % (szc(size), e, v))
    else:
        emit("\tmovea.l\t%s,a4\n\tmove.l\ta4,d7\n\tcmpa.l\t#$%08X,a4" % (e, v))
    chk()

def pick_low(size, base=None, align=None):
    b = rng.choice(LOW_BASES) if base is None else base
    o = rng.randrange(LOW_OFF[0], LOW_OFF[1] - 8)
    if align is None: align = rng.choice([0, 0, 2, 2, 2, 1, 3]) if size > 1 else rng.randrange(4)
    o = (o & ~3) | align
    if size == 2 and rng.random() < 0.7: o &= ~1
    return b + o
def pick_sal(size):
    b = rng.choice(SAL_BASES)
    o = rng.randrange(SAL_OFF[0], SAL_OFF[1] - 8)
    o = (o & ~3) | rng.choice([0, 2, 2, 2, 1, 3])
    return b + o
def pick_any(size):
    return pick_low(size) if rng.random() < 0.7 else pick_sal(size)

# ------------------------------------------------------------------ the stack
def push(v=None, size=4):
    if v is None: v = fresh()
    k = rng.random()
    if size == 2:
        emit("\tmove.w\t%s,-(sp)" % imm(v, 2))
    elif k < 0.4:
        emit("\tmove.l\t#$%08X,-(sp)" % v)
    elif k < 0.7:
        r = rng.choice(DREGS); setd(r, v)
        emit("\tmove.l\t%s,-(sp)" % r)
    elif k < 0.85:
        emit("\tpea\t($%08X).l" % v)
    else:
        r = rng.choice(AREGS); seta(r, v)
        emit("\tmove.l\t%s,-(sp)" % r)
    sp[0] -= size
    mw(sp[0], size, v)
def pop_check(size=4):
    v = mr(sp[0], size)
    k = rng.random()
    if size == 2:
        emit("\tmoveq\t#0,d7\n\tmove.w\t(sp)+,d7\n\tcmpi.l\t#$%08X,d7" % v)
    elif k < 0.35:
        emit("\tmove.l\t(sp)+,d7\n\tcmpi.l\t#$%08X,d7" % v)
    elif k < 0.6:
        emit("\tmovea.l\t(sp)+,a4\n\tmove.l\ta4,d7\n\tcmpa.l\t#$%08X,a4" % v)
    elif k < 0.8:
        emit("\tcmpi.l\t#$%08X,(sp)+" % v)
    else:
        r = rng.choice(DREGS)
        emit("\tmove.l\t(sp)+,%s\n\tmove.l\t%s,d7\n\tcmpi.l\t#$%08X,%s" % (r, r, v, r))
        regs[r] = v
    mkill(sp[0], sp[0] + size)
    sp[0] += size
    chk()
def sp_peek():
    """a load from the live stack without popping"""
    cands = [o for o in range(0, 40, 2) if mknown(sp[0] + o, 4) and all((sp[0] + o + i) in mem for i in range(4))]
    if not cands: return
    o = rng.choice(cands)
    emit("\tmove.l\t%d(sp),d7\n\tcmpi.l\t#$%08X,d7" % (o, mr(sp[0] + o, 4)))
    chk()
def room(n): return sp[0] - n > STK_LOW

# ------------------------------------------------------------------ the shapes
def sh_ba9c8():
    """the Process Manager's routine: a low-memory global through a temporary on the stack"""
    g = pick_low(4, base=0, align=2 if rng.random() < 0.8 else rng.choice([0, 1, 3]))
    if rng.random() < 0.6: store(g, 4)
    v = mr(g, 4)
    if rng.random() < 0.5:
        emit("\tmove.l\t#$FFFE03AA,-16(sp)")            # the temporary's slot holds old data
    sub, after = L(), L()
    emit("\tjsr\t%s(pc)" % sub)
    emit("\tbra.s\t%s" % after)
    emit("%s:\tlink\ta6,#0\n\tmove.l\ta4,-(sp)\n\tsubq.l\t#4,sp\n\tmove.l\t($%04X).w,(sp)\n\tmovea.l\t(sp)+,a4" % (sub, g))
    emit("\tcmpa.l\t#-1,a4\n\tbne.s\t%s_n\n\tsuba.l\ta4,a4\n%s_n:\tmove.l\ta4,d0\n\tmovea.l\t(sp)+,a4\n\tunlk\ta6\n\trts" % (sub, sub))
    if v == 0xFFFFFFFF: v = 0                           # the routine's nil case (-1 -> 0)
    emit("%s:\tmove.l\td0,d7\n\tcmpi.l\t#$%08X,d0" % (after, v))
    regs['d0'] = v
    mkill(sp[0] - 16, sp[0])
    chk()

def sh_neighbour():
    """move.l G.w,(sp) / move.l (sp)+,$94(a4): a global through the stack into a record"""
    g = pick_low(4, base=0, align=2)
    if rng.random() < 0.5: store(g, 4)
    v = mr(g, 4)
    d = pick_any(4)
    off = rng.choice([0x94, 0x7A, 0x4A, 0x82])
    emit("\tlea\t($%08X).l,a4" % ((d - off) & 0xFFFFFFFF))
    emit("\tsubq.l\t#4,sp\n\tmove.l\t($%04X).w,(sp)\n\tmove.l\t(sp)+,%d(a4)" % (g, off))
    mkill(sp[0] - 4, sp[0])
    mw(d, 4, v)
    if rng.random() < 0.8: check(d, 4)

def sh_pushpop():
    n = rng.randint(1, 10)
    if not room(4 * n + 64): return
    sizes = []
    for i in range(n):
        s = 2 if rng.random() < 0.12 else 4
        push(size=s); sizes.append(s)
        if rng.random() < 0.15: sp_peek()
    if rng.random() < 0.3: sh_direct()
    for s in reversed(sizes):
        pop_check(s)
        if rng.random() < 0.1: sp_peek()

def sh_movem():
    if not room(96): return
    rl = rng.sample(DREGS + AREGS, rng.randint(2, 8))
    rl.sort(key=lambda r: (r[0] == 'a', r))
    for r in rl:
        if r[0] == 'd': setd(r)
        else: seta(r, pick_any(4))
    saved = {r: regs[r] for r in rl}
    emit("\tmovem.l\t%s,-(sp)" % "/".join(rl))
    sp[0] -= 4 * len(rl)
    for i, r in enumerate(rl): mw(sp[0] + 4 * i, 4, saved[r])
    for r in rl:                                           # the registers get other values meanwhile
        if r[0] == 'd': setd(r)
        else: seta(r, pick_any(4))
    if rng.random() < 0.4: sh_direct()
    if rng.random() < 0.3: sp_peek()
    emit("\tmovem.l\t(sp)+,%s" % "/".join(rl))
    mkill(sp[0], sp[0] + 4 * len(rl))
    sp[0] += 4 * len(rl)
    for r in rl:
        regs[r] = saved[r]
        emit("\tmove.l\t%s,d7\n\tcmpi.l\t#$%08X,d7" % (r, saved[r]))
        chk()

def sh_link():
    if not room(160): return
    n = rng.choice([8, 12, 16, 32, 64])
    sub, after = L(), L()
    emit("\tjsr\t%s(pc)\n\tbra.w\t%s" % (sub, after))
    emit("%s:\tlink\ta6,#-%d" % (sub, n))
    a6 = sp[0] - 8                                      # the JSR's return address, then the saved a6
    base = sp[0]
    sp[0] = a6 - n
    locs = []
    for i in range(rng.randint(1, 4)):
        o = -rng.randrange(4, n + 1, 2)
        if o > -4: o = -4
        v = fresh()
        emit("\tmove.l\t#$%08X,%d(a6)" % (v, o))
        mw(a6 + o, 4, v); locs.append(o)
    if rng.random() < 0.6: sh_pushpop()
    if rng.random() < 0.4: sh_ba9c8()
    if rng.random() < 0.3: sh_direct()
    for o in locs:
        if all((a6 + o + i) in mem for i in range(4)):
            emit("\tmove.l\t%d(a6),d7\n\tcmpi.l\t#$%08X,d7" % (o, mr(a6 + o, 4)))
            chk()
    emit("\tunlk\ta6\n\trts")
    emit("%s:" % after)
    mkill(sp[0], base)
    sp[0] = base

def sh_direct():
    """stores and loads in the pools: the same location at once, an overlapping one, an alias"""
    a = pick_any(4)
    k = rng.random()
    size = rng.choice([4, 4, 4, 2, 2, 1])
    if k < 0.35:
        store(a, size); check(a, size)
    elif k < 0.55:
        store(a, 4)
        o, s2 = rng.choice([(2, 2), (0, 2), (1, 1), (3, 1), (-2, 4), (2, 4), (0, 4), (-1, 4), (1, 4)])
        check(a + o, s2)
    elif k < 0.7:
        store(a, 4); store(a + rng.choice([-2, 2, 1, 3, 0]), rng.choice([1, 2, 4])); check(a, 4); check(a - 2, 4); check(a + 2, 4)
    elif k < 0.85:
        # alias ping-pong: the same offset in two or three bases
        o = a & 0x7FFFF
        bases = rng.sample(LOW_BASES if o < 0x30000 else SAL_BASES, 2)
        store(bases[0] + o, 4); store(bases[1] + o, 4); check(bases[0] + o, 4); check(bases[1] + o, 4)
    else:
        check(a, size); check(pick_any(4), 4)

def sh_flush():
    k = rng.random()
    if k < 0.4: emit("\tcpusha\tdc")
    elif k < 0.55: emit("\tcpusha\tbc")
    elif k < 0.62: emit("\tcpusha\tic")
    elif k < 0.8: emit("\tpflusha")                      # the ATC emptied: table walks (and their U/M writes) from here on
    else:
        a = pick_any(4) if rng.random() < 0.5 else sp[0]
        emit("\tlea\t($%08X).l,a5\n\tcpushl\tdc,(a5)" % a)

def sh_coldstack():
    """the depth switch: the caches flushed, a burst of pushes (posted stores), loads at once"""
    emit("\tcpusha\tdc")
    k = rng.random()
    if k < 0.35: sh_pushpop()
    elif k < 0.55: sh_movem()
    elif k < 0.8: sh_link()
    else: sh_ba9c8()

def matrix():
    """--matrix: the $BA9C8 call in every cache state of its two lines, directed.
    global line: cold with the L2 holding it / cold and evicted from the L2 by an alias / resident
    clean / resident dirty; stack line of the temporary: cold / cold with a posted store of old
    data to the slot still draining / resident clean / resident dirty; the temporary at every even
    line offset (2-mod-4 and aligned, 14 = across two lines); the call at once or after a pause."""
    for goff in (0x2, 0x6, 0xA, 0xE):
        for soff in range(0, 16, 2):
            for gst in range(4):
                for sst in range(4):
                    for pause in (0, 1):
                        if rng.random() > float(opt.get('mfrac', '1.0')): continue
                        g = 0x9E0 + goff if rng.random() < 0.5 else (rng.randrange(LOW_OFF[0], LOW_OFF[1] - 32) & ~0xF) + goff
                        newsp = ((STK - 0x100 - rng.randrange(0, 0x200)) & ~0xF) + soff     # the slot is sp-16: the same line offset
                        emit("; matrix: global $%04X state %d, sp $%08X slot offset %d state %d, pause %d" % (g, gst, newsp, soff, sst, pause))
                        emit("\tlea\t($%08X).l,sp" % newsp)
                        mkill(STK_LOW - 0x400, STK + 0x100); sp[0] = newsp
                        v = fresh(); mw(g, 4, v)
                        emit("\tmove.l\t#$%08X,($%04X).w" % (v, g))
                        emit("\ttst.l\t($%04X).w\n\tcpusha\tdc" % g)                    # the line is in the SDRAM and in the L2, the L1 is empty
                        if gst == 1: emit("\ttst.l\t($%08X).l" % (0x00200000 + (g & ~0xF)))     # an alias takes the L2 slot (IDX <= 15)
                        if gst >= 2: emit("\ttst.l\t($%04X).w" % ((g & ~0xF) + (8 if goff < 8 else 0)))   # resident
                        if gst == 3:
                            v = fresh(); mw(g, 4, v)
                            emit("\tmove.l\t#$%08X,($%04X).w" % (v, g))                   # ... and dirty
                        if sst == 1: emit("\tmove.l\t#$FFFE03AA,-16(sp)")                 # a posted store of old data (the line is cold)
                        if sst >= 2: emit("\ttst.l\t-16(sp)")                              # resident
                        if sst == 3: emit("\tmove.l\t#$FFFE03AA,-16(sp)")                 # ... and the slot holds old data, dirty
                        if pause: emit("\tnop\n\tnop\n\tnop\n\tnop\n\tnop\n\tnop\n\tnop\n\tnop")
                        sub, after = L(), L()
                        emit("\tjsr\t%s(pc)\n\tbra.s\t%s" % (sub, after))
                        emit("%s:\tlink\ta6,#0\n\tmove.l\ta4,-(sp)\n\tsubq.l\t#4,sp\n\tmove.l\t($%04X).w,(sp)\n\tmovea.l\t(sp)+,a4" % (sub, g))
                        emit("\tcmpa.l\t#-1,a4\n\tbne.s\t%s_n\n\tsuba.l\ta4,a4\n%s_n:\tmove.l\ta4,d0\n\tmovea.l\t(sp)+,a4\n\tunlk\ta6\n\trts" % (sub, sub))
                        emit("%s:\tmove.l\td0,d7\n\tcmpi.l\t#$%08X,d0" % (after, v))
                        regs['d0'] = v
                        chk()
    emit("\tlea\t($%08X).l,sp" % STK); mkill(STK_LOW - 0x400, STK + 0x100); sp[0] = STK

def sh_move16():
    """BlockMove's MOVE16: whole lines read (the line path, the prefetch) and stored"""
    n = rng.randint(1, 8)
    src = (seq_addr() if rng.random() < 0.6 else pick_any(4)) & ~0xF
    dst = (seq_addr() if rng.random() < 0.7 else pick_low(4)) & ~0xF
    if abs(src - dst) < 16 * n + 16: return
    if rng.random() < 0.4: emit("\tcpusha\tdc")
    emit("\tlea\t($%08X).l,a4\n\tlea\t($%08X).l,a5" % (src, dst))
    for i in range(n):
        emit("\tmove16\t(a4)+,(a5)+")
        for j in range(16): mem[dst + 16 * i + j] = mem.get(src + 16 * i + j, 0)
        if rng.random() < 0.2:                             # a store into the line just copied or the next source line
            t = (dst + 16 * i + rng.randrange(0, 13)) if rng.random() < 0.5 else (src + 16 * (i + 1) + rng.randrange(0, 13))
            v = fresh(); emit("\tmove.l\t#$%08X,($%08X).l" % (v, t & ~1)); mw(t & ~1, 4, v)
    for i in range(rng.randint(1, 4)):
        check(dst + 4 * rng.randrange(0, 4 * n), 4)

def sh_ptab():
    """the page table: a pool page's descriptor rewritten with U and M clear (through the data cache,
    copyback), the ATC flushed - the walker must see the new descriptor and writes U/M back"""
    a = rng.choice([pick_low(4), pick_sal(4), seq_addr(), sp[0]])
    pte = 0x140000 + (a >> 13) * 4
    emit("\tmove.l\t#$%08X,($%08X).l" % ((a & ~0x1FFF) | 0x21, pte))
    emit("\tpflusha" if rng.random() < 0.7 else "\tlea\t($%08X).l,a5\n\tpflush\t(a5)" % a)
    if rng.random() < 0.5: sh_direct()

TRAPG = [0x9E2, 0x9D6, 0x9DE, 0x9EE, 0x9E6, 0xA02, 0x9B2, 0xA5A]     # the globals the trap routines read (2 mod 4)
def sh_trap():
    """the board's context: pushes into a COLD stack line (posted stores still draining), then an A-trap
    (exception frame, the dispatcher's register save and JSR) down into the $BA9C8 routine, whose frame and
    temporary lie in RESIDENT lines below; the routine's result checked, then the pushes popped"""
    if not room(160): return
    k = rng.randrange(len(TRAPG)); g = TRAPG[k]
    if rng.random() < 0.6: store(g, 4)
    v = mr(g, 4)
    npush = rng.randint(1, 4)
    # sp so that the pushes end at line offset 2 (the board), or anywhere
    if rng.random() < 0.6:
        newsp = ((sp[0] - 0x40) & ~0xF) + 2 + 4 * npush
        if newsp >= sp[0] or newsp > (sp[0] & ~0xF) + 0xE: newsp = sp[0]
        if newsp != sp[0]:
            emit("\tlea\t($%08X).l,sp" % newsp); mkill(newsp, sp[0]); sp[0] = newsp
    st = rng.randrange(4)
    if st != 3: emit("\tcpusha\tdc")
    if st in (1, 2):                                       # the lines below resident (read), the pushes' line cold
        base = (sp[0] - 4 * npush) & ~0xF
        for d in range(1, rng.randint(2, 5)): emit("\ttst.l\t($%08X).l" % (base - 16 * d + rng.choice([0, 4, 8, 12])))
    if st == 2 or rng.random() < 0.3:                      # ... and old data where the temporary will be
        emit("\tmove.l\t#$FFFE03AA,%d(sp)" % (-(4 * npush) - 44))
    for i in range(npush): push()
    emit("\tdc.w\t$%04X" % (0xA9E0 + k))                # the A-trap
    if v == 0xFFFFFFFF: v = 0
    emit("\tmove.l\td0,d7\n\tcmpi.l\t#$%08X,d0" % v)
    regs['d0'] = v
    mkill(sp[0] - 64, sp[0])
    chk()
    for i in range(npush): pop_check()

def sh_real():
    """the board's own code at its own addresses: jsr $BD586 -> jsr $BA9C8(pc) -> the global $9E2"""
    if 'romcode' in opt: return sh_ba9c8()
    g = 0x9E2
    if rng.random() < 0.6: store(g, 4)
    v = mr(g, 4)
    k = rng.random()
    if k < 0.3: emit("\tcpusha\tdc")
    elif k < 0.4: emit("\tcpusha\tbc")
    if rng.random() < 0.4: emit("\tmove.l\t#$FFFE03AA,-20(sp)")       # the temporary's slot: old data
    if rng.random() < 0.3: emit("\ttst.l\t-16(sp)")
    emit("\tjsr\t($000BD586).l")
    if v == 0xFFFFFFFF: v = 0
    emit("\tmove.l\td0,d7\n\tcmpi.l\t#$%08X,d0" % v)
    regs['d0'] = v
    mkill(sp[0] - 32, sp[0])
    chk()

def l2race():
    """--l2race: the minimal program for the L2 allocation race (run it with --romcode: only this
    data stream arms the prefetch). For every delay k a loop of four turns (the first warms the
    instruction cache, so the others run at full speed): line S (= C + 512 KB: the same L2 index for
    every IDX <= 15) is read (into the L1 and the L2) and thrown out of the L1 (cpusha dc); two
    sequential fills, C-32 and C-16, make the island prefetch line C; k one-clock instructions later
    a store to S+2 (an L1 miss: it goes to the island, and to the L2, where S still is). When the
    store's tag read in the L2 meets the prefetch answer's allocation of C, its four bytes are
    written into C's line. Then C is read (an L1 miss, an L2 hit) and must be zeros (the memory's),
    and S what was stored."""
    for k in range(0, int(opt.get('kmax', '40'))):
        c = 0x00340040 + 0x1000 * k
        sl = c + 0x80000
        v = fresh()
        l = L()
        emit("; l2race: delay %d" % k)
        emit("\tlea\t($%08X).l,a2\n\tlea\t($%08X).l,a3\n\tmove.l\t#$%08X,d5\n\tmoveq\t#3,d4" % (sl, c, v))
        emit("%s:\ttst.l\t(a2)\n\tcpusha\tdc\n\ttst.l\t-32(a3)\n\ttst.l\t-16(a3)" % l)
        for i in range(k): emit("\taddq.l\t#1,d6")
        emit("\tmove.l\td5,2(a2)")
        for i in range(20): emit("\taddq.l\t#1,d6")
        emit("\tmove.l\t(a3),d7\n\tcmpi.l\t#0,d7"); chk()
        emit("\tmove.l\t4(a3),d7\n\tcmpi.l\t#0,d7"); chk()
        emit("\tcpusha\tdc")
        emit("\tmove.l\t2(a3),d7\n\tcmpi.l\t#0,d7"); chk()
        emit("\tmove.l\t2(a2),d7\n\tcmp.l\td5,d7"); chk()
        emit("\tlea\t$100(a2),a2\n\tlea\t$100(a3),a3\n\tdbra\td4,%s" % l)

def seq_addr(): return rng.choice(SEQ_BASES) + 16 * rng.randrange(0, SEQ_LINES - 12)

def sh_seqread():
    """a sequential read stream with stores into the lines just ahead of it"""
    a = seq_addr()
    if rng.random() < 0.6: emit("\tcpusha\tdc")
    emit("\tlea\t($%08X).l,a5" % a)
    n1 = 4 * rng.randint(2, 4)
    p = a
    for i in range(n1):
        emit("\tcmpi.l\t#$%08X,(a5)+" % mr(p, 4)); chk(); p += 4
    for i in range(rng.randint(1, 4)):                  # stores into the next lines (posted: they miss the cache)
        t = p + rng.randrange(0, 44)
        s = rng.choice([4, 4, 2, 1])
        if s > 1: t &= ~1
        v = fresh() & ((1 << (8 * s)) - 1)
        emit("\tmove.%s\t%s,%d(a5)" % (szc(s), imm(v, s), t - p)); mw(t, s, v)
    for i in range(4 * rng.randint(2, 4)):
        emit("\tcmpi.l\t#$%08X,(a5)+" % mr(p, 4)); chk(); p += 4

def sh_seqwrite():
    a = seq_addr() + rng.choice([0, 0, 2, 4, 8, 14])
    n = rng.randint(8, 40)
    v0, step = fresh(), fresh() | 1
    l = L()
    emit("\tlea\t($%08X).l,a5\n\tmove.l\t#$%08X,d7\n\tmoveq\t#%d,d6\n%s:\tmove.l\td7,(a5)+\n\tadd.l\t#$%08X,d7\n\tdbra\td6,%s" % (a, v0, n - 1, l, step, l))
    for i in range(n): mw(a + 4 * i, 4, (v0 + i * step) & 0xFFFFFFFF)
    if rng.random() < 0.5:
        emit("\tlea\t($%08X).l,a5" % a)
        for i in range(rng.randint(2, n)):
            emit("\tcmpi.l\t#$%08X,(a5)+" % mr(a + 4 * i, 4)); chk()

def sh_walk():
    """the ROM's region walk: add.w dn,(a0)+ over a run of words"""
    if rng.random() < 0.6:
        a = seq_addr(); n = rng.randint(16, 200)
    else:
        a = pick_any(2) & ~1; n = rng.randint(4, 24)
    d = rng.choice([1, 1, 0x10, 0xFFFF, rng.randrange(1, 0x10000)])
    l = L()
    emit("\tlea\t($%08X).l,a5\n\tmove.w\t#$%04X,d7\n\tmove.w\t#%d,d6\n%s:\tadd.w\td7,(a5)+\n\tdbra\td6,%s" % (a, d, n - 1, l, l))
    for i in range(n): mw(a + 2 * i, 2, (mr(a + 2 * i, 2) + d) & 0xFFFF)
    for i in range(3): check(a + 2 * rng.randrange(0, n), 2)

def sweep(frac=1.0):
    """everything the model knows in the pools, longword by longword"""
    for b in LOW_BASES:
        for o in range(LOW_OFF[0], LOW_OFF[1], 4):
            if rng.random() < frac:
                emit("\tcmpi.l\t#$%08X,($%08X).l" % (mr(b + o, 4), b + o)); chk()
    for b in SAL_BASES:
        for o in range(SAL_OFF[0], SAL_OFF[1], 4):
            if rng.random() < frac * 0.5:
                emit("\tcmpi.l\t#$%08X,($%08X).l" % (mr(b + o, 4), b + o)); chk()
    for b in SEQ_BASES:
        emit("\tlea\t($%08X).l,a5" % b)
        for i in range(SEQ_LINES * 4):
            emit("\tcmpi.l\t#$%08X,(a5)+" % mr(b + 4 * i, 4)); chk()

SHAPES = [(sh_ba9c8, 14), (sh_neighbour, 6), (sh_pushpop, 12), (sh_movem, 8), (sh_link, 8), (sh_direct, 18),
          (sh_flush, 8), (sh_coldstack, 9), (sh_seqread, 7), (sh_seqwrite, 4), (sh_walk, 4), (sh_move16, 6), (sh_ptab, 3), (sh_trap, 12), (sh_real, 10)]
if ONLY:
    names = ONLY.split(',')
    SHAPES = [(f, w) for f, w in SHAPES if f.__name__[3:] in names]
tot = sum(w for f, w in SHAPES)
def shape():
    x = rng.randrange(tot)
    for f, w in SHAPES:
        if x < w: return f
        x -= w

# ------------------------------------------------------------------ the program
emit("; GENERATED by gen_stale.py %s (MegaMac 2026-11-05): see there" % " ".join(sys.argv[1:]))
emit("""NCHK	equ	$7000
NIRQ	equ	$700C
IRQP	equ	$01A80900
IRQS	equ	$01A31A00
	org	0
	dc.l	$0003F000
	dc.l	$40800400
	org	$400
start:	moveq	#0,d0
	movec	d0,itt0
	movec	d0,itt1
	movec	d0,dtt0
	movec	d0,dtt1
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	move.l	#$%08X,d0
	movec	d0,cacr
	move.l	#$%08X,sp
%s	lea	h_irq(pc),a0
	move.l	a0,$68
	lea	spur(pc),a0
	move.l	a0,$60
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	move.l	a0,$2C
	lea	atrap(pc),a0
	move.l	a0,$28			; the A-trap dispatcher
	lea	fault38(pc),a0
	move.l	a0,$38
	clr.l	NCHK
	clr.l	NIRQ
	cpusha	dc
	move.w	#$2000,sr
	move.w	#1,$50F3DFF0		; the interrupts may start""" % (CACR, STK, RAMCODE))
SWEEP = int(opt.get('sweep', '100'))
TRSUBS = "".join("""tr%d:	link	a6,#0
	move.l	a4,-(sp)
	subq.l	#4,sp
	move.l	($%04X).w,(sp)
	movea.l	(sp)+,a4
	cmpa.l	#-1,a4
	bne.s	.n%d
	suba.l	a4,a4
.n%d:	move.l	a4,d0
	movea.l	(sp)+,a4
	unlk	a6
	rts
""" % (i, g, i, i) for i, g in enumerate(TRAPG))
if 'romcode' not in opt:                                  # routine 0 ($9E2) is the board's own code
    TRSUBS = "tr0:\tjmp\t($000BD586).l\n" + TRSUBS[TRSUBS.index("tr1:"):]
if 'matrix' in opt: matrix()
if 'l2race' in opt: l2race()
for i in range(N):
    emit("; ---- %d: %s (sp=%08X)" % (i, "", sp[0]))
    f = shape()
    out[-1] = "; ---- %d: %s (sp=%08X)" % (i, f.__name__[3:], sp[0])
    f()
    if i % 16 == 15:                                     # the stack's line offset moves on
        d = rng.choice([4, 8, 12, 20, 2, 2, 6])
        if sp[0] & 3 == 0 and d & 2 == 0 and rng.random() < 0.7: d += 2
        if room(d + 256):
            emit("\tlea\t-%d(sp),sp" % d); sp[0] -= d
        elif sp[0] < STK - 0x200:
            emit("\tlea\t($%08X).l,sp" % STK); mkill(sp[0], STK); sp[0] = STK
    if SWEEP and i % SWEEP == SWEEP - 1:
        if rng.random() < 0.5: emit("\tcpusha\tdc")
        sweep(0.2)
emit("; ---- the final sweeps: warm (what the L1 holds), then cold (the L2 / the SDRAM)")
if 'nosweep' not in opt:
    sweep(0.5)
    emit("\tcpusha\tdc")
    sweep(1.0)
emit("""	move.l	#%d,NCHK
	cpusha	dc
	move.w	#$600D,$50F3DFF2
halt:	bra	halt

fail:	move.l	d7,$50F3DFFC		; the value read (the forms that load into a register)
	move.l	(sp),$50F3DFF8		; the check's return address (last: the bench's report register)
	move.w	#$FA5A,$50F3DFF2
	bra	halt

; the interrupt: its frame and its work on the program's stack, private data at alias addresses
h_irq:	movem.l	d0-d7/a0-a6,-(sp)
	addq.l	#1,(NIRQ).l
	move.l	(NIRQ).l,d0
	lea	(IRQP).l,a0
	move.l	d0,d1
	and.w	#$1FC,d1
	move.l	d0,0(a0,d1.w)		; private data on the low globals' L2 index
	move.l	2(a0,d1.w),d2
	lea	(IRQS).l,a1
	move.l	d0,2(a1,d1.w)		; ... and on the stack lines'
	move.l	($09E2).w,d3		; reads of the program's globals
	move.l	($09D6).w,d4
	link	a6,#-8
	move.l	d0,-4(a6)
	move.l	d3,-(sp)
	move.l	(sp)+,d5
	cmp.l	d3,d5
	beq.s	.i1
	bsr.l	fail
.i1:	cmp.l	-4(a6),d0
	beq.s	.i2
	bsr.l	fail
.i2:	unlk	a6
	%s
	move.w	#1,$50F3DFF6		; the device withdraws
	movem.l	(sp)+,d0-d7/a0-a6
	rte
spur:	rte
; the A-trap dispatcher (as the Toolbox's: registers saved, the trap word read from the code, the
; routine called through a table) and the routines: the Process Manager's $BA9C8, one per global
atrap:	movem.l	d1-d2/a0-a2,-(sp)
	movea.l	22(sp),a0		; the frame's PC = the trap word
	move.w	(a0),d1
	addq.l	#2,22(sp)
	and.w	#7,d1
	lea	trtab(pc),a1
	move.w	0(a1,d1.w*2),d2
	jsr	0(a1,d2.w)
	movem.l	(sp)+,d1-d2/a0-a2
	rte
trtab:	dc.w	tr0-trtab,tr1-trtab,tr2-trtab,tr3-trtab,tr4-trtab,tr5-trtab,tr6-trtab,tr7-trtab
%s
fault8:	move.l	2(sp),$50F3DFF8
	move.l	8(sp),$50F3DFFC
	move.w	#$FA08,$50F3DFF2
	bra	halt
faultC:	move.l	2(sp),$50F3DFF8
	move.w	#$FA0C,$50F3DFF2
	bra	halt
fault10: move.l	2(sp),$50F3DFF8
	move.w	#$FA10,$50F3DFF2
	bra	halt
fault38: move.l	2(sp),$50F3DFF8
	move.w	#$FA38,$50F3DFF2
	bra	halt
; the board's code, byte for byte (noqd_BA900.bin $BA9C8-$BA9EB, noqd_BD500.bin $BD586-$BD58D)
realA:	link	a6,#0
	move.l	a4,-(sp)
	subq.l	#4,sp
	move.l	($09E2).w,(sp)
	movea.l	(sp)+,a4
	cmpa.l	#-1,a4
	bne.s	.ra1
	moveq	#0,d0
	movea.l	d0,a4
.ra1:	move.l	a4,d0
	movea.l	-4(a6),a4
	unlk	a6
	rts
realAend:
realB:	dc.w	$4EBA,$D440		; jsr $ba9c8(pc) at $BD586
	movea.l	d0,a4
	move.l	a4,d0
	rts
realBend:
imgend:""" % (nchk[0], "" if 'noirqcode' in opt else "move.l\td0,d1\n\tand.w\t#$3C,d0\n\tbne.s\t.i3\n\tcpusha\tdc\n.i3:\tand.w\t#$3C,d1\n\tcmp.w\t#$20,d1\n\tbne.s\t.i4\n\tpflusha\n.i4:", TRSUBS))
print("\n".join(out))
