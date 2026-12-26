; MegaMac (2026-12-26, Mac OS VM + Photoshop halt): the shape of the halt on the island, with 4 KB
; pages (TC $8000, as Apple's VM runs them; the other programs use 8 KB). The ROM's region routine
; ($4083D250) on a stack whose pages are mapped: link, movem, the saved SP, five buffers of $7530
; bytes carved from the stack, a word written into each buffer's start - the third buffer's page is
; NOT resident (the frame's page, 150 KB below the entry stack, IS). Expected: ONE access fault (vector 2) whose frame goes onto the stack page (resident,
; just written), FA = the third buffer's address; the handler reports PASS. A halt = no report (tmo).
; VARIANT=2: the second buffer's page is not resident either (two faulting stores back to back).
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
	; root table at $100000: la[31:25] -> pointer tables (128 entries of la[24:18] each)
	lea	$100000,a0
	move.l	#$10020A,(a0)		; 0: logical 00000000..01FFFFFF
	move.l	#$10100A,12(a0)		; 3: logical 06000000..07FFFFFF (the test region)
	move.l	#$10040A,128(a0)	; $20: 40000000.. (the ROM)
	move.l	#$10060A,160(a0)	; $28: 50000000.. (the I/O)
	lea	$100200,a0
	move.l	#$10080A,(a0)		; 00000000..0003FFFF -> page table $100800
	lea	$100400,a0
	move.l	#$100A0A,128(a0)	; 40800000..4083FFFF -> $100A00
	lea	$100600,a0
	move.l	#$100C0A,240(a0)	; 50F00000..50F3FFFF -> $100C00
	lea	$101000,a0
	move.l	#$10120A,500(a0)	; 07F40000..07F7FFFF (la[24:18] = $7D) -> $101200
	lea	$100800,a0		; 64 identity pages of 4 KB, copyback
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0
	bsr	ptab
	lea	$101200,a0		; the test region: every page invalid (VM's not-present marker $20)
	moveq	#63,d1
.inv:	move.l	#$00000020,(a0)+
	dbra	d1,.inv
	lea	$101200,a0
	move.l	#$00030039,$EC(a0)	; 07F7B000 (index $3B) -> physical $30000: the stack page
	move.l	#$00031039,$CC(a0)	; 07F73000 (index $33) -> $31000: buffer 1
	ifnd	VARIANT
	move.l	#$00032039,$B0(a0)	; 07F6C000 (index $2C) -> $32000: buffer 2
	endif
	; (index $25 = 07F65000, buffer 3, stays invalid)
	move.l	#$00033039,$58(a0)	; 07F56000 (index $16): where a7 stands after the five suba.w - the frame's page
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$8000,d0		; 4 KB pages
	movec	d0,tc
	move.l	#$3E000,sp
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	lea	stkspace(pc),a0
	move.l	a0,$594			; the StackSpace vector
	cpusha	dc
	move.w	#1,$50F3DFF0
	; the ROM's shape, on the stack at logical 07F7B2D0
	move.l	#$07F7B2D0,a7
	link.w	a6,#-$56
	movem.l	d3-d7/a2-a4,-(a7)
	move.l	a7,-$56(a6)
	lea	-$4e(a6),a2
	movea.l	$594.w,a0
	jsr	(a0)
	subi.l	#$640,d0
	cmpi.l	#$c8,d0
	bge.b	.big
	move.w	#$28,d0
	bra.b	.carve
.big:	divs.w	#$5,d0
	bvc.b	.carve
	move.w	#$7530,d0
.carve:	bclr	#0,d0
	suba.w	d0,a7
	move.l	a7,-$4(a6)
	suba.w	d0,a7
	move.l	a7,-$8(a6)
	suba.w	d0,a7
	move.l	a7,-$c(a6)
	suba.w	d0,a7
	move.l	a7,-$10(a6)
	suba.w	d0,a7
	move.l	a7,-$14(a6)
	movea.l	-$4(a6),a0
	move.l	a0,d4
	move.w	#$7fff,d0
	move.w	d0,(a0)			; buffer 1 (resident)
	movea.l	-$8(a6),a0
	move.l	a0,d5
	move.w	d0,(a0)			; buffer 2 (resident; VARIANT=2: not)
	movea.l	-$c(a6),a0
	move.l	a0,d6
	move.w	d0,(a0)			; buffer 3: NOT resident -> the access fault
	movea.l	-$10(a6),a0
	move.l	a0,d7
	move.w	#$BAD0,$50F3DFF2	; no fault at all
stop:	bra	stop

stkspace:
	move.l	a7,d0			; StackSpace: a7 - ApplLimit, with ApplLimit far below
	sub.l	#$07CA74B4,d0
	rts

; the access-fault handler: the frame's FA and SSW, the expected FA
fault8:	move.l	$14(sp),d0
	move.l	d0,$50F3DFF8
	moveq	#0,d1
	move.w	$A(sp),d1
	swap	d1
	move.w	6(sp),d1		; format/vector word
	move.l	d1,$50F3DFFC
	ifd	VARIANT
	cmp.l	d5,d0			; buffer 2's word
	else
	cmp.l	d6,d0			; buffer 3's word
	endif
	bne.b	.bad
	move.w	#$600D,$50F3DFF2
	bra	stop
.bad:	move.w	#$BAD1,$50F3DFF2
	bra	stop
faultC:	move.l	2(sp),$50F3DFF8
	move.w	#$FA0C,$50F3DFF2
	bra	stop
fault10: move.l	2(sp),$50F3DFF8
	move.w	#$FA10,$50F3DFF2
	bra	stop

ptab:	moveq	#63,d1
.pt:	move.l	d0,(a0)+
	add.l	#$1000,d0
	dbra	d1,.pt
	rts
