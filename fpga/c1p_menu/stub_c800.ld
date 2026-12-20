/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * Linker script for the $C800-$C87F LUT-ROM loader stub (max 128 bytes).
 */

MEMORY {
    rom (rx) : ORIGIN = 0xC800, LENGTH = 0x80
}

SECTIONS {
    .text : {
        KEEP(*(.text.stub))
        *(.text .text.*)
    } >rom
}

OUTPUT_FORMAT { TRIM(rom) }
