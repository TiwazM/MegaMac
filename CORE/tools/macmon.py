#!/usr/bin/env python3
"""MegaMac: the machine driven from outside over the MEGA65's USB serial port (the firmware's
serial monitor, HANDLE_CORE_IO in m2m-rom.asm; the core's remote-control device C_DEV_MAC_RC,
mega65.vhd; after z486MEGA65's / MegaPPC's remote control, 2026-12-11).

    macmon.py type TEXT             type TEXT on the Mac's keyboard: the MEGA65's keys by their
                                    labels (mac_keyboard.vhd), so the US layout's characters;
                                    {NAME} for a key or keys held together: {RETURN} {ESC} {TAB}
                                    {BS} {UP} {DOWN} {LEFT} {RIGHT} {F1} {CMD+Q} {CMD+SHIFT+3}
                                    {CMD+OPT+ESC} {HELP} (the help menu's key)
    macmon.py key NAME [NAME...]    the same for named keys only
    macmon.py mouse DX DY           move the mouse (counts; right and down +)
    macmon.py mouse to X Y          the pointer to the screen's X, Y (pixels, to a few pixels):
                                    into the top left corner, then in small steps
    macmon.py mouse click|double|down|up
    macmon.py mount UNIT PATH       mount the image file PATH (from the card's root, e.g.
                                    /megamac/games/x.img) as UNIT: disk, cd, floppy or 0..2
    macmon.py eject UNIT            eject it (cd or floppy). A CD the Mac has mounted is locked
                                    (PREVENT MEDIUM REMOVAL): put it away from the Finder first
                                    (the volume selected, {CMD+Y}), then eject
    macmon.py keys KEY...           the help menu's keys: UP DOWN LEFT RIGHT RETURN SPACE RUNSTOP
                                    HELP F1 F3 (HELP opens and closes the menu)
    macmon.py hdmi FILE.png         the HDMI picture through MEGA65 Studio (CORE/tools/hdmigrab.sh:
                                    the pointer, the menu, any palette), squeezed to 4:3; the way
                                    to look at the screen. No other Studio may be open.
    macmon.py raw COMMAND           a firmware command as it is, its reply printed (e.g. 'd')

A key event costs a serial command (~1 ms); the keyboard's matrix is scanned at 1 kHz over
80 keys, so a key is held ~100 ms before its release and ~100 ms after (MACMON_KEY_MS). The
serial port: -p or MACMON_PORT (default /dev/cu.usbserial-101). One serial reader at a time.
"""
import os, sys, time, termios, select

PORT = os.environ.get("MACMON_PORT", "/dev/cu.usbserial-101")
KEY_MS = float(os.environ.get("MACMON_KEY_MS", "100")) / 1000.0

# mac_keyboard.vhd's table: the MEGA65 key numbers (the matrix scan's) by what they type
KEYS = dict(zip("3wa4zse5rdc6tfx7ygb8huv9ijm0kon", [8, 9, 10, 11, 12, 13, 14, 16, 17, 18, 20, 19, 22, 21, 23,
                                                   24, 25, 26, 28, 27, 29, 30, 31, 32, 33, 34, 36, 35, 37, 38, 39]))
KEYS.update({"+": 40, "p": 41, "l": 42, "-": 43, ".": 44, ":": 45, "@": 46, ",": 47, "\\": 48, "*": 49,
             ";": 50, "=": 53, "^": 54, "/": 55, "1": 56, "`": 57, "2": 59, " ": 60, "q": 62,
             "\n": 1, "\t": 65, "\b": 0, "\x1b": 63})
SHIFTED = dict(zip('!"#$%&\'()_>[<|}?~{', '1234567890-.:,\\*/`@'))   # Shift + the key below
for _c in "abcdefghijklmnopqrstuvwxyz":
    SHIFTED[_c.upper()] = _c
NAMED = {"RETURN": 1, "ENTER": 1, "BS": 0, "DEL": 0, "FWDDEL": 75, "TAB": 65, "ESC": 63, "SPACE": 60,
         "UP": 73, "DOWN": 7, "LEFT": 74, "RIGHT": 2, "HOME": 51, "HELP": 67, "CAPS": 72,
         "F1": 4, "F3": 5, "F5": 6, "F7": 3, "F9": 68, "F11": 69, "F13": 70, "NOSCROLL": 64,
         "SHIFT": 15, "RSHIFT": 52, "CTRL": 58, "CMD": 61, "MEGA": 61, "OPT": 66, "ALT": 66}
for _c, _k in KEYS.items():
    if _c.isalnum():
        NAMED[_c.upper()] = _k
UNITS = {"disk": 0, "cd": 1, "floppy": 2, "0": 0, "1": 1, "2": 2}
MENU_KEYS = {"UP": 0x0001, "DOWN": 0x0002, "LEFT": 0x0004, "RIGHT": 0x0008, "RETURN": 0x0010,
             "SPACE": 0x0020, "RUNSTOP": 0x0040, "HELP": 0x0080, "F1": 0x0100, "F3": 0x0200}


class Serial:
    def __init__(self, port):
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        a = termios.tcgetattr(self.fd)
        a[0] = 0; a[1] = 0; a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; a[3] = 0
        a[4] = termios.B115200; a[5] = termios.B115200
        a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, a)
        termios.tcflush(self.fd, termios.TCIFLUSH)

    def send(self, s):
        os.write(self.fd, s.encode("latin1"))

    def read_until(self, mark, secs):
        buf = b""
        end = time.time() + secs
        while time.time() < end:
            r, _, _ = select.select([self.fd], [], [], 0.05)
            if r:
                try:
                    buf += os.read(self.fd, 4096)
                except BlockingIOError:
                    pass
            if mark and mark in buf and b"\n" in buf[buf.find(mark):]:
                break                          # the mark and the rest of its line
        return buf.decode("latin1", "replace")


def cmd4(ser, letter, word):
    ser.send("%s%04X" % (letter, word & 0xFFFF))
    time.sleep(0.004)                      # the main loop's turn: a byte a slice


def key_event(ser, num, down):
    cmd4(ser, "k", (0x100 if down else 0) | (num & 0x7F))


def press(ser, nums):
    for n in nums:
        key_event(ser, n, True)
    time.sleep(KEY_MS)
    for n in reversed(nums):
        key_event(ser, n, False)
    time.sleep(KEY_MS)


def type_text(ser, text):
    i = 0
    while i < len(text):
        z = text[i]
        end = text.find("}", i) if z == "{" else -1
        names = text[i + 1:end].upper().split("+") if end > i else []
        if names and all(n in NAMED for n in names):
            press(ser, [NAMED[n] for n in names])
            i = end + 1
            continue
        if z in SHIFTED:
            press(ser, [15, KEYS[SHIFTED[z]]])
        elif z in KEYS:
            press(ser, [KEYS[z]])
        else:
            sys.exit("no key for %r" % z)
        i += 1


def mouse_move(ser, dx, dy, step=100, pause=0.0):
    while dx or dy:                            # the register's dy is up +
        sx, sy = max(-step, min(step, dx)), max(-step, min(step, dy))
        cmd4(ser, "c", ((-sy) & 0xFF) << 8 | (sx & 0xFF))
        dx, dy = dx - sx, dy - sy
        if pause:
            time.sleep(pause)


def mouse_to(ser, x, y):
    # into the top left corner, then in steps of 10 counts; MACMON_MOUSE_SCALE = pixels a count
    scale = float(os.environ.get("MACMON_MOUSE_SCALE", "1.0"))
    mouse_move(ser, -2000, -2000)
    time.sleep(float(os.environ.get("MACMON_HOME_WAIT", "1.5")))
    mouse_move(ser, round(x / scale), 0, 10, 0.04)
    mouse_move(ser, 0, round(y / scale), 10, 0.04)


def mouse_button(ser, down):
    cmd4(ser, "b", 1 if down else 0)


def mouse_click(ser, double):
    for _ in range(2 if double else 1):
        mouse_button(ser, True); time.sleep(0.08)
        mouse_button(ser, False); time.sleep(0.12)


def unit(name):
    if name.lower() not in UNITS:
        sys.exit("unit: disk, cd, floppy or 0..2")
    return UNITS[name.lower()]


def mount(ser, u, path):
    if not path or len(path) > 63 or any(not 32 <= ord(c) < 127 for c in path):
        sys.exit("the path: 1..63 ASCII characters, from the card's root")
    ser.send("N%04X%s\r" % (u, path))
    out = ser.read_until(b"MOUNT ", 60)
    out = out[out.find("MOUNT "):] if "MOUNT " in out else out
    print(out.strip() or "no answer (an older firmware?)")
    return "MOUNT OK" in out


def eject(ser, u):
    ser.send("n%04X" % u)
    out = ser.read_until(b"EJECT ", 10)
    out = out[out.find("EJECT "):] if "EJECT " in out else out
    print(out.strip() or "no answer (an older firmware?)")
    if "EJECT ERR" in out and u == 1:
        print("(the Mac holds the disc: put it away from the Finder first - the volume selected, key CMD+Y)")


def menu_keys(ser, names):
    for n in names:
        if n.upper() not in MENU_KEYS:
            sys.exit("menu keys: " + " ".join(MENU_KEYS))
        cmd4(ser, "K", MENU_KEYS[n.upper()])
        time.sleep(0.2)                        # one at a time for the menu


def hdmi(name):
    import subprocess
    name = os.path.abspath(name)
    if os.path.exists(name):
        os.remove(name)
    subprocess.run(["open", "-g", "-n", "-W", "-a",
                    os.environ.get("M65_STUDIO", os.path.expanduser("~/Applications/MEGA65 Studio.app")),
                    "--args", "--selftest-live", os.environ.get("M65_CAPTURE", "UGREEN 15390"), name])
    if not os.path.exists(name):
        sys.exit("no picture (is another MEGA65 Studio open?)")
    if os.environ.get("M65_CAPTURE_WIDE") != "1":   # the card stretches 4:3 to 1360 x 768
        subprocess.run(["sips", "-z", "768", "1024", name], stdout=subprocess.DEVNULL)
    print(name)


def main():
    args = sys.argv[1:]
    port = PORT
    if len(args) >= 2 and args[0] == "-p":
        port, args = args[1], args[2:]
    if not args:
        print(__doc__); return
    if args[0] == "hdmi" and len(args) == 2:
        hdmi(args[1]); return
    ser = Serial(port)
    if args[0] == "type" and len(args) == 2:
        type_text(ser, args[1])
    elif args[0] == "key" and len(args) >= 2:
        for n in args[1:]:
            type_text(ser, "{" + n + "}")
    elif args[:2] == ["mouse", "to"] and len(args) == 4:
        mouse_to(ser, int(args[2]), int(args[3]))
    elif args[0] == "mouse" and len(args) == 2 and args[1] in ("click", "double", "down", "up"):
        if args[1] in ("down", "up"):
            mouse_button(ser, args[1] == "down")
        else:
            mouse_click(ser, args[1] == "double")
    elif args[0] == "mouse" and len(args) == 3:
        mouse_move(ser, int(args[1]), int(args[2]))
    elif args[0] == "mount" and len(args) == 3:
        sys.exit(0 if mount(ser, unit(args[1]), args[2]) else 1)
    elif args[0] == "eject" and len(args) == 2:
        eject(ser, unit(args[1]))
    elif args[0] == "keys" and len(args) >= 2:
        menu_keys(ser, args[1:])
    elif args[0] == "raw" and len(args) == 2:
        ser.send(args[1])
        print(ser.read_until(None, 2.0), end="")
    else:
        print(__doc__); sys.exit(2)


if __name__ == "__main__":
    main()
