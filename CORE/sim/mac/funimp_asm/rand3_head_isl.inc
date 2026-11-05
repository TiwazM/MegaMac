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
ACK	equ	$7040
CHK	equ	$7030
NCK	equ	$7034
LOG	equ	$7100
INL	equ	$03C07E00
NULLF	equ	$03C07F00			; a NULL frame (in the RAM: the code region is PC-relative only)
DBL	equ	$03C07F10			; 1.5 double
TBL	equ	$03C07F20			; the eight registers' images
OUT	equ	$03C08000
BUF	equ	$03C08100
CKB	equ	$03C08200
RING	equ	$03C08300			; (gen_rand2) eight 8-byte cells {next, slot}: a4 walks them, a5 = the slot in OUT
NEST	equ	$7028
STKTOP	equ	$03C3E002		; (rand3) the stack in the high region: 2 mod 4 (--stk=... for 4 mod 4)


	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	bra.w	main
main:	move.l	#$80008000,d0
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
	lea	$100000,a0		; (rand3) root entry 1 -> pointer table $100E00, its entry 112 -> page table $101000:
	move.l	#$100E0A,4(a0)		; logical = physical $03C00000-$03C3FFFF, uncached
	lea	$100E00,a0
	move.l	#$10100A,448(a0)
	lea	$101000,a0
	move.l	#$03C00079,d0		; NONCACHEABLE (CM 11): the island sends every line fill to the fast port whatever the
					; map says, so a cacheable window outside the map reads garbage; uncached, every access is a bus cycle
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	move.l	#STKTOP,sp		; (rand3) the stack in the high region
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
	clr.l	NCK
	clr.l	NEST
	move.l	#LOG,LOGP
	move.w	#MODEV,MODE+2
	clr.w	MODE
	clr.l	NULLF
	lea	dbl(pc),a0		; the constants into the RAM
	lea	DBL,a1
	moveq	#(16+96)/4-1,d0
.cp:	move.l	(a0)+,(a1)+
	dbra	d0,.cp
	cpusha	dc			; the vectors and the tables into the RAM
	lea	(OUT).l,a0
	lea	(DBL).l,a1
	lea	(BUF).l,a2
	lea	(CKB).l,a3
	lea	(RING).l,a4		; the ring: cell i -> cell i+1 (mod 8), slot i = OUT+128+8i
	lea	(OUT+128).l,a5
	moveq	#7,d0
.rg:	lea	8(a4),a1
	move.l	a1,(a4)
	move.l	a5,4(a4)
	addq.l	#8,a4
	addq.l	#8,a5
	dbra	d0,.rg
	lea	(RING).l,a1
	move.l	a1,-8(a4)		; the last cell closes the ring
	lea	(RING).l,a4
	lea	(OUT+128).l,a5
	lea	(OUT).l,a1		; the work region zeroed (summed by the checkpoints)
	moveq	#63,d0
.z:	clr.l	(a1)+
	dbra	d0,.z
	lea	(DBL).l,a1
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
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the interrupts may start
