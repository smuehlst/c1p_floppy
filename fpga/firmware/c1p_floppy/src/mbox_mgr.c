/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * mbox_mgr: Sapphire RISC-V command dispatcher for the $C100-$C1FF hardware
 * mailbox (c1p_mailbox.vhd) and 0x190000 SPI flash 6502 menu binary loader.
 */
#include "mbox_mgr.h"

#include <string.h>

/* ---- Transport-agnostic helpers (unit-tested on host as well) ------------- */

static uint16_t rd_le16(uint8_t const *const p)
{
	return (uint16_t) p[0] | ((uint16_t) p[1] << 8);
}

static uint32_t rd_le32(uint8_t const *const p)
{
	return (uint32_t) p[0]
			| ((uint32_t) p[1] << 8)
			| ((uint32_t) p[2] << 16)
			| ((uint32_t) p[3] << 24);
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

uint32_t mbox_crc32_update(uint32_t crc, uint8_t const *const data,
		size_t const len)
{
	uint32_t c = ~crc;
	for (size_t i = 0u; i < len; i++)
	{
		c ^= (uint32_t) data[i];
		for (uint32_t b = 0u; b < 8u; b++)
		{
			uint32_t const mask = (uint32_t) (-(int32_t) (c & 1u));
			c = (c >> 1) ^ (0xEDB88320u & mask);
		}
	}
	return ~c;
}

bool mbox_parse_menu_hdr(uint8_t const hdr[MBOX_MENU_HDR_SIZE],
		mbox_menu_hdr_t *const out)
{
	if ((hdr == NULL) || (out == NULL))
	{
		return false;
	}
	if ((hdr[0] != MBOX_MENU_MAGIC_0) || (hdr[1] != MBOX_MENU_MAGIC_1)
			|| (hdr[2] != MBOX_MENU_MAGIC_2) || (hdr[3] != MBOX_MENU_MAGIC_3))
	{
		return false;
	}

	uint16_t const ver = rd_le16(&hdr[4]);
	uint16_t const load_addr = rd_le16(&hdr[6]);
	uint16_t const length = rd_le16(&hdr[8]);
	uint32_t const crc = rd_le32(&hdr[12]);

	if ((ver != MBOX_MENU_FMT_VER) || (load_addr != MBOX_MENU_LOAD_ADDR)
			|| (length == 0u) || (length > MBOX_MENU_MAX_SIZE))
	{
		return false;
	}

	out->version = ver;
	out->load_addr = load_addr;
	out->length = length;
	out->crc32 = crc;
	return true;
}

bool mbox_is_disk_image_name(char const *const name)
{
	if ((name == NULL) || (name[0] == '\0') || (name[0] == '.'))
	{
		return false;
	}
	size_t const nlen = strlen(name);
	if (nlen <= 4u)
	{
		return false;
	}
	char const *const ext = name + (nlen - 4u);
	return streq_ci(ext, ".img") || streq_ci(ext, ".65d")
			|| streq_ci(ext, ".os5") || streq_ci(ext, ".os8");
}

#ifndef MBOX_HOST_TEST

#include "bsp.h"
#include "io.h"
#include "spi.h"

#include "ff.h"
#include "xprintf.h"

#include "floppy_mgr.h"
#include "floppy_regs.h"

#define SPI_FLASH_CTRL   SYSTEM_SPI_0_IO_CTRL
#define SPI_FLASH_CS     0u
#define VERIFY_CHUNK     64u

typedef enum
{
	MENU_SRC_NONE = 0,
	MENU_SRC_FLASH = 1,
	MENU_SRC_SD = 2
} menu_src_t;

typedef struct
{
	mbox_sd_is_mounted_fn sd_is_mounted;
	mbox_sd_remount_fn sd_remount;
	DIR list_dir;
	bool list_open;
	uint16_t list_idx;
	uint8_t list_filter;
	menu_src_t menu_src;
	uint16_t menu_len;
	uint32_t cmd_count;
} mbox_state_t;

static mbox_state_t mb;

static void mbox_write_buf(uint8_t const off, uint8_t const *const src,
		size_t const len)
{
	for (size_t i = 0u; i < len; i++)
	{
		write_u32((uint32_t) src[i],
				MBOX_BUF_REG(C1P_MBOX_BUF_OFFSET + off + i));
	}
}

static void mbox_zero_buf(uint8_t const off, size_t const len)
{
	for (size_t i = 0u; i < len; i++)
	{
		write_u32(0u, MBOX_BUF_REG(C1P_MBOX_BUF_OFFSET + off + i));
	}
}

static void mbox_finish(uint8_t const res_code, uint8_t const res_len)
{
	uint32_t resp = ((uint32_t) res_len << MBOX_RESP_LEN_SHIFT)
			| ((uint32_t) res_code << MBOX_RESP_CODE_SHIFT);
	if (res_code != MBOX_OK)
	{
		resp |= MBOX_RESP_ERR;
	}
	write_u32(resp, MBOX_RESP);
}

static void mbox_finish_msg(uint8_t const res_code, char const *const msg)
{
	size_t const len = (msg != NULL) ? strlen(msg) : 0u;
	if (len > 0u)
	{
		mbox_write_buf(0u, (uint8_t const *) msg, len);
	}
	mbox_finish(res_code, (uint8_t) len);
}

static void close_list_dir(void)
{
	if (mb.list_open)
	{
		f_closedir(&mb.list_dir);
		mb.list_open = false;
	}
}

static bool sd_ready(void)
{
	return (mb.sd_is_mounted != NULL) && mb.sd_is_mounted();
}

/* ---- SPI0 internal flash & SD menu image reader --------------------------- */

static void spi0_flash_init(void)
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

static bool menu_read_bytes(menu_src_t const src, FIL *const sd_file,
		uint32_t const rel_off, uint8_t *const dst, size_t const len)
{
	if (src == MENU_SRC_FLASH)
	{
		uint32_t const addr = MBOX_MENU_FLASH_ADDR + rel_off;
		spi_select(SPI_FLASH_CTRL, SPI_FLASH_CS);
		spi_write(SPI_FLASH_CTRL, 0x0Bu);
		spi_write(SPI_FLASH_CTRL, (addr >> 16) & 0xFFu);
		spi_write(SPI_FLASH_CTRL, (addr >> 8) & 0xFFu);
		spi_write(SPI_FLASH_CTRL, addr & 0xFFu);
		spi_write(SPI_FLASH_CTRL, 0x00u);
		for (size_t i = 0u; i < len; i++)
		{
			dst[i] = spi_read(SPI_FLASH_CTRL);
		}
		spi_diselect(SPI_FLASH_CTRL, SPI_FLASH_CS);
		return true;
	}
	if ((sd_file == NULL) || (f_lseek(sd_file, rel_off) != FR_OK))
	{
		return false;
	}
	UINT br = 0u;
	return (f_read(sd_file, dst, (UINT) len, &br) == FR_OK)
			&& (br == (UINT) len);
}

static bool probe_menu_src(menu_src_t const src, mbox_menu_hdr_t *const hdr_out)
{
	FIL f;
	FIL *fp = NULL;
	if (src == MENU_SRC_SD)
	{
		if (!sd_ready() || (f_open(&f, MBOX_MENU_SD_FALLBACK, FA_READ) != FR_OK))
		{
			return false;
		}
		fp = &f;
	}

	uint8_t raw_hdr[MBOX_MENU_HDR_SIZE];
	bool ok = menu_read_bytes(src, fp, 0u, raw_hdr, sizeof raw_hdr)
			&& mbox_parse_menu_hdr(raw_hdr, hdr_out);
	if (ok)
	{
		uint32_t crc = 0u;
		uint32_t pos = MBOX_MENU_HDR_SIZE;
		uint32_t rem = hdr_out->length;
		uint8_t tmp[VERIFY_CHUNK];
		while (rem > 0u)
		{
			size_t const n = (rem > sizeof tmp) ? sizeof tmp : rem;
			if (!menu_read_bytes(src, fp, pos, tmp, n))
			{
				ok = false;
				break;
			}
			crc = mbox_crc32_update(crc, tmp, n);
			pos += (uint32_t) n;
			rem -= (uint32_t) n;
		}
		ok = ok && (crc == hdr_out->crc32);
	}

	if (fp != NULL)
	{
		f_close(fp);
	}
	return ok;
}

/* ---- Directory & command handlers ----------------------------------------- */

static bool read_next_matching(DIR *const dir, uint8_t const filter,
		FILINFO *const fno)
{
	for (;;)
	{
		FRESULT const res = f_readdir(dir, fno);
		if ((res != FR_OK) || (fno->fname[0] == '\0'))
		{
			return false;
		}
		if ((fno->fattrib & (AM_DIR | AM_HID | AM_SYS)) != 0u)
		{
			continue;
		}
		if ((filter & MBOX_LIST_FLT_IMAGES) != 0u)
		{
			if (!mbox_is_disk_image_name(fno->fname))
			{
				continue;
			}
		}
		else if (fno->fname[0] == '.')
		{
			continue;
		}
		return true;
	}
}

static void handle_load_menu(uint8_t const chunk_idx)
{
	if (chunk_idx == 0u)
	{
		mbox_menu_hdr_t hdr;
		mb.menu_src = MENU_SRC_NONE;
		mb.menu_len = 0u;
		if (probe_menu_src(MENU_SRC_FLASH, &hdr))
		{
			mb.menu_src = MENU_SRC_FLASH;
			mb.menu_len = hdr.length;
		}
		else if (probe_menu_src(MENU_SRC_SD, &hdr))
		{
			mb.menu_src = MENU_SRC_SD;
			mb.menu_len = hdr.length;
		}
		else
		{
			mbox_finish(MBOX_ERR_NO_MENU, 0u);
			return;
		}
	}

	if (mb.menu_src == MENU_SRC_NONE)
	{
		mbox_finish(MBOX_ERR_NO_MENU, 0u);
		return;
	}

	uint32_t const off = (uint32_t) chunk_idx * C1P_MBOX_BUF_SIZE;
	if (off >= mb.menu_len)
	{
		mbox_finish(MBOX_OK, 0u);
		return;
	}

	size_t n = mb.menu_len - off;
	if (n > C1P_MBOX_BUF_SIZE)
	{
		n = C1P_MBOX_BUF_SIZE;
	}

	FIL f;
	FIL *fp = NULL;
	if (mb.menu_src == MENU_SRC_SD)
	{
		if (f_open(&f, MBOX_MENU_SD_FALLBACK, FA_READ) != FR_OK)
		{
			mbox_finish(MBOX_ERR_IO, 0u);
			return;
		}
		fp = &f;
	}

	uint8_t tmp[VERIFY_CHUNK];
	size_t pos = 0u;
	bool ok = true;
	while (pos < n)
	{
		size_t const step = ((n - pos) > sizeof tmp) ? sizeof tmp : (n - pos);
		if (!menu_read_bytes(mb.menu_src, fp, MBOX_MENU_HDR_SIZE + off + pos,
				tmp, step))
		{
			ok = false;
			break;
		}
		mbox_write_buf((uint8_t) pos, tmp, step);
		pos += step;
	}

	if (fp != NULL)
	{
		f_close(fp);
	}
	mbox_finish(ok ? MBOX_OK : MBOX_ERR_IO, ok ? (uint8_t) n : 0u);
}

static void handle_get_status(void)
{
	floppy_drive_info_t d[2];
	floppy_mgr_get_drive_info(0u, &d[0]);
	floppy_mgr_get_drive_info(1u, &d[1]);

	uint8_t flags = sd_ready() ? MBOX_STAT_FL_SD_MOUNTED : 0u;
	if (d[0].mounted)
	{
		flags |= MBOX_STAT_FL_D0_MOUNTED;
	}
	if (d[0].wp)
	{
		flags |= MBOX_STAT_FL_D0_WP;
	}
	if (d[1].mounted)
	{
		flags |= MBOX_STAT_FL_D1_MOUNTED;
	}
	if (d[1].wp)
	{
		flags |= MBOX_STAT_FL_D1_WP;
	}
	if (floppy_mgr_is_vboot_active())
	{
		flags |= MBOX_STAT_FL_VBOOT;
	}
	if (floppy_mgr_is_dirty())
	{
		flags |= MBOX_STAT_FL_DIRTY;
	}

	int8_t const t = floppy_mgr_get_cfg_type();
	uint8_t const hdr[4] =
	{
		flags,
		(uint8_t) ((t == 0) ? MBOX_TYPE_525
				: ((t == 1) ? MBOX_TYPE_8 : MBOX_TYPE_AUTO)),
		floppy_mgr_get_cfg_sides(),
		(uint8_t) floppy_mgr_get_cfg_boot_menu()
	};
	mbox_write_buf(0u, hdr, sizeof hdr);

	for (uint8_t i = 0u; i < 2u; i++)
	{
		uint8_t const slot_off = (i == 0u) ? MBOX_STAT_OFF_D0_NAME
				: MBOX_STAT_OFF_D1_NAME;
		mbox_zero_buf(slot_off, MBOX_STAT_NAME_SLOT);
		if (d[i].mounted)
		{
			size_t n = strlen(d[i].path);
			if (n >= MBOX_STAT_NAME_SLOT)
			{
				n = MBOX_STAT_NAME_SLOT - 1u;
			}
			mbox_write_buf(slot_off, (uint8_t const *) d[i].path, n);
		}
	}

	mbox_finish(MBOX_OK, MBOX_STAT_TOTAL_LEN);
}

static void handle_list(bool const restart, uint16_t const start_idx,
		uint8_t const filter)
{
	if (!sd_ready())
	{
		close_list_dir();
		mbox_finish(MBOX_ERR_NO_CARD, 0u);
		return;
	}
	if (restart)
	{
		close_list_dir();
		if (f_opendir(&mb.list_dir, "/") != FR_OK)
		{
			mbox_finish(MBOX_ERR_IO, 0u);
			return;
		}
		mb.list_open = true;
		mb.list_idx = 0u;
		mb.list_filter = filter;
	}
	if (!mb.list_open)
	{
		mbox_finish(MBOX_OK, 0u);
		return;
	}

	FILINFO fno;
	while (read_next_matching(&mb.list_dir, mb.list_filter, &fno))
	{
		uint16_t const cur = mb.list_idx;
		mb.list_idx++;
		if (restart && (cur < start_idx))
		{
			continue;
		}

		floppy_drive_info_t d0;
		floppy_drive_info_t d1;
		floppy_mgr_get_drive_info(0u, &d0);
		floppy_mgr_get_drive_info(1u, &d1);

		uint8_t fl = ((fno.fattrib & AM_RDO) != 0u) ? MBOX_ENT_FL_READONLY : 0u;
		if (d0.mounted && streq_ci(d0.path, fno.fname))
		{
			fl |= MBOX_ENT_FL_MOUNTED_D0;
		}
		if (d1.mounted && streq_ci(d1.path, fno.fname))
		{
			fl |= MBOX_ENT_FL_MOUNTED_D1;
		}

		uint32_t kb = (fno.fsize + 1023u) / 1024u;
		if (kb > 0xFFFFu)
		{
			kb = 0xFFFFu;
		}

		uint8_t const hdr[5] =
		{
			(uint8_t) (cur & 0xFFu),
			(uint8_t) (cur >> 8),
			fl,
			(uint8_t) (kb & 0xFFu),
			(uint8_t) (kb >> 8)
		};
		mbox_write_buf(0u, hdr, sizeof hdr);

		size_t nlen = strlen(fno.fname);
		if (nlen >= FLOPPY_NAME_MAX)
		{
			nlen = FLOPPY_NAME_MAX - 1u;
		}
		mbox_write_buf(MBOX_ENT_OFF_NAME, (uint8_t const *) fno.fname, nlen);
		uint8_t const nul = 0u;
		mbox_write_buf((uint8_t) (MBOX_ENT_OFF_NAME + nlen), &nul, 1u);
		mbox_finish(MBOX_OK, (uint8_t) (MBOX_ENT_OFF_NAME + nlen + 1u));
		return;
	}

	close_list_dir();
	mbox_finish(MBOX_OK, 0u);
}

static void handle_mount(uint8_t const drv, uint16_t const idx,
		uint8_t const req_len)
{
	if (!sd_ready())
	{
		mbox_finish(MBOX_ERR_NO_CARD, 0u);
		return;
	}
	if (drv >= FLOPPY_NUM_DRIVES)
	{
		mbox_finish(MBOX_ERR_BAD_ARG, 0u);
		return;
	}

	char name[FLOPPY_NAME_MAX];
	if (req_len > 0u)
	{
		size_t n = (req_len >= sizeof name) ? (sizeof name - 1u) : req_len;
		for (size_t i = 0u; i < n; i++)
		{
			name[i] = (char) (read_u32(MBOX_BUF_REG(C1P_MBOX_BUF_OFFSET + i))
					& 0xFFu);
		}
		name[n] = '\0';
	}
	else
	{
		DIR dir;
		if (f_opendir(&dir, "/") != FR_OK)
		{
			mbox_finish(MBOX_ERR_IO, 0u);
			return;
		}
		FILINFO fno;
		uint16_t cur = 0u;
		bool found = false;
		while (read_next_matching(&dir, MBOX_LIST_FLT_IMAGES, &fno))
		{
			if (cur == idx)
			{
				size_t n = strlen(fno.fname);
				if (n >= sizeof name)
				{
					n = sizeof name - 1u;
				}
				memcpy(name, fno.fname, n);
				name[n] = '\0';
				found = true;
				break;
			}
			cur++;
		}
		f_closedir(&dir);
		if (!found)
		{
			mbox_finish(MBOX_ERR_BAD_ARG, 0u);
			return;
		}
	}

	mbox_finish(floppy_mgr_mount(drv, name, -1, 0u, -1) ? MBOX_OK
			: MBOX_ERR_IO, 0u);
}

static void handle_set_wp(uint8_t const drv, uint8_t const mode)
{
	floppy_drive_info_t info;
	if (drv >= FLOPPY_NUM_DRIVES)
	{
		mbox_finish(MBOX_ERR_BAD_ARG, 0u);
		return;
	}
	floppy_mgr_get_drive_info(drv, &info);
	if (!info.mounted || (mode > MBOX_WP_TOGGLE))
	{
		mbox_finish(MBOX_ERR_BAD_ARG, 0u);
		return;
	}
	bool const want = (mode == MBOX_WP_TOGGLE) ? !info.wp
			: (mode == MBOX_WP_ON);
	mbox_finish(floppy_mgr_set_wp(drv, want) ? MBOX_OK : MBOX_ERR_IO, 0u);
}

static void handle_set_cfg(uint8_t const key, uint8_t const val)
{
	if (key == MBOX_CFG_KEY_TYPE)
	{
		int8_t const cur = floppy_mgr_get_cfg_type();
		int8_t const next = (val == MBOX_CFG_VAL_CYCLE)
				? ((cur < 0) ? 0 : ((cur == 0) ? 1 : -1))
				: ((val == MBOX_TYPE_AUTO) ? -1
						: ((val == MBOX_TYPE_525) ? 0
								: ((val == MBOX_TYPE_8) ? 1 : -2)));
		if (next < -1)
		{
			mbox_finish(MBOX_ERR_BAD_ARG, 0u);
			return;
		}
		floppy_mgr_set_cfg_type(next);
	}
	else if ((key == MBOX_CFG_KEY_SIDES) || (key == MBOX_CFG_KEY_BOOTMENU))
	{
		uint8_t const cur = (key == MBOX_CFG_KEY_SIDES)
				? floppy_mgr_get_cfg_sides()
				: (uint8_t) floppy_mgr_get_cfg_boot_menu();
		uint8_t const next = (val == MBOX_CFG_VAL_CYCLE)
				? (uint8_t) ((cur + 1u) % 3u) : val;
		if (next > 2u)
		{
			mbox_finish(MBOX_ERR_BAD_ARG, 0u);
			return;
		}
		if (key == MBOX_CFG_KEY_SIDES)
		{
			floppy_mgr_set_cfg_sides(next);
		}
		else
		{
			floppy_mgr_set_cfg_boot_menu((floppy_boot_mode_t) next);
		}
	}
	else
	{
		mbox_finish(MBOX_ERR_BAD_ARG, 0u);
		return;
	}
	mbox_finish(MBOX_OK, 0u);
}

/* ---- Public API ----------------------------------------------------------- */

void mbox_mgr_init(mbox_sd_is_mounted_fn const sd_is_mounted,
		mbox_sd_remount_fn const sd_remount)
{
	memset(&mb, 0, sizeof mb);
	mb.sd_is_mounted = sd_is_mounted;
	mb.sd_remount = sd_remount;

	spi0_flash_init();
	write_u32(0u, MBOX_RESP);
	write_u32(MBOX_CTRL_EN | MBOX_CTRL_FORCE_LOCK, MBOX_CTRL);
}

void mbox_mgr_on_sd_unmount(void)
{
	close_list_dir();
}

void mbox_mgr_poll(void)
{
	uint32_t const st = read_u32(MBOX_STATUS);
	if ((st & MBOX_ST_BUSY) == 0u)
	{
		return;
	}

	uint8_t const cmd = (uint8_t) ((st >> MBOX_ST_CMD_SHIFT) & 0xFFu);
	uint8_t const a0 = (uint8_t) ((st >> MBOX_ST_ARG0_SHIFT) & 0xFFu);
	uint8_t const a1 = (uint8_t) ((st >> MBOX_ST_ARG1_SHIFT) & 0xFFu);
	uint32_t const args = read_u32(MBOX_ARGS);
	uint8_t const a2 = (uint8_t) ((args >> MBOX_ARGS_ARG2_SHIFT) & 0xFFu);
	uint8_t const a3 = (uint8_t) ((args >> MBOX_ARGS_ARG3_SHIFT) & 0xFFu);

	mb.cmd_count++;

	switch (cmd)
	{
	case MBOX_CMD_LOAD_MENU:
		handle_load_menu(a0);
		break;

	case MBOX_CMD_GET_STATUS:
		handle_get_status();
		break;

	case MBOX_CMD_LIST_FIRST:
		handle_list(true, (uint16_t) a0 | ((uint16_t) a1 << 8), a2);
		break;

	case MBOX_CMD_LIST_NEXT:
		handle_list(false, 0u, 0u);
		break;

	case MBOX_CMD_MOUNT:
		handle_mount(a0, (uint16_t) a1 | ((uint16_t) a2 << 8), a3);
		break;

	case MBOX_CMD_UNMOUNT:
		if (a0 == MBOX_DRV_ALL)
		{
			floppy_mgr_unmount_all();
			floppy_mgr_sync_vboot();
			mbox_finish(MBOX_OK, 0u);
		}
		else if (a0 < FLOPPY_NUM_DRIVES)
		{
			floppy_mgr_unmount(a0);
			mbox_finish(MBOX_OK, 0u);
		}
		else
		{
			mbox_finish(MBOX_ERR_BAD_ARG, 0u);
		}
		break;

	case MBOX_CMD_SET_WP:
		handle_set_wp(a0, a1);
		break;

	case MBOX_CMD_SAVE_CFG:
		mbox_finish(!sd_ready() ? MBOX_ERR_NO_CARD
				: (floppy_mgr_save_config() ? MBOX_OK : MBOX_ERR_IO), 0u);
		break;

	case MBOX_CMD_REMOUNT_SD:
		close_list_dir();
		if (mb.sd_remount != NULL)
		{
			mb.sd_remount();
		}
		mbox_finish(sd_ready() ? MBOX_OK : MBOX_ERR_NO_CARD, 0u);
		break;

	case MBOX_CMD_SET_CFG:
		handle_set_cfg(a0, a1);
		break;

	case MBOX_CMD_PREP_BOOT:
		if (floppy_mgr_prep_boot())
		{
			mbox_finish(MBOX_OK, 0u);
		}
		else
		{
			mbox_finish_msg(MBOX_ERR_BAD_ARG, "MOUNT DRIVE 0 FIRST");
		}
		break;

	default:
		mbox_finish(MBOX_ERR_BAD_CMD, 0u);
		break;
	}
}

void mbox_mgr_print_status(void)
{
	uint32_t const ctrl = read_u32(MBOX_CTRL);
	uint32_t const st = read_u32(MBOX_STATUS);
	xprintf("MBOX:    en=%lu busy=%lu err=%lu unlocked=%lu cmds=%lu\n",
			(ctrl & MBOX_CTRL_EN) != 0u ? 1ul : 0ul,
			(st & MBOX_ST_BUSY) != 0u ? 1ul : 0ul,
			(st & MBOX_ST_ERR) != 0u ? 1ul : 0ul,
			(st & MBOX_ST_UNLOCKED) != 0u ? 1ul : 0ul,
			(unsigned long) mb.cmd_count);

	mbox_menu_hdr_t hdr;
	if (probe_menu_src(MENU_SRC_FLASH, &hdr))
	{
		xprintf("MENU:    SPI flash 0x%06lX valid (%u B, CRC=0x%08lX)\n",
				(unsigned long) MBOX_MENU_FLASH_ADDR, (unsigned) hdr.length,
				(unsigned long) hdr.crc32);
	}
	else if (probe_menu_src(MENU_SRC_SD, &hdr))
	{
		xprintf("MENU:    SD '%s' valid (%u B, CRC=0x%08lX)\n",
				MBOX_MENU_SD_FALLBACK, (unsigned) hdr.length,
				(unsigned long) hdr.crc32);
	}
	else
	{
		xputs("MENU:    none (flash 0x190000 blank/invalid)\n");
	}
}

#endif /* MBOX_HOST_TEST */
