# MegaMac: the Floppy driver extension for the Macintosh (built with Retro68, build.sh)
cmake_minimum_required(VERSION 3.9)
project(FlpDrv C)
set_source_files_properties(flpinit.c PROPERTIES COMPILE_FLAGS "-m68040 -O2")

# The extension: a flat code resource (Elf2Mac --mac-flat, its own _start) wrapped by Rez
# as 'INIT' 128 in a file of type INIT (flpinit.r); FlpInit.bin is the MacBinary for the CD.
add_executable(FlpInit flpinit.c)
target_link_options(FlpInit PRIVATE "LINKER:--mac-flat")
set_target_properties(FlpInit PROPERTIES OUTPUT_NAME FlpInit.flt)
add_custom_command(
    OUTPUT FlpInit.bin
    COMMAND ${REZ} ${CMAKE_CURRENT_SOURCE_DIR}/flpinit.r -o FlpInit.bin -t INIT -c MMfd
    DEPENDS FlpInit ${CMAKE_CURRENT_SOURCE_DIR}/flpinit.r
    WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
add_custom_target(FlpInit_INIT ALL DEPENDS FlpInit.bin)
