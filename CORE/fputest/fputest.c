/* MegaMac FPU Test - a self-checking stress run of the 68040 core's FPU hand-over,
 * written 2026-11-05 to rule the core in or out after Speedometer's colour run bombed
 * on three FPU builds (fpu3, fpu4, the fphand fallback) but not with extensions off.
 *
 * Every round runs five phases and checks every result:
 *   1 ARITH  exact and near-exact FP arithmetic (FADD/FMUL/FDIV/FSQRT/FCMP in C, -m68040),
 *            the integer conversions FMOVE.L FPn,Dn and back
 *   2 FLINE  the instructions a real 68040 traps to the ROM's FPSP for (FSIN/FCOS, FETOX/
 *            FLOGN, FINTRZ, FMOVECR), each right behind a store to I/O space ($50F3DFF0,
 *            a Macintosh-bus store) - the hand-over's hardest case
 *   3 STACK  recursion with extended arguments and canaries in every frame, on a 4-mod-4
 *            and a 2-mod-4 stack (System 7's own stack is often 2 mod 4)
 *   4 TABLE  two tables of pointer-like longwords (aligned, and at 2 mod 4) written
 *            interleaved with FP operations and 12-byte FP stores, verified after the round
 *   5 DEPTH  (Option held at start, or the 'd' key) SetDepth of the main device through
 *            1/2/4/8 bit between rounds - Speedometer's trigger
 * The progress word $50F3DFF0 (visible in the core's serial trace) holds phase << 8 | round
 * and $EExx after the first error, so a hang names its phase. Click or press a key to stop.
 */
#include <Multiverse.h>

#define PROGRESS ((volatile unsigned short *)(0x50F3C000UL + 0xFF0))

enum { P_ARITH, P_FLINE, P_STACK, P_TABLE, P_DEPTH, P_N };
static const void *names[P_N] = { "\pARITH", "\pFLINE", "\pSTACK", "\pTABLE", "\pDEPTH" };
static unsigned long checks[P_N], errors[P_N];
static unsigned long rounds, firstRound, startTicks;
static int firstPhase = -1;
static unsigned char firstText[64];       /* a Pascal string */
static unsigned long firstExp, firstGot;
static WindowPtr win;
static Boolean quitting, canProgress, doDepth;
static GDHandle mainDev;
static short origDepth, curDepth;

#define TABLE_N 4096
static unsigned long *tblA;               /* aligned */
static unsigned char *tblB;               /* the second table starts at 2 mod 4 */
static long double fpScratch[64];

static void Progress(unsigned short v)
{
    if (canProgress) *PROGRESS = v;
}

static void Fail(int phase, const char *what, unsigned long exp, unsigned long got)
{
    int n = 0;
    errors[phase]++;
    if (firstPhase < 0) {
        firstPhase = phase; firstRound = rounds; firstExp = exp; firstGot = got;
        while (what[n] && n < 62) { firstText[n + 1] = what[n]; n++; }
        firstText[0] = n;
        Progress(0xEE00 | (phase << 4));
    }
}

static void Check(int phase, int ok, const char *what, unsigned long exp, unsigned long got)
{
    checks[phase]++;
    if (!ok) Fail(phase, what, exp, got);
}

/* ---- phase 1: arithmetic ------------------------------------------------------------ */

static double volatile dOne = 1.0, dHalf = 0.5, dMul = 1.0000001, dThree = 3.0, dOnePt5 = 1.5;

static void PhaseArith(void)
{
    double s, p, q, x;
    long double e, f;
    long i, n = 2000;
    long li;

    s = 0.0;                                             /* the sum 1..n: exact in a double */
    for (i = 1; i <= n; i++) s += (double)i;
    Check(P_ARITH, s == (double)(n * (n + 1) / 2), "sum 1..2000", (unsigned long)(n * (n + 1) / 2), (unsigned long)s);

    p = dOne;                                            /* growth and its inverse */
    for (i = 0; i < 1000; i++) p *= dMul;
    q = p;
    for (i = 0; i < 1000; i++) q /= dMul;
    x = q - dOne; if (x < 0) x = -x;
    Check(P_ARITH, x < 1e-9, "mul/div 1000", 0, (unsigned long)(x * 1e12));

    x = dThree / dOnePt5;                                /* FDIV 3 / 1.5 = 2 exactly */
    Check(P_ARITH, x == 2.0, "3/1.5", 2, (unsigned long)x);

    e = 0.0L;                                            /* extended: squares and roots */
    for (i = 1; i <= 500; i++) {
        f = (long double)i;
        __asm__ volatile("fmove.x (%1),%%fp2\n\tfmove.x (%0),%%fp0\n\tfsqrt.x %%fp0,%%fp1\n\tfmul.x %%fp1,%%fp1\n\tfsub.x %%fp0,%%fp1\n\tfabs.x %%fp1\n\tfadd.x %%fp1,%%fp2\n\tfmove.x %%fp2,(%1)"
                         : : "a"(&f), "a"(&e) : "fp0", "fp1", "fp2", "memory");
    }
    Check(P_ARITH, e < 1e-12L, "sqrt^2 1..500", 0, (unsigned long)(e * 1e15L));

    for (i = -100; i <= 100; i++) {                      /* FMOVE.L Dn,FPn and back */
        x = (double)(i * 12345L);
        li = (long)x;
        Check(P_ARITH, li == i * 12345L, "FMOVE.L round trip", (unsigned long)(i * 12345L), (unsigned long)li);
    }
    x = 0.0;                                             /* FCMP: an ordered chain */
    for (i = 0; i < 100; i++) {
        double y = x + dHalf;
        Check(P_ARITH, y > x && !(y < x) && y != x, "FCMP", 1, 0);
        x = y;
    }
}

/* ---- phase 2: the F-line (FPSP) instructions behind I/O stores --------------------- */

static void PhaseFline(void)
{
    long double x, s, c, r, one;
    long i;

    for (i = 1; i <= 40; i++) {
        x = (long double)i * 0.1L;
        Progress(0x0100 | (unsigned short)i);            /* the Macintosh-bus store ... */
        __asm__ volatile("fmove.x (%0),%%fp0\n\tfsin.x %%fp0,%%fp1\n\tfcos.x %%fp0,%%fp2\n\tfmove.x %%fp1,(%1)\n\tfmove.x %%fp2,(%2)"
                         : : "a"(&x), "a"(&s), "a"(&c) : "fp0", "fp1", "fp2", "memory");   /* ... then the trap */
        one = s * s + c * c - 1.0L; if (one < 0) one = -one;
        Check(P_FLINE, one < 1e-15L, "sin^2+cos^2", 0, (unsigned long)(one * 1e18L));

        Progress(0x0100 | (unsigned short)i);
        __asm__ volatile("fmove.x (%0),%%fp0\n\tflogn.x %%fp0,%%fp1\n\tfetox.x %%fp0,%%fp1\n\tfmove.x %%fp1,(%1)"
                         : : "a"(&x), "a"(&r) : "fp0", "fp1", "memory");
        one = r - x; if (one < 0) one = -one;
        Check(P_FLINE, one < 1e-14L, "etox(logn x)", 0, (unsigned long)(one * 1e18L));
    }
    /* the same through C storage, so the compiler does the moves */
    for (i = 1; i <= 40; i++) {
        long double v = (long double)(i * 1000L) + 0.75L;
        long got;
        Progress(0x0180 | (unsigned short)i);
        __asm__ volatile("fmove.x (%1),%%fp0\n\tfintrz.x %%fp0,%%fp0\n\tfmove.l %%fp0,%0"
                         : "=d"(got) : "a"(&v) : "fp0", "memory");
        Check(P_FLINE, got == i * 1000L, "FINTRZ", (unsigned long)(i * 1000L), (unsigned long)got);
    }
    Progress(0x01F0);
    __asm__ volatile("fmovecr #0,%%fp0\n\tfmove.x %%fp0,(%0)" : : "a"(&x) : "fp0", "memory");   /* pi */
    one = x - 3.14159265358979323846L; if (one < 0) one = -one;
    Check(P_FLINE, one < 1e-17L, "FMOVECR pi", 0, (unsigned long)(one * 1e18L));
}

/* ---- phase 3: recursion with canaries, two stack alignments ------------------------ */

#define CANARY 0xA5C3F00DUL
long Recurse(int depth, long double x) __attribute__((noinline));
long Recurse(int depth, long double x)
{
    volatile unsigned long canary[6];
    volatile long double chk;
    long double y;
    long r;
    int i;

    for (i = 0; i < 6; i++) canary[i] = CANARY + i + depth;
    y = x * 1.5L + 0.25L;
    __asm__ volatile("fmove.x (%0),%%fp3" : : "a"(&y) : "fp3", "memory");  /* keep an FP register live across the call */
    r = depth ? Recurse(depth - 1, y) : 1;
    __asm__ volatile("fmove.x %%fp3,(%0)" : : "a"(&chk) : "memory");
    for (i = 0; i < 6; i++)
        if (canary[i] != CANARY + i + depth) { Fail(P_STACK, "stack canary", CANARY + i + depth, canary[i]); break; }
    if (chk != y) Fail(P_STACK, "FP reg across call", 0, 1);
    return r + depth;
}

static long CallOdd(int depth)               /* Recurse(depth, 1.0) on a stack that is 2 mod 4 */
{
    register long r __asm__("d0");
    static long double one = 1.0L;
    __asm__ volatile(
        "   subq.l  #2,%%sp\n"                   /* the stack 2 mod 4 from here on */
        "   move.l  8(%1),-(%%sp)\n"             /* the long double, 12 bytes, as gcc passes it */
        "   move.l  4(%1),-(%%sp)\n"
        "   move.l  (%1),-(%%sp)\n"
        "   move.l  %2,-(%%sp)\n"
        "   jsr     Recurse\n"
        "   lea     18(%%sp),%%sp\n"
        : "=d"(r) : "a"(&one), "r"((long)depth) : "d1", "a0", "a1", "memory", "fp0", "fp1");
    return r;
}

static void PhaseStack(void)
{
    long r, exp = 0;
    int i;
    for (i = 0; i <= 60; i++) exp += i;
    exp += 1;
    Progress(0x0200);
    r = Recurse(60, 1.0L);
    Check(P_STACK, r == exp, "recursion 4 mod 4", (unsigned long)exp, (unsigned long)r);
    Progress(0x0201);
    r = CallOdd(60);
    Check(P_STACK, r == exp, "recursion 2 mod 4", (unsigned long)exp, (unsigned long)r);
}

/* ---- phase 4: pointer tables interleaved with FP operations ------------------------ */

static void PhaseTable(void)
{
    long i;
    unsigned long v, w, got;
    long double acc = 1.0L, one = 1.0L;
    unsigned long base = 0x03A80000UL + (rounds & 0xFF) * 0x1000UL;

    Progress(0x0300);
    for (i = 0; i < TABLE_N; i++) {
        v = base + (unsigned long)i * 16UL;
        tblA[i] = v;                                           /* an aligned longword store */
        __asm__ volatile("fmove.x (%0),%%fp0\n\tfmul.x %%fp0,%%fp0\n\tfadd.x (%1),%%fp0\n\tfsqrt.x %%fp0\n\tfmove.x %%fp0,(%0)"
                         : : "a"(&acc), "a"(&one) : "fp0", "memory");
        *(unsigned long *)(tblB + i * 4) = v ^ 0xFFFF0000UL;   /* the store at 2 mod 4 */
        __asm__ volatile("fmove.x %%fp0,(%0)\n\tfmove.x (%0),%%fp1\n\tfadd.x %%fp1,%%fp0"
                         : : "a"(&fpScratch[i & 63]) : "fp0", "fp1", "memory");   /* 12-byte FP stores next to the tables */
        if ((i & 255) == 255) { *(volatile unsigned long *)&tblA[i] = v; }     /* a re-store after the burst */
    }
    __asm__ volatile("nop\n\tcpusha %%dc" : : : "memory");       /* the lines out of the cache: the memory itself is read back */
    Progress(0x0301);
    for (i = 0; i < TABLE_N; i++) {
        v = base + (unsigned long)i * 16UL;
        got = tblA[i];
        Check(P_TABLE, got == v, "table aligned", v, got);
        w = *(unsigned long *)(tblB + i * 4);
        Check(P_TABLE, w == (v ^ 0xFFFF0000UL), "table at 2 mod 4", v ^ 0xFFFF0000UL, w);
    }
}

/* ---- phase 5: the depth switch ---------------------------------------------------- */

static void PhaseDepth(void)
{
    static const short seq[4] = { 1, 2, 4, 8 };
    short d = seq[rounds & 3];
    OSErr err;
    if (!doDepth || mainDev == NULL) return;
    Progress(0x0400 | (unsigned short)d);
    if (HasDepth(mainDev, d, 1, 1) == 0) return;
    err = SetDepth(mainDev, d, 1, 1);
    checks[P_DEPTH]++;
    if (err != noErr) Fail(P_DEPTH, "SetDepth", (unsigned long)d, (unsigned long)(unsigned short)err);
    else curDepth = d;
}

/* ---- the window ------------------------------------------------------------------- */

static void NumStr(unsigned long v, Str255 s)
{
    NumToString((long)v, s);
}

static void HexStr(unsigned long v, Str255 s)
{
    static const char hx[] = "0123456789ABCDEF";
    int i;
    s[0] = 8;
    for (i = 0; i < 8; i++) s[8 - i] = hx[(v >> (4 * i)) & 15];
}

static void DrawWindow(void)
{
    Str255 s;
    int i, y;
    EraseRect(&win->portRect);
    MoveTo(16, 20); DrawString("\pMegaMac FPU Test - the core's FPU hand-over under stress");
    MoveTo(16, 38); DrawString("\pRounds: "); NumStr(rounds, s); DrawString(s);
    DrawString("\p   running "); NumStr((TickCount() - startTicks) / 60, s); DrawString(s); DrawString("\p s");
    DrawString(doDepth ? "\p   depth switching ON" : "\p   depth switching off ('d' toggles)");
    MoveTo(16, 60); DrawString("\pPhase        checks       errors");
    y = 76;
    for (i = 0; i < P_N; i++) {
        MoveTo(16, y); DrawString((ConstStr255Param)names[i]);
        MoveTo(100, y); NumStr(checks[i], s); DrawString(s);
        MoveTo(190, y); NumStr(errors[i], s); DrawString(s);
        y += 16;
    }
    MoveTo(16, y + 8);
    if (firstPhase < 0) DrawString("\pNo error so far.");
    else {
        DrawString("\pFIRST ERROR in round "); NumStr(firstRound, s); DrawString(s);
        DrawString("\p, "); DrawString((ConstStr255Param)names[firstPhase]); DrawString("\p: "); DrawString(firstText);
        MoveTo(16, y + 24); DrawString("\pexpected "); HexStr(firstExp, s); DrawString(s);
        DrawString("\p   got "); HexStr(firstGot, s); DrawString(s);
    }
    MoveTo(16, y + 48); DrawString("\pClick or press a key to stop (Option at start = depth switching).");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    unsigned char keys[16];

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();

    canProgress = (Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)) != 0;
    GetKeys(keys);
    doDepth = (keys[7] & 0x04) != 0;                 /* Option = key 58: byte 7 bit 2 */
    mainDev = GetMainDevice();
    if (mainDev != NULL) origDepth = curDepth = (**(**mainDev).gdPMap).pixelSize;
    tblA = (unsigned long *)NewPtrClear(TABLE_N * 4 + 16);
    tblB = (unsigned char *)NewPtrClear(TABLE_N * 4 + 16);
    tblB += 2;                                                          /* 2 mod 4 */
    startTicks = TickCount();

    SetRect(&r, 40, 40, 40 + 470, 40 + 240);
    win = NewWindow(NULL, &r, "\pFPU Test", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();

    while (!quitting) {
        PhaseArith();
        PhaseFline();
        PhaseStack();
        PhaseTable();
        PhaseDepth();
        rounds++;
        Progress(0x0500 | (unsigned short)(rounds & 0xFF));
        SetPort(win);
        DrawWindow();
        while (WaitNextEvent(everyEvent, &ev, 0, NULL)) {
            switch (ev.what) {
                case mouseDown: quitting = true; break;
                case keyDown:
                    if ((char)(ev.message & 0xFF) == 'd') doDepth = !doDepth;
                    else quitting = true;
                    break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawWindow(); EndUpdate(win); }
                    break;
                default: break;
            }
        }
    }
    if (mainDev != NULL && curDepth != origDepth) SetDepth(mainDev, origDepth, 1, 1);
    Progress(0x00FF);
    return 0;
}
