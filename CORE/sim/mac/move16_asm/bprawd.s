; bprawd.s (2026-12-16): bpraw's cases on tb_dmastress (the island bench WITH a RAM on the Macintosh bus, where a
; misaligned store miss's drain - the 16-bit adapter's sub-cycles - lands; tb_move16 has no such RAM and drops them).
; Cold lines at $38000..: (1) a 2-mod-4 longword store, two loads, the load back; (2) aligned; (3) no loads between;
; (4) the exception-frame shape (two pushes, the store above them, two pops, the load); (5) a warmed line.
; Run: vvp work/<dir>/tb_dmastress.vvp +hex=move16_asm/bprawd.hex +nodma +noirq
; vasmm68k_mot -Fbin -m68040 -no-opt
	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	ifnd	MMUOFF
MMUOFF	equ	0
	endif
	ifnd	MIRROR
MIRROR	equ	0
	endif
PORT	equ	$50F3DFF4+$40000*MIRROR	; the FIFO port: in the status registers' page, or in the page with bit 18 set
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
	move.l	#$10160A,244(a0)		; + $50F40000..$50F7FFFF (the mirror page)
	lea	$100800,a0
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0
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
	cpusha	bc
	move.w	#1,$50F3DFF0		; the trace window
	lea	$38000,a0		; cold lines, 256 bytes apart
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
	lea	$38300,a2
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

	dc.w	0

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
