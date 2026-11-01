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
} Ctx;

/* initialised data, not bss: the block lives inside the code resource (system heap, locked) */
static Ctx acc = { QD_MAGIC, 1, 1, 0, NULL, NULL, 0, 0, 0, 0, {0}, {0} };

enum { W_NOTCOLOR, W_NOTSCREEN, W_DEPTH, W_VERB, W_MODE, W_PATTERN, W_REGION, W_RECORD, W_EMPTY, W_MASK, W_SRC, W_SIZE, W_BIG, W_OFF };

#define rgnRect(h) ((**(h)).rgnSize == 10)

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
    const unsigned char *pb;
    int solid, i, why = -1;

    acc.rectCalls++;
    acc.verbs[(unsigned char)verb & 7]++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (!acc.enabled) why = W_OFF;
    else if (!PortColor(gp)) why = W_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &scr)) why = W_NOTSCREEN;
    else if (port->picSave != NULL || port->rgnSave != NULL || port->polySave != NULL) why = W_RECORD;
    else if (verb != paint && verb != erase && verb != fill) why = W_VERB;
    else if (verb == paint && (port->pnMode != patCopy || port->pnVis < 0)) why = W_MODE;
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = W_REGION;
    if (why >= 0) { acc.why[why]++; acc.oldRect(verb, r); return; }

    pp = (verb == paint) ? port->pnPixPat : (verb == erase) ? port->bkPixPat : port->fillPixPat;
    if (pp == NULL || (**pp).patType != 0) { acc.why[W_PATTERN]++; acc.oldRect(verb, r); return; }
    pb = (const unsigned char *)&(**pp).pat1Data;
    solid = 1;
    for (i = 0; i < 8; i++) if (pb[i] != 0x00 && pb[i] != 0xFF) solid = 0;
    for (i = 1; i < 8; i++) if (pb[i] != pb[0]) solid = 0;
    if (!solid) { acc.why[W_PATTERN]++; acc.oldRect(verb, r); return; }
    pix = pb[0] ? (unsigned long)port->fgColor : (unsigned long)port->bkColor;

    d = *r;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &scr.bounds, &d)) { acc.why[W_EMPTY]++; acc.rectDone++; return; }
    if (d.right - d.left > 4000) { acc.why[W_BIG]++; acc.oldRect(verb, r); return; }

    pat = (scr.bpp == 1) ? ((pix & 0xFF) << 24) : ((pix & 0xFFFF) << 16);
    dst = scr.off + (unsigned long)(d.top - scr.bounds.top) * scr.rowBytes
          + (unsigned long)(d.left - scr.bounds.left) * scr.bpp;
    BltFill(dst, scr.rowBytes, (unsigned short)((d.right - d.left) * scr.bpp), (unsigned short)(d.bottom - d.top), pat, scr.bpp);
    BltWait();
    FlushBy(acc.flushSel - 1);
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
    if (dof > so)
        BltCopy(so + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                dof + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h);
    else
        BltCopy(so, ss.rowBytes, dof, ds.rowBytes, (unsigned short)w, (unsigned short)h);
    BltWait();
    FlushBy(acc.flushSel - 1);
    acc.bitsDone++;
}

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

extern char _rsrc_start[];     /* the start of the code resource (Elf2Mac's flat linker script) */

void _start(void)
{
    Handle h;
    long resp;
    RETRO68_RELOCATE();
    /* keep the code: detach the resource from the file and lock it in the system heap */
    h = RecoverHandle((Ptr)_rsrc_start);
    if (h != NULL) { DetachResource(h); HLock(h); }
    if (Button()) return;                                  /* the escape hatch */
    if (!((Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)))) return;
    if (!BltPresent()) return;
    acc.flushSel = DetectFlush();
    if (acc.flushSel == 0) return;              /* no candidate both fresh and safe */
    acc.oldRect = (StdRectProc)GetToolTrap(_StdRect);
    acc.oldBits = (StdBitsProc)GetToolTrap(_StdBits);
    SetToolTrap(_StdRect, (void *)PatchRect);
    SetToolTrap(_StdBits, (void *)PatchBits);
    NewGestalt(QD_GESTALT, (SelectorFunctionUPP)GestaltQD);
}
