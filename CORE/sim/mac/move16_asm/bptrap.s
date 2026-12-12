; bptrap.s (bp, 2026-12-12): the Mac ROM's trap dispatcher shapes under the branch direction
; predictor. M9-bpA-R6 (the not-taken guess OFF) boots, bp/bpF (the guess ON) fail in the disk
; driver's open, whose SCSI calls go through the ROM's A-line dispatcher ($408099B0): a Toolbox
; trap rewrites its exception frame with the routine's address and the return address and leaves
; by RTS (not RTE), an OS trap saves registers, `jsr ([$400,d2.w*4])`, restores, `tst.w d0; addq.w
; #4,a7; rts`; the SCSI Manager itself dispatches `jsr ([$1dc,a4])`, polls with dbne loops and
; returns results on the stack (`move.w #sel,-(a7); dc.w $a815; tst.w (a7)+; beq.b`). This program
; rebuilds those shapes in RAM (VBR -> a table at $30000, the Toolbox table at $30400, the OS table
; at $30800, the "SCSI globals" at $30C00) and drives them from callers with conditional branches
; before and after every trap, in both outcomes (a pattern register decides), on an aligned and
; on a 2-mod-4 stack; every routine counts its calls and returns a known value, the callers sum
; the results. A wrong sum or count writes $BADn to $50F3DFF2 (tb_move16 prints FAIL), $600D = PASS.
;   1 Toolbox traps ($A815-like) with a selector on the stack, bne/beq around them     (BAD1/BAD2)
;   2 OS traps ($A0xx) with the register-saving dispatcher and tst.w d0 result         (BAD3/BAD4)
;   3 the SCSI-Manager shape: selector dispatch through a memory-indirect jsr, a dbne poll
;     loop on a RAM "status" written by the routine, bne to the retry path            (BAD5/BAD6)
;   4 the driver's glue shape: a jsr through a low-memory vector into code that pops
;     its return address (addq.w #4,a7), jsr abs.l, tst.w d0 / beq.b, jmp abs.l       (BAD7/BAD8)
;   5 rtd #4 returns and bra tables (jmp (pc,d0.w)) between branches                   (BAD9/BADA)
; vasmm68k_mot -Fbin -m68040 -no-opt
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
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	; the test code to RAM at $9D00
	lea	code(pc),a0
	lea	$9D00,a1
	move.l	#1023,d1			; 4 KB
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc
	; the vector table at $30000 (VBR), every vector -> bad, 10/11 -> the dispatchers
	lea	$30000,a0
	move.l	#255,d1
.vt:	move.l	#$9D00+(badvec-code),(a0)+
	dbra	d1,.vt
	move.l	#$9D00+(aline-code),$30028
	move.l	#$9D00+(aline-code),$3002C
	; the Toolbox table at $30400: 16 routines; the OS table at $30800: 16 routines
	lea	$30400,a0
	move.l	#$9D00+(tb0-code),(a0)+
	move.l	#$9D00+(tb1-code),(a0)+
	move.l	#$9D00+(tb2-code),(a0)+
	move.l	#$9D00+(tb3-code),(a0)+
	lea	$30800,a0
	move.l	#$9D00+(os0-code),(a0)+
	move.l	#$9D00+(os1-code),(a0)+
	move.l	#$9D00+(os2-code),(a0)+
	move.l	#$9D00+(os3-code),(a0)+
	; the "SCSI globals" at $30C00: +$1DC the selector vector, +$200 the status byte; the "$770" hook vector at $30F00
	move.l	#$9D00+(selrt-code),$30DDC
	move.l	#$9D00+(glue-code),$30F00	; the "$770" hook -> the glue
	lea	$31000,a0			; the counters (16 longwords)
	moveq	#15,d1
.cl:	clr.l	(a0)+
	dbra	d1,.cl
	cpusha	bc
	move.l	#$30000,d0
	movec	d0,vbr
	; two rounds: the stack aligned, then at 2 mod 4
	jsr	$9D00
	subq.l	#2,a7
	jsr	$9D00
	addq.l	#2,a7
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

	org	$800		; tb_move16 writes SRC/DST/N/PASSES here at reset: nothing else may sit at $800-$80F
params:	dc.l	$00020000
	dc.l	$00030000
	dc.l	1
	dc.l	1

	org	$810
ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

code:	move.w	#1,$50F3DFF6		; (notes for the bench: the section about to run)
	bsr.w	sect1
	move.w	#2,$50F3DFF6
	bsr.w	sect2
	move.w	#3,$50F3DFF6
	bsr.w	sect3
	move.w	#4,$50F3DFF6
	bsr.w	sect4
	move.w	#5,$50F3DFF6
	bsr.w	sect5
	move.w	#6,$50F3DFF6
	rts

badvec:	move.w	6(a7),$50F3DFF6		; the frame's format/vector word (the bench prints it)
	move.l	2(a7),d0
	move.w	d0,$50F3DFF6		; the stacked PC's low word
	move.w	8(a7),$50F3DFF6		; format 7: the effective address (high, low), the SSW, the fault address (high, low)
	move.w	10(a7),$50F3DFF6
	move.w	12(a7),$50F3DFF6
	move.w	20(a7),$50F3DFF6
	move.w	22(a7),$50F3DFF6
	move.l	a7,d0
	move.w	d0,$50F3DFF6		; the supervisor stack pointer's low word
	move.w	#$BADF,$50F3DFF2
.h:	bra.b	.h

	; ---- the ROM's A-line dispatcher ($408099B0), tables at $30400 / $30800
aline:	move.l	a2,-(a7)
	move.l	d2,-(a7)
	movea.l	$a(a7),a2
	move.w	(a2)+,d2
	cmpi.w	#$a800,d2
	bcs.b	.os
	subi.w	#$a800,d2
	lea	$30400,a1
	move.l	(a1,d2.w*4),$8(a7)
	move.l	a2,$c(a7)
	move.l	(a7)+,d2
	movea.l	(a7)+,a2
	rts
.os:	move.l	d1,-(a7)
	move.l	a1,-(a7)
	move.w	d2,d1
	move.l	a2,$14(a7)
	andi.w	#$f,d2
	move.l	a0,-(a7)
	lea	$30800,a1
	jsr	([a1,d2.w*4])
	movea.l	(a7)+,a0
	movea.l	(a7)+,a1
	move.l	(a7)+,d1
	move.l	(a7)+,d2
	movea.l	(a7)+,a2
	tst.w	d0
	addq.w	#$4,a7
	rts

	; ---- Toolbox routines: selector on the stack (like _SCSIDispatch), result replaces it
tb0:	move.w	4(a7),d0		; selector
	addq.l	#1,$31000
	add.w	#$1111,d0
	move.w	d0,4(a7)
	rts
tb1:	addq.l	#1,$31004
	move.w	#$0000,4(a7)		; "no error"
	rts
tb2:	addq.l	#1,$31008
	move.w	#$fffe,4(a7)		; "error -2"
	rts
tb3:	move.w	4(a7),d0
	addq.l	#1,$3100C
	lsl.w	#2,d0
	move.w	d0,4(a7)
	rts
	; ---- OS routines: a0 = parameter block, d0 = result
os0:	addq.l	#1,$31010
	moveq	#0,d0
	rts
os1:	addq.l	#1,$31014
	moveq	#-1,d0
	rts
os2:	addq.l	#1,$31018
	move.l	(a0),d0
	addq.l	#7,d0
	move.l	d0,(a0)
	moveq	#0,d0
	rts
os3:	addq.l	#1,$3101C
	move.w	#5,d0
	rts

	; ---- 1: Toolbox traps with branches around them, both outcomes by the pattern in d4
sect1:	move.l	#256,d7
	move.l	#$9E3779B9,d4
	moveq	#0,d6
.l:	rol.l	#1,d4
	bcs.b	.a			; data-dependent, both ways
	move.w	#5,-(a7)
	dc.w	$a800			; tb0: 5 + $1111
	move.w	(a7)+,d0
	ext.l	d0
	add.l	d0,d6
	bra.b	.b
.a:	move.w	#9,-(a7)
	dc.w	$a803			; tb3: 9 << 2
	move.w	(a7)+,d0
	ext.l	d0
	add.l	d0,d6
.b:	move.w	#1,-(a7)
	dc.w	$a801			; tb1: 0 = ok
	tst.w	(a7)+
	beq.b	.ok			; taken every time (the SCSIGet shape)
	addq.l	#1,$31020		; never
.ok:	move.w	#1,-(a7)
	dc.w	$a802			; tb2: -2
	tst.w	(a7)+
	beq.b	.c			; never taken
	addq.l	#1,d6			; always
.c:	subq.l	#1,d7
	bne.b	.l
	; the pattern $9E3779B9 rotated 256 times: 20 ones in 32 bits -> 160 taken (tb3: 36), 96 not (tb0: $1116)
	cmp.l	#160*36+96*$1116+256,d6
	beq.b	.ok1
	move.w	#$BAD1,$50F3DFF2
	bra.w	hang
.ok1:	cmpi.l	#96,$31000
	bne.b	.bad2
	cmpi.l	#256,$31004
	bne.b	.bad2
	cmpi.l	#256,$31008
	bne.b	.bad2
	cmpi.l	#160,$3100C
	bne.b	.bad2
	tst.l	$31020
	beq.b	.ok2
.bad2:	move.w	#$BAD2,$50F3DFF2
	bra.w	hang
.ok2:	lea	$31000,a0
	moveq	#15,d1
.cl:	clr.l	(a0)+
	dbra	d1,.cl
	rts

	; ---- 2: OS traps: the dispatcher's tst.w d0 / rts, branches on the result
sect2:	move.l	#256,d7
	move.l	#$9E3779B9,d4
	moveq	#0,d6
	lea	$31040,a0		; the parameter block
	clr.l	(a0)
.l:	rol.l	#1,d4
	bcc.b	.a
	dc.w	$a001			; os1: -1
	bmi.b	.m			; always (N from tst.w d0)
	addq.l	#1,$31020		; never
.m:	addq.l	#1,d6
	bra.b	.b
.a:	dc.w	$a002			; os2: (a0) += 7, d0 = 0
	bne.b	.n			; never
	addq.l	#2,d6
.n:
.b:	dc.w	$a000			; os0: 0
	bne.b	.x			; never
	dc.w	$a003			; os3: 5
	beq.b	.x			; never
	addq.l	#4,d6
.x:	subq.l	#1,d7
	bne.b	.l
	cmp.l	#160*1+96*2+256*4,d6
	beq.b	.ok1
	move.w	#$BAD3,$50F3DFF2
	bra.w	hang
.ok1:	cmpi.l	#96*7,$31040
	bne.b	.bad4
	cmpi.l	#256,$31010
	bne.b	.bad4
	cmpi.l	#160,$31014
	bne.b	.bad4
	cmpi.l	#96,$31018
	bne.b	.bad4
	cmpi.l	#256,$3101C
	bne.b	.bad4
	tst.l	$31020
	beq.b	.ok2
.bad4:	move.w	#$BAD4,$50F3DFF2
	bra.w	hang
.ok2:	lea	$31000,a0
	moveq	#15,d1
.cl:	clr.l	(a0)+
	dbra	d1,.cl
	rts

	; ---- 3: the SCSI Manager shape through a Toolbox trap: tb-like routine selrt dispatched
	;         by jsr ([$1dc,a4]), a dbne poll of a status the routine updates, retries
sect3:	move.l	#256,d7
	move.l	#$9E3779B9,d4
	moveq	#0,d6
	lea	$30C00,a4
.l:	clr.b	$200(a4)
	rol.l	#1,d4
	bcs.b	.a
	moveq	#3,d0
	bra.b	.go
.a:	moveq	#5,d0
.go:	move.w	d0,-(a7)		; the selector
	jsr	([$1dc,a4])		; -> selrt: sets the status after a few turns, result on the stack
	tst.w	(a7)+
	beq.b	.c			; taken when the routine reports 0 (selector 3)
	addq.l	#1,d6			; selector 5 reports 1
.c:	moveq	#$7,d3
	and.b	$200(a4),d3		; the poll (the ROM's $408D1A84 shape)
	cmpi.b	#2,d3
	dbne	d7,.c			; exits at once: the routine set the status to 3 (dbne's NE is true, d7 untouched)
	subq.l	#1,d7
	bne.b	.l
	cmp.l	#160,d6
	beq.b	.ok1
	move.w	#$BAD5,$50F3DFF2
	bra.w	hang
.ok1:	cmpi.l	#256,$31000
	beq.b	.ok2
	move.w	#$BAD6,$50F3DFF2
	bra.w	hang
.ok2:	clr.l	$31000
	rts
selrt:	addq.l	#1,$31000
	move.w	4(a7),d0
	cmpi.w	#5,d0
	bne.b	.z
	move.w	#1,4(a7)
	bra.b	.s
.z:	clr.w	4(a7)
.s:	move.b	#3,$200(a4)		; "the phase changed" (2 = command: the poll waits while 2)
	rts

	; ---- 4: the driver's glue shape: jsr through a vector into code that pops its return address,
	;         then jsr abs.l to a routine, tst.w d0 / beq.b, jmp abs.l back
sect4:	move.l	#256,d7
	move.l	#$9E3779B9,d4
	moveq	#0,d6
s4l:	rol.l	#1,d4
	scs	d5			; d5 = $FF when the bit was set
	movea.l	$30F00,a0		; the "$770" vector -> glue
	jsr	(a0)			; the glue discards this return address
	bra.b	s4bad			; never reached: the glue jumps to sect4back
sect4back:
	subq.l	#1,d7
	bne.b	s4l
	cmp.l	#160*3+96*1,d6
	beq.b	s4ok1
s4bad:	move.w	#$BAD7,$50F3DFF2
	bra.w	hang
s4ok1:	cmpi.l	#256,$31004
	beq.b	s4ok2
	move.w	#$BAD8,$50F3DFF2
	bra.w	hang
s4ok2:	clr.l	$31004
	rts
glue:	addq.w	#4,a7			; drop the return address (the driver's glue does this)
	jsr	$9D00+(grt-code)	; jsr abs.l into "the ROM"
	tst.w	d0
	beq.b	.e			; taken when d0 = 0 (d5 = 0)
	addq.l	#2,d6
.e:	addq.l	#1,d6
	jmp	$9D00+(sect4back-code)	; jmp abs.l back into the caller
grt:	addq.l	#1,$31004
	move.b	d5,d0
	ext.w	d0
	rts

	; ---- 5: rtd #4 and a jmp (pc,d0.w) table between branches
sect5:	move.l	#256,d7
	move.l	#$9E3779B9,d4
	moveq	#0,d6
.l:	rol.l	#1,d4
	bcs.b	.a
	moveq	#0,d0
	bra.b	.g
.a:	moveq	#2,d0
.g:	move.l	d6,-(a7)		; an argument rtd pops
	bsr.w	rtdsub
	move.w	.tab(pc,d0.w),d0		; the table's offset for the case
	jmp	.tab(pc,d0.w)
.tab:	dc.w	.e0-.tab, .e2-.tab
.e0:	addq.l	#1,d6
	bra.b	.n
.e2:	addq.l	#3,d6
.n:	subq.l	#1,d7
	bne.b	.l
	cmp.l	#96*1+160*3+256*10,d6
	beq.b	.ok
	move.w	#$BAD9,$50F3DFF2
	bra.w	hang
.ok:	rts
rtdsub:	add.l	#10,d6
	rtd	#4
hang:	bra.b	hang
codeend:
