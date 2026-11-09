/*
 * diskio: FatFs low-level disk interface for the microSD card (drive 0) on SPI1.
 */
#include "ff.h"
#include "diskio.h"

#include "board.h"
#include "sd_spi.h"

static DSTATUS status = STA_NOINIT;

static DRESULT to_dresult(sd_result_t const res)
{
    switch (res) {
    case SD_OK:           return RES_OK;
    case SD_ERR_NOT_INIT: return RES_NOTRDY;
    default:              return RES_ERROR;
    }
}

DSTATUS disk_status(BYTE pdrv)
{
    if (pdrv != 0u) {
        return STA_NOINIT;
    }
    if (!board_card_present()) {
        status |= STA_NODISK | STA_NOINIT;
        sd_reset();
    } else {
        status &= (DSTATUS)~STA_NODISK;
    }
    return status;
}

DSTATUS disk_initialize(BYTE pdrv)
{
    if (pdrv != 0u) {
        return STA_NOINIT;
    }
    if ((disk_status(pdrv) & STA_NODISK) != 0u) {
        return status;
    }
    if (sd_init() == SD_OK) {
        status &= (DSTATUS)~STA_NOINIT;
    } else {
        status |= STA_NOINIT;
    }
    return status;
}

DRESULT disk_read(BYTE pdrv, BYTE* buff, LBA_t sector, UINT count)
{
    if ((pdrv != 0u) || (count == 0u)) {
        return RES_PARERR;
    }
    if ((status & STA_NOINIT) != 0u) {
        return RES_NOTRDY;
    }
    return to_dresult(sd_read(buff, sector, count));
}

DRESULT disk_write(BYTE pdrv, BYTE const* buff, LBA_t sector, UINT count)
{
    if ((pdrv != 0u) || (count == 0u)) {
        return RES_PARERR;
    }
    if ((status & STA_NOINIT) != 0u) {
        return RES_NOTRDY;
    }
    return to_dresult(sd_write(buff, sector, count));
}

DRESULT disk_ioctl(BYTE pdrv, BYTE cmd, void* buff)
{
    if (pdrv != 0u) {
        return RES_PARERR;
    }
    if ((status & STA_NOINIT) != 0u) {
        return RES_NOTRDY;
    }
    switch (cmd) {
    case CTRL_SYNC:
        return to_dresult(sd_sync());
    case GET_SECTOR_COUNT:
        *(LBA_t*)buff = sd_sector_count();
        return RES_OK;
    case GET_BLOCK_SIZE:
        *(DWORD*)buff = 1u;     /* erase block size unknown */
        return RES_OK;
    default:
        return RES_PARERR;
    }
}
