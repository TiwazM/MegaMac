/* MegaMac Quake: the files. Quake's paths have slashes ("id1/maps/e1m1.bsp", or
 * "Games:Quake:id1/pak0.pak" when the data sits on another volume), the File Manager
 * wants colons. The pak files are read with FSRead straight to their destination, not
 * through the C library's buffers. */
#include <string.h>
#include <stdio.h>
#include <Files.h>
#include <Errors.h>
#include <Memory.h>
#include "mac_quake.h"

char macBaseDir[256];                           /* "" (the application's folder) or "Volume:Quake:" */

void MacPath(const char *in, unsigned char *out)
{
    int n = 0;

    while (in[0] == '.' && in[1] == '/') in += 2;
    if (!strchr(in, ':')) out[++n] = ':';       /* relative to the application's folder */
    for (; *in && n < 254; in++) {
        if (*in == '/' || *in == '\\') {
            if (out[n] != ':') out[++n] = ':';
        } else out[++n] = *in;
    }
    out[0] = n;
}

/* stdio: config.cfg, saved games, demos */
#undef fopen
FILE *Mac_fopen(const char *path, const char *mode)
{
    unsigned char p[256];
    FILE *f;

    MacPath(path, p);
    p[p[0] + 1] = 0;
    f = fopen((char *)p + 1, mode);
    if (f) setvbuf(f, NULL, _IOFBF, 8192);      /* a demo is read a few hundred bytes at a time */
    return f;
}

/* the raw files, for mac_sys.c */
int MacOpenRead(const char *path, short *ref, long *len)
{
    unsigned char p[256];

    MacPath(path, p);
    if (HOpenDF(0, 0, p, fsRdPerm, ref) != noErr) return 0;
    if (GetEOF(*ref, len) != noErr) { FSClose(*ref); return 0; }
    return 1;
}

int MacOpenWrite(const char *path, short *ref)
{
    unsigned char p[256];
    OSErr e;

    MacPath(path, p);
    e = HCreate(0, 0, p, 'MMQk', 'QDAT');
    if (e != noErr && e != dupFNErr) return 0;
    if (HOpenDF(0, 0, p, fsRdWrPerm, ref) != noErr) return 0;
    SetEOF(*ref, 0);
    return 1;
}

void MacClose(short ref)            { FSClose(ref); }
void MacSeek(short ref, long pos)   { SetFPos(ref, fsFromStart, pos); }
long MacRead(short ref, void *dst, long n)  { FSRead(ref, &n, dst); return n; }
long MacWrite(short ref, void *src, long n) { FSWrite(ref, &n, src); return n; }

void QG_Mkdir(const char *path)
{
    unsigned char p[256];
    HParamBlockRec pb;

    MacPath(path, p);
    memset(&pb, 0, sizeof pb);
    pb.fileParam.ioNamePtr = p;
    PBDirCreateSync(&pb);
}

static int HasPak(const char *base)
{
    char path[300];
    short ref;
    long len;

    sprintf(path, "%sid1/pak0.pak", base);
    if (!MacOpenRead(path, &ref, &len)) return 0;
    FSClose(ref);
    return 1;
}

/* id1 next to the application, else "id1" or "Quake:id1" at the top of any mounted volume */
int MacFindData(void)
{
    static const char *const dirs[] = { "", "Quake:", "Games:Quake:", "games:Quake:" };
    HParamBlockRec pb;
    unsigned char name[64];
    int v, i;

    macBaseDir[0] = 0;
    if (HasPak("")) return 1;
    for (v = 1; v < 32; v++) {
        memset(&pb, 0, sizeof pb);
        name[0] = 0;
        pb.volumeParam.ioNamePtr = name;
        pb.volumeParam.ioVolIndex = v;
        if (PBHGetVInfoSync(&pb) != noErr) break;
        name[name[0] + 1] = 0;
        for (i = 0; i < 4; i++) {
            sprintf(macBaseDir, "%s:%s", (char *)name + 1, dirs[i]);
            if (HasPak(macBaseDir)) return 1;
        }
    }
    macBaseDir[0] = 0;
    return 0;
}

void MacFlushVolumes(void)
{
    HParamBlockRec pb;
    ParamBlockRec f;
    int v;

    for (v = 1; v < 32; v++) {
        memset(&pb, 0, sizeof pb);
        pb.volumeParam.ioVolIndex = v;
        if (PBHGetVInfoSync(&pb) != noErr) break;
        memset(&f, 0, sizeof f);
        f.ioParam.ioVRefNum = pb.volumeParam.ioVRefNum;
        PBFlushVolSync(&f);
    }
}
