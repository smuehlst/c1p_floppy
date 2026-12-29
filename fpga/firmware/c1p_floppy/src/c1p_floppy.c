/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * c1p_floppy: Sapphire RISC-V firmware for the OSI 610 floppy emulator.
 *
 * - Console on UART0 (FT4232H channel C, 115200 8N1).
 * - LED1 blinks as an alive indicator (and toggles per packet during YMODEM);
 *   LED2 is on while a microSD card is mounted.
 * - Watches the microSD card detect; on insertion it initializes the card,
 *   mounts it with FatFs, lists `/` and auto-mounts images from
 *   /c1p_floppy.cfg.
 * - Polls APB STATUS events in the main loop, streams raw OSI tracks from
 *   microSD into the 8 KB BRAM track buffer, and writes dirty tracks back.
 * - Console commands: ls (l), mount, rx, rm, mv, bus, fdc, help (?).
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "bsp.h"
#include "io.h"
#include "uart.h"

#include "ff.h"
#include "xprintf.h"

#include "board.h"
#include "floppy_mgr.h"
#include "floppy_regs.h"
#include "mbox_mgr.h"
#include "osi_disk.h"
#include "sd_spi.h"
#include "spi_flash.h"
#include "ymodem.h"

#define TICKS_PER_MS     (SYSTEM_CLINT_HZ / 1000u)
#define DEBOUNCE_MS      50u
#define BLINK_MS         500u
#define BUS_SAMPLE_MS    100u
#define CMD_BUF_SIZE     96u
#define NAME_BUF_SIZE    64u

static FATFS fs;
static bool mounted;
static bool led1_state;

static char const *fresult_str(FRESULT const res)
{
	return floppy_fresult_str(res);
}

static void console_putc(int c)
{
	uart_write(BSP_UART_TERMINAL, c);
}

static uint32_t now_ticks(void)
{
	return clint_getTimeLow(BSP_CLINT); /* wraps after ~85 s */
}

static void print_help(void)
{
	flash_puts("Commands:\n"
			"  ls (l)          list files on /\n"
			"  mount           remount microSD, list /, auto-mount cfg\n"
			"  rx              upload a file to / via YMODEM (no overwrite)\n"
			"  rm <file>       delete a file (prompts for confirmation)\n"
			"  mv <old> <new>  rename a file\n"
			"  bus             show C1P bus monitor (LIVE, LAST, COUNT, $C0xx)\n"
			"  fdc [status]    show floppy controller and drive status\n"
			"  fdc mount <0|1> <file> [525|8] [ss|ds] [ro|rw]\n"
			"                  mount raw OSI disk image (default: rw)\n"
			"  fdc unmount <0|1|all>\n"
			"                  flush and unmount floppy drive image(s)\n"
			"  fdc wp <0|1> [on|off]\n"
			"                  toggle or set drive write-protect tab\n"
			"  fdc flush       flush dirty track buffer to microSD\n"
			"  fdc config|save|reload\n"
			"                  show, save or reload /c1p_floppy.cfg\n"
			"  fdc type <auto|525|8> | sides <auto|1|2>\n"
			"                  set default drive geometry for cfg/mount\n"
			"  fdc bootmenu <auto|on|off>\n"
			"                  set virtual Track 0 boot-menu disk mode\n"
			"  fdc rtc [off | clock <phi2|real> | <ca1..cb2> <rate|off> | <irqa|irqb> <off|irq|nmi|both>]\n"
			"                  configure programmable 610 interval timer / RTC\n"
			"  fdc trace [on|off]\n"
			"                  toggle track load/save trace logging\n"
			"  fdc test|valid|clear|off\n"
			"                  hardware test track / debug helpers\n"
			"  menu            show C1P mailbox and SPI flash menu status\n"
			"  help (?)        show this help");
}

static void print_card_info(void)
{
	uint32_t const type = sd_card_type();
	char const *name = "SDv1";
	if ((type & SD_CT_SDC2) != 0u)
	{
		name = ((type & SD_CT_BLOCK) != 0u) ? "SDv2 HC/XC" : "SDv2 SC";
	}
	xprintf("Card: %s, %lu MB, SPI clock %lu kHz\n", name,
			sd_sector_count() / 2048u, sd_clock_hz() / 1000u);
}

static void print_volume_info(void)
{
	char const *fat = "FAT?";
	switch (fs.fs_type)
	{
	case FS_FAT12:
		fat = "FAT12";
		break;
	case FS_FAT16:
		fat = "FAT16";
		break;
	case FS_FAT32:
		fat = "FAT32";
		break;
	default:
		break;
	}
	xprintf("Volume: %s, cluster %u bytes\n", fat, fs.csize * 512u);
}

static void list_root(void)
{
	DIR dir;
	FILINFO fno;
	FRESULT res = f_opendir(&dir, "/");
	if (res != FR_OK)
	{
		xprintf("f_opendir: %s\n", fresult_str(res));
		return;
	}

	uint32_t files = 0u;
	uint32_t dirs = 0u;
	uint32_t bytes = 0u;
	flash_puts("Directory of /");
	for (;;)
	{
		res = f_readdir(&dir, &fno);
		if ((res != FR_OK) || (fno.fname[0] == '\0'))
		{
			break;
		}
		uint32_t const year = (fno.fdate >> 9) + 1980u;
		uint32_t const month = (fno.fdate >> 5) & 15u;
		uint32_t const day = fno.fdate & 31u;
		uint32_t const hour = fno.ftime >> 11;
		uint32_t const minute = (fno.ftime >> 5) & 63u;
		xprintf("  %04lu-%02lu-%02lu %02lu:%02lu  ", year, month, day, hour,
				minute);
		if ((fno.fattrib & AM_DIR) != 0u)
		{
			xprintf("%10s  %s\n", "<DIR>", fno.fname);
			dirs++;
		}
		else
		{
			xprintf("%10lu  %s\n", fno.fsize, fno.fname);
			files++;
			bytes += fno.fsize;
		}
	}
	if (res != FR_OK)
	{
		xprintf("f_readdir: %s\n", fresult_str(res));
	}
	xprintf("%lu file(s), %lu bytes, %lu dir(s)\n", files, bytes, dirs);
	f_closedir(&dir);
}

static void unmount(void)
{
	mbox_mgr_on_sd_unmount();
	floppy_mgr_unmount_all();
	if (mounted)
	{
		f_unmount("");
		mounted = false;
	}
	board_led(BOARD_LED2, false);
}

static bool sd_is_mounted_cb(void)
{
	return mounted;
}

static void mount_and_list(void)
{
	unmount();
	FRESULT const res = f_mount(&fs, "", 1);
	if (res != FR_OK)
	{
		xprintf("Mount failed: %s", fresult_str(res));
		if ((res == FR_NOT_READY) && (sd_init_result() != SD_OK))
		{
			xprintf(" (SD: %s)", sd_result_str(sd_init_result()));
		}
		xputc('\n');
		floppy_mgr_sync_vboot();
		return;
	}
	mounted = true;
	board_led(BOARD_LED2, true);
	print_card_info();
	print_volume_info();
	list_root();
	floppy_mgr_load_config();
}

static void card_changed(bool const present)
{
	if (present)
	{
		flash_puts("Card inserted");
		mount_and_list();
	}
	else
	{
		flash_puts("No card");
		unmount();
		floppy_mgr_sync_vboot();
	}
}

/* ---- YMODEM UART transport and FatFs sink --------------------------------- */

static void ym_uart_putc(void *const ctx, uint8_t const ch)
{
	(void) ctx;
	uart_write(BSP_UART_TERMINAL, ch);
}

static bool ym_uart_getc(void *const ctx, uint8_t *const out,
		uint32_t const timeout_ms)
{
	(void) ctx;
	uint32_t const start = now_ticks();
	uint32_t const limit = timeout_ms * TICKS_PER_MS;
	for (;;)
	{
		if (uart_readOccupancy(BSP_UART_TERMINAL) != 0u)
		{
			*out = (uint8_t) uart_read(BSP_UART_TERMINAL);
			return true;
		}
		if ((now_ticks() - start) >= limit)
		{
			return false;
		}
	}
}

static void ym_on_packet(void *const ctx)
{
	(void) ctx;
	led1_state = !led1_state;
	board_led(BOARD_LED1, led1_state);
}

typedef struct
{
	FIL file;
	bool file_open;
	bool name_too_long;
	FRESULT last_err;
	char name[NAME_BUF_SIZE];
} sd_sink_ctx_t;

static bool sd_sink_open(void *const ctx, char const *const name,
		uint32_t const size, bool const has_size)
{
	(void) size;
	(void) has_size;
	sd_sink_ctx_t *const s = (sd_sink_ctx_t *) ctx;

	size_t const len = strlen(name);
	if ((len == 0u) || (len >= sizeof s->name))
	{
		s->name_too_long = true;
		return false;
	}
	memcpy(s->name, name, len + 1u);

	FRESULT const res = f_open(&s->file, s->name, FA_CREATE_NEW | FA_WRITE);
	if (res != FR_OK)
	{
		s->last_err = res;
		return false;
	}
	s->file_open = true;
	return true;
}

static bool sd_sink_write(void *const ctx, uint8_t const *const data,
		size_t const len)
{
	sd_sink_ctx_t *const s = (sd_sink_ctx_t *) ctx;
	UINT written = 0u;
	FRESULT const res = f_write(&s->file, data, (UINT) len, &written);
	if ((res != FR_OK) || (written != (UINT) len))
	{
		s->last_err = (res != FR_OK) ? res : FR_DISK_ERR;
		return false;
	}
	return true;
}

static bool sd_sink_close(void *const ctx, bool const ok)
{
	sd_sink_ctx_t *const s = (sd_sink_ctx_t *) ctx;
	if (!s->file_open)
	{
		return true;
	}
	FRESULT const res = f_close(&s->file);
	s->file_open = false;
	if (!ok)
	{
		f_unlink(s->name);
		return true;
	}
	if (res != FR_OK)
	{
		s->last_err = res;
		return false;
	}
	return true;
}

/* ---- console commands ----------------------------------------------------- */

static bool require_mounted(void)
{
	if (!mounted)
	{
		flash_puts("No card mounted (insert card or run 'mount')");
		return false;
	}
	return true;
}

static bool confirm_yes(char const *const action, char const *const target)
{
	xprintf("%s '%s'? [y/N] ", action, target);
	uint32_t blink_at = now_ticks();
	for (;;)
	{
		uint32_t const t = now_ticks();
		floppy_mgr_poll(t);
		mbox_mgr_poll();
		if ((t - blink_at) >= BLINK_MS * TICKS_PER_MS)
		{
			blink_at = t;
			led1_state = !led1_state;
			board_led(BOARD_LED1, led1_state);
		}
		if (uart_readOccupancy(BSP_UART_TERMINAL) != 0u)
		{
			char const c = (char) uart_read(BSP_UART_TERMINAL);
			if ((c == 'y') || (c == 'Y'))
			{
				xputs("y\n");
				return true;
			}
			if (c == 0x03)
			{
				xputs("^C\n");
				return false;
			}
			xputs("n\n");
			return false;
		}
	}
}

static void cmd_rx(void)
{
	if (!require_mounted())
	{
		return;
	}

	/* Flush any pending floppy write before entering blocking YMODEM transfer */
	(void) floppy_mgr_flush();

	flash_puts("Waiting for YMODEM sender (Ctrl-X twice to cancel)...");

	static ymodem_io_t const io =
	{ ym_uart_putc, ym_uart_getc, ym_on_packet };
	static ymodem_sink_t const sink =
	{ sd_sink_open, sd_sink_write, sd_sink_close };

	sd_sink_ctx_t sctx;
	memset(&sctx, 0, sizeof sctx);
	uint32_t received = 0u;

	ymodem_result_t const res = ymodem_receive(&io, NULL, &sink, &sctx,
			&received);

	xputc('\n');
	if (res == YMODEM_OK)
	{
		xprintf("Saved '%s' (%lu bytes)\n", sctx.name, received);
	}
	else if ((res == YMODEM_ERR_SINK) && sctx.name_too_long)
	{
		flash_puts("Upload rejected: filename too long");
	}
	else if ((res == YMODEM_ERR_SINK) && (sctx.last_err == FR_EXIST))
	{
		xprintf("Upload refused: '%s' already exists (use 'rm' first)\n",
				sctx.name);
	}
	else if (res == YMODEM_ERR_SINK)
	{
		xprintf("Upload failed: %s\n", fresult_str(sctx.last_err));
	}
	else
	{
		xprintf("Upload failed: %s\n", ymodem_result_str(res));
	}
}

static void cmd_rm(char const *const name)
{
	if (!require_mounted())
	{
		return;
	}
	if (name == NULL)
	{
		flash_puts("Usage: rm <file>");
		return;
	}
	if (floppy_mgr_is_file_mounted(name))
	{
		xprintf("rm '%s': image is mounted (use 'fdc unmount' first)\n", name);
		return;
	}

	FILINFO fno;
	FRESULT res = f_stat(name, &fno);
	if (res != FR_OK)
	{
		xprintf("rm '%s': %s\n", name, fresult_str(res));
		return;
	}

	if (!confirm_yes("Delete", name))
	{
		flash_puts("Aborted");
		return;
	}

	res = f_unlink(name);
	if (res != FR_OK)
	{
		xprintf("rm '%s': %s\n", name, fresult_str(res));
		return;
	}
	xprintf("Deleted '%s'\n", name);
}

static void cmd_mv(char const *const old_name, char const *const new_name)
{
	if (!require_mounted())
	{
		return;
	}
	if ((old_name == NULL) || (new_name == NULL))
	{
		flash_puts("Usage: mv <old> <new>");
		return;
	}
	if (floppy_mgr_is_file_mounted(old_name))
	{
		xprintf("mv '%s': image is mounted (use 'fdc unmount' first)\n",
				old_name);
		return;
	}

	FRESULT const res = f_rename(old_name, new_name);
	if (res != FR_OK)
	{
		xprintf("mv: %s\n", fresult_str(res));
		return;
	}
	xprintf("Renamed '%s' -> '%s'\n", old_name, new_name);
}

static void print_bus_word(char const *const label, uint32_t const w)
{
	uint32_t const addr = w & 0xFFFFu;
	uint32_t const data = (w >> 16) & 0xFFu;
	char const rw = ((w & (1u << 24)) != 0u) ? 'R' : 'W';
	uint32_t const phi2 = (w >> 25) & 1u;
	xprintf("%-8s A=$%04lX D=$%02lX %c PHI2=%lu  (0x%08lX)\n", label, addr,
			data, rw, phi2, w);
}

static void cmd_bus(void)
{
	uint32_t const live = read_u32(BUS_MON_LIVE);
	uint32_t const last = read_u32(BUS_MON_LAST);
	uint32_t const count0 = read_u32(BUS_MON_COUNT);
	uint32_t const t0 = now_ticks();
	while ((now_ticks() - t0) < BUS_SAMPLE_MS * TICKS_PER_MS)
	{
	}
	uint32_t const count1 = read_u32(BUS_MON_COUNT);
	uint32_t const last_io = read_u32(BUS_MON_LAST_IO);
	uint32_t const io_count = read_u32(BUS_MON_IO_COUNT);
	uint32_t const edges = count1 - count0;
	uint32_t const khz_x10 = edges / 10u; /* edges in 100 ms -> 0.1 kHz */

	print_bus_word("LIVE:", live);
	print_bus_word("LAST:", last);
	xprintf("COUNT:   %lu (PHI2 ~%lu.%lu kHz)\n", count1, khz_x10 / 10u,
			khz_x10 % 10u);
	if (io_count == 0u)
	{
		flash_puts("LAST_IO: (none)");
	}
	else
	{
		print_bus_word("LAST_IO:", last_io);
	}
	xprintf("IO_CNT:  %lu\n", io_count);
}

typedef struct
{
	uint32_t word;
	uint32_t bit;
	uint32_t words_written;
} bit_writer_t;

static void bw_push_bit(bit_writer_t *const bw, uint32_t const val)
{
	if (val != 0u)
	{
		bw->word |= (1u << bw->bit);
	}
	bw->bit++;
	if (bw->bit == 32u)
	{
		write_u32(bw->word, FLOPPY_BUFDATA);
		bw->word = 0u;
		bw->bit = 0u;
		bw->words_written++;
	}
}

static void bw_push_byte_8e1(bit_writer_t *const bw, uint8_t const byte)
{
	bw_push_bit(bw, 0u); /* start bit */
	for (uint32_t i = 0u; i < 8u; i++)
	{
		bw_push_bit(bw, ((uint32_t) byte >> i) & 1u);
	}
	bw_push_bit(bw, osi_even_parity(byte));
	bw_push_bit(bw, 1u); /* stop bit */
}

static void cmd_fdc_test(void)
{
	/* Disable virtual boot and unmount SD images so test track stays loaded */
	floppy_mgr_disable_vboot();
	floppy_mgr_unmount_all();

	/* Disable valid flag while filling the 8 KB track buffer */
	write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP, FLOPPY_DRIVE0);
	write_u32(FLOPPY_TRACKLEN_525, FLOPPY_TRACKLEN);
	write_u32(0u, FLOPPY_BUFADDR);

	bit_writer_t bw;
	bw.word = 0u;
	bw.bit = 0u;
	bw.words_written = 0u;

	/* 1000 bits idle '1' (500-bit index pulse + 4 ms post-index gap) */
	for (uint32_t i = 0u; i < 1000u; i++)
	{
		bw_push_bit(&bw, 1u);
	}
	/* 256 bytes 0x00..0xFF in 8E1 format (2816 bits) */
	for (uint32_t b = 0u; b < 256u; b++)
	{
		bw_push_byte_8e1(&bw, (uint8_t) b);
	}
	/* Pad remainder of the 25000-bit track with idle '1' */
	uint32_t const total_words = (FLOPPY_TRACKLEN_525 + 31u) / 32u;
	while (bw.words_written < total_words)
	{
		bw_push_bit(&bw, 1u);
	}

	/* Quick BRAM readback check on word 0 (gap) and auto-incremented address */
	uint32_t const end_addr = read_u32(FLOPPY_BUFADDR);
	write_u32(0u, FLOPPY_BUFADDR);
	uint32_t const w0 = read_u32(FLOPPY_BUFDATA);

	write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
	write_u32(FLOPPY_DRV_MOUNTED | FLOPPY_DRV_WP | FLOPPY_DRV_VALID,
			FLOPPY_DRIVE0);
	write_u32(FLOPPY_CTRL_EN, FLOPPY_CTRL);

	xprintf("Loaded 5.25\" test track: 1000-bit gap + $00..$FF (8E1),"
			" %lu words (end=%lu w0=0x%08lX)\n", bw.words_written, end_addr,
			w0);
	floppy_mgr_print_status();
}

static char *next_token(char **const cursor)
{
	char *p = *cursor;
	while ((*p == ' ') || (*p == '\t'))
	{
		p++;
	}
	if (*p == '\0')
	{
		*cursor = p;
		return NULL;
	}
	char *const start = p;
	while ((*p != '\0') && (*p != ' ') && (*p != '\t'))
	{
		p++;
	}
	if (*p != '\0')
	{
		*p = '\0';
		p++;
	}
	*cursor = p;
	return start;
}

static void cmd_fdc_mount(char **const cursor)
{
	if (!require_mounted())
	{
		return;
	}
	char const *const drv_s = next_token(cursor);
	char const *const file_s = next_token(cursor);
	if ((drv_s == NULL) || (file_s == NULL))
	{
		flash_puts("Usage: fdc mount <0|1> <file> [525|8] [ss|ds] [ro|rw]");
		return;
	}

	uint8_t drv_idx = 0u;
	if (strcmp(drv_s, "0") == 0)
	{
		drv_idx = 0u;
	}
	else if (strcmp(drv_s, "1") == 0)
	{
		drv_idx = 1u;
	}
	else
	{
		flash_puts("Drive must be 0 or 1");
		return;
	}

	int8_t hint_8inch = -1;
	uint8_t hint_sides = 0u;
	int8_t hint_wp = -1;
	for (;;)
	{
		char const *const opt = next_token(cursor);
		if (opt == NULL)
		{
			break;
		}
		if ((strcmp(opt, "525") == 0) || (strcmp(opt, "5.25") == 0))
		{
			hint_8inch = 0;
		}
		else if (strcmp(opt, "8") == 0)
		{
			hint_8inch = 1;
		}
		else if ((strcmp(opt, "ss") == 0) || (strcmp(opt, "1") == 0))
		{
			hint_sides = 1u;
		}
		else if ((strcmp(opt, "ds") == 0) || (strcmp(opt, "2") == 0))
		{
			hint_sides = 2u;
		}
		else if ((strcmp(opt, "ro") == 0) || (strcmp(opt, "wp") == 0))
		{
			hint_wp = 1;
		}
		else if (strcmp(opt, "rw") == 0)
		{
			hint_wp = 0;
		}
		else
		{
			xprintf("Unknown option '%s' (expected 525, 8, ss, ds, ro, rw)\n",
					opt);
			return;
		}
	}

	floppy_mgr_mount(drv_idx, file_s, hint_8inch, hint_sides, hint_wp);
}

static void cmd_fdc_wp(char **const cursor)
{
	char const *const drv_s = next_token(cursor);
	if (drv_s == NULL)
	{
		flash_puts("Usage: fdc wp <0|1> [on|off]");
		return;
	}

	uint8_t drv_idx = 0u;
	if (strcmp(drv_s, "0") == 0)
	{
		drv_idx = 0u;
	}
	else if (strcmp(drv_s, "1") == 0)
	{
		drv_idx = 1u;
	}
	else
	{
		flash_puts("Drive must be 0 or 1");
		return;
	}

	char const *const val = next_token(cursor);
	if (val == NULL)
	{
		floppy_mgr_set_wp(drv_idx, !floppy_mgr_get_wp(drv_idx));
	}
	else if ((strcmp(val, "on") == 0) || (strcmp(val, "1") == 0)
			|| (strcmp(val, "ro") == 0))
	{
		floppy_mgr_set_wp(drv_idx, true);
	}
	else if ((strcmp(val, "off") == 0) || (strcmp(val, "0") == 0)
			|| (strcmp(val, "rw") == 0))
	{
		floppy_mgr_set_wp(drv_idx, false);
	}
	else
	{
		flash_puts("Usage: fdc wp <0|1> [on|off]");
	}
}

static void cmd_fdc_unmount(char **const cursor)
{
	char const *const drv_s = next_token(cursor);
	if (drv_s == NULL)
	{
		flash_puts("Usage: fdc unmount <0|1|all>");
		return;
	}
	if (strcmp(drv_s, "0") == 0)
	{
		floppy_mgr_unmount(0u);
		flash_puts("DRIVE0: unmounted");
	}
	else if (strcmp(drv_s, "1") == 0)
	{
		floppy_mgr_unmount(1u);
		flash_puts("DRIVE1: unmounted");
	}
	else if (strcmp(drv_s, "all") == 0)
	{
		floppy_mgr_unmount_all();
		flash_puts("All drives unmounted");
	}
	else
	{
		flash_puts("Usage: fdc unmount <0|1|all>");
	}
}

static void cmd_fdc_rtc(char **const cursor)
{
	char const *const sub = next_token(cursor);
	if (sub == NULL)
	{
		floppy_mgr_print_rtc();
		return;
	}
	if (strcmp(sub, "off") == 0)
	{
		floppy_mgr_rtc_off();
		return;
	}
	if (strcmp(sub, "clock") == 0)
	{
		char const *const val = next_token(cursor);
		if ((val != NULL) && (strcmp(val, "phi2") == 0))
		{
			floppy_mgr_set_rtc_clock(false);
		}
		else if ((val != NULL) && (strcmp(val, "real") == 0))
		{
			floppy_mgr_set_rtc_clock(true);
		}
		else
		{
			flash_puts("Usage: fdc rtc clock <phi2|real>");
		}
		return;
	}
	if ((strcmp(sub, "irqa") == 0) || (strcmp(sub, "irqb") == 0))
	{
		char const *const val = next_token(cursor);
		uint8_t mode = 0u;
		if ((val == NULL) || !floppy_mgr_parse_rtc_irq_mode(val, &mode))
		{
			flash_puts("Usage: fdc rtc <irqa|irqb> <off|irq|nmi|both>");
			return;
		}
		floppy_mgr_set_rtc_irq_mode((sub[3] == 'b') ? 1u : 0u, mode);
		return;
	}

	uint8_t pin_idx = 0u;
	if (strcmp(sub, "ca1") == 0)
	{
		pin_idx = 0u;
	}
	else if (strcmp(sub, "ca2") == 0)
	{
		pin_idx = 1u;
	}
	else if (strcmp(sub, "cb1") == 0)
	{
		pin_idx = 2u;
	}
	else if (strcmp(sub, "cb2") == 0)
	{
		pin_idx = 3u;
	}
	else
	{
		flash_puts("Usage: fdc rtc [off | clock <phi2|real> | <ca1..cb2> <rate|off> | <irqa|irqb> <off|irq|nmi|both>]");
		return;
	}

	char const *const val = next_token(cursor);
	uint32_t ticks = 0u;
	if ((val == NULL) || !floppy_mgr_parse_rtc_rate(val, &ticks))
	{
		flash_puts("Rate: off | <N>us | <N>ms | <N>s | <N>hz (2 us .. 16.77 s)");
		return;
	}
	floppy_mgr_set_rtc_pin(pin_idx, ticks);
}

static void cmd_fdc(char **const cursor)
{
	char const *const sub = next_token(cursor);
	if ((sub == NULL) || (strcmp(sub, "status") == 0))
	{
		floppy_mgr_print_status();
	}
	else if (strcmp(sub, "mount") == 0)
	{
		cmd_fdc_mount(cursor);
	}
	else if ((strcmp(sub, "unmount") == 0) || (strcmp(sub, "umount") == 0))
	{
		cmd_fdc_unmount(cursor);
	}
	else if (strcmp(sub, "wp") == 0)
	{
		cmd_fdc_wp(cursor);
	}
	else if ((strcmp(sub, "flush") == 0) || (strcmp(sub, "sync") == 0))
	{
		if (floppy_mgr_flush())
		{
			flash_puts("Flushed");
		}
	}
	else if (strcmp(sub, "config") == 0)
	{
		floppy_mgr_print_config();
	}
	else if (strcmp(sub, "save") == 0)
	{
		if (require_mounted())
		{
			floppy_mgr_save_config();
		}
	}
	else if (strcmp(sub, "reload") == 0)
	{
		if (require_mounted())
		{
			floppy_mgr_load_config();
		}
	}
	else if (strcmp(sub, "type") == 0)
	{
		char const *const val = next_token(cursor);
		if (val == NULL)
		{
			flash_puts("Usage: fdc type <auto|525|8>");
		}
		else if (strcmp(val, "auto") == 0)
		{
			floppy_mgr_set_cfg_type(-1);
		}
		else if ((strcmp(val, "525") == 0) || (strcmp(val, "5.25") == 0))
		{
			floppy_mgr_set_cfg_type(0);
		}
		else if (strcmp(val, "8") == 0)
		{
			floppy_mgr_set_cfg_type(1);
		}
		else
		{
			flash_puts("Usage: fdc type <auto|525|8>");
		}
	}
	else if (strcmp(sub, "sides") == 0)
	{
		char const *const val = next_token(cursor);
		if (val == NULL)
		{
			flash_puts("Usage: fdc sides <auto|1|2|ss|ds>");
		}
		else if (strcmp(val, "auto") == 0)
		{
			floppy_mgr_set_cfg_sides(0u);
		}
		else if ((strcmp(val, "1") == 0) || (strcmp(val, "ss") == 0))
		{
			floppy_mgr_set_cfg_sides(1u);
		}
		else if ((strcmp(val, "2") == 0) || (strcmp(val, "ds") == 0))
		{
			floppy_mgr_set_cfg_sides(2u);
		}
		else
		{
			flash_puts("Usage: fdc sides <auto|1|2|ss|ds>");
		}
	}
	else if (strcmp(sub, "bootmenu") == 0)
	{
		char const *const val = next_token(cursor);
		if (val == NULL)
		{
			flash_puts("Usage: fdc bootmenu <auto|on|off>");
		}
		else if (strcmp(val, "auto") == 0)
		{
			floppy_mgr_set_cfg_boot_menu(FLOPPY_BOOT_AUTO);
		}
		else if ((strcmp(val, "on") == 0) || (strcmp(val, "1") == 0))
		{
			floppy_mgr_set_cfg_boot_menu(FLOPPY_BOOT_ON);
		}
		else if ((strcmp(val, "off") == 0) || (strcmp(val, "0") == 0))
		{
			floppy_mgr_set_cfg_boot_menu(FLOPPY_BOOT_OFF);
		}
		else
		{
			flash_puts("Usage: fdc bootmenu <auto|on|off>");
		}
	}
	else if (strcmp(sub, "rtc") == 0)
	{
		cmd_fdc_rtc(cursor);
	}
	else if (strcmp(sub, "trace") == 0)
	{
		char const *const val = next_token(cursor);
		if (val == NULL)
		{
			floppy_mgr_set_trace(!floppy_mgr_get_trace());
		}
		else if (strcmp(val, "on") == 0)
		{
			floppy_mgr_set_trace(true);
		}
		else if (strcmp(val, "off") == 0)
		{
			floppy_mgr_set_trace(false);
		}
		else
		{
			flash_puts("Usage: fdc trace [on|off]");
		}
	}
	else if (strcmp(sub, "test") == 0)
	{
		cmd_fdc_test();
	}
	else if (strcmp(sub, "valid") == 0)
	{
		uint32_t const d0 = read_u32(FLOPPY_DRIVE0);
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
		write_u32(d0 | FLOPPY_DRV_MOUNTED | FLOPPY_DRV_VALID, FLOPPY_DRIVE0);
		floppy_mgr_print_status();
	}
	else if (strcmp(sub, "clear") == 0)
	{
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
		floppy_mgr_print_status();
	}
	else if (strcmp(sub, "off") == 0)
	{
		floppy_mgr_disable_vboot();
		floppy_mgr_unmount_all();
		floppy_mgr_print_status();
	}
	else
	{
		flash_puts("Usage: fdc [status|mount|unmount|wp|flush|config|save|reload|"
				"type|sides|bootmenu|trace|test|valid|clear|off]");
	}
}

static void run_command(char *line)
{
	char *cursor = line;
	char const *const cmd = next_token(&cursor);
	if (cmd == NULL)
	{
		return;
	}

	if ((strcmp(cmd, "ls") == 0) || (strcmp(cmd, "l") == 0))
	{
		if (mounted)
		{
			list_root();
		}
		else
		{
			mount_and_list();
		}
	}
	else if (strcmp(cmd, "mount") == 0)
	{
		mount_and_list();
	}
	else if (strcmp(cmd, "rx") == 0)
	{
		cmd_rx();
	}
	else if (strcmp(cmd, "rm") == 0)
	{
		char const *const arg1 = next_token(&cursor);
		cmd_rm(arg1);
	}
	else if (strcmp(cmd, "mv") == 0)
	{
		char const *const arg1 = next_token(&cursor);
		char const *const arg2 = next_token(&cursor);
		cmd_mv(arg1, arg2);
	}
	else if (strcmp(cmd, "bus") == 0)
	{
		cmd_bus();
	}
	else if (strcmp(cmd, "fdc") == 0)
	{
		cmd_fdc(&cursor);
	}
	else if (strcmp(cmd, "menu") == 0)
	{
		mbox_mgr_print_status();
	}
	else if ((strcmp(cmd, "help") == 0) || (strcmp(cmd, "?") == 0))
	{
		print_help();
	}
	else
	{
		xprintf("Unknown command '%s' (type 'help')\n", cmd);
	}
}

static void print_prompt(void)
{
	xputs("> ");
}

int main(void)
{
	bsp_init();
	board_init();
	spi_flash_init();
	floppy_mgr_init();
	mbox_mgr_init(sd_is_mounted_cb, mount_and_list);
	xdev_out(console_putc);

	xputs("\nc1p_floppy firmware, built " __DATE__ " " __TIME__ "\n");
	if (!spi_flash_str_valid())
	{
		/* Kept in RAM (xputs): the flash string table is unusable here */
		xputs("WARNING: flash strings @0x18C000 missing/stale; "
				"flash c1p_floppy_fw.hex\n");
	}
	print_help();

	bool stable = board_card_present();
	bool last_raw = stable;
	uint32_t changed_at = now_ticks();
	uint32_t blink_at = now_ticks();
	card_changed(stable);
	print_prompt();

	char cmd_buf[CMD_BUF_SIZE];
	size_t cmd_len = 0u;
	bool prev_cr = false;

	for (;;)
	{
		uint32_t const t = now_ticks();

		/* poll floppy drive step/select/side events and C1P mailbox */
		floppy_mgr_poll(t);
		mbox_mgr_poll();

		/* card detect with debouncing */
		bool const raw = board_card_present();
		if (raw != last_raw)
		{
			last_raw = raw;
			changed_at = t;
		}
		else if ((raw != stable)
				&& ((t - changed_at) >= DEBOUNCE_MS * TICKS_PER_MS))
		{
			stable = raw;
			xputc('\n');
			card_changed(stable);
			print_prompt();
			if (cmd_len > 0u)
			{
				cmd_buf[cmd_len] = '\0';
				xputs(cmd_buf);
			}
		}

		/* alive indicator */
		if ((t - blink_at) >= BLINK_MS * TICKS_PER_MS)
		{
			blink_at = t;
			led1_state = !led1_state;
			board_led(BOARD_LED1, led1_state);
		}

		/* non-blocking line input */
		if (uart_readOccupancy(BSP_UART_TERMINAL) != 0u)
		{
			char const c = (char) uart_read(BSP_UART_TERMINAL);
			if ((c == '\n') && prev_cr)
			{
				prev_cr = false;
				continue;
			}
			prev_cr = (c == '\r');

			if ((c == '\r') || (c == '\n'))
			{
				xputc('\n');
				cmd_buf[cmd_len] = '\0';
				run_command(cmd_buf);
				cmd_len = 0u;
				print_prompt();
			}
			else if (c == 0x03)
			{
				xputs("^C\n");
				cmd_len = 0u;
				print_prompt();
			}
			else if ((c == '\b') || (c == 0x7F))
			{
				if (cmd_len > 0u)
				{
					cmd_len--;
					xputs("\b \b");
				}
			}
			else if ((c >= 0x20) && (c <= 0x7E))
			{
				if (cmd_len + 1u < sizeof cmd_buf)
				{
					cmd_buf[cmd_len] = c;
					cmd_len++;
					xputc(c);
				}
			}
		}
	}
}
