#!/usr/bin/env python3
"""MegaMac: the QDAccel extension's state block (CORE/qdaccel/qdctx.h, version 11) read out of the
running Macintosh over the firmware's 'R' command and decoded: counters, the last 16 blits, the
_BitBlt hook's refusal ring. The block's address: Gestalt 'MMqd' on the Mac, or a scan of the system
heap for the magic (scanheap.py in the history, 2026-12-09).
    CORE/tools/ctxdump.py ADDR [-o this.bin] [-c previous.bin] [-f saved.bin]
-o saves the raw block, -c prints the counters' deltas against an earlier -o and only the log
entries added since, -f decodes a saved block instead of reading the board.
"""
import argparse, os, sys, termios, time, select, struct
ap = argparse.ArgumentParser()
ap.add_argument('addr')
ap.add_argument('-o', '--out')
ap.add_argument('-c', '--compare')
ap.add_argument('-f', '--file')
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('-r', '--rowbytes', type=int, default=832, help='the screen row stride for the XOR coverage (832 = 832x624 at 8 bit)')
a = ap.parse_args()
base = int(a.addr, 16)
SIZE = 2496 + 4 + 1024 * 16 + 48 + 8 + 128 + 4 + 1024 + 16 + 32 + 16 + 16   # version 29: rgnSpans[4]; 22: bbColor; 25: cpyFrm[256]; 24/25: plainSmp[4]   # version 12: the xlog ring behind textMax; 13..19: syncEnd, bbShield, opMask, bbRetN, bbRet[8]
def read_board():
    fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
    attr[4] = termios.B115200; attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    data = b''
    start = base & ~1
    termios.tcflush(fd, termios.TCIOFLUSH)
    b = -1
    while b + 1 < (SIZE + (base - start) + 255) // 256:
        b += 1
        os.write(fd, ('R%08X' % (start + 256 * b)).encode())
        buf = b''; line = None; t0 = time.time()
        while time.time() - t0 < 6.0:
            r, _, _ = select.select([fd], [], [], 0.2)
            if r:
                try: buf += os.read(fd, 4096)
                except BlockingIOError: pass
            if b'\n' in buf:
                line, buf = buf.split(b'\n', 1); break
        if line is None: sys.exit('no answer for block %d' % b)
        toks = line.decode('latin1').split()
        if any(len(t) != 4 or not all(c in '0123456789ABCDEFabcdef' for c in t) for t in toks) or len(toks) != 128:
            print('garbled answer for block %d, again' % b, file=sys.stderr); b -= 1; continue   # a noise byte on the line (2026-12-10)
        words = [int(t, 16) for t in toks]
        data += b''.join(w.to_bytes(2, 'big') for w in words)
    os.close(fd)
    return data[base - start:base - start + SIZE]
d = open(a.file, 'rb').read() if a.file else read_board()
if a.out: open(a.out, 'wb').write(d)
L = lambda o: struct.unpack('>I', d[o:o + 4])[0]
prev = open(a.compare, 'rb').read() if a.compare else None
P = (lambda o: struct.unpack('>I', prev[o:o + 4])[0]) if prev else None
if d[0:4] != b'MMqd': sys.exit('no magic at %08X: %s' % (base, d[0:4].hex()))
print('block %08X version %d enabled %d flushSel %d starts %d exitWhy %d' % (base, L(4), L(8), L(12), L(520), L(524)))
def cnt(name, o, n=1):
    v = [L(o + 4 * i) for i in range(n)]
    s = ' '.join('%d' % x for x in v)
    if P:
        dv = [L(o + 4 * i) - P(o + 4 * i) for i in range(n)]
        s += '   (+' + ' +'.join('%d' % x for x in dv) + ')'
    print('  %-28s %s' % (name, s))
cnt('rectCalls rectDone', 24, 2); cnt('bitsCalls bitsDone', 32, 2)
cnt('why W_*', 40, 14); cnt('verbs', 104, 8)
cnt('bbCalls bbFill bbCopy', 792, 3); cnt('bbWhy B_* (off inv mode dst depth pat src size)', 804, 8)
cnt('bbPatFill bbPatCopy', 836, 2); cnt('bbWhy2 P_*', 844, 4)
cnt('textCalls textDone textChars', 1604, 3); cnt('textWhy T_*', 1616, 16)
cnt('opCalls', 2260, 4); cnt('opDone', 2276, 4); cnt('opOff', 2292, 4)
cnt('bbGate', 2340, 4); cnt('hwRop bbRop', 2408, 5); cnt('txBlits txMiss txReset', 2428, 3)
cnt('nibFill nibCopy nibOdd', 2440, 3); cnt('hwRam rcCopies rcWhy', 2460, 6)
cnt('textOn textMin textMax', 1592, 2); cnt('textMax', 2492)
if L(4) >= 19:
    rn9 = L(18896); print('  bbRet (newest first):', ' '.join('%08X' % L(18900 + 4 * ((rn9 - 1 - k) & 7)) for k in range(min(rn9, 8))))
if L(4) >= 20:
    print('  bbRgn (non-rect regions refused):', L(18932))
    if L(4) >= 22: print('  bbColor (copies refused for colourising colours):', L(19068))
    if L(4) >= 28: print('  rgnHist (region refusals by rectangles of rgnA^rgnB^rgnC^MINRECT): none %d, 1: %d, 2-4: %d, 5-16: %d, 17-64: %d, more/too big: %d; two+ non-rect regions %d; overlapping multi-span copies %d' % tuple(L(20112 + 4 * i) for i in range(8)))
    if L(4) >= 29: print('  rgnSpans (version 29): _BitBlt calls drawn as several spans %d (spans %d); StdRect/StdBits calls drawn as spans %d, refused %d' % tuple(L(20160 + 4 * i) for i in range(4)))
    if L(4) >= 28: print('  cpySmp (the last copy, before its snapshot: fp, the caller SP, source PixMap, destination PixMap): %08X %08X %08X %08X' % (L(20144), L(20148), L(20152), L(20156)))
    elif L(4) >= 26: print('  cpySmp (the last copy, before its snapshot: fp, the caller SP, source PixMap, destination PixMap): %08X %08X %08X %08X' % (L(20112), L(20116), L(20120), L(20124)))
    if L(4) >= 25: print('  plainSmp (the last port judged not plain: port, portVersion:fgColor, rgbFg r:g, rgbBk r:g): %08X %08X %08X %08X' % (L(20096), L(20100), L(20104), L(20108)))
    fn = L(18936)
    for k in range(min(fn, 8)):
        e = 18940 + 16 * ((fn - 1 - k) & 7); f0 = L(e)
        print('  frame: RECTFLAG %04X rgnSizes A %2d B %2d C %2d  handles %08X %08X %08X' % (f0 >> 16, f0 & 31, (f0 >> 5) & 31, (f0 >> 10) & 31, L(e + 4), L(e + 8), L(e + 12)))
modes = [(m, L(1680 + 4 * m)) for m in range(64) if L(1680 + 4 * m)]
print('  bbModes (mode: calls refused on screen):', ' '.join('%d:%d' % x for x in modes))
logN = L(528); n0 = max(0, logN - 16)
if P: n0 = max(n0, P(528))
KIND = {1: 'StdRect fill', 2: 'StdBits copy', 3: 'BitBlt fill', 4: 'BitBlt copy', 5: 'pattern fill', 6: 'pattern copy', 7: 'text', 8: 'RAM copy'}
print('log: %d blits, showing %d..%d' % (logN, n0, logN - 1))
for i in range(n0, logN):
    e = 532 + 16 * (i & 15)
    k, dst, wh, x = L(e), L(e + 4), L(e + 8), L(e + 12)
    print('  %5d %-13s dst %08X %4dx%-4d x %08X' % (i, KIND.get(k, str(k)), dst, wh >> 16, wh & 0xFFFF, x))
rn = L(1936); r0 = max(0, rn - 16)
if P: r0 = max(r0, P(1936))
WHY = ['off', 'invert', 'mode', 'dst', 'depth', 'pattern', 'src', 'size']
print('bbRing: %d refusals on the screen, showing %d..%d' % (rn, r0, rn - 1))
for i in range(r0, rn):
    e = 1940 + 20 * (i & 15)
    q0, inv, sp, ra, wh = [L(e + 4 * j) for j in range(5)]
    print('  %5d why %-7s srcshift %d mode %d inv %d src %08X from %08X %4dx%d' % (i, WHY[q0 >> 24], (q0 >> 16) & 0xFF, q0 & 0xFFFF, inv, sp, ra, wh >> 16, wh & 0xFFFF))

if L(4) >= 12:
    XK = {1: 'rect', 2: 'copy', 3: 'fill', 4: 'copy', 5: 'pat', 6: 'patc', 7: 'text', 8: 'ram'}
    xn = L(2496); x0 = max(0, xn - 1024)
    if P: x0 = max(x0, P(2496))
    print('xlog: %d blits, showing %d..%d (kind rop inv dst w:h x)' % (xn, x0, xn - 1))
    cover = {}
    for i in range(x0, xn):
        e = 2500 + 16 * (i & 1023)
        k, dst, wh, x = L(e), L(e + 4), L(e + 8), L(e + 12)
        kind, rop, inv = k & 0xFF, (k >> 8) & 15, (k >> 12) & 1
        w, h = wh >> 16, wh & 0xFFFF
        if kind & 0x20:   # version 13: a refused _BitBlt - reason, mode, the destination's baseAddr, left:top in [2], w:h in [3]
            WHYB = ['off', 'invert', 'mode', 'dst', 'depth', 'pattern', 'src', 'size']
            print('  %5d ref   %-7s mode %2d dst base %08X at (%d,%d) %dx%d' % (i, WHYB[kind & 7], (k >> 8) & 0xFF, dst, wh >> 16, wh & 0xFFFF, x >> 16, x & 0xFFFF))
            continue
        col, row = dst % a.rowbytes, dst // a.rowbytes
        extra = ''
        if kind in (5, 6) and L(4) >= 17:   # version 17: MINRECT.top, bounds.top, MINRECT.left, bounds.left (low bytes, signed)
            sb = lambda v: v - 256 if v >= 128 else v
            extra = '  mr.top %4d bd.top %4d mr.left %4d bd.left %4d  rowphase ROM %2d hook %2d' % (sb(x >> 24), sb((x >> 16) & 0xFF), sb((x >> 8) & 0xFF), sb(x & 0xFF), (x >> 24) & 15, (((x >> 24) & 0xFF) - ((x >> 16) & 0xFF)) & 15)
        print('  %5d %-5s %s %d (%4d,%4d) %4dx%-4d x %08X%s' % (i, XK.get(kind, str(kind)), ['copy', 'or', 'XOR', 'bic'][rop & 3], inv, col, row, w, h, x, extra))
        if rop == 2 and dst < 0x200000:
            for yy in range(row, row + h):
                for xx in range(col, col + w):
                    cover[(xx, yy)] = cover.get((xx, yy), 0) + 1
    odd = sorted(k for k, v in cover.items() if v & 1)
    print('XOR coverage: %d pixels touched, %d an odd number of times' % (len(cover), len(odd)))
    for xx, yy in odd[:200]: print('  odd at (%d,%d) x%d' % (xx, yy, cover[(xx, yy)]))
