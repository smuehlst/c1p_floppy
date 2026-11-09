/*
 * sd_spi: SD / SDHC card in SPI mode on the Sapphire's SPI1 (microSD socket J3).
 *
 * Wiring (top.vhd): SPI1 SCLK = T_SD_SCLK, data_0 = CMD/MOSI, data_1 = DAT0/MISO,
 * slave select 0 = DAT3/CS. Blocks are always 512 bytes; the block number is
 * converted to a byte address for standard-capacity cards.
 */
#ifndef SD_SPI_H
#define SD_SPI_H

#include <stdint.h>

/* Card types (bit set returned by sd_card_type()) */
#define SD_CT_SDC1   0x01u   /* SD version 1.x, byte addressing */
#define SD_CT_SDC2   0x02u   /* SD version 2.00 or later */
#define SD_CT_BLOCK  0x04u   /* block addressing (SDHC / SDXC) */

/*
 * SPI1 clock divider after initialization: SCLK = 50 MHz / ((div + 1) * 2).
 * 4 = 5 MHz. Conservative until the microSD extender cable has been measured
 * (TODO.md, "Bring-up: find the SD clock that works with the real cable").
 */
#ifndef SD_FAST_DIV
#define SD_FAST_DIV  4u
#endif

/* Divider during card identification: 62 = 397 kHz (must be <= 400 kHz). */
#define SD_INIT_DIV  62u

/* Result codes */
typedef enum {
    SD_OK = 0,
    SD_ERR_NO_RESPONSE,   /* CMD0 never answered: no card, or wiring / clock */
    SD_ERR_UNUSABLE,      /* card rejected the voltage range or is an MMC */
    SD_ERR_INIT_TIMEOUT,  /* ACMD41 did not finish within 1 s */
    SD_ERR_CMD,           /* a command returned an error in R1 */
    SD_ERR_DATA_TIMEOUT,  /* no data token within the read timeout */
    SD_ERR_WRITE,         /* data response other than "accepted" */
    SD_ERR_BUSY_TIMEOUT,  /* card stayed busy after a write */
    SD_ERR_NOT_INIT       /* sd_init() has not succeeded */
} sd_result_t;

/* Identifies and initializes the card, then switches to SD_FAST_DIV. */
sd_result_t sd_init(void);

/* Result of the last sd_init() (SD_ERR_NOT_INIT before the first one). */
sd_result_t sd_init_result(void);

/* Forgets the card (e.g. after removal); sd_init() is needed again. */
void sd_reset(void);

/* Reads / writes count 512-byte blocks starting at block lba. */
sd_result_t sd_read(uint8_t* buf, uint32_t lba, uint32_t count);
sd_result_t sd_write(uint8_t const* buf, uint32_t lba, uint32_t count);

/* Waits until the card has finished an internal write. */
sd_result_t sd_sync(void);

/* Card size in 512-byte blocks (from the CSD), 0 if unknown. */
uint32_t sd_sector_count(void);

/* SD_CT_* bits, 0 while no card is initialized. */
uint32_t sd_card_type(void);

/* SPI clock in Hz currently set on SPI1. */
uint32_t sd_clock_hz(void);

/* Short text for a result code. */
char const* sd_result_str(sd_result_t res);

#endif /* SD_SPI_H */
