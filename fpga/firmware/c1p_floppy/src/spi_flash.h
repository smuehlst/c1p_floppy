/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * spi_flash: Shared SPI0 internal flash reader and linker-offloaded string
 * output (flash_puts) for the Trion T20's 2 MB internal SPI flash.
 *
 * Flash map (0x180000-0x19FFFF):
 *   0x180000-0x18BBFF  Application RAM image (copied to 0xF9000000 by bootloader)
 *   0x18BC00-0x18BFFF  0xFF padding (aligns strings to 4 KB sector boundary)
 *   0x18C000-0x18FFFF  .flash_rodata offloaded read-only strings (16 KB max)
 *   0x190000+          6502 on-screen disk switcher menu (c1p_menu.bin)
 *
 * How flash_puts() works:
 *   Sapphire has no memory-mapped SPI flash (XIP); 0x0018C000 is NOT CPU
 *   addressable memory. Instead, flash_puts("...") places the literal into
 *   section .flash_rodata.str, which c1p_floppy.ld packs into the flash_str
 *   region starting at 0x0018C000. The linker resolves each literal's exact
 *   24-bit SPI flash byte offset and patches it directly as an immediate
 *   argument to flash_puts_addr() (no runtime lookup table, 0 bytes of OCR).
 *   pack_fw.py extracts .flash_rodata from the ELF and packs it at offset
 *   0xC000 inside c1p_floppy_fw.bin / c1p_floppy_fw.hex (flashed at 0x180000).
 *
 * Stale/missing table detection:
 *   The makefile patches {length, CRC-32} of .flash_rodata into the 8-byte
 *   RAM section .flash_str_id after linking (pack_fw.py --id). At boot,
 *   spi_flash_init() CRCs flash 0x18C000..+length and compares. On mismatch
 *   (blank flash, or a GDB-loaded ELF whose strings differ from those in
 *   flash) flash_puts() prints "<str@18C2D8>" placeholders instead of text
 *   from wrong offsets. Code-only changes keep the table and its CRC
 *   unchanged, so flash only needs reprogramming when strings change.
 *
 * SPI0 usage: flash_puts_addr() keeps the flash selected while it waits on
 *   xputc() (UART). This is safe because nothing else uses SPI0 meanwhile and
 *   the firmware has no interrupt handlers; add locking if that changes.
 */
#ifndef SPI_FLASH_H
#define SPI_FLASH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define FLASH_STR_BASE  0x0018C000u
#define FLASH_STR_SIZE  0x00004000u
#define FLASH_STR_END   (FLASH_STR_BASE + FLASH_STR_SIZE)

/*
 * Configure SPI0 controller, wake internal SPI flash from power-down, and
 * verify the 0x18C000 string table against the linked-in {length, CRC-32}.
 */
void spi_flash_init(void);

/* True if the flash string table matches this firmware build. */
bool spi_flash_str_valid(void);

/* Print the "STRINGS:" status line (table address, ok/stale, length, CRC). */
void spi_flash_print_status(void);

/* Read len bytes from internal SPI0 flash starting at 24-bit address addr. */
void spi_flash_read(uint32_t const addr, uint8_t *const dst, size_t const len);

/*
 * Stream a NUL-terminated string from SPI0 flash address addr via xputc(),
 * followed by a trailing '\n' (matching POSIX puts() semantics).
 */
void flash_puts_addr(uint32_t const addr);

/*
 * Offload a plain string literal to .flash_rodata (0x18C000) and print it via
 * xputc() with a trailing '\n' (like puts()). The array initializer rejects
 * non-literal RAM pointers at compile time while supporting adjacent
 * string-literal concatenation.
 */
#define flash_puts(s)                                                          \
	do                                                                         \
	{                                                                          \
		static char const __attribute__((section(".flash_rodata.str"),         \
				aligned(1))) flash_str_lit_[] = s;                             \
		flash_puts_addr((uint32_t) (uintptr_t) flash_str_lit_);                \
	} while (0)

#endif /* SPI_FLASH_H */
