# MegaMac: the SONIC loopback / DMA coherency test for the Macintosh (built with Retro68, see build.sh)
cmake_minimum_required(VERSION 3.9)
project(SONICTest C)
add_application(SONICTest sonictest.c)
set_source_files_properties(sonictest.c PROPERTIES COMPILE_FLAGS "-m68040")   # CPUSHA / PTEST: a 68040 only
