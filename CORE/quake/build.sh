#!/bin/sh
# MegaMac Quake: build/Quake.bin (MacBinary) with vasm on this Mac and Retro68 in Docker.
#   build.sh          the game
#   build.sh cd DIR   then megamac-quake.iso with the game and DIR's pak0.pak (and pak1.pak),
#                     an HFS volume for the core's CD: line (not in git: the paks are id's)
set -e
cd "$(dirname "$0")"
./asm.sh 2>&1 | grep -v 'warning 62\|^$' || true
docker run --rm --platform linux/amd64 -v "$PWD":/w/quake -w /w/quake \
    ghcr.io/autc04/retro68:latest make -j8
ls -la build/Quake.bin
[ "$1" = cd ] || exit 0
P0=$(ls "$2"/[Pp][Aa][Kk]0.[Pp][Aa][Kk]); P1=$(ls "$2"/[Pp][Aa][Kk]1.[Pp][Aa][Kk] 2> /dev/null || true)
IMG=megamac-quake.iso
rm -f "$IMG"
python3 apm.py "$IMG" 64
hformat -l "MegaMac Quake" "$IMG" 1 > /dev/null
hmount "$IMG" 1 > /dev/null
hmkdir ":Quake"; hmkdir ":Quake:id1"
hcopy -m build/Quake.bin ":Quake:Quake"
hcopy -t ReadMe.txt ":Quake:Read Me"; hattrib -t TEXT -c ttxt ":Quake:Read Me"
hcopy -r "$P0" ":Quake:id1:pak0.pak"; [ -z "$P1" ] || hcopy -r "$P1" ":Quake:id1:pak1.pak"
hls -lR; humount
echo "$IMG written"
