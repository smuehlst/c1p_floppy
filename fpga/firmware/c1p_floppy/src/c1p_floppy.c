/*
 * c1p_floppy: Sapphire RISC-V firmware with serial console and YMODEM upload.
 *
 * - Console on UART0 (FT4232H channel C, 115200 8N1).
 * - LED1 blinks as an alive indicator (and toggles per packet during YMODEM);
 *   LED2 is on while a microSD card is mounted.
 * - Watches the microSD card detect; on insertion it initializes the card,
 *   mounts it with FatFs and lists the root directory.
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
#include "floppy_regs.h"
#include "sd_spi.h"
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

static char const *const fresult_names[] =
{ "FR_OK", "FR_DISK_ERR", "FR_INT_ERR", "FR_NOT_READY", "FR_NO_FILE",
		"FR_NO_PATH", "FR_INVALID_NAME", "FR_DENIED", "FR_EXIST",
		"FR_INVALID_OBJECT", "FR_WRITE_PROTECTED", "FR_INVALID_DRIVE",
		"FR_NOT_ENABLED", "FR_NO_FILESYSTEM", "FR_MKFS_ABORTED", "FR_TIMEOUT",
		"FR_LOCKED", "FR_NOT_ENOUGH_CORE", "FR_TOO_MANY_OPEN_FILES",
		"FR_INVALID_PARAMETER" };

static char const* fresult_str(FRESULT const res)
{
	if ((unsigned) res < sizeof fresult_names / sizeof fresult_names[0])
	{
		return fresult_names[res];
	}
	return "FR_?";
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
	xputs("Commands:\n"
			"  ls (l)          list files on /\n"
			"  mount           remount the microSD card and list /\n"
			"  rx              upload a file to / via YMODEM (no overwrite)\n"
			"  rm <file>       delete a file (prompts for confirmation)\n"
			"  mv <old> <new>  rename a file\n"
			"  bus             show C1P bus monitor (LIVE, LAST, COUNT, $C0xx)\n"
			"  fdc [test|valid|clear|off]  floppy drive status / test track\n"
			"  help (?)        show this help\n");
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
	xputs("Directory of /\n");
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
	if (mounted)
	{
		f_unmount("");
		mounted = false;
	}
	board_led(BOARD_LED2, false);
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
		return;
	}
	mounted = true;
	board_led(BOARD_LED2, true);
	print_card_info();
	print_volume_info();
	list_root();
}

static void card_changed(bool const present)
{
	if (present)
	{
		xputs("Card inserted\n");
		mount_and_list();
	}
	else
	{
		xputs("No card\n");
		unmount();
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
		xputs("No card mounted (insert card or run 'mount')\n");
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

	xputs("Waiting for YMODEM sender (Ctrl-X twice to cancel)...\n");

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
		xputs("Upload rejected: filename too long\n");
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
		xputs("Usage: rm <file>\n");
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
		xputs("Aborted\n");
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
		xputs("Usage: mv <old> <new>\n");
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
		xputs("LAST_IO: (none)\n");
	}
	else
	{
		print_bus_word("LAST_IO:", last_io);
	}
	xprintf("IO_CNT:  %lu\n", io_count);
}

static uint8_t even_parity(uint8_t const b)
{
	uint8_t p = b ^ (uint8_t) (b >> 4);
	p ^= (uint8_t) (p >> 2);
	p ^= (uint8_t) (p >> 1);
	return p & 1u;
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
	bw_push_bit(bw, even_parity(byte));
	bw_push_bit(bw, 1u); /* stop bit */
}

static void print_drive_reg(uint32_t const idx, uint32_t const reg)
{
	uint32_t const trk = (reg >> FLOPPY_DRV_TRACK_SHIFT)
			& FLOPPY_DRV_TRACK_MASK;
	xprintf("DRIVE%lu:  trk=%2lu side=%lu mnt=%lu wp=%lu valid=%lu flt=%lu"
			"  (0x%08lX)\n", idx, trk,
			(reg & FLOPPY_DRV_SIDE) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_MOUNTED) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_WP) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_VALID) != 0u ? 1ul : 0ul,
			(reg & FLOPPY_DRV_FAULT) != 0u ? 1ul : 0ul, reg);
}

static void cmd_fdc_status(void)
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
	xprintf("TRKLEN:  %lu bits\n", tlen);
}

static void cmd_fdc_test(void)
{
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
	cmd_fdc_status();
}

static void cmd_fdc(char const *const sub)
{
	if ((sub == NULL) || (strcmp(sub, "status") == 0))
	{
		cmd_fdc_status();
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
		cmd_fdc_status();
	}
	else if (strcmp(sub, "clear") == 0)
	{
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
		cmd_fdc_status();
	}
	else if (strcmp(sub, "off") == 0)
	{
		write_u32(0u, FLOPPY_CTRL);
		write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE0);
		write_u32(FLOPPY_DRV_WP, FLOPPY_DRIVE1);
		write_u32(FLOPPY_EV_ALL, FLOPPY_STATUS);
		cmd_fdc_status();
	}
	else
	{
		xputs("Usage: fdc [status|test|valid|clear|off]\n");
	}
}

static char* next_token(char **const cursor)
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

static void run_command(char *line)
{
	char *cursor = line;
	char const *const cmd = next_token(&cursor);
	if (cmd == NULL)
	{
		return;
	}

	char const *const arg1 = next_token(&cursor);
	char const *const arg2 = next_token(&cursor);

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
		cmd_rm(arg1);
	}
	else if (strcmp(cmd, "mv") == 0)
	{
		cmd_mv(arg1, arg2);
	}
	else if (strcmp(cmd, "bus") == 0)
	{
		cmd_bus();
	}
	else if (strcmp(cmd, "fdc") == 0)
	{
		cmd_fdc(arg1);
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
	xdev_out(console_putc);

	xputs("\nc1p_floppy firmware, built " __DATE__ " " __TIME__ "\n");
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
