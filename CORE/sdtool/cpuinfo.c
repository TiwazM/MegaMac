/*
 * MegaMac: CPU Info (M5, 2026-10-26). A System 7 application that shows the 68040's
 * control registers as the running system set them - CACR (bit 31 = data cache on,
 * bit 15 = instruction cache on), TC (bit 15 = the MMU on, bit 14 = 8 KB pages), the
 * four transparent translation registers (bit 15 = enabled, bits 31..24 the address
 * base, 23..16 the mask, 6..5 the cache mode: 0 write-through, 1 copyback, 2/3 not
 * cached), URP and SRP - and the result of a PTEST on the stack (MMUSR: bit 0 =
 * resident, bits 6..5 the page's cache mode, bit 1 = transparent). Mac OS runs an
 * application in supervisor mode, so MOVEC and PTEST work from here.
 *
 * Then it times a few things, nanoseconds per loop iteration (TickCount, 60 Hz): an
 * ALU add, a memory read from the stack, a stack push + pop, FADD, FMUL, FDIV, FSQRT
 * (the 68040's own FPU instructions) and FSIN, which a real 68040 does not have either:
 * it traps to the ROM's FPSP software, so its time is the trap and stack path.
 *
 * Why: the core's trace counters showed most data reads bypassing the cache, and
 * MacBench's floating-point score is a third of a Quadra's; this tells from the Mac's
 * side whether the caches are on, how RAM is mapped, and which operation is slow.
 *
 * Built with Retro68 (build.sh, -m68040 for the FPU instructions) next to the SD card
 * tool; no resources: one window, a click or a key quits.
 */
#include <Multiverse.h>

/* MOVEC Rc,D0: $4E7A, then the register field (D0 = 0) and the control register code */
#define CR(code) ({ register unsigned long v__ __asm__("d0"); \
                    __asm__ volatile(".word 0x4E7A\n\t.word " code : "=d"(v__)); v__; })

static WindowPtr win;
static unsigned long cacr, tc, itt0, itt1, dtt0, dtt1, urp, srp, mmusr, stackAddr;
static Boolean quitting, timed;
static unsigned long nsAlu, nsRead, nsPush, nsFadd, nsFmul, nsFdiv, nsFsqrt, nsFsin;
static double fOne = 1.0, fTiny = 1e-9, fMul = 1.0000001, fTwo = 2.0, fHalf = 0.5;

static void ReadRegisters(void)
{
    long here = 0;
    register long *a0 __asm__("a0") = &here;
    register unsigned long d0 __asm__("d0");

    cacr = CR("0x0002");
    tc   = CR("0x0003");
    itt0 = CR("0x0004");
    itt1 = CR("0x0005");
    dtt0 = CR("0x0006");
    dtt1 = CR("0x0007");
    urp  = CR("0x0806");
    srp  = CR("0x0807");
    stackAddr = (unsigned long)&here;
    /* DFC = 5 (supervisor data), PTESTR (A0), MOVEC MMUSR,D0 */
    d0 = 5;
    __asm__ volatile(".word 0x4E7B\n\t.word 0x0001" : : "d"(d0));
    __asm__ volatile(".word 0xF568" : : "a"(a0) : "memory");
    __asm__ volatile(".word 0x4E7A\n\t.word 0x0805" : "=d"(d0));
    mmusr = d0;
}

/* ---------------------------------------------------------------- the timed loops */
static void LoopAlu(long n)
{
    __asm__ volatile("moveq #1,%%d1\n\tmoveq #0,%%d2\n"
                     "1:\n\tadd.l %%d1,%%d2\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : : "d1", "d2", "cc");
}

static void LoopRead(long n)
{
    long cell = 0;
    __asm__ volatile("1:\n\tmove.l (%1),%%d1\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(&cell) : "d1", "cc", "memory");
}

static void LoopPush(long n)
{
    __asm__ volatile("1:\n\tmove.l %%d1,-(%%sp)\n\tmove.l (%%sp)+,%%d1\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : : "d1", "cc", "memory");
}

static void LoopFadd(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n\tfmove.d %2,%%fp1\n"
                     "1:\n\tfadd.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fOne), "m"(fTiny) : "fp0", "fp1", "cc");
}

static void LoopFmul(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n\tfmove.d %2,%%fp1\n"
                     "1:\n\tfmul.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fOne), "m"(fMul) : "fp0", "fp1", "cc");
}

static void LoopFdiv(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n\tfmove.d %2,%%fp1\n"
                     "1:\n\tfdiv.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fOne), "m"(fMul) : "fp0", "fp1", "cc");
}

static void LoopFsqrt(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n"
                     "1:\n\tfsqrt.x %%fp0\n\tfadd.x %%fp0,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fTwo) : "fp0", "cc");
}

static void LoopFsin(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n"
                     "1:\n\tfsin.x %%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fHalf) : "fp0", "cc");
}

static unsigned long TimeLoop(void (*f)(long), long n)
{
    unsigned long t0, t1;
    t0 = TickCount();
    while (TickCount() == t0)            /* start on a tick edge */
        ;
    t0 = TickCount();
    f(n);
    t1 = TickCount();
    return (unsigned long)((double)(t1 - t0) * 16666667.0 / (double)n);
}

static void RunTimings(void)
{
    nsAlu   = TimeLoop(LoopAlu,   2000000L);
    nsRead  = TimeLoop(LoopRead,  2000000L);
    nsPush  = TimeLoop(LoopPush,  1000000L);
    nsFadd  = TimeLoop(LoopFadd,  500000L);
    nsFmul  = TimeLoop(LoopFmul,  500000L);
    nsFdiv  = TimeLoop(LoopFdiv,  200000L);
    nsFsqrt = TimeLoop(LoopFsqrt, 200000L);
    nsFsin  = TimeLoop(LoopFsin,  20000L);     /* the FPSP trap: slow everywhere */
    timed = true;
}

/* ---------------------------------------------------------------- the window */
static void HexString(unsigned long v, Str255 s)
{
    static const char digits[] = "0123456789ABCDEF";
    int i;
    s[0] = 9;
    s[1] = '$';
    for (i = 0; i < 8; i++)
        s[9 - i] = digits[(v >> (4 * i)) & 15];
}

static void ShowLine(short y, const void *label, unsigned long v, const void *note)
{
    Str255 s;
    MoveTo(16, y);
    DrawString((ConstStr255Param)label);
    MoveTo(90, y);
    HexString(v, s);
    DrawString(s);
    MoveTo(180, y);
    DrawString((ConstStr255Param)note);
}

static void ShowTime(short x, short y, const void *label, unsigned long ns)
{
    Str255 s;
    MoveTo(x, y);
    DrawString((ConstStr255Param)label);
    MoveTo(x + 70, y);
    NumToString((long)ns, s);
    DrawString(s);
    DrawString("\p ns");
}

static const void *OnOff(unsigned long v, int bit)
{
    return (v & (1UL << bit)) ? (const void *)"\pon" : (const void *)"\poff";
}

static void DrawWindow(void)
{
    Str255 s;
    unsigned long cm;
    static const void *modes[] = { "\pwrite-through", "\pcopyback", "\pnot cached (serialized)", "\pnot cached" };
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac CPU Info - the 68040's control registers");
    TextFont(4); TextSize(9);    /* Monaco */
    MoveTo(16, 40); DrawString("\pCACR"); MoveTo(90, 40); HexString(cacr, s); DrawString(s);
    MoveTo(180, 40); DrawString("\pdata cache "); DrawString((ConstStr255Param)OnOff(cacr, 31));
    DrawString("\p, instruction cache "); DrawString((ConstStr255Param)OnOff(cacr, 15));
    MoveTo(16, 56); DrawString("\pTC"); MoveTo(90, 56); HexString(tc, s); DrawString(s);
    MoveTo(180, 56); DrawString("\pMMU "); DrawString((ConstStr255Param)OnOff(tc, 15));
    DrawString((tc & 0x4000) ? "\p, 8 KB pages" : "\p, 4 KB pages");
    ShowLine(72, "\pITT0", itt0, OnOff(itt0, 15));
    ShowLine(88, "\pITT1", itt1, OnOff(itt1, 15));
    ShowLine(104, "\pDTT0", dtt0, OnOff(dtt0, 15));
    ShowLine(120, "\pDTT1", dtt1, OnOff(dtt1, 15));
    ShowLine(136, "\pURP", urp, "\p");
    ShowLine(152, "\pSRP", srp, "\p");
    ShowLine(176, "\pstack", stackAddr, "\pPTEST of this address:");
    cm = (mmusr >> 5) & 3;
    ShowLine(192, "\pMMUSR", mmusr, (mmusr & 2) ? (const void *)"\ptransparent" : (mmusr & 1) ? modes[cm] : (const void *)"\pnot resident");
    MoveTo(16, 212); DrawString("\pTTx: bits 31-24 base, 23-16 mask, 15 enable, 6-5 cache mode (0 wt, 1 cb, 2/3 off)");

    MoveTo(16, 236);
    if (!timed) {
        DrawString("\pTiming the loops (a few seconds)...");
    } else {
        DrawString("\pPer loop iteration (subq + bne included):");
        ShowTime(16, 252, "\pALU add", nsAlu);
        ShowTime(16, 268, "\pread (SP)", nsRead);
        ShowTime(16, 284, "\ppush+pop", nsPush);
        ShowTime(16, 300, "\pFADD", nsFadd);
        ShowTime(230, 252, "\pFMUL", nsFmul);
        ShowTime(230, 268, "\pFDIV", nsFdiv);
        ShowTime(230, 284, "\pFSQRT", nsFsqrt);
        ShowTime(230, 300, "\pFSIN FPSP", nsFsin);
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 328); DrawString("\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();

    ReadRegisters();
    SetRect(&r, 40, 60, 40 + 460, 60 + 344);
    win = NewWindow(NULL, &r, "\pCPU Info", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);

    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 10, NULL)) {
            switch (ev.what) {
                case mouseDown:
                case keyDown:
                    quitting = true;
                    break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) {
                        BeginUpdate(win);
                        DrawWindow();
                        EndUpdate(win);
                        if (!timed) {           /* the registers are on the screen: now the loops */
                            RunTimings();
                            InvalRect(&win->portRect);
                        }
                    }
                    break;
                default:
                    break;
            }
        }
    }
    return 0;
}
