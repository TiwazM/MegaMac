/*
 * MegaMac: CD Test (2026-12-16) - why the Finder's copy of The 7th Guest's AT.GJD fails.
 *
 * The SCSI log showed the Finder reading the file in 128-block READ(10)s, all good, until a
 * 17-block read at block 953 after which the CD got no command at all (no retry, no REQUEST
 * SENSE) and the Finder said "disk error". This app repeats the shapes two ways and prints
 * one line per case with the error, the status byte and a byte sum of the data against the
 * sums computed from the image on the PC:
 *   S: raw READ(10)s to the CD target (SCSI ID 3) through the old SCSI Manager (as the floppy
 *      driver extension does), with the buffer at various alignments and three TIB shapes
 *      (one scInc for the whole transfer, a 2048-byte scInc loop, a 512-byte loop);
 *   F: File Manager reads of "The 7th Guest:T7G:AT.GJD" the Finder's way (1.5 MB requests)
 *      and the exact request that failed.
 * The CD must be mounted (the Floppy: line holds this app's image). Built with Retro68.
 */
#include <Multiverse.h>
#include <string.h>

#define CD_ID       3
#define SCSI_WAIT   600L            /* ticks SCSIComplete waits for the status (10 s) */
#define BUFSZ       (1572864L + 4096L)

typedef struct TIB { short op; long p1, p2; } __attribute__((packed)) TIB;
enum { scInc = 1, scNoInc = 2, scAdd = 3, scMove = 4, scLoop = 5, scNop = 6, scStop = 7 };

static short SCSIGet(void)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.w #1,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSISelect(short id)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.w %1,-(%%sp)\n\tmove.w #2,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "d"(id) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSICmd(const void *cdb, short len)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.w %2,-(%%sp)\n\tmove.w #3,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(cdb), "d"(len) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSIComplete(short *stat, short *msg, long wait)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.l %2,-(%%sp)\n\tmove.l %3,-(%%sp)\n\tmove.w #4,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(stat), "a"(msg), "d"(wait) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSIRead(const TIB *tib)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.w #5,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(tib) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}

/* ------------------------------------------------------------------ the window and its log */
static WindowPtr win;
static Str255 lines[40];
static short nlines;

static void Redraw(void)
{
    short i;
    SetPort(win);
    EraseRect(&win->portRect);
    for (i = 0; i < nlines; i++) {
        MoveTo(8, 14 + 12 * i);
        DrawString(lines[i]);
    }
}

static void Log(const unsigned char *s)
{
    if (nlines < 40) {
        BlockMoveData(s, lines[nlines], s[0] + 1);
        nlines++;
    }
    SetPort(win);
    MoveTo(8, 14 + 12 * (nlines - 1));
    DrawString(s);
}

static void Cat(Str255 t, const unsigned char *s)
{
    short n = s[0];
    if (t[0] + n > 255) n = 255 - t[0];
    BlockMoveData(s + 1, t + 1 + t[0], n);
    t[0] += n;
}
static void CatNum(Str255 t, long v)
{
    Str255 n;
    NumToString(v, n);
    Cat(t, n);
}
static void CatHex(Str255 t, unsigned long v)
{
    static const char *h = "0123456789ABCDEF";
    unsigned char s[9];
    short i;
    s[0] = 8;
    for (i = 7; i >= 0; i--) { s[1 + i] = h[v & 15]; v >>= 4; }
    Cat(t, s);
}

/* ------------------------------------------------------------------ the data */
static unsigned long ByteSum(const unsigned char *p, long n)
{
    unsigned long s = 0;
    while (n-- > 0) s += *p++;
    return s;
}

static unsigned char *buf;          /* 16-byte aligned */

/* READ(10) n blocks at lba into buf + off; shape 0 = one scInc, 1 = 2048-byte loop, 2 = 512-byte loop */
static void CaseS(long lba, short n, short off, short shape, unsigned long want)
{
    unsigned char cdb[10];
    TIB tib[3];
    short err, err2, stat = -1, msg = -1;
    long len = (long)n * 2048, t0 = TickCount(), t1;
    unsigned long sum;
    Str255 s;
    unsigned char *p = buf + off;

    memset(cdb, 0, sizeof(cdb));
    cdb[0] = 0x28;
    cdb[2] = (unsigned char)(lba >> 24); cdb[3] = (unsigned char)(lba >> 16);
    cdb[4] = (unsigned char)(lba >> 8);  cdb[5] = (unsigned char)lba;
    cdb[7] = (unsigned char)(n >> 8);    cdb[8] = (unsigned char)n;
    memset(p, 0xEE, len);

    s[0] = 0;
    Cat(s, "\pS lba "); CatNum(s, lba); Cat(s, "\p n "); CatNum(s, n);
    Cat(s, "\p off "); CatNum(s, off); Cat(s, shape == 0 ? "\p whole" : shape == 1 ? "\p loop2048" : "\p loop512");
    Cat(s, "\p: ");

    err = SCSIGet();
    if (err == 0) err = SCSISelect(CD_ID);
    if (err == 0) err = SCSICmd(cdb, 10);
    if (err == 0) {
        if (shape == 0) {
            tib[0].op = scInc; tib[0].p1 = (long)p; tib[0].p2 = len;
            tib[1].op = scStop; tib[1].p1 = 0; tib[1].p2 = 0;
        } else {
            long chunk = shape == 1 ? 2048 : 512;
            tib[0].op = scInc; tib[0].p1 = (long)p; tib[0].p2 = chunk;
            tib[1].op = scLoop; tib[1].p1 = -10; tib[1].p2 = len / chunk;
            tib[2].op = scStop; tib[2].p1 = 0; tib[2].p2 = 0;
        }
        err = SCSIRead(tib);
    }
    err2 = SCSIComplete(&stat, &msg, SCSI_WAIT);
    t1 = TickCount();
    sum = ByteSum(p, len);
    Cat(s, "\perr "); CatNum(s, err); Cat(s, "\p/"); CatNum(s, err2);
    Cat(s, "\p stat "); CatNum(s, stat); Cat(s, "\p msg "); CatNum(s, msg);
    Cat(s, "\p "); CatNum(s, (t1 - t0) * 1000L / 60); Cat(s, "\p ms ");
    Cat(s, sum == want ? "\pdata OK" : "\pdata BAD ");
    if (sum != want) CatHex(s, sum);
    Log(s);
}

/* a marker in the core's SCSI log: a 1-block raw read of block `k` (k = the case number) */
static void Marker(short k)
{
    unsigned char cdb[10];
    TIB tib[2];
    short stat, msg;
    memset(cdb, 0, sizeof(cdb));
    cdb[0] = 0x28; cdb[5] = (unsigned char)k; cdb[8] = 1;
    if (SCSIGet() == 0 && SCSISelect(CD_ID) == 0 && SCSICmd(cdb, 10) == 0) {
        tib[0].op = scInc; tib[0].p1 = (long)(buf + BUFSZ - 2048); tib[0].p2 = 2048;
        tib[1].op = scStop; tib[1].p1 = 0; tib[1].p2 = 0;
        SCSIRead(tib);
    }
    SCSIComplete(&stat, &msg, SCSI_WAIT);
}

/* how many bytes of the 0xEE fill were overwritten: the index after the last byte that is not 0xEE */
static long Landed(const unsigned char *p, long len)
{
    long i = len;
    while (i > 0 && p[i - 1] == 0xEE) i--;
    return i;
}

/* a File Manager read of AT.GJD: len bytes at off into buf + boff; the Finder's way is a run of 1.5 MB reads */
static void CaseF(short k, long off, long len, long boff, unsigned long want)
{
    short ref;
    OSErr err;
    long count = len, t0, t1;
    unsigned long sum;
    unsigned char *p = buf + boff;
    Str255 s;
    s[0] = 0;
    CatNum(s, k); Cat(s, "\p F off "); CatNum(s, off); Cat(s, "\p len "); CatNum(s, len);
    Cat(s, "\p buf+"); CatNum(s, boff); Cat(s, "\p: ");
    err = HOpen(0, 0, "\pThe 7th Guest:T7G:AT.GJD", fsRdPerm, &ref);
    if (err) { Cat(s, "\popen err "); CatNum(s, err); Log(s); return; }
    memset(p, 0xEE, len);
    Marker(k);
    t0 = TickCount();
    err = SetFPos(ref, fsFromStart, off);
    if (!err) err = FSRead(ref, &count, p);
    t1 = TickCount();
    FSClose(ref);
    sum = ByteSum(p, len);
    Cat(s, "\perr "); CatNum(s, err); Cat(s, "\p got "); CatNum(s, count);
    Cat(s, "\p landed "); CatNum(s, Landed(p, len));
    Cat(s, "\p "); CatNum(s, (t1 - t0) * 1000L / 60); Cat(s, "\p ms ");
    if (want) { Cat(s, sum == want ? "\pdata OK" : "\pdata BAD "); if (sum != want) CatHex(s, sum); }
    Log(s);
}

/* the whole file in 256 KB requests until an error: the first failing offset */
static void CaseWhole(short k)
{
    short ref;
    OSErr err = 0;
    long off = 0, count, t0 = TickCount();
    Str255 s;
    s[0] = 0;
    CatNum(s, k); Cat(s, "\p whole file in 256 KB requests: ");
    if (HOpen(0, 0, "\pThe 7th Guest:T7G:AT.GJD", fsRdPerm, &ref)) { Cat(s, "\popen failed"); Log(s); return; }
    Marker(k);
    while (off < 45171574L) {
        count = 262144;
        if (off + count > 45171574L) count = 45171574L - off;
        err = FSRead(ref, &count, buf);
        if (err) break;
        off += count;
    }
    FSClose(ref);
    Cat(s, "\perr "); CatNum(s, err); Cat(s, "\p at off "); CatNum(s, off);
    Cat(s, "\p "); CatNum(s, (TickCount() - t0) * 1000L / 60); Cat(s, "\p ms");
    Log(s);
}

/* the sizes everyone believes in: READ CAPACITY from the target, the volume's blocks from the
   MDB (PBHGetVInfo), the drive queue entry the CD driver registered (dQDrvSz/dQDrvSz2) */
static void Sizes(void)
{
    unsigned char cdb[10], cap[8];
    TIB tib[2];
    short stat = -1, msg = -1, err;
    Str255 s;
    HParamBlockRec pb;
    Str255 vn;
    memset(cdb, 0, sizeof(cdb)); cdb[0] = 0x25;
    memset(cap, 0, sizeof(cap));
    err = SCSIGet();
    if (!err) err = SCSISelect(CD_ID);
    if (!err) err = SCSICmd(cdb, 10);
    if (!err) {
        tib[0].op = scInc; tib[0].p1 = (long)cap; tib[0].p2 = 8;
        tib[1].op = scStop; tib[1].p1 = 0; tib[1].p2 = 0;
        err = SCSIRead(tib);
    }
    SCSIComplete(&stat, &msg, SCSI_WAIT);
    s[0] = 0;
    Cat(s, "\pREAD CAPACITY: err "); CatNum(s, err); Cat(s, "\p stat "); CatNum(s, stat);
    Cat(s, "\p last LBA "); CatNum(s, ((long)cap[0] << 24) | ((long)cap[1] << 16) | ((long)cap[2] << 8) | cap[3]);
    Cat(s, "\p block "); CatNum(s, ((long)cap[4] << 24) | ((long)cap[5] << 16) | ((long)cap[6] << 8) | cap[7]);
    Log(s);

    memset(&pb, 0, sizeof(pb));
    BlockMoveData("\pThe 7th Guest", vn, 14);
    pb.volumeParam.ioNamePtr = vn;
    pb.volumeParam.ioVolIndex = -1;
    err = PBHGetVInfoSync(&pb);
    s[0] = 0;
    Cat(s, "\pVolume: err "); CatNum(s, err);
    if (!err) {
        DrvQEl *d;
        QHdrPtr q = (QHdrPtr)0x0308L;   /* DrvQHdr, the low-memory global */
        Cat(s, "\p vRefNum "); CatNum(s, pb.volumeParam.ioVRefNum);
        Cat(s, "\p drive "); CatNum(s, pb.volumeParam.ioVDrvInfo);
        Cat(s, "\p dRefNum "); CatNum(s, pb.volumeParam.ioVDRefNum);
        Cat(s, "\p alBlks "); CatNum(s, pb.volumeParam.ioVNmAlBlks);
        Cat(s, "\p x "); CatNum(s, pb.volumeParam.ioVAlBlkSiz);
        Cat(s, "\p alBlSt "); CatNum(s, pb.volumeParam.ioAlBlSt);
        Log(s);
        for (d = (DrvQEl *)q->qHead; d; d = (DrvQEl *)d->qLink) {
            unsigned char *flags = (unsigned char *)d - 4;
            s[0] = 0;
            Cat(s, "\p  drive "); CatNum(s, d->dQDrive); Cat(s, "\p dRefNum "); CatNum(s, d->dQRefNum);
            Cat(s, "\p size "); CatNum(s, ((unsigned long)(unsigned short)d->dQDrvSz2 << 16) | (unsigned short)d->dQDrvSz);
            Cat(s, "\p blocks (dQDrvSz "); CatNum(s, (unsigned short)d->dQDrvSz); Cat(s, "\p dQDrvSz2 "); CatNum(s, (unsigned short)d->dQDrvSz2);
            Cat(s, "\p) flags "); CatHex(s, ((unsigned long)flags[0] << 24) | ((unsigned long)flags[1] << 16) | ((unsigned long)flags[2] << 8) | flags[3]);
            Cat(s, "\p fsid "); CatNum(s, d->dQFSID);
            Log(s);
        }
    } else
        Log(s);
}

int main(void)
{
    EventRecord ev;
    Rect r;
    Handle h;

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();
    MaxApplZone();

    SetRect(&r, 10, 45, 10 + 620, 45 + 500);
    win = NewWindow(NULL, &r, "\pMegaMac CD Test 3", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    TextFont(4); TextSize(9);           /* Monaco 9 */

    h = TempNewHandle(BUFSZ + 16, NULL);
    if (!h) { Log("\pNo memory for the 1.5 MB buffer (temporary memory)."); goto loop; }
    HLock(h);
    buf = (unsigned char *)(((unsigned long)*h + 15) & ~15UL);

    {
        Str255 s; s[0] = 0;
        Cat(s, "\pFile Manager reads of AT.GJD (each after a 1-block marker read of block k); buffer at "); CatHex(s, (unsigned long)buf);
        Log(s);
    }
    Sizes();
    CaseF(1, 1572864L, 262144L, 0, 0x01695818);
    CaseF(2, 1572864L, 262144L, 2048, 0x01695818);
    CaseF(3, 1572864L, 262144L, 32768, 0x01695818);
    CaseF(4, 1572864L, 262144L, 30208, 0x01695818);
    CaseF(5, 0, 262144L, 0, 0);
    CaseF(6, 262144L, 262144L, 0, 0);
    CaseF(7, 3145728L, 262144L, 0, 0);
    CaseF(8, 1608192L, 2048, 0, 0);
    CaseF(9, 1572864L, 36864L, 0, 0);
    CaseF(10, 1572864L, 1572864L, 0, 0x094B5169);
    CaseF(11, 1572864L, 65536L, 0, 0);
    CaseF(12, 1572864L, 131072L, 0, 0);
    CaseF(13, 1572864L, 262144L, 0, 0x01695818);
    CaseF(14, 1572864L, 35328L, 0, 0x00365B7C);
    CaseF(15, 1572864L, 35328L + 512, 0, 0);
    CaseWhole(16);
    Log("\pDone.");

loop:
    for (;;) {
        if (WaitNextEvent(everyEvent, &ev, 30, NULL)) {
            if (ev.what == keyDown && (ev.modifiers & cmdKey) && ((ev.message & charCodeMask) == 'q' || (ev.message & charCodeMask) == 'Q'))
                break;
            if (ev.what == mouseDown) {
                WindowPtr w;
                short part = FindWindow(ev.where, &w);
                if (part == inGoAway && TrackGoAway(w, ev.where)) break;
                if (part == inDrag) DragWindow(w, ev.where, &qd.screenBits.bounds);
            }
            if (ev.what == updateEvt && (WindowPtr)ev.message == win) {
                BeginUpdate(win); Redraw(); EndUpdate(win);
            }
        }
    }
    return 0;
}
