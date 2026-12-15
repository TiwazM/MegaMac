; bpdrv3.s (2026-12-16): bpdrv.s's sequence THREE times in a row - the board runs the driver after a second of ROM code
; with the predictor's table trained, the bench on a cold table; passes 2 and 3 run it warm (the driver's own branches).
; Verdict per pass: DrvQHdr.qTail changed (a drive queued); the unit-table entry is zeroed before each pass.
; (from bpdrv.s (2026-12-16): the Quadra ROM's SCSI driver load, install and open on the island bench, as the ROM does
; it at boot - tb_move16 +esp +image=move16_asm/disk_lo.hex +low=<the stuck rst Mac's low memory dump>: the ROM at
; $40800000, the dump as RAM 0..1 MB (the ROM-time system heap, the unit table, the trap table), the 53C96 model
; serving disk.img's real blocks 0..127. The program zeroes unit 32 of the unit table (the dump has the driver
; installed - the install must take its fresh path), calls the ROM's loader $40807224 with D5 = SCSI ID 0 and D3 =
; $00010000 (driver type 1 in the high word, as its caller $408071F0 passes it): block 0, the map, the 19-block
; driver read, the checksum, _NewPtr,SYS, `jsr (a3)` = the driver's install; then _Open's the driver by name
; (".ASYC00" = the DRVR header at +$1E of the image) through the Device Manager, which runs the driver's open =
; its partition walk; the verdict is the drive queue DrvQHdr.qHead ($308): a drive queued = $600D, else $BAD3.
; $BAD1 = the loader failed (d0 in the notes), $BAD2 = _Open failed (d0 in the notes). Run with the not-taken
; guess on (tb_esp2_1) and off (tb_esp2_0): the board's rst (guess on) opens the driver but queues no drive.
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
	lea	$100200,a0		; RAM pointers: 0..3 -> the first MB (the dump), 8 -> this page's 256 KB at $200000
	move.l	#$10080A,(a0)
	move.l	#$10180A,4(a0)
	move.l	#$101A0A,8(a0)
	move.l	#$101C0A,12(a0)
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
	lea	$101800,a0
	move.l	#$00040039,d0		; RAM 256 KB..1 MB copyback (the ROM-time system heap)
	bsr	ptab
	lea	$101A00,a0
	move.l	#$00080039,d0
	bsr	ptab
	lea	$101C00,a0
	move.l	#$000C0039,d0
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

	clr.w	pass
again:	move.l	$30C,qtail
	lea	$308.w,a0		; DrvQHdr (qFlags, qHead, qTail) as the pass finds it: restored at the pass's end, so that
	lea	dqh(pc),a1		; the next pass's driver finds no drive of its own refnum in the queue (pass 2 queued none
	move.l	(a0)+,(a1)+		; while pass 1's drive sat there, guess on and off alike)
	move.l	(a0)+,(a1)+
	move.w	(a0),(a1)
	; ---- the unit table: forget the driver the dump has installed as unit 32 (SCSI ID 0)
	movea.l	$11C,a0
	clr.l	128(a0)
	cpusha	bc
	; ---- the ROM's loader: block 0, the map, the driver read, the checksum, _NewPtr, jsr (a3) = the install
	move.l	#$00010000,d3
	moveq	#0,d5
	jsr	$40807224
	tst.w	d0
	bne.w	bad1
	move.w	#$0001,$50F3DFF6	; note: the loader returned 0
	; ---- the Device Manager's open of the installed driver by its name
	lea	pb(pc),a0
	lea	dname(pc),a1
	move.l	a1,18(a0)		; ioNamePtr
	clr.l	12(a0)			; ioCompletion
	clr.w	24(a0)			; ioRefNum
	clr.b	27(a0)			; ioPermssn
	dc.w	$A000			; _Open
	tst.w	d0
	bne.w	bad2
	move.w	24(a0),$50F3DFF6	; note: the refnum
	movea.l	$11C,a1			; note: the installed driver's dCtlFlags (the board: $4F24 on a good
	movea.l	128(a1),a1		; boot, $6F24 = dNeedTime left on on a failed one) and DrvQHdr.qHead's high word
	movea.l	(a1),a1
	move.w	4(a1),$50F3DFF6
	move.l	$308,d0
	swap	d0
	move.w	d0,$50F3DFF6
	move.l	$30C,d0			; DrvQHdr.qTail: a new element behind the pass's start?
	cmp.l	qtail,d0
	beq.w	bad3
	move.w	pass,$50F3DFF6		; note: the pass done
	lea	dqh(pc),a0		; the drive queue as the pass found it
	lea	$308.w,a1
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.w	(a0),(a1)
	addq.w	#1,pass
	cmpi.w	#3,pass
	bne.w	again
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang
bad1:	move.w	d0,$50F3DFF6
	move.w	#$BAD1,$50F3DFF2
	bra.b	hang
bad2:	move.w	d0,$50F3DFF6
	move.w	#$BAD2,$50F3DFF2
	bra.b	hang
bad3:	move.w	#$BAD3,$50F3DFF2
	bra.b	hang
pass:	dc.w	0
qtail:	dc.l	0
dqh:	dc.w	0,0,0,0,0
irqh:	addq.l	#1,irqcnt
	move.w	#0,$50F3DFEE		; the bench's interrupt acknowledge (it holds the level until this)
	rte
irqcnt:	dc.l	0
dname:	dc.b	7,".ASYC00"
	even
pb:	ds.b	64

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts


