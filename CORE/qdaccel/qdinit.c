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
 * M6.4 (2026-11-09): text. At 8 and 16 bit the ROM never hands text to _BitBlt as a 1-bit
 * source (its text routine expands and blits the glyphs itself), so text is taken a level
 * higher, at _StdText: the ROM renders the string into a 1-bit offscreen port of the
 * extension's (same font, face and size: the same glyphs and the same pen advance), and the
 * blitter's TEMPLATE command lays those bits onto the screen in the port's foreground
 * colour (srcOr) or background colour (srcBic). PatchText below has the conditions; the
 * template command is checked against its model at install and text stays with the ROM
 * when it differs. The _BitBlt hook also records which modes it refuses on the screen (the
 * inverts and XORs the blitter has no raster operation for yet).
 *
 * Gestalt 'MMqd' answers the address of the state block (counters, the reasons, the
 * `enabled` switch the monitor flips, so a benchmark can run with and without the blitter
 * without a reboot). Escape hatch: the mouse button held while the extension loads skips
 * the installation.
 */
#include <Multiverse.h>
#include <Retro68Runtime.h>
#include <stddef.h>
#include "qdctx.h"
extern Ctx acc;
extern unsigned long pstack[2048];   /* the entry code's private stack and slots (below) */
#define BLT_SYNC (acc.syncEnd == 1)  /* version 13: wait for every command to end (the Finder marquee A/B) */
#include "blit.h"

/* the entry code below addresses these by offset */
#define CTX_AT(f, n) typedef char ctx_at_##f[(offsetof(Ctx, f) == (n)) ? 1 : -1]
CTX_AT(enabled, 8); CTX_AT(oldRect, 16); CTX_AT(oldBits, 20); CTX_AT(oldBitBlt, 788);
CTX_AT(bbPatFill, 836); CTX_AT(bbColor, 19068); CTX_AT(cpyFrm, 19072); CTX_AT(plainSmp, 20096); CTX_AT(rgnHist, 20112); CTX_AT(cpySmp, 20144); CTX_AT(rgnSpans, 20160); CTX_AT(oldText, 1588); CTX_AT(textOn, 1592);
CTX_AT(opDone, 2276); CTX_AT(ramTop, 2336);              /* PatCheck reads opDone[0], [1] by offset */
CTX_AT(hwRop, 2408); CTX_AT(bbRop, 2412);                /* PatCheck reads bbRop[1..3] by offset */
CTX_AT(txBlits, 2428); CTX_AT(rcCopies, 2464);     /* PatCheck reads rcCopies by offset */
CTX_AT(textMin, 1596); CTX_AT(textMax, 2492); CTX_AT(xlogN, 2496); CTX_AT(syncEnd, 18884); CTX_AT(bbShield, 18888); CTX_AT(opMask, 18892); CTX_AT(bbRetN, 18896); CTX_AT(bbRgn, 18932);      /* PatCheck sets both for its menu-hilite case */

/* boot diagnostics (2026-11-01): three 16-bit writes into blitter registers no blit is using
   (SRC hi/lo, BG hi) - the trace ring's filter on the blitter window records them with the PC */
#define MARK(tag, val) do { unsigned long _v = (unsigned long)(val); \
    BLT_REG(BLT_SRC_HI) = (unsigned short)(tag); BLT_REG(BLT_SRC_LO) = (unsigned short)(_v >> 16); \
    BLT_REG(BLT_BG_HI) = (unsigned short)(_v & 0xFFFF); } while (0)

/* the state block `Ctx`: qdctx.h (shared with the monitor, TextCheck and QDBench) */

enum { X_BUTTON = 1, X_NOT32, X_NOBLITTER, X_NOFLUSH, X_INSTALLED };

#define LOGOPR(kind, rop, inv, dst, w, h, x) do { unsigned long *_l = acc.log[acc.logN & 15], *_x = acc.xlog[acc.xlogN & 1023]; \
    _l[0] = (kind); _l[1] = (dst); _l[2] = ((unsigned long)(unsigned short)(w) << 16) | (unsigned short)(h); _l[3] = (x); acc.logN++; \
    _x[0] = (kind) | ((unsigned long)(rop) << 8) | ((unsigned long)((inv) != 0) << 12); _x[1] = _l[1]; _x[2] = _l[2]; _x[3] = _l[3]; acc.xlogN++; } while (0)
#define LOGOP(kind, dst, w, h, x) LOGOPR(kind, 0, 0, dst, w, h, x)

/* initialised data, not bss: the block lives inside the code resource (system heap, locked) */
Ctx acc = { QD_MAGIC, 29, 1, 0, NULL, NULL, 0, 0, 0, 0, {0}, {0}, {{0}}, 0, 0, 0, {{0}}, 0, 0, 0, 0, {0},
                   0, 0, {0}, 0, 0, 0, 0, {0}, {{0}},
                   NULL, 0, 1 };      /* oldText, textOn (set at install), textMin */

enum { W_NOTCOLOR, W_NOTSCREEN, W_DEPTH, W_VERB, W_MODE, W_PATTERN, W_REGION, W_RECORD, W_EMPTY, W_MASK, W_SRC, W_SIZE, W_BIG, W_OFF };

#define rgnRect(h) ((h) != NULL && *(h) != NULL && (**(h)).rgnSize == 10)   /* a port without a region reads through 0 otherwise (review 2026-11-07) */

/* a screen: bpp = bytes a pixel (1 = 8 bit, 2 = 16 bit; 0 with nib = 4 bit, two pixels a byte, the
   left one in the high nibble, pitch = the expander's shadow rows) */
typedef struct Scr { unsigned long off; short rowBytes; short bpp; Rect bounds; short nib, pitch; } Scr;

static int PixScreen(const PixMap *pm, Scr *s)
{
    unsigned long base;
    if (pm == NULL) return 0;
    base = (unsigned long)pm->baseAddr;
    if (base < VRAM_BASE || base >= VRAM_BASE + VRAM_SIZE) return 0;
    if ((pm->rowBytes & 0x8000) == 0) return 0;
    s->off = base - VRAM_BASE;
    s->rowBytes = pm->rowBytes & 0x3FFF;
    s->nib = 0;
    if (pm->pixelSize == 8) s->bpp = 1;
    else if (pm->pixelSize == 16) s->bpp = 2;
    else if (pm->pixelSize == 4) { s->bpp = 0; s->nib = 1; }
    else return 0;
    s->bounds = pm->bounds;
    s->pitch = (pm->bounds.right - pm->bounds.left > 1024) ? 2048 : 1024;
    return 1;
}

/* ------------------------------------------------------- 4-bit screens (2026-11-15, version 7) */
/* The packed 4-bit screen is what QuickDraw reads and writes; the scaler shows the expander's
   8-bit shadow (VRAM + $200000, one byte a pixel = the palette index, rows at the shadow's
   pitch; mac_vexp.vhd), which the expander fills from the CPU's writes ONLY. So the blitter
   does every operation twice: the packed bytes (a whole byte = the pixel twice; a half byte at
   an odd edge through the plane mask, $0F = the right pixel, $F0 = the left one) and the shadow.
   A raster operation on a nibble is the same bitwise operation on the shadow's byte (values
   0..15 stay 0..15), an invert is XOR with 15. Copies only when source and destination start at
   pixels of the same parity (a byte-aligned copy); a nibble shift is nothing the blitter has.
   Speedometer 4 bit stood at 0.44 of a Quadra 605 with every pixel a read-modify-write of the
   CPU through the VRAM port, 8 bit at 1.2 (2026-11-15). */
#define SHADOW_OFF 0x200000UL
static unsigned long Shadow(const Scr *s, short x, short y)
{
    return SHADOW_OFF + (unsigned long)(y - s->bounds.top) * (unsigned long)s->pitch + (unsigned long)(x - s->bounds.left);
}

/* the pixels x0..x1-1 of the rows y0..y1-1 (screen coordinates) filled with the value c (0..15) */
static void NibFill(const Scr *s, short x0, short y0, short x1, short y1, unsigned long c, unsigned short rop)
{
    unsigned short h = (unsigned short)(y1 - y0);
    unsigned long row = s->off + (unsigned long)(y0 - s->bounds.top) * (unsigned long)s->rowBytes;
    short px0 = (short)(x0 - s->bounds.left), px1 = (short)(x1 - s->bounds.left);
    unsigned long pat = (((c & 15) << 4) | (c & 15)) << 24;
    short bl = (short)((px0 + 1) >> 1), be = (short)(px1 >> 1);
    if ((px0 & 1) && px1 == px0 + 1)
        BltFillM(row + (px0 >> 1), s->rowBytes, 1, h, pat, 1, rop, 0x0F);
    else {
        if (px0 & 1) BltFillM(row + (px0 >> 1), s->rowBytes, 1, h, pat, 1, rop, 0x0F);
        if (be > bl) BltFillR(row + bl, s->rowBytes, (unsigned short)(be - bl), h, pat, 1, rop);
        if (px1 & 1) BltFillM(row + (px1 >> 1), s->rowBytes, 1, h, pat, 1, rop, 0xF0);
    }
    BltFillR(Shadow(s, x0, y0), s->pitch, (unsigned short)(x1 - x0), h, (c & 15) << 24, 1, rop);
    acc.nibFill++;
}

/* w x h pixels from (sx, sy) of ss to (dx, dy) of ds, sx and dx of the same parity (the caller
   checks); bottom-up when the destination lies behind the source, as the 8-bit copies */
static void NibCopy(const Scr *ss, short sx, short sy, const Scr *ds, short dx, short dy, short w, short h, unsigned short rop)
{
    short spx = (short)(sx - ss->bounds.left), dpx = (short)(dx - ds->bounds.left);
    short sst = ss->rowBytes, dst = ds->rowBytes, spt = ss->pitch, dpt = ds->pitch;
    unsigned long so = ss->off + (unsigned long)(sy - ss->bounds.top) * (unsigned long)sst + (spx >> 1);
    unsigned long dof = ds->off + (unsigned long)(dy - ds->bounds.top) * (unsigned long)dst + (dpx >> 1);
    unsigned long sh = Shadow(ss, sx, sy), dh = Shadow(ds, dx, dy);
    short px1 = (short)(dpx + w);                                     /* the destination's end pixel */
    short bl = (short)(((dpx & 1) ? 1 : 0)), be = (short)((px1 >> 1) - (dpx >> 1));   /* whole bytes: [bl, be) from the first byte */
    if (dof > so || (dof == so && dh > sh)) {
        so += (unsigned long)(h - 1) * (unsigned long)sst; dof += (unsigned long)(h - 1) * (unsigned long)dst;
        sh += (unsigned long)(h - 1) * (unsigned long)spt; dh += (unsigned long)(h - 1) * (unsigned long)dpt;
        sst = (short)-sst; dst = (short)-dst; spt = (short)-spt; dpt = (short)-dpt;
    }
    if ((dpx & 1) && w == 1)
        BltCopyM(so, sst, dof, dst, 1, (unsigned short)h, rop, 0x0F);
    else if ((dpx >> 1) <= (spx >> 1)) {                             /* the destination's bytes start at or before the source's:
                                                                        left edge, whole bytes, right edge */
        if (dpx & 1) BltCopyM(so, sst, dof, dst, 1, (unsigned short)h, rop, 0x0F);
        if (be > bl) BltCopyR(so + bl, sst, dof + bl, dst, (unsigned short)(be - bl), (unsigned short)h, rop);
        if (px1 & 1) BltCopyM(so + be, sst, dof + be, dst, 1, (unsigned short)h, rop, 0xF0);
    } else {                                                         /* to the right: the other way round, so that no blit reads a
                                                                        byte an earlier one wrote (the blitter's line buffer covers
                                                                        an overlap only inside ONE command; PatCheck's 257-pixel
                                                                        srcXor/srcBic copy over a 120-pixel shift, 2026-11-15) */
        if (px1 & 1) BltCopyM(so + be, sst, dof + be, dst, 1, (unsigned short)h, rop, 0xF0);
        if (be > bl) BltCopyR(so + bl, sst, dof + bl, dst, (unsigned short)(be - bl), (unsigned short)h, rop);
        if (dpx & 1) BltCopyM(so, sst, dof, dst, 1, (unsigned short)h, rop, 0x0F);
    }
    BltCopyR(sh, spt, dh, dpt, (unsigned short)w, (unsigned short)h, rop);
    acc.nibCopy++;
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

/* version 28 (2026-12-10 night): the region walker. QuickDraw's region data after the 10-byte header
   (rgnSize, rgnBBox): scanline entries of a y and the x inversion points, each list ended by $7FFF, the
   whole by a y of $7FFF; an entry toggles its points for every row from its y to the next entry's, and
   the rows' runs are the pairs of the points in force. RgnRects lists a region's rectangles clipped to
   `clip` (a rect region = its box), at most `max`; -1 = more, or more than RG_MAXX points in force, or
   a handle that is not readable RAM. SectLists intersects two such lists (both non-overlapping) */
#define RG_MAXX 32
#define RG_SPANS 16    /* version 29: the most spans a call is drawn as (the Finder session of 2026-12-11: 2 of 407 region calls above 4, none above 16) */
static int SectR(const Rect *a, const Rect *b, Rect *r)
{
    r->left = a->left > b->left ? a->left : b->left;   r->right = a->right < b->right ? a->right : b->right;
    r->top = a->top > b->top ? a->top : b->top;        r->bottom = a->bottom < b->bottom ? a->bottom : b->bottom;
    return r->left < r->right && r->top < r->bottom;
}
static int RgnOk(RgnHandle h)
{
    return (unsigned long)h > 0x1000UL && (unsigned long)h < acc.ramTop && (unsigned long)*h > 0x1000UL && (unsigned long)*h < acc.ramTop;
}
static int RgnRects(RgnHandle h, const Rect *clip, Rect *out, int max)
{
    const short *p; short size, cur[RG_MAXX], ncur = 0, y, ynext, x, k, j;
    int n = 0;
    Rect b;
    if (!RgnOk(h)) return -1;
    size = (**h).rgnSize; b = (**h).rgnBBox;
    if (size == 10) return SectR(&b, clip, &out[0]) ? 1 : 0;
    if (size < 12 || size > 8192) return -1;
    p = (const short *)*h + 5;
    y = *p++;
    while (y != 0x7FFF) {
        while ((x = *p++) != 0x7FFF) {                                   /* toggle the entry's points */
            for (k = 0; k < ncur && cur[k] < x; k++) ;
            if (k < ncur && cur[k] == x) { for (j = k; j + 1 < ncur; j++) cur[j] = cur[j + 1]; ncur--; }
            else { if (ncur >= RG_MAXX) return -1; for (j = ncur; j > k; j--) cur[j] = cur[j - 1]; cur[k] = x; ncur++; }
            if ((const char *)p - (const char *)*h > size) return -1;
        }
        ynext = *p;
        if (ynext == 0x7FFF) break;                                      /* the last entry only closes the shape */
        if (ynext > clip->top && y < clip->bottom && (ncur & 1) == 0) {
            short y0 = y > clip->top ? y : clip->top, y1 = ynext < clip->bottom ? ynext : clip->bottom;
            for (k = 0; k + 1 < ncur; k += 2) {
                short x0 = cur[k] > clip->left ? cur[k] : clip->left, x1 = cur[k + 1] < clip->right ? cur[k + 1] : clip->right;
                if (x0 < x1) { if (n >= max) return -1; out[n].left = x0; out[n].right = x1; out[n].top = y0; out[n].bottom = y1; n++; }
            }
        }
        y = *p++;
        if ((const char *)p - (const char *)*h > size) return -1;
    }
    return n;
}
static int SectLists(const Rect *a, int na, const Rect *b, int nb, Rect *out, int max)
{
    int i, j, n = 0;
    Rect r;
    for (i = 0; i < na; i++)
        for (j = 0; j < nb; j++)
            if (SectR(&a[i], &b[j], &r)) { if (n >= max) return -1; out[n++] = r; }
    return n;
}
/* the rectangles of the three regions and MINRECT: into `out` (at most `max`), or -1 */
static int RgnSpans(RgnHandle *hs, const Rect *mr, Rect *out, int max)
{
    Rect l1[64], l2[64], lr[64], *a = l1, *b = l2, *t;
    int na, nb, nr, k;
    na = 1; a[0] = *mr;
    for (k = 0; k < 3; k++) {
        if (!RgnOk(hs[k])) continue;                                     /* as the gate: an unreadable handle constrains nothing */
        nr = RgnRects(hs[k], mr, lr, 64);
        if (nr < 0) return -1;
        nb = SectLists(a, na, lr, nr, b, 64);
        if (nb < 0) return -1;
        t = a; a = b; b = t; na = nb;
    }
    if (na > max) return -1;
    for (k = 0; k < na; k++) out[k] = a[k];
    return na;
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

/* ------------------------------------------------------------ old-style GrafPorts (version 4) */
/* An old-style port carries a plain BitMap. The ROM's rule for "this bitmap is the screen"
   (ROM $2EFA4): its baseAddr is the MAIN device PixMap's baseAddr; it then draws through the
   device's PixMap with the bitmap's bounds (the port's origin). The same here; the bitmap's
   rowBytes says nothing (the ROM ignores it too). Everything in the GrafPort that PatchRect and
   PatchBits read besides - regions, pen, the saves, fgColor/bkColor - sits at the offsets of the
   CGrafPort's fields. No trap is called here. */
#define LM_MAINDEVICE (*(GDHandle *)0x8A4)
#define LM_THEGDEVICE (*(GDHandle *)0xCC8)
#define LM_QDCOLORS   (*(const unsigned short **)0x8B0)     /* a POINTER: eight entries of value, R, G, B words */

static int BitScreen(const BitMap *bm, Scr *s)
{
    GDHandle gd = LM_MAINDEVICE;
    PixMapHandle ph;
    const PixMap *pm;
    short w, h;
    if (bm->rowBytes & 0x8000) return 0;                    /* a PixMap or a port's handle form */
    if (gd == NULL || *gd == NULL) return 0;
    ph = (**gd).gdPMap;
    if (ph == NULL || *ph == NULL) return 0;
    pm = *ph;
    if (bm->baseAddr != pm->baseAddr || !PixScreen(pm, s)) return 0;
    w = pm->bounds.right - pm->bounds.left;
    h = pm->bounds.bottom - pm->bounds.top;
    s->bounds = bm->bounds;
    if (s->bounds.right - s->bounds.left > w) s->bounds.right = s->bounds.left + w;
    if (s->bounds.bottom - s->bounds.top > h) s->bounds.bottom = s->bounds.top + h;
    return 1;
}

static int PortScreen(GrafPtr gp, Scr *s)
{
    if (PortColor(gp)) { CGrafPtr cp = (CGrafPtr)gp; return cp->portPixMap != NULL && PixScreen(*cp->portPixMap, s); }
    return BitScreen(&gp->portBits, s);
}

static void OldOff(GrafPtr gp, int which)                   /* an old port that is not the screen: count, keep the last */
{
    acc.opOff[which]++;
    acc.opSmp[0] = (unsigned long)gp;
    acc.opSmp[1] = (unsigned long)gp->portBits.baseAddr;
    acc.opSmp[2] = (unsigned long)(unsigned short)gp->portBits.rowBytes;
    acc.opSmp[3] = ((unsigned long)(unsigned short)gp->portBits.bounds.top << 16) | (unsigned short)gp->portBits.bounds.left;
    acc.opSmp[4] = ((unsigned long)(unsigned short)gp->portBits.bounds.bottom << 16) | (unsigned short)gp->portBits.bounds.right;
    acc.opSmp[5] = (unsigned long)which;
}

/* An old port's fgColor/bkColor hold the classic colour values (blackColor 33, whiteColor 30,
   redColor 205 ...). The ROM's mapping: bit 0 clear = white, else bits 6..8 index QDColors
   (0 black, 1 yellow, 2 magenta, 3 red, 4 cyan, 5 green, 6 blue, 7 white), whose RGB goes
   through Color2Index. */
static int OldIndex(long c) { return (c & 1) ? (int)((c >> 6) & 7) : 7; }
/* version 22 (2026-12-10): CopyBits COLOURISES its source when the port's foreground is not black
   or its background not white (black source pixels take the foreground colour, white ones the
   background): the System's MDEF hilites a menu item as a black fill, then the item's cached
   image (black on white, a RAM-source CopyBits in srcOr) with white on black - white text on the
   bar. The hook's copy ORed the raw bytes onto the black bar: the "menus go black" of 2026-12-09.
   Such a copy stays with the ROM. */
static int PortPlain(void)
{
    GrafPtr gp;
    CGrafPtr cp;
    GetPort(&gp);
    cp = (CGrafPtr)gp;
    if (!PortColor(gp)) return OldIndex(gp->fgColor) == 0 && OldIndex(gp->bkColor) == 7;
    if ((cp->rgbFgColor.red | cp->rgbFgColor.green | cp->rgbFgColor.blue) == 0 &&
        (cp->rgbBkColor.red & cp->rgbBkColor.green & cp->rgbBkColor.blue) == 0xFFFF) return 1;
    acc.plainSmp[0] = (unsigned long)gp;
    acc.plainSmp[1] = ((unsigned long)(unsigned short)cp->portVersion << 16) | (unsigned short)cp->fgColor;
    acc.plainSmp[2] = ((unsigned long)cp->rgbFgColor.red << 16) | cp->rgbFgColor.green;
    acc.plainSmp[3] = ((unsigned long)cp->rgbBkColor.red << 16) | cp->rgbBkColor.green;
    return 0;
}

/* The pixel value of a classic colour on the main screen. 16 bit: the RGB's top five bits, as
   Color2Index answers for a direct device. 8 bit: Color2Index itself, eight calls kept for the
   device colour table's seed - and only while the inverse table is current (same seed), no
   search procedure is installed and the main device is the current one: then the trap is a
   table lookup (this runs on the private stack; a stale inverse table would be rebuilt with the
   Memory Manager). Anything else: 0, the call goes to the ROM. */
static int OldPix(long c, int bpp, unsigned long *pix)
{
    GDHandle gd = LM_MAINDEVICE;
    const unsigned short *q = LM_QDCOLORS;
    PixMapHandle ph;
    CTabHandle ct;
    ITabHandle it;
    long seed;
    int i, idx = OldIndex(c);

    if (gd == NULL || *gd == NULL || gd != LM_THEGDEVICE || (**gd).gdSearchProc != NULL || q == NULL) return 0;
    if (bpp == 2) {
        q += idx * 4 + 1;
        *pix = ((unsigned long)(q[0] >> 11) << 10) | ((unsigned long)(q[1] >> 11) << 5) | (q[2] >> 11);
        return 1;
    }
    ph = (**gd).gdPMap;
    it = (**gd).gdITable;
    if (ph == NULL || *ph == NULL || it == NULL || *it == NULL) return 0;
    ct = (**ph).pmTable;
    if (ct == NULL || *ct == NULL) return 0;
    seed = (**ct).ctSeed;
    if (!acc.ocValid || (long)acc.ocSeed != seed) {
        if ((**it).iTabSeed != seed) return 0;
        acc.ocValid = 0;
        for (i = 0; i < 8; i++) {
            RGBColor rgb;
            rgb.red = q[i * 4 + 1]; rgb.green = q[i * 4 + 2]; rgb.blue = q[i * 4 + 3];
            acc.ocPix[i] = (unsigned long)Color2Index(&rgb) & 0xFF;
        }
        acc.ocSeed = (unsigned long)seed;
        acc.ocValid = 1;
    }
    *pix = acc.ocPix[idx];
    return 1;
}

/* ---------------------------------------------------------------------------- StdRect */
/* *rom (cleared by the entry) = 1: not ours - the entry hands the call to the ROM's procedure on
   the CALLER's stack (2026-11-09; until then it was called from here, on the private stack) */
static pascal void PatchRect0(GrafVerb verb, const Rect *r, long *rom);
/* version 14 (2026-12-09 night): a call handed to the ROM waits for the blitter first (syncEnd 2) - the ROM
   then draws with the CPU on bytes no command is still writing, and the L1 has been swept of its VRAM
   lines (the sweep comes with the command's end). Blitter-to-blitter sequences keep their overlap. */
pascal void PatchRect(GrafVerb verb, const Rect *r, long *rom)
{
    PatchRect0(verb, r, rom);
    if (*rom && acc.syncEnd == 2) BltWait();
}
static pascal void PatchRect0(GrafVerb verb, const Rect *r, long *rom)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr scr;
    PixPatHandle pp;
    Rect d, sp[RG_SPANS];
    unsigned long pix, pat, dst;
    int why = -1, old, ns = 1, si;

    acc.rectCalls++;
    acc.verbs[(unsigned char)verb & 7]++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    old = !PortColor(gp);
    acc.opCalls[0] += old;
    if (acc.rectCalls <= 6) { MARK(0xA000 + acc.rectCalls, gp); MARK(0xA100 + acc.rectCalls, acc.oldRect); }
    if (!acc.enabled || !(acc.opMask & 16)) why = W_OFF;   /* version 16: the class switch */
    else if (!PortScreen(gp, &scr)) { why = W_NOTSCREEN; if (old) OldOff(gp, 0); }
    else if (port->picSave != NULL || port->rgnSave != NULL || port->polySave != NULL) why = W_RECORD;
    else if (verb != paint && verb != erase && verb != fill && !(verb == invert && acc.hwRop)) why = W_VERB;
    else if (verb == paint && (port->pnMode != patCopy || port->pnVis < 0)) why = W_MODE;
    else if (!RgnOk(port->clipRgn) || !RgnOk(port->visRgn)) why = W_REGION;   /* version 29: a non-rect region is drawn as spans below */
    if (why >= 0) { acc.why[why]++; *rom = 1; return; }

    if (verb == invert) {                                   /* 2026-11-14: every pixel value complemented - an XOR fill of all
                                                               ones on a core with the ROP (the ROM's front end + its notPatXor
                                                               _BitBlt cost a 60x16 InvertRect 536 us through the hook) */
        pix = 0xFFFFFFFFUL;
    } else if (old) {                                       /* the 8-byte pattern: all 0 bits = bkColor, all 1 bits = fgColor */
        const unsigned char *p = (const unsigned char *)((verb == paint) ? &gp->pnPat : (verb == erase) ? &gp->bkPat : &gp->fillPat);
        int i;
        for (i = 1; i < 8; i++) if (p[i] != p[0]) break;
        if (i < 8 || (p[0] != 0x00 && p[0] != 0xFF)) { acc.why[W_PATTERN]++; *rom = 1; return; }
        if (!OldPix(p[0] ? gp->fgColor : gp->bkColor, scr.bpp, &pix)) { acc.opColor++; acc.why[W_NOTCOLOR]++; *rom = 1; return; }
    } else {
        pp = (verb == paint) ? port->pnPixPat : (verb == erase) ? port->bkPixPat : port->fillPixPat;
        if (!SolidPat(pp, port, scr.bpp, &pix)) { acc.why[W_PATTERN]++; PatSample((unsigned char)verb, pp, port, r); *rom = 1; return; }
    }

    d = *r;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &scr.bounds, &d)) { acc.why[W_EMPTY]++; acc.rectDone++; acc.opDone[0] += old; return; }
    if (d.right - d.left > 4000) { acc.why[W_BIG]++; *rom = 1; return; }
    sp[0] = d;
    if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) {   /* version 29: the port's regions as spans (an overlapped window) */
        RgnHandle hs[3]; hs[0] = port->clipRgn; hs[1] = port->visRgn; hs[2] = NULL;
        ns = RgnSpans(hs, &d, sp, RG_SPANS);
        if (ns < 0) { acc.why[W_REGION]++; acc.rgnSpans[3]++; *rom = 1; return; }
        if (ns == 0) { acc.why[W_EMPTY]++; acc.rectDone++; acc.opDone[0] += old; return; }
        acc.rgnSpans[2]++;
    }

    ShieldRect(&d, &scr);
    for (si = 0; si < ns; si++) {
        Rect e = sp[si];
        if (scr.nib) {
            LOGOPR(1, (verb == invert) ? BLT_ROP_XOR : BLT_ROP_COPY, 0, Shadow(&scr, e.left, e.top), e.right - e.left, e.bottom - e.top, pix);
            NibFill(&scr, e.left, e.top, e.right, e.bottom, (verb == invert) ? 15 : pix, (verb == invert) ? BLT_ROP_XOR : BLT_ROP_COPY);
        } else {
            pat = (scr.bpp == 1) ? ((pix & 0xFF) << 24) : ((pix & 0xFFFF) << 16);
            dst = scr.off + (unsigned long)(e.top - scr.bounds.top) * scr.rowBytes
                  + (unsigned long)(e.left - scr.bounds.left) * scr.bpp;
            LOGOPR(1, (verb == invert) ? BLT_ROP_XOR : BLT_ROP_COPY, 0, dst, (e.right - e.left) * scr.bpp, e.bottom - e.top, pat);
            BltFillR(dst, scr.rowBytes, (unsigned short)((e.right - e.left) * scr.bpp), (unsigned short)(e.bottom - e.top), pat, scr.bpp,
                     (verb == invert) ? BLT_ROP_XOR : BLT_ROP_COPY);
        }
    }
    BltWait();
    FlushBy(acc.flushSel - 1);
    ShowCursor();
    acc.rectDone++;
    acc.opDone[0] += old;
    if (verb == invert) acc.bbRop[2]++;
}

/* ---------------------------------------------------------------------------- StdBits */
static pascal void PatchBits0(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask, long *rom);
pascal void PatchBits(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask, long *rom)
{
    PatchBits0(src, srcR, dstR, mode, mask, rom);
    if (*rom && acc.syncEnd == 2) BltWait();
}
static pascal void PatchBits0(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask, long *rom)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr ds, ss;
    Rect d, s, sp[RG_SPANS];
    unsigned long so, dof;
    short h, w;
    int why = -1, old, ns = 1, si;

    acc.bitsCalls++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    old = !PortColor(gp);
    acc.opCalls[1] += old;
    if (!acc.enabled || !(acc.opMask & 32)) why = W_OFF;   /* version 16: the class switch */
    else if (mask != NULL) why = W_MASK;
    else if (mode != srcCopy) why = W_MODE;
    else if (!PortScreen(gp, &ds)) { why = W_NOTSCREEN; if (old) OldOff(gp, 1); }
    else if (port->picSave != NULL) why = W_RECORD;
    else if (!RgnOk(port->clipRgn) || !RgnOk(port->visRgn)) why = W_REGION;   /* version 29: a non-rect region is drawn as spans below */
    else if (!PortPlain()) { why = W_NOTCOLOR; acc.opColor++; }   /* srcCopy colourises with other colours (version 22: colour ports too) */
    else {
        int sok;
        if ((src->rowBytes & 0xC000) == 0xC000) {           /* a colour port's portBits: the PixMap handle */
            PixMapHandle hh = (PixMapHandle)src->baseAddr;
            sok = (hh != NULL && *hh != NULL && PixScreen(*hh, &ss));
        }
        else if (src->rowBytes & 0x8000) sok = PixScreen((const PixMap *)src, &ss);
        else sok = BitScreen(src, &ss);                     /* a plain BitMap on the screen: an old port's portBits, screenBits */
        if (!sok) why = W_SRC;
        else if (ss.bpp != ds.bpp || ss.nib != ds.nib) why = W_DEPTH;
        else if (ds.nib && ((srcR->left ^ dstR->left) & 1)) { why = W_DEPTH; acc.nibOdd++; }   /* a nibble shift */
        else if (srcR->right - srcR->left != dstR->right - dstR->left ||
                 srcR->bottom - srcR->top != dstR->bottom - dstR->top) why = W_SIZE;
    }
    if (why >= 0) { acc.why[why]++; *rom = 1; return; }

    d = *dstR;
    if (!SectRect(&d, &(**port->clipRgn).rgnBBox, &d) || !SectRect(&d, &(**port->visRgn).rgnBBox, &d) ||
        !SectRect(&d, &ds.bounds, &d)) { acc.why[W_EMPTY]++; acc.bitsDone++; acc.opDone[1] += old; return; }
    s.left = srcR->left + (d.left - dstR->left);   s.top = srcR->top + (d.top - dstR->top);
    s.right = s.left + (d.right - d.left);          s.bottom = s.top + (d.bottom - d.top);
    if (s.left < ss.bounds.left || s.top < ss.bounds.top || s.right > ss.bounds.right || s.bottom > ss.bounds.bottom) {
        acc.why[W_SRC]++; *rom = 1; return;
    }
    w = (short)(ds.nib ? (d.right - d.left) : (d.right - d.left) * ds.bpp);
    h = (short)(d.bottom - d.top);
    if (w > 8000 || w <= 0 || h <= 0) { acc.why[W_BIG]++; *rom = 1; return; }
    sp[0] = d;
    if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) {   /* version 29: the port's regions as spans; a copy of more than one
                                                                  span whose source overlaps the destination stays with the ROM */
        RgnHandle hs[3]; Rect ov; hs[0] = port->clipRgn; hs[1] = port->visRgn; hs[2] = NULL;
        ns = RgnSpans(hs, &d, sp, RG_SPANS);
        if (ns > 1 && SectR(&s, &d, &ov)) ns = -1;
        if (ns < 0) { acc.why[W_REGION]++; acc.rgnSpans[3]++; *rom = 1; return; }
        if (ns == 0) { acc.why[W_EMPTY]++; acc.bitsDone++; acc.opDone[1] += old; return; }
        acc.rgnSpans[2]++;
    }
    ShieldRect(&d, &ds);
    ShieldRect(&s, &ss);
    for (si = 0; si < ns; si++) {
        Rect e = sp[si];
        short ex = (short)(srcR->left + (e.left - dstR->left)), ey = (short)(srcR->top + (e.top - dstR->top));
        w = (short)(ds.nib ? (e.right - e.left) : (e.right - e.left) * ds.bpp);
        h = (short)(e.bottom - e.top);
        if (ds.nib) {
            LOGOP(2, Shadow(&ds, e.left, e.top), w, h, Shadow(&ss, ex, ey));
            NibCopy(&ss, ex, ey, &ds, e.left, e.top, w, h, BLT_ROP_COPY);
        } else {
            so = ss.off + (unsigned long)(ey - ss.bounds.top) * ss.rowBytes + (unsigned long)(ex - ss.bounds.left) * ss.bpp;
            dof = ds.off + (unsigned long)(e.top - ds.bounds.top) * ds.rowBytes + (unsigned long)(e.left - ds.bounds.left) * ds.bpp;
            LOGOP(2, dof, w, h, so);
            if (dof > so)
                BltCopy(so + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                        dof + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h);
            else
                BltCopy(so, ss.rowBytes, dof, ds.rowBytes, (unsigned short)w, (unsigned short)h);
        }
    }
    BltWait();
    FlushBy(acc.flushSel - 1);
    ShowCursor();
    ShowCursor();
    acc.bitsDone++;
    acc.opDone[1] += old;
}

/* ------------------------------------------------- StdText (M6.4; the glyph cache, 2026-11-15) */
/* Text on the blitter, glyph by glyph. The first time a glyph of a strike (font, size, face)
   is needed, the ROM's own StdText draws that ONE character into an offscreen 1-bit port
   (`txs.port`, opened once at install: the same device, font, face and size as the caller's
   port, so the Font Manager picks the same strike and the pen advances by the same amount),
   its ink box (the set bits, an underline included) is copied once into a cache in the VRAM
   behind the screen, and its advance, bearing and box are recorded. A string is then one
   cursor shield and one template blit per glyph with ink, at the pen plus the summed
   advances - no rendering by the ROM, no staging. (M6.4's first design rendered the whole
   string through the ROM for every call and lost against the ROM at every length: the
   board's QDBench of 2026-11-09 and 11-14.)

   Taken: a colour port on the 8/16-bit screen, txMode srcOr (set bits = fgColor) or srcBic
   (set bits = bkColor), no scaling, no outline/shadow, no extra spacing or fractional pen,
   a Roman font, rectangular clip and visible regions, 1..255 characters, a strike of at
   most 46 lines whose widest glyph fits the offscreen port. Everything else is the ROM's as
   before, counted by reason (T_*). A glyph whose advance or bearing does not fit a byte
   sends the string to the ROM (T_OVERFLOW).

   The cache: GC_STRIKES strike records (the least recently used is replaced), GC_GLYPHS glyph
   records, the bits in two VRAM arenas above the screens ($1F0200-$1F7FFF and
   $1FA000-$1FFFFF: between the template self-test's lines, M6.4's old staging area and the
   window's end). When the records or the arenas are full everything is forgotten and the
   cache starts over (txReset). A strike is checked against the Font Manager once a second
   (FMSwapFont's fontHandle): a font added or removed under it forgets its glyphs.

   Runs on the CALLER's stack, not the private one: the ROM's text path may load a font. */
#define TB_W     256
#define TB_ROWS  48
#define TB_LONGS (TB_W / 32)
#define TX_STAGE 0x1F8000UL        /* the template self-test's staging area (M6.4's old stage) */
#define TX_TEST  0x1F0100UL        /* the template self-test's two scratch lines */
#define GC_STRIKES 12
#define GC_GLYPHS  1024
#define GC_A0_LO 0x1F0200UL
#define GC_A0_HI 0x1F8000UL
#define GC_A1_LO 0x1FA000UL
#define GC_A1_HI 0x200000UL

/* initialised data, not bss (the magic keeps it there) */
struct TxState { long magic; long busy; GrafPort port; unsigned long buf[TB_ROWS * TB_LONGS]; };
struct TxState txs = { 0x4D4D7478L, 0 };   /* 'MMtx' */
/* a glyph: its bits in the VRAM (tbytes a row, rows of them, the first pixel at bit tbit of the
   first byte), the box relative to the pen (left, top from the strike's baseline row), the advance;
   wend = the box's width when the glyph ENDS a string: the ROM draws a string into a bitmap that
   ends at the last advance plus the style's slack, and ink beyond that (an italic's slant, an f's
   hook) is cut there but kept when another glyph follows (TextCheck 2026-11-15) */
struct Glyph  { unsigned long vram; unsigned char tbytes, tbit, rows, top; signed char left, adv; unsigned char width, wend; };
struct Strike { short font, size, face, rows, base, m, ul0, ul1; unsigned long used, checked; long fontHandle; unsigned short idx[256]; };
#define UL_ROWS 4                  /* the underline rows kept from the alone render (ul0..ul1, at most these) */
static struct Glyph  glyphs[GC_GLYPHS]   = { { 1 } };      /* [0] unused: idx 0 = not cached */
static struct Strike strikes[GC_STRIKES] = { { -1 } };     /* size 0 = empty */
static struct { long nglyph; unsigned long next, end; long arena; } gc = { 1, GC_A0_LO, GC_A0_HI, 0 };

static void TxClear(short rows)
{
    short y, i;
    for (y = 0; y < rows; y++) {
        unsigned long *row = txs.buf + y * TB_LONGS;
        for (i = 0; i < TB_LONGS; i++) row[i] = 0;
    }
}

static void GcReset(void)
{
    int i;
    for (i = 0; i < GC_STRIKES; i++) strikes[i].size = 0;
    gc.nglyph = 1; gc.next = GC_A0_LO; gc.end = GC_A0_HI; gc.arena = 0;
    acc.txReset++;
}

static unsigned long GcAlloc(unsigned long bytes)          /* 0 = both arenas full */
{
    bytes = (bytes + 3) & ~3UL;
    if (gc.next + bytes > gc.end) {
        if (gc.arena != 0) return 0;
        gc.arena = 1; gc.next = GC_A1_LO; gc.end = GC_A1_HI;
        if (gc.next + bytes > gc.end) return 0;
    }
    gc.next += bytes;
    return gc.next - bytes;
}

/* the ink box of the offscreen bitmap's first `rows` lines (maxx -1 = no ink) */
static void TxScan(short rows, short *minx, short *maxx, short *miny, short *maxy)
{
    short y, i, b, x;
    *minx = 32767; *maxx = -1; *miny = 32767; *maxy = -1;
    for (y = 0; y < rows; y++) {
        const unsigned long *row = txs.buf + y * TB_LONGS;
        for (i = 0; i < TB_LONGS; i++)
            if (row[i] != 0) {
                unsigned long w = row[i];
                if (y < *miny) *miny = y;
                *maxy = y;
                for (b = 0; b < 32; b++) if (w & (0x80000000UL >> b)) break;
                x = (short)(i * 32 + b); if (x < *minx) *minx = x;
                for (b = 31; b >= 0; b--) if (w & (0x80000000UL >> b)) break;
                x = (short)(i * 32 + b); if (x > *maxx) *maxx = x;
            }
    }
}

/* the strike record of the port's font, size and face: found, re-checked against the Font
   Manager once a second, or set up in the least recently used slot (the offscreen port made
   current for GetFontInfo). NULL with the reason when the strike is beyond the offscreen port. */
static struct Strike *StrikeFor(CGrafPtr port, int *why)
{
    GrafPtr tp = &txs.port;
    struct Strike *st = NULL, *old = NULL;
    FontInfo fi;
    FMInput in;
    FMOutPtr out;
    unsigned long now = TickCount();
    short m;
    int i;
    for (i = 0; i < GC_STRIKES; i++) {
        if (strikes[i].size == port->txSize && strikes[i].font == port->txFont && strikes[i].face == port->txFace) st = &strikes[i];
        else if (old == NULL || (strikes[i].size == 0 && old->size != 0) || (old->size != 0 && strikes[i].used < old->used)) old = &strikes[i];
    }
    in.family = port->txFont; in.size = port->txSize; in.face = port->txFace; in.needBits = 1; in.device = port->device;
    in.numer.h = in.numer.v = in.denom.h = in.denom.v = 1;
    if (st != NULL && now - st->checked >= 60) {
        out = FMSwapFont(&in);
        st->checked = now;
        if ((long)out->fontHandle != st->fontHandle) { st->size = 0; old = st; st = NULL; }
    }
    if (st == NULL) {
        tp->device = port->device; tp->txFont = port->txFont; tp->txFace = port->txFace; tp->txSize = port->txSize;
        tp->txMode = 1; tp->spExtra = 0;
        SetPort(tp);
        GetFontInfo(&fi);
        out = FMSwapFont(&in);
        SetPort((GrafPtr)port);
        if (fi.ascent <= 0 || fi.descent < 0 || fi.widMax <= 0 || fi.ascent + fi.descent + 2 > TB_ROWS) { *why = T_HEIGHT; return NULL; }
        m = fi.widMax + ((fi.ascent + fi.descent) >> 1) + 2;   /* room for an italic's slant and a kerned glyph at both ends */
        if (2 * m + fi.widMax + 2 > TB_W) { *why = T_WIDTH; return NULL; }
        st = old;
        st->font = port->txFont; st->size = port->txSize; st->face = port->txFace;
        st->rows = fi.ascent + fi.descent + 2; st->base = fi.ascent + 1; st->m = m;
        st->fontHandle = (long)out->fontHandle; st->checked = now;
        for (i = 0; i < 256; i++) st->idx[i] = 0;
        st->ul0 = st->ul1 = -1;
        if (port->txFace & 4) {                              /* underline: the rows a lone space inks are its rows */
            short x0, x1, y0, y1;
            unsigned char sp = ' ';
            (**tp->clipRgn).rgnBBox.bottom = st->rows;
            SetPort(tp);
            tp->pnLoc.h = m; tp->pnLoc.v = st->base;
            acc.oldText(1, (Ptr)&sp, in.numer, in.denom);
            SetPort((GrafPtr)port);
            TxScan(st->rows, &x0, &x1, &y0, &y1);
            TxClear(st->rows);
            if (x1 >= 0) { st->ul0 = y0; st->ul1 = (y1 - y0 + 1 > UL_ROWS) ? y0 + UL_ROWS - 1 : y1; }
        }
    }
    st->used = now;
    return st;
}

/* one glyph through the ROM into the offscreen port, its ink box into the cache: the record's
   index, 0 when it does not fit a record (the string goes to the ROM), -1 when the cache was
   full and has been reset (the strike is gone too: the caller starts over) */
static int GlyphRender(struct Strike *st, CGrafPtr port, unsigned char c, Point numer, Point denom)
{
    GrafPtr tp = &txs.port;
    struct Glyph *g;
    short adv, y, i, minx, maxx, miny, maxy, amin, amax, ay0, ay1, left, width, wend, tbit, tbytes, rows;
    unsigned long vram;
    volatile unsigned char *vp;
    unsigned char seq[9];
    unsigned long ul[UL_ROWS][TB_LONGS];
    if (gc.nglyph >= GC_GLYPHS) { GcReset(); return -1; }
    tp->device = port->device; tp->txFont = port->txFont; tp->txFace = port->txFace; tp->txSize = port->txSize;
    tp->txMode = 1; tp->spExtra = 0;
    (**tp->clipRgn).rgnBBox.bottom = st->rows;              /* nothing below the lines cleared afterwards */
    SetPort(tp);
    tp->pnLoc.h = st->m; tp->pnLoc.v = st->base;
    acc.oldText(1, (Ptr)&c, numer, denom);                   /* the ROM, into the 1-bit bitmap: the glyph ALONE,
                                                                as the ROM draws it at the end of a string */
    adv = tp->pnLoc.h - st->m;
    TxScan(st->rows, &amin, &amax, &ay0, &ay1);
    for (y = st->ul0; y >= 0 && y <= st->ul1; y++)           /* the underline ends at the advance here */
        for (i = 0; i < TB_LONGS; i++) ul[y - st->ul0][i] = txs.buf[y * TB_LONGS + i];
    TxClear(st->rows);
    seq[0] = c;
    for (i = 1; i < 9; i++) seq[i] = ' ';                    /* followed by room (eight spaces have no ink):
                                                                the whole image, as inside a string */
    tp->pnLoc.h = st->m; tp->pnLoc.v = st->base;
    acc.oldText(9, (Ptr)seq, numer, denom);
    SetPort((GrafPtr)port);
    for (y = st->ul0; y >= 0 && y <= st->ul1; y++)           /* ... but runs on under the spaces: cut it there
                                                                (the ROM breaks it around the next descender) */
        for (i = 0; i < TB_LONGS; i++) txs.buf[y * TB_LONGS + i] &= ul[y - st->ul0][i];
    TxScan(st->rows, &minx, &maxx, &miny, &maxy);
    if (adv < 0 || adv > 127) { TxClear(st->rows); return 0; }
    g = &glyphs[gc.nglyph];
    g->adv = (signed char)adv;
    if (maxx < 0) {                                          /* no ink: a space */
        g->vram = 0; g->tbytes = 0; g->tbit = 0; g->rows = 0; g->top = 0; g->left = 0; g->width = 0; g->wend = 0;
    } else {
        left = minx - st->m; width = maxx - minx + 1; rows = maxy - miny + 1;
        wend = (amax < minx) ? 0 : amax - minx + 1;          /* the alone render is the same image cut at the right */
        if (wend > width) wend = width;
        if (left < -128 || left > 127 || width > 255) { TxClear(st->rows); return 0; }
        tbit = minx & 7; tbytes = (short)((tbit + width + 7) >> 3);
        vram = GcAlloc((unsigned long)tbytes * rows);
        if (vram == 0) { TxClear(st->rows); GcReset(); return -1; }
        vp = (volatile unsigned char *)(VRAM_BASE + vram);   /* CPU writes only: nothing of the cache is ever read back */
        for (y = miny; y <= maxy; y++) {
            const unsigned char *src = (const unsigned char *)(txs.buf + y * TB_LONGS) + (minx >> 3);
            for (i = 0; i < tbytes; i++) *vp++ = src[i];
        }
        g->vram = vram; g->tbytes = (unsigned char)tbytes; g->tbit = (unsigned char)tbit; g->rows = (unsigned char)rows;
        g->top = (unsigned char)miny; g->left = (signed char)left; g->width = (unsigned char)width; g->wend = (unsigned char)wend;
    }
    TxClear(st->rows);                                       /* the bitmap is all zeros between glyphs */
    st->idx[c] = (unsigned short)gc.nglyph;
    acc.txMiss++;
    return (int)gc.nglyph++;
}

static void TextToRom(short count, Ptr textAddr, Point numer, Point denom)
{
    if (acc.syncEnd == 2) BltWait();                        /* version 14: the ROM's text waits for the blitter */
    acc.oldText(count, textAddr, numer, denom);
}

pascal void PatchText(short count, Ptr textAddr, Point numer, Point denom)
{
    GrafPtr gp;
    CGrafPtr port;
    Scr scr;
    struct Strike *st;
    struct Glyph *g;
    Rect ink, d;
    Point p0;
    unsigned short gidx[256];
    const unsigned char *text = (const unsigned char *)textAddr;
    short i, total, x, nb = 0, gl, gt, gr, gb, cl, ct, cr, cb, tb;
    int why = -1, r, any = 0;
    unsigned long pix, pat, dst, src;

    acc.textCalls++;
    GetPort(&gp);
    port = (CGrafPtr)gp;
    if (txs.busy) why = T_BUSY;
    else if (!PortColor(gp)) why = T_NOTCOLOR;
    else if (port->portPixMap == NULL || !PixScreen(*port->portPixMap, &scr) || (scr.nib && !(acc.hwNib && acc.nibText)) ||
             scr.off + (unsigned long)scr.rowBytes * (unsigned long)(scr.bounds.bottom - scr.bounds.top) > 0x1F0000UL) why = T_NOTSCREEN;
    else if (port->picSave != NULL || port->rgnSave != NULL || port->polySave != NULL || port->pnVis < 0) why = T_RECORD;
    else if (port->txMode != 1 && port->txMode != 3) why = T_MODE;                 /* srcOr, srcBic */
    else if (numer.h != denom.h || numer.v != denom.v) why = T_SCALE;
    else if (port->txFace & 0x18) why = T_STYLE;                                   /* outline, shadow */
    else if (port->chExtra != 0 || port->spExtra != 0 || (unsigned short)port->pnLocHFrac != 0x8000 ||
             *(unsigned char *)0xBF4 != 0 /* FractEnable */) why = T_SPACING;
    else if ((unsigned short)port->txFont >= 0x4000) why = T_FONT;                 /* another script's font */
    else if (!rgnRect(port->clipRgn) || !rgnRect(port->visRgn)) why = T_REGION;
    else if (count < 1 || count < acc.textMin || count > 255 || (acc.textMax != 0 && count > acc.textMax)) why = T_COUNT;
    if (why >= 0) { acc.textWhy[why]++; TextToRom(count, textAddr, numer, denom); return; }

    txs.busy = 1;
    st = StrikeFor(port, &why);
    if (st == NULL) { txs.busy = 0; acc.textWhy[why]++; TextToRom(count, textAddr, numer, denom); return; }
again:
    total = 0; any = 0;
    for (i = 0; i < count; i++) {
        unsigned char c = text[i];
        r = st->idx[c];
        if (r == 0) {
            r = GlyphRender(st, port, c, numer, denom);
            if (r < 0) {                                     /* the cache started over: the strike too */
                st = StrikeFor(port, &why);
                if (st == NULL) { txs.busy = 0; acc.textWhy[why]++; TextToRom(count, textAddr, numer, denom); return; }
                goto again;
            }
            if (r == 0) { txs.busy = 0; acc.textWhy[T_OVERFLOW]++; TextToRom(count, textAddr, numer, denom); return; }
        }
        gidx[i] = (unsigned short)r;
        g = &glyphs[r];
        if (g->width != 0) {
            gl = port->pnLoc.h + total + g->left; gt = port->pnLoc.v - st->base + g->top;
            gr = gl + ((i == count - 1) ? g->wend : g->width); gb = gt + g->rows;
            if (!any) { ink.left = gl; ink.top = gt; ink.right = gr; ink.bottom = gb; any = 1; }
            else { if (gl < ink.left) ink.left = gl; if (gt < ink.top) ink.top = gt; if (gr > ink.right) ink.right = gr; if (gb > ink.bottom) ink.bottom = gb; }
        }
        total += g->adv;
    }
    p0 = port->pnLoc;
    port->pnLoc.h = p0.h + total;                            /* the pen moves whether or not anything is visible */
    if (any && SectRect(&ink, &(**port->clipRgn).rgnBBox, &d) && SectRect(&d, &(**port->visRgn).rgnBBox, &d) &&
        SectRect(&d, &scr.bounds, &d)) {
        pix = (unsigned long)((port->txMode == 3) ? port->bkColor : port->fgColor);
        pat = scr.nib ? ((((pix & 15) << 4) | (pix & 15)) << 24) : (scr.bpp == 1) ? ((pix & 0xFF) << 24) : ((pix & 0xFFFF) << 16);
        ShieldRect(&d, &scr);
        x = p0.h;
        for (i = 0; i < count; i++) {
            g = &glyphs[gidx[i]];
            if (g->width != 0) {
                gl = x + g->left; gt = p0.v - st->base + g->top; gb = gt + g->rows;
                gr = gl + ((i == count - 1) ? g->wend : g->width);   /* the last glyph as the ROM cuts it */
                cl = gl > d.left ? gl : d.left;   ct = gt > d.top ? gt : d.top;
                cr = gr < d.right ? gr : d.right; cb = gb < d.bottom ? gb : d.bottom;
                if (cl < cr && ct < cb) {
                    tb = (short)(g->tbit + (cl - gl));
                    src = g->vram + (unsigned long)(ct - gt) * g->tbytes + (unsigned long)(tb >> 3);
                    if (scr.nib) {                       /* 4 bit (version 8): the nibble template on the packed screen, a byte
                                                            template on the shadow - the core's blitter has both since M6-nibtpl;
                                                            version 10: one command with the shadow pass (dst2) on a core with it */
                        short px0 = (short)(cl - scr.bounds.left), px1 = (short)(cr - scr.bounds.left);
                        dst = scr.off + (unsigned long)(ct - scr.bounds.top) * scr.rowBytes + (unsigned long)(px0 >> 1);
                        BltTemplateX(src, g->tbytes, (unsigned short)(((tb & 7) + (cr - cl) + 7) >> 3),
                                     (unsigned short)((tb & 7) | ((px0 & 1) ? BLT_TCTRL_ODDS : 0) | ((px1 & 1) ? BLT_TCTRL_ODDE : 0) |
                                                      (acc.hwDst2 ? BLT_TCTRL_DST2 : 0)),
                                     dst, scr.rowBytes, (unsigned short)(((px1 - 1) >> 1) - (px0 >> 1) + 1), (unsigned short)(cb - ct), pat, 0,
                                     Shadow(&scr, cl, ct), scr.pitch);
                        if (!acc.hwDst2)
                            BltTemplate(src, g->tbytes, (unsigned short)(((tb & 7) + (cr - cl) + 7) >> 3), (unsigned short)(tb & 7),
                                        Shadow(&scr, cl, ct), scr.pitch, (unsigned short)(cr - cl), (unsigned short)(cb - ct), (pix & 15) << 24, 1);
                    } else {
                        dst = scr.off + (unsigned long)(ct - scr.bounds.top) * scr.rowBytes + (unsigned long)(cl - scr.bounds.left) * scr.bpp;
                        BltTemplate(src, g->tbytes, (unsigned short)(((tb & 7) + (cr - cl) + 7) >> 3), (unsigned short)(tb & 7),
                                    dst, scr.rowBytes, (unsigned short)((cr - cl) * scr.bpp), (unsigned short)(cb - ct), pat, scr.bpp);
                    }
                    nb++;
                }
            }
            x += g->adv;
        }
        BltWait();
        FlushBy(acc.flushSel - 1);
        ShowCursor();
        LOGOP(7, scr.off + (unsigned long)(d.top - scr.bounds.top) * scr.rowBytes, (d.right - d.left) * scr.bpp, d.bottom - d.top,
              ((unsigned long)count << 16) | (unsigned short)nb);
        acc.txBlits += nb;
    } else
        acc.textWhy[T_EMPTY]++;
    txs.busy = 0;
    acc.textDone++;
    acc.textChars += (unsigned long)count;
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
#define FR_COLOR        (-260)    /* word (version 27): the ROM's colour setup ($2EC96) writes byte -$103 = "the foreground is not
                                     black" and byte -$104 = "the background is not white" (old ports: fgColor != blackColor,
                                     bkColor != whiteColor); BitBlt's dispatch ($2A84E) tests the WORD and takes the colourising
                                     table (+$28) when it is nonzero: the source's black pixels get the foreground, its white
                                     ones the background. The hilite copy's frame read $0001 here, the icon copies $0000
                                     (PatCheck 21:10, the block read over serial). GetPort cannot say it: the hook runs under
                                     the ROM's own port */

enum { B_OFF, B_INVERT, B_MODE, B_DST, B_DEPTH, B_PATTERN, B_SRC, B_SIZE };
enum { P_SHAPE, P_STRIDE, P_ROOM, P_WIDTH };   /* bbWhy2: why a pattern fill went to the ROM */

/* version 17 (2026-12-10): the x word of a pattern fill's ring entry = the coordinate bases, for the
   question whether the ROM's pattern row (MINRECT.top & 15, ROM $2A8A0) and the hook's (the device
   row & 15) can differ: MINRECT.top, the PixMap's bounds.top, MINRECT.left, bounds.left, a byte each */
#define PATPHASE(ds, mr) (((unsigned long)((mr)->top & 0xFF) << 24) | ((unsigned long)((ds)->bounds.top & 0xFF) << 16) | \
                          ((unsigned long)((mr)->left & 0xFF) << 8) | ((unsigned long)((ds)->bounds.left & 0xFF)))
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
/* one pattern row's run: the `cnt` lines from byte `dst`, `stride` apart, `w` bytes wide, the row
   `row` (`plen` bytes, its byte `ph` at the first destination byte): a BPP-4 fill when the row
   repeats within four bytes, else a copy from the scratch row at `src` (stride 0); `mask` keeps
   the other bits of every destination byte ($FF = none) */
static void PatRun(unsigned long dst, short stride, unsigned short w, unsigned short cnt, const unsigned char *row,
                   int plen, int ph, int fits, unsigned long src, int inv, int rop, unsigned short mask)
{
    if (fits) {
        unsigned long pat = (((unsigned long)row[ph & (plen - 1)] << 24) | ((unsigned long)row[(ph + 1) & (plen - 1)] << 16) |
                             ((unsigned long)row[(ph + 2) & (plen - 1)] << 8) | row[(ph + 3) & (plen - 1)]) ^ (inv ? 0xFFFFFFFFUL : 0);
        BltFillM(dst, stride, w, cnt, pat, 4, (unsigned short)rop, mask);
    } else
        BltCopyM(src + (unsigned long)(ph & (plen - 1)), 0, dst, stride, w, cnt, (unsigned short)rop, mask);
}

/* a packed pattern row's pixels as bytes (the shadow's row), the inversion applied */
static void NibExpand(const unsigned char *row, int prow, int inv, unsigned char *er)
{
    int k;
    for (k = 0; k < prow; k++) {
        er[2 * k]     = (unsigned char)((row[k] >> 4) ^ (inv ? 15 : 0));
        er[2 * k + 1] = (unsigned char)((row[k] & 15) ^ (inv ? 15 : 0));
    }
}

/* 4 bit (version 7, 2026-11-15): a pattern row of 8 pixels is prow = 4 packed bytes, so on the
   packed screen every row is the BPP-4 strided fill (the ROM's expansion is aligned to the
   PixMap's origin by device BYTE: byte b of a line holds pattern pixels 2b, 2b+1), with the half
   bytes at odd edges through the mask; the shadow's row is the nibbles as bytes (2 * prow), a
   fill when it repeats within four bytes (gray, the period-2 rows), else - and for every row
   with a longer period - the scratch rows behind the screen, the packed rows first, then the
   expanded ones (the expander does not mirror writes beyond the screen's size). The ROM's own
   4-bit dither takes 3.5x its 8-bit time (QDBench 24.4 ms for 400x300 against 6.9), the
   largest cost of a 16-colour desktop. */
static int PatFillNib(const Scr *ds, const Rect *mr, const unsigned char *xp, int n, int prow, int *why, int rop, int inv)
{
    int rows, i, j, k, y, cnt, top, bot, px0, px1, dbx, bl, be, elen, fitsP = 1, fitsS = 1;
    unsigned long sP, sS, wb = 0, need, scr = 0, end, dst, sh;
    unsigned char xr = inv ? 0xFF : 0, er[16];

    if (prow < 4 || prow > 8 || (prow & (prow - 1)) != 0 || n < prow || (n & (prow - 1)) != 0) { *why = P_SHAPE; return 0; }
    rows = n / prow;
    if ((rows & (rows - 1)) != 0 || rows > 64) { *why = P_SHAPE; return 0; }
    sP = (unsigned long)rows * ds->rowBytes;
    sS = (unsigned long)rows * ds->pitch;
    if (sP > 32767 || sS > 32767) { *why = P_STRIDE; return 0; }
    elen = 2 * prow;
    px0 = mr->left - ds->bounds.left; px1 = mr->right - ds->bounds.left;
    dbx = px0 >> 1; bl = px0 & 1; be = (px1 >> 1) - dbx;
    top = mr->top - ds->bounds.top;
    bot = mr->bottom - ds->bounds.top;

    for (i = 0; i < rows; i++) {
        for (j = 4; j < prow; j++) if (xp[i * prow + j] != xp[i * prow + (j & 3)]) { fitsP = 0; break; }
        NibExpand(xp + i * prow, prow, inv, er);
        for (j = 4; j < elen; j++) if (er[j] != er[j & 3]) { fitsS = 0; break; }
    }

    if (!fitsP || !fitsS) {                         /* the scratch rows: packed at scr, expanded at scr + rows * wb */
        wb = ((unsigned long)(px1 - px0) + elen + 15) & ~15UL;   /* a packed row needs (be + 1) + prow, fewer */
        end = ds->off + (unsigned long)ds->rowBytes * (ds->bounds.bottom - ds->bounds.top);
        if (acc.pcN == (unsigned long)n && acc.pcRow == ((unsigned long)prow | 0x8000UL) && acc.pcWb >= wb && acc.pcScr >= end) {
            for (k = 0; k < n; k++) if (acc.pc[k] != (unsigned char)(xp[k] ^ xr)) break;
            if (k == n) { wb = acc.pcWb; scr = acc.pcScr; goto cached; }
        }
        need = 2UL * rows * wb;
        if (px1 - px0 > 8000) { *why = P_WIDTH; return 0; }
        if (need > 0x1F0000UL || 0x1F0000UL - need < end) { *why = P_ROOM; return 0; }
        scr = (0x1F0000UL - need) & ~15UL;
        for (i = 0; i < rows; i++) {
            volatile unsigned long *vp = (volatile unsigned long *)(VRAM_BASE + scr + (unsigned long)i * wb);
            volatile unsigned long *vs = (volatile unsigned long *)(VRAM_BASE + scr + (unsigned long)(rows + i) * wb);
            const unsigned char *row = xp + i * prow;
            NibExpand(row, prow, inv, er);
            for (j = 0; j < (int)wb; j += 4) {
                *vp++ = (((unsigned long)row[j & (prow - 1)] << 24) | ((unsigned long)row[(j + 1) & (prow - 1)] << 16) |
                        ((unsigned long)row[(j + 2) & (prow - 1)] << 8) | row[(j + 3) & (prow - 1)]) ^ (inv ? 0xFFFFFFFFUL : 0);
                *vs++ = ((unsigned long)er[j & (elen - 1)] << 24) | ((unsigned long)er[(j + 1) & (elen - 1)] << 16) |
                        ((unsigned long)er[(j + 2) & (elen - 1)] << 8) | er[(j + 3) & (elen - 1)];
            }
        }
        for (k = 0; k < n; k++) acc.pc[k] = (unsigned char)(xp[k] ^ xr);
        acc.pcN = (unsigned long)n; acc.pcRow = (unsigned long)prow | 0x8000UL; acc.pcWb = wb; acc.pcScr = scr;
    cached: ;
    }

    for (i = 0; i < rows; i++) {
        const unsigned char *row = xp + i * prow;
        unsigned long srcP = scr + (unsigned long)i * wb, srcS = scr + (unsigned long)(rows + i) * wb;
        y = top + ((i - mr->top) & (rows - 1));     /* version 23: the local row (see PatFill) */
        if (y >= bot) continue;
        cnt = (bot - y + rows - 1) / rows;
        dst = ds->off + (unsigned long)y * ds->rowBytes + (unsigned long)dbx;
        if (bl) PatRun(dst, (short)sP, 1, (unsigned short)cnt, row, prow, dbx, fitsP, srcP, inv, rop, 0x0F);
        if (be > bl) PatRun(dst + bl, (short)sP, (unsigned short)(be - bl), (unsigned short)cnt, row, prow, dbx + bl, fitsP, srcP, inv, rop, 0xFF);
        if (px1 & 1) PatRun(dst + be, (short)sP, 1, (unsigned short)cnt, row, prow, dbx + be, fitsP, srcP, inv, rop, 0xF0);
        NibExpand(row, prow, inv, er);
        sh = SHADOW_OFF + (unsigned long)y * ds->pitch + (unsigned long)px0;
        PatRun(sh, (short)sS, (unsigned short)(px1 - px0), (unsigned short)cnt, er, elen, px0, fitsS, srcS, 0, rop, 0xFF);
    }
    LOGOPR((fitsP && fitsS) ? 5 : 6, rop, inv, ds->off + (unsigned long)top * ds->rowBytes + dbx, px1 - px0, bot - top, PATPHASE(ds, mr));
    if (fitsP && fitsS) acc.bbPatFill++; else acc.bbPatCopy++;
    return 1;
}

static int PatFill(const Scr *ds, const Rect *mr, const unsigned char *xp, int n, int prow, int *why, int rop, int inv)
{
    int rows, i, j, k, w, dbx, top, bot, y, cnt, fits = 1;
    unsigned long dst, stride, pat, wb, need, scr, end;
    unsigned char xr = inv ? 0xFF : 0;              /* 2026-11-14: a notPat* mode inverts the pattern first */

    if (ds->nib) return PatFillNib(ds, mr, xp, n, prow, why, rop, inv);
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
            for (k = 0; k < n; k++) if (acc.pc[k] != (unsigned char)(xp[k] ^ xr)) break;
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
                *vp++ = (((unsigned long)row[j & (prow - 1)] << 24) | ((unsigned long)row[(j + 1) & (prow - 1)] << 16) |
                        ((unsigned long)row[(j + 2) & (prow - 1)] << 8) | row[(j + 3) & (prow - 1)]) ^ (inv ? 0xFFFFFFFFUL : 0);
        }
        for (k = 0; k < n; k++) acc.pc[k] = (unsigned char)(xp[k] ^ xr);
        acc.pcN = (unsigned long)n; acc.pcRow = (unsigned long)prow; acc.pcWb = wb; acc.pcScr = scr;
    cached: ;
    }

    for (i = 0; i < rows; i++) {
        y = top + ((i - mr->top) & (rows - 1));     /* the first line of the rect with this pattern row: the ROM aligns the rows to
                                                       the port's LOCAL origin (EXPAT[MINRECT.top & 15] at $2A89E), not to the device -
                                                       a window at an odd y drew every hook dither one row off (version 23, 2026-12-10) */
        if (y >= bot) continue;
        cnt = (bot - y + rows - 1) / rows;
        dst = ds->off + (unsigned long)y * ds->rowBytes + (unsigned long)dbx;
        if (fits) {
            const unsigned char *row = xp + i * prow;
            pat = (((unsigned long)row[dbx & (prow - 1)] << 24) | ((unsigned long)row[(dbx + 1) & (prow - 1)] << 16) |
                  ((unsigned long)row[(dbx + 2) & (prow - 1)] << 8) | row[(dbx + 3) & (prow - 1)]) ^ (inv ? 0xFFFFFFFFUL : 0);
            BltFillR(dst, (short)stride, (unsigned short)w, (unsigned short)cnt, pat, 4, (unsigned short)rop);
        } else
            BltCopyR(scr + (unsigned long)i * wb + (unsigned long)(dbx & (prow - 1)), 0, dst, (short)stride,
                    (unsigned short)w, (unsigned short)cnt, (unsigned short)rop);
    }
    LOGOPR(fits ? 5 : 6, rop, inv, ds->off + (unsigned long)top * ds->rowBytes + dbx, w, bot - top, PATPHASE(ds, mr));
    if (fits) acc.bbPatFill++; else acc.bbPatCopy++;
    return 1;
}

static unsigned long BitBltC0(void *fp, const Rect *srcR, const Rect *dstR, const PixMap *sp, const PixMap *dp);
unsigned long BitBltC(void *fp, const Rect *srcR, const Rect *dstR, const PixMap *sp, const PixMap *dp)
{
    unsigned long r;
    Scr t;
    int sh = 0;
    if (acc.bbShield && PixScreen(dp, &t)) {         /* version 15: the cursor shielded over the rect (the ROM's region
                                                        painter does not do it for us; StdRect's caller did already) */
        Rect mr = *(const Rect *)((const char *)fp + FR_MINRECT);
        ShieldRect(&mr, &t); sh = 1;
    }
    r = BitBltC0(fp, srcR, dstR, sp, dp);
    if (r != 0 && acc.syncEnd == 2) BltWait();   /* version 14: the ROM's BitBlt waits for the blitter */
    if (sh) ShowCursor();
    return r;
}
static unsigned long BitBltC0(void *fp, const Rect *srcR, const Rect *dstR, const PixMap *sp, const PixMap *dp)
{
    Scr ds, ss;
    Rect mr;
    short mode, dshift, w, h, st, sl;
    int i, n = 0, why = -1, prow = 0, solid = 1, pwhy = 0, g, rop, inv, ramsrc = 0, ns = 1, si;
    unsigned long pix = 0, pat = 0, dst, src;
    const unsigned char *xp = NULL;
    Rect spn[RG_SPANS];                                   /* version 29: the rectangles drawn - MINRECT, or the regions' spans */

    acc.bbCalls++;
    mode = FR_W(fp, FR_LOCMODE);
    dshift = FR_W(fp, FR_DSTSHIFT);
    mr = *(const Rect *)((const char *)fp + FR_MINRECT);
    spn[0] = mr;
    /* 2026-11-14: the transfer mode's parts - bit 3 pattern (else the source), bit 2 "not"
       (the pattern or source inverted first: the board's inverts are notPatXor, mode 14),
       bits 1:0 the operation (copy, Or, Xor, Bic) = the blitter's ROP on a core that has it.
       The ROM's INVERTFLAG must agree with bit 2 (what else it could mean is unknown). A
       source cannot be inverted by the blitter: the notSrc* modes stay with the ROM. */
    rop = mode & 3;
    inv = (mode & 4) != 0;
    if (!acc.enabled) why = B_OFF;
    else if ((FR_L(fp, FR_INVERTFLAG) != 0) != inv) why = B_INVERT;
    else if ((mode & ~15) != 0) why = B_MODE;
    else if (!acc.hwRop && (rop != 0 || inv)) why = (inv ? B_INVERT : B_MODE);
    else if (inv && !(mode & 8)) why = B_INVERT;
    else if (!PixScreen(dp, &ds)) why = B_DST;
    else if ((dshift == 3 ? 1 : dshift == 4 ? 2 : 0) != ds.bpp) why = B_DEPTH;
    else if (mr.right <= mr.left || mr.bottom <= mr.top || mr.right - mr.left > 4000) why = B_SIZE;
    if (why < 0 && (mode & 8)) {                         /* a fill: one pixel value in the expansion? */
        xp = (const unsigned char *)FR_L(fp, FR_EXPAT);
        prow = FR_W(fp, FR_PATROW);
        n = FR_W(fp, FR_PATVMASK) + 1;
        if (prow == 0) { prow = 4; n = 64; }             /* PATROW 0 = "one longword per row", and the ROM's BitBlt (Quadra 800 ROM $2A89E)
                                                            then IGNORES PATVMASK: the line y takes longword EXPAT[y & 15], so the expansion
                                                            is always 16 longwords. PATVMASK is 63 at 8 bit (PatCheck 2026-11-07) but 0 at
                                                            4 bit, where "PATVMASK + 1" gave one row for every line (PatCheck 2026-11-15) */
        /* the expansion must be readable RAM. The bound was MemTop ($108) from the review of
           2026-11-07 until 2026-11-09: on a running System 7.5 that is $37E7C0, far below the
           application heaps ($038Fxxxx here), so every application's dither went back to the
           ROM (QDBench FillRect gray 6944 us with and without the extension) and only the
           system heap's patterns passed. Now the top of the logical RAM, taken at install. */
        g = (xp == NULL || (unsigned long)xp < 0x1000UL) ? 0 : ((unsigned long)xp + n > acc.ramTop) ? 1 :
            (n < (ds.nib ? 1 : ds.bpp)) ? 2 : (n > 512) ? 3 : -1;
        if (g >= 0) {
            why = B_PATTERN;
            acc.bbGate[g]++;
            acc.bbGateSmp[0] = (unsigned long)xp; acc.bbGateSmp[1] = (unsigned long)n; acc.bbGateSmp[2] = (unsigned long)prow;
        } else if (ds.nib) {                               /* 4 bit: one pixel value = every byte the same nibble twice */
            for (i = 0; i < n; i++) if (xp[i] != xp[0]) { solid = 0; break; }
            if ((xp[0] >> 4) != (xp[0] & 15)) solid = 0;
            if (solid) pix = xp[0] & 15;                   /* the expansion is already inverted for a not- mode (version 21) */
        } else {
            for (i = 0; i < n; i++) if (xp[i] != xp[i % ds.bpp]) { solid = 0; break; }
            if (solid) { pix = (ds.bpp == 1) ? xp[0] : (((unsigned long)xp[0] << 8) | xp[1]);
                         pat = (ds.bpp == 1) ? (pix << 24) : (pix << 16); }
        }
    }
    if (why < 0 && !(mode & 8)) {                        /* a copy: screen to screen, same depth */
        acc.cpySmp[0] = (unsigned long)fp; acc.cpySmp[1] = pstack[0] ? pstack[1] : 0;   /* version 26: recorded BEFORE the read */
        acc.cpySmp[2] = (unsigned long)sp; acc.cpySmp[3] = (unsigned long)dp;
        if ((unsigned long)fp >= 0x1260UL && (unsigned long)fp < acc.ramTop && ((unsigned long)fp & 1) == 0)
            CopyLongs(acc.cpyFrm, (const char *)fp - 0x260, 128);   /* version 25: the frame (the ROM's BitBlt uses down to -$250), for
                                                                       PatCheck's diff. PatCheck died in the first GWorld copy's snapshot
                                                                       twice (19:20 an address error reading from -0x470, 20:30 a bus
                                                                       error from -0x260; nothing of that copy was logged): version 26
                                                                       reads only a frame inside the RAM and keeps the pointer above */
        if (FR_W(fp, FR_COLOR) != 0) { why = B_SRC; acc.bbColor++; }   /* version 27: the ROM would colourise the source (the frame's
                                                              own flag; version 22 asked GetPort, which is the ROM's port under
                                                              the hook, and refused every copy from a colour port) */
        else if (!PixScreen(sp, &ss)) {
            /* ram-copy (version 9): a source in the RAM - an offscreen buffer, a game's frame - of the
               destination's depth and colour table goes through the blitter's copy from RAM */
            if (!acc.hwRam) why = B_SRC;
            else if (sp == NULL || (sp->rowBytes & 0x8000) == 0 || (unsigned long)sp->baseAddr < 0x1000UL ||
                     (unsigned long)sp->baseAddr + (unsigned long)(sp->rowBytes & 0x3FFF) * (unsigned long)(sp->bounds.bottom - sp->bounds.top) > acc.ramTop)
                { why = B_SRC; acc.rcWhy[0]++; }
            else if (sp->pixelSize != dp->pixelSize || FR_W(fp, FR_SRCSHIFT) != dshift) { why = B_DEPTH; acc.rcWhy[1]++; }
            else if (ds.nib) { why = B_DEPTH; acc.rcWhy[3]++; }
            else if (dp->pixelSize <= 8 && (sp->pmTable == NULL || dp->pmTable == NULL || (**sp->pmTable).ctSeed != (**dp->pmTable).ctSeed))
                { why = B_SRC; acc.rcWhy[2]++; }
            else {
                ramsrc = 1;
                ss.off = (unsigned long)sp->baseAddr; ss.rowBytes = sp->rowBytes & 0x3FFF; ss.bpp = ds.bpp; ss.nib = 0;
                ss.bounds = sp->bounds; ss.pitch = 0;
            }
        }
        else if (FR_W(fp, FR_SRCSHIFT) != dshift || ss.bpp != ds.bpp || ss.nib != ds.nib) why = B_DEPTH;
        else if (ds.nib && ((srcR->left ^ dstR->left) & 1)) { why = B_DEPTH; acc.nibOdd++; }   /* a nibble shift */
    }
    {   /* version 20: the regions of the call (the frame's arguments) - recorded for pattern fills, and a
           non-rectangular one refused when the class is on: the ROM's BitBlt applies its runs */
        RgnHandle ra = *(RgnHandle *)((char *)fp + 0x12), rb = *(RgnHandle *)((char *)fp + 0x0E), rc = *(RgnHandle *)((char *)fp + 0x0A);
        int nonrect = 0, k;
        RgnHandle hs[3]; hs[0] = ra; hs[1] = rb; hs[2] = rc;
        if (why < 0 && (mode & 8) && !solid) {
            unsigned long *f = acc.bbFrm[acc.bbFrmN++ & 7];
            f[0] = ((unsigned long)(unsigned short)FR_W(fp, -2) << 16);
            for (k = 0; k < 3; k++) { f[1 + k] = (unsigned long)hs[k];
                if ((unsigned long)hs[k] > 0x1000UL && (unsigned long)hs[k] < acc.ramTop && (unsigned long)*hs[k] > 0x1000UL && (unsigned long)*hs[k] < acc.ramTop)
                    f[0] |= ((unsigned long)((**hs[k]).rgnSize & 0x1F)) << (5 * k); }
        }
        for (k = 0; k < 3; k++)
            if ((unsigned long)hs[k] > 0x1000UL && (unsigned long)hs[k] < acc.ramTop && (unsigned long)*hs[k] > 0x1000UL && (unsigned long)*hs[k] < acc.ramTop && (**hs[k]).rgnSize != 10) nonrect = 1;
        if (why < 0 && nonrect) {
            /* version 29 (2026-12-11): the call's rectangles - rgnA, rgnB, rgnC and MINRECT intersected, as a list of
               spans drawn one by one below. Version 28 counted them over a Finder session: 407 of 1064 _BitBlt calls
               carried a region, 361 of those were ONE rectangle (a window's visRgn trimmed by a neighbour or the
               desktop's rounded corner), 44 two to four, 2 five to sixteen, none more, none with two non-rect regions,
               and none disjoint (the walker's coordinates are the frame's). Refused (bbRgn, why B_OFF): more than
               RG_SPANS spans, an unreadable or oversized region or more than RG_MAXX points in a row (rgnHist[5]),
               the class off (opMask bit 6, the monitor's key 7: off = versions 20..28's refusal), nothing left (the
               ROM finds nothing either), and a screen copy of more than one span whose source overlaps MINRECT (the
               spans' order would matter; rgnHist[7]). The widest span goes first for a pattern fill (below) */
            int nn = 0;
            for (k = 0; k < 3; k++) if (RgnOk(hs[k]) && (**hs[k]).rgnSize != 10) nn++;
            if (nn >= 2) acc.rgnHist[6]++;
            ns = RgnSpans(hs, &mr, spn, RG_SPANS);
            acc.rgnHist[ns < 0 ? 5 : ns == 0 ? 0 : ns == 1 ? 1 : ns <= 4 ? 2 : ns <= 16 ? 3 : 4]++;
            if (ns <= 0 || !(acc.opMask & 64)) { acc.bbRgn++; why = B_OFF; }
            else if (ns > 1 && !(mode & 8) && !ramsrc) {
                Rect so, ov;
                so.left = (short)(mr.left + (srcR->left - dstR->left));   so.right = (short)(mr.right + (srcR->left - dstR->left));
                so.top = (short)(mr.top + (srcR->top - dstR->top));       so.bottom = (short)(mr.bottom + (srcR->top - dstR->top));
                if (SectR(&so, &mr, &ov)) { acc.rgnHist[7]++; acc.bbRgn++; why = B_OFF; }
            }
            if (why >= 0) ns = 1;
        }
    }
    if (why < 0) {                                       /* version 16: the per-class switches (the bisect) */
        if (mode & 8) { if (!(acc.opMask & (solid ? 1 : 2))) why = B_OFF; }
        else if (!(acc.opMask & (ramsrc ? 8 : 4))) why = B_OFF;
    }
    if (why >= 0) {
        acc.bbWhy[why]++;
        {   /* version 13: every refusal into the long ring too - kind $20 + the reason, the mode in the rop/inv
               byte, the destination's baseAddr (the screen or not), where and how big (the Finder marquee question:
               who drew what; ctxdump.py prints them as "ref") */
            unsigned long *_x = acc.xlog[acc.xlogN & 1023];
            _x[0] = 0x20UL | (unsigned long)why | ((unsigned long)(mode & 0xFF) << 8);
            _x[1] = (dp != NULL) ? (unsigned long)dp->baseAddr : 0;
            _x[2] = ((unsigned long)(unsigned short)mr.left << 16) | (unsigned short)mr.top;
            _x[3] = ((unsigned long)(unsigned short)(mr.right - mr.left) << 16) | (unsigned short)(mr.bottom - mr.top);
            acc.xlogN++;
        }
        if (why == B_INVERT || why == B_MODE || why == B_SRC || why == B_DEPTH) {   /* on the screen: what a raster operation would win */
            Scr t;
            if (PixScreen(dp, &t)) {
                unsigned long *q = acc.bbRing[acc.bbRingN++ & 15];
                acc.bbModes[mode & 63]++;
                q[0] = ((unsigned long)why << 24) | (((unsigned long)FR_W(fp, FR_SRCSHIFT) & 0xFF) << 16) | (unsigned short)mode;
                q[1] = (unsigned long)FR_L(fp, FR_INVERTFLAG);
                q[2] = (unsigned long)sp;
                q[3] = *(unsigned long *)((char *)fp + 4);
                q[4] = ((unsigned long)(unsigned short)(mr.right - mr.left) << 16) | (unsigned short)(mr.bottom - mr.top);
            }
        }
        return acc.oldBitBlt;
    }

    if (!(mode & 8)) {                                   /* a copy: the source rect, clipped like the destination (every span's source lies inside it) */
        st = (short)(mr.top + (srcR->top - dstR->top));
        sl = (short)(mr.left + (srcR->left - dstR->left));
        if (sl < ss.bounds.left || st < ss.bounds.top || sl + (mr.right - mr.left) > ss.bounds.right || st + (mr.bottom - mr.top) > ss.bounds.bottom) {
            acc.bbWhy[B_SRC]++; return acc.oldBitBlt;
        }
    }
    if (ns > 1 && (mode & 8) && !solid) {                /* version 29: the widest span first - PatFill's room and width checks are then the
                                                            widest one's and a refusal happens before anything is drawn; the scratch rows it
                                                            lays out serve every narrower span (the cache keeps the widest) */
        int wide = 0; Rect t;
        for (si = 1; si < ns; si++) if (spn[si].right - spn[si].left > spn[wide].right - spn[wide].left) wide = si;
        t = spn[0]; spn[0] = spn[wide]; spn[wide] = t;
    }
    for (si = 0; si < ns; si++) {
        Rect r = spn[si];
        w = (short)((r.right - r.left) * ds.bpp);
        h = (short)(r.bottom - r.top);
        dst = ds.off + (unsigned long)(r.top - ds.bounds.top) * ds.rowBytes + (unsigned long)(r.left - ds.bounds.left) * ds.bpp;
        if ((mode & 8) && !solid) {
            /* version 21 (2026-12-10): the expansion is taken AS IT IS for a not- mode too. The ROM's expander
               inverts the pattern into EXPAT for notPatCopy..notPatBic (INVERTFLAG is read at ROM $2A86A and
               used by the SOURCE path only; the pattern path at $2A89E takes EXPAT[MINRECT.top & 15] unchanged),
               so the hook's own inversion since 2026-11-14 (hwRop) made every not- pattern fill the pattern's
               complement: the Finder's gray notPatXor marquee was drawn by the hook and erased by the ROM
               (or the other way round) wherever one of the two calls was refused, and the two XORs did not
               cancel - the 'marquee pieces' of 2026-12-09. PatCheck 18:17: the tiny rect's bytes 00 FF 00
               against the ROM's FF 00 FF, the frame's expansion $00FF00FF... with LOCMODE 14. */
            int ok = PatFill(&ds, &r, xp, n, prow, &pwhy, rop, 0);
            if (si == 0) {
                CopyLongs(acc.psm[ok], (const char *)fp - 152, 9);
                CopyLongs(acc.psm[ok] + 9, xp, n >= 64 ? 16 : (n + 3) / 4);   /* never past the expansion (review 2026-11-07) */
                if (!ok) { acc.bbWhy[B_PATTERN]++; acc.bbWhy2[pwhy & 3]++; return acc.oldBitBlt; }
                acc.bbRet[acc.bbRetN++ & 7] = pstack[0] ? *(unsigned long *)pstack[1] : 0;   /* version 19: the caller (the trap's return) */
            }
        } else if (mode & 8) {
            LOGOPR(3, rop, inv, dst, w, h, pat);
            if (ds.nib) NibFill(&ds, r.left, r.top, r.right, r.bottom, pix, (unsigned short)rop);
            else BltFillR(dst, ds.rowBytes, (unsigned short)w, (unsigned short)h, pat, ds.bpp, (unsigned short)rop);
        } else {
            st = (short)(r.top + (srcR->top - dstR->top));
            sl = (short)(r.left + (srcR->left - dstR->left));
            src = ss.off + (unsigned long)(st - ss.bounds.top) * ss.rowBytes + (unsigned long)(sl - ss.bounds.left) * ss.bpp;
            LOGOPR(ramsrc ? 8 : 4, rop, 0, dst, w, h, src);
            if (ramsrc)                                  /* ram-copy: the RAM address is the source, top-down (no overlap) */
                BltRamCopy(src, ss.rowBytes, dst, ds.rowBytes, (unsigned short)w, (unsigned short)h, (unsigned short)rop, (int)acc.hwRamPush);
            else if (ds.nib)
                NibCopy(&ss, sl, st, &ds, r.left, r.top, (short)(r.right - r.left), h, (unsigned short)rop);
            else if (dst > src)
                BltCopyR(src + (unsigned long)(h - 1) * ss.rowBytes, (short)-ss.rowBytes,
                        dst + (unsigned long)(h - 1) * ds.rowBytes, (short)-ds.rowBytes, (unsigned short)w, (unsigned short)h, (unsigned short)rop);
            else
                BltCopyR(src, ss.rowBytes, dst, ds.rowBytes, (unsigned short)w, (unsigned short)h, (unsigned short)rop);
        }
    }
    if ((mode & 8) && solid) acc.bbFill++;
    else if (!(mode & 8)) { acc.bbCopy++; if (ramsrc) acc.rcCopies++; }
    if (ns > 1) { acc.rgnSpans[0]++; acc.rgnSpans[1] += (unsigned long)ns; }
    if (rop) acc.bbRop[rop]++;
    BltWait();
    FlushBy(acc.flushSel - 1);
    return 0;
}

/* The hook's own stack (2026-11-07): QuickDraw enters _BitBlt at its deepest point, and Disk Copy
   6 runs its image work in Thread Manager threads with small stacks - with the INIT the mount
   bombed with a bus error (type 1), with the switch off too, so the hook's mere presence on the
   stack path was enough. Now the C code runs on a private 8 KB stack in this block (the system
   heap, locked): the entry saves the caller's SP, switches, and restores it on the way out. One
   level only: a nested call (an interrupt handler drawing while the hook runs) sees `nest`
   set and runs on the current stack. Interrupt frames land on whatever stack is current, so the
   private one has headroom for them.
   2026-11-09 (TextCheck died with error 28): the VBL handler's stack sniffer (ROM $A2AC: StkLowPt
   nonzero and SP below the application zone's end = SysError 28) must never see the private
   stack with StkLowPt set. The exits restored StkLowPt one instruction BEFORE they switched the
   stack back, the entries switched one instruction before they cleared it: a VBL in that gap
   killed the application (the frame on the private stack: PC = the instruction after the
   restore). Now the sniffer goes off before the switch and comes back after it. And only this
   file's C code runs on the private stack: a call the patches refuse goes to the ROM's procedure
   from the entry, on the caller's stack (QuickDraw measures its stack room against the
   application heap and sets StkLowPt itself when it borrows a heap block as a stack, ROM $3796A). */
unsigned long pstack[2048] = { 0, 0, 1, 0, 0 }; /* 8 KB, grows down from pstack + 2048; initialised data, not
                                               BSS (a flat resource has none): [0] = nest, [1] = the
                                               caller's SP, [2] nonzero so that the array is data,
                                               [3] = StkLowPt while the sniffer is off, [4] the hook's jump target (version 18) */

/* the trap's entry: EVERY register kept, A0 included (version 18, 2026-12-10: _BitBlt is QuickDraw's
   internal routine with a register interface, not a Pascal trap - a caller may hand it something in
   A0, and until now the wrapper jumped to the ROM through A0, so the ROM's routine got the wrapper's
   jump address instead; the Finder's marquee pieces with every class refused were the suspect).
   The jump target leaves the C code in D0 and reaches the ROM through the stack (push, rts), the
   registers restored from the saved frame with a displacement movem, the private stack switched
   back first. The frame and the four pointers go to C as before. */
__asm__(
    "    .text\n"
    "    .globl BitBltHook\n"
    "BitBltHook:\n"
    "    tst.l acc+8\n"                    /* switched off: straight to the ROM, no stack used */
    "    bne.s 0f\n"
    "    move.l acc+788,-(%sp)\n"         /* through the stack: A0 untouched */
    "    rts\n"
    "0:  tst.l pstack\n"
    "    bne.s 2f\n"                       /* nested: on the current stack */
    "    move.l #1,pstack\n"
    "    move.l 0x110,pstack+12\n"         /* the stack sniffer (StkLowPt, the VBL handler: SysError 28 when SP is below the */
    "    clr.l 0x110\n"                    /* application heap's end) goes off BEFORE the switch and comes back AFTER it */
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    movem.l %d0-%d7/%a0-%a6,-(%sp)\n" /* 15 registers, 60 bytes: pstack+8132 .. pstack+8191 */
    "    move.l %a5,-(%sp)\n"
    "    move.l %a4,-(%sp)\n"
    "    move.l %a3,-(%sp)\n"
    "    move.l %a2,-(%sp)\n"
    "    move.l %a6,-(%sp)\n"
    "    jsr BitBltC\n"
    "    lea (20,%sp),%sp\n"
    "    move.l %d0,pstack+16\n"           /* the target (0 = done) in the block's slot: nest is still set, so */
    "    movem.l (%sp),%d0-%d7/%a0-%a6\n"  /* no other entry uses the private stack or the slot meanwhile */
    "    movea.l pstack+4,%sp\n"           /* the caller's stack back, the sniffer, then the target onto it */
    "    move.l pstack+12,0x110\n"
    "    tst.l pstack+16\n"
    "    beq.s 1f\n"
    "    move.l pstack+16,-(%sp)\n"
    "    clr.l pstack\n"
    "    rts\n"                            /* = jmp to the ROM's routine */
    "1:  clr.l pstack\n"
    "    rts\n"
    "2:  movem.l %d0-%d7/%a0-%a6,-(%sp)\n" /* nested: on the current stack, the target below the frame */
    "    move.l %a5,-(%sp)\n"
    "    move.l %a4,-(%sp)\n"
    "    move.l %a3,-(%sp)\n"
    "    move.l %a2,-(%sp)\n"
    "    move.l %a6,-(%sp)\n"
    "    jsr BitBltC\n"
    "    lea (20,%sp),%sp\n"
    "    move.l %d0,-(%sp)\n"              /* (sp) target, 4(sp) the 15 registers, 64(sp) the trap's return */
    "    movem.l 4(%sp),%d0-%d7/%a0-%a6\n"
    "    tst.l (%sp)\n"
    "    beq.s 3f\n"
    "    move.l (%sp),60(%sp)\n"           /* the target in place of the last saved register */
    "    lea 60(%sp),%sp\n"
    "    rts\n"
    "3:  lea 64(%sp),%sp\n"
    "    rts\n");
extern void BitBltHook(void);

/* the StdRect / StdBits entries (Pascal: the arguments on the caller's stack, popped by the
   callee): with the switch off straight to the ROM's procedures; else the arguments and a
   pointer to an answer are copied onto the private stack and the C procedure called there (it
   pops its copy). Answer 0: done, the caller's arguments are removed on the way back; else the
   ROM's procedure gets the call as it came, on the caller's stack. Nested: on the current stack. */
__asm__(
    "    .text\n"
    "    .globl RectEntry\n"
    "RectEntry:\n"
    "    tst.l acc+8\n"
    "    bne.s 0f\n"
    "9:  movea.l acc+16,%a0\n"            /* the ROM's StdRect, the caller's stack and arguments as they came */
    "    jmp (%a0)\n"
    "0:  movea.l %sp,%a0\n"               /* a0 = caller's SP: (a0) return, 4(a0) r, 8(a0) verb */
    "    tst.l pstack\n"
    "    bne.s 2f\n"
    "    move.l #1,pstack\n"
    "    move.l 0x110,pstack+12\n"         /* the sniffer off, then the switch (see BitBltHook) */
    "    clr.l 0x110\n"
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    clr.l -(%sp)\n"                  /* the answer: 0 = done, else the ROM's */
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    pea 6(%sp)\n"
    "    jsr PATCHRECT\n"
    "    move.l (%sp)+,%d0\n"
    "    movea.l pstack+4,%sp\n"          /* the caller's stack first, then the sniffer */
    "    move.l pstack+12,0x110\n"
    "    clr.l pstack\n"
    "    bra.s 3f\n"
    "2:  clr.l -(%sp)\n"                  /* nested: on the current stack */
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    pea 6(%sp)\n"
    "    jsr PATCHRECT\n"
    "    move.l (%sp)+,%d0\n"
    "3:  tst.l %d0\n"
    "    bne.w 9b\n"
    "    movea.l (%sp)+,%a0\n"
    "    addq.l #6,%sp\n"
    "    jmp (%a0)\n"
    "    .globl BitsEntry\n"
    "BitsEntry:\n"
    "    tst.l acc+8\n"
    "    bne.s 0f\n"
    "9:  movea.l acc+20,%a0\n"
    "    jmp (%a0)\n"
    "0:  movea.l %sp,%a0\n"               /* (a0) return, 4 mask, 8 mode, 10 dstR, 14 srcR, 18 src */
    "    tst.l pstack\n"
    "    bne.s 2f\n"
    "    move.l #1,pstack\n"
    "    move.l 0x110,pstack+12\n"
    "    clr.l 0x110\n"
    "    move.l %sp,pstack+4\n"
    "    lea pstack+8192,%sp\n"
    "    clr.l -(%sp)\n"
    "    move.l 18(%a0),-(%sp)\n"
    "    move.l 14(%a0),-(%sp)\n"
    "    move.l 10(%a0),-(%sp)\n"
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    pea 18(%sp)\n"
    "    jsr PATCHBITS\n"
    "    move.l (%sp)+,%d0\n"
    "    movea.l pstack+4,%sp\n"
    "    move.l pstack+12,0x110\n"
    "    clr.l pstack\n"
    "    bra.s 3f\n"
    "2:  clr.l -(%sp)\n"
    "    move.l 18(%a0),-(%sp)\n"
    "    move.l 14(%a0),-(%sp)\n"
    "    move.l 10(%a0),-(%sp)\n"
    "    move.w 8(%a0),-(%sp)\n"
    "    move.l 4(%a0),-(%sp)\n"
    "    pea 18(%sp)\n"
    "    jsr PATCHBITS\n"
    "    move.l (%sp)+,%d0\n"
    "3:  tst.l %d0\n"
    "    bne.w 9b\n"
    "    movea.l (%sp)+,%a0\n"
    "    lea 18(%sp),%sp\n"
    "    jmp (%a0)\n"
    /* StdText: on the caller's stack (the ROM's text path may load a font); PatchText is a
       Pascal procedure and pops the 14 bytes of arguments itself */
    "    .globl TextEntry\n"
    "TextEntry:\n"
    "    tst.l acc+8\n"
    "    beq.s 0f\n"
    "    tst.l acc+1592\n"
    "    beq.s 0f\n"
    "    bra PATCHTEXT\n"
    "0:  movea.l acc+1588,%a0\n"
    "    jmp (%a0)\n");
extern void RectEntry(void);
extern void BitsEntry(void);
extern void TextEntry(void);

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

/* the offscreen 1-bit port of the text path: opened once, its two regions in the system heap */
static int TextPort(void)
{
    GrafPtr save, tp = &txs.port;
    THz z;
    GetPort(&save);
    z = GetZone();
    SetZone(*(THz *)0x2A6);                 /* SysZone */
    OpenPort(tp);
    SetZone(z);
    SetPort(save);
    if (tp->visRgn == NULL || tp->clipRgn == NULL) return 0;
    tp->portBits.baseAddr = (Ptr)txs.buf;
    tp->portBits.rowBytes = TB_LONGS * 4;
    SetRect(&tp->portBits.bounds, 0, 0, TB_W, TB_ROWS);
    tp->portRect = tp->portBits.bounds;
    RectRgn(tp->visRgn, &tp->portRect);
    RectRgn(tp->clipRgn, &tp->portRect);
    return rgnRect(tp->visRgn) && rgnRect(tp->clipRgn);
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
    /* 2026-11-14: a core with the ROP register sweeps the data cache's VRAM lines itself when a
       command ends - checked the same way (fresh after busy alone, nothing flushed), then no
       flush at all (flushSel 0 = FlushBy(-1)); an older core gets the flush trap as before */
    acc.hwRop = BltHasRop();
    acc.hwNib = BltHasNibTpl();                              /* the nibble template: text at 4 bit (M6-nibtpl) */
    acc.hwRam = BltHasRamCopy();                             /* the copy from RAM (M6-ramcopy): only with logical = physical */
    if (*(unsigned char *)0xCB2 == 0) acc.hwRam = 0;         /* MMU32Bit: 24-bit addressing */
    if (Gestalt(0x766D2020L /* 'vm  ' */, &resp) == noErr && (resp & 1)) acc.hwRam = 0;   /* virtual memory: logical != physical */
    acc.hwRamPush = acc.hwRam ? (unsigned long)BltHasRamPush() : 0;   /* one cache push a copy instead of a handshake a line */
    acc.hwDst2 = acc.hwNib ? (unsigned long)BltHasDst2() : 0;   /* the shadow pass (M6-dst2): one command a glyph at 4 bit */
    acc.nibText = acc.hwDst2;                                /* with two commands a glyph (no pass) 4-bit text loses to the ROM: off */
    if (acc.hwRop) {
        unsigned long ramProbe[8];
        if (FlushCheck(-1, 0x1F0000UL, ramProbe) == 1) acc.flushSel = 0;
        else { acc.hwRop = 0; acc.flushSel = DetectFlush(); }
    } else acc.flushSel = DetectFlush();
    if (acc.flushSel == 0 && !acc.hwRop) { acc.exitWhy = X_NOFLUSH; return; }   /* no candidate both fresh and safe */
    MARK(0x0005, acc.flushSel);
    acc.oldRect = (StdRectProc)GetToolTrap(_StdRect);
    acc.oldBits = (StdBitsProc)GetToolTrap(_StdBits);
    MARK(0x0006, acc.oldRect);
    MARK(0x0007, acc.oldBits);
    MARK(0x0008, PatchRect);
    SetToolTrap(_StdRect, (void *)RectEntry);
    SetToolTrap(_StdBits, (void *)BitsEntry);
    acc.ramTop = *(unsigned long *)0x10C;                        /* BufPtr; the logical RAM's size when Gestalt knows more */
    if (Gestalt(0x6C72616DL /* 'lram' */, &resp) == noErr && (unsigned long)resp > acc.ramTop) acc.ramTop = (unsigned long)resp;
    acc.oldBitBlt = (unsigned long)GetToolTrap(0x0300);          /* _BitBlt $AB00 */
    SetToolTrap(0x0300, (void *)BitBltHook);
    /* text: the template self-test and the offscreen port are prepared, the switch stays OFF.
       The board's QDBench (2026-11-09, 8 bit): 1 char 308 us with the ROM, 771 on this path;
       43 chars 1988 / 2040 - the ROM's whole StdText into the 1-bit port plus stage copy,
       shield, blit and cache flush cost ~460 us a call and save ~10 us a character. The
       monitor's `t`, TextCheck and QDBench switch it on (tplTest == 1 allows it). */
    acc.tplTest = TemplateCheck(acc.flushSel - 1, TX_STAGE, TX_TEST);
    if (acc.tplTest == 1 && !TextPort()) acc.tplTest = -100000;
    acc.textOn = (acc.tplTest == 1);                     /* on from the start since the glyph cache wins at
                                                            every length (QDBench 2026-11-15: 1 char 317 -> 164 us,
                                                            43 chars 1980 -> 749); the monitor's t switches it */
    acc.opMask = 127;                                    /* version 16: every class on; bit 6: regions drawn as spans (version 29; versions 20..28 refused them with the bit set) */
    acc.bbShield = 1;                                    /* version 15: the hook shields the cursor itself */
    acc.syncEnd = 2;                                     /* version 14: wait before a call goes to the ROM (1: at the end of every blit, 0: never) */
    acc.textMax = 12;                                    /* version 11 (2026-12-08): on the M9 cores the ROM's own
                                                            text is ~20x faster (QDBench at 8 bit: 43 chars ROM 90 us,
                                                            blitter 135; 10 chars 67 / 62) - longer strings go to the
                                                            ROM; the monitor's [ ] move the cap, 0 = none */
    MARK(0x000E, acc.tplTest);
    acc.oldText = (StdTextProc)GetToolTrap(_StdText);
    SetToolTrap(_StdText, (void *)TextEntry);
    MARK(0x0009, GetToolTrap(_StdRect));
    MARK(0x000A, NewGestaltSel(QD_GESTALT, (void *)GestaltQD));
    resp = 0;
    MARK(0x000B, Gestalt(QD_GESTALT, &resp));
    MARK(0x000C, resp);
    ShowIcon();
    MARK(0x000D, 0);
    acc.exitWhy = X_INSTALLED;
}
