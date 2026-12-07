#!/bin/sh
# MegaMac Quake: the hand-written 68k (vasm, Amiga syntax and names) -> ELF objects for
# the Retro68 link in build/asm; redefine.txt maps _name to GCC's plain name.
set -e
cd "$(dirname "$0")"
mkdir -p build/asm
for f in engine/*.s mac/*.s; do
	[ -f "$f" ] || continue
	o=build/asm/$(basename "$f" .s).o
	[ "$o" -nt "$f" ] && [ "$f" != engine/d_spans060rgb.s ] && continue
	vasmm68k_mot -quiet -Felf -m68060 -Iengine -Imac -o "$o" "$f"
done
