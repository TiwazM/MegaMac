; funimp.s - MegaMac 2026-11-02: an UNIMPLEMENTED FP instruction (FSIN, FMOVECR, FINT:
; the 68040 takes vector 11 with a format $2 frame and leaves the $41/$30 UNIMP state
; for the FPSP's FSAVE) in every position of the FP hand-over, with a ROM-like F-line
; handler that FSAVEs, logs the frame it got, FRESTOREs and RTEs, and a level-1
; interrupt handler that does a Process-Manager-style FP context switch (FSAVE,
; FMOVEM, FRESTORE of a NULL frame, FP work, FRESTORE of the saved frame).
; Run by CORE/sim/mac/run_funimp.sh under tb_funimp.sv on two RTL states.
;
; Log at LOG ($7100): 7 longwords per vector-11/55/14 entry:
;   case.w | fmt/vec.w, stacked PC, address field, FSAVE long 0 (version/size),
;   FSAVE long 4 (CMDREG1B), FPIAR, the SR word | mode
; Counters: $7000 vector-11 entries, $7004 bad frames (not $4130), $7008 cases,
;   $700C interrupts, $7010 log pointer, $7014 IDLE frames seen by the IRQ handler,
;   $7018 UNIMP frames seen by it, $701C other frames seen by it, $7020 handler MODE
;   (0 = FRESTORE the frame as it was saved, 1 = convert it to IDLE first, as the FPSP's
;   gen_except does when no exception is to be reported), $7024 NULL frames in the IRQ.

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
ACK	equ	$7040			; the interrupt handler's acknowledge (tb_funimp IRQ_ACK=1 holds the line until it)
LOG	equ	$7100
INL	equ	$7E00			; in-line FSAVE frame words (the log stays below $7800)
OUT	equ	$8000			; FMOVE FPn,<ea> scratch
BUF	equ	$8100			; in-line FSAVE buffers

case	macro				; \1 = case number
	move.w	#\1,d6
	addq.l	#1,NCASE
	endm

	org	0
	dc.l	$1F00			; ISP
	dc.l	start
	dc.l	unexp,unexp,unexp,unexp,unexp,unexp,unexp,unexp	; 2-9
	dc.l	unexp			; 10 A-line
	dc.l	h_fline			; 11 F-line / unimplemented FP instruction
	dc.l	unexp,unexp		; 12-13
	dc.l	h_fmt			; 14 format error
	rept	10
	dc.l	unexp			; 15-24
	endr
	dc.l	h_irq			; 25 level-1 autovector
	rept	22
	dc.l	unexp			; 26-47
	endr
	rept	7
	dc.l	h_fline			; 48-54 the FP arithmetic traps (logged like an F-line, the frame word tells)
	endr
	dc.l	h_fline			; 55 unsupported data type
	rept	200
	dc.l	unexp			; 56-255
	endr

	org	$400
start:
	bra.w	main
halt:
	bra.s	halt			; $404: the bench stops when this retires
main:
	move.w	#$2700,sr
	lea	$1F00,sp
	clr.l	NFLINE
	clr.l	NBAD
	clr.l	NCASE
	clr.l	NIRQ
	clr.l	NIDLE
	clr.l	NUNIMP
	clr.l	NOTHER
	clr.l	NNULL
	move.l	#LOG,LOGP
	lea	(OUT).l,a0
	lea	(dbl).l,a1
	lea	(BUF).l,a2
	moveq	#0,d6
	fmovem.x (tbl).l,fp0-fp7
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	move.w	#$2000,sr		; interrupts on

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
	frestore (nullf).l
	fadd.x	fp1,fp0			; the other process
	fsave	-(sp)
	move.l	(sp),INL+12		; ($770C) IDLE
	frestore (sp)+
	fmovem.l (sp)+,fpcr/fpsr/fpiar
	fmovem.x (sp)+,fp0-fp7
	frestore (sp)+
	fsin.x	fp1,fp2			; the unimplemented one after the switch
	case	19
	frestore (nullf).l		; a NULL restore (fpu_used = 0), then the unimplemented
	fsin.x	fp1,fp2
	fmovem.x (tbl).l,fp0-fp7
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
	case	30
	fsave	(a2)			; the state right at the end (IDLE expected)
	move.l	(a2),INL+16		; ($7710)
	frestore (a2)
	fmove.l	fp0,d2			; the unit answers after everything
	bra.w	halt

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

;---------------------------------------------------------------- format error: log and stop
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
.cl:	frestore (nullf).l		; the other process: fresh FPU, some work, its state saved and dropped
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

;---------------------------------------------------------------- data
	cnop	0,4
nullf:	dc.l	0			; a NULL frame
dbl:	dc.l	$3FF80000,$00000000	; 1.5 double
tbl:	dc.l	$3FFF0000,$80000000,$00000000	; fp0  1.0
	dc.l	$40000000,$C90FDAA2,$2168C235	; fp1  pi
	dc.l	$C0000000,$E0000000,$00000000	; fp2  -3.5
	dc.l	$3FFE0000,$80000000,$00000000	; fp3  0.5
	dc.l	$40010000,$A0000000,$00000000	; fp4  5.0
	dc.l	$3FFD0000,$80000000,$00000000	; fp5  0.25
	dc.l	$40020000,$80000000,$00000000	; fp6  8.0
	dc.l	$BFFF0000,$80000000,$00000000	; fp7  -1.0
