/* MegaMac Quake: the sound, through the Sound Manager's double buffers.
 *
 * Quake mixes 16-bit stereo at 11 kHz (the rate of its own samples) into a ring. The
 * Sound Manager plays 8-bit stereo at 22254.5 Hz, which is what the Macintosh's sound chip
 * runs at, so it converts nothing: at every interrupt that wants a buffer, SndFill makes
 * two output frames of each ring frame. What has been played is cleared, so that a pause
 * in the game (a level being loaded) is silent instead of the last half second over and
 * over. 11127 Hz is told to the game as 11025: its samples then need no resampling, and
 * one percent of pitch is inaudible. */
#include <string.h>
#include <stdio.h>
#include <Sound.h>
#include <Memory.h>
#include <Errors.h>
#include "mac_quake.h"

#define RING        8192                    /* frames, a power of two: 0.74 s */
#define OUTFRAMES   512                     /* output frames a buffer: 23 ms, 256 of the ring */
#define RATE        0x56EE8BA3              /* rate22khz: 22254.54545 */

static unsigned long          ring[RING];   /* left << 16 | right */
static volatile unsigned long played;       /* ring frames handed over so far */
static SndChannelPtr          chan;
static SndDoubleBufferHeader  head;
static SndDoubleBufferPtr     bufs[2];
static int                    on;

static void Fill(SndDoubleBufferPtr b)
{
    unsigned long  pos = played & (RING - 1);
    unsigned long *s = ring + pos;          /* RING is a multiple of OUTFRAMES/2: never wraps inside */
    unsigned long *d = (unsigned long *)b->dbSoundData;
    unsigned long  v, o;
    int n;

    for (n = OUTFRAMES / 2; n > 0; n--) {
        v = *s;
        *s++ = 0;
        v ^= 0x80008000UL;                  /* signed -> the chip's offset binary */
        o = (v >> 16) & 0xFF00;             /* L in bits 15..8 ... */
        o |= (v >> 8) & 0x00FF;             /* ... R below */
        *d++ = o << 16 | o;
    }
    played += OUTFRAMES / 2;
    b->dbNumFrames = OUTFRAMES;
    b->dbFlags |= dbBufferReady;
}

/* interrupt time: no Toolbox calls, the program's data is at absolute addresses */
static pascal void SndFill(SndChannelPtr c, SndDoubleBufferPtr b)
{
    Fill(b);
}

void QG_SoundShutdown(void)
{
    int i;

    if (chan) SndDisposeChannel(chan, true);
    chan = NULL;
    for (i = 0; i < 2; i++) {
        if (bufs[i]) DisposePtr((Ptr)bufs[i]);
        bufs[i] = NULL;
    }
    on = 0;
}

void *QG_SoundInit(int *frames, int *rate)
{
    OSErr e;
    int i;

    if (MacOption("-nosound")) return NULL;
    QG_SoundShutdown();
    memset(ring, 0, sizeof ring);
    played = 0;
    e = SndNewChannel(&chan, sampledSynth, 0x00C0 /* initStereo */, NULL);
    if (e != noErr) {
        MacLog("SndNewChannel: %d\n", e);
        chan = NULL;
        return NULL;
    }
    for (i = 0; i < 2; i++) {
        bufs[i] = (SndDoubleBufferPtr)NewPtrClear(sizeof(SndDoubleBuffer) + OUTFRAMES * 2);
        if (!bufs[i]) { QG_SoundShutdown(); return NULL; }
        head.dbhBufferPtr[i] = bufs[i];
        Fill(bufs[i]);
    }
    head.dbhNumChannels = 2;
    head.dbhSampleSize = 8;
    head.dbhCompressionID = 0;
    head.dbhPacketSize = 0;
    head.dbhSampleRate = RATE;
    head.dbhDoubleBack = (SndDoubleBackUPP)SndFill;
    e = SndPlayDoubleBuffer(chan, &head);
    if (e != noErr) {
        MacLog("SndPlayDoubleBuffer: %d\n", e);
        QG_SoundShutdown();
        return NULL;
    }
    on = 1;
    *frames = RING;
    *rate = 11025;
    return ring;
}

/* what is heard now is one buffer behind what was handed over last */
int QG_SoundPos(void)
{
    return played & (RING - 1);
}

const char *QG_SoundInfo(void)
{
    return on ? "Sound Manager, 22 kHz 8-bit stereo" : "no sound";
}

int QG_SoundListModes(qgaudiomode_t *modes, int max)        { return 0; }
void QG_SoundGetSettings(unsigned long *mode, int *freq)    { *mode = 0; *freq = 11025; }
void QG_SoundSetSettings(unsigned long mode, int freq)      { }
