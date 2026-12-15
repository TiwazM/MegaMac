; bpraw.s (2026-12-16): a store to a COLD line (never touched), two unrelated loads, then the load of the stored
; longword - expect the stored value. The RTE of bptrap2's handler read a frame PC of ZERO (the cold stack's raw
; memory) with the exception entry's frame stores and the handler's own store still pending. Cases: (1) a 2-mod-4
; store then two loads; (2) an aligned store then two loads; (3) a 2-mod-4 store then no loads; (4) as 1 with
; the two intervening loads from the SAME line (a 2-mod-4 word pop shape); (5) as 1 on a line warmed by a read first.
; Notes on a failure: the case, then d0's halves. $600D = all right.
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

	move.w	#1,$50F3DFF0		; the trace window
	lea	$220000,a0		; cold lines, 256 bytes apart
	lea	data(pc),a1		; a hot address (this code's page)
	; (1) 2-mod-4 store, two unrelated loads, the load back
	move.l	#$12345678,2(a0)
	move.l	(a1),d1
	move.l	4(a1),d2
	move.l	2(a0),d0
	cmpi.l	#$12345678,d0
	beq.b	ok1
	moveq	#1,d7
	bsr.w	note
ok1:
	; (2) aligned store, two unrelated loads, the load back
	move.l	#$9ABCDEF0,$100(a0)
	move.l	(a1),d1
	move.l	4(a1),d2
	move.l	$100(a0),d0
	cmpi.l	#$9ABCDEF0,d0
	beq.b	ok2
	moveq	#2,d7
	bsr.w	note
ok2:
	; (3) 2-mod-4 store, the load back at once
	move.l	#$0BADF00D,$202(a0)
	move.l	$202(a0),d0
	cmpi.l	#$0BADF00D,d0
	beq.b	ok3
	moveq	#3,d7
	bsr.w	note
ok3:
	; (4) the frame shape: a cold "stack": two pushes, a 2-mod-4 store above them, two pops, the load
	lea	$220300,a2
	move.l	a2,a3
	move.l	#$11112222,-(a2)
	move.l	#$33334444,-(a2)
	move.l	#$C0FFEE00,2(a3)
	move.l	(a2)+,d1
	move.l	(a2)+,d2
	move.l	2(a3),d0
	cmpi.l	#$C0FFEE00,d0
	beq.b	ok4
	moveq	#4,d7
	bsr.w	note
ok4:
	; (5) as (1) on a warmed line
	move.l	$400(a0),d3
	move.l	#$55AA55AA,$402(a0)
	move.l	(a1),d1
	move.l	4(a1),d2
	move.l	$402(a0),d0
	cmpi.l	#$55AA55AA,d0
	beq.b	ok5
	moveq	#5,d7
	bsr.w	note
ok5:
	move.w	#0,$50F3DFF0
	tst.w	fails
	bne.b	bad
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang
bad:	move.w	#$BAD1,$50F3DFF2
	bra.b	hang
note:	addq.w	#1,fails		; a failed case: its number, then d0's halves
	move.w	d7,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	rts
fails:	dc.w	0
	even
data:	dc.l	$01010101,$02020202
irqh:	addq.l	#1,irqcnt
	rte
irqcnt:	dc.l	0

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts


