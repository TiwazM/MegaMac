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
CHK	equ	$7030			; the checksum at the end
NCK	equ	$7034			; checkpoints taken
LOG	equ	$7100
NULLF	equ	$7F00
DBL	equ	$7F10
TBL	equ	$7F20
OUT	equ	$8000
BUF	equ	$8100
CKB	equ	$8200			; the checkpoint's register images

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
	dc.l	h_fline			; 48-54 the FP arithmetic traps (logged like an F-line)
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
	clr.l	NCK
	move.l	#LOG,LOGP
	clr.l	NULLF
	lea	dbl(pc),a0		; the constants into the RAM
	lea	DBL,a1
	moveq	#(16+96)/4-1,d0
.cp:	move.l	(a0)+,(a1)+
	dbra	d0,.cp
	lea	(OUT).l,a0
	lea	(DBL).l,a1
	lea	(BUF).l,a2
	lea	(CKB).l,a3
	moveq	#0,d6
	moveq	#0,d7
	moveq	#1,d0
	moveq	#2,d1
	moveq	#3,d2
	moveq	#4,d3
	moveq	#5,d4
	moveq	#6,d5
	fmovem.x (TBL).l,fp0-fp7
	fmove.l	#0,fpcr
	fmove.l	#0,fpsr
	move.w	#$2000,sr		; interrupts on
