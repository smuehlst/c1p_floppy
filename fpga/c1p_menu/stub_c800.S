/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * stub_c800.S: Combinational LUT-ROM loader stub mapped at $C800-$C87F.
 *
 * Launched from the 65V Monitor (RESET -> M -> C800G) or via the virtual
 * Track 0 boot trampoline (D at D/C/W/M?). Unlocks the $C100 mailbox, streams
 * the 6502 menu binary from internal SPI flash (0x190000) into C1P expansion
 * RAM starting at $9000, and jumps to $9000. On error, re-locks the mailbox
 * and returns cleanly to the 65V Monitor at $FE00.
 *
 * Scratchpad zero-page usage:
 *   $00/$01  16-bit destination pointer (initialized to $9000)
 *   $02      chunk index (0..255)
 */

.section .text.stub, "ax", @progbits
.globl _start

_start:
    sei
    cld

    /* Unlock mailbox ($A5 then $5A to $C100) */
    lda #$A5
    sta $C100
    lda #$5A
    sta $C100

    /* dst = $9000, chunk = 0 */
    lda #$00
    sta $00
    sta $02
    lda #$90
    sta $01

.Lloop:
    lda $02
    sta $C102               /* ARG0 = chunk index */
    lda #$01
    sta $C101               /* CMD_LOAD_MENU -> sets BUSY */

.Lwait:
    lda $C100               /* bit7 = BUSY, bit6 = ERR */
    bmi .Lwait
    asl                     /* bit6 (ERR) -> bit7 (N) */
    bmi .Lfail

    ldx $C105               /* RES_LEN (0 = EOF, 1..240) */
    beq .Ldone

    ldy #$00
.Lcopy:
    lda $C110,y
    sta ($00),y
    iny
    dex
    bne .Lcopy

    /* dst += RES_LEN (still in Y) */
    tya
    clc
    adc $00
    sta $00
    bcc .Lnext
    inc $01

.Lnext:
    inc $02
    bne .Lloop

.Ldone:
    lda $02                 /* require at least 1 chunk loaded */
    beq .Lfail
    jmp $9000               /* launch menu (mailbox stays unlocked) */

.Lfail:
    lda #$00
    sta $C100               /* re-lock mailbox on failure */
    jmp $FE00               /* return safely to 65V Monitor */
