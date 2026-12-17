MegaMac Quake 1.0

Drag the folder "Quake" from the CD to a hard disk and open Quake there. (It also
runs from the CD, but then it cannot save games or settings.) It needs a 68040 with
its FPU, a screen with 256 colors (it switches by itself) and 22 MB of memory (36 MB are better).

The game data is id's and not on the release's CD: put your pak0.pak (the shareware
or the full version's) and, of the full version, pak1.pak into the folder "id1" inside
"Quake". On a MegaMac: copy them onto the SD card, then to the Mac with the SD Card
Tool from the MegaMac tools CD.

Keys (Options > Customize controls changes them)
  W A S D or the arrow keys   move, strafe / turn
  mouse                       look; button = fire
  CTRL                        fire
  SPACE or RETURN             jump
  E / C                       swim up / down
  1 - 8                       weapons
  F3 options   F5 load   F7 quick save   F9 quick load
  ESC                         menu
  arrow-left key (top left)   console
  MEGA + Q                    quit at once

Speed
  Options > Video Options: "Doubled" fills the screen, "Actual size" is faster.
  Options > Screen size makes the view smaller, which helps most.
  Options > Video Options, L: half the lines - the 3D view is drawn in every second
  line (the others repeat it, or stay black), about a quarter more frames. In the
  console: r_halflines 1 (repeated), 2 (black), 0 (off); it is saved with the settings.
  Options > Show Frame Rate.
  d_mipscale 1.4 in the console: coarser textures, a little faster (1 = normal).
  In the console, "bench" runs demo1 with a time table; it ends up in the file
  profile.txt in the id1 folder.

A text file "Quake Options" next to Quake is its command line, for example:
  -mem 20 +map e1m1          (-nosound turns the sound off, -log writes a log)

There is no CD music and no network play.

Quake is (C) 1996-1997 id Software; the program is free under the GNU General
Public License, version 2. It is based on WarpQuake (github.com/andrzej79/WarpQuake).
