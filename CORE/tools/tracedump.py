#!/usr/bin/env python3
"""MegaMac: fetch the CPU trace over the MEGA65's USB serial port.

The firmware's HANDLE_CORE_IO reads the QNICE UART (115200 8N1, the second
channel of the FTDI that m65rs uses for JTAG, /dev/cu.usbserial-101 on Steve's
Mac): a 't' makes it freeze the trace ring and print the status line and all
1024 entries, oldest first, between "TRACE" and "END" (TRACE_DUMP in
m2m-rom.asm). No pyserial needed: termios does.

    CORE/tools/tracedump.py [-p /dev/cu.usbserial-101] [-o trace.txt] [-t 15]
    CORE/tools/tracedump.py -c vr        # filter: the video board, then reset the Mac
"""
import argparse, os, sys, termios, time, select

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
    ap.add_argument('-o', '--out', default=None, help='file for the dump (default: stdout)')
    ap.add_argument('-t', '--timeout', type=float, default=15.0, help='seconds to wait for END')
    ap.add_argument('-n', '--last', type=int, default=0, help='print only the last N entries')
    ap.add_argument('-c', '--cmd', default=None,
                    help="send these command bytes instead of a dump: r = reset the Mac, a/v/i/m = "
                         "trace filter all / video board $F9 / I/O slice $50 / RAM, e/E = the SONIC's DMA "
                         "accesses into the ring on/off (sonic-dmatrace); e.g. -c vr")
    ap.add_argument('-d', '--delay', type=float, default=0.3,
                    help="seconds between the characters of -c (the firmware takes one a main-loop pass; "
                         "digits sent back to back were dropped, 2026-12-08)")
    a = ap.parse_args()

    fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0                                   # iflag: raw
    attr[1] = 0                                   # oflag
    attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attr[3] = 0                                   # lflag: raw, no echo
    attr[4] = termios.B115200
    attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0
    attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    termios.tcflush(fd, termios.TCIOFLUSH)

    if a.cmd:
        for ch in a.cmd:
            os.write(fd, ch.encode('ascii'))
            time.sleep(a.delay)
            time.sleep(0.05)
        os.close(fd)
        print('sent: ' + a.cmd)
        return

    os.write(fd, b't')
    buf = b''
    deadline = time.time() + a.timeout
    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 4096)
            except BlockingIOError:
                chunk = b''
            if chunk:
                buf += chunk
                if b'\nEND' in buf or buf.endswith(b'END\r\n') or buf.endswith(b'END\n'):
                    break
    os.close(fd)

    text = buf.decode('ascii', 'replace').replace('\r\n', '\n').replace('\r', '\n')
    if 'TRACE' not in text:
        sys.stderr.write('no TRACE header received (%d bytes)\n' % len(buf))
        sys.stderr.write(text[-200:] + '\n')
        sys.exit(1)
    body = text[text.index('TRACE'):]
    lines = [l for l in body.split('\n') if l.strip()]
    if a.last:
        head = lines[:2]
        tail = [l for l in lines[2:] if l != 'END'][-a.last:]
        lines = head + tail + ['END']
    out = '\n'.join(lines) + '\n'
    if a.out:
        open(a.out, 'w').write(out)
        print('%d lines -> %s' % (len(lines), a.out))
    else:
        sys.stdout.write(out)
    if 'END' not in lines:
        sys.stderr.write('warning: no END (dump truncated)\n')
        sys.exit(2)

if __name__ == '__main__':
    main()
