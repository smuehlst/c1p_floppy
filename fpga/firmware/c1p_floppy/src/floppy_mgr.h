/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * floppy_mgr: Floppy drive image manager, /c1p_floppy.cfg auto-mount config,
 * polled track loader, and dirty-track write-back for c1p_floppy_apb.
 */
#ifndef FLOPPY_MGR_H
#define FLOPPY_MGR_H

#include <stdbool.h>
#include <stdint.h>

#include "ff.h"

#define FLOPPY_NUM_DRIVES    2u
#define FLOPPY_NAME_MAX      64u
#define FLOPPY_CFG_PATH      "/c1p_floppy.cfg"

typedef enum
{
	FLOPPY_BOOT_AUTO = 0, /* virtual boot disk on D when drive0 is empty */
	FLOPPY_BOOT_ON   = 1, /* always offer virtual boot menu on D after reset */
	FLOPPY_BOOT_OFF  = 2  /* never serve virtual boot disk (C800G only) */
} floppy_boot_mode_t;

typedef struct
{
	bool mounted;
	bool wp;
	char const *path;
} floppy_drive_info_t;

/* Return human-readable FatFs error name. */
char const *floppy_fresult_str(FRESULT res);

/* Reset manager state and disable the C1P floppy interface safely. */
void floppy_mgr_init(void);

/*
 * Mount a raw OSI disk image onto drive 0 or 1.
 *
 * hint_8inch: -1 = use config/auto, 0 = 5.25", 1 = 8"
 * hint_sides:  0 = use config/auto, 1 = SS, 2 = DS
 * hint_wp:    -1 = auto (RW unless FAT read-only), 0 = force RW, 1 = force RO
 */
bool floppy_mgr_mount(uint8_t drv_idx, char const *filename, int8_t hint_8inch,
		uint8_t hint_sides, int8_t hint_wp);

/* Toggle or set write-protect on a mounted drive (flushes before RO). */
bool floppy_mgr_set_wp(uint8_t drv_idx, bool wp);

/* Return current write-protect state for a drive (true if unmounted or RO). */
bool floppy_mgr_get_wp(uint8_t drv_idx);

/* Flush any dirty track in BRAM to microSD immediately. */
bool floppy_mgr_flush(void);

/* Unmount a single drive (0 or 1). */
void floppy_mgr_unmount(uint8_t drv_idx);

/* Unmount both drives and disable the C1P floppy controller. */
void floppy_mgr_unmount_all(void);

/* Auto-mount drives from FLOPPY_CFG_PATH on the mounted SD card. */
void floppy_mgr_load_config(void);

/* Save currently mounted drives and type/sides preferences to FLOPPY_CFG_PATH. */
bool floppy_mgr_save_config(void);

/* Print current configuration preferences and mounted image paths. */
void floppy_mgr_print_config(void);

/* Set default drive type preference (-1 = auto, 0 = 5.25", 1 = 8"). */
void floppy_mgr_set_cfg_type(int8_t hint_8inch);

/* Set default sides preference (0 = auto, 1 = SS, 2 = DS). */
void floppy_mgr_set_cfg_sides(uint8_t hint_sides);

/* Set/get virtual boot-menu disk mode (auto / on / off). */
void floppy_mgr_set_cfg_boot_menu(floppy_boot_mode_t mode);
floppy_boot_mode_t floppy_mgr_get_cfg_boot_menu(void);

/* 610 programmable interval timer (RTC) configuration and status. */
bool floppy_mgr_parse_rtc_rate(char const *val, uint32_t *out_ticks);
bool floppy_mgr_parse_rtc_irq_mode(char const *val, uint8_t *out_mode);
void floppy_mgr_set_rtc_clock(bool real_clock);
void floppy_mgr_set_rtc_pin(uint8_t pin_idx, uint32_t ticks);
void floppy_mgr_set_rtc_irq_mode(uint8_t irq_idx, uint8_t mode);
void floppy_mgr_rtc_off(void);
void floppy_mgr_print_rtc(void);

/* Read-only config & drive status accessors for the C1P mailbox. */
int8_t floppy_mgr_get_cfg_type(void);
uint8_t floppy_mgr_get_cfg_sides(void);
void floppy_mgr_get_drive_info(uint8_t drv_idx, floppy_drive_info_t *out);
bool floppy_mgr_is_vboot_active(void);
bool floppy_mgr_is_dirty(void);

/*
 * Prepare Drive 0 for booting via $FC00: verifies Drive 0 is mounted, clears
 * any one-shot virtual boot override, and preloads Drive 0 Track 0 into BRAM.
 */
bool floppy_mgr_prep_boot(void);

/* Re-evaluate virtual boot Track 0 state (e.g. after SD card removal). */
void floppy_mgr_sync_vboot(void);

/* Suppress virtual boot Track 0 until next init/config load (for fdc test/off). */
void floppy_mgr_disable_vboot(void);

/* Enable or disable verbose track-load trace messages on UART0. */
void floppy_mgr_set_trace(bool enable);
bool floppy_mgr_get_trace(void);

/* Return true if `filename` is currently mounted in drive 0 or 1. */
bool floppy_mgr_is_file_mounted(char const *filename);

/* Print hardware registers and mounted image details to UART0. */
void floppy_mgr_print_status(void);

/*
 * Non-blocking poll routine called from the main loop. Watches sticky
 * WRITTEN / TRACK / DRIVE / SIDE events, flushes dirty tracks on track/drive/
 * side change, head unload, drive deselect, or idle timeout, debounces rapid
 * multi-track seeks, and loads the active track from SD into BRAM.
 */
void floppy_mgr_poll(uint32_t now_ticks);

#endif /* FLOPPY_MGR_H */
