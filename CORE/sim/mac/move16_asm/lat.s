; lat.s = the L2 / SDRAM latency windows (MegaMac 2026-12-11, "L2 and SDRAM latency, round 1"):
; one L1 miss a turn, 2048 turns a window, so tb_move16's PERF line (N = 256 -> "a MOVE16" =
; c_cpu / 2048) reads as CPU clocks a turn. Run: run_lat.sh (tb_move16 +hex=move16_asm/lat.hex,
; the trace module tb_lat_trace.sv on a chosen window and clock range).
;   0 the baseline: the same loop shape with a load that hits the L1 (a fixed address)
;   1 a longword load that misses the L1 and hits the L2: 64 KB at stride 32 (2048 lines; the
;     L1's 16 KB / 4 ways cycle 16 lines through each set they use, round robin: every load misses)
;   2 a longword load from the SDRAM, strided: 1 MB at stride 512 (each L2 index holds one of
;     four lines, direct mapped: every load misses the L2; no next-line prefetch at that stride)
;   3 a longword load from the SDRAM, sequential: 32 KB at stride 16, first touch (the next-line
;     prefetch runs; the four pages were touched once before, for the ATC)
;   4 the code stream from the SDRAM: 32 KB of NOPs at $190000 (8 instructions a line), its lines
;     displaced from the L2 first (write-allocate had fetched them when the program wrote the block)
;   5 the same code again: the L1 (16 KB) cycled it out, the L2 (256 KB) holds it
;   6 MOVE16 with a strided SDRAM source (window 2's megabyte) and a sequential destination
;   7 MOVE16 with an L2-hit source (window 1's 64 KB)
;   8 MOVE16 sequential, source and destination first touch (tb_move16's RAM-RAM cold pass)
; The machine as pipe4c.s sets it up (MMU on, 8 KB pages, RAM copyback, the ROM write-through,
; the I/O serialized), but 2 MB of RAM mapped ($000000-$1FFFFF, page tables at $1F0000) and
; the loops run from RAM at $9D00. vasmm68k_mot -Fbin -m68040 -no-opt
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
	lea	$1F0000,a0		; root
	move.l	#$1F020A,(a0)		; 0: $00000000 -> pointer table A
	move.l	#$1F040A,128(a0)	; 32: $40000000 -> pointer table B
	move.l	#$1F060A,160(a0)	; 40: $50000000 -> pointer table C
	lea	$1F0200,a0		; pointer A: 8 x 256 KB -> 8 page tables at $1F0800
	move.l	#$1F080A,d1
	moveq	#7,d2
.pa:	move.l	d1,(a0)+
	add.l	#$80,d1
	dbra	d2,.pa
	lea	$1F0400,a0		; pointer B
	move.l	#$1F0A0A,128(a0)	; 32: $40800000-$4083FFFF -> page table
	lea	$1F0600,a0		; pointer C
	move.l	#$1F0C0A,240(a0)	; 60: $50F00000-$50F3FFFF -> page table
	lea	$1F0800,a0		; RAM: 256 pages of 8 KB, CM=01 copyback
	move.l	#$00000039,d0
	moveq	#7,d2
.pt:	bsr	ptab
	dbra	d2,.pt
	lea	$1F0A00,a0		; ROM: write-through cacheable
	move.l	#$40800019,d0
	bsr	ptab
	lea	$1F0C00,a0		; I/O: serialized noncacheable
	move.l	#$50F00059,d0
	bsr	ptab
	move.l	#$1F0000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	; the loops to RAM at $9D00
	lea	code(pc),a0
	lea	$9D00,a1
	move.l	#255,d1
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	; window 4's code: 8192 longwords of NOP NOP at $190000, then an RTS
	lea	$190000,a0
	move.l	#8191,d1
.nop:	move.l	#$4E714E71,(a0)+
	dbra	d1,.nop
	move.w	#$4E75,(a0)
	cpusha	bc			; code written = pushed to memory, both caches clean
	; the pages of windows 3, 4 and 8 touched once (the data ATC; the instruction ATC walks
	; its four pages inside window 4)
	lea	$180000,a0
	bsr	touch
	lea	$190000,a0
	bsr	touch
	lea	$1B0000,a0
	bsr	touch
	; the warm-ups: window 1's 64 KB into the L2, window 2's megabyte through it (its ATC pages)
	lea	$40000,a0
	jsr	$9D00+(w1-code)
	lea	$80000,a0
	jsr	$9D00+(w2-code)
	; 0: the baseline
	lea	$40000,a0
	lea	$3E000,a3
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w0-code)
	move.w	#0,$50F3DFF0
	; 1: the L2 hit
	lea	$40000,a0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w1-code)
	move.w	#0,$50F3DFF0
	; 2: the SDRAM, strided
	lea	$80000,a0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w2-code)
	move.w	#0,$50F3DFF0
	; 3: the SDRAM, sequential
	lea	$180000,a0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w3-code)
	move.w	#0,$50F3DFF0
	; 4: the code from the SDRAM - its lines left the L2 first: the program WROTE them, and
	; write-allocate (walloc) fetched each line through the L2; a load pass over $50000-$57FFF
	; (the same L2 indices, addr[17:4]) displaces them
	lea	$50000,a0
	jsr	$9D00+(w3-code)
	move.w	#1,$50F3DFF0
	jsr	$190000
	move.w	#0,$50F3DFF0
	; 5: the code from the L2
	move.w	#1,$50F3DFF0
	jsr	$190000
	move.w	#0,$50F3DFF0
	; 6: MOVE16, the strided SDRAM source
	lea	$80000,a4
	lea	$1A0000,a5
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w6-code)
	move.w	#0,$50F3DFF0
	; 7: MOVE16, the L2 source (window 1's lines; window 2 displaced 128 of them - re-warmed)
	lea	$40000,a0
	jsr	$9D00+(w1-code)
	lea	$40000,a4
	lea	$1A0000,a5
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w7-code)
	move.w	#0,$50F3DFF0
	; 8: MOVE16 sequential, first touch
	lea	$1B0000,a4
	lea	$1A0000,a5
	move.w	#1,$50F3DFF0
	jsr	$9D00+(w8-code)
	move.w	#0,$50F3DFF0
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

	org	$800		; tb_move16 writes SRC/DST/N/PASSES here at reset: nothing else may sit at $800-$80F
params:	dc.l	$00020000
	dc.l	$00030000
	dc.l	256
	dc.l	1

	org	$810
ptab:	moveq	#31,d1			; 32 pages of 8 KB from d0 at (a0)
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
touch:	move.l	(a0),d0			; one longword of each of four pages
	move.l	$2000(a0),d0
	move.l	$4000(a0),d0
	move.l	$6000(a0),d0
	rts

code:
	; 0: the baseline - the loop shape of 1..3 with a load that hits (a3 fixed)
w0:	move.w	#2047,d7
.l:	move.l	(a3),d0
	lea	32(a0),a0
	dbra	d7,.l
	rts
	; 1: a load a line, stride 32 (64 KB)
w1:	move.w	#2047,d7
.l:	move.l	(a0),d0
	lea	32(a0),a0
	dbra	d7,.l
	rts
	; 2: a load a line, stride 512 (1 MB)
w2:	move.w	#2047,d7
.l:	move.l	(a0),d0
	lea	512(a0),a0
	dbra	d7,.l
	rts
	; 3: a load a line, sequential (32 KB)
w3:	move.w	#2047,d7
.l:	move.l	(a0),d0
	lea	16(a0),a0
	dbra	d7,.l
	rts
	; 6: MOVE16 from a strided source
w6:	move.w	#2047,d7
.l:	move16	(a4)+,(a5)+		; (the 68040 has no (Ax),(Ay)+ form: the post-increment + 496)
	lea	496(a4),a4
	dbra	d7,.l
	rts
	; 7: MOVE16 from the L2's lines
w7:	move.w	#2047,d7
.l:	move16	(a4)+,(a5)+
	lea	16(a4),a4
	dbra	d7,.l
	rts
	; 8: MOVE16 sequential
w8:	move.w	#2047,d7
.l:	move16	(a4)+,(a5)+
	dbra	d7,.l
	rts
