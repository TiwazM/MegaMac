# MegaMac: the QuickDraw accelerator and its tests for the Macintosh (built with Retro68, build.sh)
cmake_minimum_required(VERSION 3.9)
project(QDAccel C)
add_application(BlitTest blittest.c)
add_application(QDBench qdbench.c)
add_application(QDAccel qdaccel.c)
add_application(PatCheck patcheck.c)
add_application(TextCheck textcheck.c)
set_source_files_properties(blittest.c qdbench.c qdaccel.c patcheck.c textcheck.c qdinit.c PROPERTIES COMPILE_FLAGS "-m68040 -O2")

# The extension: a flat code resource (Elf2Mac --mac-flat, its own _start) wrapped by Rez
# as 'INIT' 128 in a file of type INIT (qdinit.r); QDInit.bin is the MacBinary for the CD.
add_executable(QDInit qdinit.c)
target_link_options(QDInit PRIVATE "LINKER:--mac-flat")
set_target_properties(QDInit PROPERTIES OUTPUT_NAME QDInit.flt)
add_custom_command(
    OUTPUT QDInit.bin
    COMMAND ${REZ} ${CMAKE_CURRENT_SOURCE_DIR}/qdinit.r -o QDInit.bin -t INIT -c MMqd
    DEPENDS QDInit ${CMAKE_CURRENT_SOURCE_DIR}/qdinit.r
    WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
add_custom_target(QDInit_INIT ALL DEPENDS QDInit.bin)
