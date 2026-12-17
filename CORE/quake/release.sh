#!/bin/sh
# MegaMac Quake: the release files in build/release, from a clean build of this folder:
#   MegaMacQuake-V.iso  the CD image (Apple partition map + HFS, for the core's CD: line and
#                       other Macs): the folder Quake with the game, "Read Me" and an empty id1
#   MegaMacQuake-V.bin  the game as MacBinary
# No pak files: they are id's (the player adds them, ReadMe.txt says how).
#   release.sh 1.0          (DIRTY=1 allows uncommitted changes, for a trial run)
set -e
cd "$(dirname "$0")"
V=${1:?usage: release.sh VERSION}
for f in mac/mac_quake.h mac/mac_engine.h; do
    grep -q "#define MMQ_VERSION \"$V\"" $f || { echo "$f: MMQ_VERSION is not $V"; exit 1; }
done
grep -q "^	\"$V\",$" mac/quake.r || { echo "mac/quake.r: 'vers' is not $V"; exit 1; }
head -1 ReadMe.txt | grep -q " $V\$" || { echo "ReadMe.txt: the title is not version $V"; exit 1; }
if [ -z "$DIRTY" ] && [ -n "$(git status --porcelain -- .)" ]; then
    echo "uncommitted changes in CORE/quake (DIRTY=1 for a trial run):"; git status --short -- .; exit 1
fi
# a clean build: the objects only, the bench's reference programs in build/ stay
rm -rf build/asm build/asm2 build/engine build/mac build/Quake.bin build/Quake.code.bin* build/Quake.dsk build/Quake.map
./build.sh
OUT=build/release
rm -rf "$OUT"; mkdir -p "$OUT"
IMG=$OUT/MegaMacQuake-$V.iso
python3 apm.py "$IMG" 2
hformat -l "MegaMac Quake $V" "$IMG" 1 > /dev/null
hmount "$IMG" 1 > /dev/null
hmkdir ":Quake"; hmkdir ":Quake:id1"
hcopy -m build/Quake.bin ":Quake:Quake"
hcopy -t ReadMe.txt ":Quake:Read Me"; hattrib -t TEXT -c ttxt ":Quake:Read Me"
hls -lR; humount
cp build/Quake.bin "$OUT/MegaMacQuake-$V.bin"
echo "$(git rev-parse --short HEAD)$([ -n "$(git status --porcelain -- .)" ] && echo ' + uncommitted changes')" > "$OUT/source.txt"
cd "$OUT" && shasum -a 256 MegaMacQuake-$V.iso MegaMacQuake-$V.bin | tee SHA256SUMS
