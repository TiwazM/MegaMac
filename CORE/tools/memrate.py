#!/usr/bin/env python3
"""MegaMac: the CPU's memory traffic by kind, per second, from two 't' dumps of the trace
device (CORE/tools/tracedump.py): the second status line of a dump carries the counters
snapshotted at the freeze - line fills (fi), fast-port writes (wr), table walks (wk),
other fast-port reads (or), RAM reads on the 16-bit bus (br: uncached, misaligned), L2 hits
(l2) and the VRAM fast-port writes and reads (vw, vr; 2026-10-27); the first line's fp= is the fast-port total.

    CORE/tools/memrate.py [-p /dev/cu.usbserial-101] [-i seconds] [-n samples]

Run it while the Mac does the work in question (a benchmark); each sample takes the
dump's ~10 s on top of the interval.
"""
import argparse, os, re, subprocess, sys, time

ap = argparse.ArgumentParser()
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('-i', '--interval', type=float, default=5.0)
ap.add_argument('-n', '--samples', type=int, default=6)
a = ap.parse_args()
here = os.path.dirname(os.path.abspath(__file__))
tmp = '/tmp/memrate.txt'
keys = ['fp', 'fi', 'wr', 'wk', 'or', 'br', 'l2', 'vw', 'vr']

def sample():
    subprocess.run([sys.executable, os.path.join(here, 'tracedump.py'), '-p', a.port, '-o', tmp, '-t', '20'],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    t = time.time()
    txt = open(tmp).read()
    v = {}
    for k in keys:
        m = re.search(r'\b%s=([0-9A-Fa-f]{8})' % k, txt)
        v[k] = int(m.group(1), 16) if m else None
    return t, v

prev = sample()
print('%8s' % 't', ''.join('%10s' % k for k in keys), '  (M/s)')
for i in range(a.samples):
    time.sleep(a.interval)
    cur = sample()
    dt = cur[0] - prev[0]
    row = []
    for k in keys:
        if prev[1][k] is None or cur[1][k] is None:
            row.append('%10s' % '-')
        else:
            row.append('%10.3f' % (((cur[1][k] - prev[1][k]) & 0xFFFFFFFF) / dt / 1e6))
    print('%8.0f' % (cur[0] - prev[0]), ''.join(row))
    prev = cur
