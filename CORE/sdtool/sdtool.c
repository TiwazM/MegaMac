/*
 * MegaMac: the SD card tool (M5, 2026-10-25). A System 7 application that lists the
 * MEGA65's SD card (the whole card, /megamac is a folder in it) and copies files from
 * it to the Macintosh.
 *
 * It talks to the core's firmware through the shared memory at $50F3C000 (share_buf.vhd,
 * Megamiga's shared folder) with the request protocol of MiSTer's MiSTerFileSystem
 * (CORE/share/share_msg.h in Megamiga): a request is written behind the flag words, the
 * firmware (SHARE_STEP, code bank BANK_SHARE) answers it from the FAT32 file system:
 *
 *   +$000  word: the request number, written last: ((n + 77) << 8) | n
 *   +$002  word: $A55A while the request is pending, the number once it is answered
 *   +$004  the request / the response: 32-bit big-endian fields, field 0 the size
 *   +$FF8  status: $4D53 ('MS'), bit 15 of the next word = the volume is present
 *   +$1000 the 4 KB data buffer of READ (QNICE word $800; +$800 was a bug that halved every copy, 2026-10-25)
 *
 * Built with Retro68 (build.sh); no resources: the window, its list and buttons are
 * made in code, messages go to the status line of the window. Several files at once:
 * shift-click / command-click in the list, then "Copy to Mac..." asks for the folder.
 * A running copy is stopped with the Cancel button (in Copy's place), Esc or Cmd-period
 * (2026-12-16); the partial file is deleted.
 */
#include <Multiverse.h>         /* Retro68's multiversal interfaces: the whole Toolbox */
#include <string.h>

/* ------------------------------------------------------------------ the shared memory */

#define SHARE_BASE      0x50F3C000UL
#define SHR_FLAG        ((volatile unsigned short *)(SHARE_BASE + 0x000))
#define SHR_REQ         ((volatile long *)(SHARE_BASE + 0x004))
#define SHR_REQB        ((volatile unsigned char *)(SHARE_BASE + 0x004))
#define SHR_STATUS      ((volatile unsigned short *)(SHARE_BASE + 0xFF8))
#define SHR_DATA        ((volatile unsigned char *)(SHARE_BASE + 0x1000))   /* the 4 KB data buffer (QNICE word $800) */
#define SHR_DATA_SIZE   4096

#define STATUS_MAGIC    0x4D53
#define STATUS_UP       0x8000

/* AmigaOS packet types the firmware answers */
#define A_LOCATE        8
#define A_FREELOCK      15
#define A_EXAMINE       23
#define A_EXNEXT        24
#define A_READ          82
#define A_FINDIN        1005
#define A_END           1007
#define SHARED_LOCK     (-2)
#define E_NOMORE        232             /* ERROR_NO_MORE_ENTRIES */

#define MAX_ENTRIES     256
#define NAME_MAX        63

typedef struct {
    Str63   name;
    unsigned long size;
    long    days, minute, tick;         /* the Amiga DateStamp */
    Boolean isDir;
} Entry;

static Entry        entries[MAX_ENTRIES];
static short        nEntries;
static long         dirKey[16];         /* the lock keys of the path, [0] = the root (0) */
static short        depth;
static Str255       pathName;

static WindowPtr    win;
static ListHandle   list;
static ControlHandle btnOpen, btnUp, btnCopy;
static ControlHandle btnCancel;         /* in Copy's place while a copy runs (2026-12-16) */
static Str255       statusText;
static Boolean      quitting;
static Boolean      copyAbort;          /* the running copy was cancelled (the button, Esc, Cmd-.) */
static unsigned long copyTotal;         /* the bytes of the file being copied, for the status line */

static void DrawWindow(void);

/* ------------------------------------------------------------------ the status line */

static void SetStatus(const unsigned char *s)
{
    Rect r;
    GrafPtr save;
    GetPort(&save);
    SetPort(win);
    BlockMoveData(s, statusText, s[0] + 1);
    r = win->portRect;
    r.top = r.bottom - 18;
    r.right -= 15;
    EraseRect(&r);
    MoveTo(r.left + 6, r.bottom - 5);
    DrawString(statusText);
    SetPort(save);
}

static void StatusWithNumber(const unsigned char *s, long n, const unsigned char *tail)
{
    Str255 t, num;
    short len = s[0];
    BlockMoveData(s, t, s[0] + 1);
    NumToString(n, num);
    if (len + num[0] + tail[0] > 250)
        return;
    BlockMoveData(num + 1, t + 1 + len, num[0]);
    len += num[0];
    BlockMoveData(tail + 1, t + 1 + len, tail[0]);
    len += tail[0];
    t[0] = len;
    SetStatus(t);
}

/* "Copying... 1234 of 56789 KB  (Cancel, Esc or Cmd-.)" */
static void CopyStatus(long done)
{
    Str255 t, num;
    const unsigned char *tail = "\p KB  (Cancel, Esc or Cmd-.)";
    short len;
    BlockMoveData("\pCopying... ", t, 12);
    len = t[0];
    NumToString(done / 1024, num);
    BlockMoveData(num + 1, t + 1 + len, num[0]); len += num[0];
    BlockMoveData(" of ", t + 1 + len, 4);        len += 4;
    NumToString((long)(copyTotal / 1024UL), num);
    BlockMoveData(num + 1, t + 1 + len, num[0]); len += num[0];
    BlockMoveData(tail + 1, t + 1 + len, tail[0]); len += tail[0];
    t[0] = len;
    SetStatus(t);
}

/* a copy runs without the main event loop: between two chunks the queued events are
   looked at for a cancel - the Cancel button (Copy's place), Esc, Cmd-period - and the
   window is redrawn when asked; everything else is dropped. Before (0.4-pre1 and
   earlier) a copy could not be stopped: a 571 MB file ran for an hour. */
static Boolean CheckCancel(void)
{
    EventRecord ev;
    if (copyAbort)
        return true;
    while (GetNextEvent(mDownMask | keyDownMask | autoKeyMask | updateMask, &ev)) {
        if (ev.what == keyDown || ev.what == autoKey) {
            char ch = ev.message & charCodeMask;
            if (ch == 27 || ((ev.modifiers & cmdKey) && ch == '.'))
                copyAbort = true;
        } else if (ev.what == mouseDown) {
            WindowPtr w;
            if (FindWindow(ev.where, &w) == inContent && w == win) {
                ControlHandle c;
                Point pt = ev.where;
                SetPort(win);
                GlobalToLocal(&pt);
                if (FindControl(pt, win, &c) && c == btnCancel && TrackControl(c, pt, NULL))
                    copyAbort = true;
            }
        } else if (ev.what == updateEvt && (WindowPtr)ev.message == win) {
            DrawWindow();
        }
    }
    return copyAbort;
}

/* the window during a copy: the Cancel button where "Copy to Mac..." was */
static void BeginCopy(void)
{
    copyAbort = false;
    SetPort(win);
    HideControl(btnCopy);
    ShowControl(btnCancel);
}

static void EndCopy(void)
{
    SetPort(win);
    HideControl(btnCancel);
    ShowControl(btnCopy);
}

/* ------------------------------------------------------------------ the transport */

/* write the request (its size in field 0) and wait for the answer: 0 = answered, else
   a timeout (the firmware does not run, or the folder is not there) */
static int SendRequest(long size)
{
    unsigned short n;
    unsigned long until;
    SHR_REQ[0] = size;
    SHR_FLAG[1] = 0xA55A;
    n = (SHR_FLAG[0] + 1) & 0xFF;
    n = ((n + 77) << 8) | n;
    SHR_FLAG[0] = n;
    until = TickCount() + 60 * 10;          /* 10 s: a large READ on a slow card */
    while (SHR_FLAG[1] != n) {
        if ((long)(TickCount() - until) > 0)
            return -1;
    }
    return 0;
}

static Boolean ShareUp(void)
{
    return SHR_STATUS[0] == STATUS_MAGIC && (SHR_STATUS[1] & STATUS_UP) != 0;
}

/* a BSTR (length byte + text) into the request at byte offset off */
static void PutName(long off, const unsigned char *name)
{
    short i;
    SHR_REQB[off] = name[0];
    for (i = 1; i <= name[0]; i++)
        SHR_REQB[off + i] = name[i];
}

/* LOCATE_OBJECT: key, mode, name -> the key of the object (or -1, error in *err) */
static long Locate(long key, const unsigned char *name, long *err)
{
    SHR_REQ[1] = A_LOCATE;
    SHR_REQ[2] = key;
    SHR_REQ[3] = SHARED_LOCK;
    PutName(16, name);
    if (SendRequest(16 + 1 + name[0]) != 0) { *err = -1; return -1; }
    if (!SHR_REQ[1]) { *err = SHR_REQ[2]; return -1; }
    return SHR_REQ[3];
}

static void FreeLock(long key)
{
    if (key == 0)
        return;
    SHR_REQ[1] = A_FREELOCK;
    SHR_REQ[2] = key;
    SendRequest(12);
}

/* EXAMINE / EXNEXT: fills e, returns 0, or the error code (E_NOMORE at the end) */
static long Examine(long key, long type, long *diskKey, Entry *e)
{
    unsigned char len, i;
    SHR_REQ[1] = type;
    SHR_REQ[2] = key;
    SHR_REQ[3] = *diskKey;
    if (SendRequest(16) != 0)
        return -1;
    if (!SHR_REQ[1])
        return SHR_REQ[2];
    *diskKey = SHR_REQ[3];
    e->isDir = SHR_REQ[4] > 0;          /* entry_type: > 0 directory, < 0 file */
    e->size = (unsigned long)SHR_REQ[5];
    e->days = SHR_REQ[7];
    e->minute = SHR_REQ[8];
    e->tick = SHR_REQ[9];
    len = SHR_REQB[40];
    if (len > NAME_MAX)
        len = NAME_MAX;
    e->name[0] = len;
    for (i = 1; i <= len; i++)
        e->name[i] = SHR_REQB[40 + i];
    return 0;
}

/* FINDINPUT: a file handle (or -1) */
static long OpenFile(long key, const unsigned char *name, long *err)
{
    SHR_REQ[1] = A_FINDIN;
    SHR_REQ[2] = key;
    PutName(12, name);
    if (SendRequest(12 + 1 + name[0]) != 0) { *err = -1; return -1; }
    if (!SHR_REQ[1]) { *err = SHR_REQ[2]; return -1; }
    return SHR_REQ[3];
}

/* READ: up to SHR_DATA_SIZE bytes into the data buffer -> the count (or -1) */
static long ReadFile(long fh, long length)
{
    if (length > SHR_DATA_SIZE)
        length = SHR_DATA_SIZE;
    SHR_REQ[1] = A_READ;
    SHR_REQ[2] = fh;
    SHR_REQ[3] = (long)SHR_DATA;
    SHR_REQ[4] = length;
    if (SendRequest(20) != 0)
        return -1;
    if (!SHR_REQ[1])
        return -1;
    return SHR_REQ[3];
}

static void CloseFile(long fh)
{
    SHR_REQ[1] = A_END;
    SHR_REQ[2] = fh;
    SendRequest(12);
}

/* ------------------------------------------------------------------ the listing */

static int CompareEntries(const Entry *a, const Entry *b)
{
    short i, n = a->name[0] < b->name[0] ? a->name[0] : b->name[0];
    if (a->isDir != b->isDir)
        return a->isDir ? -1 : 1;       /* folders first */
    for (i = 1; i <= n; i++) {
        unsigned char ca = a->name[i], cb = b->name[i];
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb)
            return ca < cb ? -1 : 1;
    }
    return a->name[0] - b->name[0];
}

static void SortEntries(void)
{
    short i, j;
    Entry t;
    for (i = 1; i < nEntries; i++) {
        t = entries[i];
        for (j = i - 1; j >= 0 && CompareEntries(&entries[j], &t) > 0; j--)
            entries[j + 1] = entries[j];
        entries[j + 1] = t;
    }
}

static void FillList(void)
{
    short i;
    Cell c;
    Str255 s, num;
    LSetDrawingMode(false, list);
    LDelRow(0, 0, list);
    for (i = 0; i < nEntries; i++) {
        LAddRow(1, i, list);
        BlockMoveData(entries[i].name, s, entries[i].name[0] + 1);
        if (entries[i].isDir) {
            BlockMoveData("\p  (folder)", num, 11);
        } else {
            unsigned long kb = (entries[i].size + 1023UL) / 1024UL;
            if (kb >= 10240UL) {                            /* 10 MB and up: in MB */
                NumToString((long)(kb / 1024UL), num);
                BlockMoveData("\p MB)", s, 5);               /* (s: a scratch for the unit) */
            } else {
                NumToString((long)kb, num);
                BlockMoveData("\p KB)", s, 5);
            }
            BlockMoveData(s + 1, num + 1 + num[0], 4);      /* number + " KB)" / " MB)" */
            num[0] += 4;
            BlockMoveData(entries[i].name, s, entries[i].name[0] + 1);
            BlockMoveData("  (", s + 1 + s[0], 3); s[0] += 3;
        }
        BlockMoveData(num + 1, s + 1 + s[0], num[0]); s[0] += num[0];
        c.h = 0; c.v = i;
        LSetCell(s + 1, s[0], c, list);
    }
    LSetDrawingMode(true, list);
    c.h = 0; c.v = 0;
    if (nEntries)
        LSetSelect(true, c, list);
    InvalRect(&(*list)->rView);
}

/* read the directory of the current key into entries[] */
static void ReadDirectory(void)
{
    long key = dirKey[depth], diskKey = 0, err;
    nEntries = 0;
    if (!ShareUp()) {
        SetStatus("\pThe SD card folder is not mounted (is the card in?)");
        FillList();
        return;
    }
    err = Examine(key, A_EXAMINE, &diskKey, &entries[0]);
    if (err) {
        StatusWithNumber("\pCannot read the folder (error ", err, "\p)");
        FillList();
        return;
    }
    while (nEntries < MAX_ENTRIES) {
        err = Examine(key, A_EXNEXT, &diskKey, &entries[nEntries]);
        if (err)
            break;
        nEntries++;
    }
    SortEntries();
    FillList();
    if (err != E_NOMORE && err != 0)
        StatusWithNumber("\pThe listing stopped (error ", err, "\p)");
    else
        StatusWithNumber("\p", nEntries, "\p items");
    SetStatus(pathName);
}

static short SelectedRow(void)
{
    Cell c;
    c.h = 0; c.v = 0;
    if (LGetSelect(true, &c, list))
        return c.v;
    return -1;
}

static void EnterFolder(short row)
{
    long err, key;
    if (depth >= 15)
        return;
    key = Locate(dirKey[depth], entries[row].name, &err);
    if (key < 0) {
        StatusWithNumber("\pCannot open the folder (error ", err, "\p)");
        return;
    }
    depth++;
    dirKey[depth] = key;
    if (pathName[0] + entries[row].name[0] + 1 < 250) {
        BlockMoveData(entries[row].name + 1, pathName + 1 + pathName[0], entries[row].name[0]);
        pathName[0] += entries[row].name[0];
        pathName[++pathName[0]] = '/';
    }
    ReadDirectory();
}

static void LeaveFolder(void)
{
    short i;
    if (depth == 0)
        return;
    FreeLock(dirKey[depth]);
    depth--;
    /* the path: drop the last component and its slash */
    i = pathName[0] - 1;
    while (i > 0 && pathName[i] != '/')
        i--;
    pathName[0] = i;
    ReadDirectory();
}

/* ------------------------------------------------------------------ copying */

/* a type and creator from the name's extension */
static void TypeFromName(const unsigned char *name, OSType *type, OSType *creator)
{
    short n = name[0];
    const unsigned char *e = name + 1 + n;
    *type = '????'; *creator = '????';
    if (n >= 4 && e[-4] == '.') {
        unsigned char a = e[-3] | 0x20, b = e[-2] | 0x20, c = e[-1] | 0x20;
        if (a == 't' && b == 'x' && c == 't') { *type = 'TEXT'; *creator = 'ttxt'; }
        if (a == 'h' && b == 'q' && c == 'x') { *type = 'TEXT'; *creator = 'SITx'; }
        if (a == 's' && b == 'i' && c == 't') { *type = 'SIT!'; *creator = 'SIT!'; }
        if (a == 'i' && b == 'm' && c == 'g') { *type = 'dImg'; *creator = 'dCpy'; }
        if (a == 'd' && b == 's' && c == 'k') { *type = 'dImg'; *creator = 'dCpy'; }
        if (a == 'i' && b == 's' && c == 'o') { *type = 'rohd'; *creator = 'ddsk'; }
    }
}

/* the first 128 bytes of a MacBinary file: its header? (the MacBinary II checks) */
static Boolean IsMacBinary(const unsigned char *h)
{
    return h[0] == 0 && h[74] == 0 && h[82] == 0 && h[1] >= 1 && h[1] <= 63;
}

static unsigned long GetLong(const unsigned char *p)
{
    return ((unsigned long)p[0] << 24) | ((unsigned long)p[1] << 16) | ((unsigned long)p[2] << 8) | p[3];
}

/* the Amiga DateStamp as Macintosh seconds since 1904 (27029 days before 1978) */
static unsigned long MacSeconds(const Entry *e)
{
    return ((unsigned long)e->days + 27029UL) * 86400UL + (unsigned long)e->minute * 60UL + (unsigned long)e->tick / 50UL;
}

/* the Disk Copy 4.2 data checksum: the big-endian words summed, the sum rotated right by one
   after each */
static void Dc42Sum(unsigned long *sum, const volatile unsigned char *d, long n)
{
    long i;
    unsigned long v = *sum;
    for (i = 0; i + 1 < n; i += 2) {
        v += ((unsigned long)d[i] << 8) | d[i + 1];
        v = (v >> 1) | (v << 31);
    }
    *sum = v;
}

static OSErr WriteFork(short refNum, long fh, long total, long *progress, const unsigned char *name, unsigned long *sum)
{
    long left = total, got, count;
    OSErr err = noErr;
    while (left > 0) {
        if (CheckCancel())
            return userCanceledErr;
        got = ReadFile(fh, left);
        if (got < 0)
            return ioErr;
        if (got == 0)
            break;
        if (sum)
            Dc42Sum(sum, SHR_DATA, got);
        count = got;
        err = FSWrite(refNum, &count, (void *)SHR_DATA);
        if (err)
            return err;
        left -= got;
        *progress += got;
        if ((*progress & 0xFFFF) < 4096 || left == 0)
            CopyStatus(*progress);
    }
    return noErr;
}

/* what a file is before copying it: its name on the Mac, type and creator, the forks of
   a MacBinary file. Reads the first 128 bytes. */
typedef struct {
    Str63          macName;
    OSType         type, creator;
    Boolean        macBinary;
    Boolean        dc42;            /* a raw floppy image: gets a Disk Copy 4.2 header on the copy */
    unsigned char  dc42Enc, dc42Fmt;
    unsigned long  dataLen, rsrcLen;
    unsigned short finderFlags;
} Probe;


static Boolean ProbeEntry(Entry *e, Probe *p)
{
    long fh, err, got;
    unsigned char header[128];
    BlockMoveData(e->name, p->macName, e->name[0] + 1);
    if (p->macName[0] > 31)
        p->macName[0] = 31;
    TypeFromName(e->name, &p->type, &p->creator);
    p->macBinary = false;
    p->dc42 = false;
    p->dataLen = e->size;
    p->rsrcLen = 0;
    p->finderFlags = 0;
    fh = OpenFile(dirKey[depth], e->name, &err);
    if (fh < 0) {
        StatusWithNumber("\pCannot open the file (error ", err, "\p)");
        return false;
    }
    if (e->size >= 128) {
        got = ReadFile(fh, 128);
        if (got == 128) {
            short i;
            for (i = 0; i < 128; i++)
                header[i] = SHR_DATA[i];
            if (IsMacBinary(header)) {
                p->macBinary = true;
                BlockMoveData(header + 1, p->macName, header[1] + 1);
                if (p->macName[0] > 31)
                    p->macName[0] = 31;
                p->type = GetLong(header + 65);
                p->creator = GetLong(header + 69);
                p->finderFlags = (unsigned short)header[73] << 8 | header[101];
                p->dataLen = GetLong(header + 83);
                p->rsrcLen = GetLong(header + 87);
            } else if (p->type == 'dImg' && !(header[0x52] == 1 && header[0x53] == 0)) {
                /* 2026-12-04: an .img/.dsk without the Disk Copy 4.2 magic ($0100 at $52) is a
                   RAW image. Typed 'dImg' Disk Copy 6.3.3 read a raw floppy's zeros as a header,
                   refused it with -8819 and, with the QDAccel INIT loaded, bombed (type 1) on its
                   own error path; typed as a raw device image ('rohd') it wants a partition map
                   and fails with -39. So a raw FLOPPY (400K/800K/720K/1440K, what the core's
                   Floppy: line takes) gets a real Disk Copy 4.2 header on the copy (the name, the
                   sizes, the checksum, the encoding and format, the magic) - the same thing
                   CORE/tools/raw2dc42.py does on the Mac - and any other size is typed as a raw
                   device image. */
                if (e->size == 409600L)       { p->dc42 = true; p->dc42Enc = 0; p->dc42Fmt = 0x12; }
                else if (e->size == 819200L)  { p->dc42 = true; p->dc42Enc = 1; p->dc42Fmt = 0x22; }
                else if (e->size == 737280L)  { p->dc42 = true; p->dc42Enc = 2; p->dc42Fmt = 0x24; }
                else if (e->size == 1474560L) { p->dc42 = true; p->dc42Enc = 3; p->dc42Fmt = 0x22; }
                else { p->type = 'rohd'; p->creator = 'ddsk'; }
            }
        }
    }
    CloseFile(fh);
    return true;
}

/* copy the entry to the file spec (created here; an existing file is replaced) */
static Boolean CopyToSpec(Entry *e, Probe *p, FSSpec *spec)
{
    long fh, err, progress = 0;
    OSErr oerr;
    short refNum;
    copyTotal = p->dataLen + p->rsrcLen;
    FSpDelete(spec);
    oerr = FSpCreate(spec, p->creator, p->type, smSystemScript);
    if (oerr) {
        StatusWithNumber("\pCannot create the file (error ", oerr, "\p)");
        return false;
    }
    fh = OpenFile(dirKey[depth], e->name, &err);
    if (fh < 0) {
        StatusWithNumber("\pCannot open the file (error ", err, "\p)");
        return false;
    }
    if (p->macBinary) {
        /* skip the header, then the data fork, its padding, the resource fork */
        long pad;
        ReadFile(fh, 128);
        oerr = FSpOpenDF(spec, fsWrPerm, &refNum);
        if (!oerr) {
            oerr = WriteFork(refNum, fh, p->dataLen, &progress, e->name, NULL);
            FSClose(refNum);
        }
        pad = (128 - (p->dataLen & 127)) & 127;
        if (!oerr && pad)
            ReadFile(fh, pad);
        if (!oerr && p->rsrcLen) {
            oerr = FSpOpenRF(spec, fsWrPerm, &refNum);
            if (!oerr) {
                oerr = WriteFork(refNum, fh, p->rsrcLen, &progress, e->name, NULL);
                FSClose(refNum);
            }
        }
    } else if (p->dc42) {
        /* the Disk Copy 4.2 header (84 bytes) in front of the raw floppy, the data checksum
           summed while the data streams and written into the header at the end */
        unsigned char hdr[84];
        unsigned long sum = 0;
        long count;
        short n = p->macName[0], i;
        if (n >= 4 && p->macName[n - 3] == '.')
            n -= 4;                                        /* the name without its .img */
        if (n > 63)
            n = 63;
        memset(hdr, 0, sizeof(hdr));
        hdr[0] = (unsigned char)n;
        for (i = 0; i < n; i++)
            hdr[1 + i] = p->macName[1 + i];
        hdr[0x40] = (unsigned char)(p->dataLen >> 24); hdr[0x41] = (unsigned char)(p->dataLen >> 16);
        hdr[0x42] = (unsigned char)(p->dataLen >> 8);  hdr[0x43] = (unsigned char)p->dataLen;
        hdr[0x50] = p->dc42Enc; hdr[0x51] = p->dc42Fmt; hdr[0x52] = 1; hdr[0x53] = 0;
        oerr = FSpOpenDF(spec, fsWrPerm, &refNum);
        if (!oerr) {
            count = 84;
            oerr = FSWrite(refNum, &count, hdr);
            if (!oerr)
                oerr = WriteFork(refNum, fh, p->dataLen, &progress, e->name, &sum);
            if (!oerr) {
                hdr[0] = (unsigned char)(sum >> 24); hdr[1] = (unsigned char)(sum >> 16);
                hdr[2] = (unsigned char)(sum >> 8);  hdr[3] = (unsigned char)sum;
                oerr = SetFPos(refNum, fsFromStart, 0x48);
                count = 4;
                if (!oerr)
                    oerr = FSWrite(refNum, &count, hdr);
            }
            FSClose(refNum);
        }
    } else {
        oerr = FSpOpenDF(spec, fsWrPerm, &refNum);
        if (!oerr) {
            oerr = WriteFork(refNum, fh, p->dataLen, &progress, e->name, NULL);
            FSClose(refNum);
        }
    }
    CloseFile(fh);
    if (oerr) {
        if (oerr == userCanceledErr)
            SetStatus("\pCopy cancelled.");
        else
            StatusWithNumber("\pThe copy failed (error ", oerr, "\p)");
        FSpDelete(spec);                                   /* the partial file goes */
        return false;
    }
    /* the Finder flags of a MacBinary file and the date of the original */
    {
        CInfoPBRec pb;
        Str63 n;
        BlockMoveData(spec->name, n, spec->name[0] + 1);
        memset(&pb, 0, sizeof(pb));
        pb.hFileInfo.ioNamePtr = n;
        pb.hFileInfo.ioVRefNum = spec->vRefNum;
        pb.hFileInfo.ioDirID = spec->parID;
        pb.hFileInfo.ioFDirIndex = 0;
        if (PBGetCatInfoSync(&pb) == noErr) {
            pb.hFileInfo.ioNamePtr = n;
            pb.hFileInfo.ioDirID = spec->parID;
            if (p->macBinary)
                pb.hFileInfo.ioFlFndrInfo.fdFlags = p->finderFlags & ~0x0100;   /* not "inited" */
            pb.hFileInfo.ioFlMdDat = MacSeconds(e);
            pb.hFileInfo.ioFlCrDat = pb.hFileInfo.ioFlMdDat;
            PBSetCatInfoSync(&pb);
        }
    }
    return true;
}

/* the selected rows, in order; returns their number */
static short SelectedRows(short *rows)
{
    Cell c;
    short n = 0;
    c.h = 0; c.v = 0;
    while (n < MAX_ENTRIES && LGetSelect(true, &c, list)) {
        rows[n++] = c.v;
        c.v++;
    }
    return n;
}

/* one file: ask for its name and place; several: ask for the folder once */
static void CopySelection(void)
{
    static short rows[MAX_ENTRIES];
    short n = SelectedRows(rows), i, files = 0, done = 0;
    StandardFileReply reply;
    Probe p;
    FSSpec spec;

    for (i = 0; i < n; i++)
        if (!entries[rows[i]].isDir)
            files++;
    if (files == 0) {
        if (n == 1)
            EnterFolder(rows[0]);
        return;
    }
    if (files == 1) {
        Entry *e = NULL;
        for (i = 0; i < n; i++)
            if (!entries[rows[i]].isDir)
                e = &entries[rows[i]];
        if (!ProbeEntry(e, &p))
            return;
        StandardPutFile("\pCopy to the Macintosh as:", p.macName, &reply);
        if (!reply.sfGood) {
            SetStatus(pathName);
            return;
        }
        BeginCopy();
        if (CopyToSpec(e, &p, &reply.sfFile))
            StatusWithNumber("\pCopied ", (long)((p.dataLen + p.rsrcLen) / 1024UL), "\p KB");
        EndCopy();
        return;
    }
    StandardPutFile("\pCopy the files into the folder of (the name is ignored):", "\pSelected files", &reply);
    if (!reply.sfGood) {
        SetStatus(pathName);
        return;
    }
    BeginCopy();
    for (i = 0; i < n; i++) {
        Entry *e = &entries[rows[i]];
        if (e->isDir)
            continue;
        if (!ProbeEntry(e, &p))
            break;
        FSMakeFSSpec(reply.sfFile.vRefNum, reply.sfFile.parID, p.macName, &spec);
        if (!CopyToSpec(e, &p, &spec))
            break;
        done++;
    }
    EndCopy();
    if (copyAbort && done > 0)
        StatusWithNumber("\pCancelled; copied ", done, "\p files before");
    else if (!copyAbort)
        StatusWithNumber("\pCopied ", done, "\p files");
}

/* ------------------------------------------------------------------ the window */

static void DoAction(short which)
{
    if (which == 1) {                   /* Open: a folder, or copy the file(s) */
        short row = SelectedRow();
        if (row >= 0 && entries[row].isDir) EnterFolder(row); else CopySelection();
    } else if (which == 2) {            /* Up */
        LeaveFolder();
    } else if (which == 3) {            /* Copy to Mac... */
        CopySelection();
    }
}

static void DrawWindow(void)
{
    Rect r;
    SetPort(win);
    BeginUpdate(win);
    EraseRect(&win->portRect);
    DrawControls(win);
    r = (*list)->rView;
    InsetRect(&r, -1, -1);
    FrameRect(&r);
    LUpdate(win->visRgn, list);
    MoveTo(win->portRect.left + 6, win->portRect.bottom - 5);
    DrawString(statusText);
    EndUpdate(win);
}

static void DoMouse(EventRecord *ev)
{
    WindowPtr w;
    short part = FindWindow(ev->where, &w);
    Point p;
    ControlHandle c;
    switch (part) {
        case inGoAway:
            if (TrackGoAway(w, ev->where))
                quitting = true;
            break;
        case inDrag:
            DragWindow(w, ev->where, &qd.screenBits.bounds);
            break;
        case inContent:
            if (w != FrontWindow()) {
                SelectWindow(w);
                break;
            }
            SetPort(w);
            p = ev->where;
            GlobalToLocal(&p);
            if (FindControl(p, w, &c) && c == (*list)->vScroll) {
                LClick(p, ev->modifiers, list);   /* the list's own scroll bar: the List Manager scrolls (2026-11-07: it was tracked as a plain control and scrolled nothing) */
            } else if (c) {
                if (TrackControl(c, p, NULL)) {
                    if (c == btnOpen) DoAction(1);
                    else if (c == btnUp) DoAction(2);
                    else if (c == btnCopy) DoAction(3);
                }
            } else if (PtInRect(p, &(*list)->rView)) {
                if (LClick(p, ev->modifiers, list))
                    DoAction(1);        /* a double click: open or copy */
            }
            break;
        case inMenuBar:
        case inSysWindow:
        default:
            break;
    }
}

static void MakeWindow(void)
{
    Rect r, bounds, cells;
    Point cell;
    SetRect(&r, 40, 60, 40 + 420, 60 + 300);
    win = NewWindow(NULL, &r, "\pMegaMac SD Card", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    TextFont(0);
    TextSize(12);
    SetRect(&r, 10, 10, 410 - 15, 300 - 56);
    SetRect(&bounds, 0, 0, 1, 0);
    cell.h = 0; cell.v = 0;
    list = LNew(&r, &bounds, cell, 0, win, true, false, false, true);
    (*list)->selFlags = 0;              /* several files: shift-click a range, command-click single ones */
    SetRect(&r, 10, 300 - 44, 90, 300 - 24);
    btnOpen = NewControl(win, &r, "\pOpen", true, 0, 0, 1, pushButProc, 0);
    SetRect(&r, 100, 300 - 44, 180, 300 - 24);
    btnUp = NewControl(win, &r, "\pUp", true, 0, 0, 1, pushButProc, 0);
    SetRect(&r, 250, 300 - 44, 410, 300 - 24);
    btnCopy = NewControl(win, &r, "\pCopy to Mac...", true, 0, 0, 1, pushButProc, 0);
    btnCancel = NewControl(win, &r, "\pCancel", false, 0, 0, 1, pushButProc, 0);   /* shown while a copy runs */
    statusText[0] = 0;
}

int main(void)
{
    EventRecord ev;
    long resp;

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();
    MaxApplZone();

    MakeWindow();
    depth = 0;
    dirKey[0] = 0;
    BlockMoveData("\p/", pathName, 2);

    if (Gestalt(gestaltAddressingModeAttr, &resp) != noErr || !(resp & (1L << gestalt32BitAddressing))) {
        SetStatus("\pTurn 32-Bit Addressing on (Memory control panel) and restart.");
    } else if (SHR_STATUS[0] != STATUS_MAGIC) {
        SetStatus("\pNo MegaMac shared folder: this needs a MegaMac core with M5.");
    } else {
        ReadDirectory();
    }

    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 10, NULL)) {
            switch (ev.what) {
                case mouseDown:
                    DoMouse(&ev);
                    break;
                case keyDown:
                case autoKey: {
                    char ch = ev.message & charCodeMask;
                    if ((ev.modifiers & cmdKey) && (ch == 'q' || ch == 'Q'))
                        quitting = true;
                    else if (ch == 13 || ch == 3)
                        DoAction(1);
                    else if (ch == 8 && (ev.modifiers & cmdKey))
                        DoAction(2);
                    break;
                }
                case updateEvt:
                    if ((WindowPtr)ev.message == win)
                        DrawWindow();
                    break;
                case activateEvt:
                    if ((WindowPtr)ev.message == win) {
                        SetPort(win);
                        LActivate((ev.modifiers & activeFlag) != 0, list);
                    }
                    break;
                default:
                    break;
            }
        }
    }
    /* the locks of the path */
    while (depth > 0) {
        FreeLock(dirKey[depth]);
        depth--;
    }
    return 0;
}
