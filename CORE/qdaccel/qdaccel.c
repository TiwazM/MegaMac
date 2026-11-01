/*
 * MegaMac: QDAccel (M6.1, 2026-11-01) - QuickDraw's rectangle fills and screen-to-screen
 * copies on the blitter.
 *
 * QuickDraw reaches its bottleneck procedures through the trap table when a port's
 * grafProcs is nil (every ordinary port): _StdRect $A8A0 (verb, rect) and _StdBits $A8EB
 * (CopyBits' worker). This application patches both (NSetTrapAddress) and stays running,
 * faceless but for its window, in the Startup Items folder for instance. The patches run
 * in EVERY application's context (A5 is theirs), so they use no globals: a 16-byte
 * trampoline in the system heap hands the C function a context block as its last Pascal
 * argument (move.l (sp)+,a1; pea ctx; move.l a1,-(sp); jmp patch), the function pops it
 * with the others.
 *
 * Taken over (increment 1): a paint, erase or fill of a rectangle in a colour port whose
 * pixel map is the screen (baseAddr in the VRAM window) at 8 or 16 bits a pixel, with an
 * old-style SOLID pattern (the blitter's fill is one pixel repeated: the dither patterns
 * wait for the pattern-row table, M6.5), pen mode patCopy, the clip and visible regions
 * rectangular (rgnSize 10), no picture, region or polygon being recorded; and a CopyBits
 * in srcCopy mode without a mask whose source and destination are both the screen at the
 * same depth and of the same size (ScrollRect, a window drag). Everything else goes to the
 * ROM's procedure, so nothing is lost when the case is not ours.
 *
 * After a blit the 68040's data cache is flushed (it holds the screen's lines write-through;
 * the blitter wrote behind them): _HWPriv selector 2 (FlushDataCache), checked at start the
 * way BlitTest does - no flush that works, no patch.
 */
#include <Multiverse.h>
#include "blit.h"

typedef pascal void (*StdRectProc)(GrafVerb verb, const Rect *r);
typedef pascal void (*StdBitsProc)(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask);

typedef struct Ctx {
    StdRectProc   oldRect;
    StdBitsProc   oldBits;
    long          flushSel;        /* the HWPriv selector that flushes the data cache */
    unsigned long rectCalls, rectDone, bitsCalls, bitsDone;
    unsigned long why[16];         /* why a call went to the ROM (see W_*) */
} Ctx;

enum { W_NOTCOLOR, W_NOTSCREEN, W_DEPTH, W_VERB, W_MODE, W_PATTERN, W_REGION, W_RECORD, W_EMPTY, W_MASK, W_SRC, W_SIZE, W_BIG };

#define rgnRect(h) ((**(h)).rgnSize == 10)

/* ------------------------------------------------------------ the screen of a pixel map */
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
pascal void PatchRect(GrafVerb verb, const Rect *r, Ctx *ctx)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr scr;
    PixPatHandle pp;
    Rect d;
    unsigned long pix, pat, dst;
    const unsigned char *pb;
    int solid, i, why = -1;

    ctx->rectCalls++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (!PortColor(gp)) why = W_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &scr)) why = W_NOTSCREEN;
    else if (port->picSave != NULL || port->rgnSave != NULL || port->polySave != NULL) why = W_RECORD;
    else if (verb != paint && verb != erase && verb != fill) why = W_VERB;
    else if (verb == paint && (port->pnMode != patCopy || port->pnVis < 0)) why = W_MODE;
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = W_REGION;
    if (why >= 0) { ctx->why[why]++; ctx->oldRect(verb, r); return; }

    /* the pattern: old style, all bits alike */
    pp = (verb == paint) ? port->pnPixPat : (verb == erase) ? port->bkPixPat : port->fillPixPat;
    if (pp == NULL || (**pp).patType != 0) { ctx->why[W_PATTERN]++; ctx->oldRect(verb, r); return; }
    pb = (const unsigned char *)&(**pp).pat1Data;
    solid = 1;
    for (i = 0; i < 8; i++) if (pb[i] != 0x00 && pb[i] != 0xFF) solid = 0;
    for (i = 1; i < 8; i++) if (pb[i] != pb[0]) solid = 0;
    if (!solid) { ctx->why[W_PATTERN]++; ctx->oldRect(verb, r); return; }
    pix = pb[0] ? (unsigned long)port->fgColor : (unsigned long)port->bkColor;

    /* the rectangle on the screen: the rect, the clip, the visible region, the pixel map */
    d = *r;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &scr.bounds, &d)) { ctx->why[W_EMPTY]++; ctx->rectDone++; return; }
    if (d.right - d.left > 4000) { ctx->why[W_BIG]++; ctx->oldRect(verb, r); return; }

    pat = (scr.bpp == 1) ? ((pix & 0xFF) << 24) : ((pix & 0xFFFF) << 16);
    dst = scr.off + (unsigned long)(d.top - scr.bounds.top) * scr.rowBytes
          + (unsigned long)(d.left - scr.bounds.left) * scr.bpp;
    BltFill(dst, scr.rowBytes, (unsigned short)((d.right - d.left) * scr.bpp), (unsigned short)(d.bottom - d.top), pat, scr.bpp);
    BltWait();
    HWPrivSel(ctx->flushSel);
    ctx->rectDone++;
}

/* ---------------------------------------------------------------------------- StdBits */
pascal void PatchBits(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask, Ctx *ctx)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr ds, ss;
    Rect d, s;
    unsigned long so, dof;
    short h, w;
    int why = -1;

    ctx->bitsCalls++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (mask != NULL) why = W_MASK;
    else if (mode != srcCopy) why = W_MODE;
    else if (!PortColor(gp)) why = W_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &ds)) why = W_NOTSCREEN;
    else if (port->picSave != NULL) why = W_RECORD;
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = W_REGION;
    else {
        /* the source: a pixel map, or a colour port's (its portPixMap handle sits where
           portBits.baseAddr would be, with $C000 in the row bytes) */
        const PixMap *sp = NULL;
        if ((src->rowBytes & 0xC000) == 0xC000) { PixMapHandle h = (PixMapHandle)src->baseAddr; if (h != NULL) sp = *h; }
        else if (src->rowBytes & 0x8000) sp = (const PixMap *)src;
        if (sp == NULL || !PixScreen(sp, &ss)) why = W_SRC;
        else if (ss.bpp != ds.bpp) why = W_DEPTH;
        else if (srcR->right - srcR->left != dstR->right - dstR->left ||
                 srcR->bottom - srcR->top != dstR->bottom - dstR->top) why = W_SIZE;
    }
    if (why >= 0) { ctx->why[why]++; ctx->oldBits(src, srcR, dstR, mode, mask); return; }

    d = *dstR;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &ds.bounds, &d)) { ctx->why[W_EMPTY]++; ctx->bitsDone++; return; }
    /* the same clipping moved onto the source */
    s.left = srcR->left + (d.left - dstR->left);   s.top = srcR->top + (d.top - dstR->top);
    s.right = s.left + (d.right - d.left);          s.bottom = s.top + (d.bottom - d.top);
    if (s.left < ss.bounds.left || s.top < ss.bounds.top || s.right > ss.bounds.right || s.bottom > ss.bounds.bottom) {
        ctx->why[W_SRC]++; ctx->oldBits(src, srcR, dstR, mode, mask); return;
    }
    w = (short)((d.right - d.left) * ds.bpp);
    h = (short)(d.bottom - d.top);
    if (w > 8000 || w <= 0 || h <= 0) { ctx->why[W_BIG]++; ctx->oldBits(src, srcR, dstR, mode, mask); return; }
    so = ss.off + (unsigned long)(s.top - ss.bounds.top) * ss.rowBytes + (unsigned long)(s.left - ss.bounds.left) * ss.bpp;
    dof = ds.off + (unsigned long)(d.top - ds.bounds.top) * ds.rowBytes + (unsigned long)(d.left - ds.bounds.left) * ds.bpp;
    if (dof > so) {
        /* the destination behind the source: bottom-up, from the last line */
        BltCopy(so + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                dof + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h);
    } else {
        BltCopy(so, ss.rowBytes, dof, ds.rowBytes, (unsigned short)w, (unsigned short)h);
    }
    BltWait();
    HWPrivSel(ctx->flushSel);
    ctx->bitsDone++;
}

/* ------------------------------------------------------------------- the installation */
/* NSetTrapAddress is declared but not in Retro68's library: _SetTrapAddress with the
   NEWTOOL flags in the trap word ($A647), the trap number's low ten bits in D0, the
   address in A0 */
static void SetToolTrap(unsigned short trap, void *addr)
{
    __asm__ volatile("move.l %0,%%a0\n\tmove.w %1,%%d0\n\t.word 0xA647"
                     : : "g"(addr), "g"((unsigned short)(trap & 0x3FF)) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
}

static Ctx *ctx;
static unsigned short *trampRect, *trampBits;
static Boolean installed = false;
static const void *status = "\pnot installed";
static WindowPtr win;
static Boolean quitting = false;

/* move.l (sp)+,a1 ; pea ctx.l ; move.l a1,-(sp) ; jmp patch.l */
static unsigned short *MakeTramp(void *patch)
{
    unsigned short *t = (unsigned short *)NewPtrSysClear(16);
    unsigned long c = (unsigned long)ctx, p = (unsigned long)patch;
    if (t == NULL) return NULL;
    t[0] = 0x225F;
    t[1] = 0x4879; t[2] = (unsigned short)(c >> 16); t[3] = (unsigned short)c;
    t[4] = 0x2F09;
    t[5] = 0x4EF9; t[6] = (unsigned short)(p >> 16); t[7] = (unsigned short)p;
    FlushCodeCache();
    return t;
}

/* which HWPriv selector flushes the data cache here (BlitTest's check): 2, else 1, else 0 */
static long DetectFlush(void)
{
    volatile unsigned long *p = (volatile unsigned long *)(VRAM_BASE + 0x1F0000UL);
    unsigned long v;
    p[0] = 0x12345678UL;
    v = p[0];
    BltFill(0x1F0000UL, 16, 16, 1, 0xCAFEBABEUL, 1);   /* writes CA CA CA CA: one byte a pixel */
    BltWait();
    v = p[0];
    if (v == 0xCACACACAUL) return 2;              /* not cached at all: any selector will do */
    HWPrivSel(2);
    if (p[0] == 0xCACACACAUL) return 2;
    HWPrivSel(1);
    if (p[0] == 0xCACACACAUL) return 1;
    return 0;
}

static void Install(void)
{
    long resp;
    if (!((Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)))) {
        status = "\p32-bit addressing is off: no blitter"; return;
    }
    if (!BltPresent()) { status = "\pno blitter at $F9800800"; return; }
    ctx = (Ctx *)NewPtrSysClear(sizeof(Ctx));
    if (ctx == NULL) { status = "\pno system heap memory"; return; }
    ctx->flushSel = DetectFlush();
    if (ctx->flushSel == 0) { status = "\pno data cache flush works: not installed"; return; }
    ctx->oldRect = (StdRectProc)NGetTrapAddress(_StdRect, kToolboxTrapType);
    ctx->oldBits = (StdBitsProc)NGetTrapAddress(_StdBits, kToolboxTrapType);
    trampRect = MakeTramp((void *)PatchRect);
    trampBits = MakeTramp((void *)PatchBits);
    if (trampRect == NULL || trampBits == NULL) { status = "\pno system heap memory"; return; }
    SetToolTrap(_StdRect, (void *)trampRect);
    SetToolTrap(_StdBits, (void *)trampBits);
    installed = true;
    status = "\pinstalled: StdRect and StdBits on the blitter";
}

static void Remove(void)
{
    if (!installed) return;
    SetToolTrap(_StdRect, (void *)ctx->oldRect);
    SetToolTrap(_StdBits, (void *)ctx->oldBits);
    installed = false;
}

static void ShowCount(short y, const void *label, unsigned long v)
{
    Str255 s;
    MoveTo(16, y); DrawString((ConstStr255Param)label);
    MoveTo(200, y); NumToString((long)v, s); DrawString(s);
}

static void DrawWindow(void)
{
    static const void *whyNames[] = { "\pnot a colour port", "\pnot the screen", "\pdepth", "\pverb", "\pmode/pen",
        "\ppattern not solid", "\pregion not a rect", "\precording", "\pempty", "\pmask", "\psource", "\psize", "\ptoo big" };
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac QDAccel - QuickDraw on the blitter");
    TextFont(4); TextSize(9);
    MoveTo(16, 38); DrawString((ConstStr255Param)status);
    if (ctx != NULL) {
        ShowCount(56, "\pflush selector", (unsigned long)ctx->flushSel);
        ShowCount(70, "\pStdRect calls / on the blitter", ctx->rectCalls); MoveTo(260, 70); { Str255 s; NumToString((long)ctx->rectDone, s); DrawString(s); }
        ShowCount(84, "\pStdBits calls / on the blitter", ctx->bitsCalls); MoveTo(260, 84); { Str255 s; NumToString((long)ctx->bitsDone, s); DrawString(s); }
        MoveTo(16, 102); DrawString("\pto the ROM because:");
        for (i = 0; i < 13; i++) ShowCount(116 + 12 * i, whyNames[i], ctx->why[i]);
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 286); DrawString(installed ? "\pLeave this running. Click or press a key to remove and quit." : "\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    Install();
    SetRect(&r, 60, 60, 60 + 400, 60 + 300);
    win = NewWindow(NULL, &r, "\pQDAccel", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 60, NULL)) {
            switch (ev.what) {
                case mouseDown: case keyDown: quitting = true; break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawWindow(); EndUpdate(win); }
                    break;
                default: break;
            }
        } else if (installed) {
            DrawWindow();           /* the counters, once a second */
        }
    }
    Remove();
    return 0;
}
