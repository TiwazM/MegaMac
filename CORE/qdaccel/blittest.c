/*
 * MegaMac: BlitTest (M6.1, 2026-11-01). The blitter driven straight from an application,
 * before any QuickDraw trap is touched: the ID register, a fill and a copy read back and
 * checked (the byte order, the strides, an overlap), the data cache after a blit (the
 * HWPriv flush selector), and the speed of a fill and a copy against the CPU's own loops.
 * Everything happens in the upper VRAM that no screen uses (1.5 MB into the 2 MB window;
 * the screens end below 1.2 MB). Needs 32-bit addressing.
 */
#include <Multiverse.h>
#include "blit.h"

#define SCRATCH   0x180000UL                       /* VRAM byte offset of the test area */
#define VP(off)   ((volatile unsigned char *)(VRAM_BASE + SCRATCH + (off)))
#define VL(off)   ((volatile unsigned long *)(VRAM_BASE + SCRATCH + (off)))

enum { R_ID, R_FILL1, R_FILL2, R_COPY, R_OVERLAP, R_STALE, R_FLUSH2, R_FLUSH1, R_TFILLB, R_TFILLC, R_TCOPYB, R_TCOPYC, R_N };
static const void *names[R_N] = {
    "\pblitter ID $B11B", "\pfill, 1 byte a pixel", "\pfill, 2 bytes a pixel", "\pcopy, odd alignment, other stride",
    "\pcopy 3 lines down (overlap)", "\pcached line stale after a blit", "\pHWPriv 2 (FlushDataCache) fixes it",
    "\pHWPriv 1 fixes it", "\pfill 256 KB, blitter (ms)", "\pfill 256 KB, CPU move.l (ms)",
    "\pcopy 256 KB, blitter (ms)", "\pcopy 256 KB, CPU move.l (ms)" };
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
    BltWait(); FlushDCache();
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
    BltWait(); FlushDCache();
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
    BltWait(); FlushDCache();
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
    BltWait(); FlushDCache();
    for (y = 0; y < 30; y++)
        for (x = 0; x < 64; x++)
            if (VP(0x30000 + (y + 3) * 64 + x)[0] != (unsigned char)(x ^ (y * 5))) return 0;
    return 1;
}

/* the cache: write a longword, read it back (the line is in the data cache now), blit
   over it, read again without a flush (stale = the cache is doing its job: 1), then with
   the two candidate flush selectors */
static long staleSeen, fix2, fix1;
static void CheckCache(void)
{
    volatile unsigned long *p = VL(0x40000);
    unsigned long v;
    p[0] = 0x12345678UL;
    v = p[0];
    BltFill(SCRATCH + 0x40000, 16, 16, 1, 0xCAFEBABEUL, 1);   /* writes CA CA CA CA (one byte a pixel) */
    BltWait();
    v = p[0];
    staleSeen = (v == 0x12345678UL) ? 1 : (v == 0xCACACACAUL) ? 0 : -1;
    HWPrivSel(2);
    v = p[0];
    fix2 = (v == 0xCACACACAUL) ? 1 : 0;
    if (!fix2) {
        HWPrivSel(1);
        v = p[0];
        fix1 = (v == 0xCACACACAUL) ? 1 : 0;
    } else fix1 = -1;
}

/* ---- the timings: 256 KB = 512 lines of 512 bytes ---- */
static void TFillBlit(long n)
{
    while (n-- > 0) { BltFill(SCRATCH, 512, 512, 512, 0x5A5A5A5AUL, 1); BltWait(); FlushDCache(); }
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
    while (n-- > 0) { BltCopy(SCRATCH, 512, SCRATCH + 0x40000, 512, 512, 512); BltWait(); FlushDCache(); }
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
    CheckCache(); result[R_STALE] = staleSeen; result[R_FLUSH2] = fix2; result[R_FLUSH1] = fix1; done = 8;
    t = TicksOf(TFillBlit, 20);  result[R_TFILLB] = (long)(t * 100000UL / 60 / 20); done = 9;    /* 1/100 ms a run... */
    t = TicksOf(TFillCpu, 20);   result[R_TFILLC] = (long)(t * 100000UL / 60 / 20); done = 10;
    t = TicksOf(TCopyBlit, 20);  result[R_TCOPYB] = (long)(t * 100000UL / 60 / 20); done = 11;
    t = TicksOf(TCopyCpu, 20);   result[R_TCOPYC] = (long)(t * 100000UL / 60 / 20); done = 12;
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
            if (i >= R_TFILLB) {               /* a time in 1/100 ms: print ms with two decimals */
                NumStr(result[i] / 100, s); DrawString(s); DrawString("\p.");
                NumStr(result[i] % 100 / 10, s); DrawString(s);
                NumStr(result[i] % 10, s); DrawString(s);
            } else if (result[i] == 1) DrawString("\pOK");
            else if (result[i] == 0) DrawString(i == R_STALE ? "\pno (not cached?)" : "\pBAD");
            else DrawString("\p-");
        } else if (i == done) DrawString("\p...");
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 230); DrawString("\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    can32 = (Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)) != 0;
    SetRect(&r, 40, 40, 40 + 420, 40 + 250);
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
