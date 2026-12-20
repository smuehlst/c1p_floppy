/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * menu.c: Native Challenger 1P on-screen floppy disk selector.
 *
 * Compiled with llvm-mos (mos-common-clang -Os) for $9000-$9DFF, stored in
 * the T20's internal SPI flash at 0x190000, and loaded by the $C800 LUT-ROM
 * stub via the $C100-$C1FF hardware mailbox.
 *
 * Hardware dependencies on the OSI 600 (Challenger 1P):
 *   - Video RAM: $D000-$D3FF (32x32 stride, 24x24 visible from SCR_BASE).
 *   - Keyboard:  ROM GETKEY routine at $FD00 (blocking ASCII read in A).
 *   - Bootstrap: ROM floppy boot at $FC00, 65V Monitor at $FE00.
 *   - Mailbox:   $C100-$C1FF (c1p_floppy expansion board).
 */
#include <stdbool.h>
#include <stdint.h>

#include "mbox_proto.h"

/*
 * Standard OSI Challenger 1P 24x24 visible screen origin inside $D000-$D3FF
 * (row 4, col 5 = $D000 + 4*32 + 5 = $D085). Adjust if a specific monitor's
 * overscan prefers $D0A5 (row 5) or $D0C5 (row 6).
 */
#define VRAM_BASE       0xD000u
#define VRAM_SIZE       0x0400u
#define SCR_BASE        0xD085u
#define SCR_STRIDE      32u
#define SCR_COLS        24u
#define SCR_ROWS        24u

/* Row layout inside the 24x24 visible window */
#define ROW_TITLE       0u
#define ROW_SEP0        1u
#define ROW_DRV0        2u
#define ROW_DRV1        3u
#define ROW_CFG         4u
#define ROW_SEP1        5u
#define ROW_LIST_TOP    6u
#define LIST_ROWS       12u
#define ROW_SEP2        18u
#define ROW_HELP0       19u
#define ROW_HELP1       20u
#define ROW_HELP2       21u
#define ROW_SEP3        22u
#define ROW_STATUS      23u

/* C1P ROM / hardware wrappers in c1p_hw.S */
extern uint8_t c1p_getkey(void);
extern void c1p_jump_fc00(void);
extern void c1p_jump_fe00(void);

/* Direct MMIO accessors (emit absolute 6502 LDA/STA $C1xx instructions) */
#define REG_STATUS      (*(uint8_t volatile *) C1P_MBOX_STATUS)
#define REG_UNLOCK      (*(uint8_t volatile *) C1P_MBOX_UNLOCK)
#define REG_CMD         (*(uint8_t volatile *) C1P_MBOX_CMD)
#define REG_ARG0        (*(uint8_t volatile *) C1P_MBOX_ARG0)
#define REG_ARG1        (*(uint8_t volatile *) C1P_MBOX_ARG1)
#define REG_ARG2        (*(uint8_t volatile *) C1P_MBOX_ARG2)
#define REG_RES_LEN     (*(uint8_t volatile *) C1P_MBOX_RES_LEN)
#define REG_RES_CODE    (*(uint8_t volatile *) C1P_MBOX_RES_CODE)
#define REG_ARG3        (*(uint8_t volatile *) C1P_MBOX_ARG3)
#define MBOX_BUF        ((uint8_t volatile *) C1P_MBOX_BUF)

/* Cached UI state (zero dynamic memory, no filename list buffered in RAM) */
static uint16_t scroll_top;
static uint8_t cursor_row;      /* 0 .. visible_count - 1 */
static uint8_t visible_count;   /* 0 .. LIST_ROWS */
static bool has_more_below;
static uint16_t visible_idx[LIST_ROWS];
static uint8_t status_flags;
static uint8_t cfg_type;
static uint8_t cfg_sides;
static uint8_t cfg_bm;
static char msg_bar[SCR_COLS + 1u];

/* ---- Screen helpers ------------------------------------------------------- */

static uint8_t volatile *row_ptr(uint8_t const row)
{
	return (uint8_t volatile *) (SCR_BASE + ((uint16_t) row * SCR_STRIDE));
}

static void scr_clear_all(void)
{
	uint8_t volatile *p = (uint8_t volatile *) VRAM_BASE;
	for (uint16_t i = 0u; i < VRAM_SIZE; i++)
	{
		p[i] = (uint8_t) ' ';
	}
}

static void scr_fill_row(uint8_t const row, char const ch)
{
	uint8_t volatile *const dst = row_ptr(row);
	for (uint8_t c = 0u; c < SCR_COLS; c++)
	{
		dst[c] = (uint8_t) ch;
	}
}

static uint8_t scr_put_str(uint8_t const row, uint8_t col, char const *s,
		uint8_t const max_col)
{
	uint8_t volatile *const dst = row_ptr(row);
	while ((*s != '\0') && (col < max_col))
	{
		dst[col] = (uint8_t) *s;
		col++;
		s++;
	}
	return col;
}

static char to_upper(char const c)
{
	if ((c >= 'a') && (c <= 'z'))
	{
		return (char) (c - ('a' - 'A'));
	}
	return c;
}

static uint8_t scr_put_upper_buf(uint8_t const row, uint8_t col,
		uint8_t volatile const *src, uint8_t const max_col)
{
	uint8_t volatile *const dst = row_ptr(row);
	while ((*src != 0u) && (col < max_col))
	{
		char const ch = (char) *src;
		dst[col] = (uint8_t) (((ch >= 0x20) && (ch <= 0x7E)) ? to_upper(ch)
				: '?');
		col++;
		src++;
	}
	return col;
}

static void set_msg(char const *s)
{
	uint8_t i = 0u;
	while ((s[i] != '\0') && (i < SCR_COLS))
	{
		msg_bar[i] = to_upper(s[i]);
		i++;
	}
	msg_bar[i] = '\0';
}

static void set_msg_from_buf(uint8_t const len)
{
	uint8_t n = (len < SCR_COLS) ? len : SCR_COLS;
	uint8_t i = 0u;
	while ((i < n) && (MBOX_BUF[i] != 0u))
	{
		char const ch = (char) MBOX_BUF[i];
		msg_bar[i] = ((ch >= 0x20) && (ch <= 0x7E)) ? to_upper(ch) : ' ';
		i++;
	}
	msg_bar[i] = '\0';
}

static void draw_msg_bar(void)
{
	scr_fill_row(ROW_STATUS, ' ');
	scr_put_str(ROW_STATUS, 0u, msg_bar, SCR_COLS);
}

/* ---- Mailbox transport ---------------------------------------------------- */

static void mbox_unlock(void)
{
	REG_UNLOCK = C1P_MBOX_UNLOCK_1;
	REG_UNLOCK = C1P_MBOX_UNLOCK_2;
}

static void mbox_lock(void)
{
	REG_UNLOCK = C1P_MBOX_LOCK_VAL;
}

static uint8_t mbox_exec(uint8_t const cmd, uint8_t const a0, uint8_t const a1,
		uint8_t const a2)
{
	if ((REG_STATUS & C1P_MBOX_ST_UNLOCKED) == 0u)
	{
		mbox_unlock();
	}
	REG_ARG0 = a0;
	REG_ARG1 = a1;
	REG_ARG2 = a2;
	REG_ARG3 = 0u;
	REG_CMD = cmd;
	while ((REG_STATUS & C1P_MBOX_ST_BUSY) != 0u)
	{
	}
	return REG_RES_CODE;
}

static void report_mbox_error(uint8_t const rc)
{
	uint8_t const len = REG_RES_LEN;
	if (len > 0u)
	{
		set_msg_from_buf(len);
		return;
	}
	if (rc == MBOX_ERR_NO_CARD)
	{
		set_msg("NO MICROSD CARD");
	}
	else if (rc == MBOX_ERR_BAD_ARG)
	{
		set_msg("INVALID SELECTION");
	}
	else
	{
		set_msg("COMMAND FAILED");
	}
}

/* ---- Rendering ------------------------------------------------------------ */

static void draw_static_chrome(void)
{
	scr_clear_all();
	scr_put_str(ROW_TITLE, 2u, "C1P FLOPPY SELECTOR", SCR_COLS);
	scr_fill_row(ROW_SEP0, '=');
	scr_fill_row(ROW_SEP1, '-');
	scr_fill_row(ROW_SEP2, '-');
	scr_put_str(ROW_HELP0, 0u, "I/K:MOV  0/1:MNT  B:BOOT", SCR_COLS);
	scr_put_str(ROW_HELP1, 0u, "U:UMNT W:WP S:SAV R:SD", SCR_COLS);
	scr_put_str(ROW_HELP2, 0u, "T:TYP H:SID O:BM  M:MON", SCR_COLS);
	scr_fill_row(ROW_SEP3, '-');
}

static void draw_drive_row(uint8_t const row, char const digit,
		bool const mounted, bool const wp, uint8_t const name_off)
{
	uint8_t volatile *const dst = row_ptr(row);
	scr_fill_row(row, ' ');
	dst[0] = (uint8_t) 'D';
	dst[1] = (uint8_t) digit;
	dst[2] = (uint8_t) ':';
	if (!mounted)
	{
		scr_put_str(row, 3u, "(EMPTY)", SCR_COLS);
		return;
	}
	scr_put_upper_buf(row, 3u, &MBOX_BUF[name_off], 19u);
	scr_put_str(row, 20u, wp ? "[RO]" : "[RW]", SCR_COLS);
}

static void draw_cfg_row(void)
{
	static char const *const type_s[3] = { "AUTO", "525 ", "8\"  " };
	static char const *const side_s[3] = { "AUTO", "SS  ", "DS  " };
	static char const *const bm_s[3]   = { "AUTO", "ON ", "OFF" };

	scr_fill_row(ROW_CFG, ' ');
	uint8_t col = scr_put_str(ROW_CFG, 0u, "T:", SCR_COLS);
	col = scr_put_str(ROW_CFG, col, type_s[(cfg_type < 3u) ? cfg_type : 0u],
			SCR_COLS);
	col = scr_put_str(ROW_CFG, col, " S:", SCR_COLS);
	col = scr_put_str(ROW_CFG, col, side_s[(cfg_sides < 3u) ? cfg_sides : 0u],
			SCR_COLS);
	col = scr_put_str(ROW_CFG, col, " B:", SCR_COLS);
	scr_put_str(ROW_CFG, col, bm_s[(cfg_bm < 3u) ? cfg_bm : 0u], SCR_COLS);
}

static void refresh_status(void)
{
	uint8_t const rc = mbox_exec(MBOX_CMD_GET_STATUS, 0u, 0u, 0u);
	if (rc != MBOX_OK)
	{
		report_mbox_error(rc);
		return;
	}
	status_flags = MBOX_BUF[MBOX_STAT_OFF_FLAGS];
	cfg_type = MBOX_BUF[MBOX_STAT_OFF_TYPE];
	cfg_sides = MBOX_BUF[MBOX_STAT_OFF_SIDES];
	cfg_bm = MBOX_BUF[MBOX_STAT_OFF_BOOTMENU];

	draw_drive_row(ROW_DRV0, '0',
			(status_flags & MBOX_STAT_FL_D0_MOUNTED) != 0u,
			(status_flags & MBOX_STAT_FL_D0_WP) != 0u,
			MBOX_STAT_OFF_D0_NAME);
	draw_drive_row(ROW_DRV1, '1',
			(status_flags & MBOX_STAT_FL_D1_MOUNTED) != 0u,
			(status_flags & MBOX_STAT_FL_D1_WP) != 0u,
			MBOX_STAT_OFF_D1_NAME);
	draw_cfg_row();
}

static void draw_cursor_markers(void)
{
	for (uint8_t r = 0u; r < LIST_ROWS; r++)
	{
		uint8_t volatile *const dst = row_ptr((uint8_t) (ROW_LIST_TOP + r));
		if ((r < visible_count) && (r == cursor_row))
		{
			dst[0] = (uint8_t) '>';
		}
		else
		{
			dst[0] = (uint8_t) ' ';
		}
	}
}

static void refresh_list(void)
{
	visible_count = 0u;
	has_more_below = false;

	for (uint8_t r = 0u; r < LIST_ROWS; r++)
	{
		scr_fill_row((uint8_t) (ROW_LIST_TOP + r), ' ');
	}

	if ((status_flags & MBOX_STAT_FL_SD_MOUNTED) == 0u)
	{
		scr_put_str(ROW_LIST_TOP + 1u, 2u, "NO MICROSD CARD", SCR_COLS);
		scr_put_str(ROW_LIST_TOP + 3u, 2u, "INSERT CARD + PRESS R", SCR_COLS);
		cursor_row = 0u;
		return;
	}

	uint8_t rc = mbox_exec(MBOX_CMD_LIST_FIRST,
			(uint8_t) (scroll_top & 0xFFu),
			(uint8_t) (scroll_top >> 8),
			MBOX_LIST_FLT_IMAGES);
	if (rc != MBOX_OK)
	{
		report_mbox_error(rc);
		return;
	}

	/* If scroll_top went past EOF (e.g. after SD change), rewind to 0 */
	if ((REG_RES_LEN == 0u) && (scroll_top > 0u))
	{
		scroll_top = 0u;
		cursor_row = 0u;
		rc = mbox_exec(MBOX_CMD_LIST_FIRST, 0u, 0u, MBOX_LIST_FLT_IMAGES);
		if (rc != MBOX_OK)
		{
			report_mbox_error(rc);
			return;
		}
	}

	while ((REG_RES_LEN > MBOX_ENT_OFF_NAME) && (visible_count < LIST_ROWS))
	{
		uint8_t const row = (uint8_t) (ROW_LIST_TOP + visible_count);
		uint16_t const idx = (uint16_t) MBOX_BUF[MBOX_ENT_OFF_IDX_LO]
				| ((uint16_t) MBOX_BUF[MBOX_ENT_OFF_IDX_HI] << 8);
		uint8_t const fl = MBOX_BUF[MBOX_ENT_OFF_FLAGS];

		visible_idx[visible_count] = idx;
		scr_put_upper_buf(row, 2u, &MBOX_BUF[MBOX_ENT_OFF_NAME], 21u);

		uint8_t volatile *const dst = row_ptr(row);
		if ((fl & MBOX_ENT_FL_MOUNTED_D0) != 0u)
		{
			dst[22] = (uint8_t) '0';
		}
		if ((fl & MBOX_ENT_FL_MOUNTED_D1) != 0u)
		{
			dst[23] = (uint8_t) '1';
		}

		visible_count++;

		rc = mbox_exec(MBOX_CMD_LIST_NEXT, 0u, 0u, 0u);
		if (rc != MBOX_OK)
		{
			break;
		}
	}

	if ((visible_count == LIST_ROWS) && (REG_RES_LEN > MBOX_ENT_OFF_NAME))
	{
		has_more_below = true;
	}

	/* Scroll indicators on the two separator bars */
	row_ptr(ROW_SEP1)[SCR_COLS - 1u] = (uint8_t) ((scroll_top > 0u) ? '^' : '-');
	row_ptr(ROW_SEP2)[SCR_COLS - 1u] = (uint8_t) (has_more_below ? 'V' : '-');

	if (visible_count == 0u)
	{
		scr_put_str(ROW_LIST_TOP + 1u, 2u, "(NO DISK IMAGES)", SCR_COLS);
		cursor_row = 0u;
	}
	else
	{
		if (cursor_row >= visible_count)
		{
			cursor_row = (uint8_t) (visible_count - 1u);
		}
		draw_cursor_markers();
	}
}

/* ---- Actions -------------------------------------------------------------- */

static void action_mount(uint8_t const drv)
{
	if (visible_count == 0u)
	{
		set_msg("NO IMAGE SELECTED");
		return;
	}
	uint16_t const idx = visible_idx[cursor_row];
	set_msg("MOUNTING...");
	draw_msg_bar();

	uint8_t const rc = mbox_exec(MBOX_CMD_MOUNT, drv,
			(uint8_t) (idx & 0xFFu), (uint8_t) (idx >> 8));
	if (rc == MBOX_OK)
	{
		set_msg((drv == 0u) ? "MOUNTED DRIVE 0" : "MOUNTED DRIVE 1");
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
	refresh_list();
}

static void action_unmount(void)
{
	set_msg("UNMOUNT: 0, 1, A(LL)?");
	draw_msg_bar();
	char const k = to_upper((char) c1p_getkey());

	uint8_t drv = 0xFEu;
	if (k == '0')
	{
		drv = 0u;
	}
	else if (k == '1')
	{
		drv = 1u;
	}
	else if (k == 'A')
	{
		drv = MBOX_DRV_ALL;
	}
	else
	{
		set_msg("CANCELLED");
		return;
	}

	uint8_t const rc = mbox_exec(MBOX_CMD_UNMOUNT, drv, 0u, 0u);
	if (rc == MBOX_OK)
	{
		set_msg((drv == MBOX_DRV_ALL) ? "UNMOUNTED ALL"
				: ((drv == 0u) ? "UNMOUNTED DRIVE 0" : "UNMOUNTED DRIVE 1"));
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
	refresh_list();
}

static void action_wp(void)
{
	set_msg("TOGGLE WP: 0 OR 1?");
	draw_msg_bar();
	char const k = (char) c1p_getkey();

	if ((k != '0') && (k != '1'))
	{
		set_msg("CANCELLED");
		return;
	}
	uint8_t const drv = (uint8_t) (k - '0');
	uint8_t const rc = mbox_exec(MBOX_CMD_SET_WP, drv, MBOX_WP_TOGGLE, 0u);
	if (rc == MBOX_OK)
	{
		set_msg((drv == 0u) ? "TOGGLED WP DRIVE 0" : "TOGGLED WP DRIVE 1");
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
}

static void action_cycle_cfg(uint8_t const key, char const *const label)
{
	uint8_t const rc = mbox_exec(MBOX_CMD_SET_CFG, key, MBOX_CFG_VAL_CYCLE, 0u);
	if (rc == MBOX_OK)
	{
		set_msg(label);
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
}

static void action_save(void)
{
	set_msg("SAVING CONFIG...");
	draw_msg_bar();
	uint8_t const rc = mbox_exec(MBOX_CMD_SAVE_CFG, 0u, 0u, 0u);
	if (rc == MBOX_OK)
	{
		set_msg("SAVED /C1P_FLOPPY.CFG");
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
}

static void action_remount_sd(void)
{
	set_msg("REMOUNTING SD...");
	draw_msg_bar();
	scroll_top = 0u;
	cursor_row = 0u;
	uint8_t const rc = mbox_exec(MBOX_CMD_REMOUNT_SD, 0u, 0u, 0u);
	if (rc == MBOX_OK)
	{
		set_msg("SD CARD MOUNTED");
	}
	else
	{
		report_mbox_error(rc);
	}
	refresh_status();
	refresh_list();
}

static void action_boot(void)
{
	set_msg("PREPARING BOOT...");
	draw_msg_bar();
	uint8_t const rc = mbox_exec(MBOX_CMD_PREP_BOOT, 0u, 0u, 0u);
	if (rc != MBOX_OK)
	{
		report_mbox_error(rc);
		return;
	}
	set_msg("BOOTING DRIVE 0...");
	draw_msg_bar();
	mbox_lock();
	c1p_jump_fc00();
}

static void action_monitor(void)
{
	mbox_lock();
	c1p_jump_fe00();
}

/* ---- Main loop ------------------------------------------------------------ */

int main(void)
{
	scroll_top = 0u;
	cursor_row = 0u;
	set_msg("READY");

	draw_static_chrome();
	mbox_unlock();
	refresh_status();
	refresh_list();
	draw_msg_bar();

	for (;;)
	{
		char const raw = (char) c1p_getkey();
		char const k = to_upper(raw);

		if ((k == 'I') || (k == 'P') || (k == '-'))
		{
			if (cursor_row > 0u)
			{
				cursor_row--;
				draw_cursor_markers();
			}
			else if (scroll_top > 0u)
			{
				scroll_top--;
				refresh_list();
			}
		}
		else if ((k == 'K') || (k == 'N') || (k == '+') || (k == ' '))
		{
			if ((uint8_t) (cursor_row + 1u) < visible_count)
			{
				cursor_row++;
				draw_cursor_markers();
			}
			else if (has_more_below)
			{
				scroll_top++;
				refresh_list();
			}
		}
		else if (k == ',')
		{
			if (scroll_top > 0u)
			{
				scroll_top = (scroll_top > LIST_ROWS)
						? (uint16_t) (scroll_top - LIST_ROWS) : 0u;
				cursor_row = 0u;
				refresh_list();
			}
		}
		else if (k == '.')
		{
			if (has_more_below)
			{
				scroll_top = (uint16_t) (scroll_top + LIST_ROWS);
				cursor_row = 0u;
				refresh_list();
			}
		}
		else if ((k == '0') || (raw == '\r') || (raw == '\n'))
		{
			action_mount(0u);
		}
		else if (k == '1')
		{
			action_mount(1u);
		}
		else if (k == 'U')
		{
			action_unmount();
		}
		else if (k == 'W')
		{
			action_wp();
		}
		else if (k == 'T')
		{
			action_cycle_cfg(MBOX_CFG_KEY_TYPE, "TYPE UPDATED (S=SAVE)");
		}
		else if (k == 'H')
		{
			action_cycle_cfg(MBOX_CFG_KEY_SIDES, "SIDES UPDATED (S=SAVE)");
		}
		else if (k == 'O')
		{
			action_cycle_cfg(MBOX_CFG_KEY_BOOTMENU, "BOOT MENU UPDATED");
		}
		else if (k == 'S')
		{
			action_save();
		}
		else if (k == 'R')
		{
			action_remount_sd();
		}
		else if (k == 'B')
		{
			action_boot();
		}
		else if ((k == 'M') || (raw == 0x1B))
		{
			action_monitor();
		}

		draw_msg_bar();
	}
}
