; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Keyboard controller (expects low-active keys in the QNICE register)
;
; The basic idea is: A key first has to be released until it can be counted
; as pressed again.
;
; originally made for gbc4mega65 by sy2002 in 2021
; adpoted for MiSTer2MEGA65 by sy2002 in 2021 and licensed under GPL v3
; ****************************************************************************

; call this before working with this library
KEYB$INIT       INCRB
                MOVE    KEYB_PRESSED, R0
                MOVE    0xFFFF, @R0             ; low active, i.e. no keys
                MOVE    KEYB_NEWKEYS, R0
                MOVE    0, @R0                  ; high active, i.e. no keys
                MOVE    KEYB_CDN_DELAY, R0
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                DECRB
                RET

; perform one scan iteration; meant to be called repeatedly
KEYB$SCAN       INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    R11, R3
                INCRB

                MOVE    M2M$KEYBOARD, R0        ; R0: keyboard status
                MOVE    @R0, R0
                NOT     R0, R0                  ; convert to high-active

                MOVE    KEYB_PRESSED, R1        ; R1 points to PRESSED
                MOVE    KEYB_NEWKEYS, R2        ; R2 points to NEWKEYS

                ; keys need to be released first to count as new keys again
                NOT     @R1, R3
                AND     R0, R3
                OR      R3, @R2

                ; store currently pressed keys
                MOVE    R0, @R1

                ; typematic repeat for up/down cursor keys
                ; (only inside QNICE as Game Boy does its own thing)
                MOVE    M2M$KEY_DOWN, R8        ; handle cursor down
                MOVE    R1, R9
                MOVE    KEYB_CDN_DELAY, R10
                MOVE    KEYB_CDN_TRIG, R11
                RSUB    _KEYB_TYPEMATIC, 1
                MOVE    M2M$KEY_UP, R8          ; handle cursor up
                MOVE    KEYB_CUP_DELAY, R10
                MOVE    KEYB_CUP_TRIG, R11
                RSUB    _KEYB_TYPEMATIC, 1

                DECRB
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                DECRB
                RET

; returns new key in R8
KEYB$GETKEY     INCRB

                MOVE    1, R0                   ; R0: key scanner
                MOVE    KEYB_NEWKEYS, R1        ; R1: list of new keys

_KEYB_GK_LOOP   MOVE    @R1, R2                 ; scan at current R0 pos.
                AND     R0, R2
                RBRA    _KEYBGK_RET_R2, !Z      ; key found? return it
                AND     0xFFFD, SR              ; no: clear X-flag, shift in 0
                SHL     1, R0                   ; move "scanner"
                RBRA    _KEYB_GK_LOOP, !Z       ; loop if not yet done
                RBRA    _KEYBGK_RET_0, 1        ; return 0, if nothing found

_KEYBGK_RET_R2  MOVE    R2, R8                  ; return new key
                NOT     R2, R2
                AND     R2, @R1                 ; unmark this key as new
                RBRA    _KEYBGK_RET, 1

_KEYBGK_RET_0   MOVE    0, R8
_KEYBGK_RET     DECRB
                RET

; internal helper function for typematic repeat
; R8: key code of key that shall be handled
; R9: pointer to PRESSED flag-word
; R10: pointer to speed/delay counter
; R11: pointer to delay-is-over-flag (trigger)
_KEYB_TYPEMATIC INCRB

                MOVE    @R9, R0
                AND     R8, R0                  ; to-be-handled key pressed?
                RBRA    _KEYB_TYPEM_DTD, Z      ; no: delete trg./dly. vars
                CMP     1, @R11                 ; typem, rep. alrdy triggered?
                RBRA    _KEYB_TYPEM_T, Z        ; yes: choose rep. speed
                MOVE    M2M$TYPEMATIC_DLY, R6   ; no: choose delay speed
                RBRA    _KEYB_TYPEM_C, 1
_KEYB_TYPEM_T   MOVE    M2M$TYPEMATIC_SPD, R6   ; repeat speed     
                ; M2M-UPSTREAM typematic-time (MegaMac, 2026-11-07): the delay and the repeat
                ; are measured against the cycle counter (IO$CYC_MID ticks), the counter
                ; variable holds the tick the interval started at (0 = not started), so
                ; the repeat rate does not depend on what else the main loop does
_KEYB_TYPEM_C   MOVE    IO$CYC_MID, R1
                MOVE    @R1, R1                 ; R1: now (never 0: see below)
                OR      0x8000, R1
                CMP     0, @R10                 ; the interval's start known?
                RBRA    _KEYB_TYPEM_E, !Z
                MOVE    R1, @R10                ; no: it starts now
                RBRA    _KEYB_TYPEM_RET, 1
_KEYB_TYPEM_E   MOVE    R1, R2
                SUB     @R10, R2                ; R2: ticks since the start (mod 2^15)
                AND     0x7FFF, R2
                CMP     R6, R2                  ; speed/delay reached?
                RBRA    _KEYB_TYPEM_RET, N      ; no (R2 < R6): return

                MOVE    R8, R0                  ; yes: unpress key
                NOT     R0, R0
                AND     R0, @R9
                MOVE    1, @R11                 ; set triggered flag
                RBRA    _KEYB_TYPEM_DTO, 1      ; clear delay and return

_KEYB_TYPEM_DTD MOVE    0, @R11                 ; clear trigger flag
_KEYB_TYPEM_DTO MOVE    0, @R10                 ; clear speed/delay counter

_KEYB_TYPEM_RET DECRB
                RET
