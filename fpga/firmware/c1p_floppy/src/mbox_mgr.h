/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * mbox_mgr: Sapphire RISC-V handler for the Challenger 1P $C100-$C1FF
 * hardware mailbox and SPI flash (0x190000) 6502 menu streamer.
 */
#ifndef MBOX_MGR_H
#define MBOX_MGR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "mbox_proto.h"

typedef struct
{
	uint16_t version;
	uint16_t load_addr;
	uint16_t length;
	uint32_t crc32;
} mbox_menu_hdr_t;

typedef bool (*mbox_sd_is_mounted_fn)(void);
typedef void (*mbox_sd_remount_fn)(void);

/* Transport-agnostic helpers (also unit-tested natively on the host). */
uint32_t mbox_crc32_update(uint32_t crc, uint8_t const *data, size_t len);
bool mbox_parse_menu_hdr(uint8_t const hdr[MBOX_MENU_HDR_SIZE],
		mbox_menu_hdr_t *out);
bool mbox_is_disk_image_name(char const *name);

#ifndef MBOX_HOST_TEST

/* Initialize SPI0 flash access, register SD callbacks, and enable $C1xx/$C8xx. */
void mbox_mgr_init(mbox_sd_is_mounted_fn sd_is_mounted,
		mbox_sd_remount_fn sd_remount);

/* Close any open directory iterator when the microSD card is unmounted. */
void mbox_mgr_on_sd_unmount(void);

/* Non-blocking poll called from main() to service pending 6502 commands. */
void mbox_mgr_poll(void);

/* Print mailbox register state and SPI flash menu header diagnostics. */
void mbox_mgr_print_status(void);

#endif /* MBOX_HOST_TEST */

#endif /* MBOX_MGR_H */
