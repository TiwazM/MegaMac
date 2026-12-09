/*
 * MegaMac: QDAccel, the monitor (M6.1, 2026-11-01). The accelerator itself is the
 * extension (qdinit.c): this application finds its state block through Gestalt 'MMqd' and
 * shows the counters - the StdRect/StdBits calls taken by the blitter, the reasons the
 * others went to the ROM, the calls by verb - once a second. A click in the window flips
 * the extension's `enabled` switch (every call goes to the ROM while it is off), so QDBench
 * can run with and without the blitter in one session. M6.4 (2026-11-09): the text path's
 * lines (the template self-test, StdText calls and the reasons the ROM kept them, the
 * transfer modes the _BitBlt hook refuses on the screen); t switches text on the blitter
 * on and off (it is off after a start since 2026-11-09: at 8 bit the ROM is faster), + and -
 * set the shortest string it takes, q quits. Version 4: the old-style ports' counters and the
 * _BitBlt hook's pattern gate. Version 5: the raster operations (the core's blitter ORs, XORs
 * and BICs; the inverts) and whether the core sweeps the cache itself (no flush).
 *
 * History: until 2026-11-01 this application installed the patches itself and found out
 * that the Process Manager keeps an application's trap patches private to it.
 */
#include <Multiverse.h>
#include "blit.h"

#include "qdctx.h"                /* the extension's state block */

static Ctx *ctx;
static WindowPtr win;
static Boolean quitting = false;

static void HexStr(unsigned long v, Str255 s)
{
    static const char d[] = "0123456789ABCDEF";
    int i;
    s[0] = 8;
    for (i = 0; i < 8; i++) s[8 - i] = d[(v >> (4 * i)) & 15];
}

static void ShowCount(short y, const void *label, unsigned long v)
{
    Str255 s;
    MoveTo(16, y); DrawString((ConstStr255Param)label);
    MoveTo(200, y); NumToString((long)v, s); DrawString(s);
}

static GWorldPtr back = NULL;             /* the offscreen back buffer: the window is redrawn once a second, and an erase + redraw
                                             on the screen flickered (2026-11-16); drawn there, copied over in one CopyBits */

static void DrawContent(void)
{
    static const void *whyNames[] = { "\pold port's colours", "\pnot the screen", "\pdepth", "\pverb", "\pmode/pen",
        "\ppattern not solid", "\pregion not a rect", "\precording", "\pempty", "\pmask", "\psource", "\psize", "\ptoo big", "\pswitched off" };
    Str255 s;
    int i;
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac QDAccel - QuickDraw on the blitter");
    TextFont(4); TextSize(9);
    if (ctx == NULL) {
        MoveTo(16, 38); DrawString("\pThe QDAccel extension is not installed (put it in the Extensions folder and restart;");
        MoveTo(16, 50); DrawString("\pthe mouse button held during the start skips it).");
    } else {
        MoveTo(16, 38); DrawString("\pextension version "); NumToString(ctx->version, s); DrawString(s);
        DrawString(ctx->enabled ? "\p installed, ENABLED - click to switch it off" : "\p installed, OFF - click to switch it on");
        ShowCount(56, "\pflush selector", (unsigned long)ctx->flushSel);
        if (ctx->version >= 5) {
            MoveTo(240, 56);
            if (ctx->hwRop) {
                DrawString("\pcore: raster ops + cache sweep (no flush)   ROP calls Or/Xor/Bic ");
                NumToString((long)ctx->bbRop[1], s); DrawString(s); DrawString("\p/");
                NumToString((long)ctx->bbRop[2], s); DrawString(s); DrawString("\p/");
                NumToString((long)ctx->bbRop[3], s); DrawString(s);
            } else DrawString("\pcore without raster ops: inverts and Or/Xor/Bic stay with the ROM");
        }
        ShowCount(70, "\pStdRect calls / on the blitter", ctx->rectCalls); MoveTo(260, 70); NumToString((long)ctx->rectDone, s); DrawString(s);
        ShowCount(84, "\pStdBits calls / on the blitter", ctx->bitsCalls); MoveTo(260, 84); NumToString((long)ctx->bitsDone, s); DrawString(s);
        MoveTo(16, 102); DrawString("\pto the ROM because:");
        for (i = 0; i < 14; i++) ShowCount(116 + 12 * i, whyNames[i], ctx->why[i]);
        MoveTo(240, 116); DrawString("\pverbs 0..4:");
        for (i = 0; i < 5; i++) { MoveTo(320, 116 + 12 * i); NumToString((long)ctx->verbs[i], s); DrawString(s); }
        MoveTo(240, 174); DrawString("\pblock at $"); HexStr((unsigned long)ctx, s); DrawString(s);   /* for ctxdump.py (2026-12-09): no heap scan */
        MoveTo(240, 186); DrawString("\pStdRect at $"); HexStr((unsigned long)NGetTrapAddress(_StdRect, kToolboxTrapType), s); DrawString(s);
        MoveTo(240, 198); DrawString("\pold one at $"); HexStr((unsigned long)ctx->oldRect, s); DrawString(s);
        MoveTo(240, 222); DrawString("\pBitBlt "); NumToString((long)ctx->bbCalls, s); DrawString(s);
        DrawString("\p  fills "); NumToString((long)ctx->bbFill, s); DrawString(s);
        DrawString("\p  copies "); NumToString((long)ctx->bbCopy, s); DrawString(s);
        MoveTo(240, 234); DrawString("\pto ROM: ");
        for (i = 0; i < 8; i++) { NumToString((long)ctx->bbWhy[i], s); DrawString(s); DrawString("\p "); }
        MoveTo(240, 246); DrawString("\p(off inv mode dst depth pat src size)");
        if (ctx->version >= 2) {
            MoveTo(240, 258); DrawString("\ppatterns: fills "); NumToString((long)ctx->bbPatFill, s); DrawString(s);
            DrawString("\p  copies "); NumToString((long)ctx->bbPatCopy, s); DrawString(s);
            DrawString("\p  to ROM ");
            for (i = 0; i < 4; i++) { NumToString((long)ctx->bbWhy2[i], s); DrawString(s); DrawString("\p "); }
            DrawString("\p(shape stride room width)");
        }
        MoveTo(240, 210); DrawString("\pstarts "); NumToString((long)ctx->starts, s); DrawString(s);
        DrawString("\p  exit "); NumToString((long)ctx->exitWhy, s); DrawString(s);
        DrawString("\p  blits "); NumToString((long)ctx->logN, s); DrawString(s);
        if (ctx->version >= 13) DrawString(ctx->syncEnd == 2 ? "\p  wait before the ROM draws (w)" : ctx->syncEnd == 1 ? "\p  wait at the end of every blit (w)" : "\p  NO wait (w)");
        if (ctx->version >= 15) DrawString(ctx->bbShield ? "\p  hook shields the cursor (s)" : "\p  hook does NOT shield (s)");
        if (ctx->version >= 3) {                 /* M6.4: text, and what the _BitBlt hook refuses on the screen */
            int n = 0;
            MoveTo(16, 296); DrawString("\ptext: ");
            if (ctx->tplTest != 1) { DrawString("\pwith the ROM, the template self-test said "); NumToString(ctx->tplTest, s); DrawString(s); }
            else DrawString(ctx->textOn ? "\pON THE BLITTER (t: off)" : "\poff (t: on)");
            DrawString("\p   strings of "); NumToString(ctx->textMin, s); DrawString(s); DrawString("\p characters and more (+/-)");
            if (ctx->version >= 11) {                /* version 11: the cap (the ROM's text is fast on the M9 cores) */
                if (ctx->textMax == 0) DrawString("\p, no cap ([ ])");
                else { DrawString("\p, up to "); NumToString((long)ctx->textMax, s); DrawString(s); DrawString("\p ([ ])"); }
            }
            MoveTo(16, 308); DrawString("\pStdText calls "); NumToString((long)ctx->textCalls, s); DrawString(s);
            DrawString("\p   on the blitter "); NumToString((long)ctx->textDone, s); DrawString(s);
            DrawString("\p   characters "); NumToString((long)ctx->textChars, s); DrawString(s);
            MoveTo(16, 320); DrawString("\pto ROM: ");
            for (i = 1; i < 15; i++) { NumToString((long)ctx->textWhy[i], s); DrawString(s); DrawString("\p "); }
            DrawString("\p  nothing visible: "); NumToString((long)ctx->textWhy[T_EMPTY], s); DrawString(s);
            MoveTo(16, 332); DrawString("\p(busy port screen recording mode scaled style spacing font region count height width overflow)");
            MoveTo(16, 348); DrawString("\pBitBlt refused on the screen, mode:calls  ");
            for (i = 0; i < 64 && n < 10; i++)
                if (ctx->bbModes[i]) {
                    NumToString(i, s); DrawString(s); DrawString("\p:"); NumToString((long)ctx->bbModes[i], s); DrawString(s); DrawString("\p  ");
                    n++;
                }
            MoveTo(16, 360); DrawString("\pstate block at $"); HexStr((unsigned long)ctx, s); DrawString(s);
            if (ctx->version >= 6) {
                DrawString("\p   glyph cache: blits "); NumToString((long)ctx->txBlits, s); DrawString(s);
                DrawString("\p  rendered "); NumToString((long)ctx->txMiss, s); DrawString(s);
                DrawString("\p  resets "); NumToString((long)ctx->txReset, s); DrawString(s);
            }
            if (ctx->version >= 7) {                     /* 4-bit fills / copies / copies of odd parity (the ROM's) */
                MoveTo(16, 372); DrawString("\p4 bit: fills/copies/odd "); NumToString((long)ctx->nibFill, s); DrawString(s);
                DrawString("\p/"); NumToString((long)ctx->nibCopy, s); DrawString(s);
                DrawString("\p/"); NumToString((long)ctx->nibOdd, s); DrawString(s);
                if (ctx->version >= 8) DrawString(!ctx->hwNib ? "\p (no nibble template: text to the ROM)" :
                                                  ctx->nibText ? "\p (text on the nibble template, n: off)" : "\p (text to the ROM, n: nibble template)");
                if (ctx->version >= 10 && ctx->hwNib) DrawString(ctx->hwDst2 ? "\p, one command a glyph" : "\p, two commands a glyph (no shadow pass)");
            }
        }
        if (ctx->version >= 4) {                 /* old-style ports on the screen, the _BitBlt hook's pattern gate */
            MoveTo(16, 384); DrawString("\pold ports (calls/blitter/not the screen): rects ");
            NumToString((long)ctx->opCalls[0], s); DrawString(s); DrawString("\p / "); NumToString((long)ctx->opDone[0], s); DrawString(s);
            DrawString("\p / "); NumToString((long)ctx->opOff[0], s); DrawString(s);
            DrawString("\p  copies "); NumToString((long)ctx->opCalls[1], s); DrawString(s); DrawString("\p / ");
            NumToString((long)ctx->opDone[1], s); DrawString(s); DrawString("\p / "); NumToString((long)ctx->opOff[1], s); DrawString(s);
            DrawString("\p  colours refused "); NumToString((long)ctx->opColor, s); DrawString(s);
            if (ctx->version >= 9) {                 /* the copy from RAM (M6-ramcopy) */
                MoveTo(16, 408); DrawString(ctx->hwRam ? "\pcopies from RAM: " : "\pno copy from RAM (core, 24-bit mode or virtual memory): ");
                NumToString((long)ctx->rcCopies, s); DrawString(s);
                DrawString("\p   refused ");
                for (i = 0; i < 4; i++) { NumToString((long)ctx->rcWhy[i], s); DrawString(s); DrawString("\p "); }
                DrawString("\p(not RAM, depth, colours, 4 bit)");
                if (ctx->hwRam) DrawString(ctx->hwRamPush ? "\p  one cache push a copy" : "\p  a handshake a line");
            }
            MoveTo(16, 396); DrawString("\ppattern gate: RAM up to $"); HexStr(ctx->ramTop, s); DrawString(s);
            DrawString("\p   refused ");
            for (i = 0; i < 4; i++) { NumToString((long)ctx->bbGate[i], s); DrawString(s); DrawString("\p "); }
            DrawString("\p(null, above, short, long)");
            if (ctx->bbGate[0] + ctx->bbGate[1] + ctx->bbGate[2] + ctx->bbGate[3] != 0) {
                DrawString("\p   last $"); HexStr(ctx->bbGateSmp[0], s); DrawString(s);
                DrawString("\p, "); NumToString((long)ctx->bbGateSmp[1], s); DrawString(s); DrawString("\p bytes");
            }
        }
    }
    TextFont(0); TextSize(12);
    if (ctx != NULL && ctx->version >= 16) {
        static const char *cls[7] = { "\p1 fills", "\p2 patterns", "\p3 copies", "\p4 RAM copies", "\p5 StdRect", "\p6 StdBits", "\p7 region check" };
        MoveTo(16, 416); DrawString("\pkeys 1-6: ");
        for (i = 0; i < 3; i++) { DrawString((ConstStr255Param)cls[i]); DrawString((ctx->opMask & (1UL << i)) ? "\p ON  " : "\p off  "); }
        MoveTo(260, 416);
        for (i = 3; i < (ctx->version >= 20 ? 7 : 6); i++) { DrawString((ConstStr255Param)cls[i]); DrawString((ctx->opMask & (1UL << i)) ? "\p ON  " : "\p off  "); }
        if (ctx->version >= 20) { DrawString("\p refused "); NumToString((long)ctx->bbRgn, s); DrawString(s); }
    }
    MoveTo(16, 428); DrawString("\pClick: on/off.  t: text.  w: wait after blits.  s: shield.  1-6: classes.  q: quit.");
    if (back == NULL) DrawString("\p   (no back buffer)");
}

static void DrawWindow(void)
{
    CGrafPtr savePort;
    GDHandle saveDev;
    SetPort(win);
    if (back == NULL) { DrawContent(); return; }
    GetGWorld(&savePort, &saveDev);
    LockPixels(GetGWorldPixMap(back));
    SetGWorld(back, NULL);
    DrawContent();
    SetGWorld(savePort, saveDev);
    CopyBits((BitMap *)*GetGWorldPixMap(back), &win->portBits, &win->portRect, &win->portRect, srcCopy, NULL);
    UnlockPixels(GetGWorldPixMap(back));
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    ctx = (Gestalt(QD_GESTALT, &resp) == noErr && resp != 0 && ((Ctx *)resp)->magic == QD_GESTALT) ? (Ctx *)resp : NULL;
    SetRect(&r, 8, 42, 8 + 624, 42 + 436);          /* fits a 640x480 screen; Monaco 9 = 104 columns */
    win = NewCWindow(NULL, &r, "\pQDAccel", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    if (NewGWorld(&back, 0, &win->portRect, NULL, NULL, useTempMem) != noErr) back = NULL;   /* the screen's depth, from temporary memory (272 KB at 8 bit - more than the application's heap); without it: direct */
    DrawWindow();
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 60, NULL)) {
            switch (ev.what) {
                case mouseDown:
                    if (ctx != NULL) { ctx->enabled = !ctx->enabled; DrawWindow(); }
                    break;
                case keyDown: {
                    char c = (char)(ev.message & charCodeMask);
                    if (c == 'q' || c == 'Q' || ctx == NULL || ctx->version < 3) quitting = true;
                    else if (c == 't' || c == 'T') { if (ctx->tplTest == 1) ctx->textOn = !ctx->textOn; }
                    else if ((c == 'n' || c == 'N') && ctx->version >= 8 && ctx->hwNib) ctx->nibText = !ctx->nibText;
                    else if (c == '+' || c == '=') { if (ctx->textMin < 255) ctx->textMin++; }
                    else if (c == '-') { if (ctx->textMin > 1) ctx->textMin--; }
                    else if (c == ']' && ctx->version >= 11) { if (ctx->textMax < 255) ctx->textMax++; }
                    else if (c == '[' && ctx->version >= 11) { if (ctx->textMax > 0) ctx->textMax--; }
                    else if ((c == 's' || c == 'S') && ctx->version >= 15) ctx->bbShield = !ctx->bbShield;
                    else if (c >= '1' && c <= '7' && ctx->version >= 16 && (c < '7' || ctx->version >= 20)) ctx->opMask ^= 1UL << (c - '1');
                    else if ((c == 'w' || c == 'W') && ctx->version >= 13) ctx->syncEnd = (ctx->syncEnd + 1) % (ctx->version >= 14 ? 3 : 2);
                    DrawWindow();
                    break;
                }
                case updateEvt:
                    if ((WindowPtr)ev.message == win) { BeginUpdate(win); DrawWindow(); EndUpdate(win); }
                    break;
                default: break;
            }
        } else if (ctx != NULL) {
            DrawWindow();
        }
    }
    return 0;
}
