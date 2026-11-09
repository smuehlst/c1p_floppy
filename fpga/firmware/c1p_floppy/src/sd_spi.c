/*
 * sd_spi: SD / SDHC card in SPI mode on the Sapphire's SPI1.
 *
 * Follows the SD Physical Layer Simplified Specification (SPI mode) and the
 * structure of ChaN's MMC/SD sample drivers for FatFs. Only SD cards are
 * supported (v1.x and v2.00+, SC and HC/XC); MMC is rejected.
 *
 * MOSI must be high while the host only receives. top.vhd ignores the SPI
 * master's data_0 write enable, so every receive explicitly sends 0xFF.
 */
#include "sd_spi.h"

#include <stdbool.h>

#include "bsp.h"    /* soc.h, clint.h and bsp_uDelay, which spi.h needs */
#include "spi.h"

#define SD_SPI         SYSTEM_SPI_1_IO_CTRL
#define SD_SS          0u
#define SPI_CLK_HZ     50000000u                 /* peri_clk */
#define TICKS_PER_MS   (SYSTEM_CLINT_HZ / 1000u)
#define BLOCK_SIZE     512u

/* Commands; bit 7 marks an application command (sent after CMD55). */
#define CMD0    0u      /* GO_IDLE_STATE */
#define CMD8    8u      /* SEND_IF_COND */
#define CMD9    9u      /* SEND_CSD */
#define CMD12   12u     /* STOP_TRANSMISSION */
#define CMD16   16u     /* SET_BLOCKLEN */
#define CMD17   17u     /* READ_SINGLE_BLOCK */
#define CMD24   24u     /* WRITE_BLOCK */
#define CMD55   55u     /* APP_CMD */
#define CMD58   58u     /* READ_OCR */
#define ACMD41  (0x80u | 41u)   /* SD_SEND_OP_COND */

#define TOKEN_START_BLOCK  0xFEu
#define DATA_ACCEPTED      0x05u

static uint32_t card_type;     /* SD_CT_* bits, 0 = not initialized */
static uint32_t sector_count;
static uint32_t clk_div = SD_INIT_DIV;
static sd_result_t init_result = SD_ERR_NOT_INIT;

/* ---- timing (CLINT, 50 MHz, low word wraps after ~85 s) ------------------- */

static uint32_t now(void)
{
    return clint_getTimeLow(SYSTEM_CLINT_CTRL);
}

static bool expired(uint32_t const start, uint32_t const ms)
{
    return (now() - start) >= ms * TICKS_PER_MS;
}

/* ---- SPI byte level ------------------------------------------------------- */

static void set_clock(uint32_t const div)
{
    Spi_Config cfg;
    cfg.cpol = 0;           /* SPI mode 0 */
    cfg.cpha = 0;
    cfg.mode = 0;           /* single data line */
    cfg.clkDivider = div;
    cfg.ssSetup = 5;
    cfg.ssHold = 5;
    cfg.ssDisable = 5;
    spi_waitXferBusy(SD_SPI);
    spi_applyConfig(SD_SPI, &cfg);
    clk_div = div;
}

static uint8_t xchg(uint8_t const out)
{
    return spi_writeRead(SD_SPI, out);
}

static uint8_t rcv(void)
{
    return xchg(0xFFu);
}

/* Waits until the card releases DO (0xFF = not busy). */
static bool wait_ready(uint32_t const ms)
{
    uint32_t const start = now();
    do {
        if (rcv() == 0xFFu) {
            return true;
        }
    } while (!expired(start, ms));
    return false;
}

static void card_deselect(void)
{
    spi_diselect(SD_SPI, SD_SS);
    rcv();  /* one more byte with CS high so that the card releases DO */
}

static bool card_select(void)
{
    spi_select(SD_SPI, SD_SS);
    rcv();
    if (wait_ready(500u)) {
        return true;
    }
    card_deselect();
    return false;
}

/* ---- commands and data blocks --------------------------------------------- */

/* Sends a command and returns R1 (bit 7 set = no response). */
static uint8_t send_cmd(uint8_t cmd, uint32_t const arg)
{
    if ((cmd & 0x80u) != 0u) {
        cmd &= 0x7Fu;
        uint8_t const r1 = send_cmd(CMD55, 0u);
        if (r1 > 1u) {
            return r1;
        }
    }

    if (cmd != CMD12) {
        card_deselect();
        if (!card_select()) {
            return 0xFFu;
        }
    }

    xchg(0x40u | cmd);
    xchg(arg >> 24);
    xchg(arg >> 16);
    xchg(arg >> 8);
    xchg(arg);
    uint8_t crc = 0x01u;            /* CRC is off in SPI mode, except: */
    if (cmd == CMD0) {
        crc = 0x95u;
    }
    if (cmd == CMD8) {
        crc = 0x87u;
    }
    xchg(crc);

    if (cmd == CMD12) {
        rcv();                      /* stuff byte */
    }

    uint8_t r1;
    uint32_t n = 10u;
    do {
        r1 = rcv();
    } while (((r1 & 0x80u) != 0u) && (--n != 0u));
    return r1;
}

static bool receive_block(uint8_t* buf, uint32_t const len)
{
    uint32_t const start = now();
    uint8_t token;
    do {
        token = rcv();
    } while ((token == 0xFFu) && !expired(start, 100u));
    if (token != TOKEN_START_BLOCK) {
        return false;
    }
    for (uint32_t i = 0u; i < len; i++) {
        buf[i] = rcv();
    }
    rcv();  /* CRC, ignored */
    rcv();
    return true;
}

static bool transmit_block(uint8_t const* buf)
{
    if (!wait_ready(500u)) {
        return false;
    }
    xchg(TOKEN_START_BLOCK);
    for (uint32_t i = 0u; i < BLOCK_SIZE; i++) {
        xchg(buf[i]);
    }
    xchg(0xFFu);  /* dummy CRC */
    xchg(0xFFu);
    uint8_t const resp = rcv();
    return (resp & 0x1Fu) == DATA_ACCEPTED;
}

static uint32_t read_sector_count(void)
{
    uint8_t csd[16];
    if ((send_cmd(CMD9, 0u) != 0u) || !receive_block(csd, sizeof csd)) {
        return 0u;
    }
    if ((csd[0] >> 6) == 1u) {
        /* CSD version 2.0 (SDHC/SDXC): (C_SIZE + 1) * 512 KB */
        uint32_t const c_size = csd[9] | ((uint32_t)csd[8] << 8)
                                | ((uint32_t)(csd[7] & 0x3Fu) << 16);
        return (c_size + 1u) << 10;
    }
    /* CSD version 1.0: (C_SIZE + 1) * 2^(C_SIZE_MULT + 2) * 2^READ_BL_LEN bytes */
    uint32_t const n = (csd[5] & 15u) + ((csd[10] & 128u) >> 7) + ((csd[9] & 3u) << 1) + 2u;
    uint32_t const c_size = (csd[8] >> 6) + ((uint32_t)csd[7] << 2)
                            + ((uint32_t)(csd[6] & 3u) << 10) + 1u;
    return c_size << (n - 9u);
}

/* ---- public interface ----------------------------------------------------- */

sd_result_t sd_init(void)
{
    card_type = 0u;
    sector_count = 0u;
    set_clock(SD_INIT_DIV);

    /* At least 74 clocks with CS high */
    spi_diselect(SD_SPI, SD_SS);
    for (uint32_t i = 0u; i < 10u; i++) {
        rcv();
    }

    sd_result_t res = SD_OK;
    uint32_t type = 0u;
    if (send_cmd(CMD0, 0u) != 1u) {
        res = SD_ERR_NO_RESPONSE;
    } else if (send_cmd(CMD8, 0x1AAu) == 1u) {
        /* SD v2.00+: check the echoed voltage range and pattern */
        uint8_t r7[4];
        for (uint32_t i = 0u; i < 4u; i++) {
            r7[i] = rcv();
        }
        if ((r7[2] != 0x01u) || (r7[3] != 0xAAu)) {
            res = SD_ERR_UNUSABLE;
        } else {
            uint32_t const start = now();
            bool ready = false;
            while (!ready && !expired(start, 1000u)) {
                ready = send_cmd(ACMD41, 1uL << 30) == 0u;   /* HCS */
            }
            if (!ready) {
                res = SD_ERR_INIT_TIMEOUT;
            } else if (send_cmd(CMD58, 0u) != 0u) {
                res = SD_ERR_CMD;
            } else {
                uint8_t ocr[4];
                for (uint32_t i = 0u; i < 4u; i++) {
                    ocr[i] = rcv();
                }
                type = SD_CT_SDC2;
                if ((ocr[0] & 0x40u) != 0u) {
                    type |= SD_CT_BLOCK;    /* CCS */
                }
            }
        }
    } else {
        /* SD v1.x (MMC is not supported) */
        if (send_cmd(ACMD41, 0u) > 1u) {
            res = SD_ERR_UNUSABLE;
        } else {
            uint32_t const start = now();
            bool ready = false;
            while (!ready && !expired(start, 1000u)) {
                ready = send_cmd(ACMD41, 0u) == 0u;
            }
            if (!ready) {
                res = SD_ERR_INIT_TIMEOUT;
            } else if (send_cmd(CMD16, BLOCK_SIZE) != 0u) {
                res = SD_ERR_CMD;
            } else {
                type = SD_CT_SDC1;
            }
        }
    }

    if (res == SD_OK) {
        sector_count = read_sector_count();
    }
    card_deselect();

    if (res == SD_OK) {
        card_type = type;
        set_clock(SD_FAST_DIV);
    }
    init_result = res;
    return res;
}

sd_result_t sd_init_result(void)
{
    return init_result;
}

void sd_reset(void)
{
    card_type = 0u;
    sector_count = 0u;
}

sd_result_t sd_read(uint8_t* buf, uint32_t const lba, uint32_t const count)
{
    if (card_type == 0u) {
        return SD_ERR_NOT_INIT;
    }
    uint32_t addr = lba;
    uint32_t step = 1u;
    if ((card_type & SD_CT_BLOCK) == 0u) {
        addr *= BLOCK_SIZE;
        step = BLOCK_SIZE;
    }

    sd_result_t res = SD_OK;
    for (uint32_t i = 0u; (i < count) && (res == SD_OK); i++) {
        if (send_cmd(CMD17, addr) != 0u) {
            res = SD_ERR_CMD;
        } else if (!receive_block(buf, BLOCK_SIZE)) {
            res = SD_ERR_DATA_TIMEOUT;
        }
        buf += BLOCK_SIZE;
        addr += step;
    }
    card_deselect();
    return res;
}

sd_result_t sd_write(uint8_t const* buf, uint32_t const lba, uint32_t const count)
{
    if (card_type == 0u) {
        return SD_ERR_NOT_INIT;
    }
    uint32_t addr = lba;
    uint32_t step = 1u;
    if ((card_type & SD_CT_BLOCK) == 0u) {
        addr *= BLOCK_SIZE;
        step = BLOCK_SIZE;
    }

    sd_result_t res = SD_OK;
    for (uint32_t i = 0u; (i < count) && (res == SD_OK); i++) {
        if (send_cmd(CMD24, addr) != 0u) {
            res = SD_ERR_CMD;
        } else if (!transmit_block(buf)) {
            res = SD_ERR_WRITE;
        }
        buf += BLOCK_SIZE;
        addr += step;
    }
    card_deselect();
    return res;
}

sd_result_t sd_sync(void)
{
    if (card_type == 0u) {
        return SD_ERR_NOT_INIT;
    }
    bool const ready = card_select();
    card_deselect();
    return ready ? SD_OK : SD_ERR_BUSY_TIMEOUT;
}

uint32_t sd_sector_count(void)
{
    return sector_count;
}

uint32_t sd_card_type(void)
{
    return card_type;
}

uint32_t sd_clock_hz(void)
{
    return SPI_CLK_HZ / ((clk_div + 1u) * 2u);
}

char const* sd_result_str(sd_result_t const res)
{
    switch (res) {
    case SD_OK:               return "OK";
    case SD_ERR_NO_RESPONSE:  return "no response to CMD0";
    case SD_ERR_UNUSABLE:     return "card not usable (voltage range or MMC)";
    case SD_ERR_INIT_TIMEOUT: return "initialization timeout (ACMD41)";
    case SD_ERR_CMD:          return "command error";
    case SD_ERR_DATA_TIMEOUT: return "data token timeout";
    case SD_ERR_WRITE:        return "write rejected";
    case SD_ERR_BUSY_TIMEOUT: return "busy timeout";
    case SD_ERR_NOT_INIT:     return "not initialized";
    default:                  return "unknown";
    }
}
