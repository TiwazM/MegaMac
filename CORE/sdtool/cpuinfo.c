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
 * Then four correctness checks of what the core delivers for accesses at 2 mod 4 (Mac
 * OS keeps its stack word-aligned): a longword read, a longword write, an FMOVE.D
 * from such an address, and FDIV with known operands - each against the value a
 * 68040 gives, with the value seen when it differs.
 *
 * Then it times loops, nanoseconds per iteration (TickCount, 60 Hz), one line as each
 * finishes: an ALU add; a longword read and write at an aligned address and at 2 mod 4;
 * a stack push + pop; FADD, FMUL, FDIV, FSQRT with register operands (loaded from
 * aligned memory the program builds at run time, so no linker placement is involved);
 * FMOVE.D from an aligned and a misaligned operand; FSIN, which a real 68040 does not
 * have either: it traps to the ROM's FPSP software, so its time is the trap path; and a
 * longword write and read of the VRAM (QuickDraw's path to the screen).
 * Before each step the step number goes to the shared memory at $50F3DFF0 (an
 * uncached I/O word the core's serial trace can see), so a hang names its step even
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

enum { T_ALU, T_RDA, T_RDM, T_WRA, T_WRM, T_PUSH, T_FADD, T_FMUL, T_FDIV, T_FSQRT, T_FMVA, T_FMVM, T_FSIN, T_VWR, T_VRD, T_N };
static const void *names[T_N] = { "\pALU add", "\pread long aligned", "\pread long at 2", "\pwrite long aligned",
    "\pwrite long at 2", "\ppush+pop", "\pFADD", "\pFMUL", "\pFDIV", "\pFSQRT", "\pFMOVE.D aligned",
    "\pFMOVE.D at 2", "\pFSIN (FPSP)", "\pVRAM write long", "\pVRAM read long" };
static const long counts[T_N] = { 2000000L, 2000000L, 2000000L, 2000000L, 2000000L, 1000000L, 500000L, 500000L,
    200000L, 200000L, 500000L, 500000L, 20000L, 500000L, 500000L };
/* a longword of the VRAM nothing displays: 1.9 MB into the 2 MB window ($F9000000 in 32-bit mode) */
#define VRAM_PROBE ((void *)(0xF9000000UL + 0x1F0000UL))

enum { C_RD, C_WR, C_FMV, C_FDIV, C_N };
static const void *checkNames[C_N] = { "\pread long at 2", "\pwrite long at 2", "\pFMOVE.D at 2", "\pFDIV 3 / 1.5" };

static WindowPtr win;
static unsigned long cacr, tc, itt0, itt1, dtt0, dtt1, urp, srp, mmusr, stackAddr;
static Boolean quitting, canProgress;
static int checksDone, done;            /* checks made, loops timed so far */
static Boolean checkOk[C_N];
static unsigned long checkGot[C_N], checkGot2[C_N];
static unsigned long ns[T_N];
static unsigned char raw[128];
static unsigned char *buf;              /* raw, longword-aligned at run time */

/* the doubles the loops use, built from their bit patterns in aligned memory */
#define D_ONE   (buf + 64)              /* 1.0        3FF00000 00000000 */
#define D_TINY  (buf + 72)              /* 1e-9       3E112E0B E826D695 */
#define D_MUL   (buf + 80)              /* 1.0000001  3FF00000 1AD7F29B */
#define D_TWO   (buf + 88)              /* 2.0        40000000 00000000 */
#define D_HALF  (buf + 96)              /* 0.5        3FE00000 00000000 */
#define D_THREE (buf + 104)             /* 3.0        40080000 00000000 */
#define D_1P5   (buf + 112)             /* 1.5        3FF80000 00000000 */

static void PutLong(unsigned char *p, unsigned long v)
{
    *(volatile unsigned long *)p = v;
}

static unsigned long GetLong(unsigned char *p)
{
    return *(volatile unsigned long *)p;
}

static void Progress(int step)
{
    if (canProgress) *PROGRESS = (unsigned short)step;
}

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

/* ---------------------------------------------------------------- the checks */
static void FmoveD(void *from, void *to)        /* fmove.d (from),fp0 ; fmove.d fp0,(to) */
{
    __asm__ volatile("fmove.d (%0),%%fp0\n\tfmove.d %%fp0,(%1)" : : "a"(from), "a"(to) : "fp0", "memory");
}

static void FdivD(void *a, void *b, void *to)   /* (to) = (a) / (b), doubles */
{
    __asm__ volatile("fmove.d (%0),%%fp0\n\tfmove.d (%1),%%fp1\n\tfdiv.x %%fp1,%%fp0\n\tfmove.d %%fp0,(%2)"
                     : : "a"(a), "a"(b), "a"(to) : "fp0", "fp1", "memory");
}

static void RunCheck(int which)
{
    unsigned long got, got2;
    Progress(0x40 | (which + 1));
    PutLong(buf, 0x11223344UL); PutLong(buf + 4, 0x55667788UL); PutLong(buf + 8, 0x99AABBCCUL);
    switch (which) {
        case C_RD:
            got = GetLong(buf + 2);
            checkOk[which] = (got == 0x33445566UL); checkGot[which] = got;
            break;
        case C_WR:
            PutLong(buf + 6, 0xDEADBEEFUL);
            got = GetLong(buf + 4); got2 = GetLong(buf + 8);
            checkOk[which] = (got == 0x5566DEADUL && got2 == 0xBEEFBBCCUL);
            checkGot[which] = got; checkGot2[which] = got2;
            break;
        case C_FMV:
            /* 1.5 as a double at buf + 18: bytes 3F F8 00 00 00 00 00 00 */
            PutLong(buf + 16, 0x00003FF8UL); PutLong(buf + 20, 0UL); PutLong(buf + 24, 0UL);
            PutLong(buf + 32, 0UL); PutLong(buf + 36, 0UL);
            FmoveD(buf + 18, buf + 32);
            got = GetLong(buf + 32); got2 = GetLong(buf + 36);
            checkOk[which] = (got == 0x3FF80000UL && got2 == 0UL);
            checkGot[which] = got; checkGot2[which] = got2;
            break;
        case C_FDIV:
            PutLong(buf + 32, 0UL); PutLong(buf + 36, 0UL);
            FdivD(D_THREE, D_1P5, buf + 32);
            got = GetLong(buf + 32); got2 = GetLong(buf + 36);
            checkOk[which] = (got == 0x40000000UL && got2 == 0UL);
            checkGot[which] = got; checkGot2[which] = got2;
            break;
    }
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

static void LoopFadd(long n, void *a, void *b)
{
    __asm__ volatile("fmove.d (%1),%%fp0\n\tfmove.d (%2),%%fp1\n"
                     "1:\n\tfadd.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(a), "a"(b) : "fp0", "fp1", "cc");
}

static void LoopFmul(long n, void *a, void *b)
{
    __asm__ volatile("fmove.d (%1),%%fp0\n\tfmove.d (%2),%%fp1\n"
                     "1:\n\tfmul.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(a), "a"(b) : "fp0", "fp1", "cc");
}

static void LoopFdiv(long n, void *a, void *b)
{
    __asm__ volatile("fmove.d (%1),%%fp0\n\tfmove.d (%2),%%fp1\n"
                     "1:\n\tfdiv.x %%fp1,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(a), "a"(b) : "fp0", "fp1", "cc");
}

static void LoopFsqrt(long n, void *a)
{
    __asm__ volatile("fmove.d (%1),%%fp0\n"
                     "1:\n\tfsqrt.x %%fp0\n\tfadd.x %%fp0,%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(a) : "fp0", "cc");
}

static void LoopFmove(long n, void *p)
{
    __asm__ volatile("1:\n\tfmove.d (%1),%%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(p) : "fp0", "cc", "memory");
}

static void LoopFsin(long n, void *a)
{
    __asm__ volatile("fmove.d (%1),%%fp0\n"
                     "1:\n\tfsin.x %%fp0\n\tsubq.l #1,%0\n\tbne 1b"
                     : "+d"(n) : "a"(a) : "fp0", "cc");
}

static void RunOne(int which)
{
    unsigned long t0, t1, guard = 0;
    long n = counts[which];
    Progress(which + 1);
    t0 = TickCount();
    while (TickCount() == t0 && ++guard < 400000UL)    /* start on a tick edge, never wait for ever */
        ;
    t0 = TickCount();
    switch (which) {
        case T_ALU:   LoopAlu(n); break;
        case T_RDA:   LoopRead(n, buf); break;
        case T_RDM:   LoopRead(n, buf + 2); break;
        case T_WRA:   LoopWrite(n, buf); break;
        case T_WRM:   LoopWrite(n, buf + 2); break;
        case T_PUSH:  LoopPush(n); break;
        case T_FADD:  LoopFadd(n, D_ONE, D_TINY); break;
        case T_FMUL:  LoopFmul(n, D_ONE, D_MUL); break;
        case T_FDIV:  LoopFdiv(n, D_ONE, D_MUL); break;
        case T_FSQRT: LoopFsqrt(n, D_TWO); break;
        case T_FMVA:  LoopFmove(n, D_1P5); break;
        case T_FMVM:  LoopFmove(n, buf + 18); break;      /* 1.5 at 2 mod 4 (from the check) */
        case T_FSIN:  LoopFsin(n, D_HALF); break;
        case T_VWR:   if (canProgress) LoopWrite(n, VRAM_PROBE); break;
        case T_VRD:   if (canProgress) LoopRead(n, VRAM_PROBE); break;
    }
    t1 = TickCount();
    /* ns per iteration = ticks * 16666667 / n, in 32-bit integers: ticks * 166667 / (n / 100) */
    ns[which] = (t1 - t0) * 166667UL / (unsigned long)(n / 100);
    Progress(0x80 | (which + 1));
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
    MoveTo(16, 38); DrawString("\pCACR"); MoveTo(90, 38); HexString(cacr, s); DrawString(s);
    MoveTo(180, 38); DrawString("\pdata cache "); DrawString((ConstStr255Param)OnOff(cacr, 31));
    DrawString("\p, instruction cache "); DrawString((ConstStr255Param)OnOff(cacr, 15));
    MoveTo(16, 52); DrawString("\pTC"); MoveTo(90, 52); HexString(tc, s); DrawString(s);
    MoveTo(180, 52); DrawString("\pMMU "); DrawString((ConstStr255Param)OnOff(tc, 15));
    DrawString((tc & 0x4000) ? "\p, 8 KB pages" : "\p, 4 KB pages");
    ShowLine(66, "\pITT0", itt0, OnOff(itt0, 15));
    ShowLine(80, "\pITT1", itt1, OnOff(itt1, 15));
    ShowLine(94, "\pDTT0", dtt0, OnOff(dtt0, 15));
    ShowLine(108, "\pDTT1", dtt1, OnOff(dtt1, 15));
    ShowLine(122, "\pURP", urp, "\p");
    ShowLine(136, "\pSRP", srp, "\p");
    ShowLine(152, "\pstack", stackAddr, "\pPTEST of this address:");
    cm = (mmusr >> 5) & 3;
    ShowLine(166, "\pMMUSR", mmusr, (mmusr & 2) ? (const void *)"\ptransparent" : (mmusr & 1) ? modes[cm] : (const void *)"\pnot resident");

    MoveTo(16, 186); DrawString("\pAccesses at 2 mod 4 (what a 68040 delivers):");
    for (i = 0; i < C_N; i++) {
        short y = 200 + 14 * i;
        MoveTo(16, y);
        DrawString((ConstStr255Param)checkNames[i]);
        MoveTo(130, y);
        if (i < checksDone) {
            if (checkOk[i]) DrawString("\pOK");
            else {
                DrawString("\pBAD, got "); HexString(checkGot[i], s); DrawString(s);
                if (i != C_RD) { DrawString("\p "); HexString(checkGot2[i], s); DrawString(s); }
            }
        } else if (i == checksDone) DrawString("\p...");
    }

    MoveTo(16, 266); DrawString("\pNanoseconds per loop iteration (subq + bne included):");
    for (i = 0; i < T_N; i++) {
        short x = (i < 8) ? 16 : 240;
        short y = 280 + 14 * (i < 8 ? i : i - 8);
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
    MoveTo(16, 410); DrawString("\pClick or press a key to quit.");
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
    buf = (unsigned char *)(((unsigned long)raw + 3) & ~3UL);
    PutLong(D_ONE, 0x3FF00000UL);   PutLong(D_ONE + 4, 0UL);
    PutLong(D_TINY, 0x3E112E0BUL);  PutLong(D_TINY + 4, 0xE826D695UL);
    PutLong(D_MUL, 0x3FF00000UL);   PutLong(D_MUL + 4, 0x1AD7F29BUL);
    PutLong(D_TWO, 0x40000000UL);   PutLong(D_TWO + 4, 0UL);
    PutLong(D_HALF, 0x3FE00000UL);  PutLong(D_HALF + 4, 0UL);
    PutLong(D_THREE, 0x40080000UL); PutLong(D_THREE + 4, 0UL);
    PutLong(D_1P5, 0x3FF80000UL);   PutLong(D_1P5 + 4, 0UL);
    ReadRegisters();
    SetRect(&r, 40, 40, 40 + 470, 40 + 426);
    win = NewWindow(NULL, &r, "\pCPU Info", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();
    while (checksDone < C_N) {          /* the registers are on the screen: the checks, then the loops */
        RunCheck(checksDone);
        checksDone++;
        DrawWindow();
    }
    while (done < T_N) {
        RunOne(done);
        done++;
        DrawWindow();
    }
    Progress(0xFF);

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
