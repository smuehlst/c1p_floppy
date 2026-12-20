/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * Linker script for the Challenger 1P on-screen disk selector ($9000-$9FFF).
 *
 * Placed in the top 4 KB of c1p_floppy's 32 KB expansion RAM ($2000-$9FFF):
 *   - $9000-$9EFF (3840 B): code, rodata, data, bss (streamed from SPI flash)
 *   - $9F00-$9FFF ( 256 B): LLVM-MOS soft stack (grows downward from $A000)
 *
 * Imaginary registers __rc0..__rc31 sit at $02..$21 (matching llvm-mos's
 * osi-c1p target), leaving $0200-$02FF completely untouched for the OSI 600
 * ROM keyboard routine ($FD00 uses $0213-$0216).
 */

PROVIDE(__rc0 = 0x02);
INCLUDE imag-regs.ld
ASSERT(__rc31 == 0x21, "Inconsistent zero page map.")

MEMORY {
    zp       : ORIGIN = __rc31 + 1, LENGTH = 0x100 - (__rc31 + 1)
    ram (rw) : ORIGIN = 0x9000,     LENGTH = 0x0F00
}

REGION_ALIAS("c_readonly", ram)
REGION_ALIAS("c_writeable", ram)

SECTIONS { INCLUDE c.ld }

/* Soft stack grows down from top of expansion RAM ($A000 -> $9E00). */
__stack = 0xA000;

OUTPUT_FORMAT { TRIM(ram) }
