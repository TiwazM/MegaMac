; fpout_isl.s - MegaMac 2026-12-12 (fp-post): FMOVE OUT with an ENABLED exception on the real
; island (tb_funimp_isl.sv's machine, run_fpout_isl.sh): FMOVE.B/W/L FPn,<ea> of out-of-range
; values with OPERR enabled, an SNAN to an integer and to a single, OVFL/UNFL/INEX to single,
; double and long destinations, Dn destinations, (An)+ and -(An), a longword at 2 mod 4, the
; store right behind a released operation, a loop under the interrupt storm, and every class
; with the exception DISABLED (the default stored, no trap).  The handler is the FPSP's shape
; (the Quadra 800 ROM's x_operr/x_snan/x_ovfl/x_unfl): FSAVE, the format word, the EA from
; the format $3 frame, the state frame's T and E1 bits, CMDREG1B's destination format, FPTEMP's
; sign; for OPERR/SNAN it writes the default result to the EA (or into the saved Dn when the
; EA is 0), for the others it only records what the hardware left there; then it clears E1 in
; the frame, FRESTOREs and RTEs.  The program checks the memory, the registers, the handler
; count, the vector/format word, the EA, what the hardware left, the FPSR, and at the end
; that every frame had format 3, the next PC, the FMOVE's FPIAR and the T + E1 flags.
; The log layout is funimp_isl.s's ($7000.., $7100..) so tb_funimp_isl.sv dumps it.
NHIT	equ	$7000			; handler entries (dumped as "fline=")
NBAD	equ	$7004			; frames without format 3 ("bad_frames=")
NCASE	equ	$7008
NIRQ	equ	$700C
LOGP	equ	$7010
NIDLE	equ	$7014
NUNIMP	equ	$7018
NOTHER	equ	$701C
MODE	equ	$7020
NNULL	equ	$7024
LVEC	equ	$7028			; the last frame's format/vector word (low word)
LEA	equ	$702C			; the last frame's EA field
PRE	equ	$7030			; what the handler found at the EA, right aligned ("chk=")
NWR	equ	$7034			; defaults the handler wrote ("ckpts=")
EXPPC	equ	$7038			; the next instruction (the frame's PC)
EXPIAR	equ	$703C			; the FMOVE itself (FPIAR)
NBADPC	equ	$7040
NBADIA	equ	$7044
NBADF	equ	$7048			; frames without $4130 + E1 + T
LOG	equ	$7100
NULLF	equ	$7F00			; a NULL frame (in the RAM: the code region is PC-relative only)
TBL	equ	$7F20			; the eight registers' images
BUF	equ	$8100
MARK	equ	$5A5A5A5A

case	macro				; \1 = case number
	move.w	#\1,d6
	addq.l	#1,NCASE
	move.l	NHIT,d7			; the handler count before the case
	move.l	#MARK,(a0)
	move.l	#MARK,4(a0)
	endm
; the two addresses the handler checks: the FMOVE (\1) and the instruction after it (\2)
expect	macro
	lea	\1(pc),a3
	move.l	a3,EXPIAR
	lea	\2(pc),a3
	move.l	a3,EXPPC
	endm
; d0 = got, d1 = expected, d2 = sub-code
vfy	macro
	move.l	\1,d0
	move.l	\2,d1
	moveq	#\3,d2
	bsr	check
	endm
; the handler ran \1 times in this case, the last frame carried \2 (format/vector) and the EA \3
hits	macro
	move.l	NHIT,d0
	sub.l	d7,d0
	vfy	d0,#\1,2
	vfy	LVEC,#\2,3
	vfy	LEA,\3,4
	endm
nohit	macro
	move.l	NHIT,d0
	sub.l	d7,d0
	vfy	d0,#0,2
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
	lea	h_fp(pc),a0		; (the running address: the code is linked at $400, runs at $40800400)
	move.l	a0,$C4			; 49 INEX
	move.l	a0,$CC			; 51 UNFL
	move.l	a0,$D0			; 52 OPERR
	move.l	a0,$D4			; 53 OVFL
	move.l	a0,$D8			; 54 SNAN
	lea	fault2C(pc),a0
	move.l	a0,$2C			; 11 F-line
	lea	faultDC(pc),a0
	move.l	a0,$DC			; 55 unsupported data type
	lea	faultC0(pc),a0
	move.l	a0,$C0			; 48 BSUN
	move.l	a0,$C8			; 50 DZ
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
	moveq	#0,d6
	fmovem.x (TBL).l,fp0-fp7
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the interrupts may start
;---------------------------------------------------------------- OPERR: the destination is NOT written, the handler stores the default
	case	0
	fmove.l	#$2000,fpcr		; OPERR enabled
	expect	f0,n0
f0:	fmove.l	fp0,(a0)		; 2^40 into a longword
n0:	hits	1,$30D0,a0
	vfy	(a0),#$7FFFFFFF,1
	vfy	PRE,#MARK,5
	fmove.l	fpsr,d0
	and.l	#$2000,d0
	vfy	d0,#$2000,8

	case	1
	expect	f1,n1
f1:	fmove.w	fp1,(a0)		; -2^40 into a word
n1:	hits	1,$30D0,a0
	vfy	(a0),#$80005A5A,1
	vfy	PRE,#$5A5A,5

	case	2
	move.l	a0,a4
	expect	f2,n2
f2:	fmove.b	fp0,(a0)+		; 2^40 into a byte, (An)+
n2:	hits	1,$30D0,a4
	vfy	(a4),#$7F5A5A5A,1
	vfy	PRE,#$5A,5
	move.l	a0,d0
	sub.l	a4,d0
	vfy	d0,#1,6
	move.l	a4,a0

	case	3
	lea	$10(a0),a1		; a longword at 2 mod 4
	move.l	#MARK,2(a1)
	lea	2(a1),a4
	expect	f3,n3
f3:	fmove.l	fp1,2(a1)
n3:	hits	1,$30D0,a4
	vfy	2(a1),#$80000000,1
	vfy	PRE,#MARK,5

	case	4
	move.l	#$12345678,d1
	expect	f4,n4
f4:	fmove.l	fp0,d1			; a data register: the EA field is 0, the handler writes the saved D1
n4:	vfy	d1,#$7FFFFFFF,7
	hits	1,$30D0,#0

	case	5
	move.l	#$12345678,d1
	expect	f5,n5
f5:	fmove.b	fp1,d1
n5:	vfy	d1,#$12345680,7
	hits	1,$30D0,#0

;---------------------------------------------------------------- SNAN: not written to an integer, written (quieted) to a single
	case	6
	fmove.l	#$4000,fpcr		; SNAN enabled
	expect	f6,n6
f6:	fmove.l	fp6,(a0)
n6:	hits	1,$30D8,a0
	vfy	(a0),#$60000000,1	; ETEMP_HI with bit 30 set, as the FPSP stores it
	vfy	PRE,#MARK,5
	fmove.l	fpsr,d0
	and.l	#$4000,d0
	vfy	d0,#$4000,8

	case	7
	expect	f7,n7
f7:	fmove.s	fp6,(a0)
n7:	hits	1,$30D8,a0
	vfy	(a0),#$7FE00000,1	; the quiet bit forced
	vfy	PRE,#$7FE00000,5	; written by the hardware before the trap

;---------------------------------------------------------------- OVFL / UNFL / INEX: written first, then the trap
	case	8
	fmove.l	#$1000,fpcr		; OVFL enabled
	expect	f8,n8
f8:	fmove.s	fp3,(a0)		; 2^200 into a single
n8:	hits	1,$30D4,a0
	vfy	(a0),#$7F800000,1
	vfy	PRE,#$7F800000,5
	fmove.l	fpsr,d0
	and.l	#$1000,d0
	vfy	d0,#$1000,8

	case	9
	fmove.l	#$0800,fpcr		; UNFL enabled
	expect	f9,n9
f9:	fmove.s	fp5,(a0)		; 2^-200 into a single
n9:	hits	1,$30CC,a0
	vfy	(a0),#$00000000,1
	vfy	PRE,#$00000000,5
	fmove.l	fpsr,d0
	and.l	#$0800,d0
	vfy	d0,#$0800,8

	case	10
	fmove.l	#$0200,fpcr		; INEX2 enabled
	expect	f10,n10
f10:	fmove.l	fp2,(a0)		; 1.5 into a longword: 2
n10:	hits	1,$30C4,a0
	vfy	(a0),#2,1
	vfy	PRE,#2,5
	fmove.l	fpsr,d0
	and.l	#$0200,d0
	vfy	d0,#$0200,8

	case	11
	expect	f11,n11
f11:	fmove.d	fp7,(a0)		; pi into a double
n11:	hits	1,$30C4,a0
	vfy	(a0),#$400921FB,1
	vfy	4(a0),#$54442D18,1
	vfy	PRE,#$400921FB,5

	case	12
	move.l	#$12345678,d1
	expect	f12,n12
f12:	fmove.l	fp2,d1			; INEX into a data register: written, EA 0
n12:	vfy	d1,#2,7
	hits	1,$30C4,#0

	case	13
	fmove.l	#$1000,fpcr		; OVFL enabled
	move.l	a0,a4
	expect	f13,n13
f13:	fmove.s	fp3,(a0)+		; (An)+ with the destination written
n13:	hits	1,$30D4,a4
	vfy	(a4),#$7F800000,1
	move.l	a0,d0
	sub.l	a4,d0
	vfy	d0,#4,6
	move.l	a4,a0

	case	14
	fmove.l	#$2000,fpcr		; OPERR enabled
	lea	8(a0),a4
	move.l	a4,a1
	expect	f14,n14
f14:	fmove.w	fp0,-(a1)		; -(An) with the destination not written: the EA is the decremented address
n14:	lea	6(a0),a4
	hits	1,$30D0,a4
	vfy	4(a0),#$5A5A7FFF,1
	vfy	PRE,#$5A5A,5
	move.l	a1,d0
	vfy	d0,a4,6

;---------------------------------------------------------------- the exceptions DISABLED: the default stored, no trap
	case	15
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	fmove.l	fp0,(a0)
	nohit
	vfy	(a0),#$7FFFFFFF,1
	fmove.l	fpsr,d0
	and.l	#$2000,d0
	vfy	d0,#$2000,8
	move.l	#MARK,(a0)
	fmove.b	fp1,(a0)
	vfy	(a0),#$805A5A5A,1
	move.l	#MARK,(a0)
	fmove.s	fp3,(a0)
	nohit
	vfy	(a0),#$7F800000,1
	fmove.l	fpsr,d0
	and.l	#$1000,d0
	vfy	d0,#$1000,8
	move.l	#MARK,(a0)
	fmove.l	fp6,(a0)
	nohit
	vfy	(a0),#$60000000,1	; the upper mantissa bits with the quiet bit, as the FPSP would store
	move.l	#MARK,(a0)
	fmove.l	fp2,(a0)
	nohit
	vfy	(a0),#2,1

;---------------------------------------------------------------- the hand-over positions
	case	16
	fmove.l	#$2000,fpcr
	fadd.x	fp2,fp2			; a released operation, then the store with the exception
	expect	f16,n16
f16:	fmove.l	fp0,(a0)
n16:	hits	1,$30D0,a0
	vfy	(a0),#$7FFFFFFF,1
	fsub.x	fp2,fp2			; (fp2 back to 1.5: 3.0 - 3.0 = 0, then + 1.5)
	fadd.s	#1.5,fp2

	case	17
	expect	f17,n17
f17:	fmove.l	fp0,(a0)		; two stores with exceptions back to back
n17:	hits	1,$30D0,a0
	expect	f17b,n17b
f17b:	fmove.l	fp1,4(a0)
n17b:	lea	4(a0),a4
	hits	2,$30D0,a4		; (two since the case began)
	vfy	(a0),#$7FFFFFFF,1
	vfy	4(a0),#$80000000,1

	case	18
	moveq	#7,d5			; a loop under the interrupt storm
	move.l	NHIT,d7
l18:	move.l	#MARK,(a0)
	expect	f18,n18
f18:	fmove.l	fp0,(a0)
n18:	vfy	(a0),#$7FFFFFFF,1
	dbra	d5,l18
	hits	8,$30D0,a0

	case	19
	fmove.l	#$2200,fpcr		; OPERR and INEX2 enabled: the integer overflow reports OPERR
	expect	f19,n19
f19:	fmove.l	fp0,(a0)
n19:	hits	1,$30D0,a0
	vfy	(a0),#$7FFFFFFF,1
	expect	f19b,n19b
f19b:	fmove.l	fp2,(a0)		; ... and the inexact one INEX
n19b:	hits	2,$30C4,a0		; (two since the case began)
	vfy	(a0),#2,1

;---------------------------------------------------------------- the end
	fmove.l	#0,fpcr
	vfy	NBAD,#0,9
	vfy	NBADPC,#0,10
	vfy	NBADIA,#0,11
	vfy	NBADF,#0,12
	move.l	NIRQ,d0
	cpusha	dc			; the log into the SDRAM for the bench
	move.l	d0,$50F3DFF8		; the interrupts taken
	move.w	#$600D,$50F3DFF2
halt:	bra	halt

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

;---------------------------------------------------------------- the FP exception handler (the FPSP's shape)
h_fp:
	link	a6,#-32
	fsave	-(sp)
	movem.l	d0-d2/a0-a2,-(sp)	; 24 bytes: the FSAVE frame is at 24(sp)
	addq.l	#1,NHIT
	move.w	10(a6),d0		; format/vector
	move.w	d0,LVEC+2
	move.l	12(a6),LEA		; the EA field (format 3 only)
	lea	24(sp),a1		; the state frame
	move.l	LOGP,a0			; the log: case, fmt/vec, pc, addr, frame0, cmdreg1b, fpiar, sr/mode
	move.w	d6,(a0)+
	move.w	d0,(a0)+
	move.l	6(a6),(a0)+
	move.l	12(a6),(a0)+
	move.l	(a1),(a0)+
	move.l	16(a1),(a0)+
	fmove.l	fpiar,d1
	move.l	d1,(a0)+
	move.w	4(a6),(a0)+
	move.w	MODE+2,(a0)+
	move.l	a0,LOGP
	move.w	d0,d2
	andi.w	#$F000,d2
	cmpi.w	#$3000,d2		; a post-instruction frame?
	beq.s	.f3
	addq.l	#1,NBAD
	bra	.out			; no: the EA field is not there, nothing to fix
.f3:	move.l	6(a6),d2		; the next instruction
	cmp.l	EXPPC,d2
	beq.s	.pcok
	addq.l	#1,NBADPC
.pcok:	cmp.l	EXPIAR,d1		; FPIAR = the FMOVE
	beq.s	.iaok
	addq.l	#1,NBADIA
.iaok:	move.l	(a1),d2			; the state frame: $4130 with E1 and T
	swap	d2
	cmp.w	#$4130,d2
	bne.s	.badf
	move.l	24(a1),d2		; the flags longword: E1 bit 26, E3 bit 25, T bit 20
	btst	#26,d2
	beq.s	.badf
	btst	#20,d2
	beq.s	.badf
	bra.s	.fok
.badf:	addq.l	#1,NBADF
	bra	.out
.fok:	andi.w	#$0FFF,d0		; the vector offset
	cmpi.w	#$D0,d0
	beq.s	.operr
	cmpi.w	#$D8,d0
	beq.s	.snan
	bsr	pre			; OVFL/UNFL/INEX: the hardware wrote the destination
	bra	.clr
.operr:	bsr	pre
	move.l	#$7FFFFFFF,d0		; the default by FPTEMP's sign (x_operr store_max)
	tst.w	28(a1)
	bpl.s	.st
	move.l	#$80000000,d0
	bra.s	.st
.snan:	bsr	pre
	move.l	44(a1),d0		; ETEMP_HI with the SNAN bit set (x_snan sto_long)
	bset	#30,d0
.st:	move.l	16(a1),d2
	bfextu	d2{3:3},d2		; CMDREG1B's destination format: 0 long, 4 word, 6 byte
	tst.b	d2
	beq.s	.isz
	cmpi.b	#4,d2
	beq.s	.isz
	cmpi.b	#6,d2
	bne	.clr			; s/d/x: the FPSP leaves what the hardware wrote (x_snan move_out)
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
	bra.s	.clr
.w:	swap	d0
	move.w	d0,(a2)
	bra.s	.clr
.l:	move.l	d0,(a2)
	bra.s	.clr
.dn:	tst.b	d2			; the saved D1 is at 4(sp)
	beq.s	.dl
	cmpi.b	#4,d2
	beq.s	.dw
	rol.l	#8,d0
	move.b	d0,7(sp)
	bra.s	.clr
.dw:	swap	d0
	move.w	d0,6(sp)
	bra.s	.clr
.dl:	move.l	d0,4(sp)
.clr:	bclr.b	#2,24(a1)		; E1 off: the exception is served
.out:	movem.l	(sp)+,d0-d2/a0-a2
	frestore (sp)+
	unlk	a6
	rte
; what the hardware left at the EA, by the destination's size, right aligned into PRE
pre:	clr.l	PRE
	move.l	LEA,d1
	beq.s	.r
	move.l	d1,a2
	move.l	16(a1),d2
	bfextu	d2{3:3},d2
	tst.b	d2
	beq.s	.pl
	cmpi.b	#4,d2
	beq.s	.pw
	cmpi.b	#6,d2
	beq.s	.pb
	move.l	(a2),PRE		; single/double: the first longword
	rts
.pb:	move.b	(a2),PRE+3
	rts
.pw:	move.w	(a2),PRE+2
	rts
.pl:	move.l	(a2),PRE
.r:	rts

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
tbl:	dc.l	$40270000,$80000000,$00000000	; fp0  2^40
	dc.l	$C0270000,$80000000,$00000000	; fp1  -2^40
	dc.l	$3FFF0000,$C0000000,$00000000	; fp2  1.5
	dc.l	$40C70000,$80000000,$00000000	; fp3  2^200
	dc.l	$47CF0000,$80000000,$00000000	; fp4  2^2000
	dc.l	$3F370000,$80000000,$00000000	; fp5  2^-200
	dc.l	$7FFF0000,$20000000,$00000000	; fp6  a signalling NaN
	dc.l	$40000000,$C90FDAA2,$2168C235	; fp7  pi
