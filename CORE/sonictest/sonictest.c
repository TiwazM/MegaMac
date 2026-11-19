/*
 * MegaMac: SONIC Test (M5, 2026-10-28). A System 7 application that drives the core's
 * SONIC Ethernet controller model (mac_sonic.vhd, the Quadra 800's DP83932 after QEMU's
 * hw/net/dp8393x.c) in MAC loopback and tells whether the chip's DMA sees the 68040's
 * data cache: a 120-byte frame is sent to the station's own address and comes back
 * through the receive path into the buffer the chip finds in the RRA.
 *
 * The probe: RRA entry 0 is written to point at buffer X, the data cache is pushed
 * (CPUSHA DC pushes and invalidates, so the SDRAM holds X), the entry is read back (the
 * line is filled into the cache again - the core does not allocate on a store miss), then
 * it is overwritten to point at buffer Y, a store hit, with no push - the SDRAM says X,
 * the cache says Y; a second read shows what the CPU sees. CR=RRRA makes the chip read the
 * entry; CRBA1:CRBA0 then show which copy it got, and after TXP the frame lands in that
 * buffer. The second run swaps the roles (SDRAM says Y, cache says X). Every wait has a
 * timeout, the chip is left in reset (the ROM's driver finds it idle), and before each
 * step its number goes to the shared memory word at $50F3DFF0 for the serial trace.
 *
 * Register r is the 16-bit word at $50F0A000 + 2 + 4r (the high half of the longword
 * reads 0 and ignores writes); the PROM is 8 bytes at $50F08000 (the address bit-reversed
 * per byte, byte 6 = 0, byte 7 the checksum). Descriptor fields are longwords (DCR.DW,
 * the value in the low word) when FIELD_LONG is 1, 16-bit words when it is 0. Mac OS runs
 * applications in supervisor mode, so CPUSHA, MOVEC and PTEST work from here.
 *
 * Built with Retro68 (build.sh) like the SD card tool; no resources: one window, a click
 * or a key quits.
 */
#include <Multiverse.h>
#include <string.h>

/* ---------------------------------------------------------------- what to change */
#define FIELD_LONG   1                  /* 1: DCR.DW set, every field a longword; 0: 16-bit fields */
#define BLOCK_SIZE   16384UL            /* the locked system heap block the layout lives in */
#define DESC_OFF     0UL                /* the descriptors: a 1 KB area, kept inside one 64 KB segment */
#define BUF_X_OFF    2048UL             /* the receive buffers, 2 KB each, filled with 0xAA / 0x55 / 0x33 */
#define BUF_Y_OFF    4096UL
#define BUF_Z_OFF    6144UL             /* RRA entry 1 (never reached: one frame only) */
#define BUF_WORDS    1024               /* their size in 16-bit words (RRA word counts) */
#define FRAME_LEN    120                /* the test frame: dst, src, type $0800, payload 0..105 */
#define WAIT_TICKS   60                 /* one second */

#define SONIC_BASE   0x50F0A000UL
#define SONIC_PROM   0x50F08000UL
#define PROGRESS     ((volatile unsigned short *)(0x50F3C000UL + 0xFF0))

#if FIELD_LONG
#define FW 4
#else
#define FW 2
#endif
/* inside the descriptor area (offsets from its base; all 16-byte aligned) */
#define RRA_OFF      0x000              /* 2 entries x 4 fields */
#define RDA0_OFF     0x040              /* 7 fields each */
#define RDA1_OFF     0x060
#define TDA_OFF      0x080              /* 4 + 3 + 1 fields */
#define CAM_OFF      0x0C0              /* 1 entry x 4 fields, then the CE field */
#define FRAME_OFF    0x100              /* the frame to send */
#define DESC_AREA    0x400

/* the registers */
enum { R_CR = 0, R_DCR = 1, R_RCR = 2, R_TCR = 3, R_IMR = 4, R_ISR = 5, R_UTDA = 6, R_CTDA = 7,
       R_URDA = 0x0D, R_CRDA = 0x0E, R_CRBA0 = 0x0F, R_CRBA1 = 0x10, R_RBWC0 = 0x11, R_RBWC1 = 0x12,
       R_EOBC = 0x13, R_URRA = 0x14, R_RSA = 0x15, R_REA = 0x16, R_RRP = 0x17, R_RWP = 0x18,
       R_TTDA = 0x20, R_CEP = 0x21, R_CAP2 = 0x22, R_CAP1 = 0x23, R_CAP0 = 0x24, R_CE = 0x25,
       R_CDP = 0x26, R_CDC = 0x27, R_SR = 0x28, R_RSC = 0x2B, R_DCR2 = 0x3F };
/* CR */
#define CR_HTX    0x0001
#define CR_TXP    0x0002
#define CR_RXDIS  0x0004
#define CR_RXEN   0x0008
#define CR_STP    0x0010
#define CR_ST     0x0020
#define CR_RST    0x0080
#define CR_RRRA   0x0100
#define CR_LCAM   0x0200
/* ISR */
#define ISR_RBE   0x0020
#define ISR_RDE   0x0040
#define ISR_TXDN  0x0200
#define ISR_PKTRX 0x0400
#define ISR_LCD   0x1000
/* RCR (mac_sonic.vhd: LB0 = bit 9, LB1 = bit 10, AMC 11, PRO 12, BRD 13) */
#define RCR_LB0   0x0200
#define RCR_LB1   0x0400
#define RCR_BRD   0x2000
#define RCR_VALUE (RCR_LB0 | RCR_BRD)
/* DCR: DW = bit 5 (the model uses nothing else); RFT/TFT thresholds as a Quadra driver might */
#define DCR_DW    0x0020
#define DCR_VALUE ((FIELD_LONG ? DCR_DW : 0) | 0x00C0 | 0x0007)

#define CPUSHA_DC() __asm__ volatile(".word 0xF478" : : : "memory")   /* cpusha dc */
#define CR(code) ({ register unsigned long v__ __asm__("d0"); \
                    __asm__ volatile(".word 0x4E7A\n\t.word " code : "=d"(v__)); v__; })

typedef struct {
    int step;                               /* steps finished: 0 .. 6 */
    unsigned long flushed, cached;          /* the buffer the SDRAM says / the cache says */
    unsigned short dcr;
    Boolean lcdOk;
    unsigned short cap0, cap1, cap2, ce;
    Boolean rrraOk;
    unsigned long cpuAfterPush, cpuSees;    /* the entry read back after the push / after the overwrite */
    unsigned long chipPtr, chipWc;
    int chipWhich;                          /* 0 neither, 1 flushed, 2 cached, 3 Z */
    Boolean txRun;
    unsigned short isr, rsc, cr, tcr, rcr;
    unsigned long ticks;
    unsigned short tdaStat, rdStat, rdCount, rdSeq, rdInUse, rdLink;
    unsigned long rdPtr;
    int frameIn;                            /* 0 neither, 1 flushed, 2 cached, 3 Z */
    unsigned char fcs[4], head1[8], head2[8];
} Run;

static WindowPtr win;
static Boolean quitting, is32;
static unsigned char prom[8], mac[6];
static unsigned short srReg, crStart;
static unsigned long cacr, mmusr;
static Ptr block;
static unsigned long desc, bufX, bufY, bufZ, txFrame;
static unsigned long rra0, rra1, rda0, rda1, tda, camd;
static Run runs[2];
static int runsDone;                        /* runs started so far (the current one is runs[runsDone - 1]) */
/* sonic-rep (2026-11-17): the driver's self-test repeated - reset, registers, CAM, RRA, RXEN, a
   loopback frame, the echo compared byte for byte - N times, the driver's 83-byte length and the
   test's 120 alternating; the counts, the first failure's details */
#define REP_N        50
#define DRV_LEN      83
static int repDone, repOk, repMismatch, repTimeout;
static int repFirstRound = -1, repFirstKind, repFirstLen, repFirstAt, repFirstWrong;
static unsigned char repFirstGot, repFirstWant;
static unsigned short repFirstIsr, repFirstRdStat, repFirstRdCount, repFirstTdaStat;
static unsigned long repMaxTicks;
/* sonic-drv (2026-11-19): the ROM driver's self-test as it really is - the frame (14 + 83 bytes, ONE
   fragment) in a STACK buffer at 0 or 2 mod 4 (the driver's sits at a6 - $21C: the alignment follows
   the stack depth of that boot), fresh data every round, NO cache flush before the chip reads it and
   none before the CPU reads the echo (the driver flushes nothing: the real Quadra snoops) */
#define DRV_N        50
#define DRV_LEN2     97
static int drvDone, drvOk, drvMismatch, drvStale, drvTimeout;
static int drvFirstRound = -1, drvFirstKind, drvFirstAt, drvFirstWrong, drvFirstAlign;
static unsigned char drvFirstGot, drvFirstWant;
static unsigned short drvFirstIsr, drvFirstRdStat, drvFirstRdCount;
static unsigned long drvFirstFrame;
/* sonic-copy (2026-11-19): the ROM driver's own copy of the echo into the ERead buffer (en51 $1239C6):
   the header with three move.l and a move.w, the data after a two-byte preamble that aligns the
   SOURCE (the RBA + 14) with move.l runs into a destination whose alignment follows the stack frame
   (a6 - $100): with a6 at 0 mod 4 every store is a misaligned longword and every fourth one crosses
   a cache line; at 2 mod 4 they are aligned. The failed opens close within 1 ms of the echo (the
   trace's ms byte): the 83-byte compare fails, and the chip's bytes are right - this copy is next. */
/* sonic-bm (2026-11-19): the driver's copy into the ERead buffer is clean on the board (sonic-copy) -
   what is left between the two buffers the driver compares is how it WRITES its frame: the 83 data
   bytes come from the resource by _BlockMove ($124818), which on a 68040 uses MOVE16 when source and
   destination share their alignment mod 16 (where the resource landed that boot: the per-boot dice).
   The island's MOVE16 line store updates a resident line in place; if the SDRAM behind it is not
   what the chip's DMA reads, the echo differs from the buffer the CPU compares against while every
   CPU-side check passes. Rounds: BlockMove and BlockMoveData from a source k bytes off the
   destination's alignment (k = 0..15), and raw MOVE16; the echo compared. */
#define BM_N         34
static unsigned char bmsrc[256];
static unsigned short bmWrong, bmdWrong;                   /* bit k: the echo wrong with the source k off */
static int m16Wrong, m16Done, bmDone, bmTimeout;
static int bmFirstRound = -1, bmFirstAt, bmFirstHow, bmFirstK, bmFirstN;
static unsigned char bmFirstGot, bmFirstWant;
static int cpWrong[2], cpHdrWrong[2];
static int cpFirstRound = -1, cpFirstAt, cpFirstShift, cpFirstN;
static unsigned char cpFirstGot, cpFirstWant;
static unsigned long cpFirstDst;
/* sonic-open (2026-11-19): the ROM driver's Open itself, again and again - _Open on ".ENET" runs the
   "Apple Macintosh Sonic 32 Ethernet Driver" open (its self-test: EAttachPH $809B, an async ERead
   into a 270-byte stack buffer, EWrite of a 97-byte frame to itself, ioResult polled for 4 ticks,
   the 83 data bytes compared), _Close shuts the chip again. The boot-time dice without a reboot;
   odd rounds shift the stack by 2 (the driver's frame, a6 - $21C, then sits at the other mod 4). */
#define OPEN_N       50
static int openDone, openOk, openFail, openOkA[2], openFailA[2];
static int openFirstRound = -1, openFirstShift;
static short openFirstErr, openLastErr;
static unsigned long openMinUs = 0xFFFFFFFFUL, openMaxUs, openFailMinUs = 0xFFFFFFFFUL, openFailMaxUs;
/* sonic-dead (2026-11-20): after a failed _Open the driver's self-test frame (link a6,#-$2CC at $124752)
   lies dead below our stack pointer, untouched: the WDS frame at a6-$21C (header + the 83 data bytes
   from the resource), the ERead buffer at a6-$10E (header) / a6-$100 (data), the read PB at a6-$26A
   (ioResult +$10, ioActCount +$24), the write PB at a6-$2B8. Found by its header: our address twice
   and $809B. */
static unsigned long deadA6;
static int deadFound, deadDiff, deadFirst = -1, deadSentOk;
static short deadRdResult, deadRdCount, deadWrResult;
static unsigned char deadSent, deadGot;
static unsigned char deadOffs[8];
static const char drvText[] = "Apple Macintosh Sonic 32 Ethernet Driver v1.2.3  ; \xa9 Apple Computer, Inc. 1990-1995";
static const char *bufName[2][4] = { { "neither", "X", "Y", "Z" }, { "neither", "Y", "X", "Z" } };   /* [run][which] */

/* ---------------------------------------------------------------- the chip */
static unsigned short RegRd(int r)
{
    return *(volatile unsigned short *)(SONIC_BASE + 2 + 4 * r);
}

static void RegWr(int r, unsigned short v)
{
    *(volatile unsigned short *)(SONIC_BASE + 2 + 4 * r) = v;
}

static void SetField(unsigned long base, int n, unsigned short v)
{
#if FIELD_LONG
    *(volatile unsigned long *)(base + 4 * n) = v;
#else
    *(volatile unsigned short *)(base + 2 * n) = v;
#endif
}

static unsigned short GetField(unsigned long base, int n)
{
#if FIELD_LONG
    return (unsigned short)*(volatile unsigned long *)(base + 4 * n);
#else
    return *(volatile unsigned short *)(base + 2 * n);
#endif
}

static void Progress(int v)
{
    if (is32) *PROGRESS = (unsigned short)v;
}

static Boolean WaitIsr(unsigned short mask, unsigned long *ticks)
{
    unsigned long t0 = TickCount();
    for (;;) {
        if ((RegRd(R_ISR) & mask) == mask) { *ticks = TickCount() - t0; return true; }
        if (TickCount() - t0 > WAIT_TICKS) { *ticks = TickCount() - t0; return false; }
    }
}

static unsigned char BitRev(unsigned char b)
{
    unsigned char v = 0;
    int i;
    for (i = 0; i < 8; i++) if (b & (1 << i)) v |= 0x80 >> i;
    return v;
}

static void ReadChip(void)
{
    int i;
    for (i = 0; i < 4; i++) {
        unsigned short w = *(volatile unsigned short *)(SONIC_PROM + 2 * i);
        prom[2 * i] = (unsigned char)(w >> 8);
        prom[2 * i + 1] = (unsigned char)w;
    }
    for (i = 0; i < 6; i++) mac[i] = BitRev(prom[i]);
    srReg = RegRd(R_SR);
    crStart = RegRd(R_CR);
}

static void ReadCpu(void)
{
    register unsigned long *a0 __asm__("a0") = (unsigned long *)block;
    register unsigned long d0 __asm__("d0");
    cacr = CR("0x0002");
    d0 = 5;                                                     /* DFC = supervisor data */
    __asm__ volatile(".word 0x4E7B\n\t.word 0x0001" : : "d"(d0));
    __asm__ volatile(".word 0xF568" : : "a"(a0) : "memory");    /* PTESTR (A0) */
    __asm__ volatile(".word 0x4E7A\n\t.word 0x0805" : "=d"(d0));
    mmusr = d0;
}

static int Which(Run *r, unsigned long p)
{
    if (p == r->flushed) return 1;
    if (p == r->cached) return 2;
    if (p == bufZ) return 3;
    return 0;
}

static void Fill(unsigned long p, unsigned char v)
{
    unsigned long i;
    for (i = 0; i < 2 * BUF_WORDS; i++) *(volatile unsigned char *)(p + i) = v;
}

static Boolean FrameMatches(unsigned long p)
{
    int i;
    for (i = 0; i < FRAME_LEN; i++)
        if (*(volatile unsigned char *)(p + i) != *(volatile unsigned char *)(txFrame + i)) return false;
    return true;
}

/* step 1: the layout - buffers, the frame, the descriptors; everything pushed to the SDRAM */
static void StepLayout(Run *r)
{
    int i;
    Fill(bufX, 0xAA); Fill(bufY, 0x55); Fill(bufZ, 0x33);
    for (i = 0; i < 6; i++) {
        *(volatile unsigned char *)(txFrame + i) = mac[i];
        *(volatile unsigned char *)(txFrame + 6 + i) = mac[i];
    }
    *(volatile unsigned char *)(txFrame + 12) = 0x08;
    *(volatile unsigned char *)(txFrame + 13) = 0x00;
    for (i = 14; i < FRAME_LEN; i++) *(volatile unsigned char *)(txFrame + i) = (unsigned char)(i - 14);
    /* RRA: entry 0 gets its pointer in the probe; entry 1 = Z */
    SetField(rra0, 0, 0); SetField(rra0, 1, 0); SetField(rra0, 2, BUF_WORDS); SetField(rra0, 3, 0);
    SetField(rra1, 0, (unsigned short)bufZ); SetField(rra1, 1, (unsigned short)(bufZ >> 16));
    SetField(rra1, 2, BUF_WORDS); SetField(rra1, 3, 0);
    /* RDA: status, count, ptr0, ptr1, seq, link, in_use; 0 -> 1 -> EOL */
    for (i = 0; i < 5; i++) { SetField(rda0, i, 0); SetField(rda1, i, 0); }
    SetField(rda0, 5, (unsigned short)rda1);                     /* the low 16 bits of the address (URDA holds the upper); no EOL: the chip moves on to 1 */
    SetField(rda0, 6, 1);
    SetField(rda1, 5, (unsigned short)rda0 | 1);                 /* EOL */
    SetField(rda1, 6, 1);
    /* TDA: status, config, pkt_size, frag_count, ptr0, ptr1, size, link */
    SetField(tda, 0, 0); SetField(tda, 1, 0); SetField(tda, 2, FRAME_LEN); SetField(tda, 3, 1);
    SetField(tda, 4, (unsigned short)txFrame); SetField(tda, 5, (unsigned short)(txFrame >> 16));
    SetField(tda, 6, FRAME_LEN);
    SetField(tda, 7, (unsigned short)tda | 1);                   /* EOL */
    /* CAM: entry 0 = our address (CAP0 = bytes 1:0 of the wire order), then the CE word */
    SetField(camd, 0, 0);
    SetField(camd, 1, (unsigned short)((mac[1] << 8) | mac[0]));
    SetField(camd, 2, (unsigned short)((mac[3] << 8) | mac[2]));
    SetField(camd, 3, (unsigned short)((mac[5] << 8) | mac[4]));
    SetField(camd, 4, 1);
    CPUSHA_DC();
}

/* step 2: reset, DCR (only writable in reset), the address registers, loopback */
static void StepRegisters(Run *r)
{
    RegWr(R_CR, CR_RST);
    RegWr(R_DCR, DCR_VALUE);
    r->dcr = RegRd(R_DCR);
    RegWr(R_CR, 0);                                              /* leaves reset, nothing else */
    RegWr(R_ISR, 0xFFFF);
    RegWr(R_URRA, (unsigned short)(desc >> 16));
    RegWr(R_RSA, (unsigned short)rra0);                         /* the chip's address = URRA:RSA, so the low 16 bits of the address, not an offset */
    RegWr(R_REA, (unsigned short)(rra0 + 2 * 4 * FW));
    RegWr(R_RRP, (unsigned short)rra0);
    RegWr(R_RWP, (unsigned short)(rra0 + 2 * 4 * FW));
    RegWr(R_EOBC, 0x02F8);
    RegWr(R_URDA, (unsigned short)(desc >> 16));
    RegWr(R_CRDA, (unsigned short)rda0);
    RegWr(R_UTDA, (unsigned short)(desc >> 16));
    RegWr(R_CTDA, (unsigned short)tda);
    RegWr(R_CDP, (unsigned short)camd);
    RegWr(R_CDC, 1);
    RegWr(R_TCR, 0);
    RegWr(R_IMR, 0);
    RegWr(R_RCR, RCR_VALUE);
}

/* step 3: load the CAM, read it back */
static void StepCam(Run *r)
{
    unsigned long t;
    RegWr(R_CR, CR_LCAM);
    r->lcdOk = WaitIsr(ISR_LCD, &t);
    RegWr(R_CEP, 0);
    r->cap0 = RegRd(R_CAP0); r->cap1 = RegRd(R_CAP1); r->cap2 = RegRd(R_CAP2);
    r->ce = RegRd(R_CE);
    RegWr(R_ISR, ISR_LCD);
    RegWr(R_CE, 1);
}

/* step 4: the probe - the SDRAM says flushed, the cache says cached; the chip reads the entry */
static void StepProbe(Run *r)
{
    unsigned long guard;
    SetField(rra0, 0, (unsigned short)r->flushed);
    SetField(rra0, 1, (unsigned short)(r->flushed >> 16));
    CPUSHA_DC();                                                 /* pushed AND invalidated: the SDRAM holds it */
    r->cpuAfterPush = ((unsigned long)GetField(rra0, 1) << 16) | GetField(rra0, 0);   /* the line back into the cache */
    SetField(rra0, 0, (unsigned short)r->cached);               /* a store HIT: dirty in the cache, not in the SDRAM */
    SetField(rra0, 1, (unsigned short)(r->cached >> 16));
    r->cpuSees = ((unsigned long)GetField(rra0, 1) << 16) | GetField(rra0, 0);
    RegWr(R_CR, CR_RRRA);
    for (guard = 0; guard < 200000UL && (RegRd(R_CR) & CR_RRRA); guard++)   /* no trap calls here */
        ;
    r->rrraOk = (RegRd(R_CR) & CR_RRRA) == 0;
    r->chipPtr = ((unsigned long)RegRd(R_CRBA1) << 16) | RegRd(R_CRBA0);
    r->chipWc  = ((unsigned long)RegRd(R_RBWC1) << 16) | RegRd(R_RBWC0);
    r->chipWhich = Which(r, r->chipPtr);
}

/* step 5: send - only when the chip holds one of our buffers (a stray pointer would be written to) */
static void StepSend(Run *r)
{
    r->txRun = r->rrraOk && r->chipWhich != 0;
    r->ticks = 0;
    if (r->txRun) {
        RegWr(R_CR, CR_RXEN);
        RegWr(R_CR, CR_TXP);
        WaitIsr(ISR_TXDN | ISR_PKTRX, &r->ticks);
    }
    r->isr = RegRd(R_ISR); r->rsc = RegRd(R_RSC); r->cr = RegRd(R_CR);
    r->tcr = RegRd(R_TCR); r->rcr = RegRd(R_RCR);
}

/* step 6: what the CPU sees now; the chip back into reset */
static void StepEvaluate(Run *r)
{
    int i;
    unsigned long p;
    CPUSHA_DC();
    r->frameIn = 0;
    if (FrameMatches(r->flushed)) r->frameIn = 1;
    else if (FrameMatches(r->cached)) r->frameIn = 2;
    else if (FrameMatches(bufZ)) r->frameIn = 3;
    p = r->frameIn == 1 ? r->flushed : r->frameIn == 2 ? r->cached : bufZ;
    for (i = 0; i < 4; i++) r->fcs[i] = *(volatile unsigned char *)(p + FRAME_LEN + i);
    for (i = 0; i < 8; i++) {
        r->head1[i] = *(volatile unsigned char *)(r->flushed + i);
        r->head2[i] = *(volatile unsigned char *)(r->cached + i);
    }
    r->tdaStat = GetField(tda, 0);
    r->rdStat  = GetField(rda0, 0);
    r->rdCount = GetField(rda0, 1);
    r->rdPtr   = ((unsigned long)GetField(rda0, 3) << 16) | GetField(rda0, 2);
    r->rdSeq   = GetField(rda0, 4);
    r->rdLink  = GetField(rda0, 5);
    r->rdInUse = GetField(rda0, 6);
    RegWr(R_ISR, 0xFFFF);
    RegWr(R_CR, CR_RST);
}

/* one round of the driver's self-test; 0 ok, 1 mismatch, 2 timeout */
static int RepRound(int round, int flen)
{
    unsigned long guard, ticks = 0;
    int i, wrong = 0, first = -1;
    Boolean got;
    Fill(bufX, 0xAA);
    SetField(rra0, 0, (unsigned short)bufX); SetField(rra0, 1, (unsigned short)(bufX >> 16));
    SetField(rra0, 2, BUF_WORDS); SetField(rra0, 3, 0);
    for (i = 0; i < 5; i++) { SetField(rda0, i, 0); SetField(rda1, i, 0); }
    SetField(rda0, 5, (unsigned short)rda1); SetField(rda0, 6, 1);
    SetField(rda1, 5, (unsigned short)rda0 | 1); SetField(rda1, 6, 1);
    SetField(tda, 0, 0); SetField(tda, 1, 0); SetField(tda, 2, flen); SetField(tda, 3, 1);
    SetField(tda, 4, (unsigned short)txFrame); SetField(tda, 5, (unsigned short)(txFrame >> 16));
    SetField(tda, 6, flen); SetField(tda, 7, (unsigned short)tda | 1);
    CPUSHA_DC();
    StepRegisters(&runs[0]);
    RegWr(R_CR, CR_LCAM);
    if (!WaitIsr(ISR_LCD, &ticks)) return 2;
    RegWr(R_ISR, 0xFFFF);
    RegWr(R_CR, CR_RRRA);
    for (guard = 0; guard < 200000UL && (RegRd(R_CR) & CR_RRRA); guard++) ;
    if (RegRd(R_CR) & CR_RRRA) return 2;
    RegWr(R_CR, CR_RXEN);
    RegWr(R_CR, CR_TXP);
    got = WaitIsr(ISR_TXDN | ISR_PKTRX, &ticks);
    if (ticks > repMaxTicks) repMaxTicks = ticks;
    repFirstIsr = RegRd(R_ISR);
    CPUSHA_DC();
    if (!got) { RegWr(R_CR, CR_RST); return 2; }
    for (i = 0; i < flen; i++)
        if (*(volatile unsigned char *)(bufX + i) != *(volatile unsigned char *)(txFrame + i)) {
            if (first < 0) { first = i; repFirstGot = *(volatile unsigned char *)(bufX + i); repFirstWant = *(volatile unsigned char *)(txFrame + i); }
            wrong++;
        }
    repFirstRdStat = GetField(rda0, 0); repFirstRdCount = GetField(rda0, 1); repFirstTdaStat = GetField(tda, 0);
    RegWr(R_ISR, 0xFFFF);
    RegWr(R_CR, CR_RST);
    if (wrong) { repFirstAt = first; repFirstWrong = wrong; return 1; }
    return 0;
}

static void DrvCopyData(unsigned char *dst, const unsigned char *src)   /* 83 bytes as $1239C6 does them */
{
    register const unsigned char *s __asm__("a0") = src;
    register unsigned char *d __asm__("a1") = dst;
    __asm__ volatile(
        "move.b (%0)+,(%1)+\n\tmove.b (%0)+,(%1)+\n\t"
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\t"
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\t"
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\t"
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\t"
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\t"
        "move.b (%0)+,(%1)+"
        : "+a"(s), "+a"(d) : : "memory");
}

static void DrvCopyHdr(unsigned char *dst, const unsigned char *src)    /* 14 bytes as $12399C does them */
{
    register const unsigned char *s __asm__("a0") = src;
    register unsigned char *d __asm__("a1") = dst;
    __asm__ volatile(
        "move.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.l (%0)+,(%1)+\n\tmove.w (%0)+,(%1)+"
        : "+a"(s), "+a"(d) : : "memory");
}

/* one driver-like round: 0 ok, 1 mismatch (still wrong after a CPUSHA: the SDRAM or the L2 hold it),
   3 mismatch cured by a CPUSHA (a stale line in the L1), 2 timeout */
static void Move16x5(unsigned char *dst, const unsigned char *src)      /* 80 bytes, both 16-aligned */
{
    register const unsigned char *s __asm__("a0") = src;
    register unsigned char *d __asm__("a1") = dst;
    __asm__ volatile(
        ".word 0xF620,0x9000\n\t.word 0xF620,0x9000\n\t.word 0xF620,0x9000\n\t.word 0xF620,0x9000\n\t.word 0xF620,0x9000"
        : "+a"(s), "+a"(d) : : "memory");                        /* move16 (a0)+,(a1)+ */
}

/* how: 0 = byte stores at f (0/2 mod 4 by the round); 1 = _BlockMove, 2 = _BlockMoveData from bmsrc + k
   into a 16-aligned data part; 3 = MOVE16 (k = 0) */
static int DrvRound(int round, int how, int k)
{
    unsigned char raw[DRV_LEN2 + 40];
    unsigned long f = (((unsigned long)raw + 3) & ~3UL) + ((round & 1) ? 2 : 0);
    unsigned long guard, ticks = 0;
    int i, wrong = 0, first = -1;
    unsigned short isr;
    Boolean got;
    if (how) f = (((unsigned long)raw + 15) & ~15UL) + 2;         /* the data part f + 14 on a 16-byte boundary */
    for (i = 0; i < 6; i++) {
        *(volatile unsigned char *)(f + i) = mac[i];
        *(volatile unsigned char *)(f + 6 + i) = mac[i];
    }
    *(volatile unsigned char *)(f + 12) = 0x80;
    *(volatile unsigned char *)(f + 13) = 0x9B;
    if (how == 0) {
        for (i = 14; i < DRV_LEN2; i++) *(volatile unsigned char *)(f + i) = (unsigned char)(i * 3 + round * 7);
    } else {
        unsigned long sb = (((unsigned long)bmsrc + 15) & ~15UL) + k;
        for (i = 0; i < DRV_LEN2 - 14; i++) *(volatile unsigned char *)(sb + i) = (unsigned char)((i + 14) * 3 + round * 7);
        for (i = 14; i < DRV_LEN2; i++) *(volatile unsigned char *)(f + i) = 0xEE;   /* the old contents */
        if (how == 1) BlockMove((Ptr)sb, (Ptr)(f + 14), DRV_LEN2 - 14);
        else if (how == 2) BlockMoveData((Ptr)sb, (Ptr)(f + 14), DRV_LEN2 - 14);
        else {
            Move16x5((unsigned char *)(f + 14), (const unsigned char *)sb);
            for (i = 80; i < DRV_LEN2 - 14; i++) *(volatile unsigned char *)(f + 14 + i) = *(volatile unsigned char *)(sb + i);
        }
    }
    Fill(bufX, 0x55);
    SetField(rra0, 0, (unsigned short)bufX); SetField(rra0, 1, (unsigned short)(bufX >> 16));
    SetField(rra0, 2, BUF_WORDS); SetField(rra0, 3, 0);
    for (i = 0; i < 5; i++) { SetField(rda0, i, 0); SetField(rda1, i, 0); }
    SetField(rda0, 5, (unsigned short)rda1); SetField(rda0, 6, 1);
    SetField(rda1, 5, (unsigned short)rda0 | 1); SetField(rda1, 6, 1);
    SetField(tda, 0, 0); SetField(tda, 1, 0); SetField(tda, 2, DRV_LEN2); SetField(tda, 3, 1);
    SetField(tda, 4, (unsigned short)f); SetField(tda, 5, (unsigned short)(f >> 16));
    SetField(tda, 6, DRV_LEN2); SetField(tda, 7, (unsigned short)tda | 1);
    /* no CPUSHA anywhere in this round */
    StepRegisters(&runs[0]);
    RegWr(R_CR, CR_LCAM);
    if (!WaitIsr(ISR_LCD, &ticks)) return 2;
    RegWr(R_ISR, 0xFFFF);
    RegWr(R_CR, CR_RRRA);
    for (guard = 0; guard < 200000UL && (RegRd(R_CR) & CR_RRRA); guard++) ;
    if (RegRd(R_CR) & CR_RRRA) return 2;
    RegWr(R_CR, CR_RXEN);
    RegWr(R_CR, CR_TXP);
    got = WaitIsr(ISR_TXDN | ISR_PKTRX, &ticks);
    isr = RegRd(R_ISR);
    if (!got) { RegWr(R_CR, CR_RST); if (drvFirstRound < 0) drvFirstIsr = isr; return 2; }
    for (i = 0; i < DRV_LEN2; i++)
        if (*(volatile unsigned char *)(bufX + i) != *(volatile unsigned char *)(f + i)) {
            if (first < 0) { first = i; drvFirstGot = *(volatile unsigned char *)(bufX + i); drvFirstWant = *(volatile unsigned char *)(f + i); }
            wrong++;
        }
    if (how == 0) {   /* sonic-copy: the driver's copy of the echo into a stack buffer of the frame's alignment */
        unsigned char rraw[DRV_LEN2 + 32];
        unsigned long rb = (((unsigned long)rraw + 3) & ~3UL) + ((round & 1) ? 2 : 0) + 16;   /* the data part, = f mod 4 */
        int shift = round & 1, w1 = 0, w2 = 0, f1 = -1;
        for (i = 0; i < DRV_LEN2 + 16; i++) *(volatile unsigned char *)(rb - 16 + i) = 0xEE;
        DrvCopyHdr((unsigned char *)(rb - 14), (const unsigned char *)bufX);
        DrvCopyData((unsigned char *)rb, (const unsigned char *)(bufX + 14));
        for (i = 0; i < 14; i++)
            if (*(volatile unsigned char *)(rb - 14 + i) != *(volatile unsigned char *)(bufX + i)) w1++;
        for (i = 0; i < DRV_LEN2 - 14; i++)
            if (*(volatile unsigned char *)(rb + i) != *(volatile unsigned char *)(bufX + 14 + i)) {
                if (f1 < 0) { f1 = i; if (cpFirstRound < 0) { cpFirstGot = *(volatile unsigned char *)(rb + i); cpFirstWant = *(volatile unsigned char *)(bufX + 14 + i); } }
                w2++;
            }
        if (w1) cpHdrWrong[shift]++;
        if (w2) cpWrong[shift]++;
        if ((w1 || w2) && cpFirstRound < 0) { cpFirstRound = round; cpFirstAt = f1; cpFirstShift = shift; cpFirstN = w2; cpFirstDst = rb; }
    }
    {
        int kk = 0;
        if (wrong) {
            CPUSHA_DC();                                         /* the L1 pushed and invalidated: still wrong? */
            kk = 1;
            for (i = 0; i < DRV_LEN2; i++)
                if (*(volatile unsigned char *)(bufX + i) != *(volatile unsigned char *)(f + i)) break;
            if (i == DRV_LEN2) kk = 3;
        }
        RegWr(R_ISR, 0xFFFF);
        RegWr(R_CR, CR_RST);
        if (how == 0) {
            if (kk && drvFirstRound < 0) {                       /* the first failure's details */
                drvFirstAt = first; drvFirstWrong = wrong; drvFirstAlign = (int)(f & 3); drvFirstFrame = f;
                drvFirstIsr = isr; drvFirstRdStat = GetField(rda0, 0); drvFirstRdCount = GetField(rda0, 1);
            }
        } else if (kk && bmFirstRound < 0) {
            bmFirstRound = round; bmFirstAt = first; bmFirstHow = how; bmFirstK = k; bmFirstN = wrong;
            bmFirstGot = *(volatile unsigned char *)(bufX + first); bmFirstWant = *(volatile unsigned char *)(f + first);
        }
        return kk;
    }
}

static unsigned long Micros(void)
{
    register unsigned long lo __asm__("d0");
    register unsigned long hi __asm__("a0");
    __asm__ volatile(".word 0xA193" : "=d"(lo), "=a"(hi) : : "d1", "d2", "a1", "memory", "cc");   /* _Microseconds */
    (void)hi;
    return lo;
}

/* _Open / _Close through the trap, the parameter block in a0; shift = 2 extra bytes on the stack */
static short TrapOpen(ParamBlockRec *pb, int shift)
{
    register ParamBlockRec *a0 __asm__("a0") = pb;
    register short d0 __asm__("d0");
    if (shift)
        __asm__ volatile("subq.l #2,%%sp\n\t.word 0xA000\n\taddq.l #2,%%sp" : "=d"(d0) : "a"(a0) : "d1", "d2", "a1", "memory", "cc");
    else
        __asm__ volatile(".word 0xA000" : "=d"(d0) : "a"(a0) : "d1", "d2", "a1", "memory", "cc");
    return d0;
}

static short TrapClose(ParamBlockRec *pb)
{
    register ParamBlockRec *a0 __asm__("a0") = pb;
    register short d0 __asm__("d0");
    __asm__ volatile(".word 0xA001" : "=d"(d0) : "a"(a0) : "d1", "d2", "a1", "memory", "cc");
    return d0;
}

static void ScanDeadFrame(unsigned long sp)
{
    unsigned long p, lo = sp - 32768UL;
    int i, n;
    for (p = sp - 2; p > lo; p -= 2) {
        const unsigned char *h = (const unsigned char *)p;
        for (i = 0; i < 6; i++) if (h[i] != mac[i] || h[6 + i] != mac[i]) break;
        if (i < 6 || h[12] != 0x80 || h[13] != 0x9B) continue;
        {
            unsigned long a6 = p + 0x21C;
            const unsigned char *sent = (const unsigned char *)(a6 - 0x20E);
            const unsigned char *got  = (const unsigned char *)(a6 - 0x100);
            deadFound = 1; deadA6 = a6; deadDiff = 0; deadFirst = -1; n = 0;
            deadSentOk = 1;
            for (i = 0; i < 83; i++) if (sent[i] != (unsigned char)drvText[i]) deadSentOk = 0;
            for (i = 0; i < 83; i++)
                if (got[i] != sent[i]) {
                    if (deadFirst < 0) { deadFirst = i; deadSent = sent[i]; deadGot = got[i]; }
                    if (n < 8) deadOffs[n++] = (unsigned char)i;
                    deadDiff++;
                }
            deadRdResult = *(short *)(a6 - 0x26A + 0x10);
            deadRdCount  = *(short *)(a6 - 0x26A + 0x24);
            deadWrResult = *(short *)(a6 - 0x2B8 + 0x10);
            return;
        }
    }
}

/* one open of the ROM driver: 0 ok (and closed again), 1 the open failed */
static int OpenRound(int round)
{
    ParamBlockRec pb;
    unsigned long t0, dt;
    short err;
    int shift = round & 1;
    memset(&pb, 0, sizeof pb);
    pb.ioParam.ioNamePtr = (StringPtr)"\p.ENET";
    pb.ioParam.ioPermssn = 0;
    t0 = Micros();
    err = TrapOpen(&pb, shift);
    dt = Micros() - t0;
    openLastErr = err;
    if (err == 0) {
        if (dt < openMinUs) openMinUs = dt;
        if (dt > openMaxUs) openMaxUs = dt;
        TrapClose(&pb);
        openOkA[shift]++;
        return 0;
    }
    if (dt < openFailMinUs) openFailMinUs = dt;
    if (dt > openFailMaxUs) openFailMaxUs = dt;
    if (!deadFound && dt > 300) ScanDeadFrame((unsigned long)&pb);   /* a real self-test ran (not the torn-down driver's instant -23) */
    openFailA[shift]++;
    if (openFirstRound < 0) { openFirstRound = round; openFirstErr = err; openFirstShift = shift; }
    return 1;
}

static void RunStep(Run *r, int step)
{
    switch (step) {
        case 1: StepLayout(r); break;
        case 2: StepRegisters(r); break;
        case 3: StepCam(r); break;
        case 4: StepProbe(r); break;
        case 5: StepSend(r); break;
        case 6: StepEvaluate(r); break;
    }
}

/* ---------------------------------------------------------------- the window */
static void P(const char *s)
{
    DrawText((Ptr)s, 0, (short)strlen(s));
}

static void PH(unsigned long v, int digits)
{
    static const char hex[] = "0123456789ABCDEF";
    char s[9];
    int i;
    for (i = 0; i < digits; i++) s[digits - 1 - i] = hex[(v >> (4 * i)) & 15];
    s[digits] = 0;
    DrawText((Ptr)s, 0, (short)digits);
}

static void PN(long v)
{
    Str255 s;
    NumToString(v, s);
    DrawString(s);
}

static void PBytes(const unsigned char *b, int n)
{
    int i;
    for (i = 0; i < n; i++) { PH(b[i], 2); if (i < n - 1) P(" "); }
}

static void DrawRun(int n, short y)
{
    Run *r = &runs[n];
    const char **nm = bufName[n];
    const char *fl = n == 0 ? "X" : "Y", *ca = n == 0 ? "Y" : "X";
    MoveTo(16, y); P("Run "); PN(n + 1); P(": SDRAM copy says "); P(fl); P(", cache says "); P(ca);
    if (r->step == 0) { P(" ..."); return; }
    if (r->step >= 2) {
        MoveTo(24, y + 14); P("DCR $"); PH(r->dcr, 4);
        if (r->step >= 3) {
            P("  LCAM "); P(r->lcdOk ? "LCD ok" : "LCD TIMEOUT");
            P("  CAM0 "); PH(r->cap0, 4); P(" "); PH(r->cap1, 4); P(" "); PH(r->cap2, 4);
            P("  CE $"); PH(r->ce, 4);
        }
    }
    if (r->step >= 4) {
        MoveTo(24, y + 28); P("CPU reads entry: after push $"); PH(r->cpuAfterPush, 8); P(" = "); P(nm[Which(r, r->cpuAfterPush)]);
        P(", after overwrite $"); PH(r->cpuSees, 8); P(" = "); P(nm[Which(r, r->cpuSees)]);
        MoveTo(24, y + 42); P("RRRA "); P(r->rrraOk ? "ok" : "TIMEOUT");
        P("  chip read ptr $"); PH(r->chipPtr, 8); P(" wc $"); PH(r->chipWc, 8);
        P(" = "); P(nm[r->chipWhich]);
        if (r->chipWhich == 1) P(" (SDRAM copy)"); else if (r->chipWhich == 2) P(" (cache copy)");
    }
    if (r->step >= 5) {
        MoveTo(24, y + 56);
        if (!r->txRun) P("TXP skipped (no buffer of ours)  ISR $");
        else { P("TXP: TXDN "); P((r->isr & ISR_TXDN) ? "ok" : "NO"); P(" PKTRX "); P((r->isr & ISR_PKTRX) ? "ok" : "NO");
               P(" "); PN((long)r->ticks); P(" ticks  ISR $"); }
        PH(r->isr, 4); P("  RSC $"); PH(r->rsc, 4); P("  CR $"); PH(r->cr, 4);
        P(" TCR $"); PH(r->tcr, 4); P(" RCR $"); PH(r->rcr, 4);
    }
    if (r->step >= 6) {
        MoveTo(24, y + 70); P("TDA status $"); PH(r->tdaStat, 4); P("  RDA0 status $"); PH(r->rdStat, 4);
        P(" count "); PN(r->rdCount); P(" ptr $"); PH(r->rdPtr, 8); P(" seq $"); PH(r->rdSeq, 4);
        P(" in_use $"); PH(r->rdInUse, 4);
        MoveTo(24, y + 84); P(fl); P(": "); PBytes(r->head1, 8); P("   "); P(ca); P(": "); PBytes(r->head2, 8);
        if (r->frameIn) { P("   FCS "); PBytes(r->fcs, 4); }
        MoveTo(24, y + 98); P("frame in "); P(nm[r->frameIn]);
        if (r->frameIn) P(" (120 bytes match)");
        MoveTo(24, y + 112); P("verdict: ");
        if (r->chipWhich == 1) P("the chip read the SDRAM copy - DMA does NOT see the data cache");
        else if (r->chipWhich == 2) P("the chip read the cache's copy - DMA coherent with the data cache");
        else P("the chip read neither pointer - no verdict");
    }
}

static void DrawWindow(void)
{
    static const char *modes[] = { "write-through", "copyback", "not cached (serialized)", "not cached" };
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); P("MegaMac SONIC Test - loopback and DMA cache coherency");
    TextFont(4); TextSize(9);    /* Monaco */
    if (!is32) {
        MoveTo(16, 38); P("32-Bit Addressing is off (Memory control panel) - the chip is out of reach, nothing run.");
    } else if (block == NULL) {
        MoveTo(16, 38); P("NewPtrSysClear failed - nothing run.");
    } else {
        int i;
        MoveTo(16, 38); P("MAC ");
        for (i = 0; i < 6; i++) { PH(mac[i], 2); if (i < 5) P(":"); }
        P("  PROM "); PBytes(prom, 8); P("  SR $"); PH(srReg, 4); P("  CR at start $"); PH(crStart, 4);
        if (!(crStart & CR_RST)) P(" (driver active!)");
        MoveTo(16, 52); P("CACR $"); PH(cacr, 8); P(" (data cache "); P((cacr & 0x80000000UL) ? "on" : "OFF");
        P(")  block page: ");
        P((mmusr & 2) ? "transparent" : (mmusr & 1) ? modes[(mmusr >> 5) & 3] : "not resident");
        P(" (MMUSR $"); PH(mmusr, 8); P(")");
        MoveTo(16, 66); P("X $"); PH(bufX, 8); P("  Y $"); PH(bufY, 8); P("  Z $"); PH(bufZ, 8);
        P("  desc $"); PH(desc, 8); P("  frame $"); PH(txFrame, 8); P("  fields "); P(FIELD_LONG ? "32-bit" : "16-bit");
        for (i = 0; i < runsDone; i++) DrawRun(i, 94 + 140 * i);
    }
    if (is32 && block != NULL) {
        TextFont(4); TextSize(9);
        MoveTo(16, 380); P("Self-test x"); PN(REP_N); P(" (83/120 bytes): done "); PN(repDone); P("  ok "); PN(repOk);
        P("  mismatch "); PN(repMismatch); P("  timeout "); PN(repTimeout); P("  max "); PN((long)repMaxTicks); P(" ticks");
        if (repFirstRound >= 0) {
            MoveTo(16, 392); P("first failure: round "); PN(repFirstRound + 1); P(repFirstKind == 1 ? " mismatch" : " TIMEOUT");
            P(", len "); PN(repFirstLen); P(", ISR $"); PH(repFirstIsr, 4);
            if (repFirstKind == 1) { P(": byte "); PN(repFirstAt); P(" got $"); PH(repFirstGot, 2); P(" want $"); PH(repFirstWant, 2);
                                     P(", "); PN(repFirstWrong); P(" wrong"); }
            P("  RDA status $"); PH(repFirstRdStat, 4); P(" count "); PN(repFirstRdCount); P("  TDA status $"); PH(repFirstTdaStat, 4);
        }
    }
    if (is32 && block != NULL) {
        TextFont(4); TextSize(9);
        MoveTo(16, 408); P("Driver-like x"); PN(DRV_N); P(" (97 bytes on the stack at 0/2 mod 4, fresh data, no flush): done "); PN(drvDone);
        P("  ok "); PN(drvOk); P("  wrong "); PN(drvMismatch); P("  stale L1 "); PN(drvStale); P("  timeout "); PN(drvTimeout);
        if (drvFirstRound >= 0) {
            MoveTo(16, 420); P("first failure: round "); PN(drvFirstRound + 1);
            P(drvFirstKind == 2 ? " TIMEOUT" : drvFirstKind == 3 ? " stale L1 (a CPUSHA cured it)" : " WRONG (still after a CPUSHA)");
            P(", frame $"); PH(drvFirstFrame, 8); P(" (mod 4 = "); PN(drvFirstAlign); P("), ISR $"); PH(drvFirstIsr, 4);
            if (drvFirstKind != 2) { P(": byte "); PN(drvFirstAt); P(" got $"); PH(drvFirstGot, 2); P(" want $"); PH(drvFirstWant, 2);
                                     P(", "); PN(drvFirstWrong); P(" wrong"); }
            P("  RDA status $"); PH(drvFirstRdStat, 4); P(" count "); PN(drvFirstRdCount);
        }
    }
    if (is32 && block != NULL) {
        TextFont(4); TextSize(9);
        MoveTo(16, 432); P("Driver's copy of the echo ($1239C6: move.l runs, the destination 0/2 mod 4): wrong data at 0: ");
        PN(cpWrong[0]); P("  at 2: "); PN(cpWrong[1]); P("   wrong header at 0: "); PN(cpHdrWrong[0]); P("  at 2: "); PN(cpHdrWrong[1]);
        if (cpFirstRound >= 0) {
            MoveTo(16, 444); P("first: round "); PN(cpFirstRound + 1); P(" dst $"); PH(cpFirstDst, 8); P(" (mod 4 = "); PN(cpFirstShift * 2);
            P("): byte "); PN(cpFirstAt); P(" got $"); PH(cpFirstGot, 2); P(" want $"); PH(cpFirstWant, 2); P(", "); PN(cpFirstN); P(" wrong of 83");
        }
        MoveTo(16, 456); P("Frame written by BlockMove (source k off the 16-aligned data, bit k = echo wrong): $"); PH(bmWrong, 4);
        P("  BlockMoveData: $"); PH(bmdWrong, 4); P("  MOVE16: "); PN(m16Wrong); P("/"); PN(m16Done); P(" wrong  timeouts "); PN(bmTimeout); P("  done "); PN(bmDone);
        if (bmFirstRound >= 0) {
            MoveTo(16, 468); P("first: "); P(bmFirstHow == 1 ? "BlockMove" : bmFirstHow == 2 ? "BlockMoveData" : "MOVE16"); P(" k="); PN(bmFirstK);
            P(": byte "); PN(bmFirstAt); P(" got $"); PH(bmFirstGot, 2); P(" want $"); PH(bmFirstWant, 2); P(", "); PN(bmFirstN); P(" wrong of 97");
        }
        MoveTo(16, 484); P("ROM driver _Open x"); PN(OPEN_N); P(" (.ENET's own self-test, the stack shifted by 2 on odd rounds): done "); PN(openDone);
        P("  ok "); PN(openOk); P("  failed "); PN(openFail);
        P("  by shift 0: "); PN(openOkA[0]); P("/"); PN(openFailA[0]); P("  shift 2: "); PN(openOkA[1]); P("/"); PN(openFailA[1]);
        MoveTo(16, 496);
        if (openOk) { P("ok opens "); PN((long)(openMinUs / 1000)); P(".."); PN((long)(openMaxUs / 1000)); P(" ms"); }
        if (openFail) { P("  failed opens "); PN((long)(openFailMinUs / 1000)); P(".."); PN((long)(openFailMaxUs / 1000)); P(" ms, first: round ");
                        PN(openFirstRound + 1); P(" err "); PN(openFirstErr); P(" shift "); PN(openFirstShift * 2); P("  last err "); PN(openLastErr); }
        if (!openOk && !openFail) P(crStart & CR_RST ? "(not run)" : "(.ENET is open: set AppleTalk inactive in the Chooser, then run again)");
        MoveTo(16, 508);
        if (deadFound) {
            P("dead frame a6 $"); PH(deadA6, 8); P(": read ioResult "); PN(deadRdResult); P(" actCount "); PN(deadRdCount);
            P("  write ioResult "); PN(deadWrResult); P("  sent = the driver's text: "); P(deadSentOk ? "yes" : "NO");
            P("  echo vs sent: "); PN(deadDiff); P(" differ");
            if (deadDiff) { int i; P(", first "); PN(deadFirst); P(" sent $"); PH(deadSent, 2); P(" got $"); PH(deadGot, 2); P(" at");
                            for (i = 0; i < 8 && i < deadDiff; i++) { P(" "); PN(deadOffs[i]); } }
        } else if (openFail) P("(no dead frame found below the stack)");
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 528); P("Click or press a key to quit.");
}

static void Layout(void)
{
    unsigned long p = ((unsigned long)block + 15) & ~15UL;
    desc = p + DESC_OFF;
    if (((desc + DESC_AREA - 1) & 0xFFFF0000UL) != (desc & 0xFFFF0000UL))
        desc += DESC_AREA;                                     /* the area would cross a 64 KB segment: the next one */
    rra0 = desc + RRA_OFF; rra1 = rra0 + 4 * FW;
    rda0 = desc + RDA0_OFF; rda1 = desc + RDA1_OFF;
    tda  = desc + TDA_OFF;
    camd = desc + CAM_OFF;
    txFrame = desc + FRAME_OFF;
    bufX = p + BUF_X_OFF; bufY = p + BUF_Y_OFF; bufZ = p + BUF_Z_OFF;
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    int n, step;

    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();

    is32 = (Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)) != 0;
    if (is32) {
        block = NewPtrSysClear(BLOCK_SIZE + 2 * DESC_AREA + 16);
        if (block != NULL) {
            Layout();
            ReadChip();
            ReadCpu();
        }
    }
    SetRect(&r, 20, 40, 20 + 780, 40 + 542);
    win = NewWindow(NULL, &r, "\pSONIC Test", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();

    if (is32 && block != NULL) {
        for (n = 0; n < 2; n++) {
            Run *run = &runs[n];
            run->flushed = n == 0 ? bufX : bufY;
            run->cached  = n == 0 ? bufY : bufX;
            runsDone = n + 1;
            DrawWindow();
            for (step = 1; step <= 6; step++) {
                Progress(0x10 * (n + 1) + step);
                RunStep(run, step);
                run->step = step;
                DrawWindow();
            }
        }
        RegWr(R_CR, CR_RST);
        for (n = 0; n < REP_N; n++) {                        /* sonic-rep: the self-test, again and again */
            int flen = (n & 1) ? FRAME_LEN : DRV_LEN, k;
            Progress(0x80 + n);
            k = RepRound(n, flen);
            repDone++;
            if (k == 0) repOk++; else if (k == 1) repMismatch++; else repTimeout++;
            if (k != 0 && repFirstRound < 0) { repFirstRound = n; repFirstKind = k; repFirstLen = flen; }
            if ((n & 7) == 7 || n == REP_N - 1) DrawWindow();
        }
        RegWr(R_CR, CR_RST);
        for (n = 0; n < DRV_N; n++) {                        /* sonic-drv: the driver's own layout */
            int k;
            Progress(0xC0 + n);
            k = DrvRound(n, 0, 0);
            drvDone++;
            if (k == 0) drvOk++; else if (k == 1) drvMismatch++; else if (k == 3) drvStale++; else drvTimeout++;
            if (k != 0 && drvFirstRound < 0) { drvFirstRound = n; drvFirstKind = k; }
            if ((n & 7) == 7 || n == DRV_N - 1) DrawWindow();
        }
        RegWr(R_CR, CR_RST);
        for (n = 0; n < BM_N; n++) {                             /* sonic-bm: the frame written by BlockMove / MOVE16 */
            int how = n < 16 ? 1 : n < 32 ? 2 : 3, kk = n & 15, r;
            if (how == 3) kk = 0;
            Progress(0xA0 + n);
            r = DrvRound(100 + n, how, kk);
            bmDone++;
            if (r == 2) bmTimeout++;
            else if (r) { if (how == 1) bmWrong |= 1 << kk; else if (how == 2) bmdWrong |= 1 << kk; else m16Wrong++; }
            if (how == 3) m16Done++;
            if ((n & 7) == 7 || n == BM_N - 1) DrawWindow();
        }
        RegWr(R_CR, CR_RST);
        if (crStart & CR_RST) {                                  /* sonic-open: only with the driver closed */
            for (n = 0; n < OPEN_N; n++) {
                Progress(0xE0 + (n & 0x1F));
                if (OpenRound(n) == 0) openOk++; else openFail++;
                openDone++;
                if ((n & 3) == 3 || n == OPEN_N - 1) DrawWindow();
            }
        }
        Progress(0xFF);
    }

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
