; fparith_isl.s - MegaMac 2026-12-13 (fp-post, round 2): an ENABLED exception on a released ARITHMETIC
; operation, reported pre-instruction at the next FP instruction (format $0, that instruction's PC), under a
; ROM-shaped handler that FSAVEs and checks the state frame: Infini-D 3.5's `fdiv.s -$6c(a6),fp0; fintrz fp0;
; fmove.l fp0,d7` (0/0 with OPERR enabled; on M9-fpout-R6 the FSAVE returned the IDLE frame $41000000 and the
; FPSP's x_operr read stack words as E1/T/CMDREG1B), inf/inf, an SNaN source, OVFL, UNFL, INEX2, DZ, a Dn and a
; memory source, taken in front of an FINTRZ, an FMOVE.L FPn,Dn, an FMOVE OUT to memory and an FMOVE FPm,FPn,
; and the RTE resuming at that instruction (which then runs: a NaN to Dn takes the FMOVE OUT's own format $3
; OPERR, which the handler serves as in fpout_isl.s).  The handler checks: the frame's format (0 for these, 3
; for the FMOVE OUT follow-ups), the stacked PC (the next FP instruction), FPIAR (the faulting one), the state
; frame's kind ($4130 or $4160 as recorded), E1 set, T clear, CMDREG1B = the faulting instruction's command
; word (the unit's frame writes opclass 010 for a register source too, the pend recipe's convention: the
; FPSP reads the operand from ETEMP either way); then clears E1/E3, FRESTOREs and RTEs.  Log layout = funimp_isl.s's; the result words = fpout_isl.s's.
NHIT	equ	$7000
NBAD	equ	$7004			; frames with an unexpected format
NCASE	equ	$7008
NIRQ	equ	$700C
LOGP	equ	$7010
NIDLE	equ	$7014
NUNIMP	equ	$7018
NOTHER	equ	$701C
MODE	equ	$7020
NNULL	equ	$7024
LVEC	equ	$7028			; the last frame's format/vector word (low word)
LEA	equ	$702C			; the last frame's EA field (format 3)
LFRM	equ	$7030			; the last state frame's first longword ("chk=")
NWR	equ	$7034			; defaults the handler wrote (FMOVE OUT follow-ups)
EXPPC	equ	$7038			; the next FP instruction (the frame's PC)
EXPIAR	equ	$703C			; the faulting instruction (FPIAR)
NBADPC	equ	$7040
NBADIA	equ	$7044
NBADF	equ	$7048			; state frames without E1, with T, or of the wrong kind
EXPCMD	equ	$704C			; the faulting instruction's command word (CMDREG1B)
NBADCMD	equ	$7050
LCMD	equ	$7054			; the last frame's CMDREG1B word
LETH	equ	$7058			; the last frame's ETEMP_HI
LSTAG	equ	$705C			; the last frame's STAG byte
LOG	equ	$7100
NULLF	equ	$7F00
TBL	equ	$7F20
BUF	equ	$8100
MARK	equ	$5A5A5A5A

case	macro				; \1 = case number
	move.w	#\1,d6
	addq.l	#1,NCASE
	move.l	NHIT,d7
	move.l	#MARK,(a0)
	move.l	#MARK,4(a0)
	endm
; the faulting instruction (\1), the next FP instruction (\2), the faulting one's command word (\3)
expect	macro
	lea	\1(pc),a3
	move.l	a3,EXPIAR
	lea	\2(pc),a3
	move.l	a3,EXPPC
	move.l	#\3,EXPCMD
	endm
vfy	macro				; got, expected, sub-code
	move.l	\1,d0
	move.l	\2,d1
	moveq	#\3,d2
	bsr	check
	endm
hits	macro				; \1 handler entries since the case began, \2 the last format/vector word, \3 the last state frame's first long
	move.l	NHIT,d0
	sub.l	d7,d0
	vfy	d0,#\1,2
	vfy	LVEC,#\2,3
	vfy	LFRM,#\3,13
	endm
nohit	macro
	move.l	NHIT,d0
	sub.l	d7,d0
	vfy	d0,#0,2
	endm
E1F	equ	$41300000			; the e1 frame
E3F	equ	$41600000			; the BUSY frame (OVFL/UNFL/INEX from the five arithmetic ops)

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
	lea	h_fp(pc),a0		; (the running address: the code is linked at $400, runs at $40800400)
	move.l	a0,$C4			; 49 INEX
	move.l	a0,$CC			; 51 UNFL
	move.l	a0,$D0			; 52 OPERR
	move.l	a0,$D4			; 53 OVFL
	move.l	a0,$D8			; 54 SNAN
	move.l	a0,$C8			; 50 DZ
	lea	fault2C(pc),a0
	move.l	a0,$2C			; 11 F-line
	lea	faultDC(pc),a0
	move.l	a0,$DC			; 55 unsupported data type
	lea	faultC0(pc),a0
	move.l	a0,$C0			; 48 BSUN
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
	lea	NHIT,a0
	moveq	#(NBADF-NHIT)/4,d0
.clr:	clr.l	(a0)+
	dbra	d0,.clr
	move.l	#LOG,LOGP
	move.w	#MODEV,MODE+2
	clr.l	NULLF
	lea	tbl(pc),a0
	lea	TBL,a1
	moveq	#24-1,d0
.cp2:	move.l	(a0)+,(a1)+
	dbra	d0,.cp2
	cpusha	dc			; the vectors into the RAM
	lea	(BUF).l,a0
	lea	(BUF+$40).l,a1
	moveq	#0,d6
	fmovem.x (TBL).l,fp0-fp7
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the interrupts may start
;---------------------------------------------------------------- Infini-D's sequence: fdiv.s <mem> 0/0, OPERR enabled, then FINTRZ, then FMOVE.L FPn,Dn
	case	0
	fmove.l	#$2000,fpcr		; OPERR enabled
	clr.l	(a1)			; the memory single 0.0
	moveq	#0,d3
	fmove.l	d3,fp0			; fp0 = 0.0 (Infini-D: an integer difference)
	expect	f0,n0,$4420		; fdiv.s <ea>,fp0 = 010 001 000 0100000
f0:	fdiv.s	(a1),fp0		; 0/0: OPERR
n0:	fabs.x	fp0			; the next FP instruction: the exception is taken in front of it, then it runs (Infini-D's is FINTRZ, which a 68040 has no hardware for: an F-line trap to the FPSP after this one)
	move.l	NHIT,d0
	sub.l	d7,d0
	vfy	d0,#1,2
	vfy	LVEC,#$00D0,3		; format 0, vector 52
	vfy	LFRM,#E1F,13
	vfy	LSTAG,#$20,14		; the source's STAG: zero
	move.l	#$12345678,d1
	fmove.l	fp0,d1			; Infini-D's next: the FMOVE OUT - fp0 is still 0.0 (an enabled exception writes no register), so 0 and no trap
	vfy	d1,#0,7
	hits	1,$00D0,E1F
	fmove.l	fpsr,d0
	and.l	#$80,d0			; the accrued IOP (the exception byte is per instruction: two FP instructions ran since)
	vfy	d0,#$80,8

;---------------------------------------------------------------- inf/inf (a register source) in front of an FMOVE.L FPn,Dn
	case	1
	fmovem.x (TBL).l,fp0-fp7
	expect	f1,n1,$44A0		; fdiv.x fp1,fp1 = 000 001 001 0100000, opclass 010 in the frame
f1:	fdiv.x	fp1,fp1			; inf/inf: OPERR
	move.l	#$12345678,d1
n1:	fmove.l	fp1,d1			; the next FP instruction; after the RTE it runs: +inf (fp1 was not written) to D1 = the FMOVE OUT's own OPERR, format 3, EA 0
	vfy	d1,#$7FFFFFFF,7		; store_max by the sign
	hits	2,$30D0,E1F
	vfy	LSTAG,#$40,14		; the source's STAG: infinity

;---------------------------------------------------------------- an SNaN source (SNAN enabled) in front of an FMOVE.X FPn,<ea>
	case	2
	fmove.l	#$4000,fpcr		; SNAN enabled
	fmovem.x (TBL).l,fp0-fp7
	expect	f2,n2,$5922		; fadd.x fp6,fp2 = 000 110 010 0100010, opclass 010 in the frame
f2:	fadd.x	fp6,fp2			; SNaN + 1.5: SNAN
n2:	fmove.x	fp2,(a0)		; the next: an extended store, no exception of its own
	hits	1,$00D8,E1F		; format 0, vector 54
	vfy	LSTAG,#$60,14		; NaN
	vfy	(a0),#$3FFF0000,1	; fp2 = 1.5 still: an enabled exception writes no register
	vfy	4(a0),#$C0000000,1

;---------------------------------------------------------------- OVFL / UNFL / INEX2 / DZ (the e3 class: the BUSY frame), each in front of a different FP instruction
	case	3
	fmove.l	#$1000,fpcr		; OVFL enabled
	fmovem.x (TBL).l,fp0-fp7
	expect	f3,n3,$5223		; fmul.x fp4,fp4, opclass 010 in the frame
f3:	fmul.x	fp4,fp4			; 2^10000 * 2^10000: OVFL
n3:	fmove.x	fp3,fp5			; the next: a register move
	hits	1,$00D4,E3F
	fcmp.x	fp3,fp5
	fbne	bad15

	case	4
	fmove.l	#$0800,fpcr		; UNFL enabled
	fmovem.x (TBL).l,fp0-fp7
	expect	f4,n4,$5623		; fmul.x fp5,fp4, opclass 010 in the frame
f4:	fmul.x	fp5,fp4			; 2^-10000 * 2^10000 = 1 ... no: fp5 is 2^-10000, fp4 2^10000: use fp5*fp5 below
n4:	fmove.l	fp3,d1
	vfy	d1,#1,7
	nohit				; 1.0: exact, no exception
	fmovem.x (TBL).l,fp0-fp7
	expect	f4b,n4b,$56A3		; fmul.x fp5,fp5, opclass 010 in the frame
f4b:	fmul.x	fp5,fp5			; 2^-20000: UNFL
n4b:	fmove.l	fp3,d1
	vfy	d1,#1,7
	hits	1,$00CC,E3F

	case	5
	fmove.l	#$0200,fpcr		; INEX2 enabled
	fmovem.x (TBL).l,fp0-fp7
	expect	f5,n5,$5DA0		; fdiv.x fp7,fp3, opclass 010 in the frame
f5:	fdiv.x	fp7,fp3			; 1.0 / 3.0 = inexact
n5:	fmove.l	fp2,d1			; the next: 1.5 to D1 is INEXACT too: the FMOVE OUT's own trap follows (format 3, written, EA 0)
	vfy	d1,#2,7
	hits	2,$30C4,E1F		; (the last frame is the FMOVE OUT's own)

	case	6
	fmove.l	#$0400,fpcr		; DZ enabled
	fmovem.x (TBL).l,fp0-fp7
	fmove.s	#0.0,fp0
	expect	f6,n6,$41A0		; fdiv.x fp0,fp3, opclass 010 in the frame
f6:	fdiv.x	fp0,fp3			; 1.0 / 0.0: DZ
n6:	fmove.s	fp3,(a0)		; the next: a single store of fp3 = 1.0 still
	hits	1,$00C8,E1F
	vfy	(a0),#$3F800000,1

;---------------------------------------------------------------- a Dn source, an FMOVE OUT to memory as the next instruction
	case	7
	fmove.l	#$2000,fpcr		; OPERR enabled
	fmovem.x (TBL).l,fp0-fp7
	moveq	#0,d3
	fmove.s	#0.0,fp0
	expect	f7,n7,$4020		; fdiv.l d3,fp0 = 010 000 000 0100000
f7:	fdiv.l	d3,fp0			; 0.0 / 0: OPERR
n7:	fmove.s	fp0,(a0)		; the next: fp0 = 0.0 still, to a single
	hits	1,$00D0,E1F
	vfy	(a0),#$00000000,1

;---------------------------------------------------------------- integer code and the interrupt storm between the faulting op and the next FP instruction
	case	8
	fmovem.x (TBL).l,fp0-fp7
	expect	f8,n8,$44A0
f8:	fdiv.x	fp1,fp1			; inf/inf
	move.l	#200,d4
l8:	add.l	d4,d5			; ~200 integer instructions (interrupts land here)
	dbra	d4,l8
	move.l	#$12345678,d1
n8:	fmove.l	fp1,d1
	vfy	d1,#$7FFFFFFF,7
	hits	2,$30D0,E1F

;---------------------------------------------------------------- the same exception twice in a row (the second op's frame replaces the first's)
	case	9
	fmovem.x (TBL).l,fp0-fp7
	expect	f9,n9,$44A0
f9:	fdiv.x	fp1,fp1
n9:	fmove.x	fp0,fp2			; the next FP instruction: the trap in front of it, then it runs
	expect	f9b,n9b,$44A0
f9b:	fdiv.x	fp1,fp1			; and again (fp1 is still +inf)
n9b:	fmove.x	fp0,fp2
	hits	2,$00D0,E1F
	fcmp.x	fp0,fp2
	fbne	bad15

;---------------------------------------------------------------- the end
	fmove.l	#0,fpcr
	vfy	NBAD,#0,9
	vfy	NBADPC,#0,10
	vfy	NBADIA,#0,11
	vfy	NBADF,#0,12
	vfy	NBADCMD,#0,15
	move.l	NIRQ,d0
	cpusha	dc			; the log into the SDRAM for the bench
	move.l	d0,$50F3DFF8		; the interrupts taken
	move.w	#$600D,$50F3DFF2
halt:	bra	halt
bad15:	moveq	#0,d0
	moveq	#1,d1
	moveq	#15,d2
	bsr	check

; d0 = got, d1 = expected, d2 = sub-code: a mismatch reports case/sub-code and the value
check:	cmp.l	d0,d1
	beq.s	.ok
	move.w	d6,d1
	swap	d1
	move.w	d2,d1
	move.l	d0,$50F3DFFC		; (the bench shows the LAST of the two as "report": case/sub-code)
	move.l	d1,$50F3DFF8
	cpusha	dc
	move.w	#$BAD1,$50F3DFF2
	bra	halt
.ok:	rts

;---------------------------------------------------------------- the FP exception handler (the FPSP's shape, plus the user handler's duty)
h_fp:
	link	a6,#-32
	fsave	-(sp)
	movem.l	d0-d2/a0-a2,-(sp)	; 24 bytes: the FSAVE frame is at 24(sp)
	addq.l	#1,NHIT
	move.w	10(a6),d0		; format/vector
	move.w	d0,LVEC+2
	lea	24(sp),a1		; the state frame
	move.l	(a1),LFRM
	moveq	#0,d2
	move.b	1(a1),d2		; the frame's size byte: 0 IDLE, $30 the e1 frame, $60 the BUSY frame
	lea	4(a1,d2.l),a2		; the frame's END: the FPSP's fields counted from there
	move.l	LOGP,a0			; the log: case, fmt/vec, pc, addr, frame0, cmdreg1b, fpiar, sr/mode
	move.w	d6,(a0)+
	move.w	d0,(a0)+
	move.l	6(a6),(a0)+
	move.l	12(a6),(a0)+
	move.l	(a1),(a0)+
	move.l	-36(a2),(a0)+
	fmove.l	fpiar,d1
	move.l	d1,(a0)+
	move.w	4(a6),(a0)+
	move.w	MODE+2,(a0)+
	move.l	a0,LOGP
	tst.b	d2
	beq	.idle			; an IDLE frame: no fields to read (the Infini-D case)
	move.l	-36(a2),LCMD		; CMDREG1B (high word)
	move.l	-8(a2),LETH		; ETEMP_HI
	move.b	-40(a2),d1
	andi.l	#$E0,d1
	move.l	d1,LSTAG		; STAG's tag bits
	fmove.l	fpiar,d1
	move.w	d0,d2
	andi.w	#$F000,d2
	cmpi.w	#$3000,d2
	beq.s	.f3
	tst.w	d2
	beq.s	.f0
	addq.l	#1,NBAD
	bra	.out
.f0:	move.l	6(a6),d2		; pre-instruction: the stacked PC is the instruction the trap was taken in front of -
	cmp.l	EXPPC,d2		; the next FP instruction (a released op's exception), or the instruction right after
	beq.s	.pcok0			; the faulting one when the unit answered before the release (the island's live arm:
	move.l	EXPIAR,d0		; a 68040 would wait for the next FP instruction; the frame is the same either way)
	addq.l	#4,d0
	cmp.l	d0,d2
	beq.s	.pcok0
	addq.l	#1,NBADPC
.pcok0:	cmp.l	EXPIAR,d1		; FPIAR = the faulting instruction
	beq.s	.iaok0
	addq.l	#1,NBADIA
.iaok0:	move.l	-28(a2),d2		; the flags longword: E1 bit 26, E3 bit 25, T bit 20
	btst	#26,d2			; E1 (OPERR/SNAN/DZ: the $4130 frame) or E3 (OVFL/UNFL/INEX: the BUSY frame)
	bne.s	.eok0
	btst	#25,d2
	beq.s	.badf
.eok0:	btst	#20,d2			; T must be CLEAR for an arithmetic instruction
	bne.s	.badf
	move.l	-36(a2),d2
	swap	d2
	cmp.w	EXPCMD+2,d2
	beq	.clr
	addq.l	#1,NBADCMD
	bra	.clr
.badf:	addq.l	#1,NBADF
	bra	.clr
.f3:	move.l	12(a6),LEA		; the FMOVE OUT's own trap (fpout_isl.s): the EA, the PC, FPIAR, T set
	move.l	6(a6),d2		; the FMOVE OUT is the "next FP instruction" (EXPPC) of the arithmetic case: FPIAR
	subq.l	#4,d2			; names it, the stacked PC the instruction after it (all these FMOVEs are 4 bytes)
	cmp.l	EXPPC,d2
	beq.s	.pcok
	addq.l	#1,NBADPC
.pcok:	cmp.l	EXPPC,d1
	beq.s	.iaok
	addq.l	#1,NBADIA
.iaok:	move.l	-28(a2),d2
	btst	#26,d2
	beq.s	.badf
	btst	#20,d2
	beq.s	.badf
	andi.w	#$0FFF,d0
	cmpi.w	#$D0,d0
	beq.s	.operr
	cmpi.w	#$D8,d0
	beq.s	.snan
	bra	.clr			; OVFL/UNFL/INEX: written by the hardware
.operr:	move.b	-40(a2),d0		; STAG: a NaN source stores ETEMP_HI (operr_nan), else the default by FPTEMP's sign (store_max)
	andi.b	#$E0,d0
	cmpi.b	#$60,d0
	bne.s	.max
	move.l	-8(a2),d0
	bra.s	.st
.max:	move.l	#$7FFFFFFF,d0
	tst.w	-24(a2)
	bpl.s	.st
	move.l	#$80000000,d0
	bra.s	.st
.snan:	move.l	-8(a2),d0
	bset	#30,d0
.st:	move.l	-36(a2),d2
	bfextu	d2{3:3},d2		; the destination format: 0 long, 4 word, 6 byte
	tst.b	d2
	beq.s	.isz
	cmpi.b	#4,d2
	beq.s	.isz
	cmpi.b	#6,d2
	bne	.clr
.isz:	addq.l	#1,NWR
	move.l	LEA,d1
	beq.s	.dn
	move.l	d1,a2
	tst.b	d2
	beq.s	.l
	cmpi.b	#4,d2
	beq.s	.w
	rol.l	#8,d0
	move.b	d0,(a2)
	bra	.clr
.w:	swap	d0
	move.w	d0,(a2)
	bra	.clr
.l:	move.l	d0,(a2)
	bra	.clr
.dn:	tst.b	d2			; the saved D1 is at 4(sp)
	beq.s	.dl
	cmpi.b	#4,d2
	beq.s	.dw
	rol.l	#8,d0
	move.b	d0,7(sp)
	bra	.clr
.dw:	swap	d0
	move.w	d0,6(sp)
	bra	.clr
.dl:	move.l	d0,4(sp)
	bra	.clr
.idle:	addq.l	#1,NBADF		; the island's IDLE frame where the e1/BUSY frame belongs
	bra.s	.out2
.clr:	bclr.b	#2,-28(a2)		; E1 off, E3 off: the exception is served
	bclr.b	#1,-28(a2)
.out:
.out2:	movem.l	(sp)+,d0-d2/a0-a2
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

;---------------------------------------------------------------- the interrupt: an FP context switch (funimp_isl.s's)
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
	move.w	#1,$50F3DFF6		; the device withdraws (the bench)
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
fault2C: move.l	2(sp),$50F3DFF8
	move.w	#$FA2C,$50F3DFF2
	bra	halt
faultDC: move.l	2(sp),$50F3DFF8
	move.w	#$FADC,$50F3DFF2
	bra	halt
faultC0: move.l	2(sp),$50F3DFF8
	move.w	#$FAC0,$50F3DFF2
	bra	halt

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

;---------------------------------------------------------------- data (copied into the RAM at start)
	cnop	0,4
tbl:	dc.l	$3FFF0000,$80000000,$00000000	; fp0  1.0
	dc.l	$7FFF0000,$00000000,$00000000	; fp1  +inf
	dc.l	$3FFF0000,$C0000000,$00000000	; fp2  1.5
	dc.l	$3FFF0000,$80000000,$00000000	; fp3  1.0
	dc.l	$661F0000,$80000000,$00000000	; fp4  2^10000
	dc.l	$19DF0000,$80000000,$00000000	; fp5  2^-10000
	dc.l	$7FFF0000,$20000000,$00000000	; fp6  a signalling NaN
	dc.l	$40000000,$C0000000,$00000000	; fp7  3.0
