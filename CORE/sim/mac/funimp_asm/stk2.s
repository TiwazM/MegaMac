; stk2.s = stk.s with CPUSHA DC in front of every sequence (the 2-mod-4 pushes then miss the cache and
; drain through the 16-bit adapter as two posted words - the board's path for a cold stack line).
; stk.s - MegaMac 2026-11-04 (fline2): the coordinator's stack sequences, directed - LINK/UNLK, MOVEM.L to/from
; the stack, move.l An,-(sp)/(sp)+, PEA, interleaved with FADD/FMUL on registers, FMOVE.X fp0,-(sp)/(sp)+,
; FMOVEM.X, FSAVE/FRESTORE, FMOVE.L Dn,fp0, with and without a mispredicted branch in front of the FP
; instruction; a checkpoint after every sequence. Run with the stack and data in the bus-only region:
;   GEN="--head=rand3_head_isl.inc" run_rand_isl2.sh stk   (and --stk=$03C3E000 for 4 mod 4)
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	link	a6,#-16			; s1: LINK, an FP op, a pointer push/pop, UNLK
	fadd.x	fp1,fp0
	move.l	a5,-(sp)
	move.l	(sp)+,a5
	unlk	a6
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	link	a6,#-32			; s2: LINK, FMOVE.X through the stack, UNLK
	fmove.x	fp0,-(sp)
	fmove.x	(sp)+,fp1
	unlk	a6
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	movem.l	d0-d5/a4-a5,-(sp)	; s3: MOVEM push, FMUL, MOVEM pop
	fmul.x	fp2,fp3
	movem.l	(sp)+,d0-d5/a4-a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	movem.l	d0-d5/a4-a5,-(sp)	; s4: MOVEM push, FMOVEM.X push/pop, MOVEM pop
	fmovem.x fp0-fp3,-(sp)
	fmovem.x (sp)+,fp0-fp3
	movem.l	(sp)+,d0-d5/a4-a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	move.l	a4,-(sp)		; s5: two pointer pushes, FSAVE/FRESTORE, two pops
	move.l	a5,-(sp)
	fsave	-(sp)
	frestore (sp)+
	movea.l	(sp)+,a5
	movea.l	(sp)+,a4
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	pea	8(a5)			; s6: PEA, FMOVE.L Dn,fp0, the pushed address popped into a5
	fmove.l	d2,fp0
	movea.l	(sp)+,a5
	subq.l	#8,a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	move.l	a5,-(sp)		; s7: a pointer push, an UNIMPLEMENTED one (the handler's frames on this stack), the pop
	fsin.x	fp1,fp2
	movea.l	(sp)+,a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	link	a6,#-16			; s8: the FPSP shape: LINK, FSAVE, MOVEM to -(a6) area, FP work, MOVEM back, FRESTORE, UNLK
	fsave	-(sp)
	movem.l	d0-d1/a0-a1,-16(a6)
	fadd.x	fp1,fp0
	fmul.x	fp0,fp1
	movem.l	-16(a6),d0-d1/a0-a1
	frestore (sp)+
	unlk	a6
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	moveq	#1,d0			; s9: a mispredicted forward branch (not taken) right in front of FMOVE.X -(sp)
	tst.l	d0
	beq.s	.s9
	addq.l	#1,d1
.s9:	fmove.x	fp0,-(sp)
	move.l	a5,-(sp)
	movea.l	(sp)+,a5
	fmove.x	(sp)+,fp1
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	moveq	#0,d0			; s10: ... taken
	tst.l	d0
	beq.s	.s10
	addq.l	#1,d1
.s10:	fmovem.x fp0-fp1,-(sp)
	movem.l	d0-d5,-(sp)
	movem.l	(sp)+,d0-d5
	fmovem.x (sp)+,fp0-fp1
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	moveq	#1,d0			; s11: the mispredicted branch, then FADD and a MOVEM push/pop
	tst.l	d0
	beq.s	.s11
	addq.l	#1,d1
.s11:	fadd.x	fp1,fp0
	movem.l	a4-a5,-(sp)
	movem.l	(sp)+,a4-a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	moveq	#1,d0			; s12: the mispredicted branch, then FMOVE.L Dn,fp0 and a pointer push/pop
	tst.l	d0
	beq.s	.s12
	addq.l	#1,d1
.s12:	fmove.l	d3,fp0
	move.l	a5,-(sp)
	movea.l	(sp)+,a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	moveq	#1,d0			; s13: the mispredicted branch, then FSAVE -(sp) / FRESTORE (sp)+
	tst.l	d0
	beq.s	.s13
	addq.l	#1,d1
.s13:	fsave	-(sp)
	move.l	a4,-(sp)
	move.l	(sp)+,a4
	frestore (sp)+
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	link	a6,#-8			; s14: LINK, a quiet op, FMOVE.X -(sp), a longword store to the stack frame, UNLK
	addq.l	#4,d4
	fmove.x	fp2,-(sp)
	move.l	a5,-4(a6)
	move.l	-4(a6),d5
	fmove.x	(sp)+,fp3
	unlk	a6
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	move.l	a5,-(sp)		; s15: pushes and FP register ops alternating, deep
	fadd.x	fp1,fp0
	move.l	a4,-(sp)
	fmul.x	fp1,fp2
	move.l	d0,-(sp)
	fmove.x	fp0,-(sp)
	fsub.x	fp3,fp4
	fmove.x	(sp)+,fp5
	move.l	(sp)+,d0
	fmove.l	d0,fp6
	movea.l	(sp)+,a4
	fcmp.x	fp0,fp1
	movea.l	(sp)+,a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	move.l	a5,-(sp)		; s16: a pointer pushed, FMOVE.L FPn,Dn (a released result) then the pop
	fmove.l	fp0,d2
	movea.l	(sp)+,a5
	bsr.w	ckpt
	cpusha	dc			; (stk2) the stack line out of the cache: the pushes miss
	link	a6,#-16			; s17: an interrupt-handler-like switch inside a LINK frame
	fsave	-(sp)
	fmovem.x fp0-fp7,-(sp)
	fmovem.l fpcr/fpsr/fpiar,-(sp)
	frestore (NULLF).l
	fmove.s	#1.0,fp0
	fadd.x	fp0,fp0
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp7
	frestore (sp)+
	unlk	a6
	bsr.w	ckpt
	fmovem.x (TBL).l,fp0-fp7
	bsr.w	ckpt
