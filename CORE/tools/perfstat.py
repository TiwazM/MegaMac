#!/usr/bin/env python3
"""MegaMac: the island's performance counters (perf, 2026-12-27) over the serial monitor.

The firmware's 'u' snapshots the sixteen 48-bit counters of mac_trace's window 4 and prints
"PERF " + 16 x 12 hex digits. This takes two snapshots and prints the difference with the derived
figures (CPI, the stall breakdown, the miss rates, the L2's hit rate, redirects and walks per 1000
instructions), so a Finder session, a Quake demo or a benchmark shows where its clocks went.

    CORE/tools/perfstat.py                # a snapshot, Enter, a second snapshot, the difference
    CORE/tools/perfstat.py -i 30          # the second snapshot 30 s after the first
    CORE/tools/perfstat.py --one          # one snapshot, the raw counters

The counters (one event a bit of the island's dbg_perf, ap040_pipe_core.v / the compat):
 0 cyc      CPU clocks (45.4 MHz)              8 bcc      conditional branches resolved
 1 ret      instructions retired               9 ifetch   instruction fetches served (fast or slow path)
 2 uop      micro-ops committed (EX busy)     10 imiss    instruction line fills started
 3 sthold   clocks WB held a store            11 dacc     data accesses served (reads and stores)
 4 memwait  clocks EA-fetch waited for a read 12 dmiss    data line fills started (write-allocate too)
 5 empty    clocks the pipe was empty         13 l2look   L2 lookups judged (fills that missed the L1s)
 6 redir    back-end redirects (flushes)      14 l2hit    ... that hit
 7 idredir  ID's guessed-taken redirects      15 walk     table walks started
"""
import argparse, os, re, sys, termios, time

NAMES = ['cyc', 'ret', 'uop', 'sthold', 'memwait', 'empty', 'redir', 'idredir',
         'bcc', 'ifetch', 'imiss', 'dacc', 'dmiss', 'l2look', 'l2hit', 'walk']
CLK = 45.4e6


def open_port(port):
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
    attr[4] = termios.B115200; attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    termios.tcflush(fd, termios.TCIOFLUSH)
    return fd


def sample(fd, timeout=5.0):
    termios.tcflush(fd, termios.TCIFLUSH)
    os.write(fd, b'u')
    buf = b''
    deadline = time.time() + timeout
    pat = re.compile(rb'PERF ((?:[0-9A-F]{12} ){16})')
    while time.time() < deadline:
        try:
            d = os.read(fd, 4096)
        except BlockingIOError:
            d = b''
        if d:
            buf += d
            m = pat.search(buf)
            if m:
                return [int(x, 16) for x in m.group(1).split()]
        else:
            time.sleep(0.01)
    sys.exit('no PERF line within %.0f s (got %r)' % (timeout, buf[-200:]))


def pct(a, b):
    return '%6.1f %%' % (100.0 * a / b) if b else '      - '


def per_k(a, b):
    return '%7.2f' % (1000.0 * a / b) if b else '      -'


def report(d):
    c = {n: v for n, v in zip(NAMES, d)}
    cyc, ret = c['cyc'], c['ret']
    secs = cyc / CLK
    print('interval %.3f s (%d clocks), %d instructions, %d micro-ops' % (secs, cyc, ret, c['uop']))
    if ret:
        print('CPI %.3f   IPC %.3f   %.2f M instructions/s' % (cyc / ret, ret / cyc, ret / secs / 1e6 if secs else 0))
    other = cyc - c['uop'] - c['sthold'] - c['memwait'] - c['empty']
    print('clocks:  EX busy %s   store hold %s   read wait %s   pipe empty %s   other %s' %
          (pct(c['uop'], cyc), pct(c['sthold'], cyc), pct(c['memwait'], cyc), pct(c['empty'], cyc), pct(other, cyc)))
    print('         (the stall terms can overlap: a read wait with a store held counts in both)')
    print('fetch:   %d served, %d line fills = %s miss' % (c['ifetch'], c['imiss'], pct(c['imiss'], c['ifetch'])))
    print('data:    %d served, %d line fills = %s miss' % (c['dacc'], c['dmiss'], pct(c['dmiss'], c['dacc'])))
    print('L2:      %d lookups, %d hits = %s hit;  %d to the SDRAM' %
          (c['l2look'], c['l2hit'], pct(c['l2hit'], c['l2look']), c['l2look'] - c['l2hit']))
    print('per 1000 instructions: I fills %s  D fills %s  L2 misses %s  redirects %s  ID redirects %s  Bcc %s  walks %s' %
          (per_k(c['imiss'], ret), per_k(c['dmiss'], ret), per_k(c['l2look'] - c['l2hit'], ret),
           per_k(c['redir'], ret), per_k(c['idredir'], ret), per_k(c['bcc'], ret), per_k(c['walk'], ret)))
    if secs:
        print('per second: %.0f I fills, %.0f D fills, %.0f L2 misses, %.0f redirects, %.0f walks' %
              (c['imiss'] / secs, c['dmiss'] / secs, (c['l2look'] - c['l2hit']) / secs, c['redir'] / secs, c['walk'] / secs))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
    ap.add_argument('-i', '--interval', type=float, default=None, help='seconds between the two snapshots (default: Enter)')
    ap.add_argument('--one', action='store_true', help='one snapshot, the raw counters')
    ap.add_argument('--raw', action='store_true', help='print the raw counters of both snapshots too')
    a = ap.parse_args()
    fd = open_port(a.port)
    s1 = sample(fd)
    if a.one or a.raw:
        for n, v in zip(NAMES, s1):
            print('%-8s %14d' % (n, v))
    if a.one:
        return
    if a.interval is None:
        input('first snapshot taken - run the test, then press Enter ')
    else:
        time.sleep(a.interval)
    s2 = sample(fd)
    if a.raw:
        print('---')
        for n, v in zip(NAMES, s2):
            print('%-8s %14d' % (n, v))
        print('---')
    d = [(b - x) & ((1 << 48) - 1) for x, b in zip(s1, s2)]
    report(d)


if __name__ == '__main__':
    main()
