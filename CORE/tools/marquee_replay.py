#!/usr/bin/env python3
"""MegaMac: replay PatCheck's marquee-as-a-region-difference case (g) (patcheck.c RunMarquee,
2026-12-08) and list the steps whose pieces touched a pixel - the pieces are the XOR of the
old and the new one-pixel frame, as the ROM's InvertRgn hands them to the _BitBlt hook, one
rectangle run per scanline per piece.

    marquee_replay.py X Y [--from-step N]     X,Y = PatCheck's "at +x,y" (bg-local, bg at 150,110)
    marquee_replay.py --dump N                 the pieces of step N
"""
import sys

def lcg(s): return (s * 25173 + 13849) & 0xFFFF

def frame_pixels(r):
    l, t, rt, b = r
    px = set()
    for x in range(l, rt): px.add((x, t)); px.add((x, b - 1))
    for y in range(t, b): px.add((l, y)); px.add((rt - 1, y))
    return px

def runs(px):
    """rectangle runs per scanline, as a region's pieces"""
    out = []
    for y in sorted(set(p[1] for p in px)):
        xs = sorted(p[0] for p in px if p[1] == y)
        x0 = xs[0]; x1 = x0
        for x in xs[1:]:
            if x == x1 + 1: x1 = x
            else: out.append((x0, y, x1 + 1, y + 1)); x0 = x1 = x
        out.append((x0, y, x1 + 1, y + 1))
    return out

def steps(nsteps=300):
    BG = (150, 110, 450, 360)
    seed = 12345
    # cases (b), (c), (d), (e) consume the LCG first: 800 + 800 + 800 + 600 calls
    for _ in range(800 + 800 + 800 + 600): seed = lcg(seed)
    prev = (200, 150, 260, 190)
    old = frame_pixels(prev)
    yield 0, prev, runs(old), None
    for i in range(nsteps):
        seed = lcg(seed); s1 = seed
        seed = lcg(seed); s2 = seed
        l, t, rt, b = prev
        l += s1 % 5 - 2; t += (s1 >> 7) % 5 - 2
        rt += s2 % 5 - 2; b += (s2 >> 7) % 5 - 2
        l = max(l, BG[0] + 2); t = max(t, BG[1] + 2)
        rt = min(rt, BG[2] - 2); b = min(b, BG[3] - 2)
        if rt - l < 3: rt = l + 3
        if b - t < 3: b = t + 3
        r = (l, t, rt, b)
        new = frame_pixels(r)
        diff = old ^ new
        yield i + 1, r, runs(diff), prev
        old = new; prev = r

def main():
    a = sys.argv[1:]
    if a and a[0] == '--dump':
        n = int(a[1])
        for i, r, rs, prev in steps():
            if i == n:
                print("step", i, "rect", r, "from", prev, len(rs), "pieces")
                for p in rs: print("  piece x %d..%d y %d  width %d" % (p[0], p[2] - 1, p[1], p[2] - p[0]))
        return
    x, y = int(a[0]) + 150, int(a[1]) + 110        # the bg's local -> window coordinates
    frm = 0
    if '--from-step' in a: frm = int(a[a.index('--from-step') + 1])
    print("pixel window %d,%d (bg-local +%s,%s)" % (x, y, a[0], a[1]))
    for i, r, rs, prev in steps():
        if i < frm: continue
        for p in rs:
            if p[0] <= x < p[2] and p[1] <= y < p[3]:
                print("step %3d: piece x %d..%d y %d (width %d; the step's rect %s, %d pieces)" % (i, p[0], p[2] - 1, p[1], p[2] - p[0], r, len(rs)))

if __name__ == '__main__': main()
