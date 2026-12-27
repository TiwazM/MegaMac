 ; MegaMac (2026-12-27, icoh): the coherent instruction cache on the island - code written by
; stores, by MOVE16 and by DMA into lines the instruction bank holds, executed after the 68040's
; maintenance (cpusha bc, cinva ic, cinvl ic: under ICOH none of them drops a line, and the
; cinva/cinvl-only variants leave the code DIRTY in the data cache, which a real 040's fetch
; would read stale from memory - the island pushes it first); fresh lines; the instruction
; cache disabled; a burst of stores into eight cached stubs; and cpusha dc still pushing (raw
; memory read by the bench). No variant omits the maintenance: a posted store can still sit in
; the bus unit's FIFO when the jump's fetch hits the instruction bank - the case CINV is for.
; The machine setup of auxbf.s (copyback pages, $3C000 write-through, $38000 non-cacheable).
; Runs on tb_dmastress (+nodma +noirq, and under the storm); reports $BAD1 with d0/d2 = got/k.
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
	move.l	#$0003C019,$100878	; page $3C000-$3DFFF: cacheable write-through
	move.l	#$00038079,$100870	; page $38000-$39FFF: non-cacheable (every access on the bus)
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	move.l	#$3E000,sp
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	lea	fault2C(pc),a0
	move.l	a0,$2C
	cpusha	bc
	move.w	#1,$50F3DFF0
	moveq	#0,d7
	moveq	#0,d4			; directed DMA requests made

	; every stub starts as "moveq #0,d0 / rts" and is executed once (into the instruction bank)
	lea	$3A000,a0
	bsr	stub0			; B1 (copyback)
	lea	$3A200,a0
	bsr	stub0			; B4 (the MOVE16 destination)
	lea	$3A600,a0
	bsr	stub0			; B7 (the DMA destination)
	lea	$3A700,a0
	bsr	stub0			; B8 (the I-cache-off case)
	lea	$3C100,a0
	bsr	stub0			; B6 (write-through)
	lea	$3A800,a0
	moveq	#7,d1
.s8:	bsr	stub0			; the burst's eight stubs, 64 bytes apart
	lea	64(a0),a0
	dbra	d1,.s8

	; 1: store, cpusha bc, call
	bsr	next
	lea	$3A000,a0
	moveq	#1,d2
.t1:	bsr	mkstub
	move.l	d3,(a0)
	cpusha	bc
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t1

	; 2: store, cinva ic, call
	bsr	next
	moveq	#1,d2
.t2:	bsr	mkstub
	move.l	d3,(a0)
	cinva	ic
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t2

	; 3: store, cinvl ic of the line, call
	bsr	next
	moveq	#1,d2
.t3:	bsr	mkstub
	move.l	d3,(a0)
	cinvl	ic,(a0)
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t3

	; 4: the line dirty first (a store beside the code), then the code store, cpusha bc, the call
	bsr	next
	moveq	#1,d2
.t4:	move.l	d2,8(a0)
	bsr	mkstub
	move.l	d3,(a0)
	cpusha	bc
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t4

	; 5: the code line written by MOVE16 (the source line built by stores); cpusha bc every
	;    other turn, cinva ic (the line stays dirty in the data cache) on the others
	bsr	next
	moveq	#1,d2
.t5:	bsr	mkstub
	lea	$3A100,a1
	move.l	d3,(a1)
	move.l	#$4E714E71,4(a1)
	move.l	#$4E714E71,8(a1)
	move.l	#$4E714E71,12(a1)
	lea	$3A200,a2
	move16	(a1)+,(a2)+
	btst	#0,d2
	beq	.t5n
	cpusha	bc
	bra	.t5j
.t5n:	cinva	ic
.t5j:	jsr	$3A200
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t5

	; 6: fresh lines never executed: the code store leaves a dirty data line, cinva ic, the fetch
	bsr	next
	lea	$3A300,a0
	moveq	#1,d2
.t6:	bsr	mkstub
	move.l	d3,(a0)
	cinva	ic
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	lea	16(a0),a0
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t6

	; 7: a write-through page: the store goes to memory, cinva ic, the instruction line must be gone
	bsr	next
	lea	$3C100,a0
	moveq	#1,d2
.t7:	bsr	mkstub
	move.l	d3,(a0)
	cinva	ic
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t7

	; 8: the code written by DMA (the bench: marker 13); every other turn the data line is dirty
	;    first (the handshake pushes it); cinva ic after the DMA (the driver's pattern), every other
	;    turn cpusha bc instead
	bsr	next
	lea	$3A600,a0
	moveq	#1,d2
.t8:	btst	#0,d2
	beq	.t8c
	move.l	d2,8(a0)
.t8c:	bsr	mkstub
	move.l	a0,$50F3DFE8
	move.l	d3,$50F3DFE4
	bsr	dmareq
	btst	#1,d2
	beq	.t8n
	cpusha	bc
	bra	.t8j
.t8n:	cinva	ic
.t8j:	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t8

	; 9: the instruction cache DISABLED: the bypassing fetch must see the dirty data line's code
	;    (cpusha dc every other turn, else the island's push before the bypassing read); then
	;    enabled again, cinva ic, a new stub
	bsr	next
	lea	$3A700,a0
	moveq	#1,d2
.t9:	move.l	#$80000000,d0
	movec	d0,cacr
	bsr	mkstub
	move.l	d3,(a0)
	btst	#0,d2
	beq	.t9n
	cpusha	dc
.t9n:	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	move.l	#$80008000,d0
	movec	d0,cacr
	addq.w	#1,d2
	bsr	mkstub
	move.l	d3,(a0)
	cinva	ic
	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#33,d2
	bne	.t9

	; 10: a burst of eight stores into eight cached stubs, one cpusha bc, then the eight calls
	bsr	next
	moveq	#0,d5			; the round
.t10:	lea	$3A800,a0
	move.w	d5,d2
	add.w	#40,d2
	bsr	mkstub			; d3 = stub(40 + round): each stub returns 40 + round + i
	move.l	d3,d6
	move.l	d6,(a0)
	add.l	#$10000,d6
	move.l	d6,64(a0)
	add.l	#$10000,d6
	move.l	d6,128(a0)
	add.l	#$10000,d6
	move.l	d6,192(a0)
	add.l	#$10000,d6
	move.l	d6,256(a0)
	add.l	#$10000,d6
	move.l	d6,320(a0)
	add.l	#$10000,d6
	move.l	d6,384(a0)
	add.l	#$10000,d6
	move.l	d6,448(a0)
	cpusha	bc
	moveq	#7,d1
.t10c:	jsr	(a0)
	cmp.l	d2,d0
	bne	fail
	addq.w	#1,d2
	lea	64(a0),a0
	dbra	d1,.t10c
	addq.w	#1,d5
	cmp.w	#8,d5
	bne	.t10

	; 11: cpusha dc pushes: the stored longword is in memory after it (the bench reads it raw)
	bsr	next
	lea	$3A900,a0
	moveq	#1,d2
.t11:	move.l	d2,d3
	add.l	#$C0DE0000,d3
	move.l	d3,(a0)
	cpusha	dc
	move.l	a0,$50F3DFE8
	move.w	#14,$50F3DFF0
	addq.w	#1,d4
.t11w:	move.w	$50F3DFF4,d0
	cmp.w	d4,d0
	bne	.t11w
	move.w	d7,$50F3DFF0
	move.l	$50F3DFE4,d0
	cmp.l	d3,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#17,d2
	bne	.t11

	move.w	#$600D,$50F3DFF2
stop:	bra	stop

; the stub "moveq #k,d0 / rts" for k = d2 in d3
mkstub:	move.w	d2,d3
	or.w	#$7000,d3
	swap	d3
	move.w	#$4E75,d3
	rts
; "moveq #0,d0 / rts" at (a0), executed once
stub0:	move.l	#$70004E75,(a0)
	cpusha	bc
	jsr	(a0)
	rts
; the next test's marker
next:	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	rts
; a directed DMA write (the address and data registers are set): marker 13, wait for the mailbox
dmareq:	move.w	#13,$50F3DFF0
	addq.w	#1,d4
.w:	move.w	$50F3DFF4,d0
	cmp.w	d4,d0
	bne	.w
	move.w	d7,$50F3DFF0
	rts

fail:	move.l	d2,$50F3DFFC		; (the bench's second report block overwrites the first: d0 last)
	move.l	d0,$50F3DFF8
	move.w	#$BAD1,$50F3DFF2
	bra	stop

fault8:	move.l	2(sp),$50F3DFF8
	move.l	8(sp),$50F3DFFC
	move.w	#$FA08,$50F3DFF2
	bra	stop
faultC:	move.l	2(sp),$50F3DFF8
	move.w	#$FA0C,$50F3DFF2
	bra	stop
fault10: move.l	2(sp),$50F3DFF8
	move.w	#$FA10,$50F3DFF2
	bra	stop
fault2C: move.l	2(sp),$50F3DFF8
	move.w	#$FA2C,$50F3DFF2
	bra	stop

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
