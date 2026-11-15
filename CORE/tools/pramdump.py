#!/usr/bin/env python3
"""MegaMac: the Macintosh's 256 PRAM bytes over the serial trace port.

Sends the firmware's 'M' command (HANDLE_CORE_IO) and prints the 16 lines of 16 bytes
it answers with; with -o the raw bytes go to a file (256 bytes) for a diff:

    CORE/tools/pramdump.py [-p /dev/cu.usbserial-101] [-o before.bin]
    CORE/tools/pramdump.py -d before.bin after.bin      # the bytes that differ

The serial port is the same one tracedump.py uses - one reader at a time. Anything the
firmware printed earlier (the "aa:vv PRAM: saved" log lines) comes out first and is
shown as is.
"""
import argparse, os, re, select, sys, termios, time

LINE = re.compile(rb'(?<![0-9A-F])([0-9A-F]{4}): ((?:[0-9A-F]{4} ?){16})')   # not ^: the first line may follow a log line


def read_pram(port, timeout=5.0):
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0; attr[1] = 0
    attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attr[3] = 0
    attr[4] = termios.B115200; attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    buf = b''                                   # no flush: the firmware's log lines come first
    time.sleep(0.3)
    while True:
        r, _, _ = select.select([fd], [], [], 0.1)
        if not r: break
        try:
            c = os.read(fd, 4096)
        except BlockingIOError:
            c = b''
        if not c: break
        buf += c
    os.write(fd, b'M')
    end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                c = os.read(fd, 4096)
            except BlockingIOError:
                c = b''
            if c:
                buf += c
                if buf.count(b'\n00F0: ') or buf.count(b'00F0: '):
                    if len(LINE.findall(buf)) >= 16:
                        break
    os.close(fd)
    return buf


def parse(buf):
    pram = bytearray(256)
    got = 0
    for m in LINE.finditer(buf):
        base = int(m.group(1), 16)
        words = m.group(2).split()
        for i, w in enumerate(words):
            pram[base + i] = int(w, 16) & 0xFF
        got += 1
    return pram if got == 16 else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
    ap.add_argument('-o', '--out', default=None, help='write the 256 bytes to this file')
    ap.add_argument('-d', '--diff', nargs=2, metavar='BIN', help='diff two saved dumps instead')
    a = ap.parse_args()
    if a.diff:
        x = open(a.diff[0], 'rb').read(); y = open(a.diff[1], 'rb').read()
        n = 0
        for i in range(256):
            if x[i] != y[i]:
                print('%02X: %02X -> %02X' % (i, x[i], y[i])); n += 1
        print('%d byte(s) differ' % n)
        return
    buf = read_pram(a.port)
    text = buf.decode('ascii', 'replace')
    pre = text[:text.find('0000: ')] if '0000: ' in text else text
    if pre.strip():
        print('--- earlier output on the port ---'); print(pre.strip()); print('---')
    pram = parse(buf)
    if pram is None:
        print('no complete dump (got %d bytes):' % len(buf)); print(text); sys.exit(1)
    for base in range(0, 256, 16):
        print('%02X: %s' % (base, ' '.join('%02X' % b for b in pram[base:base + 16])))
    if a.out:
        open(a.out, 'wb').write(bytes(pram)); print('-> ' + a.out)


if __name__ == '__main__':
    main()
