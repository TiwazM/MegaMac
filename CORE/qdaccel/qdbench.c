/*
 * MegaMac: QDBench (M6.1, 2026-11-01). QuickDraw calls timed in a window of this
 * application: the fills, the scroll, CopyBits and text that the accelerator (QDAccel)
 * takes over, each run for about a second and reported in microseconds a call.
 * The window says whether the QDAccel extension is there.
 *
 * M6.4 (2026-11-09): with the extension installed every case is run TWICE, with the
 * extension switched off (the ROM's column) and on (the blitter's), and the gain is shown -
 * no restart, no second session. Text has a case for each string length (1, 5, 10 and 43
 * characters), because a string on the blitter costs a fixed amount (the ROM's rendering
 * into the 1-bit buffer, the staging, the cache flush) that only a longer string earns
 * back; the blitter column is run with the extension's shortest-string limit at 1, so it
 * shows where that limit belongs. A small EraseRect asks the same of the fills.
 *
 * 2026-11-09: the extension leaves text with the ROM after a start (the board's numbers: the
 * blitter column lost in every text row at 8 bit); the blitter column here still switches it
 * on, so the rows keep showing what the text path costs. Three rows draw through an old-style
 * GrafPort (OpenPort: a plain BitMap on the screen, global coordinates), which the extension
 * takes since its version 4. 2026-11-14: InvertRect, a patXor PaintRect and a srcOr CopyBits -
 * the raster operations a core with the blitter's ROP register does (extension version 5).
 */
#include <Multiverse.h>
#include "qdctx.h"

enum { B_ERASE, B_PAINT, B_FILLGRAY, B_FILLDKGRAY, B_SMALL, B_SCROLL1, B_SCROLL16, B_COPY,
       B_TEXT1, B_TEXT5, B_TEXT10, B_TEXT43, B_TEXTG9, B_LINES, B_OLDERASE, B_OLDSMALL, B_OLDCOPY,
       B_INVERT, B_INVSMALL, B_XORPAT, B_ORCOPY, B_GWCOPY, B_N };
static const void *names[B_N] = {
    "\pEraseRect 400x300", "\pPaintRect 400x300", "\pFillRect gray 400x300", "\pFillRect dkGray 400x300",
    "\pEraseRect 60x16", "\pScrollRect 400x300 by 1", "\pScrollRect 400x300 by 16", "\pCopyBits 300x200 in the window",
    "\pDrawText 1 char, Chicago 12", "\pDrawText 5 chars, Chicago 12", "\pDrawText 10 chars, Chicago 12",
    "\pDrawText 43 chars, Chicago 12", "\pDrawText 43 chars, Geneva 9", "\pMoveTo/LineTo 400 px",
    "\pEraseRect 400x300, old-style port", "\pEraseRect 60x16, old-style port", "\pCopyBits 300x200, old-style port",
    "\pInvertRect 400x300", "\pInvertRect 60x16", "\pPaintRect patXor gray 400x300", "\pCopyBits srcOr 300x200",
    "\pCopyBits 400x300 from a GWorld" };   /* 2026-11-15: a game's frame copy (Marathon: 640x480 a frame = 2.56 of this) - RAM to the screen, the ROM's at every depth */
static const char fox[] = "The quick brown fox jumps over the lazy dog";
static unsigned long us[3][B_N];       /* ROM, the blitter, (depth 4 with the shadow pass) the blitter with two commands a glyph */
static int done = 0, npass = 1;
static WindowPtr win;
static Boolean quitting = false;
static Rect area;                        /* the drawing area in the window */
static Rect garea;                       /* the same in global coordinates: the old-style port's */
static GrafPort oldPort;                 /* an old-style GrafPort on the screen (OpenPort: portBits = screenBits) */
static short depth;
static GWorldPtr gw = NULL;             /* the offscreen source of B_GWCOPY, at the screen's depth */
static Ctx *ctx;                         /* the QDAccel extension's state block, NULL = not installed */
static long wasOn = 0, wasText = 0, wasMin = 0, wasNib = 0, wasDst2 = 0, wasMax = 0;

static void Body(int which)
{
    Rect r = area, s, d;
    RgnHandle upd;
    switch (which) {
        case B_OLDERASE:   SetPort(&oldPort); EraseRect(&garea); SetPort(win); break;
        case B_OLDSMALL:
            SetRect(&s, garea.left + 33, garea.top + 21, garea.left + 93, garea.top + 37);
            SetPort(&oldPort); EraseRect(&s); SetPort(win);
            break;
        case B_OLDCOPY:
            SetRect(&s, garea.left, garea.top, garea.left + 300, garea.top + 200);
            SetRect(&d, garea.left + 50, garea.top + 50, garea.left + 350, garea.top + 250);
            SetPort(&oldPort); CopyBits(&oldPort.portBits, &oldPort.portBits, &s, &d, srcCopy, NULL); SetPort(win);
            break;
        case B_ERASE:      EraseRect(&r); break;
        case B_PAINT:      PaintRect(&r); break;
        case B_FILLGRAY:   FillRect(&r, &qd.gray); break;
        case B_FILLDKGRAY: FillRect(&r, &qd.dkGray); break;
        case B_SMALL:      SetRect(&s, area.left + 33, area.top + 21, area.left + 93, area.top + 37); EraseRect(&s); break;
        case B_SCROLL1:    upd = NewRgn(); ScrollRect(&r, 0, 1, upd); DisposeRgn(upd); break;
        case B_SCROLL16:   upd = NewRgn(); ScrollRect(&r, 0, 16, upd); DisposeRgn(upd); break;
        case B_COPY:
            SetRect(&s, area.left, area.top, area.left + 300, area.top + 200);
            SetRect(&d, area.left + 50, area.top + 50, area.left + 350, area.top + 250);
            CopyBits(&win->portBits, &win->portBits, &s, &d, srcCopy, NULL);
            break;
        case B_TEXT1:      MoveTo(area.left + 10, area.top + 150); DrawText((Ptr)fox, 0, 1); break;
        case B_TEXT5:      MoveTo(area.left + 10, area.top + 150); DrawText((Ptr)fox, 0, 5); break;
        case B_TEXT10:     MoveTo(area.left + 10, area.top + 150); DrawText((Ptr)fox, 0, 10); break;
        case B_TEXT43:
        case B_TEXTG9:     MoveTo(area.left + 10, area.top + 150); DrawText((Ptr)fox, 0, 43); break;
        case B_LINES:      MoveTo(area.left, area.top + 10); LineTo(area.left + 400, area.top + 10); break;
        case B_INVERT:     InvertRect(&r); break;
        case B_INVSMALL:   SetRect(&s, area.left + 33, area.top + 21, area.left + 93, area.top + 37); InvertRect(&s); break;
        case B_XORPAT:     PenMode(patXor); PenPat(&qd.gray); PaintRect(&r); PenNormal(); break;
        case B_ORCOPY:
            SetRect(&s, area.left, area.top, area.left + 300, area.top + 200);
            SetRect(&d, area.left + 50, area.top + 50, area.left + 350, area.top + 250);
            CopyBits(&win->portBits, &win->portBits, &s, &d, srcOr, NULL);
            break;
        case B_GWCOPY:
            if (gw != NULL) {
                SetRect(&s, 0, 0, 400, 300);
                CopyBits((BitMap *)*GetGWorldPixMap(gw), &win->portBits, &s, &r, srcCopy, NULL);
            }
            break;
    }
}

/* run the case until 60 ticks (1 s) have passed, at least 4 times; microseconds a call */
static void RunOne(int pass, int which)
{
    unsigned long t0, t1, guard = 0, n = 0;
    if (which == B_TEXTG9) { TextFont(4); TextSize(9); } else { TextFont(0); TextSize(12); }
    Body(which);                                 /* once untimed: the glyph cache's first render of a string's glyphs is not the call's cost */
    t0 = TickCount();
    while (TickCount() == t0 && ++guard < 400000UL) ;
    t0 = TickCount();
    do {
        Body(which); n++;
        t1 = TickCount();
    } while (t1 - t0 < 60 || n < 4);
    /* us = ticks * 16667 / n */
    us[pass][which] = (unsigned long)((t1 - t0) * 16667UL / n);
}

static void DrawWindow(void)
{
    Str255 s;
    int i, p;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac QDBench - QuickDraw calls, microseconds each");
    TextFont(4); TextSize(9);
    MoveTo(16, 36); DrawString("\pdepth "); NumToString(depth, s); DrawString(s);
    if (ctx == NULL) DrawString("\p   no QDAccel extension");
    else {
        DrawString("\p   QDAccel version "); NumToString(ctx->version, s); DrawString(s);
        if (ctx->version >= 3) {
            if (ctx->tplTest != 1) { DrawString("\p; text with the ROM (self-test "); NumToString(ctx->tplTest, s); DrawString(s); DrawString("\p)"); }
            else DrawString(wasText ? "\p; text on the blitter" : "\p; text is switched off, ON here for the blitter column");
            if (npass == 3) DrawString("\p; 3rd column: two commands a glyph");
        }
        if (ctx->version >= 5) {
            MoveTo(16, 48); DrawString(ctx->hwRop ? "\pcore with raster operations and the cache sweep (no flush after a blit)"
                                                  : "\pcore without raster operations (inverts, Or/Xor/Bic with the ROM)");
        }
        MoveTo(220, 60); DrawString("\pROM");
        MoveTo(290, 60); DrawString("\pblitter");
        if (npass == 3) { MoveTo(360, 60); DrawString("\p2 cmds"); }
        MoveTo(npass == 3 ? 430 : 360, 60); DrawString("\pgain");
    }
    for (i = 0; i < B_N; i++) {
        short y = 72 + 12 * i;
        MoveTo(16, y); DrawString((ConstStr255Param)names[i]);
        for (p = 0; p < npass; p++) {
            int k = p * B_N + i;
            MoveTo(220 + 70 * p, y);
            if (k < done) { NumToString((long)us[p][i], s); DrawString(s); }
            else if (k == done) DrawString("\p...");
        }
        if (npass >= 2 && B_N + i < done && us[1][i] != 0) {       /* the gain, one decimal */
            unsigned long g = us[0][i] * 10 / us[1][i];
            MoveTo(npass == 3 ? 430 : 360, y); NumToString((long)(g / 10), s); DrawString(s); DrawString("\p.");
            NumToString((long)(g % 10), s); DrawString(s); DrawString("\p x");
        }
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 341); DrawString(done < npass * B_N ? "\pRunning..." : "\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    GDHandle gd;
    long resp;
    Point o;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    gd = GetMainDevice();
    depth = (**(**gd).gdPMap).pixelSize;
    ctx = (Gestalt(QD_GESTALT, &resp) == noErr && resp != 0 && ((Ctx *)resp)->magic == QD_MAGIC) ? (Ctx *)resp : NULL;
    if (ctx != NULL) {
        npass = 2;
        wasOn = ctx->enabled;
        if (ctx->version >= 3) { wasText = ctx->textOn; wasMin = ctx->textMin; }
        if (ctx->version >= 11) wasMax = ctx->textMax;
        if (ctx->version >= 8 && ctx->hwNib) { wasNib = ctx->nibText; ctx->nibText = 1; }   /* the blitter column measures 4-bit text on the nibble template */
        if (ctx->version >= 10 && ctx->hwNib && ctx->hwDst2 && depth == 4) { npass = 3; wasDst2 = ctx->hwDst2; }   /* and a third pass with the pass off: two commands a glyph, same run */
    }
    SetRect(&r, 30, 40, 30 + (npass == 3 ? 520 : 460), 40 + 660);
    win = NewCWindow(NULL, &r, "\pQDBench", true, documentProc, (WindowPtr)-1L, true, 0);
    OpenPort(&oldPort);                          /* the whole screen, origin 0,0; never drawn outside the window's area */
    SetPort(win);
    SetRect(&area, 20, 348, 20 + 400, 348 + 300);
    {   /* the offscreen source: 400x300 at the screen's depth, a gray dither in it */
        CGrafPtr savePort; GDHandle saveDev; Rect gr;
        SetRect(&gr, 0, 0, 400, 300);
        if (NewGWorld(&gw, depth, &gr, NULL, NULL, 0) != noErr) gw = NULL;
        if (gw != NULL) {
            GetGWorld(&savePort, &saveDev);
            LockPixels(GetGWorldPixMap(gw));
            SetGWorld(gw, NULL);
            FillRect(&gr, &qd.gray);
            SetGWorld(savePort, saveDev);
        }
    }
    o.h = 0; o.v = 0; LocalToGlobal(&o);
    garea = area; OffsetRect(&garea, o.h, o.v);
    DrawWindow();
    while (done < npass * B_N) {
        int pass = done / B_N;
        if (ctx != NULL) {
            ctx->enabled = pass != 0;            /* pass 0: everything with the ROM */
            if (ctx->version >= 3 && pass >= 1) { ctx->textOn = (ctx->tplTest == 1); ctx->textMin = 1; }
            if (ctx->version >= 11 && pass >= 1) ctx->textMax = 0;   /* the blitter column measures every length (the cap is the default's business) */
            if (pass == 2) ctx->hwDst2 = 0;      /* the third column: the nibble template without the shadow pass */
        }
        RunOne(pass, done % B_N);
        if (ctx != NULL) {
            if (npass == 3) ctx->hwDst2 = wasDst2;
            ctx->enabled = wasOn;
            if (ctx->version >= 3) { ctx->textOn = wasText; ctx->textMin = wasMin; }
            if (ctx->version >= 11) ctx->textMax = wasMax;
        }
        done++;
        DrawWindow();
    }
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 10, NULL)) {
            switch (ev.what) {
                case mouseDown: case keyDown: quitting = true; break;
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawWindow(); EndUpdate(win); }
                    break;
                default: break;
            }
        }
    }
    if (ctx != NULL && ctx->version >= 8 && ctx->hwNib) ctx->nibText = wasNib;
    ClosePort(&oldPort);
    return 0;
}
