/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * spi_flash: Shared SPI0 internal flash driver (used by mbox_mgr.c for the
 * 0x190000 6502 menu and by flash_puts() for 0x18C000 offloaded strings).
 */
#include "spi_flash.h"

#include <stdbool.h>

#include "bsp.h"
#include "spi.h"

#include "xprintf.h"

#include "mbox_mgr.h" /* mbox_crc32_update(): zlib CRC-32 as in pack_fw.py */

#define SPI_FLASH_CTRL   SYSTEM_SPI_0_IO_CTRL
#define SPI_FLASH_CS     0u
#define VERIFY_CHUNK     32u

/*
 * {length, CRC-32} of .flash_rodata. The zero placeholder is replaced in the
 * ELF after linking (makefile: pack_fw.py --id + objcopy --update-section).
 * volatile: must be read from memory, not folded from the initializer.
 */
static uint32_t const volatile flash_str_id[2]
		__attribute__((section(".flash_str_id"), used)) =
{ 0u, 0u };

static bool flash_str_ok;

static bool flash_str_verify(void);

static void spi_flash_begin_read(uint32_t const addr)
{
	spi_select(SPI_FLASH_CTRL, SPI_FLASH_CS);
	spi_write(SPI_FLASH_CTRL, 0x0Bu); /* Fast Read */
	spi_write(SPI_FLASH_CTRL, (addr >> 16) & 0xFFu);
	spi_write(SPI_FLASH_CTRL, (addr >> 8) & 0xFFu);
	spi_write(SPI_FLASH_CTRL, addr & 0xFFu);
	spi_write(SPI_FLASH_CTRL, 0x00u); /* dummy byte */
}

void spi_flash_init(void)
{
	Spi_Config cfg;
	cfg.cpol = 0u;
	cfg.cpha = 0u;
	cfg.mode = 0u;
	cfg.clkDivider = 2u;
	cfg.ssSetup = 5u;
	cfg.ssHold = 2u;
	cfg.ssDisable = 7u;
	spi_applyConfig(SPI_FLASH_CTRL, &cfg);
	spi_diselect(SPI_FLASH_CTRL, SPI_FLASH_CS);
	spi_select(SPI_FLASH_CTRL, SPI_FLASH_CS);
	spi_write(SPI_FLASH_CTRL, 0xABu); /* release from power-down */
	spi_diselect(SPI_FLASH_CTRL, SPI_FLASH_CS);

	flash_str_ok = flash_str_verify();
}

void spi_flash_read(uint32_t const addr, uint8_t *const dst, size_t const len)
{
	spi_flash_begin_read(addr);
	for (size_t i = 0u; i < len; i++)
	{
		dst[i] = spi_read(SPI_FLASH_CTRL);
	}
	spi_diselect(SPI_FLASH_CTRL, SPI_FLASH_CS);
}

/* CRC flash FLASH_STR_BASE..+length and compare with the linked-in ID. */
static bool flash_str_verify(void)
{
	uint32_t const len = flash_str_id[0];
	if (len > FLASH_STR_SIZE)
	{
		return false;
	}

	uint8_t buf[VERIFY_CHUNK];
	uint32_t crc = 0u;
	for (uint32_t done = 0u; done < len;)
	{
		uint32_t const rest = len - done;
		uint32_t const n = (rest < VERIFY_CHUNK) ? rest : VERIFY_CHUNK;
		spi_flash_read(FLASH_STR_BASE + done, buf, n);
		crc = mbox_crc32_update(crc, buf, n);
		done += n;
	}
	return crc == flash_str_id[1];
}

bool spi_flash_str_valid(void)
{
	return flash_str_ok;
}

void spi_flash_print_status(void)
{
	xprintf("STRINGS: flash 0x%06lX %s (%lu B, CRC=0x%08lX)\n",
			(unsigned long) FLASH_STR_BASE,
			flash_str_ok ? "ok" : "STALE/missing",
			(unsigned long) flash_str_id[0],
			(unsigned long) flash_str_id[1]);
}

void flash_puts_addr(uint32_t const addr)
{
	if ((addr < FLASH_STR_BASE) || (addr >= FLASH_STR_END))
	{
		return;
	}

	if (!flash_str_ok)
	{
		/*
		 * Table missing/stale: print the address instead of wrong text (look
		 * it up in c1p_floppy.map / readelf -s). All flash_puts() literals
		 * end in '\n', so the placeholder does too.
		 */
		xprintf("<str@%06lX>\n", (unsigned long) addr);
		return;
	}

	uint32_t const limit = FLASH_STR_END - addr;
	spi_flash_begin_read(addr);
	for (uint32_t i = 0u; i < limit; i++)
	{
		uint8_t const c = spi_read(SPI_FLASH_CTRL);
		if (c == 0x00u)
		{
			break;
		}
		if (c == 0xFFu)
		{
			/* Erased flash byte: avoid spewing garbage if 0x18C000 is blank */
			if (i == 0u)
			{
				xputc('?');
			}
			break;
		}
		xputc((int) c);
	}
	spi_diselect(SPI_FLASH_CTRL, SPI_FLASH_CS);
}
