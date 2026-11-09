/*
 * c1p_floppy: minimal bring-up firmware.
 *
 * - Console on UART0 (FT4232H channel C, 115200 8N1).
 * - LED1 blinks as an alive indicator; LED2 is on while a card is mounted.
 * - Watches the microSD card detect; on insertion it initializes the card,
 *   mounts it with FatFs and lists the root directory.
 * - Commands: 'l' remounts and lists again (needed with the microSD extender,
 *   whose card detect always reads "present"), '?' prints the help.
 */
#include <stdbool.h>
#include <stdint.h>

#include "bsp.h"
#include "uart.h"

#include "ff.h"
#include "xprintf.h"

#include "board.h"
#include "sd_spi.h"

#define TICKS_PER_MS     (SYSTEM_CLINT_HZ / 1000u)
#define DEBOUNCE_MS      50u
#define BLINK_MS         500u

static FATFS fs;
static bool mounted;

static char const* const fresult_names[] = {
    "FR_OK", "FR_DISK_ERR", "FR_INT_ERR", "FR_NOT_READY", "FR_NO_FILE", "FR_NO_PATH",
    "FR_INVALID_NAME", "FR_DENIED", "FR_EXIST", "FR_INVALID_OBJECT", "FR_WRITE_PROTECTED",
    "FR_INVALID_DRIVE", "FR_NOT_ENABLED", "FR_NO_FILESYSTEM", "FR_MKFS_ABORTED", "FR_TIMEOUT",
    "FR_LOCKED", "FR_NOT_ENOUGH_CORE", "FR_TOO_MANY_OPEN_FILES", "FR_INVALID_PARAMETER"
};

static char const* fresult_str(FRESULT const res)
{
    if ((unsigned)res < sizeof fresult_names / sizeof fresult_names[0]) {
        return fresult_names[res];
    }
    return "FR_?";
}

static void console_putc(int c)
{
    uart_write(BSP_UART_TERMINAL, c);
}

static uint32_t now_ms(void)
{
    return clint_getTime(BSP_CLINT) / TICKS_PER_MS;   /* wraps after 49 days */
}

static void print_help(void)
{
    xputs("Commands: l = mount and list the card again, ? = help\n");
}

static void print_card_info(void)
{
    uint32_t const type = sd_card_type();
    char const* name = "SDv1";
    if ((type & SD_CT_SDC2) != 0u) {
        name = ((type & SD_CT_BLOCK) != 0u) ? "SDv2 HC/XC" : "SDv2 SC";
    }
    xprintf("Card: %s, %lu MB, SPI clock %lu kHz\n", name,
            sd_sector_count() / 2048u, sd_clock_hz() / 1000u);
}

static void print_volume_info(void)
{
    char const* fat = "FAT?";
    switch (fs.fs_type) {
    case FS_FAT12: fat = "FAT12"; break;
    case FS_FAT16: fat = "FAT16"; break;
    case FS_FAT32: fat = "FAT32"; break;
    default: break;
    }
    xprintf("Volume: %s, cluster %u bytes\n", fat, fs.csize * 512u);
}

static void list_root(void)
{
    DIR dir;
    FILINFO fno;
    FRESULT res = f_opendir(&dir, "/");
    if (res != FR_OK) {
        xprintf("f_opendir: %s\n", fresult_str(res));
        return;
    }

    uint32_t files = 0u;
    uint32_t dirs = 0u;
    uint32_t bytes = 0u;
    xputs("Directory of /\n");
    for (;;) {
        res = f_readdir(&dir, &fno);
        if ((res != FR_OK) || (fno.fname[0] == '\0')) {
            break;
        }
        uint32_t const year = (fno.fdate >> 9) + 1980u;
        uint32_t const month = (fno.fdate >> 5) & 15u;
        uint32_t const day = fno.fdate & 31u;
        uint32_t const hour = fno.ftime >> 11;
        uint32_t const minute = (fno.ftime >> 5) & 63u;
        xprintf("  %04lu-%02lu-%02lu %02lu:%02lu  ", year, month, day, hour, minute);
        if ((fno.fattrib & AM_DIR) != 0u) {
            xprintf("%10s  %s\n", "<DIR>", fno.fname);
            dirs++;
        } else {
            xprintf("%10lu  %s\n", fno.fsize, fno.fname);
            files++;
            bytes += fno.fsize;
        }
    }
    if (res != FR_OK) {
        xprintf("f_readdir: %s\n", fresult_str(res));
    }
    xprintf("%lu file(s), %lu bytes, %lu dir(s)\n", files, bytes, dirs);
    f_closedir(&dir);
}

static void unmount(void)
{
    if (mounted) {
        f_unmount("");
        mounted = false;
    }
    board_led(BOARD_LED2, false);
}

static void mount_and_list(void)
{
    unmount();
    FRESULT const res = f_mount(&fs, "", 1);
    if (res != FR_OK) {
        xprintf("Mount failed: %s", fresult_str(res));
        if ((res == FR_NOT_READY) && (sd_init_result() != SD_OK)) {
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
    if (present) {
        xputs("Card inserted\n");
        mount_and_list();
    } else {
        xputs("No card\n");
        unmount();
    }
}

int main(void)
{
    bsp_init();
    board_init();
    xdev_out(console_putc);

    xputs("\nc1p_floppy bring-up firmware, built " __DATE__ " " __TIME__ "\n");
    print_help();

    bool stable = board_card_present();
    bool last_raw = stable;
    uint32_t changed_at = now_ms();
    uint32_t blink_at = now_ms();
    bool led1 = false;
    card_changed(stable);

    for (;;) {
        uint32_t const t = now_ms();

        /* card detect with debouncing */
        bool const raw = board_card_present();
        if (raw != last_raw) {
            last_raw = raw;
            changed_at = t;
        } else if ((raw != stable) && ((t - changed_at) >= DEBOUNCE_MS)) {
            stable = raw;
            card_changed(stable);
        }

        /* alive indicator */
        if ((t - blink_at) >= BLINK_MS) {
            blink_at = t;
            led1 = !led1;
            board_led(BOARD_LED1, led1);
        }

        /* console commands */
        if (uart_readOccupancy(BSP_UART_TERMINAL) != 0u) {
            char const c = uart_read(BSP_UART_TERMINAL);
            if ((c == 'l') || (c == 'L')) {
                mount_and_list();
            } else if (c == '?') {
                print_help();
            }
        }
    }
}
