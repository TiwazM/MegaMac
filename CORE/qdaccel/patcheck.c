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
static short rb, bpp;
static Rect bounds;
static unsigned char *saved;          /* 256 KB from the heap: the widest rect at 16 bit */
static Str255 report[16];
static int nrep = 0;

static const Pattern diag  = {{0x80, 0x40, 0x20, 0x10, 0x08, 0x04, 0x02, 0x01}};
static const Pattern cross = {{0x81, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x81}};

static void Say(const char *s) { if (nrep < 16) { int n = 0; while (s[n] && n < 250) n++; report[nrep][0] = n; BlockMoveData(s, report[nrep] + 1, n); nrep++; } }
static void Num(char *p, long v) { Str255 s; NumToString(v, s); BlockMoveData(s + 1, p, s[0]); p[s[0]] = 0; }

static unsigned char *ScreenAt(short lx, short ly)
{
    Point g; g.h = lx; g.v = ly;
    LocalToGlobal(&g);
    return base + (long)(g.v - bounds.top) * rb + (long)(g.h - bounds.left) * bpp;
}

/* fill r with pat (type: 0 = Pattern, 1 = PixPat) with the extension off, then on; compare */
static int CheckOne(const Rect *r, const Pattern *pat, PixPatHandle pp, char *msg)
{
    short w = (r->right - r->left) * bpp, h = r->bottom - r->top, y, x;
    unsigned char *p;
    if ((long)w * h > 256L * 1024) return 1;
    st->enabled = 0;
    if (pp) FillCRect(r, pp); else FillRect(r, pat);
    for (y = 0; y < h; y++) { p = ScreenAt(r->left, r->top + y); for (x = 0; x < w; x++) saved[(long)y * w + x] = p[x]; }
    st->enabled = 1;
    EraseRect(r);                     /* so that a fill that does nothing is seen */
    if (pp) FillCRect(r, pp); else FillRect(r, pat);
    for (y = 0; y < h; y++) {
        p = ScreenAt(r->left, r->top + y);
        for (x = 0; x < w; x++)
            if (p[x] != saved[(long)y * w + x]) {
                char *q = msg;
                BlockMoveData(" rect ", q, 6); q += 6; Num(q, r->left); while (*q) q++; *q++ = ',';
                Num(q, r->top); while (*q) q++; BlockMoveData(" at +", q, 5); q += 5;
                Num(q, x / bpp); while (*q) q++; *q++ = ','; Num(q, y); while (*q) q++;
                BlockMoveData(" got $", q, 6); q += 6;
                { static const char hx[] = "0123456789ABCDEF"; *q++ = hx[p[x] >> 4]; *q++ = hx[p[x] & 15]; }
                BlockMoveData(" ROM $", q, 6); q += 6;
                { static const char hx[] = "0123456789ABCDEF"; unsigned char v = saved[(long)y * w + x]; *q++ = hx[v >> 4]; *q++ = hx[v & 15]; }
                *q = 0;
                return 0;
            }
    }
    return 1;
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
}

static void DrawReport(void)
{
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac PatCheck - pattern fills: the blitter against the ROM");
    TextFont(4); TextSize(9);
    for (i = 0; i < nrep; i++) { MoveTo(16, 40 + 12 * i); DrawString(report[i]); }
    TextFont(0); TextSize(12);
    MoveTo(16, 420); DrawString("\pClick or press a key to quit.");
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
    bounds = (**(**gd).gdPMap).bounds;
    SetRect(&r, 30, 40, 30 + 460, 40 + 440);
    win = NewCWindow(NULL, &r, "\pPatCheck", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    saved = (unsigned char *)NewPtr(256L * 1024);
    st = (Gestalt(0x4D4D7164UL, &resp) == noErr && resp != 0 && ((QDState *)resp)->magic == 0x4D4D7164UL) ? (QDState *)resp : NULL;
    if (st == NULL) Say("no QDAccel extension");
    else if (saved == NULL) Say("no memory");
    else if (bpp == 0) Say("the screen is not 8 or 16 bit");
    else {
        HideCursor();
        RunPattern("gray", &qd.gray, NULL);
        RunPattern("ltGray", &qd.ltGray, NULL);
        RunPattern("dkGray", &qd.dkGray, NULL);
        RunPattern("diagonal", &diag, NULL);
        RunPattern("cross", &cross, NULL);
        RGBForeColor(&red);
        RunPattern("gray, red", &qd.gray, NULL);
        RunPattern("cross, red", &cross, NULL);
        RGBForeColor(&blk);
        pp = NewPixPat();
        MakeRGBPat(pp, &dith);
        RunPattern("RGB dither", NULL, pp);
        DisposePixPat(pp);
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
