/*
 * MegaMac: TextCheck (M6.4, 2026-11-09). Does the accelerator's text draw what the ROM draws?
 * Each case - a font, size, style, transfer mode, ink and background, with and without a clip
 * rectangle that cuts the glyphs - is drawn at ten positions (x offsets 0, 1, 3, 5, 7 for every
 * bit phase of the template, two y offsets) twice: with the extension's text switch OFF (the
 * ROM's StdText), the screen's bytes under the test strip copied away, then with it ON (the
 * 1-bit rendering through the blitter's template command), and the bytes AND the pen position
 * after the call compared. A line a case: how many of the ten matched, how many of them the
 * blitter really did (a call the extension hands back to the ROM matches for free; the reason
 * is named), or the first differing pixel.
 * The switches are the state block's `textOn`, `textMin`, `enabled` (Gestalt 'MMqd', qdctx.h);
 * they are put back at the end.
 */
#include <Multiverse.h>
#include "qdctx.h"

typedef struct { const char *name; short font, size, face, mode, ink, dark, clip; const char *text; } TCase;

static const char fox[] = "The quick brown fox jumps over the lazy dog 0123456789";
static const char mid[] = "Quick brown fox, lazy dog 0123";
/* fonts: 0 Chicago, 3 Geneva, 4 Monaco, 20 Times, 21 Helvetica, 22 Courier; faces: 1 bold, 2 italic,
   4 underline, $20 condensed, $40 extended; modes: 1 srcOr, 3 srcBic; ink: 0 black, 1 red, 2 white */
static const TCase cases[] = {
    { "Chicago 12",               0, 12, 0,    1, 0, 0, 0, fox },
    { "Geneva 9",                 3,  9, 0,    1, 0, 0, 0, fox },
    { "Geneva 12 bold",           3, 12, 1,    1, 0, 0, 0, fox },
    { "Monaco 9",                 4,  9, 0,    1, 0, 0, 0, fox },
    { "Times 14 italic",         20, 14, 2,    1, 0, 0, 0, fox },
    { "Helvetica 18 underline",  21, 18, 4,    1, 0, 0, 0, mid },
    { "Helvetica 24 bold italic", 21, 24, 3,   1, 0, 0, 0, mid },
    { "Courier 12 condensed",    22, 12, 0x20, 1, 0, 0, 0, fox },
    { "Geneva 10 extended",       3, 10, 0x40, 1, 0, 0, 0, fox },
    { "Chicago 12, red",          0, 12, 0,    1, 1, 0, 0, fox },
    { "Chicago 12, white on navy", 0, 12, 0,   1, 2, 1, 0, fox },
    { "Geneva 9, srcBic on navy", 3,  9, 0,    3, 0, 1, 0, fox },
    { "Times 14 italic, srcBic", 20, 14, 2,    3, 0, 1, 0, fox },
    { "Chicago 12, clipped",      0, 12, 0,    1, 0, 0, 1, fox },
    { "Times 18 italic, clipped", 20, 18, 2,   1, 0, 0, 1, mid },
    { "Helvetica 24 italic, 3 chars", 21, 24, 2, 1, 0, 0, 0, "Wjf" },
    { "spaces only",              0, 12, 0,    1, 0, 0, 0, "     " },
};
#define NCASES ((int)(sizeof cases / sizeof cases[0]))
static const char *const whyName[16] = { "off", "busy", "not a colour port", "not the screen", "recording", "mode",
    "scaled", "style", "spacing", "font", "region", "count", "height", "width", "overflow", "nothing visible" };

static Ctx *ctx;
static WindowPtr win;
static GDHandle gd;
static unsigned char *base;
static short rb, bpp, nib;           /* nib: a 4-bit screen (2026-11-15): the compares take the packed bytes */
static Rect bounds, area;             /* the screen; the test strip in the window */
static unsigned char *saved;
#define SAVED_MAX (160L * 1024)
static Str255 report[24];
static int nrep = 0, nfail = 0;

static void Say(const char *s) { if (nrep < 24) { int n = 0; while (s[n] && n < 250) n++; report[nrep][0] = n; BlockMoveData(s, report[nrep] + 1, n); nrep++; } }
static char *Put(char *q, const char *s) { while (*s) *q++ = *s++; *q = 0; return q; }
static char *PutNum(char *q, long v) { Str255 s; NumToString(v, s); BlockMoveData(s + 1, q, s[0]); q += s[0]; *q = 0; return q; }
static char *PutHex2(char *q, unsigned char v) { static const char hx[] = "0123456789ABCDEF"; *q++ = hx[v >> 4]; *q++ = hx[v & 15]; *q = 0; return q; }

static unsigned char *ScreenAt(short lx, short ly)
{
    Point g; g.h = lx; g.v = ly;
    LocalToGlobal(&g);
    if (nib) return base + (long)(g.v - bounds.top) * rb + ((g.h - bounds.left) >> 1);
    return base + (long)(g.v - bounds.top) * rb + (long)(g.h - bounds.left) * bpp;
}
/* the bytes of the strip's rows (4 bit: from the byte of the first pixel to the byte of the last) */
static short StripBytes(void)
{
    Point g; g.h = area.left; g.v = area.top;
    if (!nib) return (short)((area.right - area.left) * bpp);
    LocalToGlobal(&g);
    return (short)((((g.h - bounds.left) + (area.right - area.left) - 1) >> 1) - ((g.h - bounds.left) >> 1) + 1);
}

/* the strip in the case's background, the port's colours and clip as the case wants them */
static void Prep(const TCase *c)
{
    static RGBColor navy = { 0, 0, 0x8000 }, white = { 0xFFFF, 0xFFFF, 0xFFFF }, black = { 0, 0, 0 },
                    red = { 0xDD00, 0x0800, 0x0600 }, yellow = { 0xFFFF, 0xFFFF, 0 };
    Rect all = win->portRect, cut;
    ClipRect(&all);
    RGBForeColor(c->dark ? &navy : &white);
    PaintRect(&area);
    RGBForeColor(c->ink == 1 ? &red : c->ink == 2 ? &white : &black);
    RGBBackColor(c->mode == 3 ? &yellow : &white);
    if (c->clip) { SetRect(&cut, 60, area.top + 22, 300, area.top + 37); ClipRect(&cut); }
}

/* draw the case at (dx, dy) with the ROM, then with the blitter; compare the strip and the pen */
static int CheckOne(const TCase *c, short dx, short dy, char *msg)
{
    short w = StripBytes(), h = area.bottom - area.top, y, x, len = 0;
    Point pr, pb;
    unsigned char *p;
    char *q;
    while (c->text[len]) len++;
    TextFont(c->font); TextSize(c->size); TextFace(c->face); TextMode(c->mode);
    ctx->textOn = 0;
    Prep(c);
    MoveTo(area.left + 16 + dx, area.top + 40 + dy);
    DrawText((Ptr)c->text, 0, len);
    GetPen(&pr);
    for (y = 0; y < h; y++) { p = ScreenAt(area.left, area.top + y); for (x = 0; x < w; x++) saved[(long)y * w + x] = p[x]; }
    ctx->textOn = 1;
    Prep(c);
    MoveTo(area.left + 16 + dx, area.top + 40 + dy);
    DrawText((Ptr)c->text, 0, len);
    GetPen(&pb);
    for (y = 0; y < h; y++) {
        p = ScreenAt(area.left, area.top + y);
        for (x = 0; x < w; x++)
            if (p[x] != saved[(long)y * w + x]) {
                q = Put(msg, " dx "); q = PutNum(q, dx); q = Put(q, " dy "); q = PutNum(q, dy);
                q = Put(q, ": pixel "); q = PutNum(q, (nib ? x * 2 : x / bpp) - 16 - dx); q = Put(q, ","); q = PutNum(q, y - 40 - dy);
                q = Put(q, " from the pen is $"); q = PutHex2(q, p[x]);
                q = Put(q, ", the ROM's $"); q = PutHex2(q, saved[(long)y * w + x]);
                return 0;
            }
    }
    if (pr.h != pb.h || pr.v != pb.v) {
        q = Put(msg, " dx "); q = PutNum(q, dx); q = Put(q, ": the pen ends at "); q = PutNum(q, pb.h); q = Put(q, ","); q = PutNum(q, pb.v);
        q = Put(q, ", the ROM's at "); q = PutNum(q, pr.h); q = Put(q, ","); q = PutNum(q, pr.v);
        return 0;
    }
    return 1;
}

static void RunCase(const TCase *c)
{
    static const short dxs[5] = { 0, 1, 3, 5, 7 };
    unsigned long done0 = ctx->textDone, why0[16];
    int i, dy, n = 0, ok = 1;
    char msg[200], line[250], *q;
    for (i = 0; i < 16; i++) why0[i] = ctx->textWhy[i];
    msg[0] = 0;
    for (dy = 0; dy < 2 && ok; dy++)
        for (i = 0; i < 5 && ok; i++) { ok = CheckOne(c, dxs[i], (short)dy, msg); n++; }
    q = Put(line, c->name); q = Put(q, ": ");
    if (ok) {
        long blit = (long)(ctx->textDone - done0);
        q = PutNum(q, n); q = Put(q, " match, "); q = PutNum(q, blit); q = Put(q, " on the blitter");
        if (blit < n)
            for (i = 0; i < 15; i++)
                if (ctx->textWhy[i] != why0[i]) { q = Put(q, " - the ROM kept the rest: "); q = Put(q, whyName[i]); break; }
    } else { q = Put(q, "FAIL"); q = Put(q, msg); nfail++; }
    Say(line);
}

static void DrawReport(void)
{
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12); TextFace(0); TextMode(srcOr);
    MoveTo(16, 20); DrawString("\pMegaMac TextCheck - text: the blitter against the ROM");
    TextFont(4); TextSize(9);
    for (i = 0; i < nrep; i++) { MoveTo(16, 38 + 12 * i); DrawString(report[i]); }
    TextFont(0); TextSize(12);
    MoveTo(16, 366); DrawString("\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    RGBColor blk = { 0, 0, 0 }, wht = { 0xFFFF, 0xFFFF, 0xFFFF };
    Boolean quitting = false;
    char line[200], *q;
    int i;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    gd = GetMainDevice();
    base = (unsigned char *)(**(**gd).gdPMap).baseAddr;
    rb = (**(**gd).gdPMap).rowBytes & 0x3FFF;
    bpp = (**(**gd).gdPMap).pixelSize / 8;
    nib = ((**(**gd).gdPMap).pixelSize == 4);
    bounds = (**(**gd).gdPMap).bounds;
    SetRect(&r, 20, 40, 20 + 600, 40 + 380);
    win = NewCWindow(NULL, &r, "\pTextCheck", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    SetRect(&area, 8, 282, 592, 342);
    saved = (unsigned char *)NewPtr(SAVED_MAX);
    ctx = (Gestalt(QD_GESTALT, &resp) == noErr && resp != 0 && ((Ctx *)resp)->magic == QD_MAGIC) ? (Ctx *)resp : NULL;
    if (ctx == NULL) Say("no QDAccel extension");
    else if (ctx->version < 3) Say("the QDAccel extension is an older one without text: put the new one into the Extensions folder and restart");
    else if (saved == NULL) Say("no memory");
    else if ((bpp == 0 && !nib) || (long)(area.right - area.left) * (nib ? 1 : bpp) * (area.bottom - area.top) > SAVED_MAX) Say("the screen is not 4, 8 or 16 bit");
    else if (nib && (ctx->version < 8 || !ctx->hwNib)) Say("4 bit: this core or extension has no nibble template - text stays with the ROM, nothing to compare");
    else if (ctx->tplTest != 1) {
        q = Put(line, "the extension's template self-test failed at its start (result "); q = PutNum(q, ctx->tplTest);
        q = Put(q, "): text stays with the ROM, nothing to compare");
        Say(line);
    } else {
        long wasOn = ctx->enabled, wasText = ctx->textOn, wasMin = ctx->textMin, wasNib = (ctx->version >= 8) ? ctx->nibText : 0;
        long wasMax = (ctx->version >= 11) ? (long)ctx->textMax : 0;
        q = Put(line, "depth "); q = PutNum(q, nib ? 4 : bpp * 8); q = Put(q, ", template self-test passed, extension version "); q = PutNum(q, ctx->version);
        Say(line);
        HideCursor();
        ctx->enabled = 1; ctx->textMin = 1;
        if (ctx->version >= 11) ctx->textMax = 0;               /* every length */
        if (nib) ctx->nibText = 1;                               /* 4 bit: the nibble template, whatever the default */
        for (i = 0; i < NCASES; i++) RunCase(&cases[i]);
        ctx->enabled = wasOn; ctx->textOn = wasText; ctx->textMin = wasMin;
        if (ctx->version >= 11) ctx->textMax = (unsigned long)wasMax;
        if (ctx->version >= 8) ctx->nibText = wasNib;
        r = win->portRect; ClipRect(&r);
        RGBForeColor(&blk); RGBBackColor(&wht);
        ShowCursor();
        if (nfail == 0) Say("ALL CASES MATCH THE ROM");
        else { q = PutNum(line, nfail); q = Put(q, " CASES DIFFER - switch text off in the QDAccel monitor (t) and report the lines above"); Say(line); }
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
