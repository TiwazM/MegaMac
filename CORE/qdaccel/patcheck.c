/*
 * MegaMac: PatCheck (M6.3, 2026-11-07). Does the accelerator's pattern fill draw what the ROM
 * draws? For each test pattern and a set of rectangles at every alignment (x and y offsets
 * 0..8, odd widths), the rect is filled with the QDAccel extension switched OFF (the ROM's
 * dither), the screen's bytes under it are copied away, then filled with the extension ON (the
 * blitter) and the bytes compared. The patterns: gray, ltGray, dkGray (rows that repeat within
 * four bytes at 8 bit: the strided-fill path), a diagonal and a cross (period-8 rows: the
 * scratch-copy path), the same with a red foreground, and an RGB dither pattern (MakeRGBPat:
 * several pixel values). A failure says which pattern, rect and the first differing pixel.
 * The extension's switch is its state block's `enabled` (Gestalt 'MMqd'), as the monitor flips it.
 *
 * 2026-11-09: three lines for an OLD-STYLE GrafPort on the screen (OpenPort, drawn over this
 * window in global coordinates), which the extension takes since its version 4: PaintRect and
 * EraseRect in the eight classic colours, screen-to-screen CopyBits - each against the ROM,
 * with the number the blitter did (a refused call matches the ROM for free).
 *
 * 2026-11-14: the raster operations of extension version 5 on a core whose blitter has the
 * ROP register: InvertRect, PaintRect with the pen modes patOr / patXor / patBic (the cross
 * pattern) and CopyBits srcOr / srcXor / srcBic, each over a gray dither, against the ROM.
 */
#include <Multiverse.h>

typedef struct { unsigned long magic; long version; long enabled; } QDState;
#define CTX_L(off) (*(unsigned long *)((char *)st + (off)))
#define PATFILL 836          /* the state block's pattern counters (qdinit.c Ctx): strided fills, scratch copies */
#define PATCOPY 840
static QDState *st;
static WindowPtr win;
static GDHandle gd;
static unsigned char *base;
static short rb, bpp, nib;           /* nib: a 4-bit screen (2026-11-15), two pixels a byte; the compares take the packed bytes */
static Rect bounds;
static unsigned char *saved;          /* 256 KB from the heap: the widest rect at 16 bit */
static char *Cat(char *q, const char *s);
static char *CatN(char *q, long v);
static volatile unsigned char evict_sink;
static short mmX = -1, mmY = -1;        /* the last mismatch's place in the kept buffer (bytes, rows) */
/* _FlushCodeCache ($A0BD): on a 68040 Mac OS pushes and invalidates BOTH caches (CPUSHA BC) */
static void FlushBoth(void) { __asm__ volatile(".word 0xA0BD" : : : "d0", "d1", "d2", "a0", "a1", "cc", "memory"); }   /* the eviction reads' sink (SameTo) */
static unsigned char *basel;          /* 2026-12-10: a SECOND keep for a case's baseline - a Keep inside a loop must not
                                         lose it (the region case's and the tiny rects' 'FAIL' were the test's own) */
static Str255 report[60];
static int nrep = 0;
#define OPDONE_R 2276        /* version 4: the old-style port calls the blitter did - rectangles, copies */
#define OPDONE_C 2280
#define HWROP    2408        /* version 5: the core has the raster operations; the _BitBlt calls done with Or / Xor / Bic */
#define BBROP(op) (2412 + 4 * (op))
#define BBCALLS  792         /* M6.2: the _BitBlt hook's calls; bbFill 796, bbCopy 800, bbWhy[8] 804.. */
#define BBWHY(i) (804 + 4 * (i))
#define BBGATE(i) (2340 + 4 * (i))   /* version 4: the pattern gate's refusals */
#define TEXTMIN  1596        /* version 3: the shortest string the glyph cache takes */
#define TEXTMAX  2492        /* version 11: the longest (0 = no cap) */
#define BBCOLOR  19068       /* version 22: copies refused for colourising port colours */
#define BBRGN    18932       /* version 20: _BitBlt calls refused for a non-rect region */
#define RGNHIST(i)  (20112 + 4 * (i))   /* version 28: the region calls by their span count */
#define RGNSPANS(i) (20160 + 4 * (i))   /* version 29: [0] _BitBlt calls drawn as several spans, [2] StdRect/StdBits calls drawn as spans, [3] their refusals */
#define PLAINSMP(i) (20096 + 4 * (i))   /* version 24/25: the last port the hook judged not plain */
#define CPYFRM(i)   (19072 + 4 * (i))   /* version 25: the BitBlt frame fp-0x470.. at the last copy */
static unsigned long frmPlain[256];      /* the frame of PatCheck's own plain copy (RunRop's last) */
static GrafPort oldPort;     /* an old-style GrafPort on the screen (OpenPort: portBits = screenBits, global coordinates) */
static Point worg;           /* the window's origin on the screen */
static int verbMode = 0;     /* CheckOne draws: 0 FillRect / FillCRect, 1 PaintRect, 2 EraseRect, 3 InvertRect */

static const Pattern diag  = {{0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01}};
static const Pattern cross = {{0x81, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x81}};

static void Say(const char *s) { if (nrep < 58) { int n = 0; while (s[n] && n < 250) n++; report[nrep][0] = n; BlockMoveData(s, report[nrep] + 1, n); nrep++; } }
static char *CatH(char *p, unsigned long v) { static const char hx[] = "0123456789ABCDEF"; int k; for (k = 12; k >= 0; k -= 4) *p++ = hx[(v >> k) & 15]; *p = 0; return p; }
/* the _BitBlt hook's refusal counters (bbWhy, eight reasons) - WhySnap takes them, WhyDelta appends the
   ones that grew (2026-12-10 21:40: the copies went to the ROM with the report window reaching the screen's
   corner, 'off' = the region gate, and the lines said only "0 refused for the colours") */
static const char *whyName[8] = { "region/off", "invert", "mode", "dst", "depth", "pattern", "src", "size" };
static void WhySnap(unsigned long *w) { int i; for (i = 0; i < 8; i++) w[i] = CTX_L(BBWHY(i)); }
static char *WhyDelta(char *q, const unsigned long *w)
{
    int i, any = 0;
    for (i = 0; i < 8; i++) {
        long d = (long)(CTX_L(BBWHY(i)) - w[i]);
        if (d <= 0) continue;
        q = Cat(q, any ? ", " : ", refused: "); any = 1;
        q = CatN(q, d); *q++ = ' '; q = Cat(q, whyName[i]);
    }
    return q;
}
static void Num(char *p, long v) { Str255 s; NumToString(v, s); BlockMoveData(s + 1, p, s[0]); p[s[0]] = 0; }

static unsigned char *ScreenAt(short lx, short ly)
{
    Point g; g.h = lx; g.v = ly;
    LocalToGlobal(&g);
    if (nib) return base + (long)(g.v - bounds.top) * rb + ((g.h - bounds.left) >> 1);
    return base + (long)(g.v - bounds.top) * rb + (long)(g.h - bounds.left) * bpp;
}

/* the bytes a rect's rows cover (4 bit: from the byte of the first pixel to the byte of the last) */
static short RowBytesOf(const Rect *r)
{
    Point g; g.h = r->left; g.v = r->top;
    if (!nib) return (short)((r->right - r->left) * bpp);
    LocalToGlobal(&g);
    return (short)((((g.h - bounds.left) + (r->right - r->left) + 1) >> 1) - ((g.h - bounds.left) >> 1));
}

static char *Cat(char *q, const char *s) { while (*s) *q++ = *s++; *q = 0; return q; }
static char *CatN(char *q, long v) { Num(q, v); while (*q) q++; return q; }
static void SayFrame2(const char *label);

/* the screen's bytes under r: copied away (Keep), compared with the copy (Same: 0 and a message
   at the first difference) */
static void KeepTo(unsigned char *buf, const Rect *r)
{
    short w = RowBytesOf(r), h = r->bottom - r->top, y, x;
    unsigned char *p;
    for (y = 0; y < h; y++) { p = ScreenAt(r->left, r->top + y); for (x = 0; x < w; x++) buf[(long)y * w + x] = p[x]; }
}
static void Keep(const Rect *r) { KeepTo(saved, r); }
static void KeepBase(const Rect *r) { KeepTo(basel, r); }

static int SameTo(const unsigned char *buf, const Rect *r, char *msg)
{
    static const char hx[] = "0123456789ABCDEF";
    short w = RowBytesOf(r), h = r->bottom - r->top, y, x;
    unsigned char *p;
    for (y = 0; y < h; y++) {
        p = ScreenAt(r->left, r->top + y);
        for (x = 0; x < w; x++)
            if (p[x] != buf[(long)y * w + x]) {
                unsigned char v = buf[(long)y * w + x];
                unsigned char got = p[x], again;
                char *q;
                {   /* 2026-12-10: a STALE READ? The one-off mismatches sit at the same window-relative place in
                       every run (local ~(114,130)) whatever the window's y: not a VRAM byte but a line the CPU
                       read during the ROM pass and the blitter overwrote since - the core's VRAM read prefetcher
                       (mac_vramfp, M9) keeps 32 lines and the blit-sweep drops only the island's L1. Evict by
                       reading 64 lines far away, read the byte again */
                    volatile unsigned char *e = base + (long)(bounds.bottom - bounds.top - 8) * rb; long k; unsigned char sink = 0;
                    for (k = 0; k < 64 * 16; k += 16) sink ^= e[k];
                    evict_sink = sink;
                    again = ((volatile unsigned char *)p)[x];
                }
                {   unsigned char flushed;
                    FlushBoth();                                  /* 2026-12-10 21:30: the 64-line eviction above was too small for
                                                                     the island's L1 (the "no STALE READ" of 21:10 proved nothing);
                                                                     CPUSHA BC through _FlushCodeCache, then the byte once more */
                    flushed = ((volatile unsigned char *)p)[x];
                    mmX = x; mmY = y;
                    q = Cat(msg, " rect ");
                    q = CatN(q, r->left); *q++ = ','; q = CatN(q, r->top); q = Cat(q, " at +");
                    q = CatN(q, nib ? x * 2 : x / bpp); *q++ = ','; q = CatN(q, y);
                    q = Cat(q, " got $"); *q++ = hx[got >> 4]; *q++ = hx[got & 15];
                    q = Cat(q, " ROM $"); *q++ = hx[v >> 4]; *q++ = hx[v & 15];
                    q = Cat(q, " evicted $"); *q++ = hx[again >> 4]; *q++ = hx[again & 15];
                    q = Cat(q, " flushed $"); *q++ = hx[flushed >> 4]; *q++ = hx[flushed & 15]; *q = 0;
                }
                return 0;
            }
    }
    return 1;
}
static int Same(const Rect *r, char *msg) { return SameTo(saved, r, msg); }
static int SameBase(const Rect *r, char *msg) { return SameTo(basel, r, msg); }

static void DrawIt(const Rect *r, const Pattern *pat, PixPatHandle pp)
{
    if (verbMode == 1) PaintRect(r);
    else if (verbMode == 2) EraseRect(r);
    else if (verbMode == 3) InvertRect(r);
    else if (pp) FillCRect(r, pp);
    else FillRect(r, pat);
}

/* draw r (a fill with pat or the PixPat, or the port's paint / erase: verbMode) with the
   extension off, then on; compare */
static int CheckOne(const Rect *r, const Pattern *pat, PixPatHandle pp, char *msg)
{
    short w = RowBytesOf(r), h = r->bottom - r->top;
    if ((long)w * h > 256L * 1024) return 1;
    st->enabled = 0;
    DrawIt(r, pat, pp);
    Keep(r);
    if (verbMode) InvertRect(r); else EraseRect(r);   /* so that a fill that does nothing is seen (with the extension
                                                         still off: the "on the blitter" counts must not include it) */
    st->enabled = 1;
    DrawIt(r, pat, pp);
    if (Same(r, msg)) return 1;
    {   /* 2026-12-10: the one-off pixel - repeat the case and read the place after each pass with the caches
           flushed: the ROM's byte, then the blitter's. Agreeing values = the first mismatch was a READ artefact */
        static const char hx[] = "0123456789ABCDEF";
        unsigned char a, b; char *q = msg; while (*q) q++;
        st->enabled = 0; DrawIt(r, pat, pp); FlushBoth(); a = ((volatile unsigned char *)ScreenAt(r->left, r->top + mmY))[mmX];
        if (verbMode) InvertRect(r); else EraseRect(r);
        st->enabled = 1; DrawIt(r, pat, pp); FlushBoth(); b = ((volatile unsigned char *)ScreenAt(r->left, r->top + mmY))[mmX];
        q = Cat(q, " repeat: ROM $"); *q++ = hx[a >> 4]; *q++ = hx[a & 15];
        q = Cat(q, " blitter $"); *q++ = hx[b >> 4]; *q++ = hx[b & 15]; *q = 0;
    }
    return 0;
}

/* a screen-to-screen CopyBits of the current (old-style) port, the extension off, then on; the
   source and what is under the destination are drawn afresh with the ROM before each */
static int CheckCopy(const Rect *s, const Rect *d, char *msg)
{
    short w = RowBytesOf(d), h = d->bottom - d->top;
    int pass;
    Rect k;
    if ((long)w * h > 256L * 1024) return 1;
    for (pass = 0; pass < 2; pass++) {
        st->enabled = 0;
        FillRect(d, &qd.gray); FillRect(s, &cross);
        SetRect(&k, s->left + 13, s->top + 7, s->left + 60, s->top + 30); PaintRect(&k);
        st->enabled = pass;
        CopyBits(&oldPort.portBits, &oldPort.portBits, s, d, srcCopy, NULL);
        if (pass == 0) Keep(d);
    }
    return Same(d, msg);
}

/* version 9 (2026-11-16): CopyBits from an offscreen GWorld (the screen's depth and colour table)
   into the window at fifteen alignments, the ROM against the blitter's copy from RAM; the line
   says how many the blitter did (the state block's rcCopies) */
#define RCCOPIES 2464         /* the state block's rcCopies (qdinit.c checks the offset) */
static void RunGWorld(void)
{
    GWorldPtr gw = NULL;
    CGrafPtr savePort; GDHandle saveDev;
    Rect gr, s, d, k;
    int dx, dy, n = 0, ok = 1, pass;
    long c0; unsigned long w0[8];
    char msg[200], line[250], *q;
    msg[0] = 0;
    if (st->version < 9) { Say("GWorld copy: the extension is older than version 9"); return; }
    SetRect(&gr, 0, 0, 131, 43);
    if (NewGWorld(&gw, (**(**gd).gdPMap).pixelSize, &gr, NULL, NULL, 0) != noErr || gw == NULL) { Say("GWorld copy: no GWorld"); return; }
    GetGWorld(&savePort, &saveDev);
    LockPixels(GetGWorldPixMap(gw));
    SetGWorld(gw, NULL);
    FillRect(&gr, &cross);
    SetRect(&k, 9, 5, 40, 23); PaintRect(&k);
    SetRect(&k, 70, 20, 131, 43); FillRect(&k, &qd.gray);
    SetGWorld(savePort, saveDev);
    c0 = CTX_L(RCCOPIES); WhySnap(w0);
    for (dy = 0; dy <= 2 && ok; dy++)
        for (dx = 0; dx <= 4 && ok; dx++) {
            SetRect(&s, dx, dy, 131 - dx, 43 - dy);
            SetRect(&d, 160 + dx * 3, 120 + dy, 160 + dx * 3 + (s.right - s.left), 120 + dy + (s.bottom - s.top));
            for (pass = 0; pass < 2; pass++) {
                st->enabled = 0;
                FillRect(&d, &qd.ltGray);
                st->enabled = pass;
                CopyBits((BitMap *)*GetGWorldPixMap(gw), &win->portBits, &s, &d, srcCopy, NULL);
                if (pass == 0) Keep(&d);
            }
            ok = Same(&d, msg); n++;
        }
    q = Cat(line, "GWorld copy: ");
    if (ok) { q = CatN(q, n); q = Cat(q, " copies ok, "); q = CatN(q, (long)(CTX_L(RCCOPIES) - c0)); q = Cat(q, " on the blitter"); q = WhyDelta(q, w0); }
    else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
    Say(line);
    /* version 22 (2026-12-10): the menu hilite - a black bar, then the item's cached image copied in srcOr
       with WHITE on BLACK: CopyBits colourises the source (black -> the foreground, white -> the
       background), so the text comes out white; the hook ORed the raw bytes and the bar stayed black */
    {   RGBColor wht = { 0xFFFF, 0xFFFF, 0xFFFF }, blk = { 0, 0, 0 };
        long c1 = st->version >= 22 ? CTX_L(BBCOLOR) : 0;
        msg[0] = 0; ok = 1;
        SetRect(&s, 0, 0, 131, 43); SetRect(&d, 160, 120, 291, 163);
        for (pass = 0; pass < 2; pass++) {
            st->enabled = 0;
            PaintRect(&d);
            RGBForeColor(&wht); RGBBackColor(&blk);
            st->enabled = pass;
            CopyBits((BitMap *)*GetGWorldPixMap(gw), &win->portBits, &s, &d, srcOr, NULL);
            RGBForeColor(&blk); RGBBackColor(&wht);
            if (pass == 0) Keep(&d);
        }
        ok = Same(&d, msg);
        q = Cat(line, "menu hilite (a GWorld copy in srcOr, white on black): ");
        if (ok) { q = Cat(q, "ok, "); q = CatN(q, st->version >= 22 ? (long)(CTX_L(BBCOLOR) - c1) : 0L); q = Cat(q, " left to the ROM for the colours"); }
        else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
        Say(line);
        if (st->version >= 25) {   /* the BitBlt frame of this colourised copy against PatCheck's plain srcBic copy: the colourising
                                      word at -$104 (version 27 gates on it) and the longs that differ (two lines; the 48-line cap) */
            q = Cat(line, "   colourising word -$104: hilite $"); q = CatH(q, (CTX_L(CPYFRM(0x57)) >> 16) & 0xFFFF); q = Cat(q, " plain $");
            q = CatH(q, (frmPlain[0x57] >> 16) & 0xFFFF); q = Cat(q, " (the ROM colourises when it is not 0)"); *q = 0; Say(line);
        }
        if (st->version >= 25 && st->version < 27) {
            static const char hx[] = "0123456789ABCDEF";
            int b, nd = 0, k; unsigned long v, w;
            Say("   frame longs differing, colourised vs plain (offset: colourised plain):");
            q = Cat(line, "     ");                           /* the entries on their own lines, 7 of 24 characters each: the first
                                                                 version appended eight to the 75-character header and overran line[250]
                                                                 (the stack: a type 2, then a type 1, right after the hilite copy, 2026-12-10) */
            for (b = 0; b < 128 && nd < 14; b++) {
                v = CTX_L(CPYFRM(b)); w = frmPlain[b];
                if (v == w) continue;
                if (b >= 0x78 && b <= 0x7F) continue;             /* -$80..-$64: MINRECT and the rect copies: different rects */
                nd++;
                if (nd % 7 == 1 && nd > 1) { *q = 0; Say(line); q = Cat(line, "     "); }
                *q++ = ' '; *q++ = '-'; *q++ = '$'; { long o = 0x260 - 4 * b; *q++ = hx[(o >> 8) & 15]; *q++ = hx[(o >> 4) & 15]; *q++ = hx[o & 15]; } *q++ = ':';
                for (k = 28; k >= 0; k -= 4) *q++ = hx[(v >> k) & 15]; *q++ = '/';
                for (k = 28; k >= 0; k -= 4) *q++ = hx[(w >> k) & 15];
            }
            *q = 0; Say(line);
        }
    }
    DisposeGWorld(gw);
}

/* version 4: an old-style GrafPort on the screen. PaintRect in each of the eight classic
   colours (ForeColor), EraseRect in each (BackColor), three CopyBits (apart, overlapping down
   and right, overlapping up and left); the lines say how many of them the blitter did */
static void RunOld(void)
{
    static const long classic[8] = { blackColor, whiteColor, redColor, greenColor, blueColor, cyanColor, magentaColor, yellowColor };
    static const short cp[3][4] = { { 20, 120, 220, 150 }, { 20, 120, 57, 143 }, { 57, 143, 20, 120 } };
    Rect r, s, d;
    int i, v, ok, n;
    char msg[200], line[250], *q;
    unsigned long d0;
    Boolean v4 = st->version >= 4;
    SetPort(&oldPort);
    for (v = 1; v <= 3; v++) {
        verbMode = v; ok = 1; n = 0; msg[0] = 0;
        d0 = v4 ? CTX_L(OPDONE_R) : 0;
        for (i = 0; i < 8 && ok; i++) {
            SetRect(&r, worg.h + 20 + i, worg.v + 120 + i, worg.h + 20 + i + 97 + i, worg.v + 120 + i + 61);
            if (v == 1) ForeColor(classic[i]); else if (v == 2) BackColor(classic[i]);
            else { ForeColor(classic[i]); BackColor(classic[7 - i]); FillRect(&r, &qd.gray); }   /* an invert over a dither, the colours set */
            ok = CheckOne(&r, NULL, NULL, msg); n++;
        }
        if (ok) {
            SetRect(&r, worg.h + 21, worg.v + 121, worg.h + 21 + 397, worg.v + 121 + 203);
            if (v == 1) ForeColor(blueColor); else if (v == 2) BackColor(yellowColor);
            else { ForeColor(redColor); BackColor(greenColor); FillRect(&r, &qd.ltGray); }
            ok = CheckOne(&r, NULL, NULL, msg); n++;
        }
        ForeColor(blackColor); BackColor(whiteColor);
        q = Cat(line, v == 1 ? "old port, paint: " : v == 2 ? "old port, erase: " : "old port, invert (colours set): ");
        if (ok) { q = CatN(q, n); q = Cat(q, " rects ok, ");
                  if (v4) { q = CatN(q, (long)(CTX_L(OPDONE_R) - d0)); q = Cat(q, " on the blitter"); }
                  else q = Cat(q, "the extension is older than version 4"); }
        else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
        Say(line);
    }
    verbMode = 0; ok = 1; n = 0; msg[0] = 0;
    d0 = v4 ? CTX_L(OPDONE_C) : 0;
    for (i = 0; i < 3 && ok; i++) {
        short cw = i ? 300 : 150, ch = i ? 200 : 100;
        SetRect(&s, worg.h + cp[i][0], worg.v + cp[i][1], worg.h + cp[i][0] + cw, worg.v + cp[i][1] + ch);
        SetRect(&d, worg.h + cp[i][2], worg.v + cp[i][3], worg.h + cp[i][2] + cw, worg.v + cp[i][3] + ch);
        ok = CheckCopy(&s, &d, msg); n++;
    }
    q = Cat(line, "old port, CopyBits: ");
    if (ok) { q = CatN(q, n); q = Cat(q, " copies ok, ");
              if (v4) { q = CatN(q, (long)(CTX_L(OPDONE_C) - d0)); q = Cat(q, " on the blitter"); }
              else q = Cat(q, "the extension is older than version 4"); }
    else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
    Say(line);
    SetPort(win);
}

/* version 5: one raster operation over a gray background, the extension off (the ROM), then on.
   kind 0: InvertRect; 1: PaintRect with pen mode `mode` and the cross pattern; 2: CopyBits in
   mode `mode` from a cross-filled source rect beside it */
static int CheckRop(const Rect *r, int kind, short mode, char *msg)
{
    Rect bg = *r, s;
    int pass;
    InsetRect(&bg, -4, -4);
    SetRect(&s, r->left - 120, r->top, r->right - 120, r->bottom);
    for (pass = 0; pass < 2; pass++) {
        st->enabled = 0;
        FillRect(&bg, &qd.gray);
        if (kind == 2) { Rect k; FillRect(&s, &cross); SetRect(&k, s.left + 9, s.top + 5, s.left + 40, s.top + 23); PaintRect(&k); }
        st->enabled = pass;
        if (kind == 0) InvertRect(r);
        else if (kind == 1) { PenMode(mode); PenPat(&cross); PaintRect(r); PenNormal(); }
        else CopyBits(&win->portBits, &win->portBits, &s, r, mode, NULL);
        if (pass == 0) Keep(r);
    }
    return Same(r, msg);
}

static void RunRop(void)
{
    static const short pm[7] = { patOr, patXor, patBic, notPatCopy, notPatOr, notPatXor, notPatBic }, sm[3] = { srcOr, srcXor, srcBic };
    static const char *pn[7] = { "patOr", "patXor", "patBic", "notPatCopy", "notPatOr", "notPatXor", "notPatBic" }, *sn[3] = { "srcOr", "srcXor", "srcBic" };
    Rect r;
    int kind, m, dx, dy, ok, n, nn = 0, nfail = 0;
    long nb = 0;
    char msg[200], line[250], *q;
    unsigned long c0[4], w0[8];
    RGBColor red = { 0xFFFF, 0, 0 }, blue = { 0, 0, 0xFFFF }, blk = { 0, 0, 0 }, wht = { 0xFFFF, 0xFFFF, 0xFFFF };
    if (st->version < 5) { Say("raster operations: the extension is older than version 5"); return; }
    if (CTX_L(HWROP) == 0) Say("raster operations: this core's blitter has none (the lines below stay with the ROM)");
    for (kind = 0; kind < 3; kind++)
        for (m = 0; m < (kind == 1 ? 7 : kind ? 3 : 2); m++) {   /* kind 0 twice: black on white, then red on blue; kind 1 also
                                                                   the four not- modes (version 21: the hook inverted the expansion AGAIN) */
            ok = 1; n = 0; msg[0] = 0;
            if (kind == 0 && m == 1) { RGBForeColor(&red); RGBBackColor(&blue); }
            c0[1] = CTX_L(BBROP(1)); c0[2] = CTX_L(BBROP(2)); c0[3] = CTX_L(BBROP(3));
            c0[0] = st->version >= 22 ? CTX_L(BBCOLOR) : 0;
            WhySnap(w0);
            for (dy = 0; dy <= 2 && ok; dy++)
                for (dx = 0; dx <= 4 && ok; dx++) {
                    SetRect(&r, 160 + dx, 120 + dy, 160 + dx + 77 + dx, 120 + dy + 41 + dy);
                    ok = CheckRop(&r, kind, kind == 1 ? pm[m] : sm[m], msg); n++;
                }
            if (ok) { SetRect(&r, 161, 121, 161 + 257, 121 + 203); ok = CheckRop(&r, kind, kind == 1 ? pm[m] : sm[m], msg); n++; }
            if (kind == 0 && m == 1) { RGBForeColor(&blk); RGBBackColor(&wht); }
            if (kind == 2 && m == 2 && st->version >= 25) { int b; for (b = 0; b < 128; b++) frmPlain[b] = CTX_L(CPYFRM(b)); }
            if (kind == 2 && m == 2 && st->version >= 24 && st->version < 25 && CTX_L(PLAINSMP(0)) != 0) {   /* version 24: what the hook saw of the port */
                static const char hx[] = "0123456789ABCDEF"; int b; unsigned long v;
                char *p = Cat(line, "   the hook's last port not plain: port $");
                for (b = 0; b < 4; b++) { v = CTX_L(PLAINSMP(b)); { int k; for (k = 28; k >= 0; k -= 4) *p++ = hx[(v >> k) & 15]; } *p++ = ' '; }
                p = Cat(p, "(port, portVersion:fgColor, rgbFg r:g, rgbBk r:g); this port $");
                { v = (unsigned long)win; int k; for (k = 28; k >= 0; k -= 4) *p++ = hx[(v >> k) & 15]; } *p = 0;
                Say(line);
            }
            if (kind == 1 && m >= 3) {                       /* the four not- modes on one line (the report's height) */
                nn += n; nb += CTX_L(BBROP(1)) - c0[1] + CTX_L(BBROP(2)) - c0[2] + CTX_L(BBROP(3)) - c0[3];
                if (!ok) { q = Cat(line, "PaintRect "); q = Cat(q, pn[m]); q = Cat(q, ": FAIL"); q = Cat(q, msg); Say(line); nfail++; }
                if (m == 6 && !nfail) { q = Cat(line, "PaintRect notPatCopy/Or/Xor/Bic: "); q = CatN(q, nn); q = Cat(q, " rects ok, "); q = CatN(q, nb); q = Cat(q, " on the blitter"); Say(line); }
                continue;
            }
            q = Cat(line, kind == 0 ? (m ? "InvertRect, red on blue" : "InvertRect") : kind == 1 ? "PaintRect " : "CopyBits ");
            if (kind) q = Cat(q, kind == 1 ? pn[m] : sn[m]);
            q = Cat(q, ": ");
            if (ok) {
                q = CatN(q, n); q = Cat(q, kind == 2 ? " copies ok, " : " rects ok, ");
                q = CatN(q, (long)(CTX_L(BBROP(1)) - c0[1] + CTX_L(BBROP(2)) - c0[2] + CTX_L(BBROP(3)) - c0[3]));
                q = Cat(q, " on the blitter");
                if (kind == 2) q = WhyDelta(q, w0);
            } else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
            Say(line);
        }
}

/* the Finder's selection marquee (2026-12-08, Steve's screenshot: pieces of the frame left behind
   after a drag): a one-pixel frame in the gray pattern, XOR mode, drawn to show and drawn once more
   to erase. (a) single frames at every alignment, the blitter's against the ROM's; (b) the Finder's
   drag: a frame erased and the next drawn, hundreds of times, then the last erased - the area must
   be what it was; (c) the same with every frame drawn and erased at once. A leftover is reported
   with its position and both bytes. */
/* the region-difference marquee WITHOUT the extension (2026-12-09): the same 300 steps from the same
   seed as a full run's (g) (cases (b)..(e) consumed 3000 LCG steps), the ROM alone, compared at the end */
static void RunRegionNoExt(void)
{
    Rect bg, r, k, prev;
    int i, ok = 1;
    unsigned short seed = 10657;
    char msg[200], line[250], *q;
    RgnHandle ra = NewRgn(), rb = NewRgn(), rd = NewRgn(), ri = NewRgn();
    SetRect(&bg, 150, 110, 150 + 300, 110 + 250);
    FillRect(&bg, &qd.ltGray);
    SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
    Keep(&bg);
    SetRect(&prev, 200, 150, 260, 190);
    RectRgn(ra, &prev); k = prev; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(ra, ri, ra);
    InvertRgn(ra);
    for (i = 0; i < 300; i++) {
        seed = (unsigned short)(seed * 25173 + 13849);
        r = prev; r.left += (short)(seed % 5) - 2; r.top += (short)((seed >> 7) % 5) - 2;
        seed = (unsigned short)(seed * 25173 + 13849);
        r.right += (short)(seed % 5) - 2; r.bottom += (short)((seed >> 7) % 5) - 2;
        if (r.left < bg.left + 2) r.left = bg.left + 2; if (r.top < bg.top + 2) r.top = bg.top + 2;
        if (r.right > bg.right - 2) r.right = bg.right - 2; if (r.bottom > bg.bottom - 2) r.bottom = bg.bottom - 2;
        if (r.right - r.left < 3) r.right = r.left + 3; if (r.bottom - r.top < 3) r.bottom = r.top + 3;
        RectRgn(rb, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(rb, ri, rb);
        XorRgn(ra, rb, rd);
        if (i < 40) { InvertRgn(rd); Keep(&bg); InvertRgn(rd); InvertRgn(rd); ok = Same(&bg, msg); }   /* the main run's history */
        else InvertRgn(rd);
        CopyRgn(rb, ra); prev = r;
        if (i == 39) { InvertRgn(ra); Keep(&bg); InvertRgn(ra); }   /* the baseline again WITHOUT a frame (the Keeps above hold the step's frame) */
        if (i >= 40 && (i & 31) == 31 && ok) { InvertRgn(ra); ok = Same(&bg, msg); InvertRgn(ra); }
        if (!ok) break;
    }
    InvertRgn(ra);
    if (ok) ok = Same(&bg, msg);
    DisposeRgn(ra); DisposeRgn(rb); DisposeRgn(rd); DisposeRgn(ri);
    q = Cat(line, "marquee as a region difference, the main run's history, NO extension: ");
    if (ok) q = Cat(q, "as it was"); else { q = Cat(q, "LEFTOVER at step "); q = CatN(q, i); q = Cat(q, msg + 13); }
    Say(line);
    FillRect(&bg, &qd.white);
}

/* version 29 (2026-12-11): non-rectangular clip regions - the hook, StdRect and StdBits draw the regions'
   spans (rgnA, rgnB, rgnC and MINRECT intersected; the port's clip and visible regions for the patches).
   Each group draws with the extension off, then on, under a clip region, and compares (CheckOne/CheckCopy
   compare the whole rect: outside the clip neither pass draws). The line says how many calls were drawn
   as spans and how many went to the ROM (too many spans, a copy whose source overlaps its destination) */
/* the counters: [0] hook calls with a one-span region, [1] with several spans, [2] hook refusals,
   [3] StdRect/StdBits calls drawn as spans, [4] their refusals */
static void RgnCount(unsigned long *c)
{
    c[0] = CTX_L(RGNHIST(1)); c[1] = CTX_L(RGNHIST(2)) + CTX_L(RGNHIST(3)) + CTX_L(RGNHIST(4)); c[2] = CTX_L(BBRGN);
    c[3] = CTX_L(RGNSPANS(2)); c[4] = CTX_L(RGNSPANS(3));
}
/* "N ok (hook a/b/c, patch d/e)": hook calls with one span / several / refused, StdRect-StdBits calls drawn as spans / refused */
static char *RgnCat(char *q, int ok, int n, const unsigned long *c0, const char *msg)
{
    unsigned long c[5]; int i;
    RgnCount(c); for (i = 0; i < 5; i++) c[i] -= c0[i];
    if (!ok) { q = Cat(q, "FAIL"); return Cat(q, msg); }
    q = CatN(q, n); q = Cat(q, " ok (hook "); q = CatN(q, (long)c[0]); *q++ = '/'; q = CatN(q, (long)c[1]); *q++ = '/'; q = CatN(q, (long)c[2]);
    q = Cat(q, ", patch "); q = CatN(q, (long)c[3]); *q++ = '/'; q = CatN(q, (long)c[4]); return Cat(q, ")");
}
/* the region itself drawn (FillRgn with a pattern, PaintRgn): the ROM's region painter hands the hook the
   whole region, so these are the hook's several-span calls (a rect under a clip reaches it band by band) */
static int CheckRgn(RgnHandle h, const Pattern *pat, char *msg)
{
    Rect b = (**h).rgnBBox;
    st->enabled = 0;
    EraseRect(&b);                      /* the holes of the region must hold the same before both passes (the 15:23 run:
                                           FAIL in every hole - the ROM pass had the previous group's bytes there) */
    if (pat) FillRgn(h, pat); else PaintRgn(h);
    Keep(&b);
    EraseRect(&b);
    st->enabled = 1;
    if (pat) FillRgn(h, pat); else PaintRgn(h);
    return Same(&b, msg);
}
static void RunRegions(void)
{
    Rect r, k, s, d;
    RgnHandle clip = NewRgn(), t = NewRgn(), keep = NewRgn();
    int ok, i, n, g;
    char msg[200];
    unsigned long c0[5];
    static const char *gn[5] = { "frame", "round (straight part + corner)", "L", "comb (40 points a row)", "a window over the area (visRgn)" };
    WindowPtr over = NULL;
    char line[250], *q;
    if (st->version < 29) { Say("regions: the extension is older than version 29"); DisposeRgn(clip); DisposeRgn(t); DisposeRgn(keep); return; }
    SetPort(win);
    GetClip(keep);
    for (g = 0; g < 5; g++) {
        SetRect(&k, 20, 120, 320, 280);
        if (g == 4) {                                             /* the Finder's case: another window in front, the visRgn non-rect; no clip */
            Rect w; SetRect(&w, worg.h + 120, worg.v + 160, worg.h + 220, worg.v + 240);
            over = NewCWindow(NULL, &w, "\pover", true, documentProc, (WindowPtr)-1L, false, 0);
            SetPort(win); RectRgn(clip, &k);
        }
        else if (g == 0) { RectRgn(clip, &k); InsetRect(&k, 20, 20); RectRgn(t, &k); DiffRgn(clip, t, clip); }
        else if (g == 1) { OpenRgn(); FrameRoundRect(&k, 60, 60); CloseRgn(clip); }
        else if (g == 2) { SetRect(&k, 20, 120, 200, 200); RectRgn(clip, &k); SetRect(&k, 120, 180, 320, 280); RectRgn(t, &k); UnionRgn(clip, t, clip); }
        else { SetEmptyRgn(clip); for (i = 0; i < 20; i++) { SetRect(&k, 20 + 12 * i, 120, 24 + 12 * i, 280); RectRgn(t, &k); UnionRgn(clip, t, clip); } }
        if (g < 4) SetClip(clip);
        ok = 1; n = 0; msg[0] = 0; RgnCount(c0);
        for (i = 0; i < 6 && ok; i++) {
            const Pattern *pat = (i == 0) ? &qd.gray : (i == 1) ? &qd.dkGray : &cross;
            verbMode = (i < 3) ? 0 : i - 2;                      /* fills, then PaintRect, EraseRect, InvertRect */
            if (g == 1) SetRect(&r, 30 + i, 160 + i, 300 - i, 250 - i);            /* inside the straight band: one span */
            else SetRect(&r, 20 + i, 120 + i, 20 + i + 200 + 2 * i, 120 + i + 100 + i);
            ok = CheckOne(&r, pat, NULL, msg); n++;
            if (ok && g == 1) { SetRect(&r, 20 + i, 120 + i, 200, 200); ok = CheckOne(&r, pat, NULL, msg); n++; }   /* over the corner */
        }
        verbMode = 0;
        SetClip(keep);
        q = Cat(line, "regions, "); q = Cat(q, gn[g]); q = Cat(q, ": rects under the clip "); q = RgnCat(q, ok, n, c0, msg);
        if (ok) {                                                 /* the region itself: FillRgn gray, cross, PaintRgn (group 4: a frame under the window) */
            int ok2 = 1, n2 = 0; msg[0] = 0; RgnCount(c0);
            if (g == 4) { RectRgn(clip, &k); InsetRect(&k, 20, 20); RectRgn(t, &k); DiffRgn(clip, t, clip); }
            for (i = 0; i < 3 && ok2; i++) { ok2 = CheckRgn(clip, (i == 0) ? &qd.gray : (i == 1) ? &cross : NULL, msg); n2++; }
            q = Cat(q, "; FillRgn/PaintRgn "); q = RgnCat(q, ok2, n2, c0, msg);
        }
        *q = 0; Say(line);
        if (over != NULL) { DisposeWindow(over); over = NULL; SetPort(win); }
    }
    /* the copies: the old-style port (global coordinates), its clip = the source rect plus an L over the destination */
    SetPort(&oldPort);
    GetClip(keep);
    SetRect(&s, worg.h + 20, worg.v + 300, worg.h + 120, worg.v + 360);
    for (g = 0; g < 3; g++) {
        static const char *cn[3] = { "copy under a two-rects clip", "copy under an L clip", "overlapping copy under an L clip (the ROM)" };
        if (g < 2) SetRect(&d, worg.h + 200, worg.v + 300, worg.h + 300, worg.v + 360);
        else { d = s; OffsetRect(&d, 30, 10); }
        RectRgn(clip, &s);
        if (g == 0) { RectRgn(t, &d); UnionRgn(clip, t, clip); }
        else { k = d; k.right = d.left + 60; RectRgn(t, &k); UnionRgn(clip, t, clip);
               k = d; k.left = d.left + 30; k.top = d.top + 20; k.bottom = d.bottom - 10; RectRgn(t, &k); UnionRgn(clip, t, clip); }
        SetClip(clip);
        msg[0] = 0; RgnCount(c0);
        ok = CheckCopy(&s, &d, msg);
        SetClip(keep);
        q = Cat(line, "regions, "); q = Cat(q, cn[g]); q = Cat(q, ": "); q = RgnCat(q, ok, 1, c0, msg); *q = 0; Say(line);
    }
    SetPort(win);
    DisposeRgn(clip); DisposeRgn(t); DisposeRgn(keep);
    SetRect(&r, 20, 120, 320, 280); FillRect(&r, &qd.white);
    SetRect(&r, 20, 300, 300, 360); FillRect(&r, &qd.white);
}

static void RunMarquee(void)
{
    unsigned long rc0[5];
    Rect bg, r, k;
    int dx, dy, i, ok = 1, n = 0;
    unsigned short seed = 12345, seedg = 0;
    char msg[200], line[250], *q;
    unsigned long c0;
    if (st->version < 5) { Say("marquee: the extension is older than version 5"); return; }
    SetRect(&bg, 150, 110, 150 + 300, 110 + 250);
    st->enabled = 0;
    FillRect(&bg, &qd.ltGray);                              /* a background with structure under the frames */
    SetRect(&k, 170, 130, 200, 160); PaintRect(&k);
    SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
    SetRect(&k, 230, 240, 233, 330); PaintRect(&k);
    PenMode(patXor); PenPat(&qd.gray);
    c0 = CTX_L(BBROP(2));
    /* (a) single frames: the ROM's, kept; the blitter's, compared */
    for (dy = 0; dy <= 2 && ok; dy++)
        for (dx = 0; dx <= 4 && ok; dx++) {
            SetRect(&r, 160 + dx, 120 + dy, 160 + dx + 61 + dx, 120 + dy + 37 + dy);
            st->enabled = 0; FrameRect(&r); Keep(&bg); FrameRect(&r);
            st->enabled = 1; FrameRect(&r); ok = Same(&bg, msg); FrameRect(&r); n++;
        }
    q = Cat(line, "marquee, single frames: ");
    if (ok) { q = CatN(q, n); q = Cat(q, " ok, "); q = CatN(q, (long)(CTX_L(BBROP(2)) - c0)); q = Cat(q, " XOR fills on the blitter"); }
    else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
    Say(line);
    /* (b) the drag: erase the last, draw the next, 400 times; (c) draw and erase at once, 400 times */
    st->enabled = 0; Keep(&bg); st->enabled = 1;
    ok = 1; msg[0] = 0;
    SetRect(&r, 200, 150, 260, 190); FrameRect(&r);
    for (i = 0; i < 400; i++) {
        FrameRect(&r);                                       /* erase */
        seed = (unsigned short)(seed * 25173 + 13849);
        r.left = 155 + (seed % 120); r.top = 115 + ((seed >> 7) % 100);
        seed = (unsigned short)(seed * 25173 + 13849);
        r.right = r.left + 2 + (seed % 150); r.bottom = r.top + 2 + ((seed >> 7) % 110);
        FrameRect(&r);                                       /* draw */
    }
    FrameRect(&r);
    ok = Same(&bg, msg);
    q = Cat(line, "marquee, a drag of 400 frames: ");
    if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER"); q = Cat(q, msg); }
    Say(line);
    ok = 1; msg[0] = 0;
    for (i = 0; i < 400 && ok; i++) {
        seed = (unsigned short)(seed * 25173 + 13849);
        r.left = 155 + (seed % 120); r.top = 115 + ((seed >> 7) % 100);
        seed = (unsigned short)(seed * 25173 + 13849);
        r.right = r.left + 1 + (seed % 150); r.bottom = r.top + 1 + ((seed >> 7) % 110);
        FrameRect(&r); FrameRect(&r);
        if ((i & 31) == 31) ok = Same(&bg, msg);
    }
    if (ok) ok = Same(&bg, msg);
    q = Cat(line, "marquee, 400 frames drawn and erased: ");
    if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER after frame "); q = CatN(q, i); q = Cat(q, msg); }
    Say(line);
    /* (d) the cursor: the Finder drags with the cursor on the marquee's moving corner, and the
       extension shields it around every blit - the ROM then restores the 16x16 under it with CPU
       writes right before the blitter's XOR reads those bytes. Mimic: a 16x16 block under the
       corner written with a "cursor" and then with its background by the CPU, the frame at once */
    ok = 1; msg[0] = 0;
    for (i = 0; i < 400 && ok; i++) {
        unsigned char *p; short y, x, cw = nib ? 8 : 16 * bpp;
        seed = (unsigned short)(seed * 25173 + 13849);
        r.left = 155 + (seed % 120); r.top = 115 + ((seed >> 7) % 100);
        seed = (unsigned short)(seed * 25173 + 13849);
        r.right = r.left + 2 + (seed % 140); r.bottom = r.top + 2 + ((seed >> 7) % 100);
        for (y = 0; y < 16; y++) { p = ScreenAt(r.right - 8, r.bottom - 8 + y); for (x = 0; x < cw; x++) p[x] = 0; }          /* the cursor's image */
        for (y = 0; y < 16; y++) { p = ScreenAt(r.right - 8, r.bottom - 8 + y); for (x = 0; x < cw; x++)
            p[x] = saved[(long)(r.bottom - 8 + y - bg.top) * RowBytesOf(&bg) + (nib ? (r.right - 8 - bg.left) / 2 : (r.right - 8 - bg.left) * bpp) + x]; }   /* its restore */
        FrameRect(&r); FrameRect(&r);
        if ((i & 15) == 15) ok = Same(&bg, msg);
    }
    if (ok) ok = Same(&bg, msg);
    q = Cat(line, "marquee, 400 frames with a cursor restore under the corner: ");
    if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER after frame "); q = CatN(q, i); q = Cat(q, msg); }
    Say(line);
    /* (e) the real thing: the cursor SHOWN and the frames' corner under it - the extension's
       ShieldCursor then makes the ROM restore the pixels under the cursor inside the hook, right
       before the blit's registers (case (d)'s writes are a FrameRect call too early: the island
       throttles the CPU at the queue, so at most ~80 words are ever in flight, a microsecond).
       The mouse must rest inside the area; the cursor is hidden for each compare */
    ok = 1; msg[0] = 0;
    { Point m; GetMouse(&m);
      if (m.h < bg.left + 20 || m.h > bg.right - 20 || m.v < bg.top + 20 || m.v > bg.bottom - 20) {
          Say("marquee, the cursor on the corner: SKIPPED - rest the mouse inside the test area (the window's middle) and run again");
      } else {
          ShowCursor();
          for (i = 0; i < 300 && ok; i++) {
              seed = (unsigned short)(seed * 25173 + 13849);
              r.right = m.h + 1 + (seed % 6); r.bottom = m.v + 1 + ((seed >> 7) % 6);
              seed = (unsigned short)(seed * 25173 + 13849);
              r.left = r.right - 20 - (seed % 100); r.top = r.bottom - 20 - ((seed >> 7) % 70);
              if (r.left < bg.left + 2) r.left = bg.left + 2;
              if (r.top < bg.top + 2) r.top = bg.top + 2;
              FrameRect(&r); FrameRect(&r);
              if ((i & 15) == 15) { HideCursor(); ok = Same(&bg, msg); ShowCursor(); }
          }
          HideCursor();
          if (ok) ok = Same(&bg, msg);
          q = Cat(line, "marquee, 300 frames with the cursor on the corner: ");
          if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER after frame "); q = CatN(q, i); q = Cat(q, msg); }
          Say(line);
      }
    }
    PenNormal();
    /* (f) tiny inverts (2026-12-08 night, pf4 still leaves dots and short bars): InvertRect of 1x1,
       1x7, 7x1, 2x2, 3x3 at 15 alignments, the blitter against the ROM - the pieces a region
       difference is made of */
    ok = 1; msg[0] = 0; n = 0;
    { static const short sz[5][2] = { {1, 1}, {1, 7}, {7, 1}, {2, 2}, {3, 3} };
      int z;
      for (z = 0; z < 5 && ok; z++)
          for (dy = 0; dy <= 2 && ok; dy++)
              for (dx = 0; dx <= 4 && ok; dx++) {
                  SetRect(&r, 200 + dx + 11 * z, 150 + dy + 13 * z, 200 + dx + 11 * z + sz[z][0], 150 + dy + 13 * z + sz[z][1]);
                  st->enabled = 0; FillRect(&bg, &qd.ltGray); InvertRect(&r); Keep(&bg); FillRect(&bg, &qd.ltGray);
                  st->enabled = 1; InvertRect(&r); ok = Same(&bg, msg); n++;
              }
    }
    q = Cat(line, "tiny inverts (1x1 .. 3x3): ");
    if (ok) { q = CatN(q, n); q = Cat(q, " ok"); } else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
    Say(line);
    /* (g) the marquee as a region difference: the frame of the next rect XOR the frame of the last
       as a region, inverted (InvertRgn) - a step is dots and short runs through the hook; 300
       steps, then the last frame inverted away: the area as it was; and each step's pieces
       against the ROM's (the first 40 steps). 2026-12-09: the counters say InvertRgn enters NEITHER
       hook (0 calls, 0 XOR fills): the pieces are the ROM's own CPU read-modify-write, and the
       controls below replay the SAME sequence (the seed saved here) */
    ok = 1; msg[0] = 0;
    seedg = seed;
    st->enabled = 0; FillRect(&bg, &qd.ltGray);
    SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
    Keep(&bg); st->enabled = 1;
    { RgnHandle ra = NewRgn(), rb = NewRgn(), rd = NewRgn(), ri = NewRgn();
      Rect prev;
      SetRect(&prev, 200, 150, 260, 190);
      RectRgn(ra, &prev); k = prev; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(ra, ri, ra);   /* the frame region */
      InvertRgn(ra);
      for (i = 0; i < 300 && ok; i++) {
          seed = (unsigned short)(seed * 25173 + 13849);
          r = prev; r.left += (short)(seed % 5) - 2; r.top += (short)((seed >> 7) % 5) - 2;
          seed = (unsigned short)(seed * 25173 + 13849);
          r.right += (short)(seed % 5) - 2; r.bottom += (short)((seed >> 7) % 5) - 2;
          if (r.left < bg.left + 2) r.left = bg.left + 2; if (r.top < bg.top + 2) r.top = bg.top + 2;
          if (r.right > bg.right - 2) r.right = bg.right - 2; if (r.bottom > bg.bottom - 2) r.bottom = bg.bottom - 2;
          if (r.right - r.left < 3) r.right = r.left + 3; if (r.bottom - r.top < 3) r.bottom = r.top + 3;
          RectRgn(rb, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(rb, ri, rb);
          XorRgn(ra, rb, rd);
          if (i < 40) {                                        /* this step's pieces: the ROM's, kept, then the blitter's */
              st->enabled = 0; InvertRgn(rd); Keep(&bg); InvertRgn(rd); st->enabled = 1;
              InvertRgn(rd); ok = Same(&bg, msg);
              if (!ok) { q = Cat(msg + 0, ""); }
          } else InvertRgn(rd);
          CopyRgn(rb, ra); prev = r;
          if (i == 39) { InvertRgn(ra); Keep(&bg); InvertRgn(ra); }   /* the baseline again WITHOUT a frame: the Keeps above hold the step's
                                                                          frame, and the first compare below (step 63, said as 64) found frame
                                                                          39's pixel in it - the 2026-12-08/09 "LEFTOVER", on QEMU too */
          if (i >= 40 && (i & 31) == 31) { InvertRgn(ra); ok = Same(&bg, msg); InvertRgn(ra); }
      }
      InvertRgn(ra);
      if (ok) ok = Same(&bg, msg);
      DisposeRgn(ra); DisposeRgn(rb); DisposeRgn(rd); DisposeRgn(ri);
    }
    q = Cat(line, "marquee as a region difference, 300 steps (seed "); q = CatN(q, seedg); q = Cat(q, "): ");
    if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER at step "); q = CatN(q, i); }
    Say(line);
    if (!ok) { q = Cat(line, "   "); q = Cat(q, msg + 13); Say(line); }   /* the position on its own line: "at +x,y got $.. ROM $.." */
    /* the same run twice more as controls: every invert refused to the ROM (hwRop 0: a CPU run), and
       the blitter's run with a CPU read of the area between steps (time, and the CPU's reads);
       v 3: the free run again with the extension's counters read before and after (RAM only, no
       VRAM read): XOR fills done, _BitBlt calls, the refusals by reason and the pattern gate */
    { int v;
      for (v = 0; v < 5 && st->version >= 5; v++) {
        unsigned long wasRop = CTX_L(HWROP);
        unsigned long c0rop = CTX_L(BBROP(2)), c0calls = CTX_L(BBCALLS), c0why[8], c0gate[4], c1why[8], c1gate[4];
        int w8;
        for (w8 = 0; w8 < 8; w8++) c0why[w8] = CTX_L(BBWHY(w8));
        for (w8 = 0; w8 < 4; w8++) c0gate[w8] = CTX_L(BBGATE(w8));
        RgnHandle ra = NewRgn(), rb = NewRgn(), rd = NewRgn(), ri = NewRgn();
        Rect prev;
        ok = 1; msg[0] = 0;
        st->enabled = 0; FillRect(&bg, &qd.ltGray);
        SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
        Keep(&bg); st->enabled = 1;
        if (v == 0) CTX_L(HWROP) = 0;
        if (v == 4) st->enabled = 0;                            /* v 4: the extension's switch off (every hook refuses) */
        seed = seedg;                                           /* the main run's sequence */
        SetRect(&prev, 200, 150, 260, 190);
        RectRgn(ra, &prev); k = prev; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(ra, ri, ra);
        InvertRgn(ra);
        for (i = 0; i < 300 && ok; i++) {
            seed = (unsigned short)(seed * 25173 + 13849);
            r = prev; r.left += (short)(seed % 5) - 2; r.top += (short)((seed >> 7) % 5) - 2;
            seed = (unsigned short)(seed * 25173 + 13849);
            r.right += (short)(seed % 5) - 2; r.bottom += (short)((seed >> 7) % 5) - 2;
            if (r.left < bg.left + 2) r.left = bg.left + 2; if (r.top < bg.top + 2) r.top = bg.top + 2;
            if (r.right > bg.right - 2) r.right = bg.right - 2; if (r.bottom > bg.bottom - 2) r.bottom = bg.bottom - 2;
            if (r.right - r.left < 3) r.right = r.left + 3; if (r.bottom - r.top < 3) r.bottom = r.top + 3;
            RectRgn(rb, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(rb, ri, rb);
            XorRgn(ra, rb, rd);
            if (v == 4 && i < 40) { InvertRgn(rd); Keep(&bg); InvertRgn(rd); InvertRgn(rd); ok = Same(&bg, msg); }   /* v 4: the main run's history, the switch off */
            else InvertRgn(rd);
            CopyRgn(rb, ra); prev = r;
            if (v == 4 && i == 39) { InvertRgn(ra); Keep(&bg); InvertRgn(ra); }   /* the baseline without a frame, as in the main run */
            if (v == 1) { volatile unsigned char *p = ScreenAt(10, 420 + (i % 40)); (void)p[i % 300]; }   /* a CPU read FAR from the area (window 10,420..) between steps */
            if ((v != 3 && (i & 31) == 31 && !(v == 4 && i < 40)) || (v == 2 && i < 48)) { InvertRgn(ra); ok = Same(&bg, msg); InvertRgn(ra); }   /* v 2: a compare after each of the first 48 steps; v 3: none until the end */
        }
        InvertRgn(ra);
        if (ok) ok = Same(&bg, msg);
        CTX_L(HWROP) = wasRop;
        DisposeRgn(ra); DisposeRgn(rb); DisposeRgn(rd); DisposeRgn(ri);
        if (v == 4) st->enabled = 1;
        q = Cat(line, v == 0 ? "  hwRop 0: " : v == 1 ? "  a CPU read far away between steps: " : v == 2 ? "  compared after each of the first 48 steps: " : v == 3 ? "  counted: " : "  the main run's history, the switch off: ");
        if (v == 3) {
            q = CatN(q, (long)(CTX_L(BBROP(2)) - c0rop)); q = Cat(q, " XOR fills of "); q = CatN(q, (long)(CTX_L(BBCALLS) - c0calls)); q = Cat(q, " calls, refused ");
            for (w8 = 0; w8 < 8; w8++) { q = CatN(q, (long)(CTX_L(BBWHY(w8)) - c0why[w8])); *q++ = ' '; }
            q = Cat(q, "gate "); for (w8 = 0; w8 < 4; w8++) { q = CatN(q, (long)(CTX_L(BBGATE(w8)) - c0gate[w8])); *q++ = ' '; } *q = 0;
            Say(line);
            q = Cat(line, "    no read until the end: "); q = Cat(q, ok ? "as it was" : "LEFTOVER "); if (!ok) q = Cat(q, msg + 13);
        } else if (ok) q = Cat(q, "as it was"); else { q = Cat(q, "LEFTOVER at step "); q = CatN(q, i); q = Cat(q, msg + 13); }
        Say(line);
      }
    }
    /* (gg) 2026-12-09 night: the marquee the way the FINDER draws it. The ring of a real drag
       (extension version 12, ctxdump.py) held 41 pattern XOR fills of one or two rows with the
       inverted gray pattern and no solid invert at all, 477 pixels XORed an odd number of times:
       the Finder paints the difference region with the gray pattern in notPatXor, and a gray
       region paint reaches the _BitBlt hook (as calls per band), where InvertRgn above never does.
       First one L-shaped region, the ROM's paint kept against the blitter's; then the 300-step
       drag of (g) with PaintRgn in place of InvertRgn, the first 40 steps compared piece by piece. */
    ok = 1; msg[0] = 0;
    st->enabled = 0; FillRect(&bg, &qd.ltGray);
    SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
    Keep(&bg); st->enabled = 1;
    PenPat(&qd.gray); PenMode(notPatXor);
    { RgnHandle ra = NewRgn(), rb = NewRgn(), rd = NewRgn(), ri = NewRgn();
      Rect prev;
      SetRect(&k, 210, 140, 250, 170); RectRgn(ra, &k); SetRect(&k, 230, 160, 290, 185); RectRgn(rb, &k); UnionRgn(ra, rb, rd);
      PaintRgn(rd); PaintRgn(rd); n = Same(&bg, msg);           /* the blitter's paint and erase cancel? (saved = the baseline) */
      q = Cat(line, "gray notPatXor on an L-shaped region: ");
      if (n) q = Cat(q, "cancels"); else { q = Cat(q, "does NOT cancel"); q = Cat(q, msg); }
      msg[0] = 0;
      st->enabled = 0; PaintRgn(rd); Keep(&bg); PaintRgn(rd); st->enabled = 1;
      if (st->version >= 29) RgnCount(rc0);
      PaintRgn(rd); ok = Same(&bg, msg); PaintRgn(rd);
      if (ok) q = Cat(q, ", matches the ROM"); else { q = Cat(q, ", FAIL"); q = Cat(q, msg); }
      if (st->version >= 29) { q = Cat(q, " ("); q = RgnCat(q, 1, 2, rc0, msg) + 0; }   /* "2 ok (hook a/b/c, patch d/e)": the two paints' region calls */
      Say(line);
      SayFrame2("the L's last call");
      ok = 1; msg[0] = 0;
      st->enabled = 0; FillRect(&bg, &qd.ltGray);                 /* the baseline again (the Keep above holds the painted L) */
      SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k); Keep(&bg); st->enabled = 1;
      PenPat(&qd.gray); PenMode(notPatXor);
      seed = seedg;
      SetRect(&prev, 200, 150, 260, 190);
      RectRgn(ra, &prev); k = prev; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(ra, ri, ra);
      PaintRgn(ra);
      for (i = 0; i < 300 && ok; i++) {
          seed = (unsigned short)(seed * 25173 + 13849);
          r = prev; r.left += (short)(seed % 5) - 2; r.top += (short)((seed >> 7) % 5) - 2;
          seed = (unsigned short)(seed * 25173 + 13849);
          r.right += (short)(seed % 5) - 2; r.bottom += (short)((seed >> 7) % 5) - 2;
          if (r.left < bg.left + 2) r.left = bg.left + 2; if (r.top < bg.top + 2) r.top = bg.top + 2;
          if (r.right > bg.right - 2) r.right = bg.right - 2; if (r.bottom > bg.bottom - 2) r.bottom = bg.bottom - 2;
          if (r.right - r.left < 3) r.right = r.left + 3; if (r.bottom - r.top < 3) r.bottom = r.top + 3;
          RectRgn(rb, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(rb, ri, rb);
          XorRgn(ra, rb, rd);
          if (i < 40) {
              st->enabled = 0; PaintRgn(rd); Keep(&bg); PaintRgn(rd); st->enabled = 1;
              PaintRgn(rd); ok = Same(&bg, msg);
          } else PaintRgn(rd);
          CopyRgn(rb, ra); prev = r;
          if (i == 39) { PaintRgn(ra); Keep(&bg); PaintRgn(ra); }
          if (i >= 40 && (i & 31) == 31) { PaintRgn(ra); ok = Same(&bg, msg); PaintRgn(ra); }
      }
      PaintRgn(ra);
      if (ok) ok = Same(&bg, msg);
      DisposeRgn(ra); DisposeRgn(rb); DisposeRgn(rd); DisposeRgn(ri);
    }
    PenNormal();
    q = Cat(line, "marquee as a gray notPatXor region, 300 steps: ");
    if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER at step "); q = CatN(q, i); }
    Say(line);
    if (!ok) { q = Cat(line, "   "); q = Cat(q, msg + 13); Say(line); }
    /* (gg0) 2026-12-10: the Finder's exact call - a TINY RECT (1x1 .. 3x5) painted with gray in notPatXor
       through PaintRect (StdRect -> the system's painter -> _BitBlt with rectangular regions): the ring of
       a drag on version 20 showed three such calls taken by the hook, a 2x4, a 1x1 and a 1x4, and the
       parity said exactly their 13 pixels stayed odd. Each rect: the ROM's paint kept, erased, the
       blitter's paint compared, erased, and the area compared with the baseline */
    ok = 1; msg[0] = 0; n = 0;
    st->enabled = 0; FillRect(&bg, &qd.ltGray);
    SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
    KeepBase(&bg); st->enabled = 1;                           /* the baseline in ITS OWN buffer (the 00:23 run's 'FAIL at rect 1'
                                                                 compared the area with the rect's keep: the test's bug) */
    PenPat(&qd.gray); PenMode(notPatXor);
    for (i = 0; i < 120 && ok; i++) {
        seed = (unsigned short)(seed * 25173 + 13849);
        SetRect(&r, bg.left + 4 + (seed % 380), bg.top + 4 + ((seed >> 7) % 280), 0, 0);
        seed = (unsigned short)(seed * 25173 + 13849);
        r.right = r.left + 1 + (seed % 3); r.bottom = r.top + 1 + ((seed >> 7) % 5);
        st->enabled = 0; PaintRect(&r); Keep(&r); PaintRect(&r); st->enabled = 1;
        PaintRect(&r); ok = Same(&r, msg); n++;
        if (!ok) {                                           /* every byte of the rect: the blitter's (the screen) and the ROM's (kept) */
            static const char hx[] = "0123456789ABCDEF";
            short yy, xx, w = RowBytesOf(&r);
            q = Cat(line, "   rect "); q = CatN(q, r.left); *q++ = ','; q = CatN(q, r.top); *q++ = ' '; q = CatN(q, r.right - r.left); *q++ = 'x'; q = CatN(q, r.bottom - r.top);
            q = Cat(q, " blitter:");
            for (yy = 0; yy < r.bottom - r.top; yy++) { unsigned char *p = ScreenAt(r.left, r.top + yy); *q++ = ' '; for (xx = 0; xx < w; xx++) { *q++ = hx[p[xx] >> 4]; *q++ = hx[p[xx] & 15]; } }
            *q = 0; Say(line);
            q = Cat(line, "   ROM:");
            for (yy = 0; yy < r.bottom - r.top; yy++) { *q++ = ' '; for (xx = 0; xx < w; xx++) { unsigned char v = saved[(long)yy * w + xx]; *q++ = hx[v >> 4]; *q++ = hx[v & 15]; } }
            *q = 0; Say(line); line[0] = 0;
            SayFrame2("the failing call");
        }
        PaintRect(&r);
        if (ok && !SameBase(&bg, msg)) { ok = 0; q = Cat(line, "   after the erase:"); q = Cat(q, msg); Say(line); line[0] = 0; }
    }
    PenNormal();
    q = Cat(line, "gray notPatXor tiny rects (1x1 .. 3x5) through PaintRect: ");
    if (ok) { q = CatN(q, n); q = Cat(q, " ok"); } else { q = Cat(q, "FAIL at rect "); q = CatN(q, n); }
    Say(line);
    /* (gg2) the same marquee with the CURSOR SHOWN on its corner, as in the Finder: the hook's blits
       (the corner bits the ROM's region painter hands to _BitBlt) under the pointer. The mouse must
       rest inside the area; every 16th step compared with the cursor hidden */
    ok = 1; msg[0] = 0;
    { Point m; GetMouse(&m);
      if (m.h < bg.left + 20 || m.h > bg.right - 20 || m.v < bg.top + 20 || m.v > bg.bottom - 20) {
          Say("gray marquee, the cursor on the corner: SKIPPED - rest the mouse inside the test area (the window's middle) and run again");
      } else {
          RgnHandle ra = NewRgn(), rb = NewRgn(), rd = NewRgn(), ri = NewRgn();
          unsigned long c0 = CTX_L(PATFILL);
          st->enabled = 0; FillRect(&bg, &qd.ltGray);
          SetRect(&k, 170, 130, 200, 160); PaintRect(&k); SetRect(&k, 300, 200, 390, 230); PaintRect(&k);
          Keep(&bg); st->enabled = 1;
          PenPat(&qd.gray); PenMode(notPatXor);
          SetRect(&r, m.h - 30, m.v - 30, m.h + 1, m.v + 1);
          RectRgn(ra, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(ra, ri, ra);
          ShowCursor();
          PaintRgn(ra);
          for (i = 0; i < 300 && ok; i++) {
              seed = (unsigned short)(seed * 25173 + 13849);
              r.right = m.h + 1 + (seed % 6); r.bottom = m.v + 1 + ((seed >> 7) % 6);
              seed = (unsigned short)(seed * 25173 + 13849);
              r.left = r.right - 20 - (seed % 100); r.top = r.bottom - 20 - ((seed >> 7) % 70);
              if (r.left < bg.left + 2) r.left = bg.left + 2;
              if (r.top < bg.top + 2) r.top = bg.top + 2;
              RectRgn(rb, &r); k = r; InsetRect(&k, 1, 1); RectRgn(ri, &k); DiffRgn(rb, ri, rb);
              XorRgn(ra, rb, rd);
              PaintRgn(rd);
              CopyRgn(rb, ra);
              if ((i & 15) == 15) { HideCursor(); PaintRgn(ra); ok = Same(&bg, msg); PaintRgn(ra); ShowCursor(); }
          }
          PaintRgn(ra);
          HideCursor();
          if (ok) ok = Same(&bg, msg);
          PenNormal();
          q = Cat(line, "gray marquee, 300 steps with the cursor on the corner: ");
          if (ok) q = Cat(q, "the area is as it was"); else { q = Cat(q, "LEFTOVER at step "); q = CatN(q, i); }
          q = Cat(q, ", "); q = CatN(q, (long)(CTX_L(PATFILL) - c0)); q = Cat(q, " pattern fills on the blitter");
          Say(line);
          if (!ok) { q = Cat(line, "   "); q = Cat(q, msg + 13); Say(line); }
          DisposeRgn(ra); DisposeRgn(rb); DisposeRgn(rd); DisposeRgn(ri);
      }
    }
    /* (h) the menu hilite (2026-12-08 night, pf4: "QuickTime Settings" hilites to a solid black bar,
       "Sound" correctly - with version 11 strings over textMax go to the ROM): text drawn by the ROM's
       CPU path, then the item's rect inverted on the blitter at once; against the ROM doing both */
    if (st->version >= 11) {
        long wasMax = CTX_L(TEXTMAX), wasMin = CTX_L(TEXTMIN);
        ok = 1; msg[0] = 0; n = 0;
        TextFont(0); TextSize(12);
        for (i = 0; i < 40 && ok; i++) {
            SetRect(&r, 160 + (i % 5), 130 + 14 * (i % 12) + (i / 12), 160 + (i % 5) + 180, 130 + 14 * (i % 12) + (i / 12) + 13);
            st->enabled = 0; EraseRect(&r); MoveTo(r.left + 4, r.top + 10); DrawString("\pQuickTime Settings"); InvertRect(&r); Keep(&r); InvertRect(&r); EraseRect(&r);
            st->enabled = 1; CTX_L(TEXTMAX) = 1; CTX_L(TEXTMIN) = 255;   /* every string to the ROM */
            MoveTo(r.left + 4, r.top + 10); DrawString("\pQuickTime Settings"); InvertRect(&r);
            ok = Same(&r, msg); n++;
            InvertRect(&r);
        }
        CTX_L(TEXTMAX) = wasMax; CTX_L(TEXTMIN) = wasMin;
        q = Cat(line, "ROM text, then an invert on the blitter: ");
        if (ok) { q = CatN(q, n); q = Cat(q, " ok"); } else { q = Cat(q, "FAIL"); q = Cat(q, msg); }
        Say(line);
    }
    st->enabled = 0; FillRect(&bg, &qd.white); st->enabled = 1;
}

/* the frame of the last pattern fill the extension did (psm[1]: the ROM's locals -152..-117 as
   9 longs, then the expansion's first bytes), after the first failing pattern: PATROW (-142, the
   low word of long 2), PATVMASK (-138, the low word of long 3), 16 bytes of the expansion */
/* the same, every time, with a label and the mode words: LOCMODE (the high word of long 0), PATHPOS (the
   high word of long 2), PATHMASK (the high word of long 3), DSTSHIFT (the low word of long 8) */
static void SayFrame2(const char *label)
{
    static const char hx[] = "0123456789ABCDEF";
    char line[200], *q;
    unsigned long *f = (unsigned long *)((char *)st + 1388 + 100);
    const unsigned char *x = (const unsigned char *)(f + 9);
    int i;
    if (st->version < 2) return;
    q = Cat(line, "  "); q = Cat(q, label); q = Cat(q, ": LOCMODE "); q = CatN(q, (long)(f[0] >> 16));
    q = Cat(q, " PATHPOS "); q = CatN(q, (long)(f[2] >> 16)); q = Cat(q, " PATROW "); q = CatN(q, (long)(f[2] & 0xFFFF));
    q = Cat(q, " PATHMASK "); q = CatN(q, (long)(f[3] >> 16)); q = Cat(q, " PATVMASK "); q = CatN(q, (long)(f[3] & 0xFFFF));
    q = Cat(q, " DSTSHIFT "); q = CatN(q, (long)(f[8] & 0xFFFF));
    *q = 0; Say(line);
    q = Cat(line, "    its expansion $");
    for (i = 0; i < 16; i++) { *q++ = hx[x[i] >> 4]; *q++ = hx[x[i] & 15]; if ((i & 3) == 3) *q++ = ' '; }
    *q = 0;
    Say(line);
}

static void SayFrame(void)
{
    static int said = 0;
    static const char hx[] = "0123456789ABCDEF";
    char line[120], *q;
    unsigned long *f = (unsigned long *)((char *)st + 1388 + 100);
    const unsigned char *x = (const unsigned char *)(f + 9);
    int i;
    if (said || st->version < 2) return;
    said = 1;
    q = Cat(line, "  its frame: PATROW "); q = CatN(q, (long)(f[2] & 0xFFFF));
    q = Cat(q, ", PATVMASK "); q = CatN(q, (long)(f[3] & 0xFFFF));
    q = Cat(q, ", expansion $");
    for (i = 0; i < 16; i++) { *q++ = hx[x[i] >> 4]; *q++ = hx[x[i] & 15]; if ((i & 3) == 3) *q++ = ' '; }
    *q = 0;
    Say(line);
}

static void RunPattern(const char *name, const Pattern *pat, PixPatHandle pp)
{
    Rect r;
    int dx, dy, n = 0, ok = 1;
    char msg[200], line[250];
    unsigned long f0 = CTX_L(PATFILL), c0 = CTX_L(PATCOPY);
    msg[0] = 0;
    for (dy = 0; dy <= 8 && ok; dy++)
        for (dx = 0; dx <= 8 && ok; dx++) {
            SetRect(&r, 20 + dx, 120 + dy, 20 + dx + 97 + dx, 120 + dy + 61 + dy);
            ok = CheckOne(&r, pat, pp, msg); n++;
        }
    if (ok) { SetRect(&r, 21, 121, 21 + 397, 121 + 203); ok = CheckOne(&r, pat, pp, msg); n++; }   /* a wide one: the scratch rows */
    { char *q = line; const char *s = name; while (*s) *q++ = *s++; *q++ = ':'; *q++ = ' ';
      if (ok) { Num(q, n); while (*q) q++; BlockMoveData(" rects ok: ", q, 11); q += 11;
                Num(q, (long)(CTX_L(PATFILL) - f0)); while (*q) q++; BlockMoveData(" fills, ", q, 8); q += 8;
                Num(q, (long)(CTX_L(PATCOPY) - c0)); while (*q) q++; BlockMoveData(" copies, ", q, 9); q += 9;
                Num(q, (long)(n - (CTX_L(PATFILL) - f0) - (CTX_L(PATCOPY) - c0))); while (*q) q++;
                BlockMoveData(" ROM", q, 4); q += 4; *q = 0; }
      else { BlockMoveData("FAIL", q, 4); q += 4; s = msg; while (*s) *q++ = *s++; *q = 0; } }
    Say(line);
    if (!ok) SayFrame();
}

/* 2026-12-10 night: the one-off pixel - the FIRST read after the ROM's fill returns the content from
   before the fill, every later read is right (the flushed re-reads of the 21:25 build). The plain
   sequence in a loop, counting the stale first reads: A = the ROM's fill, the read, a flushed re-read;
   B = the same with the blitter's fill of the rect between the iterations (PatCheck's own sequence);
   C = A with ~50 us between the fill and the read (a write still in flight would have landed) */
static void RunReadback(void)
{
    static const char hx[] = "0123456789ABCDEF";
    static const char *names[3] = { "the ROM's fill then the read", "with the blitter's fill between", "with ~50 us before the read" };
    Rect r;
    int it, v, n, fx = 0, fy = 0, fit = -1;
    unsigned char fgot = 0, ftrue = 0;
    char line[250], *q;
    SetRect(&r, 28, 120, 28 + 101, 120 + 61);                    /* screen x 44..144: PatCheck's rects with the window at 16 */
    for (v = 0; v < 3; v++) {
        n = 0; fit = -1;
        for (it = 0; it < 400; it++) {
            const Pattern *pat = (it & 1) ? &qd.dkGray : &qd.ltGray;
            short w = RowBytesOf(&r), h = r.bottom - r.top, y, x;
            unsigned char *p; int bad = 0;
            st->enabled = 0;
            FillRect(&r, pat);
            if (v == 2) { volatile long k; for (k = 0; k < 1000; k++) ; }   /* ~50 us of nothing */
            Keep(&r);
            FlushBoth();
            for (y = 0; y < h && !bad; y++) {
                p = ScreenAt(r.left, r.top + y);
                for (x = 0; x < w; x++)
                    if (p[x] != saved[(long)y * w + x]) {
                        bad = 1;
                        if (fit < 0) { fit = it; fx = x; fy = y; fgot = saved[(long)y * w + x]; ftrue = p[x]; }
                        break;
                    }
            }
            n += bad;
            if (v == 1) { EraseRect(&r); st->enabled = 1; FillRect(&r, pat); }
        }
        q = Cat(line, "read-back x400, "); q = Cat(q, names[v]); q = Cat(q, ": "); q = CatN(q, n); q = Cat(q, " stale first reads");
        if (fit >= 0) {
            q = Cat(q, "; the first at iteration "); q = CatN(q, fit); q = Cat(q, " +"); q = CatN(q, fx); *q++ = ','; q = CatN(q, fy);
            q = Cat(q, " read $"); *q++ = hx[fgot >> 4]; *q++ = hx[fgot & 15];
            q = Cat(q, " truly $"); *q++ = hx[ftrue >> 4]; *q++ = hx[ftrue & 15];
        }
        *q = 0; Say(line);
    }
    st->enabled = 1;
}

static void DrawReport(void)
{
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 16); DrawString("\pMegaMac PatCheck - pattern fills: the blitter against the ROM");
    TextFont(4); TextSize(9);
    { int dy = (nrep > 52) ? 9 : 10;                      /* 2026-12-11: 53+ lines (the GWorld line fell off the 52-line cap) */
      for (i = 0; i < nrep; i++) { MoveTo(16, 30 + dy * i); DrawString(report[i]); }
      TextFont(0); TextSize(12);
      MoveTo(16, 30 + dy * (nrep < 32 ? 32 : nrep) + 10); DrawString("\pClick or press a key to quit."); }
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    RGBColor red = { 0xFFFF, 0, 0 }, blk = { 0, 0, 0 }, dith = { 0x9000, 0x4000, 0xC000 };
    PixPatHandle pp;
    Boolean quitting = false;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    gd = GetMainDevice();
    base = (unsigned char *)(**(**gd).gdPMap).baseAddr;
    rb = (**(**gd).gdPMap).rowBytes & 0x3FFF;
    bpp = (**(**gd).gdPMap).pixelSize / 8;
    nib = ((**(**gd).gdPMap).pixelSize == 4);
    bounds = (**(**gd).gdPMap).bounds;
    SetRect(&r, 16, 24, 16 + 768, 600);   /* 48 report lines at 11 px, ~124 characters (Monaco 9), INSIDE the 800x600 screen: a window
                                             over a corner of the desktop gets the GrayRgn's rounded corner in its visRgn, and the
                                             hook's region gate then refuses every copy (21:40: 0 of 16 on the blitter) */
    win = NewCWindow(NULL, &r, "\pPatCheck", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    worg.h = 0; worg.v = 0; LocalToGlobal(&worg);
    saved = (unsigned char *)NewPtr(256L * 1024);
    basel = (unsigned char *)NewPtr(256L * 1024);
    st = (Gestalt(0x4D4D7164UL, &resp) == noErr && resp != 0 && ((QDState *)resp)->magic == 0x4D4D7164UL) ? (QDState *)resp : NULL;
    if (st == NULL) { Say("no QDAccel extension"); if (saved != NULL) { HideCursor(); RunRegionNoExt(); ShowCursor(); } }
    else if (saved == NULL) Say("no memory");
    else if (bpp == 0 && !nib) Say("the screen is not 4, 8 or 16 bit");
    else {
        { char line[80], *q; q = Cat(line, "screen: "); q = CatN(q, (**(**gd).gdPMap).pixelSize); q = Cat(q, " bit, extension version "); q = CatN(q, st->version); *q = 0; Say(line); }
        HideCursor();
        RunReadback();
        RunPattern("gray", &qd.gray, NULL);
        RunPattern("ltGray", &qd.ltGray, NULL);
        RunPattern("dkGray", &qd.dkGray, NULL);
        RunPattern("diagonal", &diag, NULL);
        RunPattern("cross", &cross, NULL);
        /* version 23 (2026-12-10): the same with the window at an ODD y - the ROM aligns a pattern's rows to the
           port's local origin (EXPAT[MINRECT.top & 15]), the hook aligned them to the device row: one row off in
           every window at an odd y (the report's window sits at an even one, so this never showed) */
        MoveWindow(win, 16, 25, false); worg.h = 0; worg.v = 0; LocalToGlobal(&worg);
        RunPattern("window at an odd y, gray", &qd.gray, NULL);
        RunPattern("window at an odd y, diagonal", &diag, NULL);
        MoveWindow(win, 16, 24, false); worg.h = 0; worg.v = 0; LocalToGlobal(&worg);
        RGBForeColor(&red);
        RunPattern("gray, red", &qd.gray, NULL);
        RunPattern("cross, red", &cross, NULL);
        RGBForeColor(&blk);
        pp = NewPixPat();
        MakeRGBPat(pp, &dith);
        RunPattern("RGB dither", NULL, pp);
        DisposePixPat(pp);
        OpenPort(&oldPort);
        RunOld();
        RunRegions();
        ClosePort(&oldPort);
        RunRop();
        RunMarquee();
        RunGWorld();
        st->enabled = 1;
        ShowCursor();
    }
    DrawReport();
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 10, NULL)) {
            switch (ev.what) {
                case mouseDown: case keyDown: quitting = true; break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawReport(); EndUpdate(win); }
                    break;
                default: break;
            }
        }
    }
    return 0;
}
