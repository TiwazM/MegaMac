/*
 * MegaMac: BlitTest (M6.1, 2026-11-01). The blitter driven straight from an application,
 * before any QuickDraw trap is touched: the ID register, a fill and a copy read back and
 * checked (the byte order, the strides, an overlap), the data cache after a blit (the
 * HWPriv flush selector), and the speed of a fill and a copy against the CPU's own loops.
 * Everything happens in the upper VRAM that no screen uses (1.5 MB into the 2 MB window;
 * the screens end below 1.2 MB). Needs 32-bit addressing. 2026-11-14: the ROP register (an
 * XOR fill read back) and the cache sweep of a core with it (fresh after busy, no flush), and
 * the fill timed without the flush.
 */
#include <Multiverse.h>
#include "blit.h"

#define SCRATCH   0x180000UL                       /* VRAM byte offset of the test area */
#define VP(off)   ((volatile unsigned char *)(VRAM_BASE + SCRATCH + (off)))
#define VL(off)   ((volatile unsigned long *)(VRAM_BASE + SCRATCH + (off)))

enum { R_ID, R_FILL1, R_FILL2, R_COPY, R_OVERLAP, R_ROP, R_XOR, R_SWEEP, R_FCC, R_FLUSH2, R_FLUSH1,
       R_TFILLB, R_TFILLS, R_TFILLC, R_TCOPYB, R_TCOPYC,
       R_USHIELD, R_UREGS, R_UBUSY, R_ULINE, R_USMALL, R_UFLUSH, R_N };
static const void *names[R_N] = {
    "\pblitter ID $B11B", "\pfill, 1 byte a pixel", "\pfill, 2 bytes a pixel", "\pcopy, odd alignment, other stride",
    "\pcopy 3 lines down (overlap)", "\pROP register (raster operations)", "\pXOR fill over a fill",
    "\pno flush: fresh after busy (sweep)", "\pFlushCodeCache: fresh + safe", "\pHWPriv 2: fresh + safe",
    "\pHWPriv 1: fresh + safe", "\pfill 256 KB, blitter + flush (ms)", "\pfill 256 KB, blitter, no flush (ms)",
    "\pfill 256 KB, CPU move.l (ms)", "\pcopy 256 KB, blitter + flush (ms)", "\pcopy 256 KB, CPU move.l (ms)",
    "\pShieldCursor + ShowCursor (us)", "\pfill registers written, no command (us)", "\pbusy read (us)",
    "\pfill 64x1 + wait (us)", "\pfill 60x16 + wait (us)", "\pHWPriv 2 flush alone (us)" };
static long result[R_N];       /* 1 ok / 0 bad / -1 not run; the timings in 1/100 ms */
static int done = 0;
static WindowPtr win;
static Boolean quitting = false;
static Boolean can32 = false;

static void NumStr(long v, Str255 s) { NumToString(v, s); }

static unsigned long TicksOf(void (*f)(long), long n)
{
    unsigned long t0, t1, guard = 0;
    t0 = TickCount();
    while (TickCount() == t0 && ++guard < 400000UL) ;
    t0 = TickCount();
    f(n);
    t1 = TickCount();
    return t1 - t0;
}

/* ---- the checks ---- */
static int CheckFill1(void)
{
    long i, j;
    BltFill(SCRATCH, 64, 64, 64, 0x11223344UL, 1);
    BltWait(); FlushBoth();
    for (i = 0; i < 64; i++)
        for (j = 0; j < 64; j++) {
            /* BPP 1: the pattern is ONE pixel = PAT's byte 0, repeated (rtg_blitter pnext) */
            if (VP(i * 64 + j)[0] != 0x11) return 0;
        }
    return 1;
}

static int CheckFill2(void)
{
    long i, j;
    BltFill(SCRATCH + 0x1000, 128, 100, 20, 0xAABBCCDDUL, 2);
    BltWait(); FlushBoth();
    for (i = 0; i < 20; i++)
        for (j = 0; j < 100; j++) {
            /* BPP 2: one pixel of two bytes = PAT's bytes 0 and 1, repeated */
            unsigned char want = (j & 1) ? 0xBB : 0xAA;
            if (VP(0x1000 + i * 128 + j)[0] != want) return 0;
        }
    return 1;
}

static int CheckCopy(void)
{
    long y, x;
    /* a CPU-written source 100 x 40 at stride 128, copied to an odd address at stride 200 */
    for (y = 0; y < 40; y++)
        for (x = 0; x < 100; x++)
            VP(0x10000 + y * 128 + x)[0] = (unsigned char)(x * 7 + y * 13);
    BltCopy(SCRATCH + 0x10000, 128, SCRATCH + 0x20001, 200, 100, 40);
    BltWait(); FlushBoth();
    for (y = 0; y < 40; y++)
        for (x = 0; x < 100; x++)
            if (VP(0x20001 + y * 200 + x)[0] != (unsigned char)(x * 7 + y * 13)) return 0;
    return 1;
}

static int CheckOverlap(void)
{
    long y, x;
    /* a block of 30 lines moved 3 lines DOWN in place (the destination behind the source):
       bottom-up with negative strides, SRC/DST naming the last line */
    for (y = 0; y < 33; y++)
        for (x = 0; x < 64; x++)
            VP(0x30000 + y * 64 + x)[0] = (unsigned char)(y < 30 ? (x ^ (y * 5)) : 0xEE);
    BltCopy(SCRATCH + 0x30000 + 29 * 64, -64, SCRATCH + 0x30000 + 32 * 64, -64, 64, 30);
    BltWait(); FlushBoth();
    for (y = 0; y < 30; y++)
        for (x = 0; x < 64; x++)
            if (VP(0x30000 + (y + 3) * 64 + x)[0] != (unsigned char)(x ^ (y * 5))) return 0;
    return 1;
}

/* the raster operation: a plain fill of $11, an XOR fill of $FF over its middle rows */
static int CheckXor(void)
{
    long i, j;
    BltFill(SCRATCH + 0x50000, 64, 64, 8, 0x11111111UL, 1);
    BltFillR(SCRATCH + 0x50000 + 2 * 64 + 3, 64, 50, 4, 0xFFFFFFFFUL, 1, BLT_ROP_XOR);
    BltWait(); FlushBoth();
    for (i = 0; i < 8; i++)
        for (j = 0; j < 64; j++) {
            unsigned char want = (i >= 2 && i < 6 && j >= 3 && j < 53) ? 0xEE : 0x11;
            if (VP(0x50000 + i * 64 + j)[0] != want) return 0;
        }
    return 1;
}

/* the cache: for each flush candidate, does a VRAM line cached before a blit read fresh after
   it (the job), and does a dirty RAM longword survive it (the safety: a bare invalidate would
   throw copyback data away - the Finder bombed with error 28 on 2026-11-01 this way) */
static long flushRes[3];
static unsigned long ramProbe[8];
static void CheckCache(void)
{
    long cands[3] = { 0, 2, 1 };
    int i;
    for (i = 0; i < 3; i++) flushRes[i] = FlushCheck(cands[i], SCRATCH + 0x40000, ramProbe);
}

/* ---- the timings: 256 KB = 512 lines of 512 bytes ---- */
static void TFillBlit(long n)
{
    while (n-- > 0) { BltFill(SCRATCH, 512, 512, 512, 0x5A5A5A5AUL, 1); BltWait(); FlushBoth(); }
}
static void TFillSweep(long n)
{
    while (n-- > 0) { BltFill(SCRATCH, 512, 512, 512, 0x5A5A5A5AUL, 1); BltWait(); }
}
static void TFillCpu(long n)
{
    while (n-- > 0) {
        volatile unsigned long *p = VL(0);
        long k = 65536;
        __asm__ volatile("move.l #0x5A5A5A5A,%%d1\n"
                         "1:\n\tmove.l %%d1,(%0)+\n\tsubq.l #1,%1\n\tbne 1b"
                         : "+a"(p), "+d"(k) : : "d1", "cc", "memory");
    }
}
static void TCopyBlit(long n)
{
    while (n-- > 0) { BltCopy(SCRATCH, 512, SCRATCH + 0x40000, 512, 512, 512); BltWait(); FlushBoth(); }
}
static void TCopyCpu(long n)
{
    while (n-- > 0) {
        volatile unsigned long *s = VL(0), *d = VL(0x40000);
        long k = 65536;
        __asm__ volatile("1:\n\tmove.l (%0)+,(%1)+\n\tsubq.l #1,%2\n\tbne 1b"
                         : "+a"(s), "+a"(d), "+d"(k) : : "cc", "memory");
    }
}

/* the fixed costs of one blit (2026-11-14): what a 60x16 EraseRect's 157 us is made of */
static Rect shieldR;
static void USHIELD(long n) { Point o; o.h = 0; o.v = 0; while (n-- > 0) { ShieldCursor(&shieldR, o); ShowCursor(); } }
static void UREGS(long n)
{
    while (n-- > 0) {
        BLT_REG(BLT_ROP) = 0; BLT_REG(BLT_DST_HI) = 0x18; BLT_REG(BLT_DST_LO) = 0; BLT_REG(BLT_DSTRIDE) = 512;
        BLT_REG(BLT_WIDTH) = 64; BLT_REG(BLT_HEIGHT) = 1; BLT_REG(BLT_PAT_HI) = 0x5A5A; BLT_REG(BLT_PAT_LO) = 0x5A5A;
        BLT_REG(BLT_BPP) = 1; BLT_REG(BLT_MASK) = 0xFF;
    }
}
static void UBUSY(long n) { volatile unsigned short v; while (n-- > 0) v = BLT_REG(BLT_CMD); (void)v; }
static void ULINE(long n) { while (n-- > 0) { BltFill(SCRATCH, 512, 64, 1, 0x5A5A5A5AUL, 1); BltWait(); } }
static void USMALL(long n) { while (n-- > 0) { BltFill(SCRATCH, 1024, 60, 16, 0x5A5A5A5AUL, 1); BltWait(); } }
static void UFLUSH(long n) { while (n-- > 0) FlushDCache(); }
static long Micro(void (*f)(long), long n) { unsigned long t = TicksOf(f, n); return (long)(t * 16667UL / n); }

static void RunAll(void)
{
    unsigned long t;
    int i;
    for (i = 0; i < R_N; i++) result[i] = -1;
    if (!can32) return;
    result[R_ID] = BltPresent(); done = 1;
    if (!result[R_ID]) return;
    result[R_FILL1] = CheckFill1(); done = 2;
    result[R_FILL2] = CheckFill2(); done = 3;
    result[R_COPY] = CheckCopy(); done = 4;
    result[R_OVERLAP] = CheckOverlap(); done = 5;
    result[R_ROP] = BltHasRop(); done = 6;
    result[R_XOR] = result[R_ROP] ? CheckXor() : -2; done = 7;
    result[R_SWEEP] = result[R_ROP] ? FlushCheck(-1, SCRATCH + 0x48000, ramProbe) : -2; done = 8;
    CheckCache(); result[R_FCC] = flushRes[0]; result[R_FLUSH2] = flushRes[1]; result[R_FLUSH1] = flushRes[2]; done = 11;
    t = TicksOf(TFillBlit, 20);  result[R_TFILLB] = (long)(t * 100000UL / 60 / 20); done = 12;   /* 1/100 ms a run... */
    t = TicksOf(TFillSweep, 20); result[R_TFILLS] = (long)(t * 100000UL / 60 / 20); done = 13;
    t = TicksOf(TFillCpu, 20);   result[R_TFILLC] = (long)(t * 100000UL / 60 / 20); done = 14;
    t = TicksOf(TCopyBlit, 20);  result[R_TCOPYB] = (long)(t * 100000UL / 60 / 20); done = 15;
    t = TicksOf(TCopyCpu, 20);   result[R_TCOPYC] = (long)(t * 100000UL / 60 / 20); done = 16;
    SetRect(&shieldR, 100, 100, 160, 116);
    result[R_USHIELD] = Micro(USHIELD, 2000); done = 17;
    result[R_UREGS]   = Micro(UREGS, 4000); done = 18;
    result[R_UBUSY]   = Micro(UBUSY, 8000); done = 19;
    result[R_ULINE]   = Micro(ULINE, 2000); done = 20;
    result[R_USMALL]  = Micro(USMALL, 2000); done = 21;
    result[R_UFLUSH]  = Micro(UFLUSH, 1000); done = 22;
}

static void DrawWindow(void)
{
    Str255 s;
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac BlitTest - the blitter from the Macintosh");
    TextFont(4); TextSize(9);
    if (!can32) { MoveTo(16, 40); DrawString("\p32-bit addressing is off: the blitter is out of reach."); }
    for (i = 0; i < R_N; i++) {
        short y = 40 + 14 * i;
        MoveTo(16, y); DrawString((ConstStr255Param)names[i]);
        MoveTo(260, y);
        if (i < done) {
            if (i >= R_USHIELD) { NumStr(result[i], s); DrawString(s); }
            else if (i >= R_TFILLB) {          /* a time in 1/100 ms: print ms with two decimals */
                NumStr(result[i] / 100, s); DrawString(s); DrawString("\p.");
                NumStr(result[i] % 100 / 10, s); DrawString(s);
                NumStr(result[i] % 10, s); DrawString(s);
            } else if (result[i] == 1) DrawString("\pOK");
            else if (result[i] == -2) DrawString("\p- (no ROP register on this core)");
            else if (result[i] == 0) DrawString((i >= R_SWEEP && i <= R_FLUSH1) ? "\pstale" : (i == R_ROP) ? "\pnone" : "\pBAD");
            else if (result[i] == -1 && i >= R_SWEEP && i <= R_FLUSH1) DrawString("\pDESTROYS dirty data");
            else DrawString("\p-");
        } else if (i == done) DrawString("\p...");
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 370); DrawString("\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    can32 = (Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)) != 0;
    SetRect(&r, 40, 40, 40 + 420, 40 + 390);
    win = NewWindow(NULL, &r, "\pBlitTest", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();
    RunAll();
    DrawWindow();
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 10, NULL)) {
            switch (ev.what) {
                case mouseDown: case keyDown: quitting = true; break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawWindow(); EndUpdate(win); }
                    break;
                default: break;
            }
        }
    }
    return 0;
}
