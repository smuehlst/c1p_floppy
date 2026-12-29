/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * floppy_mgr: Floppy drive image manager, /c1p_floppy.cfg auto-mount config,
 * polled track loader, and dirty-track write-back for c1p_floppy_apb.
 */
#include "floppy_mgr.h"

#include <stddef.h>
#include <string.h>

#include "bsp.h"
#include "io.h"

#include "xprintf.h"

#include "board.h"
#include "floppy_regs.h"
#include "osi_disk.h"
#include "spi_flash.h"

#define TICKS_PER_MS               (SYSTEM_CLINT_HZ / 1000u)
#define SEEK_DEBOUNCE_MS           2u
#define SEEK_DEBOUNCE_TICKS        (SEEK_DEBOUNCE_MS * TICKS_PER_MS)
#define WRITE_FLUSH_TIMEOUT_MS     500u
#define WRITE_FLUSH_TIMEOUT_TICKS  (WRITE_FLUSH_TIMEOUT_MS * TICKS_PER_MS)
#define MAX_LOAD_RETRIES           8u
#define CFG_BUF_SIZE               512u

typedef struct
{
	bool mounted;
	bool wp;                /* true = write-protected (RO), false = RW */
	char path[FLOPPY_NAME_MAX];
	FIL file;
	osi_geom_t geom;
	uint32_t tracks_loaded;
	uint32_t tracks_saved;
} floppy_slot_t;

typedef struct
{
	floppy_slot_t drives[FLOPPY_NUM_DRIVES];
	int8_t cfg_8inch;       /* -1 = auto, 0 = 5.25", 1 = 8" */
	uint8_t cfg_sides;      /*  0 = auto, 1 = SS, 2 = DS */
	floppy_boot_mode_t cfg_boot_menu;
	uint32_t rtc_reload[4]; /* CA1, CA2, CB1, CB2 period ticks (0=off) */
	bool rtc_clk_real;      /* false = phi2, true = real 1.000 MHz */
	uint8_t rtc_irq_mode[2];/* [0]=irqa, [1]=irqb (0=off,1=irq,2=nmi,3=both) */
	bool vboot_override;    /* one-shot virtual boot on D when boot_menu=on */
	bool vboot_active;      /* Drive 0 currently serving virtual Track 0 */
	bool vboot_suppressed;  /* suppressed by fdc test / fdc off */
	bool ctrl_8inch;
	bool ctrl_ds;
	uint32_t track_len;
	int8_t loaded_drive;    /* -1 = none, 0 or 1 */
	uint8_t loaded_track;
	uint8_t loaded_side;
	bool track_dirty;       /* BRAM modified since last load/flush */
	bool flush_failed;      /* last opportunistic flush failed; back off */
	uint32_t last_write_at; /* CLINT tick of last write activity */
	bool seek_pending;
	uint32_t seek_event_at;
	bool load_failed;
	bool trace;
} floppy_mgr_t;

static floppy_mgr_t mgr;

static char const *const fresult_names[] =
{ "FR_OK", "FR_DISK_ERR", "FR_INT_ERR", "FR_NOT_READY", "FR_NO_FILE",
		"FR_NO_PATH", "FR_INVALID_NAME", "FR_DENIED", "FR_EXIST",
		"FR_INVALID_OBJECT", "FR_WRITE_PROTECTED", "FR_INVALID_DRIVE",
		"FR_NOT_ENABLED", "FR_NO_FILESYSTEM", "FR_MKFS_ABORTED", "FR_TIMEOUT",
		"FR_LOCKED", "FR_NOT_ENOUGH_CORE", "FR_TOO_MANY_OPEN_FILES",
		"FR_INVALID_PARAMETER" };

char const *floppy_fresult_str(FRESULT const res)
{
	if ((unsigned) res < sizeof fresult_names / sizeof fresult_names[0])
	{
		return fresult_names[res];
	}
	return "FR_?";
}

static uint32_t now_ticks(void)
{
	return clint_getTimeLow(BSP_CLINT);
}

static uint32_t drive_reg_addr(uint8_t const drv_idx)
{
	return (drv_idx == 0u) ? FLOPPY_DRIVE0 : FLOPPY_DRIVE1;
}

static char ascii_lower(char const c)
{
	if ((c >= 'A') && (c <= 'Z'))
	{
		return (char) (c + ('a' - 'A'));
	}
	return c;
}

static bool streq_ci(char const *a, char const *b)
{
	while ((*a != '\0') && (*b != '\0'))
	{
		if (ascii_lower(*a) != ascii_lower(*b))
		{
			return false;
		}
		a++;
		b++;
	}
	return (*a == '\0') && (*b == '\0');
}

static char const *strip_leading_slash(char const *const path)
{
	if ((path != NULL) && (path[0] == '/'))
	{
		return path + 1;
	}
	return path;
}

static char const *ds_layout_str(osi_ds_layout_t const layout)
{
	if (layout == OSI_DS_CYL_INTERLEAVED)
	{
		return "cyl-int";
	}
	if (layout == OSI_DS_SIDE_SEQ)
	{
		return "side-seq";
	}
	return "ss";
}

static char const *cfg_type_str(int8_t const hint_8inch)
{
	if (hint_8inch == 0)
	{
		return "525";
	}
	if (hint_8inch == 1)
	{
		return "8";
	}
	return "auto";
}

static char const *cfg_sides_str(uint8_t const hint_sides)
{
	if (hint_sides == 1u)
	{
		return "1";
	}
	if (hint_sides == 2u)
	{
		return "2";
	}
	return "auto";
}

static char const *cfg_boot_menu_str(floppy_boot_mode_t const mode)
{
	if (mode == FLOPPY_BOOT_ON)
	{
		return "on";
	}
	if (mode == FLOPPY_BOOT_OFF)
	{
		return "off";
	}
	return "auto";
}

static bool fatfs_read_at(void *const ctx, uint32_t const offset,
		uint8_t *const buf, size_t const len)
{
	FIL *const fp = (FIL *) ctx;
	if (f_lseek(fp, offset) != FR_OK)
	{
		return false;
	}
	UINT br = 0u;
	FRESULT const res = f_read(fp, buf, (UINT) len, &br);
	return (res == FR_OK) && (br == (UINT) len);
}

static bool fatfs_write_at(void *const ctx, uint32_t const offset,
		uint8_t const *const buf, size_t const len)
{
	FIL *const fp = (FIL *) ctx;
	if (f_lseek(fp, offset) != FR_OK)
	{
		return false;
	}
	UINT bw = 0u;
	FRESULT const res = f_write(fp, buf, (UINT) len, &bw);
	return (res == FR_OK) && (bw == (UINT) len);
}

static void apb_write_word(void *const ctx, uint32_t const word)
{
	(void) ctx;
	write_u32(word, FLOPPY_BUFDATA);
}

static uint32_t apb_read_word(void *const ctx)
{
	(void) ctx;
	return read_u32(FLOPPY_BUFDATA);
}

static uint32_t drive_reg_val(floppy_slot_t const *const slot, bool const valid)
{
	uint32_t v = 0u;
	if (slot->mounted)
	{
		v |= FLOPPY_DRV_MOUNTED;
	}
	if (!slot->mounted || slot->wp)
	{
		v |= FLOPPY_DRV_WP;
	}
	if (slot->mounted && valid)
	{
		v |= FLOPPY_DRV_VALID;
	}
	return v;
}

static void apply_ctrl_regs(bool const enable)
{
	uint32_t ctrl = 0u;
	if (enable)
	{
		ctrl |= FLOPPY_CTRL_EN;
	}
	if (mgr.ctrl_8inch)
	{
		ctrl |= FLOPPY_CTRL_8INCH;
	}
	if (mgr.ctrl_ds)
	{
		ctrl |= FLOPPY_CTRL_DS;
	}
	write_u32(mgr.track_len, FLOPPY_TRACKLEN);
	write_u32(ctrl, FLOPPY_CTRL);
}

static void update_ctrl_for_drive(floppy_slot_t const *const slot)
{
	bool const want_8inch = slot->geom.is_8inch;
	uint32_t const want_len = slot->geom.bit_track_len;
	bool const want_ds = (mgr.cfg_sides == 2u)
			|| (mgr.drives[0].mounted && (mgr.drives[0].geom.sides > 1u))
			|| (mgr.drives[1].mounted && (mgr.drives[1].geom.sides > 1u));

	if ((want_8inch != mgr.ctrl_8inch) || (want_ds != mgr.ctrl_ds)
			|| (want_len != mgr.track_len))
	{
		mgr.ctrl_8inch = want_8inch;
		mgr.ctrl_ds = want_ds;
		mgr.track_len = want_len;
		apply_ctrl_regs(true);
	}
}

static bool stream_track_to_bram(floppy_slot_t *const slot, uint8_t const track,
		uint8_t const side, osi_encode_stats_t *const stats_out)
{
	write_u32(0u, FLOPPY_BUFADDR);

	if ((track >= slot->geom.tracks) || (side >= slot->geom.sides))
	{
		osi_disk_encode_track(&slot->geom, track, NULL, NULL, 0u,
				apb_write_word, NULL, stats_out);
		return true;
	}

	uint32_t const offset = osi_disk_track_offset(&slot->geom, track, side);
	bool const ok = osi_disk_encode_track(&slot->geom, track, fatfs_read_at,
			&slot->file, offset, apb_write_word, NULL, stats_out);
	if (!ok)
	{
		xprintf("[fdc] SD read error: '%s' trk=%u side=%u\n", slot->path,
				(unsigned) track, (unsigned) side);
	}
	return ok;
}

static bool flush_dirty_track(bool const force)
{
	uint32_t const st0 = read_u32(FLOPPY_STATUS);
	if ((st0 & FLOPPY_EV_WRITTEN) != 0u)
	{
		mgr.track_dirty = true;
		mgr.last_write_at = now_ticks();
	}

	if (!mgr.track_dirty)
	{
		return true;
	}

	if (mgr.loaded_drive < 0)
	{
		mgr.track_dirty = false;
		mgr.flush_failed = false;
		return true;
	}

	floppy_slot_t *const slot = &mgr.drives[mgr.loaded_drive];
	if (!slot->mounted || slot->wp)
	{
		mgr.track_dirty = false;
		mgr.flush_failed = false;
		return true;
	}

	if ((mgr.loaded_track >= slot->geom.tracks)
			|| (mgr.loaded_side >= slot->geom.sides))
	{
		xprintf("[fdc] write ignored: d%d t%u s%u outside image geometry\n",
				(int) mgr.loaded_drive, (unsigned) mgr.loaded_track,
				(unsigned) mgr.loaded_side);
		mgr.track_dirty = false;
		mgr.flush_failed = false;
		return true;
	}

	if (!board_card_present())
	{
		xprintf("[fdc] card removed; unsaved track d%d t%u s%u lost\n",
				(int) mgr.loaded_drive, (unsigned) mgr.loaded_track,
				(unsigned) mgr.loaded_side);
		mgr.track_dirty = false;
		mgr.flush_failed = false;
		return false;
	}

	if (!force && ((st0 & FLOPPY_ST_WRITE_EN) != 0u))
	{
		mgr.last_write_at = now_ticks();
		return true;
	}

	/*
	 * Clear EV_WRITTEN before reading BRAM so any write occurring concurrently
	 * with this flush is detected afterwards and triggers a clean re-flush.
	 */
	write_u32(FLOPPY_EV_WRITTEN, FLOPPY_STATUS);
	write_u32(0u, FLOPPY_BUFADDR);

	uint32_t const offset = osi_disk_track_offset(&slot->geom, mgr.loaded_track,
			mgr.loaded_side);
	osi_decode_stats_t dstats;
	bool const dec_ok = osi_disk_decode_track(&slot->geom, apb_read_word, NULL,
			fatfs_write_at, &slot->file, offset, &dstats);
	FRESULT const sres = dec_ok ? f_sync(&slot->file) : FR_DISK_ERR;

	if (!dec_ok || (sres != FR_OK))
	{
		xprintf("[fdc] SD write error: '%s' trk=%u side=%u (%s)\n", slot->path,
				(unsigned) mgr.loaded_track, (unsigned) mgr.loaded_side,
				floppy_fresult_str(sres));
		if (force)
		{
			mgr.track_dirty = false;
			mgr.flush_failed = false;
		}
		else
		{
			mgr.flush_failed = true;
			mgr.last_write_at = now_ticks();
		}
		return false;
	}

	slot->tracks_saved++;
	mgr.flush_failed = false;

	uint32_t const st1 = read_u32(FLOPPY_STATUS);
	if (!force && ((st1 & (FLOPPY_EV_WRITTEN | FLOPPY_ST_WRITE_EN)) != 0u))
	{
		/* C1P wrote again during flush: stay dirty for a clean pass */
		mgr.track_dirty = true;
		mgr.last_write_at = now_ticks();
	}
	else
	{
		mgr.track_dirty = false;
	}

	if (mgr.trace)
	{
		xprintf("[fdc] SAVE d%d t%u s%u: %s bytes=%u fe=%u pe=%u%s\n",
				(int) mgr.loaded_drive, (unsigned) mgr.loaded_track,
				(unsigned) mgr.loaded_side, dstats.blank ? "blank" : "data",
				(unsigned) dstats.bytes_decoded,
				(unsigned) dstats.framing_errors,
				(unsigned) dstats.parity_errors,
				dstats.truncated ? " TRUNC" : "");
	}
	return true;
}

static void load_active_track(void)
{
	/* Never overwrite a modified track in BRAM without saving it first */
	(void) flush_dirty_track(true);

	for (uint32_t attempt = 0u; attempt < MAX_LOAD_RETRIES; attempt++)
	{
		uint32_t const st0 = read_u32(FLOPPY_STATUS);
		uint8_t const drv_idx = ((st0 & FLOPPY_ST_CUR_DRIVE) != 0u) ? 1u : 0u;
		uint8_t const side = ((st0 & FLOPPY_ST_CUR_SIDE) != 0u) ? 1u : 0u;
		bool const use_vboot = (drv_idx == 0u) && mgr.vboot_active;
		floppy_slot_t *const slot = &mgr.drives[drv_idx];
		if (!use_vboot && !slot->mounted)
		{
			return;
		}

		uint32_t const drv_reg0 = read_u32(drive_reg_addr(drv_idx));
		uint8_t const track = (uint8_t) ((drv_reg0 >> FLOPPY_DRV_TRACK_SHIFT)
				& FLOPPY_DRV_TRACK_MASK);

		/* Clear events BEFORE reading SD so any mid-load step is caught */
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);

		if (use_vboot)
		{
			if (mgr.ctrl_8inch || (mgr.track_len != FLOPPY_TRACKLEN_525))
			{
				mgr.ctrl_8inch = false;
				mgr.track_len = FLOPPY_TRACKLEN_525;
				apply_ctrl_regs(true);
			}
			write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP, FLOPPY_DRIVE0);
			write_u32(0u, FLOPPY_BUFADDR);
			if (track == 0u)
			{
				osi_disk_encode_vboot_track(apb_write_word, NULL);
			}
			else
			{
				osi_disk_encode_blank(FLOPPY_TRACKLEN_525, apb_write_word,
						NULL);
			}

			uint32_t const st1 = read_u32(FLOPPY_STATUS);
			uint8_t const drv1 = ((st1 & FLOPPY_ST_CUR_DRIVE) != 0u) ? 1u : 0u;
			uint32_t const drv_reg1 = read_u32(FLOPPY_DRIVE0);
			uint8_t const track1 = (uint8_t) ((drv_reg1 >> FLOPPY_DRV_TRACK_SHIFT)
					& FLOPPY_DRV_TRACK_MASK);
			if (((st1 & (FLOPPY_EV_TRACK | FLOPPY_EV_DRIVE)) != 0u)
					|| (drv1 != 0u) || (track1 != track))
			{
				continue;
			}

			write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP | FLOPPY_DRV_VALID,
					FLOPPY_DRIVE0);
			mgr.loaded_drive = -1;
			mgr.track_dirty = false;
			mgr.flush_failed = false;
			mgr.load_failed = false;
			return;
		}

		update_ctrl_for_drive(slot);

		/* Keep TRACK_VALID clear while refilling BRAM (drive sends idle '1') */
		write_u32(drive_reg_val(slot, false), drive_reg_addr(drv_idx));

		osi_encode_stats_t estats;
		bool const ok = stream_track_to_bram(slot, track, side, &estats);
		if (!ok)
		{
			mgr.load_failed = true;
			return;
		}

		/* Verify head/drive/side did not move while reading from microSD */
		uint32_t const st1 = read_u32(FLOPPY_STATUS);
		uint8_t const drv1 = ((st1 & FLOPPY_ST_CUR_DRIVE) != 0u) ? 1u : 0u;
		uint8_t const side1 = ((st1 & FLOPPY_ST_CUR_SIDE) != 0u) ? 1u : 0u;
		uint32_t const drv_reg1 = read_u32(drive_reg_addr(drv1));
		uint8_t const track1 = (uint8_t) ((drv_reg1 >> FLOPPY_DRV_TRACK_SHIFT)
				& FLOPPY_DRV_TRACK_MASK);

		if (((st1 & (FLOPPY_EV_TRACK | FLOPPY_EV_DRIVE | FLOPPY_EV_SIDE)) != 0u)
				|| (drv1 != drv_idx) || (side1 != side) || (track1 != track))
		{
			continue;
		}

		write_u32(drive_reg_val(slot, true), drive_reg_addr(drv_idx));
		mgr.loaded_drive = (int8_t) drv_idx;
		mgr.loaded_track = track;
		mgr.loaded_side = side;
		mgr.track_dirty = false;
		mgr.flush_failed = false;
		mgr.load_failed = false;
		slot->tracks_loaded++;

		if (mgr.trace)
		{
			xprintf("[fdc] LOAD d%u t%u s%u: kind=%u sec=%u bytes=%u%s\n",
					(unsigned) drv_idx, (unsigned) track, (unsigned) side,
					(unsigned) estats.kind, (unsigned) estats.sectors,
					(unsigned) estats.bytes_encoded,
					estats.truncated ? " TRUNC" : "");
		}
		return;
	}

	/* Still stepping rapidly: yield to main loop and retry shortly */
	mgr.seek_pending = true;
	mgr.seek_event_at = now_ticks();
}

static bool vboot_should_be_active(void)
{
	if (mgr.vboot_suppressed || (mgr.cfg_boot_menu == FLOPPY_BOOT_OFF))
	{
		return false;
	}
	if (!mgr.drives[0].mounted)
	{
		return true;
	}
	return (mgr.cfg_boot_menu == FLOPPY_BOOT_ON) && mgr.vboot_override;
}

static void sync_vboot_state(void)
{
	bool const want = vboot_should_be_active();
	if (want)
	{
		if (!mgr.vboot_active)
		{
			if (mgr.loaded_drive == 0)
			{
				(void) flush_dirty_track(true);
				mgr.loaded_drive = -1;
			}
			mgr.vboot_active = true;
			if (!mgr.drives[1].mounted)
			{
				mgr.ctrl_ds = (mgr.cfg_sides == 2u);
			}
			mgr.ctrl_8inch = false;
			mgr.track_len = FLOPPY_TRACKLEN_525;
			write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP, FLOPPY_DRIVE0);
			apply_ctrl_regs(true);

			uint32_t const st = read_u32(FLOPPY_STATUS);
			if ((st & FLOPPY_ST_CUR_DRIVE) == 0u)
			{
				mgr.seek_pending = false;
				mgr.load_failed = false;
				load_active_track();
			}
		}
		return;
	}

	if (!mgr.vboot_active)
	{
		return;
	}
	mgr.vboot_active = false;

	if (mgr.drives[0].mounted)
	{
		update_ctrl_for_drive(&mgr.drives[0]);
		write_u32(drive_reg_val(&mgr.drives[0], false), FLOPPY_DRIVE0);
		uint32_t const st = read_u32(FLOPPY_STATUS);
		if ((st & FLOPPY_ST_CUR_DRIVE) == 0u)
		{
			mgr.seek_pending = false;
			mgr.load_failed = false;
			load_active_track();
		}
	}
	else
	{
		write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE0);
		if (!mgr.drives[1].mounted)
		{
			mgr.seek_pending = false;
			mgr.load_failed = false;
			write_u32(0u, FLOPPY_CTRL);
			write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
		}
	}
}

void floppy_mgr_init(void)
{
	memset(&mgr, 0, sizeof mgr);
	mgr.drives[0].wp = true;
	mgr.drives[1].wp = true;
	mgr.cfg_8inch = -1;
	mgr.cfg_sides = 0u;
	mgr.cfg_boot_menu = FLOPPY_BOOT_AUTO;
	mgr.track_len = FLOPPY_TRACKLEN_525;
	mgr.loaded_drive = -1;

	write_u32(0u, FLOPPY_CTRL);
	write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE0);
	write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE1);
	write_u32(FLOPPY_TRACKLEN_525, FLOPPY_TRACKLEN);
	write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
}

bool floppy_mgr_mount(uint8_t const drv_idx, char const *const filename,
		int8_t const hint_8inch, uint8_t const hint_sides, int8_t const hint_wp)
{
	if ((drv_idx >= FLOPPY_NUM_DRIVES) || (filename == NULL))
	{
		return false;
	}

	char const *const clean = strip_leading_slash(filename);
	size_t const len = strlen(clean);
	if ((len == 0u) || (len >= FLOPPY_NAME_MAX))
	{
		flash_puts("Image filename empty or too long");
		return false;
	}

	uint8_t const other = (drv_idx == 0u) ? 1u : 0u;
	if (mgr.drives[other].mounted && streq_ci(mgr.drives[other].path, clean))
	{
		xprintf("DRIVE%u: '%s' is already mounted on DRIVE%u\n",
				(unsigned) drv_idx, clean, (unsigned) other);
		return false;
	}

	floppy_slot_t *const slot = &mgr.drives[drv_idx];

	/* Flush and close any previously mounted image in this slot first */
	if (slot->mounted)
	{
		floppy_mgr_unmount(drv_idx);
	}

	bool wp = (hint_wp > 0);
	bool fell_back_ro = false;
	FRESULT res;
	if (wp)
	{
		res = f_open(&slot->file, clean, FA_READ);
	}
	else
	{
		res = f_open(&slot->file, clean, FA_READ | FA_WRITE);
		if ((res == FR_DENIED) && (hint_wp < 0))
		{
			res = f_open(&slot->file, clean, FA_READ);
			if (res == FR_OK)
			{
				wp = true;
				fell_back_ro = true;
			}
		}
	}
	if (res != FR_OK)
	{
		xprintf("DRIVE%u: cannot open '%s': %s\n", (unsigned) drv_idx, clean,
				floppy_fresult_str(res));
		return false;
	}

	uint32_t const fsize = (uint32_t) f_size(&slot->file);
	int8_t const eff_8inch = (hint_8inch >= 0) ? hint_8inch : mgr.cfg_8inch;
	uint8_t const eff_sides = (hint_sides != 0u) ? hint_sides : mgr.cfg_sides;

	osi_geom_t geom;
	if (!osi_disk_detect_geom(clean, fsize, fatfs_read_at, &slot->file,
			eff_8inch, eff_sides, &geom))
	{
		f_close(&slot->file);
		xprintf("DRIVE%u: unrecognized OSI image '%s' (%lu bytes)\n",
				(unsigned) drv_idx, clean, (unsigned long) fsize);
		return false;
	}

	memcpy(slot->path, clean, len + 1u);
	slot->geom = geom;
	slot->mounted = true;
	slot->wp = wp;
	slot->tracks_loaded = 0u;
	slot->tracks_saved = 0u;

	if (mgr.drives[other].mounted
			&& (mgr.drives[other].geom.is_8inch != geom.is_8inch))
	{
		flash_puts("Note: drive0 and drive1 differ in 5.25\"/8\" speed; "
				"bus clock follows active drive");
	}
	if (fell_back_ro)
	{
		xprintf("Note: '%s' is read-only on SD; mounted write-protected\n",
				slot->path);
	}

	/* Configure controller & mark drive mounted */
	if (drv_idx == 0u)
	{
		mgr.vboot_override = false;
		mgr.vboot_active = false;
		mgr.vboot_suppressed = false;
	}
	mgr.ctrl_ds = (mgr.cfg_sides == 2u)
			|| (mgr.drives[0].mounted && (mgr.drives[0].geom.sides > 1u))
			|| (mgr.drives[1].mounted && (mgr.drives[1].geom.sides > 1u));
	if (!mgr.drives[other].mounted)
	{
		mgr.ctrl_8inch = geom.is_8inch;
		mgr.track_len = geom.bit_track_len;
	}

	write_u32(drive_reg_val(slot, false), drive_reg_addr(drv_idx));
	apply_ctrl_regs(true);

	xprintf("DRIVE%u: mounted '%s' (%s %s, %u trk, %u B/trk%s%s, %s)\n",
			(unsigned) drv_idx, slot->path, geom.is_8inch ? "8\"" : "5.25\"",
			(geom.sides > 1u) ? "DS" : "SS", (unsigned) geom.tracks,
			(unsigned) geom.raw_track_bytes,
			(geom.sides > 1u) ? ", " : "",
			(geom.sides > 1u) ? ds_layout_str(geom.ds_layout) : "",
			slot->wp ? "RO" : "RW");

	/* Preload active track immediately if this drive is currently selected */
	uint32_t const st = read_u32(FLOPPY_STATUS);
	uint8_t const cur_drv = ((st & FLOPPY_ST_CUR_DRIVE) != 0u) ? 1u : 0u;
	if (cur_drv == drv_idx)
	{
		mgr.seek_pending = false;
		mgr.load_failed = false;
		load_active_track();
	}
	return true;
}

bool floppy_mgr_set_wp(uint8_t const drv_idx, bool const wp)
{
	if (drv_idx >= FLOPPY_NUM_DRIVES)
	{
		return false;
	}

	floppy_slot_t *const slot = &mgr.drives[drv_idx];
	if (!slot->mounted)
	{
		xprintf("DRIVE%u: no image mounted\n", (unsigned) drv_idx);
		return false;
	}

	if (slot->wp == wp)
	{
		xprintf("DRIVE%u: WP %s (%s)\n", (unsigned) drv_idx,
				wp ? "ON" : "OFF", wp ? "RO" : "RW");
		return true;
	}

	uint32_t const reg_addr = drive_reg_addr(drv_idx);
	bool const was_valid = (read_u32(reg_addr) & FLOPPY_DRV_VALID) != 0u;

	if (wp)
	{
		/* Stop further C1P writes, then flush dirty track before RO */
		write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP, reg_addr);
		if (mgr.loaded_drive == (int8_t) drv_idx)
		{
			(void) flush_dirty_track(true);
		}
	}

	f_close(&slot->file);
	FRESULT const res = f_open(&slot->file, slot->path,
			wp ? FA_READ : (FA_READ | FA_WRITE));
	if (res != FR_OK)
	{
		xprintf("DRIVE%u: reopen '%s' failed: %s\n", (unsigned) drv_idx,
				slot->path, floppy_fresult_str(res));
		if (wp || (f_open(&slot->file, slot->path, FA_READ) != FR_OK))
		{
			slot->mounted = false;
			floppy_mgr_unmount(drv_idx);
		}
		return false;
	}
	slot->wp = wp;

	/* Preserve TRACK_VALID only if still valid and owned by this drive */
	bool const keep_valid = was_valid && (mgr.loaded_drive == (int8_t) drv_idx);
	write_u32(drive_reg_val(slot, keep_valid), reg_addr);
	xprintf("DRIVE%u: WP %s (%s)\n", (unsigned) drv_idx,
			slot->wp ? "ON" : "OFF", slot->wp ? "RO" : "RW");
	return true;
}

bool floppy_mgr_get_wp(uint8_t const drv_idx)
{
	if ((drv_idx >= FLOPPY_NUM_DRIVES) || !mgr.drives[drv_idx].mounted)
	{
		return true;
	}
	return mgr.drives[drv_idx].wp;
}

bool floppy_mgr_flush(void)
{
	return flush_dirty_track(true);
}

void floppy_mgr_unmount(uint8_t const drv_idx)
{
	if (drv_idx >= FLOPPY_NUM_DRIVES)
	{
		return;
	}

	floppy_slot_t *const slot = &mgr.drives[drv_idx];
	if (slot->mounted)
	{
		/* Freeze BRAM before flushing so C1P cannot write during close */
		write_u32(FLOPPY_DRV_WP, drive_reg_addr(drv_idx));
		if (mgr.loaded_drive == (int8_t) drv_idx)
		{
			(void) flush_dirty_track(true);
		}
		f_close(&slot->file);
		slot->mounted = false;
		slot->wp = true;
		slot->path[0] = '\0';
		slot->tracks_loaded = 0u;
		slot->tracks_saved = 0u;
	}
	else
	{
		write_u32(FLOPPY_DRV_WP, drive_reg_addr(drv_idx));
	}

	if (mgr.loaded_drive == (int8_t) drv_idx)
	{
		mgr.loaded_drive = -1;
		mgr.track_dirty = false;
		mgr.flush_failed = false;
	}

	bool const any_mounted = mgr.drives[0].mounted || mgr.drives[1].mounted;
	mgr.ctrl_ds = (mgr.cfg_sides == 2u)
			|| (mgr.drives[0].mounted && (mgr.drives[0].geom.sides > 1u))
			|| (mgr.drives[1].mounted && (mgr.drives[1].geom.sides > 1u));
	if (!any_mounted)
	{
		mgr.seek_pending = false;
		mgr.load_failed = false;
		write_u32(0u, FLOPPY_CTRL);
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
	}
	else
	{
		uint8_t const other = (drv_idx == 0u) ? 1u : 0u;
		mgr.ctrl_8inch = mgr.drives[other].geom.is_8inch;
		mgr.track_len = mgr.drives[other].geom.bit_track_len;
		apply_ctrl_regs(true);
	}

	if (drv_idx == 0u)
	{
		sync_vboot_state();
	}
}

void floppy_mgr_unmount_all(void)
{
	/* Disable drives first so C1P stops writing, then flush dirty BRAM */
	write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE0);
	write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE1);
	(void) flush_dirty_track(true);

	for (uint8_t i = 0u; i < FLOPPY_NUM_DRIVES; i++)
	{
		if (mgr.drives[i].mounted)
		{
			f_close(&mgr.drives[i].file);
			mgr.drives[i].mounted = false;
			mgr.drives[i].wp = true;
			mgr.drives[i].path[0] = '\0';
			mgr.drives[i].tracks_loaded = 0u;
			mgr.drives[i].tracks_saved = 0u;
		}
	}
	mgr.loaded_drive = -1;
	mgr.track_dirty = false;
	mgr.flush_failed = false;
	mgr.seek_pending = false;
	mgr.load_failed = false;
	mgr.vboot_active = false;
	mgr.vboot_override = false;
	write_u32(0u, FLOPPY_CTRL);
	write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
}

/* ---- /c1p_floppy.cfg parser & writer -------------------------------------- */

static char *trim_ws(char *s)
{
	while ((*s == ' ') || (*s == '\t'))
	{
		s++;
	}
	size_t len = strlen(s);
	while ((len > 0u) && ((s[len - 1u] == ' ') || (s[len - 1u] == '\t')
			|| (s[len - 1u] == '\r') || (s[len - 1u] == '\n')))
	{
		len--;
		s[len] = '\0';
	}
	return s;
}

static bool parse_type_value(char const *const val, int8_t *const out)
{
	if (streq_ci(val, "auto"))
	{
		*out = -1;
		return true;
	}
	if (streq_ci(val, "525") || streq_ci(val, "5.25"))
	{
		*out = 0;
		return true;
	}
	if (streq_ci(val, "8") || streq_ci(val, "8inch"))
	{
		*out = 1;
		return true;
	}
	return false;
}

static bool parse_sides_value(char const *const val, uint8_t *const out)
{
	if (streq_ci(val, "auto"))
	{
		*out = 0u;
		return true;
	}
	if (streq_ci(val, "1") || streq_ci(val, "ss"))
	{
		*out = 1u;
		return true;
	}
	if (streq_ci(val, "2") || streq_ci(val, "ds"))
	{
		*out = 2u;
		return true;
	}
	return false;
}

static bool parse_wp_value(char const *const val, int8_t *const out)
{
	if (streq_ci(val, "on") || streq_ci(val, "1") || streq_ci(val, "ro")
			|| streq_ci(val, "true") || streq_ci(val, "yes"))
	{
		*out = 1;
		return true;
	}
	if (streq_ci(val, "off") || streq_ci(val, "0") || streq_ci(val, "rw")
			|| streq_ci(val, "false") || streq_ci(val, "no"))
	{
		*out = 0;
		return true;
	}
	return false;
}

static bool parse_boot_menu_value(char const *const val,
		floppy_boot_mode_t *const out)
{
	if (streq_ci(val, "auto"))
	{
		*out = FLOPPY_BOOT_AUTO;
		return true;
	}
	if (streq_ci(val, "on") || streq_ci(val, "1") || streq_ci(val, "true")
			|| streq_ci(val, "yes"))
	{
		*out = FLOPPY_BOOT_ON;
		return true;
	}
	if (streq_ci(val, "off") || streq_ci(val, "0") || streq_ci(val, "false")
			|| streq_ci(val, "no"))
	{
		*out = FLOPPY_BOOT_OFF;
		return true;
	}
	return false;
}

static char const *const rtc_pin_names[] =
{ "ca1", "ca2", "cb1", "cb2" };

static char const *const rtc_irq_names[] =
{ "irqa", "irqb" };

static char const *const rtc_irq_mode_names[] =
{ "off", "irq", "nmi", "both" };

static char const *rtc_irq_mode_str(uint8_t const mode)
{
	if (mode < (sizeof rtc_irq_mode_names / sizeof rtc_irq_mode_names[0]))
	{
		return rtc_irq_mode_names[mode];
	}
	return "off";
}

static void format_rtc_rate(uint32_t const ticks, char *const buf)
{
	if (ticks == 0u)
	{
		memcpy(buf, "off", 4u);
		return;
	}
	uint32_t val = ticks;
	char const *unit = "us";
	if ((ticks % 1000000u) == 0u)
	{
		val = ticks / 1000000u;
		unit = "s";
	}
	else if ((ticks % 1000u) == 0u)
	{
		val = ticks / 1000u;
		unit = "ms";
	}

	char tmp[12];
	size_t n = 0u;
	do
	{
		tmp[n++] = (char) ('0' + (val % 10u));
		val /= 10u;
	} while (val != 0u);

	size_t pos = 0u;
	while (n > 0u)
	{
		buf[pos++] = tmp[--n];
	}
	while (*unit != '\0')
	{
		buf[pos++] = *unit++;
	}
	buf[pos] = '\0';
}

bool floppy_mgr_parse_rtc_rate(char const *const val, uint32_t *const out_ticks)
{
	if (streq_ci(val, "off") || streq_ci(val, "0") || streq_ci(val, "none"))
	{
		*out_ticks = 0u;
		return true;
	}

	char const *p = val;
	uint32_t n = 0u;
	bool has_digit = false;
	while ((*p >= '0') && (*p <= '9'))
	{
		has_digit = true;
		uint32_t const d = (uint32_t) (*p - '0');
		if (n > ((FLOPPY_RTC_MAX_RELOAD - d) / 10u))
		{
			return false;
		}
		n = (n * 10u) + d;
		p++;
	}
	if (!has_digit || (n == 0u))
	{
		return false;
	}

	uint32_t ticks = 0u;
	if ((*p == '\0') || streq_ci(p, "us"))
	{
		ticks = n;
	}
	else if (streq_ci(p, "ms"))
	{
		if (n > (FLOPPY_RTC_MAX_RELOAD / 1000u))
		{
			return false;
		}
		ticks = n * 1000u;
	}
	else if (streq_ci(p, "s"))
	{
		if (n > (FLOPPY_RTC_MAX_RELOAD / 1000000u))
		{
			return false;
		}
		ticks = n * 1000000u;
	}
	else if (streq_ci(p, "hz"))
	{
		if (n > 500000u)
		{
			return false;
		}
		ticks = (1000000u + (n / 2u)) / n;
	}
	else
	{
		return false;
	}

	if ((ticks < FLOPPY_RTC_MIN_RELOAD) || (ticks > FLOPPY_RTC_MAX_RELOAD))
	{
		return false;
	}
	*out_ticks = ticks;
	return true;
}

bool floppy_mgr_parse_rtc_irq_mode(char const *const val,
		uint8_t *const out_mode)
{
	if (streq_ci(val, "off") || streq_ci(val, "0") || streq_ci(val, "none"))
	{
		*out_mode = FLOPPY_RTC_IRQ_OFF;
		return true;
	}
	if (streq_ci(val, "irq"))
	{
		*out_mode = FLOPPY_RTC_IRQ_IRQ;
		return true;
	}
	if (streq_ci(val, "nmi"))
	{
		*out_mode = FLOPPY_RTC_IRQ_NMI;
		return true;
	}
	if (streq_ci(val, "both"))
	{
		*out_mode = FLOPPY_RTC_IRQ_BOTH;
		return true;
	}
	return false;
}

static void apply_rtc_regs(void)
{
	bool any = (mgr.rtc_irq_mode[0] != 0u) || (mgr.rtc_irq_mode[1] != 0u);
	for (uint8_t i = 0u; i < 4u; i++)
	{
		write_u32(mgr.rtc_reload[i], FLOPPY_RTC_CH_REG(i));
		if (mgr.rtc_reload[i] != 0u)
		{
			any = true;
		}
	}

	uint32_t v = 0u;
	if (any)
	{
		v |= FLOPPY_RTC_EN;
	}
	if (mgr.rtc_clk_real)
	{
		v |= FLOPPY_RTC_CLK_REAL;
	}
	v |= ((uint32_t) mgr.rtc_irq_mode[0] & FLOPPY_RTC_IRQ_MASK)
			<< FLOPPY_RTC_IRQA_SHIFT;
	v |= ((uint32_t) mgr.rtc_irq_mode[1] & FLOPPY_RTC_IRQ_MASK)
			<< FLOPPY_RTC_IRQB_SHIFT;
	write_u32(v, FLOPPY_RTC_CTRL);
}

void floppy_mgr_set_rtc_clock(bool const real_clock)
{
	mgr.rtc_clk_real = real_clock;
	apply_rtc_regs();
	xprintf("RTC clock = %s (use 'fdc save' to persist)\n",
			real_clock ? "real" : "phi2");
}

void floppy_mgr_set_rtc_pin(uint8_t const pin_idx, uint32_t const ticks)
{
	if (pin_idx >= 4u)
	{
		return;
	}
	mgr.rtc_reload[pin_idx] = ticks;
	apply_rtc_regs();
	char rbuf[16];
	format_rtc_rate(ticks, rbuf);
	xprintf("RTC %s = %s (use 'fdc save' to persist)\n",
			rtc_pin_names[pin_idx], rbuf);
}

void floppy_mgr_set_rtc_irq_mode(uint8_t const irq_idx, uint8_t const mode)
{
	if ((irq_idx >= 2u) || (mode > FLOPPY_RTC_IRQ_BOTH))
	{
		return;
	}
	mgr.rtc_irq_mode[irq_idx] = mode;
	apply_rtc_regs();
	xprintf("RTC %s = %s (use 'fdc save' to persist)\n",
			rtc_irq_names[irq_idx], rtc_irq_mode_str(mode));
}

void floppy_mgr_rtc_off(void)
{
	for (uint8_t i = 0u; i < 4u; i++)
	{
		mgr.rtc_reload[i] = 0u;
	}
	mgr.rtc_irq_mode[0] = FLOPPY_RTC_IRQ_OFF;
	mgr.rtc_irq_mode[1] = FLOPPY_RTC_IRQ_OFF;
	apply_rtc_regs();
	flash_puts("RTC disabled (use 'fdc save' to persist)");
}

void floppy_mgr_print_rtc(void)
{
	uint32_t const reg = read_u32(FLOPPY_RTC_CTRL);
	char r0[16];
	char r1[16];
	char r2[16];
	char r3[16];
	format_rtc_rate(mgr.rtc_reload[0], r0);
	format_rtc_rate(mgr.rtc_reload[1], r1);
	format_rtc_rate(mgr.rtc_reload[2], r2);
	format_rtc_rate(mgr.rtc_reload[3], r3);
	xprintf("RTC:     en=%lu clk=%s irqa=%s irqb=%s\n",
			(reg & FLOPPY_RTC_EN) != 0u ? 1ul : 0ul,
			mgr.rtc_clk_real ? "real" : "phi2",
			rtc_irq_mode_str(mgr.rtc_irq_mode[0]),
			rtc_irq_mode_str(mgr.rtc_irq_mode[1]));
	xprintf("         ca1=%s ca2=%s cb1=%s cb2=%s\n", r0, r1, r2, r3);
	xprintf("         act: irqa=%lu irqb=%lu outs=0x%lX (ctrl=0x%08lX)\n",
			(reg & FLOPPY_RTC_IRQA_ACT) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_RTC_IRQB_ACT) != 0u ? 1ul : 0ul,
			(reg >> FLOPPY_RTC_OUTS_SHIFT) & FLOPPY_RTC_OUTS_MASK, reg);
}

void floppy_mgr_load_config(void)
{
	floppy_mgr_unmount_all();
	mgr.cfg_8inch = -1;
	mgr.cfg_sides = 0u;
	mgr.cfg_boot_menu = FLOPPY_BOOT_AUTO;
	for (uint8_t i = 0u; i < 4u; i++)
	{
		mgr.rtc_reload[i] = 0u;
	}
	mgr.rtc_clk_real = false;
	mgr.rtc_irq_mode[0] = FLOPPY_RTC_IRQ_OFF;
	mgr.rtc_irq_mode[1] = FLOPPY_RTC_IRQ_OFF;
	mgr.vboot_suppressed = false;
	apply_rtc_regs();

	FIL cfg_file;
	FRESULT const res = f_open(&cfg_file, FLOPPY_CFG_PATH, FA_READ);
	if (res == FR_NO_FILE)
	{
		flash_puts("No " FLOPPY_CFG_PATH " (no disk images auto-mounted)");
		sync_vboot_state();
		return;
	}
	if (res != FR_OK)
	{
		xprintf("Cannot open %s: %s\n", FLOPPY_CFG_PATH,
				floppy_fresult_str(res));
		sync_vboot_state();
		return;
	}

	char buf[CFG_BUF_SIZE];
	UINT br = 0u;
	FRESULT const rres = f_read(&cfg_file, buf, sizeof buf - 1u, &br);
	f_close(&cfg_file);
	if (rres != FR_OK)
	{
		xprintf("Read error on %s: %s\n", FLOPPY_CFG_PATH,
				floppy_fresult_str(rres));
		return;
	}
	buf[br] = '\0';

	char d0_name[FLOPPY_NAME_MAX];
	char d1_name[FLOPPY_NAME_MAX];
	d0_name[0] = '\0';
	d1_name[0] = '\0';
	int8_t d0_wp = -1;
	int8_t d1_wp = -1;

	char *p = buf;
	while (*p != '\0')
	{
		char *const line = p;
		while ((*p != '\0') && (*p != '\n'))
		{
			p++;
		}
		if (*p == '\n')
		{
			*p = '\0';
			p++;
		}

		/* Strip '#' or ';' comments */
		char *scan = line;
		while (*scan != '\0')
		{
			if ((*scan == '#') || (*scan == ';'))
			{
				*scan = '\0';
				break;
			}
			scan++;
		}

		char *const trimmed = trim_ws(line);
		if (*trimmed == '\0')
		{
			continue;
		}

		char *const eq = strchr(trimmed, '=');
		if (eq == NULL)
		{
			continue;
		}
		*eq = '\0';
		char const *const key = trim_ws(trimmed);
		char const *const val = trim_ws(eq + 1);

		if (streq_ci(key, "drive0"))
		{
			size_t const vlen = strlen(val);
			if (vlen < sizeof d0_name)
			{
				memcpy(d0_name, val, vlen + 1u);
			}
		}
		else if (streq_ci(key, "drive1"))
		{
			size_t const vlen = strlen(val);
			if (vlen < sizeof d1_name)
			{
				memcpy(d1_name, val, vlen + 1u);
			}
		}
		else if (streq_ci(key, "wp0"))
		{
			int8_t v = -1;
			if (parse_wp_value(val, &v))
			{
				d0_wp = v;
			}
		}
		else if (streq_ci(key, "wp1"))
		{
			int8_t v = -1;
			if (parse_wp_value(val, &v))
			{
				d1_wp = v;
			}
		}
		else if (streq_ci(key, "type"))
		{
			int8_t v = -1;
			if (parse_type_value(val, &v))
			{
				mgr.cfg_8inch = v;
			}
		}
		else if (streq_ci(key, "sides"))
		{
			uint8_t v = 0u;
			if (parse_sides_value(val, &v))
			{
				mgr.cfg_sides = v;
			}
		}
		else if (streq_ci(key, "boot_menu") || streq_ci(key, "bootmenu"))
		{
			floppy_boot_mode_t v = FLOPPY_BOOT_AUTO;
			if (parse_boot_menu_value(val, &v))
			{
				mgr.cfg_boot_menu = v;
			}
		}
		else if (streq_ci(key, "rtc_clock"))
		{
			if (streq_ci(val, "real"))
			{
				mgr.rtc_clk_real = true;
			}
			else if (streq_ci(val, "phi2"))
			{
				mgr.rtc_clk_real = false;
			}
		}
		else if (streq_ci(key, "rtc_ca1"))
		{
			uint32_t v = 0u;
			if (floppy_mgr_parse_rtc_rate(val, &v))
			{
				mgr.rtc_reload[0] = v;
			}
		}
		else if (streq_ci(key, "rtc_ca2"))
		{
			uint32_t v = 0u;
			if (floppy_mgr_parse_rtc_rate(val, &v))
			{
				mgr.rtc_reload[1] = v;
			}
		}
		else if (streq_ci(key, "rtc_cb1"))
		{
			uint32_t v = 0u;
			if (floppy_mgr_parse_rtc_rate(val, &v))
			{
				mgr.rtc_reload[2] = v;
			}
		}
		else if (streq_ci(key, "rtc_cb2"))
		{
			uint32_t v = 0u;
			if (floppy_mgr_parse_rtc_rate(val, &v))
			{
				mgr.rtc_reload[3] = v;
			}
		}
		else if (streq_ci(key, "rtc_irqa"))
		{
			uint8_t v = 0u;
			if (floppy_mgr_parse_rtc_irq_mode(val, &v))
			{
				mgr.rtc_irq_mode[0] = v;
			}
		}
		else if (streq_ci(key, "rtc_irqb"))
		{
			uint8_t v = 0u;
			if (floppy_mgr_parse_rtc_irq_mode(val, &v))
			{
				mgr.rtc_irq_mode[1] = v;
			}
		}
	}

	apply_rtc_regs();
	xprintf("Loaded %s (type=%s, sides=%s, boot_menu=%s)\n", FLOPPY_CFG_PATH,
			cfg_type_str(mgr.cfg_8inch), cfg_sides_str(mgr.cfg_sides),
			cfg_boot_menu_str(mgr.cfg_boot_menu));
	if (d0_name[0] != '\0')
	{
		floppy_mgr_mount(0u, d0_name, -1, 0u, d0_wp);
	}
	if (d1_name[0] != '\0')
	{
		floppy_mgr_mount(1u, d1_name, -1, 0u, d1_wp);
	}
	if (mgr.cfg_boot_menu == FLOPPY_BOOT_ON)
	{
		mgr.vboot_override = true;
	}
	sync_vboot_state();
}

static bool append_str(char *const dst, size_t const cap, size_t *const pos,
		char const *const src)
{
	size_t const slen = strlen(src);
	if ((*pos + slen) >= cap)
	{
		return false;
	}
	memcpy(dst + *pos, src, slen);
	*pos += slen;
	dst[*pos] = '\0';
	return true;
}

bool floppy_mgr_save_config(void)
{
	char buf[CFG_BUF_SIZE];
	size_t pos = 0u;
	buf[0] = '\0';

	append_str(buf, sizeof buf, &pos,
			"# c1p_floppy auto-mount configuration\n");

	if (mgr.drives[0].mounted)
	{
		append_str(buf, sizeof buf, &pos, "drive0=");
		append_str(buf, sizeof buf, &pos, mgr.drives[0].path);
		append_str(buf, sizeof buf, &pos, "\nwp0=");
		append_str(buf, sizeof buf, &pos, mgr.drives[0].wp ? "on\n" : "off\n");
	}
	else
	{
		append_str(buf, sizeof buf, &pos, "#drive0=\n#wp0=off\n");
	}

	if (mgr.drives[1].mounted)
	{
		append_str(buf, sizeof buf, &pos, "drive1=");
		append_str(buf, sizeof buf, &pos, mgr.drives[1].path);
		append_str(buf, sizeof buf, &pos, "\nwp1=");
		append_str(buf, sizeof buf, &pos, mgr.drives[1].wp ? "on\n" : "off\n");
	}
	else
	{
		append_str(buf, sizeof buf, &pos, "#drive1=\n#wp1=off\n");
	}

	append_str(buf, sizeof buf, &pos, "type=");
	append_str(buf, sizeof buf, &pos, cfg_type_str(mgr.cfg_8inch));
	append_str(buf, sizeof buf, &pos, "\nsides=");
	append_str(buf, sizeof buf, &pos, cfg_sides_str(mgr.cfg_sides));
	append_str(buf, sizeof buf, &pos, "\nboot_menu=");
	append_str(buf, sizeof buf, &pos, cfg_boot_menu_str(mgr.cfg_boot_menu));
	append_str(buf, sizeof buf, &pos, "\nrtc_clock=");
	append_str(buf, sizeof buf, &pos, mgr.rtc_clk_real ? "real" : "phi2");
	for (uint8_t i = 0u; i < 4u; i++)
	{
		char rbuf[16];
		format_rtc_rate(mgr.rtc_reload[i], rbuf);
		append_str(buf, sizeof buf, &pos, "\nrtc_");
		append_str(buf, sizeof buf, &pos, rtc_pin_names[i]);
		append_str(buf, sizeof buf, &pos, "=");
		append_str(buf, sizeof buf, &pos, rbuf);
	}
	append_str(buf, sizeof buf, &pos, "\nrtc_irqa=");
	append_str(buf, sizeof buf, &pos, rtc_irq_mode_str(mgr.rtc_irq_mode[0]));
	append_str(buf, sizeof buf, &pos, "\nrtc_irqb=");
	append_str(buf, sizeof buf, &pos, rtc_irq_mode_str(mgr.rtc_irq_mode[1]));
	append_str(buf, sizeof buf, &pos, "\n");

	FIL cfg_file;
	FRESULT res = f_open(&cfg_file, FLOPPY_CFG_PATH,
			FA_CREATE_ALWAYS | FA_WRITE);
	if (res != FR_OK)
	{
		xprintf("Cannot create %s: %s\n", FLOPPY_CFG_PATH,
				floppy_fresult_str(res));
		return false;
	}

	UINT bw = 0u;
	res = f_write(&cfg_file, buf, (UINT) pos, &bw);
	FRESULT const cres = f_close(&cfg_file);
	if ((res != FR_OK) || (bw != (UINT) pos) || (cres != FR_OK))
	{
		xprintf("Write failed on %s: %s\n", FLOPPY_CFG_PATH,
				floppy_fresult_str((res != FR_OK) ? res : cres));
		return false;
	}

	xprintf("Saved %s (%u bytes)\n", FLOPPY_CFG_PATH, (unsigned) bw);
	return true;
}

void floppy_mgr_print_config(void)
{
	xprintf("Config (%s):\n", FLOPPY_CFG_PATH);
	xprintf("  drive0 = %s%s\n",
			mgr.drives[0].mounted ? mgr.drives[0].path : "(none)",
			mgr.drives[0].mounted ? (mgr.drives[0].wp ? " [RO]" : " [RW]")
					: "");
	xprintf("  drive1 = %s%s\n",
			mgr.drives[1].mounted ? mgr.drives[1].path : "(none)",
			mgr.drives[1].mounted ? (mgr.drives[1].wp ? " [RO]" : " [RW]")
					: "");
	xprintf("  type      = %s\n", cfg_type_str(mgr.cfg_8inch));
	xprintf("  sides     = %s\n", cfg_sides_str(mgr.cfg_sides));
	xprintf("  boot_menu = %s%s\n", cfg_boot_menu_str(mgr.cfg_boot_menu),
			mgr.vboot_active ? " (virtual Track 0 active)" : "");
	xprintf("  rtc_clock = %s\n", mgr.rtc_clk_real ? "real" : "phi2");
	for (uint8_t i = 0u; i < 4u; i++)
	{
		char rbuf[16];
		format_rtc_rate(mgr.rtc_reload[i], rbuf);
		xprintf("  rtc_%s   = %s\n", rtc_pin_names[i], rbuf);
	}
	xprintf("  rtc_irqa  = %s\n", rtc_irq_mode_str(mgr.rtc_irq_mode[0]));
	xprintf("  rtc_irqb  = %s\n", rtc_irq_mode_str(mgr.rtc_irq_mode[1]));
}

void floppy_mgr_set_cfg_type(int8_t const hint_8inch)
{
	mgr.cfg_8inch = hint_8inch;
	xprintf("Config type = %s (remount or 'fdc save' to persist)\n",
			cfg_type_str(mgr.cfg_8inch));
}

void floppy_mgr_set_cfg_sides(uint8_t const hint_sides)
{
	mgr.cfg_sides = hint_sides;
	xprintf("Config sides = %s (remount or 'fdc save' to persist)\n",
			cfg_sides_str(mgr.cfg_sides));
}

void floppy_mgr_set_cfg_boot_menu(floppy_boot_mode_t const mode)
{
	mgr.cfg_boot_menu = mode;
	mgr.vboot_suppressed = false;
	mgr.vboot_override = (mode == FLOPPY_BOOT_ON);
	sync_vboot_state();
	xprintf("Config boot_menu = %s (use 'fdc save' to persist)\n",
			cfg_boot_menu_str(mgr.cfg_boot_menu));
}

floppy_boot_mode_t floppy_mgr_get_cfg_boot_menu(void)
{
	return mgr.cfg_boot_menu;
}

int8_t floppy_mgr_get_cfg_type(void)
{
	return mgr.cfg_8inch;
}

uint8_t floppy_mgr_get_cfg_sides(void)
{
	return mgr.cfg_sides;
}

void floppy_mgr_get_drive_info(uint8_t const drv_idx,
		floppy_drive_info_t *const out)
{
	if ((out == NULL) || (drv_idx >= FLOPPY_NUM_DRIVES))
	{
		return;
	}
	floppy_slot_t const *const slot = &mgr.drives[drv_idx];
	out->mounted = slot->mounted;
	out->wp = slot->mounted ? slot->wp : true;
	out->path = slot->mounted ? slot->path : "";
}

bool floppy_mgr_is_vboot_active(void)
{
	return mgr.vboot_active;
}

bool floppy_mgr_is_dirty(void)
{
	uint32_t const st = read_u32(FLOPPY_STATUS);
	return mgr.track_dirty || ((st & FLOPPY_EV_WRITTEN) != 0u);
}

bool floppy_mgr_prep_boot(void)
{
	if (!mgr.drives[0].mounted)
	{
		return false;
	}
	mgr.vboot_override = false;
	mgr.vboot_suppressed = false;
	sync_vboot_state();
	return true;
}

void floppy_mgr_sync_vboot(void)
{
	sync_vboot_state();
}

void floppy_mgr_disable_vboot(void)
{
	mgr.vboot_suppressed = true;
	mgr.vboot_override = false;
	sync_vboot_state();
}

void floppy_mgr_set_trace(bool const enable)
{
	mgr.trace = enable;
	xprintf("FDC track trace: %s\n", mgr.trace ? "on" : "off");
}

bool floppy_mgr_get_trace(void)
{
	return mgr.trace;
}

bool floppy_mgr_is_file_mounted(char const *const filename)
{
	char const *const clean = strip_leading_slash(filename);
	if (clean == NULL)
	{
		return false;
	}
	for (uint8_t i = 0u; i < FLOPPY_NUM_DRIVES; i++)
	{
		if (mgr.drives[i].mounted && streq_ci(mgr.drives[i].path, clean))
		{
			return true;
		}
	}
	return false;
}

static void print_drive_reg(uint8_t const idx, uint32_t const reg)
{
	uint32_t const trk = (reg >> FLOPPY_DRV_TRACK_SHIFT)
			& FLOPPY_DRV_TRACK_MASK;
	floppy_slot_t const *const slot = &mgr.drives[idx];

	xprintf("DRIVE%u:  trk=%2lu side=%lu mnt=%lu wp=%lu valid=%lu flt=%lu"
			"  (0x%08lX)\n", (unsigned) idx, trk,
			(reg & FLOPPY_DRV_SIDE) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_MOUNTED) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_WP) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_VALID) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_FAULT) != 0u ? 1ul : 0ul, reg);

	if (slot->mounted)
	{
		xprintf("         image='%s' (%s %s, %u trk, %u B/trk, %s, "
				"loads=%lu, saves=%lu)\n",
				slot->path, slot->geom.is_8inch ? "8\"" : "5.25\"",
				(slot->geom.sides > 1u) ? "DS" : "SS",
				(unsigned) slot->geom.tracks,
				(unsigned) slot->geom.raw_track_bytes,
				slot->wp ? "RO" : "RW",
				(unsigned long) slot->tracks_loaded,
				(unsigned long) slot->tracks_saved);
	}
}

void floppy_mgr_print_status(void)
{
	uint32_t const ctrl = read_u32(FLOPPY_CTRL);
	uint32_t const st = read_u32(FLOPPY_STATUS);
	uint32_t const d0 = read_u32(FLOPPY_DRIVE0);
	uint32_t const d1 = read_u32(FLOPPY_DRIVE1);
	uint32_t const tlen = read_u32(FLOPPY_TRACKLEN);
	uint32_t const bitpos = (st >> FLOPPY_ST_BITPOS_SHIFT)
			& FLOPPY_ST_BITPOS_MASK;

	xprintf("CTRL:    en=%lu %s %s  (0x%08lX)\n",
			(ctrl & FLOPPY_CTRL_EN) != 0u ? 1ul : 0ul,
			(ctrl & FLOPPY_CTRL_8INCH) != 0u ? "8\"" : "5.25\"",
			(ctrl & FLOPPY_CTRL_DS) != 0u ? "DS" : "SS", ctrl);
	xprintf("STATUS:  ev=[%c%c%c%c] drv=%lu side=%lu den=%lu hd=%lu wr=%lu"
			" idx=%lu val=%lu bus=%lu pos=%lu\n",
			(st & FLOPPY_EV_TRACK) != 0u ? 'T' : '-',
			(st & FLOPPY_EV_DRIVE) != 0u ? 'D' : '-',
			(st & FLOPPY_EV_SIDE) != 0u ? 'S' : '-',
			(st & FLOPPY_EV_WRITTEN) != 0u ? 'W' : '-',
			(st & FLOPPY_ST_CUR_DRIVE) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_CUR_SIDE) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_DRIVE_EN) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_HEAD_LOAD) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_WRITE_EN) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_INDEX) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_TRACK_VALID) != 0u ? 1ul : 0ul,
			(st & FLOPPY_ST_BUS_ACTIVE) != 0u ? 1ul : 0ul, bitpos);
	print_drive_reg(0u, d0);
	print_drive_reg(1u, d1);
	xprintf("TRKLEN:  %lu bits  BUF: ", tlen);
	if (mgr.loaded_drive >= 0)
	{
		bool const dirty = mgr.track_dirty || ((st & FLOPPY_EV_WRITTEN) != 0u);
		xprintf("d%d t%u s%u%s\n", (int) mgr.loaded_drive,
				(unsigned) mgr.loaded_track, (unsigned) mgr.loaded_side,
				dirty ? " [DIRTY]" : "");
	}
	else
	{
		xputs("(none)\n");
	}
}

void floppy_mgr_poll(uint32_t const now)
{
	if ((!mgr.drives[0].mounted && !mgr.drives[1].mounted && !mgr.vboot_active)
			|| ((read_u32(FLOPPY_CTRL) & FLOPPY_CTRL_EN) == 0u))
	{
		return;
	}

	uint32_t const st = read_u32(FLOPPY_STATUS);
	bool const write_en = (st & FLOPPY_ST_WRITE_EN) != 0u;

	/* Track write activity first so a write followed by a step is never lost */
	if ((st & FLOPPY_EV_WRITTEN) != 0u)
	{
		write_u32(FLOPPY_EV_WRITTEN, FLOPPY_STATUS);
		mgr.track_dirty = true;
		mgr.flush_failed = false;
		mgr.last_write_at = now;
	}
	else if (write_en)
	{
		mgr.last_write_at = now;
	}

	/* On track/drive/side change, flush frozen dirty BRAM immediately */
	uint32_t const nav_ev = st
			& (FLOPPY_EV_TRACK | FLOPPY_EV_DRIVE | FLOPPY_EV_SIDE);
	if (nav_ev != 0u)
	{
		write_u32(nav_ev, FLOPPY_STATUS);
		if (mgr.track_dirty)
		{
			(void) flush_dirty_track(true);
		}
		mgr.seek_pending = true;
		mgr.seek_event_at = now_ticks();
		mgr.load_failed = false;
		return;
	}

	/* Opportunistic write-back on head unload, drive deselect, or timeout */
	if (mgr.track_dirty && !write_en)
	{
		bool const head_load = (st & FLOPPY_ST_HEAD_LOAD) != 0u;
		bool const drive_en = (st & FLOPPY_ST_DRIVE_EN) != 0u;
		bool const timed_out = (now - mgr.last_write_at)
				>= WRITE_FLUSH_TIMEOUT_TICKS;
		if (timed_out || (!mgr.flush_failed && (!head_load || !drive_en)))
		{
			(void) flush_dirty_track(false);
		}
	}

	uint8_t const cur_drv = ((st & FLOPPY_ST_CUR_DRIVE) != 0u) ? 1u : 0u;
	bool const cur_ready = (cur_drv == 0u)
			? (mgr.drives[0].mounted || mgr.vboot_active)
			: mgr.drives[1].mounted;
	if (!cur_ready)
	{
		mgr.seek_pending = false;
		mgr.load_failed = false;
		return;
	}

	uint32_t const drv_reg = read_u32(drive_reg_addr(cur_drv));
	bool const hw_valid = (drv_reg & FLOPPY_DRV_VALID) != 0u;
	if ((!mgr.seek_pending && hw_valid) || mgr.load_failed)
	{
		return;
	}

	if (mgr.seek_pending && ((now - mgr.seek_event_at) < SEEK_DEBOUNCE_TICKS))
	{
		return;
	}

	mgr.seek_pending = false;
	load_active_track();
}
