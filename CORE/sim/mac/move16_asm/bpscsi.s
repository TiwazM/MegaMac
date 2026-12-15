; bpscsi.s (bp, 2026-12-13): the REAL ROM's SCSI Manager on the island bench (tb_move16 +esp): the
; Quadra 800 ROM in the first MB, bpF's low memory (vectors, the trap table, SCSIGlobals $C0C ->
; $7550, TimeSCSIDB) as RAM 0..256 KB, this program at $200000, the bench's 53C96 + disk model on the
; SCSI page. The program does what the Apple HD SC driver's open does ($DEFA): SCSIGet, SCSISelect(0),
; SCSICmd (a READ(10) CDB), SCSIRead (a TIB: scInc 512 bytes, scStop), SCSIComplete - through the
; ROM's A-line dispatcher ($A815) - eight times for blocks 1..8, checks every result and the data
; (block n's longword k = {n, k}), then an INQUIRY the ROM's way. Markers: $BADn to $50F3DFF2 on a
; failure (the bench prints FAIL), $600D at the end. The MMU: pipe.s's tables, the ROM table grown to
; the MB, a table for this page at $200000; the I/O page tables cover $50F00000..$50F3FFFF.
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
	; ---- eight READ(10)s of blocks 1..8 the driver's way
	moveq	#1,d7
.blk:	move.l	d7,d6
	bsr.w	readblk
	tst.w	d0
	beq.w	.rd_ok
	move.w	d1,$50F3DFF6		; a SCSIDispatch step failed: d1 = which (1 Get, 2 Select, 3 Cmd, 5 Read, 4 Complete), d0 = its result
	move.w	d0,$50F3DFF6
	move.w	#$BAD1,$50F3DFF2
	bra.w	hang
.rd_ok:	lea	$210000,a0		; the data: longword k = {block, k}
	moveq	#0,d1
.chk:	move.l	d7,d0
	swap	d0
	move.w	d1,d0
	cmp.l	(a0)+,d0
	beq.b	.c1
	move.w	d7,$50F3DFF6		; the notes first (the marker ends the bench): block, index, the longword read, the longword expected
	move.w	d1,$50F3DFF6
	move.l	-4(a0),d0
	swap	d0
	move.w	d0,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	move.l	d7,d0
	swap	d0
	move.w	d1,d0
	swap	d0
	move.w	d0,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	move.w	#$BAD2,$50F3DFF2
	bra.w	hang
.c1:	addq.w	#1,d1
	cmpi.w	#128,d1
	bne.b	.chk
	addq.l	#1,d7
	cmpi.l	#9,d7
	bne.w	.blk
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

	; readblk: block d6 into $210000 through the ROM's SCSI Manager, the driver's executor shape
	; ($DEFA): SCSIGet (retried), SCSISelect(0), SCSICmd(10 bytes), SCSIRead(TIB), SCSIComplete.
	; d0 = 0 ok, else the failing step in d1 and its result in d0
readblk:
	lea	cdb(pc),a4
	move.b	#$28,(a4)
	clr.b	1(a4)
	move.l	d6,2(a4)		; the LBA (big-endian longword at cdb+2)
	clr.b	6(a4)
	clr.b	7(a4)
	move.b	#1,8(a4)
	clr.b	9(a4)
	lea	tib(pc),a3
	move.w	#1,(a3)			; scInc
	move.l	#$210000,2(a3)
	move.l	#512,6(a3)
	move.w	#7,10(a3)		; scStop
	moveq	#0,d5
.get:	subq.l	#2,a7
	move.w	#1,-(a7)
	dc.w	$a815			; SCSIGet
	move.w	(a7)+,d0
	beq.b	.sel
	addq.w	#1,d5
	cmpi.w	#4,d5
	ble.b	.get
	moveq	#1,d1
	bra.w	.fail
.sel:	subq.l	#2,a7
	move.w	#0,-(a7)		; target 0
	move.w	#2,-(a7)
	dc.w	$a815			; SCSISelect
	move.w	(a7)+,d0
	beq.b	.cmd
	moveq	#2,d1
	bra.w	.fail
.cmd:	subq.l	#2,a7
	move.l	a4,-(a7)
	move.w	#10,-(a7)
	move.w	#3,-(a7)
	dc.w	$a815			; SCSICmd
	move.w	(a7)+,d0
	beq.b	.read
	moveq	#3,d1
	bra.w	.fail
.read:	subq.l	#2,a7
	move.l	a3,-(a7)
	move.w	#5+3*BLIND,-(a7)	; SCSIRead (5) or SCSIRBlind (8: the ROM loop at $408D1F7C the ring shows)
	dc.w	$a815
	move.w	(a7)+,d6
	subq.l	#2,a7
	pea	stat(pc)
	pea	msg(pc)
	move.l	#$3c,-(a7)		; the timeout in ticks
	move.w	#4,-(a7)
	dc.w	$a815			; SCSIComplete
	move.w	(a7)+,d0
	beq.b	.done
	moveq	#4,d1
	bra.w	.fail
.done:	tst.w	d6
	beq.b	.ok
	move.w	d6,d0
	moveq	#5,d1
	bra.w	.fail
.ok:	tst.w	stat(pc)
	beq.b	.ok2
	move.w	stat(pc),d0
	moveq	#6,d1
	bra.b	.fail
.ok2:	moveq	#0,d0
	rts
.fail:	rts
irqh:	addq.l	#1,irqcnt
	move.w	#1,$50F3DFEE		; the bench drops the line
	rte
irqcnt:	dc.l	0
cdb:	ds.b	12
tib:	ds.b	16
stat:	dc.w	0
msg:	dc.w	0
