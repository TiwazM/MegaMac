# MegaMac: the SD card tool for the Macintosh (built with Retro68, see build.sh)
cmake_minimum_required(VERSION 3.9)
project(SDTool C)
add_application(SDTool sdtool.c)
add_application(CPUInfo cpuinfo.c)
set_source_files_properties(cpuinfo.c PROPERTIES COMPILE_FLAGS "-m68040")   # the FPU instructions of the timing loops
