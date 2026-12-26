#!/usr/bin/env python3
"""MegaMac: the ROM's SCSI scan at a boot, out of the trace ring (bootscan, 2026-12-26).
    CORE/tools/bootscan.py <seconds> <dump.txt>      then CORE/tools/scsilog.py dump.txt
Resets the Mac from the firmware ('r': the core reset, the filters and the DMA-record flag
re-applied) and sends 't' <seconds> later, which freezes the ring at that moment. Set the
ring to the SCSI records first (tracedump.py -c fFFFFFFF0FFFFFFFF; -c e). On the 0.5 core
the firmware's re-mount holds the Mac until ~3.5 s, the ROM scans the targets at ~3.6-3.8 s
and the System's reads (one a millisecond) wrap the 512-command ring within half a second:
3.75 s shows the first commands, 3.9 s the whole scan (every target's DDM, driver and map
reads and the first HFS read), 4.3 s is too late. A single-shot watch is no use here: it
gives up on any serial byte, the 'r' included. The decode names target 3 (the inbox) '?'.
"""
import os, sys, termios, time, select
fd = os.open('/dev/cu.usbserial-101', os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
attr = termios.tcgetattr(fd); attr[0]=0; attr[1]=0
attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3]=0
attr[4]=termios.B115200; attr[5]=termios.B115200
attr[6][termios.VMIN]=0; attr[6][termios.VTIME]=0
termios.tcsetattr(fd, termios.TCSANOW, attr); termios.tcflush(fd, termios.TCIOFLUSH)
def rd_until(pat, secs):
    buf=b''; dl=time.time()+secs
    while time.time()<dl:
        r,_,_=select.select([fd],[],[],0.05)
        if r:
            try: c=os.read(fd,4096)
            except BlockingIOError: c=b''
            buf+=c
            if pat in buf: return buf, True
    return buf, False
t0=time.time()
os.write(fd,b'r')
time.sleep(float(sys.argv[1]))
termios.tcflush(fd, termios.TCIFLUSH)
os.write(fd,b't')
buf, ok = rd_until(b'END', 90)
open(sys.argv[2],'wb').write(buf)
print("dump", ok, len(buf), "bytes, t sent at +%.2f s" % float(sys.argv[1]))
os.close(fd)
