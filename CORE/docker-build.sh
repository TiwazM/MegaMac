#!/bin/zsh
# MegaMac: build a board bitstream in the Vivado Docker container on this Mac.
#
# Uses the same container as mega65-core's m65build/run-build.sh: the x86_64
# image m65build (Ubuntu 22.04 + build tools, run through Rosetta) with the
# vivado-on-mac folder mounted as /home/user (Vivado 2026.1 + its node-locked
# licence, which is why the MAC address is pinned) and this repository as /core.
#
# Usage:  CORE/docker-build.sh [R6|R4|R5|R3 ...]      (default: R6)
#         JOBS=<n> CORE/docker-build.sh R6             (Vivado jobs, default 8)
#         BUILD_CMD='vivado ...' CORE/docker-build.sh   (run that in CORE/ instead)
#
# Inside the container it compiles the QNICE assembler (the Vivado pre-synthesis
# hook m2m-rom/synth_pre.tcl -> make_rom.sh needs it as a Linux binary) and
# runs CORE/build_all.sh, which writes build_<board>.log next to it and the
# bitstream to CORE/CORE-<board>.runs/impl_1/mega65_<board>.bit.
set -e
here=${0:A:h}
repo=${here:h}
vom=$HOME/Documents/vivado-on-mac
image=m65build
boards=("$@")
[ ${#boards[@]} -gt 0 ] || boards=(R6)

[ -d "$vom/Xilinx" ] || { echo "ERROR: $vom/Xilinx not found (vivado-on-mac)"; exit 1; }
docker image inspect "$image" >/dev/null 2>&1 || { echo "ERROR: Docker image $image missing - build it with mega65-core/m65build/run-build.sh first"; exit 1; }

exec docker run --init --rm --platform linux/amd64 --user user \
  --mac-address="$(tr -d '\n\r\t ' < "$vom/scripts/mac_address")" \
  -v "$vom:/home/user" -v "$repo:/core" -e HOME=/home/user \
  -e JOBS="${JOBS:-8}" -e BOARDS="${boards[*]}" -e BUILD_CMD="${BUILD_CMD:-}" \
  "$image" bash /core/CORE/docker-build-inner.sh
