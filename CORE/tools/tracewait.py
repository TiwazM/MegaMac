#!/usr/bin/env python3
"""MegaMac: send serial commands to the firmware and keep reading the port until a line matching
a pattern arrives (or the timeout): for the single-shot watches 'g'/'G', which spin in the firmware
and report 'G' + WATCH_ON (0000 = the ring froze at the access) only when they hit.

    CORE/tools/tracewait.py -c a -c E -c G00100AF0FFFFFFFC -w '^G[0-9A-F]{4}' -t 900
"""
import argparse, os, re, select, sys, termios, time

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
    ap.add_argument('-c', '--cmd', action='append', default=[], help='command bytes to send (repeatable, in order)')
    ap.add_argument('-w', '--wait', default=r'^G[0-9A-F]{4}', help='regex of the line that ends the wait')
    ap.add_argument('-t', '--timeout', type=float, default=600.0)
    a = ap.parse_args()
    fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
    attr[4] = termios.B115200; attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    termios.tcflush(fd, termios.TCIOFLUSH)
    for c in a.cmd:
        for ch in c:
            os.write(fd, ch.encode('ascii')); time.sleep(0.05)
        print('sent: ' + c, flush=True)
        time.sleep(0.5)
    buf = b''; deadline = time.time() + a.timeout; pat = re.compile(a.wait)
    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.5)
        if not r: continue
        try: chunk = os.read(fd, 4096)
        except BlockingIOError: chunk = b''
        if not chunk: continue
        buf += chunk
        while b'\n' in buf:
            line, buf = buf.split(b'\n', 1)
            t = line.decode('ascii', 'replace').strip('\r ')
            print('%s  %s' % (time.strftime('%H:%M:%S'), t), flush=True)
            if pat.search(t):
                os.close(fd); return 0
    print('timeout', flush=True); os.close(fd); return 1

if __name__ == '__main__':
    sys.exit(main())
