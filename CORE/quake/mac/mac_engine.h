/* MegaMac Quake: the engine's view of the Macintosh C library glue (quakedef.h includes it) */
#ifndef MAC_ENGINE_H
#define MAC_ENGINE_H
#include <stdio.h>
FILE *Mac_fopen(const char *path, const char *mode);    /* "id1/config.cfg" -> ":id1:config.cfg" */
#define fopen Mac_fopen
#endif
