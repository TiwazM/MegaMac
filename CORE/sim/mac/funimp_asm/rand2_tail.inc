	bsr.w	ckpt
	move.l	d7,CHK
	bra.w	halt

;---------------------------------------------------------------- the checkpoint: FP0-FP7 and D0-D5 into D7
ckpt:
	fmovem.x fp0-fp7,(a3)
	movem.l	d0-d5/a4/a5/a7,96(a3)	; (gen_rand2) the pointer registers and the SP too
	move.l	a3,-(sp)
	moveq	#(96+36)/4-1,d6
.ck:	add.l	(a3)+,d7
	rol.l	#1,d7
	dbra	d6,.ck
	lea	(OUT).l,a3		; ... and the memory: the work region (256 bytes) and the ring (64)
	moveq	#64+16-1,d6
.cm:	add.l	(a3)+,d7
	rol.l	#1,d7
	dbra	d6,.cm
	move.l	(sp)+,a3
	addq.l	#1,NCK
	move.l	NCK,d6			; (the case number in the log = the checkpoint count)
	rts

;---------------------------------------------------------------- the F-line handler (FPSP x_unimp-like)
h_fline:
	link	a6,#-32
	fsave	-(sp)
	movem.l	d0-d1/a0-a1,-(sp)
	addq.l	#1,NEST
	cmpi.l	#1,NEST
	bne	nest_fail
	move.l	LOGP,a0
	move.w	d6,(a0)+		; case
	move.w	10(a6),(a0)+		; format/vector word
	move.l	6(a6),(a0)+		; stacked PC
	move.l	12(a6),(a0)+		; address field (format 2/3)
	lea	16(sp),a1		; the FSAVE frame
	move.l	(a1),(a0)+		; version/size
	move.l	16(a1),(a0)+		; frame long 4: CMDREG1B
	fmove.l	fpiar,d0
	move.l	d0,(a0)+
	move.w	4(a6),(a0)+		; stacked SR
	move.w	MODE+2,(a0)+
	move.l	a0,LOGP
	addq.l	#1,NFLINE
	move.l	(a1),d0
	swap	d0
	cmp.w	#$4130,d0
	beq.s	.ok
	addq.l	#1,NBAD
.ok:
	fmovem.x fp0-fp3,-(sp)		; the FPSP's own FP work: hardware ops inside the handler
	fmovem.l fpcr/fpsr/fpiar,-(sp)
	fmove.l	#0,fpcr
	fmove.x	fp0,fp1
	fadd.x	fp1,fp1
	fmul.x	fp1,fp2
	fsave	-(sp)			; (the FPSP's second FSAVE after its emulation: IDLE expected)
	move.l	(sp),d0
	swap	d0
	cmp.w	#$4100,d0
	beq.s	.ok2
	addq.l	#1,NOTHER		; (counted with the interrupt handler's "other" frames)
.ok2:	frestore (sp)+
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp3
	tst.w	MODE+2
	beq.s	.asis
	move.b	#0,1(a1)		; an IDLE frame: size byte 0 (FRESTORE pops 4 bytes, UNLK fixes the rest)
.asis:
	movem.l	(sp)+,d0-d1/a0-a1
	frestore (sp)+
	subq.l	#1,NEST
	unlk	a6
	rte
nest_fail:
	cpusha	dc
	move.l	6(a6),$50F3DFF8
	move.l	12(a6),$50F3DFFC
	move.w	#$FA2D,$50F3DFF2
	bra.w	halt

h_fmt:
	move.l	LOGP,a0
	move.w	d6,(a0)+
	move.w	6(sp),(a0)+
	move.l	2(sp),(a0)+
	move.l	#$FFFFFFFF,(a0)+
	move.l	#$FFFFFFFF,(a0)+
	move.l	#$FFFFFFFF,(a0)+
	move.l	#$FFFFFFFF,(a0)+
	move.l	#$FFFFFFFF,(a0)+
	move.l	a0,LOGP
	bra.w	halt

;---------------------------------------------------------------- the interrupt: an FP context switch
h_irq:
	addq.l	#1,NIRQ
	movem.l	d0/a0,-(sp)
	fsave	-(sp)
	tst.b	(sp)
	bne.s	.fp
	addq.l	#1,NNULL
	bra.s	.nofp
.fp:	fmovem.x fp0-fp7,-(sp)
	fmovem.l fpcr/fpsr/fpiar,-(sp)
	move.l	108(sp),d0		; the frame's first longword
	swap	d0
	cmp.w	#$4100,d0
	bne.s	.n1
	addq.l	#1,NIDLE
	bra.s	.cl
.n1:	cmp.w	#$4130,d0
	bne.s	.n2
	addq.l	#1,NUNIMP
	bra.s	.cl
.n2:	addq.l	#1,NOTHER
.cl:	frestore (NULLF).l		; the other process: fresh FPU, some work, its state saved and dropped
	fmove.s	#1.0,fp0
	fadd.x	fp0,fp0
	fsave	-(sp)
	frestore (sp)+
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp7
.nofp:	frestore (sp)+
	addq.l	#1,ACK			; the device withdraws (IRQ_ACK=1): the next request IRQ_PERIOD clocks after THIS handler
	movem.l	(sp)+,d0/a0
	rte

unexp:
	bra.s	unexp

;---------------------------------------------------------------- data (copied into the RAM at start)
	cnop	0,4
dbl:	dc.l	$3FF80000,$00000000	; 1.5 double
	dc.l	0,0			; (pad)
tbl:	dc.l	$3FFF0000,$80000000,$00000000	; fp0  1.0
	dc.l	$40000000,$C90FDAA2,$2168C235	; fp1  pi
	dc.l	$C0000000,$E0000000,$00000000	; fp2  -3.5
	dc.l	$3FFE0000,$80000000,$00000000	; fp3  0.5
	dc.l	$40010000,$A0000000,$00000000	; fp4  5.0
	dc.l	$3FFD0000,$80000000,$00000000	; fp5  0.25
	dc.l	$40020000,$80000000,$00000000	; fp6  8.0
	dc.l	$BFFF0000,$80000000,$00000000	; fp7  -1.0
