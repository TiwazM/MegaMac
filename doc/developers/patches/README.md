# Patches for upstream

`ap040-released-fp-done-in-flush.patch` (MegaMac, 2026-10-26, commit 2c2efbc) - for
Megamiga's `rtl/ap040/ap040_ea_fetch.v` (the Minimig submodule; identical to the copy
this fork took) and for ranzbak/AP68040-pipelined, whose EA-fetch it is.

A floating-point operation the core RELEASES at `accepted` (register-destination
arithmetic, FDIV/FSQRT/FMUL... running in the background while integer execution goes
on) sets `fp_bg`; its `done` clears it. That clearing clause sat in EA-fetch's
normal-path branch, below `else if (flush)`. An interrupt entry redirects EX, which is a
`flush` clock for EA-fetch: a `done` landing in that one clock was never seen, `fp_bg`
stayed set, and the next FP instruction waited at P_START for ever - the machine looks
alive (interrupts, the mouse) while the program is gone. A 4-clock FADD rarely has its
`done` in such a clock; a 28-clock FDIV in a loop meets a 60 Hz interrupt within
milliseconds. Seen as: CPU Info's FDIV loop hanging on every build, MacBench 4.0's
Floating Point test hanging. The patch takes the `done` (and a released operation's
exception) in the flush and the store-fault branches as the normal path does.

Proof: `CORE/sim/mac/run_fdiv_irq.sh` - the core alone with the real FPU
(`tb_fdiv_irq.sv`: FDIV.X FP1,FP0 / SUBQ / BNE, a level-1 autovector interrupt every N
clocks). Before the patch it hangs at N = 61 with `fp_bg` = 1 and the unit idle; after
it, it passes at every N tried (41..131 and none). `tb_fpu_fdiv.sv` shows the unit
itself divides fine (28 clocks).
