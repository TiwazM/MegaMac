; bpcksum.s (2026-12-16): the Quadra ROM's driver checksum loop over the real Apple_Driver43 image on the island
; bench (tb_move16 +esp: the ROM at $40800000, bpF's low memory, this program at $200000) - see the body.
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
	move.w	#$2000,sr		; interrupts open, as on the board's boot scan

	; ---- bpcksum (2026-12-16): the ROM's driver checksum ($40807444: moveq #0,d0; moveq #0,d7; bra .t;
	; .l move.b (a0)+,d7; add.w d7,d0; rol.w #1,d0; .t dbra d1,.l; tst.w d0; bne; subq.w #1,d0; rts) over the
	; REAL Apple_Driver43 7.3.5 image of disk.img (9392 bytes, pmBootCksum $F624), copied to $210000 + k for
	; k = 3..0 (the four alignments), four passes each (cold, then warm) - the loop the Start Manager runs
	; right before it installs the driver, and the one place before the install where a "?" boot can
	; begin without a SCSI command. $600D = every pass right; $BADn = a wrong sum (notes: d0, k, pass).
	lea	drvimg(pc),a2
	moveq	#3,d6
.al:	lea	$210000,a1
	adda.w	d6,a1
	movea.l	a1,a3
	movea.l	a2,a0
	move.l	#9392-1,d0
.cp:	move.b	(a0)+,(a1)+
	dbra	d0,.cp
	cpusha	bc
	moveq	#3,d5
.ps:	movea.l	a3,a0
	move.l	#9392,d1
	jsr	$40807444
	cmp.w	#$F624,d0
	bne.b	bad
	dbra	d5,.ps
	dbra	d6,.al
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang
bad:	move.w	d0,$50F3DFF6
	move.w	d6,$50F3DFF6
	move.w	d5,$50F3DFF6
	move.w	#$BAD1,$50F3DFF2
	bra.b	hang
irqh:	addq.l	#1,irqcnt
	rte
irqcnt:	dc.l	0

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

	even
drvimg:	incbin	"driver43.bin"
