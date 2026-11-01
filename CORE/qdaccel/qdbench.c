/*
 * MegaMac: QDBench (M6.1, 2026-11-01). QuickDraw calls timed in a window of this
 * application: the fills, the scroll, CopyBits and text that the accelerator (QDAccel)
 * takes over, each run for about a second and a half and reported in microseconds a call.
 * Run it before and after QDAccel is installed: the same numbers, the gain of each case.
 * The window says whether _StdRect and _StdBits are patched (their trap addresses point
 * into RAM then, not into the ROM at $40800000).
 */
#include <Multiverse.h>

enum { B_ERASE, B_PAINT, B_FILLGRAY, B_FILLDKGRAY, B_SCROLL1, B_SCROLL16, B_COPY, B_TEXT, B_LINES, B_N };
static const void *names[B_N] = {
    "\pEraseRect 400x300", "\pPaintRect 400x300", "\pFillRect gray 400x300", "\pFillRect dkGray 400x300",
    "\pScrollRect 400x300 by 1", "\pScrollRect 400x300 by 16", "\pCopyBits 300x200 in the window",
    "\pDrawString 40 chars", "\pMoveTo/LineTo 400 px" };
static unsigned long us[B_N];
static int done = 0;
static WindowPtr win;
static Boolean quitting = false;
static Rect area;                        /* the drawing area in the window */
static short depth;
static Boolean rectPatched, bitsPatched;

static void Body(int which)
{
    Rect r = area, s, d;
    RgnHandle upd;
    switch (which) {
        case B_ERASE:      EraseRect(&r); break;
        case B_PAINT:      PaintRect(&r); break;
        case B_FILLGRAY:   FillRect(&r, &qd.gray); break;
        case B_FILLDKGRAY: FillRect(&r, &qd.dkGray); break;
        case B_SCROLL1:    upd = NewRgn(); ScrollRect(&r, 0, 1, upd); DisposeRgn(upd); break;
        case B_SCROLL16:   upd = NewRgn(); ScrollRect(&r, 0, 16, upd); DisposeRgn(upd); break;
        case B_COPY:
            SetRect(&s, area.left, area.top, area.left + 300, area.top + 200);
            SetRect(&d, area.left + 50, area.top + 50, area.left + 350, area.top + 250);
            CopyBits(&win->portBits, &win->portBits, &s, &d, srcCopy, NULL);
            break;
        case B_TEXT:       MoveTo(area.left + 10, area.top + 150); DrawString("\pThe quick brown fox jumps over the lazy dog"); break;
        case B_LINES:      MoveTo(area.left, area.top + 10); LineTo(area.left + 400, area.top + 10); break;
    }
}

/* run the case until 90 ticks (1.5 s) have passed, at least 4 times; microseconds a call */
static void RunOne(int which)
{
    unsigned long t0, t1, guard = 0, n = 0;
    t0 = TickCount();
    while (TickCount() == t0 && ++guard < 400000UL) ;
    t0 = TickCount();
    do {
        Body(which); n++;
        t1 = TickCount();
    } while (t1 - t0 < 90 || n < 4);
    /* us = ticks * 16667 / n */
    us[which] = (unsigned long)((t1 - t0) * 16667UL / n);
}

/* System 7 patches these traps into RAM itself, so "not in the ROM" says nothing: look
   for QDAccel's trampoline (move.l (sp)+,a1 = $225F, pea = $4879) at the trap address */
static Boolean Patched(unsigned short trap)
{
    unsigned short *a = (unsigned short *)NGetTrapAddress(trap, kToolboxTrapType);
    return a != NULL && a[0] == 0x225F && a[1] == 0x4879;
}

static void DrawWindow(void)
{
    Str255 s;
    int i;
    SetPort(win);
    EraseRect(&win->portRect);
    TextFont(0); TextSize(12);
    MoveTo(16, 20); DrawString("\pMegaMac QDBench - QuickDraw calls, microseconds each");
    TextFont(4); TextSize(9);
    MoveTo(16, 36); DrawString("\pdepth "); NumToString(depth, s); DrawString(s);
    DrawString("\p   _StdRect "); DrawString(rectPatched ? "\pQDAccel" : "\pnot ours");
    DrawString("\p   _StdBits "); DrawString(bitsPatched ? "\pQDAccel" : "\pnot ours");
    for (i = 0; i < B_N; i++) {
        short y = 54 + 14 * i;
        MoveTo(16, y); DrawString((ConstStr255Param)names[i]);
        MoveTo(220, y);
        if (i < done) { NumToString((long)us[i], s); DrawString(s); }
        else if (i == done) DrawString("\p...");
    }
    TextFont(0); TextSize(12);
    MoveTo(16, 190); DrawString(done < B_N ? "\pRunning..." : "\pClick or press a key to quit.");
}

int main(void)
{
    EventRecord ev;
    Rect r;
    GDHandle gd;
    InitGraf(&qd.thePort); InitFonts(); InitWindows(); InitMenus(); TEInit(); InitDialogs(NULL); InitCursor();
    gd = GetMainDevice();
    depth = (**(**gd).gdPMap).pixelSize;
    rectPatched = Patched(_StdRect);
    bitsPatched = Patched(_StdBits);
    SetRect(&r, 30, 40, 30 + 460, 40 + 560);
    win = NewCWindow(NULL, &r, "\pQDBench", true, documentProc, (WindowPtr)-1L, true, 0);
    SetPort(win);
    SetRect(&area, 20, 210, 20 + 400, 210 + 300);
    DrawWindow();
    while (done < B_N) {
        RunOne(done);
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
    return 0;
}
