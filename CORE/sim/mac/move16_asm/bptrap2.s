; bptrap2.s (2026-12-16): the exception frame's PC for an A-line trap executed FROM ROM CODE, MMU on (bpdrv.s's
; run returned from the ROM's trap dispatcher to $000073BE instead of $408073BE). My A-line handler notes the frame's PC
; (hi, lo words) to $50F3DFF6, replaces it with a continuation in this program and RTEs. Trap 1: from this program
; (RAM $2000xx); trap 2: `jmp $408073BC` = the ROM loader's `dc.w $a815`. $600D if both frame PCs are right.
; vasmm68k_mot -Fbin -m68040 -no-opt
	ifnd	BLIND
BLIND	equ	0
	endif
	org	$200000
start:	move.w	#$2700,sr
	move.l	#$20F000,a7
	ifnd	MMUOFF
MMUOFF	equ	0
	endif
	move.l	#$80008000,d0
	movec	d0,cacr
	ifne	MMUOFF
	; the ROM's boot state: MMU off (RAM and ROM in the 68040's default mode, cacheable write-through),
	; the I/O space serialized through DTT1 as the ROM sets it ($40804072)
	move.l	#$807FC040,d0
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$500FC040,d0
	movec	d0,itt1
	movec	d0,dtt1
	moveq	#0,d0
	movec	d0,tc
	pflusha
	else
	move.l	#$F900C060,d0
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$807FC040,d0
	movec	d0,itt1
	movec	d0,dtt1
	lea	$100000,a0		; the root: entries 0, 32, 40 (RAM, ROM, I/O)
	move.l	#$10020A,(a0)
	move.l	#$10040A,128(a0)
	move.l	#$10060A,160(a0)
	lea	$100200,a0		; RAM pointers: 0 -> the first 256 KB, 8 -> this page's 256 KB at $200000
	move.l	#$10080A,(a0)
	move.l	#$100E0A,32(a0)
	lea	$100400,a0		; ROM pointers 32..35 -> the four 256 KB quarters of the MB
	move.l	#$100A0A,128(a0)
	move.l	#$10100A,132(a0)
	move.l	#$10120A,136(a0)
	move.l	#$10140A,140(a0)
	lea	$100600,a0		; I/O pointers 60, 61 -> $50F00000..$50F7FFFF (the ROM's pDMA port is the
	move.l	#$100C0A,240(a0)	; $50F50100 mirror of the SCSI slice: address bit 18 is not decoded)
	move.l	#$10160A,244(a0)
	lea	$100800,a0
	move.l	#$00000039,d0		; RAM 0.. copyback
	bsr	ptab
	lea	$100E00,a0
	move.l	#$00200039,d0		; RAM $200000.. copyback (this code, the stack, the buffers)
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0		; the ROM, write-through
	bsr	ptab
	lea	$101000,a0
	move.l	#$40840019,d0
	bsr	ptab
	lea	$101200,a0
	move.l	#$40880019,d0
	bsr	ptab
	lea	$101400,a0
	move.l	#$408C0019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0		; the I/O slice, non-cacheable serialised
	bsr	ptab
	lea	$101600,a0
	move.l	#$50F40059,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	endif
	tst.l	$40800000		; the first ROM access clears the island's overlay: address 0 is RAM now
	moveq	#0,d0
	movec	d0,vbr			; the dump's vector table at 0 (A-line -> the ROM's dispatcher)
	move.l	#irqh,$64		; level 1 autovector: the bench's +irq interrupts (the board's VBL)
	clr.l	irqcnt
	cpusha	bc
	move.w	#$2000,sr

	move.l	#aline,$28		; my A-line handler
	cpusha	bc
	; trap 1: from RAM
	lea	c1(pc),a1
	move.l	a1,cont
t1:	dc.w	$a815
c1:	move.l	fpc,d0
	cmpi.l	#t1,d0
	bne.b	bad1
	; trap 2: from the ROM (the loader's SCSIGet at $408073BC)
	lea	c2(pc),a1
	move.l	a1,cont
	move.w	#1,$50F3DFF0		; the bench's trace window opens (TRACE=5: the data side clock by clock)
	jmp	$408073BC
c2:	move.w	#1,$50F3DFF0		; ... and closes
	move.l	fpc,d0
	cmpi.l	#$408073BC,d0
	bne.b	bad2
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang
bad1:	move.w	#$BAD1,$50F3DFF2
	bra.b	hang
bad2:	move.w	#$BAD2,$50F3DFF2
	bra.b	hang
aline:	move.l	a2,-(a7)		; the ROM dispatcher's shape ($408099B0): two pushes, then the frame's PC
	move.l	d2,-(a7)
	movea.l	$a(a7),a2
	move.l	a2,fpc
	move.w	$a(a7),$50F3DFF6	; notes: hi, lo (as read again)
	move.w	$c(a7),$50F3DFF6
	move.l	cont,$a(a7)		; continue in this program
	move.l	(a7)+,d2
	movea.l	(a7)+,a2
	rte
fpc:	dc.l	0
cont:	dc.l	0
irqh:	addq.l	#1,irqcnt
	rte
irqcnt:	dc.l	0

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts


