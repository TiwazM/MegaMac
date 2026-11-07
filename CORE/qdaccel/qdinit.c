/*
 * MegaMac: QDAccel INIT (M6.1, 2026-11-01) - QuickDraw's rectangle fills and
 * screen-to-screen copies on the blitter, installed at boot.
 *
 * Why an extension: under the Process Manager a trap patch made by a running application
 * is private to that application (the dispatch table is swapped per process - QDAccel the
 * application accelerated exactly itself, 2026-11-01). An INIT patches the table before
 * the Process Manager exists, so every program draws through it.
 *
 * Built with Retro68 as a flat code resource (`-Wl,--mac-flat`, qdinit.r wraps it as
 * 'INIT' 128, sysheap + locked): the entry stub at offset 0 is position independent and
 * `RETRO68_RELOCATE()` fixes the rest up at its load address, after which globals are plain
 * absolute addresses in the system heap - usable from any process, no A5. The code stays
 * resident as the detached, locked resource handle.
 *
 * What it takes over and what it sends to the ROM's procedure: see the application's header
 * (qdaccel.c, now the monitor): solid paint/erase/fill rectangles in colour ports on the
 * 8/16-bit screen with rectangular clip and visible regions, and srcCopy CopyBits between
 * two places of the screen at the same depth; after a blit the data cache is flushed
 * (_HWPriv 2 = FlushDataCache, found at install the way BlitTest finds it).
 *
 * M6.3 (2026-11-07): dithered and colour patterns too, at the _BitBlt hook (PatFill below).
 *
 * Gestalt 'MMqd' answers the address of the state block (counters, the reasons, the
 * `enabled` switch the monitor flips, so a benchmark can run with and without the blitter
 * without a reboot). Escape hatch: the mouse button held while the extension loads skips
 * the installation.
 */
#include <Multiverse.h>
#include <Retro68Runtime.h>
#include "blit.h"

typedef pascal void (*StdRectProc)(GrafVerb verb, const Rect *r);
typedef pascal void (*StdBitsProc)(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask);

/* boot diagnostics (2026-11-01): three 16-bit writes into blitter registers no blit is using
   (SRC hi/lo, BG hi) - the trace ring's filter on the blitter window records them with the PC */
#define MARK(tag, val) do { unsigned long _v = (unsigned long)(val); \
    BLT_REG(BLT_SRC_HI) = (unsigned short)(tag); BLT_REG(BLT_SRC_LO) = (unsigned short)(_v >> 16); \
    BLT_REG(BLT_BG_HI) = (unsigned short)(_v & 0xFFFF); } while (0)

#define QD_MAGIC  0x4D4D7164UL   /* 'MMqd' */
#define QD_GESTALT 0x4D4D7164UL

typedef struct Ctx {
    unsigned long magic;
    long          version;
    long          enabled;         /* 0 = everything to the ROM (the monitor's switch) */
    long          flushSel;        /* 1 + the flush candidate (0 _FlushCodeCache, 2/1 _HWPriv selectors); 0 = none */
    StdRectProc   oldRect;
    StdBitsProc   oldBits;
    unsigned long rectCalls, rectDone, bitsCalls, bitsDone;
    unsigned long why[16];         /* why a call went to the ROM (W_*) */
    unsigned long verbs[8];        /* StdRect calls by verb */
    unsigned long smp[3][32];      /* the last pattern refused for paint / erase / fill on a rect of
                                      QDBench's size, COPIED here (the serial RAM reader stops at 32 MB,
                                      application heaps sit above): [0] the handle, [1..6] the PixPat
                                      record (24 bytes), [7..22] the expanded data's first 64 bytes,
                                      [23..31] the expanded PixMap's first 36 bytes */
    unsigned long starts, exitWhy; /* _start entries; where the last one ended (X_*) */
    unsigned long logN;            /* blits done, the log holds the last 16: kind, dst, w:h, src/pattern */
    unsigned long log[16][4];
    /* M6.2: the _BitBlt hook (QuickDraw's one blit routine for rectangular cases, entered
       after clipping and pattern expansion): the ROM's routine, calls, fills and copies
       done, the reasons the rest went to the ROM (B_*) */
    unsigned long oldBitBlt, bbCalls, bbFill, bbCopy, bbWhy[8];
    /* M6.3: pattern fills - rows done as strided fills (bbPatFill: fills whose rows repeat
       within four bytes) or as copies from the pattern rows laid out behind the screen
       (bbPatCopy); the scratch cache: the expansion it holds, its size, its row stride, where */
    unsigned long bbPatFill, bbPatCopy, bbWhy2[4];
    unsigned long pcN, pcRow, pcWb, pcScr;
    unsigned char pc[512];
    /* the pattern locals of the ROM's frame (-152..-117, 9 longs) and the expansion's first
       64 bytes of the last pattern fill refused (psm[0]) and the last one done (psm[1]) */
    unsigned long psm[2][25];
} Ctx;

enum { X_BUTTON = 1, X_NOT32, X_NOBLITTER, X_NOFLUSH, X_INSTALLED };

#define LOGOP(kind, dst, w, h, x) do { unsigned long *_l = acc.log[acc.logN & 15]; \
    _l[0] = (kind); _l[1] = (dst); _l[2] = ((unsigned long)(unsigned short)(w) << 16) | (unsigned short)(h); _l[3] = (x); acc.logN++; } while (0)

/* initialised data, not bss: the block lives inside the code resource (system heap, locked) */
Ctx acc = { QD_MAGIC, 2, 1, 0, NULL, NULL, 0, 0, 0, 0, {0}, {0}, {{0}}, 0, 0, 0, {{0}}, 0, 0, 0, 0, {0},
                   0, 0, {0}, 0, 0, 0, 0, {0}, {{0}} };

enum { W_NOTCOLOR, W_NOTSCREEN, W_DEPTH, W_VERB, W_MODE, W_PATTERN, W_REGION, W_RECORD, W_EMPTY, W_MASK, W_SRC, W_SIZE, W_BIG, W_OFF };

#define rgnRect(h) ((h) != NULL && *(h) != NULL && (**(h)).rgnSize == 10)   /* a port without a region reads through 0 otherwise (review 2026-11-07) */

typedef struct Scr { unsigned long off; short rowBytes; short bpp; Rect bounds; } Scr;

static int PixScreen(const PixMap *pm, Scr *s)
{
    unsigned long base;
    if (pm == NULL) return 0;
    base = (unsigned long)pm->baseAddr;
    if (base < VRAM_BASE || base >= VRAM_BASE + VRAM_SIZE) return 0;
    if ((pm->rowBytes & 0x8000) == 0) return 0;
    s->off = base - VRAM_BASE;
    s->rowBytes = pm->rowBytes & 0x3FFF;
    if (pm->pixelSize == 8) s->bpp = 1;
    else if (pm->pixelSize == 16) s->bpp = 2;
    else return 0;
    s->bounds = pm->bounds;
    return 1;
}

/* A pattern that is one pixel value: a type 0 PixPat whose 1-bit pattern (patData; the
   8-byte pat1Data is NOT it in System 7.5's records - it read AA55AA55 for black, white and
   gray alike, 2026-11-02) is all 1 bits (the port's foreground pixel) or all 0 bits (the
   background pixel). The port's fgColor/bkColor are current at every call. QuickDraw's own
   expansion (patXData) is NOT used: it is redone only when QuickDraw itself draws, so after a
   colour change it still holds the previous colour - the Menu Manager's title highlight came
   out white with the text invisible on the build that read it (2026-11-02 00:50). Returns the
   pixel value for bpp 1 (8-bit index) or 2 (16-bit word); dithers and colour patterns go to
   the ROM until the _BitBlt hook (M6.2), where the ROM hands over the fresh expansion. */
static int SolidPat(PixPatHandle pp, CGrafPtr port, int bpp, unsigned long *pix)
{
    const unsigned char *xd;
    int i;
    (void)bpp;
    if (pp == NULL || *pp == NULL || (**pp).patType != 0) return 0;
    if ((**pp).patData == NULL || *(**pp).patData == NULL || GetHandleSize((**pp).patData) < 8) return 0;
    xd = (const unsigned char *)*(**pp).patData;
    for (i = 1; i < 8; i++) if (xd[i] != xd[0]) return 0;
    if (xd[0] == 0x00) { *pix = (unsigned long)port->bkColor; return 1; }
    if (xd[0] == 0xFF) { *pix = (unsigned long)port->fgColor; return 1; }
    return 0;
}

static void CopyLongs(unsigned long *dst, const void *src, int n)
{
    const unsigned char *b = (const unsigned char *)src;
    int i;
    for (i = 0; i < n; i++, b += 4)
        dst[i] = ((unsigned long)b[0] << 24) | ((unsigned long)b[1] << 16) | ((unsigned long)b[2] << 8) | b[3];
}

static void PatSample(unsigned char verb, PixPatHandle pp, CGrafPtr port, const Rect *r)
{
    unsigned long *m;
    short w = r->right - r->left, h = r->bottom - r->top;
    (void)port;
    if (w < 350 || w > 450 || h < 250 || h > 350) return;          /* QDBench's 400x300 only */
    m = acc.smp[(verb == paint) ? 0 : (verb == erase) ? 1 : 2];
    m[0] = (unsigned long)pp;
    if (pp == NULL || *pp == NULL) { m[1] = 0; return; }
    CopyLongs(m + 1, *pp, 6);
    if ((**pp).patXData != NULL && *(**pp).patXData != NULL && GetHandleSize((**pp).patXData) >= 64) CopyLongs(m + 7, *(**pp).patXData, 16);
    if ((**pp).patXMap != NULL && *(**pp).patXMap != NULL && GetHandleSize((**pp).patXMap) >= 36) CopyLongs(m + 23, *(**pp).patXMap, 9);
}

/* The cursor's VBL task draws and saves-under at any moment; QuickDraw's own drawing shields
   it for the rectangle first (the ROM's StdRect does, the extension bypasses that): without
   it the task saved the pixels under the pointer while a fill was half done and restored that
   stale patch later - black blocks along the menu where the pointer had passed, a white notch
   in a title highlight (2026-11-02 00:55, the ring showed every fill right). Balanced by a
   ShowCursor after the blit. The rect is in the port's local coordinates; ShieldCursor takes
   it in global ones: offset by the PixMap's bounds. */
static void ShieldRect(const Rect *r, const Scr *s)
{
    Rect g = *r;
    Point o;
    OffsetRect(&g, -s->bounds.left, -s->bounds.top);
    o.h = 0; o.v = 0;
    ShieldCursor(&g, o);
}

static int PortColor(GrafPtr p) { return (((CGrafPtr)p)->portVersion & 0xC000) == 0xC000; }

/* ---------------------------------------------------------------------------- StdRect */
pascal void PatchRect(GrafVerb verb, const Rect *r)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr scr;
    PixPatHandle pp;
    Rect d;
    unsigned long pix, pat, dst;
    int why = -1;

    acc.rectCalls++;
    acc.verbs[(unsigned char)verb & 7]++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (acc.rectCalls <= 6) { MARK(0xA000 + acc.rectCalls, gp); MARK(0xA100 + acc.rectCalls, acc.oldRect); }
    if (!acc.enabled) why = W_OFF;
    else if (!PortColor(gp)) why = W_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &scr)) why = W_NOTSCREEN;
    else if (port->picSave != NULL || port->rgnSave != NULL || port->polySave != NULL) why = W_RECORD;
    else if (verb != paint && verb != erase && verb != fill) why = W_VERB;
    else if (verb == paint && (port->pnMode != patCopy || port->pnVis < 0)) why = W_MODE;
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = W_REGION;
    if (why >= 0) { acc.why[why]++; acc.oldRect(verb, r); return; }

    pp = (verb == paint) ? port->pnPixPat : (verb == erase) ? port->bkPixPat : port->fillPixPat;
    if (!SolidPat(pp, port, scr.bpp, &pix)) { acc.why[W_PATTERN]++; PatSample((unsigned char)verb, pp, port, r); acc.oldRect(verb, r); return; }

    d = *r;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &scr.bounds, &d)) { acc.why[W_EMPTY]++; acc.rectDone++; return; }
    if (d.right - d.left > 4000) { acc.why[W_BIG]++; acc.oldRect(verb, r); return; }

    pat = (scr.bpp == 1) ? ((pix & 0xFF) << 24) : ((pix & 0xFFFF) << 16);
    dst = scr.off + (unsigned long)(d.top - scr.bounds.top) * scr.rowBytes
          + (unsigned long)(d.left - scr.bounds.left) * scr.bpp;
    LOGOP(1, dst, (d.right - d.left) * scr.bpp, d.bottom - d.top, pat);
    ShieldRect(&d, &scr);
    BltFill(dst, scr.rowBytes, (unsigned short)((d.right - d.left) * scr.bpp), (unsigned short)(d.bottom - d.top), pat, scr.bpp);
    BltWait();
    FlushBy(acc.flushSel - 1);
    ShowCursor();
    acc.rectDone++;
}

/* ---------------------------------------------------------------------------- StdBits */
pascal void PatchBits(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr ds, ss;
    Rect d, s;
    unsigned long so, dof;
    short h, w;
    int why = -1;

    acc.bitsCalls++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (!acc.enabled) why = W_OFF;
    else if (mask != NULL) why = W_MASK;
    else if (mode != srcCopy) why = W_MODE;
    else if (!PortColor(gp)) why = W_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &ds)) why = W_NOTSCREEN;
    else if (port->picSave != NULL) why = W_RECORD;
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = W_REGION;
    else {
        const PixMap *sp = NULL;
        if ((src->rowBytes & 0xC000) == 0xC000) { PixMapHandle hh = (PixMapHandle)src->baseAddr; if (hh != NULL) sp = *hh; }
        else if (src->rowBytes & 0x8000) sp = (const PixMap *)src;
        if (sp == NULL || !PixScreen(sp, &ss)) why = W_SRC;
        else if (ss.bpp != ds.bpp) why = W_DEPTH;
        else if (srcR->right - srcR->left != dstR->right - dstR->left ||
                 srcR->bottom - srcR->top != dstR->bottom - dstR->top) why = W_SIZE;
    }
    if (why >= 0) { acc.why[why]++; acc.oldBits(src, srcR, dstR, mode, mask); return; }

    d = *dstR;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &ds.bounds, &d)) { acc.why[W_EMPTY]++; acc.bitsDone++; return; }
    s.left = srcR->left + (d.left - dstR->left);   s.top = srcR->top + (d.top - dstR->top);
    s.right = s.left + (d.right - d.left);          s.bottom = s.top + (d.bottom - d.top);
    if (s.left < ss.bounds.left || s.top < ss.bounds.top || s.right > ss.bounds.right || s.bottom > ss.bounds.bottom) {
        acc.why[W_SRC]++; acc.oldBits(src, srcR, dstR, mode, mask); return;
    }
    w = (short)((d.right - d.left) * ds.bpp);
    h = (short)(d.bottom - d.top);
    if (w > 8000 || w <= 0 || h <= 0) { acc.why[W_BIG]++; acc.oldBits(src, srcR, dstR, mode, mask); return; }
    so = ss.off + (unsigned long)(s.top - ss.bounds.top) * ss.rowBytes + (unsigned long)(s.left - ss.bounds.left) * ss.bpp;
    dof = ds.off + (unsigned long)(d.top - ds.bounds.top) * ds.rowBytes + (unsigned long)(d.left - ds.bounds.left) * ds.bpp;
    LOGOP(2, dof, w, h, so);
    ShieldRect(&d, &ds);
    ShieldRect(&s, &ss);
    if (dof > so)
        BltCopy(so + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                dof + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h);
    else
        BltCopy(so, ss.rowBytes, dof, ds.rowBytes, (unsigned short)w, (unsigned short)h);
    BltWait();
    FlushBy(acc.flushSel - 1);
    ShowCursor();
    ShowCursor();
    acc.bitsDone++;
}


/* ------------------------------------------------------------ the _BitBlt hook (M6.2) */
/* QuickDraw draws every rectangular fill and copy through one internal routine, _BitBlt
   ($AB00, toolbox trap $300), AFTER it has clipped the rectangle to the port's regions and
   expanded the pattern at the destination's depth. The ROM enters it with the drawing
   routine's frame in A6 (the equates of Apple's QuickDraw sources: RECTFLAG EQU -2, VERT,
   RGNBUFFER ... MINRECT at -116, the pattern locals from -136 on; the hook as Romain Dolbeau's
   NuBusFPGA INIT does it, whose header transcribes those equates), A2 = the source rect, A3 =
   the destination rect, A4 = the source PixMap, A5 = the destination PixMap. The cursor is
   already shielded by the caller. The wrapper keeps every register but A0 and hands the
   frame and the four pointers to BitBltC, which returns 0 when it did the work or the ROM's
   routine to jump to with everything as it was. */
#define FR_W(fp, off)   (*(short *)((char *)(fp) + (off)))
#define FR_L(fp, off)   (*(long *)((char *)(fp) + (off)))
#define FR_MINRECT      (-116)    /* Rect: the destination rect clipped, in the destination PixMap's coordinates */
#define FR_DSTSHIFT     (-118)    /* word: log2 of the destination's bits per pixel */
#define FR_EXPAT        (-136)    /* long: the expanded pattern, 8 rows of PATROW bytes */
#define FR_PATVMASK     (-138)    /* word: bytes of the expansion - 1 */
#define FR_PATROW       (-142)    /* word: bytes per expanded row (0: one longword) */
#define FR_LOCMODE      (-152)    /* word: the transfer mode (0 srcCopy, 8 patCopy, ...) */
#define FR_SRCSHIFT     (-450)    /* word: log2 of the source's bits per pixel */
#define FR_INVERTFLAG   (-456)    /* long: the not- modes */

enum { B_OFF, B_INVERT, B_MODE, B_DST, B_DEPTH, B_PATTERN, B_SRC, B_SIZE };
enum { P_SHAPE, P_STRIDE, P_ROOM, P_WIDTH };   /* bbWhy2: why a pattern fill went to the ROM */

/* ---------------------------------------------------------- pattern fills (M6.3, 2026-11-07) */
/* The ROM's expansion (EXPAT): `rows` rows of `prow` bytes, a row = the pattern's pixels at
   the screen's depth, repeating every prow bytes; the ROM takes row (y & (rows - 1)) for the
   device row y and starts it at byte (x * bpp) & (prow - 1) of the device row - the pattern is
   aligned to the PixMap's origin, so the desktop is seamless across windows. The blitter has
   no pattern-row fill (its fill pattern is ONE pixel, cycled by BPP bytes), so a pattern fill
   is `rows` commands, one per pattern row, each a strided fill over every rows-th line:
   - a row that repeats within 4 bytes (gray, ltGray, dkGray at 8 bit; gray at 16 bit) is a
     fill with BPP told as 4: the engine then cycles all four pattern bytes, byte 0 at the
     fill's first byte, whatever the alignment (rtg_blitter.vhd `pnext`);
   - any other expansion (period-8 rows, colour desktop patterns) is written once, each row
     repeated across the width plus one period, into a scratch area of the VRAM behind the
     screen (the cache `pc*`: the same expansion and width skip the writes), and each pattern
     row is a copy from there with a source stride of 0.
   The destination stride rows*rowBytes must fit the blitter's signed 16-bit stride. */
static int PatFill(const Scr *ds, const Rect *mr, const unsigned char *xp, int n, int prow, int *why)
{
    int rows, i, j, k, w, dbx, top, bot, y, cnt, fits = 1;
    unsigned long dst, stride, pat, wb, need, scr, end;

    if (prow < 4 || (prow & (prow - 1)) != 0 || n < prow || (n & (prow - 1)) != 0) { *why = P_SHAPE; return 0; }
    rows = n / prow;
    if ((rows & (rows - 1)) != 0 || rows > 64) { *why = P_SHAPE; return 0; }
    stride = (unsigned long)rows * ds->rowBytes;
    if (stride > 32767) { *why = P_STRIDE; return 0; }
    w = (mr->right - mr->left) * ds->bpp;
    dbx = (mr->left - ds->bounds.left) * ds->bpp;
    top = mr->top - ds->bounds.top;
    bot = mr->bottom - ds->bounds.top;

    for (i = 0; i < rows && fits; i++)
        for (j = 4; j < prow; j++) if (xp[i * prow + j] != xp[i * prow + (j & 3)]) { fits = 0; break; }

    if (!fits) {                                    /* the scratch rows behind the screen */
        wb = ((unsigned long)w + prow + 15) & ~15UL;
        end = ds->off + (unsigned long)ds->rowBytes * (ds->bounds.bottom - ds->bounds.top);
        if (acc.pcN == (unsigned long)n && acc.pcRow == (unsigned long)prow && acc.pcWb >= wb && acc.pcScr >= end) {
            for (k = 0; k < n; k++) if (acc.pc[k] != xp[k]) break;
            if (k == n) { wb = acc.pcWb; scr = acc.pcScr; goto cached; }
        }
        need = (unsigned long)rows * wb;
        if (w > 8000) { *why = P_WIDTH; return 0; }
        if (need > 0x1F0000UL || 0x1F0000UL - need < end) { *why = P_ROOM; return 0; }   /* $1F0000: BlitTest's scratch line */
        scr = (0x1F0000UL - need) & ~15UL;
        for (i = 0; i < rows; i++) {
            volatile unsigned long *vp = (volatile unsigned long *)(VRAM_BASE + scr + (unsigned long)i * wb);
            const unsigned char *row = xp + i * prow;
            for (j = 0; j < (int)wb; j += 4)
                *vp++ = ((unsigned long)row[j & (prow - 1)] << 24) | ((unsigned long)row[(j + 1) & (prow - 1)] << 16) |
                        ((unsigned long)row[(j + 2) & (prow - 1)] << 8) | row[(j + 3) & (prow - 1)];
        }
        for (k = 0; k < n; k++) acc.pc[k] = xp[k];
        acc.pcN = (unsigned long)n; acc.pcRow = (unsigned long)prow; acc.pcWb = wb; acc.pcScr = scr;
    cached: ;
    }

    for (i = 0; i < rows; i++) {
        y = top + ((i - top) & (rows - 1));         /* the first line of the rect with this pattern row */
        if (y >= bot) continue;
        cnt = (bot - y + rows - 1) / rows;
        dst = ds->off + (unsigned long)y * ds->rowBytes + (unsigned long)dbx;
        if (fits) {
            const unsigned char *row = xp + i * prow;
            pat = ((unsigned long)row[dbx & (prow - 1)] << 24) | ((unsigned long)row[(dbx + 1) & (prow - 1)] << 16) |
                  ((unsigned long)row[(dbx + 2) & (prow - 1)] << 8) | row[(dbx + 3) & (prow - 1)];
            BltFill(dst, (short)stride, (unsigned short)w, (unsigned short)cnt, pat, 4);
        } else
            BltCopy(scr + (unsigned long)i * wb + (unsigned long)(dbx & (prow - 1)), 0, dst, (short)stride,
                    (unsigned short)w, (unsigned short)cnt);
    }
    LOGOP(fits ? 5 : 6, ds->off + (unsigned long)top * ds->rowBytes + dbx, w, bot - top, ((unsigned long)rows << 16) | prow);
    if (fits) acc.bbPatFill++; else acc.bbPatCopy++;
    return 1;
}

unsigned long BitBltC(void *fp, const Rect *srcR, const Rect *dstR, const PixMap *sp, const PixMap *dp)
{
    Scr ds, ss;
    Rect mr;
    short mode, dshift, w, h, st, sl;
    int i, n = 0, why = -1, prow = 0, solid = 1, pwhy = 0;
    unsigned long pix = 0, pat = 0, dst, src;
    const unsigned char *xp = NULL;

    acc.bbCalls++;
    mode = FR_W(fp, FR_LOCMODE);
    dshift = FR_W(fp, FR_DSTSHIFT);
    mr = *(const Rect *)((const char *)fp + FR_MINRECT);
    if (!acc.enabled) why = B_OFF;
    else if (FR_L(fp, FR_INVERTFLAG) != 0) why = B_INVERT;
    else if (mode != 0 && mode != 8) why = B_MODE;
    else if (!PixScreen(dp, &ds)) why = B_DST;
    else if ((dshift == 3 ? 1 : dshift == 4 ? 2 : 0) != ds.bpp) why = B_DEPTH;
    else if (mr.right <= mr.left || mr.bottom <= mr.top || mr.right - mr.left > 4000) why = B_SIZE;
    if (why < 0 && mode == 8) {                          /* a fill: one pixel value in the expansion? */
        xp = (const unsigned char *)FR_L(fp, FR_EXPAT);
        prow = FR_W(fp, FR_PATROW);
        n = FR_W(fp, FR_PATVMASK) + 1;
        if (prow == 0) { prow = 4; if (n < 4) n = 4; }   /* PATROW 0 = "one longword per row": the rows repeat within 4 bytes (gray, ltGray, dkGray at 8 bit); PatCheck confirmed it 2026-11-07 */
        if (xp == NULL || (unsigned long)xp < 0x1000UL || (unsigned long)xp + n > *(unsigned long *)0x108 /* MemTop */ ||
            n < ds.bpp || n > 512) why = B_PATTERN;
        else {
            for (i = 0; i < n; i++) if (xp[i] != xp[i % ds.bpp]) { solid = 0; break; }
            if (solid) { pix = (ds.bpp == 1) ? xp[0] : (((unsigned long)xp[0] << 8) | xp[1]);
                         pat = (ds.bpp == 1) ? (pix << 24) : (pix << 16); }
        }
    }
    if (why < 0 && mode == 0) {                          /* a copy: screen to screen, same depth */
        if (!PixScreen(sp, &ss)) why = B_SRC;
        else if (FR_W(fp, FR_SRCSHIFT) != dshift || ss.bpp != ds.bpp) why = B_DEPTH;
    }
    if (why >= 0) { acc.bbWhy[why]++; return acc.oldBitBlt; }

    w = (short)((mr.right - mr.left) * ds.bpp);
    h = (short)(mr.bottom - mr.top);
    dst = ds.off + (unsigned long)(mr.top - ds.bounds.top) * ds.rowBytes + (unsigned long)(mr.left - ds.bounds.left) * ds.bpp;
    if (mode == 8 && !solid) {
        int ok = PatFill(&ds, &mr, xp, n, prow, &pwhy);
        CopyLongs(acc.psm[ok], (const char *)fp - 152, 9);
        CopyLongs(acc.psm[ok] + 9, xp, n >= 64 ? 16 : (n + 3) / 4);   /* never past the expansion (review 2026-11-07) */
        if (!ok) { acc.bbWhy[B_PATTERN]++; acc.bbWhy2[pwhy & 3]++; return acc.oldBitBlt; }
    } else if (mode == 8) {
        LOGOP(3, dst, w, h, pat);
        BltFill(dst, ds.rowBytes, (unsigned short)w, (unsigned short)h, pat, ds.bpp);
        acc.bbFill++;
    } else {
        st = (short)(mr.top + (srcR->top - dstR->top));   /* the source rect, clipped like the destination */
        sl = (short)(mr.left + (srcR->left - dstR->left));
        if (sl < ss.bounds.left || st < ss.bounds.top || sl + (mr.right - mr.left) > ss.bounds.right || st + h > ss.bounds.bottom) {
            acc.bbWhy[B_SRC]++; return acc.oldBitBlt;
        }
        src = ss.off + (unsigned long)(st - ss.bounds.top) * ss.rowBytes + (unsigned long)(sl - ss.bounds.left) * ss.bpp;
        LOGOP(4, dst, w, h, src);
        if (dst > src)
            BltCopy(src + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                    dst + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h);
        else
            BltCopy(src, ss.rowBytes, dst, ds.rowBytes, (unsigned short)w, (unsigned short)h);
        acc.bbCopy++;
    }
    BltWait();
    FlushBy(acc.flushSel - 1);
    return 0;
}

/* The hook's own stack (2026-11-07): QuickDraw enters _BitBlt at its deepest point, and Disk Copy
   6 runs its image work in Thread Manager threads with small stacks - with the INIT the mount
   bombed with a bus error (type 1), with the switch off too, so the hook's mere presence on the
   stack path was enough. Now the C code runs on a private 8 KB stack in this block (the system
   heap, locked): the entry saves the caller's SP, switches, and restores it on the way out. One
   level only: a nested call (an interrupt handler drawing while the hook runs, the ROM's
   procedure called from PatchRect on the private stack entering BitBltHook again) sees `nest`
   set and runs on the current stack. Interrupt frames land on whatever stack is current, so the
   private one has headroom for them. */
unsigned long pstack[2048] = { 0, 0, 1, 0 }; /* 8 KB, grows down from pstack + 2048; initialised data, not
                                               BSS (a flat resource has none): [0] = nest, [1] = the
                                               caller's SP, [2] nonzero so that the array is data,
                                               [3] = StkLowPt while the sniffer is off */

/* the trap's entry: registers kept (A0 is scratch), the frame and the four pointers to C */
__asm__(
    "    .text\n"
    "    .globl BitBltHook\n"
    "BitBltHook:\n"
    "    tst.l acc+8\n"                    /* switched off: straight to the ROM, no stack used */
    "    bne.s 0f\n"
    "    movea.l acc+788,%a0\n"
    "    jmp (%a0)\n"
    "0:  tst.l pstack\n"
    "    bne.s 2f\n"                       /* nested: on the current stack */
    "    move.l #1,pstack\n"
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    move.l 0x110,pstack+12\n"         /* the stack sniffer (StkLowPt, a VBL task: SysError 28 when SP is below */
    "    clr.l 0x110\n"                    /* the application heap) is off while we are on the private stack (2026-11-07) */
    "    movem.l %d0-%d7/%a1-%a6,-(%sp)\n"
    "    move.l %a5,-(%sp)\n"
    "    move.l %a4,-(%sp)\n"
    "    move.l %a3,-(%sp)\n"
    "    move.l %a2,-(%sp)\n"
    "    move.l %a6,-(%sp)\n"
    "    jsr BitBltC\n"
    "    lea (20,%sp),%sp\n"
    "    movea.l %d0,%a0\n"
    "    movem.l (%sp)+,%d0-%d7/%a1-%a6\n"
    "    move.l pstack+12,0x110\n"
    "    movea.l pstack+4,%sp\n"
    "    clr.l pstack\n"
    "    tst.l %a0\n"
    "    beq.s 1f\n"
    "    jmp (%a0)\n"
    "1:  rts\n"
    "2:  movem.l %d0-%d7/%a1-%a6,-(%sp)\n"
    "    move.l %a5,-(%sp)\n"
    "    move.l %a4,-(%sp)\n"
    "    move.l %a3,-(%sp)\n"
    "    move.l %a2,-(%sp)\n"
    "    move.l %a6,-(%sp)\n"
    "    jsr BitBltC\n"
    "    lea (20,%sp),%sp\n"
    "    movea.l %d0,%a0\n"
    "    movem.l (%sp)+,%d0-%d7/%a1-%a6\n"
    "    tst.l %a0\n"
    "    beq.s 1b\n"
    "    jmp (%a0)\n");
extern void BitBltHook(void);

/* the StdRect / StdBits entries (Pascal: the arguments on the caller's stack, popped by the
   callee): with the switch off straight to the ROM's procedures; else the arguments are copied
   onto the private stack, the C procedure called there (it pops its copy), and the caller's
   arguments are removed on the way back. Nested: on the current stack. */
__asm__(
    "    .text\n"
    "    .globl RectEntry\n"
    "RectEntry:\n"
    "    tst.l acc+8\n"
    "    bne.s 0f\n"
    "    movea.l acc+16,%a0\n"
    "    jmp (%a0)\n"
    "0:  tst.l pstack\n"
    "    bne PATCHRECT\n"
    "    move.l #1,pstack\n"
    "    movea.l %sp,%a0\n"               /* a0 = caller's SP: (a0) return, 4(a0) r, 8(a0) verb */
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    move.l 0x110,pstack+12\n"         /* the stack sniffer (StkLowPt, a VBL task: SysError 28 when SP is below */
    "    clr.l 0x110\n"                    /* the application heap) is off while we are on the private stack (2026-11-07) */
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    jsr PATCHRECT\n"
    "    move.l pstack+12,0x110\n"
    "    movea.l pstack+4,%sp\n"
    "    clr.l pstack\n"
    "    movea.l (%sp)+,%a0\n"
    "    addq.l #6,%sp\n"
    "    jmp (%a0)\n"
    "    .globl BitsEntry\n"
    "BitsEntry:\n"
    "    tst.l acc+8\n"
    "    bne.s 0f\n"
    "    movea.l acc+20,%a0\n"
    "    jmp (%a0)\n"
    "0:  tst.l pstack\n"
    "    bne PATCHBITS\n"
    "    move.l #1,pstack\n"
    "    movea.l %sp,%a0\n"               /* (a0) return, 4 mask, 8 mode, 10 dstR, 14 srcR, 18 src */
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    move.l 0x110,pstack+12\n"         /* the stack sniffer (StkLowPt, a VBL task: SysError 28 when SP is below */
    "    clr.l 0x110\n"                    /* the application heap) is off while we are on the private stack (2026-11-07) */
    "    move.l 18(%a0),-(%sp)\n"
    "    move.l 14(%a0),-(%sp)\n"
    "    move.l 10(%a0),-(%sp)\n"
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    jsr PATCHBITS\n"
    "    move.l pstack+12,0x110\n"
    "    movea.l pstack+4,%sp\n"
    "    clr.l pstack\n"
    "    movea.l (%sp)+,%a0\n"
    "    lea 18(%sp),%sp\n"
    "    jmp (%a0)\n");
extern void RectEntry(void);
extern void BitsEntry(void);

/* ------------------------------------------------------------------- the installation */
static void SetToolTrap(unsigned short trap, void *addr)
{
    __asm__ volatile("move.l %0,%%a0\n\tmove.w %1,%%d0\n\t.word 0xA647"
                     : : "g"(addr), "g"((unsigned short)(trap & 0x3FF)) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
}
static void *GetToolTrap(unsigned short trap)
{
    void *a;
    __asm__ volatile("move.w %1,%%d0\n\t.word 0xA746\n\tmove.l %%a0,%0"
                     : "=g"(a) : "g"((unsigned short)(trap & 0x3FF)) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return a;
}

/* _NewGestalt ($A3AD): Retro68's Multiverse headers inline NewGestalt as $A1AD, which is
   plain Gestalt - the extension then asked for its own selector instead of registering it and
   got gestaltUndefSelectorErr back (trace markers, 2026-11-01 23:15) */
static short NewGestaltSel(unsigned long sel, void *proc)
{
    register unsigned long d0 __asm__("d0") = sel;
    register void *a0 __asm__("a0") = proc;
    __asm__ volatile(".word 0xA3AD" : "+d"(d0), "+a"(a0) : : "d1", "d2", "a1", "cc", "memory");
    return (short)d0;
}

static long DetectFlush(void)
{
    /* on the stack, NOT a zero-initialised static: a flat code resource's BSS has no home
       of its own, and the first extension build wrote this probe into low memory - straight
       into the exception vectors - and died at the next trap (trace ring, 2026-11-01 22:41) */
    unsigned long ramProbe[8];
    long cands[3] = { 0, 2, 1 };
    int i;
    for (i = 0; i < 3; i++)
        if (FlushCheck(cands[i], 0x1F0000UL, ramProbe) == 1) return cands[i] + 1;   /* stored +1: 0 = none */
    return 0;
}

pascal OSErr GestaltQD(OSType selector, long *response)
{
    (void)selector;
    *response = (long)&acc;
    return noErr;
}

static const unsigned long iconBits[32] = {
    0x00000000UL,
    0x3FFFFFFCUL,
    0x40000002UL,
    0x4F3C0002UL,
    0x50A20002UL,
    0x50A20002UL,
    0x50A203F2UL,
    0x52A207E2UL,
    0x4F3C0FC2UL,
    0x42001F82UL,
    0x40003F02UL,
    0x40007E02UL,
    0x4000FC02UL,
    0x4001F802UL,
    0x4003F002UL,
    0x4007E002UL,
    0x400FC002UL,
    0x401F8002UL,
    0x403F0002UL,
    0x407E0002UL,
    0x40FC0002UL,
    0x41F80002UL,
    0x43F00002UL,
    0x47E03902UL,
    0x4FC02502UL,
    0x5F802502UL,
    0x40003902UL,
    0x40002102UL,
    0x40002102UL,
    0x40000002UL,
    0x3FFFFFFCUL,
    0x00000000UL
};

/* the icon parade (ShowINIT's convention): low memory $92C holds the next x, $92E its check
   (x XOR $1021); the icon goes at the bottom left of the main screen, 40 pixels a slot.
   Drawn through the Window Manager port, which exists at extension time. */
static void ShowIcon(void)
{
    short *px = (short *)0x92C, *pchk = (short *)0x92E;
    short x = (*pchk == (short)(*px ^ 0x1021)) ? *px : 8;
    GrafPtr wm, save;
    GDHandle gd = GetMainDevice();
    BitMap bm;
    Rect src, dst;
    if (gd == NULL) return;
    GetPort(&save);
    GetWMgrPort(&wm);
    SetPort(wm);
    bm.baseAddr = (Ptr)iconBits;
    bm.rowBytes = 4;
    SetRect(&bm.bounds, 0, 0, 32, 32);
    src = bm.bounds;
    SetRect(&dst, x, (**gd).gdRect.bottom - 40, x + 32, (**gd).gdRect.bottom - 8);
    CopyBits(&bm, &wm->portBits, &src, &dst, srcCopy, NULL);
    SetPort(save);
    *px = x + 40;
    *pchk = (short)(*px ^ 0x1021);
}

extern char _rsrc_start[];     /* the start of the code resource (Elf2Mac's flat linker script) */

void _start(void)
{
    Handle h;
    long resp;
    RETRO68_RELOCATE();
    acc.starts++;
    /* keep the code: detach the resource from the file and lock it in the system heap */
    h = RecoverHandle((Ptr)_rsrc_start);
    MARK(0x0001, _rsrc_start);
    MARK(0x0002, h);
    MARK(0x0003, &acc);
    MARK(0x0004, acc.magic);
    if (h != NULL) { DetachResource(h); HLock(h); }
    if (Button()) { acc.exitWhy = X_BUTTON; return; }       /* the escape hatch */
    if (!((Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)))) { acc.exitWhy = X_NOT32; return; }
    if (!BltPresent()) { acc.exitWhy = X_NOBLITTER; return; }
    acc.flushSel = DetectFlush();
    if (acc.flushSel == 0) { acc.exitWhy = X_NOFLUSH; return; }   /* no candidate both fresh and safe */
    MARK(0x0005, acc.flushSel);
    acc.oldRect = (StdRectProc)GetToolTrap(_StdRect);
    acc.oldBits = (StdBitsProc)GetToolTrap(_StdBits);
    MARK(0x0006, acc.oldRect);
    MARK(0x0007, acc.oldBits);
    MARK(0x0008, PatchRect);
    SetToolTrap(_StdRect, (void *)RectEntry);
    SetToolTrap(_StdBits, (void *)BitsEntry);
    acc.oldBitBlt = (unsigned long)GetToolTrap(0x0300);          /* _BitBlt $AB00 */
    SetToolTrap(0x0300, (void *)BitBltHook);
    MARK(0x0009, GetToolTrap(_StdRect));
    MARK(0x000A, NewGestaltSel(QD_GESTALT, (void *)GestaltQD));
    resp = 0;
    MARK(0x000B, Gestalt(QD_GESTALT, &resp));
    MARK(0x000C, resp);
    ShowIcon();
    MARK(0x000D, 0);
    acc.exitWhy = X_INSTALLED;
}
