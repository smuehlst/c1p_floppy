/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * c1p_hw.S: Minimal Challenger 1P ROM entry wrappers for llvm-mos C code.
 *
 * - c1p_getkey(): invokes the OSI 600 ROM polled keyboard routine at $FD00
 *   (preserves X/Y, uses $0213-$0216 scratchpad, returns ASCII in A).
 * - c1p_jump_fc00(): enters the OSI 600 ROM floppy disk bootstrap at $FC00.
 * - c1p_jump_fe00(): returns to the 65V Monitor at $FE00.
 */

.section .text.c1p_hw, "ax", @progbits

.globl c1p_getkey
c1p_getkey:
    jsr $FD00
    rts

.globl c1p_jump_fc00
c1p_jump_fc00:
    jmp $FC00

.globl c1p_jump_fe00
c1p_jump_fe00:
    jmp $FE00
