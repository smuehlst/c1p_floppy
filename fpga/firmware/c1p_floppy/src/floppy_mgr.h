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
