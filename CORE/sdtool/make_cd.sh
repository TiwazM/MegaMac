#!/bin/sh
# MegaMac: megamac-tools.iso - an HFS volume "MegaMac Tools" with the SD card tool,
# for the core's CD: line (a bare HFS volume is a valid CD-ROM for the Mac's driver).
set -e
cd "$(dirname "$0")"
IMG=megamac-tools.iso
rm -f "$IMG"
dd if=/dev/zero of="$IMG" bs=1024 count=2048 2> /dev/null      # 2 MB, a multiple of 2048 bytes
hformat -l "MegaMac Tools" "$IMG" > /dev/null
hmount "$IMG" > /dev/null
hcopy -m build/SDTool.bin ":SD Card Tool"                       # MacBinary: both forks, type and creator
hcopy -m build/CPUInfo.bin ":CPU Info"                         # the 68040 control registers (cpuinfo.c)
if [ -f ../sonictest/build/SONICTest.bin ]; then             # the SONIC loopback / DMA coherency test (CORE/sonictest)
    hcopy -m ../sonictest/build/SONICTest.bin ":SONIC Test"
fi
if [ -f ../qdaccel/build/QDInit.bin ]; then hcopy -m ../qdaccel/build/QDInit.bin ":QDAccel INIT"; fi   # the extension itself (Extensions folder, restart)
if [ -f ../flpdrv/build/FlpInit.bin ]; then hcopy -m ../flpdrv/build/FlpInit.bin ":MegaMac Floppy"; fi   # the Floppy: driver extension (CORE/flpdrv; Extensions folder, restart)
for t in BlitTest QDBench QDAccel PatCheck TextCheck; do         # the blitter test, the QuickDraw bench, the accelerator's monitor, the pattern and text checks (CORE/qdaccel)
    if [ -f ../qdaccel/build/$t.bin ]; then hcopy -m ../qdaccel/build/$t.bin ":$t"; fi
done
if [ -f ../fputest/build/FPUTest.bin ]; then hcopy -m ../fputest/build/FPUTest.bin ":FPU Test"; fi   # the FPU hand-over stress test (CORE/fputest)
hcopy -t ReadMe.txt ":Read Me"
hattrib -t TEXT -c ttxt ":Read Me"                             # a SimpleText document
hls -l
humount
echo "$IMG written"
