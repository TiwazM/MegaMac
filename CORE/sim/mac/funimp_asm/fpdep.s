; fpdep.s - MegaMac 2026-11-04 (fline2): the DIRECTED register-dependency shapes around FP
; instructions for the fpu-quiet question (gen_rand2.py --body=funimp_asm/fpdep.s, run by
; run_rand_isl2.sh fpdep): the body between rand2_head_isl.inc (a4 = the pointer ring, a5 =
; a slot in OUT, a0 = OUT, a1 = DBL) and rand2_tail.inc (ckpt = the checksum over FP0-FP7,
; D0-D5, A4, A5, A7, OUT and the ring; the F-line handler). Every shape ends in a checkpoint.
;---------------------------------------------------------------- (a) an address register from an older LOAD
	movea.l	(a4),a4			; a1: the pointer chain, then an FP store through it
	movea.l	4(a4),a5
	fmove.x	fp0,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; a2: ... an FP load
	movea.l	4(a4),a5
	fmove.x	fp1,(a5)
	fmove.x	(a5),fp2
	bsr.w	ckpt
	cpusha	dc			; a3: the loads miss the cache
	movea.l	(a4),a4
	movea.l	4(a4),a5
	fmove.d	fp3,(a5)
	bsr.w	ckpt
	cpusha	dc			; a4: ... and the FP load misses too
	movea.l	(a4),a4
	movea.l	4(a4),a5
	fmove.d	(a5),fp4
	bsr.w	ckpt
	move.l	a5,-(sp)		; a5: the pointer popped from the stack behind the push
	movea.l	(sp)+,a5
	fmove.x	fp5,(a5)
	bsr.w	ckpt
	move.l	a5,-(sp)		; a6: ... with an FSAVE/FRESTORE on the popped stack right after
	movea.l	(sp)+,a5
	fsave	-(sp)
	frestore (sp)+
	fmovem.x fp0-fp1,-(a5)
	fmovem.x (a5)+,fp0-fp1
	bsr.w	ckpt
	move.l	a5,d5			; a7: the pointer through a data register (move.l dN,aN is an EX write)
	movea.l	d5,a5
	fmove.x	fp6,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; a8: an UNIMPLEMENTED instruction's memory operand through the loaded pointer
	movea.l	4(a4),a5
	fmove.d	fp3,(a5)
	fsin.d	(a5),fp2
	bsr.w	ckpt
	cpusha	dc			; a9: ... missing the cache
	movea.l	(a4),a4
	movea.l	4(a4),a5
	fmove.d	fp3,(a5)
	cpusha	dc
	fsin.d	(a5),fp2
	bsr.w	ckpt
	move.l	8(a0),d2		; a10: a Dn loaded by an older instruction, read by the FP instruction
	fmove.l	d2,fp0
	bsr.w	ckpt
	cpusha	dc			; a11: ... the load misses
	move.l	12(a0),d3
	fmove.l	d3,fp1
	bsr.w	ckpt
	move.l	16(a0),d4		; a12: ... read by an unimplemented one
	fint.l	d4,fp2
	bsr.w	ckpt
	move.l	d1,-(sp)		; a13: popped into Dn, then read
	move.l	(sp)+,d1
	fmove.l	d1,fp3
	bsr.w	ckpt
	move.l	20(a0),d0		; a14: ... into FPCR / FPIAR
	fmove.l	d0,fpiar
	fmove.l	fpiar,d5
	bsr.w	ckpt
	move.l	4(a0),d2		; a15: the loaded Dn as the dynamic FMOVEM list? no (not in the subset); as FScc's target
	fseq	d2
	bsr.w	ckpt
	movea.l	(a4),a4			; a16: the loaded pointer as the FSAVE/FRESTORE address
	movea.l	4(a4),a5
	fsave	(a5)
	frestore (a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; a17: FMOVEM to/from the loaded pointer
	movea.l	4(a4),a5
	fmovem.x fp2-fp3,(a5)
	fmovem.x (a5),fp4-fp5
	bsr.w	ckpt
	movea.l	(a4),a4			; a18: the control registers through the loaded pointer
	movea.l	4(a4),a5
	fmovem.l fpcr/fpsr/fpiar,(a5)
	fmovem.l (a5),fpcr/fpsr/fpiar
	bsr.w	ckpt
;---------------------------------------------------------------- (b) the FP instruction's own (An)+ / -(An) register
	move.l	d0,-(sp)		; b1: push, FP push, FP pop, pop
	fmove.x	fp0,-(sp)
	fmove.x	(sp)+,fp1
	move.l	(sp)+,d1
	bsr.w	ckpt
	move.l	d2,-(sp)		; b2: the integer pops take the FP value apart
	fmove.x	fp2,-(sp)
	move.l	(sp)+,d3
	move.l	(sp)+,d4
	move.l	(sp)+,d5
	move.l	(sp)+,d2
	bsr.w	ckpt
	fmovem.x fp0-fp1,-(sp)		; b3: FMOVEM push, MOVEM pop
	movem.l	(sp)+,d0-d5
	bsr.w	ckpt
	movem.l	d0-d5,-(sp)		; b4: MOVEM push, FMOVEM pop (the registers restored after)
	fmovem.x (sp)+,fp2/fp3
	fmovem.x (TBL).l,fp0-fp7
	bsr.w	ckpt
	movea.l	(a4),a4			; b5: the predecrement register written by a quiet op in front
	movea.l	4(a4),a5
	addq.l	#8,a5
	fmove.x	fp0,-(a5)
	fmove.x	(a5)+,fp1
	bsr.w	ckpt
	movea.l	(a4),a4			; b6: the postincrement register
	movea.l	4(a4),a5
	subq.l	#8,a5
	fmove.d	fp2,(a5)
	fmove.d	(a5)+,fp3
	fmove.d	fp4,-(a5)
	bsr.w	ckpt
	lea	-12(sp),sp		; b7: the SP written by LEA (sp_v), then an FP store/load through it
	fmove.x	fp5,(sp)
	fmove.x	(sp)+,fp6
	bsr.w	ckpt
	move.l	d0,-(sp)		; b8: a posted store to the stack, then FSAVE -(sp) / FRESTORE (sp)+ on it
	fsave	-(sp)
	frestore (sp)+
	move.l	(sp)+,d0
	bsr.w	ckpt
	move.l	d1,-(sp)		; b9: ... and an unimplemented one between
	fsin.x	fp1,fp2
	move.l	(sp)+,d1
	bsr.w	ckpt
	pea	4(a0)			; b10: PEA then an FP pop of the pushed address as an integer
	fmove.l	(sp)+,fp7
	fmovem.x (TBL).l,fp0-fp7
	bsr.w	ckpt
;---------------------------------------------------------------- (c) the EA register written by a QUIET op right in front
	movea.l	(a4),a4			; c1: addq
	movea.l	4(a4),a5
	addq.l	#8,a5
	fmove.x	fp0,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; c2: subq, then an FP load
	movea.l	4(a4),a5
	fmove.x	fp1,-8(a5)
	subq.l	#8,a5
	fmove.x	(a5),fp2
	bsr.w	ckpt
	movea.l	(a4),a4			; c3: lea
	movea.l	4(a4),a5
	lea	8(a5),a5
	fmove.d	fp3,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; c4: lea, then an unimplemented memory source
	movea.l	4(a4),a5
	fmove.d	fp3,-16(a5)
	lea	-16(a5),a5
	fsin.d	(a5),fp4
	bsr.w	ckpt
	movea.l	(a4),a4			; c5: adda.w / suba.l
	movea.l	4(a4),a5
	adda.w	#8,a5
	fmove.l	fp5,(a5)
	suba.l	#8,a5
	fmove.l	(a5),fp6
	bsr.w	ckpt
	movea.l	(a4),a4			; c6: two quiet ops between the load and the FP instruction
	movea.l	4(a4),a5
	addq.l	#8,a5
	addq.l	#1,d0
	fmovem.x fp0-fp1,-(a5)
	fmovem.x (a5)+,fp0-fp1
	bsr.w	ckpt
	movea.l	(a4),a4			; c7: exg the pointer through a data register
	movea.l	4(a4),a5
	move.l	a5,d5
	exg	d5,d4
	movea.l	d4,a5
	fmove.x	fp7,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; c8: a quiet op on the pointer, then FSAVE/FRESTORE through it
	movea.l	4(a4),a5
	addq.l	#4,a5
	fsave	(a5)
	frestore (a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; c9: the quiet op, a Macintosh-bus store, the FP instruction
	movea.l	4(a4),a5
	addq.l	#8,a5
	move.w	d0,$50F3DFF0
	fmove.x	fp0,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; c10: the quiet op writes the SP (lea), FMOVEM through the SP
	lea	-24(sp),sp
	fmovem.x fp2-fp3,(sp)
	fmovem.x (sp)+,fp4-fp5
	bsr.w	ckpt
;---------------------------------------------------------------- (d) a mispredicted branch in front
	movea.l	(a4),a4			; d1: a forward branch not taken (guessed taken), the quiet op in its shadow
	movea.l	4(a4),a5
	moveq	#1,d0
	tst.l	d0
	beq.s	.d1
	addq.l	#8,a5
.d1:	fmove.x	fp0,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; d2: ... taken
	movea.l	4(a4),a5
	moveq	#0,d0
	tst.l	d0
	beq.s	.d2
	addq.l	#8,a5
.d2:	fmove.x	fp1,(a5)
	bsr.w	ckpt
	movea.l	(a4),a4			; d3: the load in the shadow
	movea.l	4(a4),a5
	moveq	#1,d1
	tst.l	d1
	beq.s	.d3
	movea.l	(a4),a4
	movea.l	4(a4),a5
.d3:	fmove.d	fp2,(a5)
	fsin.d	(a5),fp3
	bsr.w	ckpt
	moveq	#-1,d2			; d4: a Dn load in the shadow, the FP instruction reads it
	tst.l	d2
	bmi.s	.d4
	move.l	4(a0),d2
.d4:	fmove.l	d2,fp4
	bsr.w	ckpt
	moveq	#2,d3			; d5: FBcc right behind an integer branch
	tst.l	d3
	beq.s	.d5
	fcmp.x	fp0,fp1
.d5:	fbne.w	.d5b
	addq.l	#1,d3
.d5b:	fmove.l	d3,fp5
	bsr.w	ckpt
	movea.l	(a4),a4			; d6: a backward loop (DBcc) with the FP store inside
	movea.l	4(a4),a5
	moveq	#2,d4
.d6:	fmove.x	fp6,(a5)
	addq.l	#1,d5
	dbra	d4,.d6
	bsr.w	ckpt
	movea.l	(a4),a4			; d7: the branch decided by the FP condition, the pointer op in its shadow
	movea.l	4(a4),a5
	ftst.x	fp7
	fbeq.w	.d7
	addq.l	#8,a5
.d7:	fmove.x	fp7,(a5)
	fmove.x	(a5),fp0
	bsr.w	ckpt
	fmovem.x (TBL).l,fp0-fp7
	bsr.w	ckpt
