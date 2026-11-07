/*
 * MegaMac: QDAccel, the monitor (M6.1, 2026-11-01). The accelerator itself is the
 * extension (qdinit.c): this application finds its state block through Gestalt 'MMqd' and
 * shows the counters - the StdRect/StdBits calls taken by the blitter, the reasons the
 * others went to the ROM, the calls by verb - once a second. A click in the window flips
 * the extension's `enabled` switch (every call goes to the ROM while it is off), so QDBench
 * can run with and without the blitter in one session; a key quits.
 *
 * History: until 2026-11-01 this application installed the patches itself and found out
 * that the Process Manager keeps an application's trap patches private to it.
 */
#include <Multiverse.h>
#include "blit.h"

typedef struct Ctx {
    unsigned long magic;
    long          version;
    long          enabled;
    long          flushSel;
    void         *oldRect, *oldBits;
    unsigned long rectCalls, rectDone, bitsCalls, bitsDone;
    unsigned long why[16];
    unsigned long verbs[8];
    unsigned long smp[3][32];      /* the last pattern refused (qdinit.c PatSample), read from RAM */
    unsigned long starts, exitWhy, logN;
    unsigned long log[16][4];
    unsigned long oldBitBlt, bbCalls, bbFill, bbCopy, bbWhy[8];   /* the _BitBlt hook (M6.2) */
    unsigned long bbPatFill, bbPatCopy, bbWhy2[4];                 /* pattern fills (M6.3): strided fills, scratch copies; to the ROM: shape, stride, room, width */
} Ctx;

#define QD_GESTALT 0x4D4D7164UL   /* 'MMqd' */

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

static void DrawWindow(void)
{
    static const void *whyNames[] = { "\pnot a colour port", "\pnot the screen", "\pdepth", "\pverb", "\pmode/pen",
        "\ppattern not solid", "\pregion not a rect", "\precording", "\pempty", "\pmask", "\psource", "\psize", "\ptoo big", "\pswitched off" };
    Str255 s;
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac QDAccel - QuickDraw on the blitter");
    TextFont(4); TextSize(9);
    if (ctx == NULL) {
        MoveTo(16, 38); DrawString("\pThe QDAccel extension is not installed (put it in the Extensions folder and restart;");
        MoveTo(16, 50); DrawString("\pthe mouse button held during the start skips it).");
    } else {
        MoveTo(16, 38); DrawString(ctx->enabled ? "\pextension installed, ENABLED - click to switch it off" : "\pextension installed, OFF - click to switch it on");
        ShowCount(56, "\pflush selector", (unsigned long)ctx->flushSel);
        ShowCount(70, "\pStdRect calls / on the blitter", ctx->rectCalls); MoveTo(260, 70); NumToString((long)ctx->rectDone, s); DrawString(s);
        ShowCount(84, "\pStdBits calls / on the blitter", ctx->bitsCalls); MoveTo(260, 84); NumToString((long)ctx->bitsDone, s); DrawString(s);
        MoveTo(16, 102); DrawString("\pto the ROM because:");
        for (i = 0; i < 14; i++) ShowCount(116 + 12 * i, whyNames[i], ctx->why[i]);
        MoveTo(240, 116); DrawString("\pverbs 0..4:");
        for (i = 0; i < 5; i++) { MoveTo(320, 116 + 12 * i); NumToString((long)ctx->verbs[i], s); DrawString(s); }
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

    }
    TextFont(0); TextSize(12);
    MoveTo(16, 306); DrawString("\pClick: on/off. Any key: quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    long resp;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    ctx = (Gestalt(QD_GESTALT, &resp) == noErr && resp != 0 && ((Ctx *)resp)->magic == QD_GESTALT) ? (Ctx *)resp : NULL;
    SetRect(&r, 60, 60, 60 + 420, 60 + 312);
    win = NewCWindow(NULL, &r, "\pQDAccel", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    DrawWindow();
    while (!quitting) {
        if (WaitNextEvent(everyEvent, &ev, 60, NULL)) {
            switch (ev.what) {
                case mouseDown:
                    if (ctx != NULL) { ctx->enabled = !ctx->enabled; DrawWindow(); }
                    break;
                case keyDown: quitting = true; break;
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
