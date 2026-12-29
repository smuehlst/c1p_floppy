/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * spi_flash: Shared SPI0 internal flash driver (used by mbox_mgr.c for the
 * 0x190000 6502 menu and by flash_puts() for 0x18C000 offloaded strings).
 */
#include "spi_flash.h"

#include "bsp.h"
#include "spi.h"

#include "xprintf.h"

#define SPI_FLASH_CTRL   SYSTEM_SPI_0_IO_CTRL
#define SPI_FLASH_CS     0u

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

void flash_puts_addr(uint32_t const addr)
{
	if ((addr < FLASH_STR_BASE) || (addr >= FLASH_STR_END))
	{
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
