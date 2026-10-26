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
 * Then it times loops, nanoseconds per iteration (TickCount, 60 Hz), one line as each
 * finishes: an ALU add; a longword read and a longword write at an aligned address and
 * at 2 mod 4 (Mac OS keeps its stack word-aligned, so this is what the core must do
 * well); a stack push + pop; FADD, FMUL, FDIV, FSQRT with register operands; FMOVE.D
 * from an aligned and a misaligned memory operand; and FSIN, which a real 68040 does
 * not have either: it traps to the ROM's FPSP software, so its time is the trap path.
 * Before each loop the step number goes to the shared memory at $50F3DFF0 (an
 * uncached I/O word the core's serial trace can see), so a hang names its loop even
 * when the screen does not change.
 *
 * Built with Retro68 (build.sh, -m68040 for the FPU instructions) next to the SD card
 * tool; no resources: one window, a click or a key quits.
 */
#include <Multiverse.h>

/* MOVEC Rc,D0: $4E7A, then the register field (D0 = 0) and the control register code */
#define CR(code) ({ register unsigned long v__ __asm__("d0"); \
                    __asm__ volatile(".word 0x4E7A\n\t.word " code : "=d"(v__)); v__; })

#define PROGRESS ((volatile unsigned short *)(0x50F3C000UL + 0xFF0))

enum { T_ALU, T_RDA, T_RDM, T_WRA, T_WRM, T_PUSH, T_FADD, T_FMUL, T_FDIV, T_FSQRT, T_FMVA, T_FMVM, T_FSIN, T_N };
static const void *names[T_N] = { "\pALU add", "\pread long aligned", "\pread long at 2", "\pwrite long aligned",
    "\pwrite long at 2", "\ppush+pop", "\pFADD", "\pFMUL", "\pFDIV", "\pFSQRT", "\pFMOVE.D aligned",
    "\pFMOVE.D at 2", "\pFSIN (FPSP)" };
static const long counts[T_N] = { 2000000L, 2000000L, 2000000L, 2000000L, 2000000L, 1000000L, 500000L, 500000L,
    200000L, 200000L, 500000L, 500000L, 20000L };

static WindowPtr win;
static unsigned long cacr, tc, itt0, itt1, dtt0, dtt1, urp, srp, mmusr, stackAddr;
static Boolean quitting, canProgress;
static int done;                        /* loops timed so far */
static unsigned long ns[T_N];
static double fOne __attribute__((aligned(4))) = 1.0;
static double fTiny __attribute__((aligned(4))) = 1e-9;
static double fMul __attribute__((aligned(4))) = 1.0000001;
static double fTwo __attribute__((aligned(4))) = 2.0;
static double fHalf __attribute__((aligned(4))) = 0.5;
static unsigned char cells[32] __attribute__((aligned(4)));   /* [0..3] aligned long, [2..5] a long at 2 mod 4, [8..15] / [10..17] doubles */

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

static void LoopRead(long n, void *p)
{
    __asm__ volatile("1:\n\tmove.l (%1),%%d1\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(p) : "d1", "cc", "memory");
}

static void LoopWrite(long n, void *p)
{
    __asm__ volatile("1:\n\tmove.l %%d1,(%1)\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(p) : "d1", "cc", "memory");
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

static void LoopFmove(long n, void *p)
{
    __asm__ volatile("1:\n\tfmove.d (%1),%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(p) : "fp0", "cc", "memory");
}

static void LoopFsin(long n)
{
    __asm__ volatile("fmove.d %1,%%fp0\n"
                     "1:\n\tfsin.x %%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "m"(fHalf) : "fp0", "cc");
}

static void RunOne(int which)
{
    unsigned long t0, t1, guard = 0;
    long n = counts[which];
    if (canProgress) *PROGRESS = (unsigned short)(which + 1);
    t0 = TickCount();
    while (TickCount() == t0 && ++guard < 400000UL)    /* start on a tick edge, never wait for ever */
        ;
    t0 = TickCount();
    switch (which) {
        case T_ALU:   LoopAlu(n); break;
        case T_RDA:   LoopRead(n, cells); break;
        case T_RDM:   LoopRead(n, cells + 2); break;
        case T_WRA:   LoopWrite(n, cells); break;
        case T_WRM:   LoopWrite(n, cells + 2); break;
        case T_PUSH:  LoopPush(n); break;
        case T_FADD:  LoopFadd(n); break;
        case T_FMUL:  LoopFmul(n); break;
        case T_FDIV:  LoopFdiv(n); break;
        case T_FSQRT: LoopFsqrt(n); break;
        case T_FMVA:  *(double *)(cells + 8) = 1.5; LoopFmove(n, cells + 8); break;
        case T_FMVM:  LoopFmove(n, cells + 10); break;
        case T_FSIN:  LoopFsin(n); break;
    }
    t1 = TickCount();
    /* ns per iteration = ticks * 16666667 / n, in 32-bit integers: ticks * 166667 / (n / 100) */
    ns[which] = (t1 - t0) * 166667UL / (unsigned long)(n / 100);
    if (canProgress) *PROGRESS = (unsigned short)(0x80 | (which + 1));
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

static const void *OnOff(unsigned long v, int bit)
{
    return (v & (1UL << bit)) ? (const void *)"\pon" : (const void *)"\poff";
}

static void DrawWindow(void)
{
    Str255 s;
    unsigned long cm;
    int i;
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

    MoveTo(16, 216); DrawString("\pNanoseconds per loop iteration (subq + bne included):");
    for (i = 0; i < T_N; i++) {
        short x = (i < 7) ? 16 : 240;
        short y = 232 + 16 * (i < 7 ? i : i - 7);
        MoveTo(x, y);
        DrawString((ConstStr255Param)names[i]);
        MoveTo(x + 130, y);
        if (i < done) {
            NumToString((long)ns[i], s);
            DrawString(s);
        } else if (i == done) {
            DrawString("\p...");
        }
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 356); DrawString("\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();

    canProgress = (Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)) != 0;
    ReadRegisters();
    SetRect(&r, 40, 50, 40 + 470, 50 + 372);
    win = NewWindow(NULL, &r, "\pCPU Info", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();
    while (done < T_N) {                /* the registers are on the screen: the loops, one line each */
        RunOne(done);
        done++;
        DrawWindow();
    }
    if (canProgress) *PROGRESS = 0xFF;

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
                    }
                    break;
                default:
                    break;
            }
        }
    }
    return 0;
}
