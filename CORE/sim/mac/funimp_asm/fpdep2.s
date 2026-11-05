; fpdep2.s - MegaMac 2026-11-04 (fline2): the FP instruction's INTEGER results (FMOVE.L/W/B FPn,Dn, FScc Dn,
; FMOVE.L FPcr,Dn) against older quiet writes of the same or another register, and their use as pointers
; right after (gen_rand2.py --body=funimp_asm/fpdep2.s; run_rand_isl2.sh fpdep2).
	fmove.l	#12,fp0
	fmove.l	#-3,fp1
	addq.l	#1,d2			; e1: a quiet write of the register the FP result then overwrites (WAW)
	fmove.l	fp0,d2
	bsr.w	ckpt
	moveq	#5,d3			; e2: ... the FP result read back by the next integer op
	fmove.l	fp0,d3
	add.l	d3,d4
	bsr.w	ckpt
	addq.l	#1,d2			; e3: FScc into a register a quiet op just wrote (a byte merge)
	ftst.x	fp0
	fseq	d2
	bsr.w	ckpt
	moveq	#-1,d3			; e4: FScc true/false into a fresh register, read right after
	fsne	d3
	add.l	d3,d5
	fsgt	d3
	bsr.w	ckpt
	addq.l	#1,d1			; e5: FMOVE.W / .B FPn,Dn after a quiet write (partial register writes)
	fmove.w	fp1,d1
	addq.l	#1,d0
	fmove.b	fp1,d0
	bsr.w	ckpt
	moveq	#0,d4			; e6: the FP result used as an index right away
	fmove.l	fp0,d4
	lea	(a0,d4.l),a5
	move.l	a5,d5
	fmove.l	fp0,d4
	move.l	4(a0,d4.l*2),d3
	bsr.w	ckpt
	movea.l	(a4),a4			; e7: the FP result as a pointer offset, then an FP store through it
	movea.l	4(a4),a5
	fmove.l	fp0,d2
	adda.l	d2,a5
	fmove.x	fp0,(a5)
	suba.l	d2,a5
	bsr.w	ckpt
	fmove.l	fpcr,d0			; e8: control registers into Dn after quiet writes of them
	addq.l	#1,d1
	fmove.l	fpsr,d1
	addq.l	#2,d2
	fmove.l	fpiar,d2
	bsr.w	ckpt
	addq.l	#1,d3			; e9: the FP result behind a bus store and a quiet write
	move.w	d3,$50F3DFF0
	fmove.l	fp1,d3
	bsr.w	ckpt
	addq.l	#1,d4			; e10: FMOVE.L FPn,Dn right behind an unimplemented one (the handler between)
	fsin.x	fp1,fp2
	fmove.l	fp0,d4
	bsr.w	ckpt
	moveq	#3,d5			; e11: an integer multiply (md_wait) then the FP result into another register
	mulu.l	d5,d4
	fmove.l	fp0,d5
	bsr.w	ckpt
	moveq	#7,d5			; e12: a divide, then FScc
	divu.l	d5,d4
	fslt	d5
	bsr.w	ckpt
	move.l	a5,d1			; e13: a pointer through Dn: quiet op, FP result into the same register, back to An
	fmove.l	fp0,d1
	move.l	a5,d1
	movea.l	d1,a5
	fmove.x	fp1,(a5)
	bsr.w	ckpt
	fmovem.x (TBL).l,fp0-fp7
	bsr.w	ckpt
