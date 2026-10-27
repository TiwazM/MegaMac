#!/bin/sh
# MegaMac: one frame of the MEGA65's HDMI output as a PNG, through the UGREEN capture card
# and MEGA65 Studio's live self-test (2026-10-27). Shows the real picture, OSM overlay
# included (CORE/tools/screenshot.py reads the Mac's VRAM, so never the overlay). ~5 s.
#   CORE/tools/hdmigrab.sh [out.png]   (default: hdmi.png in the current directory)
# The camera permission belongs to MEGA65 Studio (granted once in System Settings); an
# ffmpeg run under another app waits for a grant that never comes.
OUT="${1:-hdmi.png}"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
exec open -g -n -W -a "$HOME/Applications/MEGA65 Studio.app" --args --selftest-live "UGREEN 15390" "$OUT"
