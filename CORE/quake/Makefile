# MegaMac Quake: run by build.sh inside the Retro68 container (the vasm objects in
# build/asm come from the Mac side, where vasmm68k_mot lives).
#
# The FPU runs in round-to-zero mode for the whole program (mac_main.c sets the FPCR),
# so a plain FMOVE.L FPn,<ea> truncates as a C cast wants. The C is compiled for the
# 68060, whose casts are FINTRZ + FMOVE.L, and fintrz.py removes the FINTRZ - on a 68040
# it is not in hardware (a trap into the ROM's FPSP, thousands of clocks), and GCC's own
# 68040 sequence rewrites the FPCR twice per cast. The result is assembled as 68040 code
# and checked for anything else a 68040 has to emulate.
T      := /Retro68-build/toolchain
P      := $(T)/bin/m68k-apple-macos-
B      := build
ASM    ?= 1
OPT    ?= -O2
CFLAGS := -std=gnu89 -m68060 $(OPT) -fomit-frame-pointer -fno-strict-aliasing -fwrapv -fcommon \
          -fno-math-errno -fno-trapping-math -ffinite-math-only -fno-signed-zeros -fno-builtin-printf \
          -fno-tree-vectorize -w -iquote engine -iquote mac -DWQ_ASM=$(ASM) -DMEGAMAC=1 $(DEFS)
CSRC   := $(wildcard engine/*.c) $(wildcard mac/*.c)
# what runs together sits together: the instruction cache has 4 KB
HOT1   := engine/d_edge engine/d_scan asm2/d_ispans040 asm2/d_spans060 engine/d_surf engine/r_surf asm2/r_surf060
HOT2   := asm2/r_bsp060 asm2/r_face060 asm2/r_iedge040 asm2/r_edge060 engine/r_edge
HOT    := $(patsubst %,$(B)/%.o,$(HOT1) $(HOT2))
OBJ    := $(patsubst %.c,$(B)/%.o,$(CSRC))
AOBJ   := $(if $(filter 1,$(ASM)),$(patsubst $(B)/asm/%.o,$(B)/asm2/%.o,$(wildcard $(B)/asm/*.o)))

all: $(B)/Quake.bin

$(B)/%.o: %.c $(wildcard engine/*.h) $(wildcard mac/*.h) Makefile fintrz.py
	@mkdir -p $(@D)
	@echo "  CC $<"
	@$(P)gcc $(CFLAGS) -S -o $(B)/$*.s $<
	@python3 fintrz.py $(B)/$*.s
	@$(P)gcc -m68040 -c -o $@ $(B)/$*.s

# the vasm objects under GCC's names: _symbol -> symbol, CODE/DATA/BSS -> .text/.data/.bss
$(B)/asm2/%.o: $(B)/asm/%.o
	@mkdir -p $(@D)
	@$(P)nm $< | sed -n 's/.* _\([A-Za-z0-9_]*\)$$/_\1 \1/p' | sort -u > $(B)/asm2/$*.sym
	@$(P)objcopy --redefine-syms=$(B)/asm2/$*.sym --rename-section CODE=.text,alloc,load,readonly,code,contents \
	    --rename-section DATA=.data,alloc,load,data,contents --rename-section BSS=.bss,alloc $< $@

$(B)/Quake.code.bin: $(OBJ) $(AOBJ)
	@echo "  LD $@"
	@$(P)gcc -m68040 -o $@ $(if $(filter 1,$(ASM)),$(HOT) $(filter-out $(HOT),$(OBJ) $(AOBJ)),$(OBJ)) -lm -Wl,-Map,$(B)/Quake.map

$(B)/Quake.bin: $(B)/Quake.code.bin mac/quake.r
	$(T)/bin/Rez $(T)/m68k-apple-macos/RIncludes/Retro68APPL.r -I$(T)/m68k-apple-macos/RIncludes \
	    --copy $(B)/Quake.code.bin mac/quake.r -o $@ -t APPL -c MMQk --cc $(B)/Quake.dsk
