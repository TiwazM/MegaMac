; funimp_isl.s - MegaMac 2026-11-02: funimp.s (an unimplemented FP instruction in every
; position of the FP hand-over, a ROM-like F-line handler, an FP context switch in the
; interrupt handler) on the REAL ISLAND under tb_funimp_isl.sv (tb_dmastress.sv's machine:
; the MMU on, RAM copyback, the code at $40800400, level-2 interrupts held until the
; handler acknowledges them on $50F3DFF6, a stack at 2 mod 4 as Mac OS keeps it).
; The cases are funimp.s's (edit both); the log layout too ($7000.., $7100..).
NFLINE	equ	$7000
NBAD	equ	$7004
NCASE	equ	$7008
NIRQ	equ	$700C
LOGP	equ	$7010
NIDLE	equ	$7014
NUNIMP	equ	$7018
NOTHER	equ	$701C
MODE	equ	$7020
NNULL	equ	$7024
LOG	equ	$7100
INL	equ	$7E00
NULLF	equ	$7F00			; a NULL frame (in the RAM: the code region is PC-relative only)
DBL	equ	$7F10			; 1.5 double
TBL	equ	$7F20			; the eight registers' images
OUT	equ	$8000
BUF	equ	$8100

case	macro				; \1 = case number
	move.w	#\1,d6
	addq.l	#1,NCASE
	endm

	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	move.l	#$80008000,d0
	movec	d0,cacr
	move.l	#$F900C060,d0
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$807FC040,d0
	movec	d0,itt1
	movec	d0,dtt1
	lea	$100000,a0
	move.l	#$10020A,(a0)
	move.l	#$10040A,128(a0)
	move.l	#$10060A,160(a0)
	lea	$100200,a0
	move.l	#$10080A,(a0)
	lea	$100400,a0
	move.l	#$100A0A,128(a0)
	lea	$100600,a0
	move.l	#$100C0A,240(a0)
	lea	$100800,a0
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	move.l	#STK,sp			; $3E002 (2 mod 4, as Mac OS keeps it) or $3E000
	lea	h_fline(pc),a0		; (the running address: the code is linked at $400, runs at $40800400)
	move.l	a0,$2C			; 11 F-line / unimplemented FP instruction
	move.l	a0,$DC			; 55 unsupported data type
	lea	h_fmt(pc),a0
	move.l	a0,$38			; 14 format error
	lea	h_irq(pc),a0
	move.l	a0,$68			; level 2 autovector
	lea	spur(pc),a0
	move.l	a0,$60
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	clr.l	NFLINE
	clr.l	NBAD
	clr.l	NCASE
	clr.l	NIRQ
	clr.l	NIDLE
	clr.l	NUNIMP
	clr.l	NOTHER
	clr.l	NNULL
	move.l	#LOG,LOGP
	move.w	#MODEV,MODE+2
	clr.w	MODE
	clr.l	NULLF
	lea	dbl(pc),a0		; the constants into the RAM
	lea	DBL,a1
	moveq	#(12+8)/4-1,d0
.cp:	move.l	(a0)+,(a1)+
	dbra	d0,.cp
	lea	tbl(pc),a0
	lea	TBL,a1
	moveq	#24-1,d0
.cp2:	move.l	(a0)+,(a1)+
	dbra	d0,.cp2
	cpusha	dc			; the vectors into the RAM
	lea	(OUT).l,a0
	lea	(DBL).l,a1
	lea	(BUF).l,a2
	moveq	#0,d6
	fmovem.x (TBL).l,fp0-fp7
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the interrupts may start
;---------------------------------------------------------------- the positions
	case	0
	fsin.x	fp1,fp2			; lone
	case	1
	fadd.x	fp1,fp0			; right after a released dyadic op
	fsin.x	fp1,fp2
	case	2
	fmul.x	fp1,fp0
	fmovecr	#0,fp3			; FMOVECR right after FMUL
	case	3
	fmove.l	fp0,d2			; after a register store
	fsin.x	fp1,fp2
	case	4
	fmove.x	fp0,(a0)		; after an extended store to memory
	fsin.x	fp1,fp2
	case	5
	fmove.d	fp0,(a0)		; after a double store to memory
	fsin.x	fp1,fp2
	case	6
	fmove.d	(a1),fp0		; after a memory source
	fsin.x	fp1,fp2
	case	7
	fadd.x	fp1,fp0
	fsin.d	(a1),fp2		; the r_unimp memory path behind a released op
	case	8
	moveq	#5,d1
	fint.l	d1,fp0			; register source (the entry-clock request) right behind the MOVEQ that writes it
	case	9
	add.l	d2,d1			; a quiet older ALU op (fpu-quiet: not waited for)
	fint.l	d1,fp0
	case	10
	fsin.x	fp1,fp2			; two unimplemented back to back
	fsin.x	fp2,fp3
	case	11
	fsin.x	fp1,fp2			; a hardware op right after the handler's RTE, then a store
	fadd.x	fp1,fp0
	fmove.l	fp0,d2
	case	12
	fsin.x	fp1,fp2
	fsave	(a2)			; in line after the handler: what state is left?
	move.l	(a2),INL+0		; (logged raw: $7700)
	frestore (a2)
	fadd.x	fp1,fp0			; consumes it
	fsave	(a2)
	move.l	(a2),INL+4		; ($7704) IDLE expected
	frestore (a2)
;---------------------------------------------------------------- the loops
	case	13
	moveq	#7,d0
.l13:	fadd.x	fp1,fp0
	fsin.x	fp1,fp2
	subq.l	#1,d0
	bne.s	.l13
	case	14
	moveq	#7,d0
.l14:	fsin.x	fp1,fp2
	subq.l	#1,d0
	bne.s	.l14
	case	15
	moveq	#7,d0
.l15:	fmove.l	fp0,d2
	fsin.x	fp1,fp2
	subq.l	#1,d0
	bne.s	.l15
	case	16
	moveq	#7,d0
.l16:	fsin.x	fp1,fp2
	fadd.x	fp1,fp0
	subq.l	#1,d0
	bne.s	.l16
	case	17
	moveq	#7,d0
.l17:	fmove.d	(a1),fp0
	fsin.x	fp1,fp2
	fmove.d	fp0,(a0)
	subq.l	#1,d0
	bne.s	.l17
;---------------------------------------------------------------- context switches in line
	case	18
	fadd.x	fp1,fp0			; a released op, then the switch
	fsave	-(sp)
	move.l	(sp),INL+8		; ($7708) IDLE expected (the FSAVE waits for the op)
	fmovem.x fp0-fp7,-(sp)
	fmovem.l fpcr/fpsr/fpiar,-(sp)
	frestore (NULLF).l
	fadd.x	fp1,fp0			; the other process
	fsave	-(sp)
	move.l	(sp),INL+12		; ($770C) IDLE
	frestore (sp)+
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp7
	frestore (sp)+
	fsin.x	fp1,fp2			; the unimplemented one after the switch
	case	19
	frestore (NULLF).l		; a NULL restore (fpu_used = 0), then the unimplemented
	fsin.x	fp1,fp2
	fmovem.x (TBL).l,fp0-fp7
	case	20
	fcmp.x	fp1,fp0			; a conditional in front
	fbeq.w	.c20
.c20:	fsin.x	fp1,fp2
	case	21
	ftst.x	fp0
	fsin.x	fp1,fp2
	case	22
	fdiv.x	fp1,fp0			; a long released op: the FSIN waits for fp_last
	fsin.x	fp1,fp2
	case	23
	fsqrt.x	fp0
	fsin.x	fp1,fp2
	case	24
	moveq	#0,d1
	fmove.l	d1,fpcr			; a control-register write in front
	fsin.x	fp1,fp2
	case	25
	fmove.l	fpsr,d1
	fsin.x	fp1,fp2
	case	26
	move.l	d1,(a0)			; an older store (older_live)
	fsin.x	fp1,fp2
	case	27
	nop
	fsin.x	fp1,fp2
	case	28
	fmovecr	#$32,fp5		; lone FMOVECR, then FINT (register source) after two quiet ops
	moveq	#3,d1
	moveq	#4,d2
	fint.l	d1,fp0
	case	29
	fadd.x	fp1,fp0			; a released op, the FSIN, then a store of the released result
	fsin.x	fp1,fp2
	fmove.l	fp0,d2
	case	31
	move.w	#2,$50F3DFF0		; a store to the Macintosh bus (slow: it holds WB), then the unimplemented one
	fsin.x	fp1,fp2
	case	32
	move.w	#3,$50F3DFF0
	fmovecr	#0,fp3
	case	33
	move.w	#4,$50F3DFF0		; ... and a hardware op behind such a store, its result read back
	fadd.x	fp1,fp0
	fmove.l	fp0,d2
	case	34
	move.w	#5,$50F3DFF0
	fint.l	d1,fp0
	case	35
	move.w	#6,$50F3DFF0
	fsin.d	(a1),fp2
	case	30
	fsave	(a2)			; the state right at the end (IDLE expected)
	move.l	(a2),INL+16		; ($7710)
	frestore (a2)
	fmove.l	fp0,d2			; the unit answers after everything
	move.l	NIRQ,d0
	cpusha	dc			; the log into the SDRAM for the bench
	move.l	d0,$50F3DFF8		; the interrupts taken
	move.w	#$600D,$50F3DFF2
halt:	bra	halt

;---------------------------------------------------------------- the F-line handler (FPSP x_unimp-like)
h_fline:
	link	a6,#-32
	fsave	-(sp)
	movem.l	d0-d1/a0-a1,-(sp)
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
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp3
	tst.w	MODE+2
	beq.s	.asis
	move.b	#0,1(a1)		; an IDLE frame: size byte 0 (FRESTORE pops 4 bytes, UNLK fixes the rest)
.asis:
	movem.l	(sp)+,d0-d1/a0-a1
	frestore (sp)+
	unlk	a6
	rte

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
	cpusha	dc
	move.l	2(sp),$50F3DFF8
	move.w	#$FA38,$50F3DFF2
	bra	halt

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
	move.w	#1,$50F3DFF6		; the device withdraws (the bench): the next one comes 20..275 bus clocks after THIS handler
	movem.l	(sp)+,d0/a0
	rte
spur:	rte
fault8:	move.l	2(sp),$50F3DFF8		; the frame's PC
	move.l	8(sp),$50F3DFFC		; the fault address (format 7: effective address at +8)
	move.w	#$FA08,$50F3DFF2
	bra	halt
faultC:	move.l	2(sp),$50F3DFF8
	move.w	#$FA0C,$50F3DFF2
	bra	halt
fault10: move.l	2(sp),$50F3DFF8
	move.w	#$FA10,$50F3DFF2
	bra	halt

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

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
