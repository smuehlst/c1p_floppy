/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * board: GPIO0 of the c1p_floppy board (top.vhd).
 *
 *   bit 0  LED1 (D5), output, high = on
 *   bit 1  LED2 (D6), output, high = on
 *   bit 2  SW2 (BTNUSR1), input, low = pressed
 *   bit 3  microSD card detect (T_SD_DET_N), input, low = card present
 *
 * With the microSD extender the pseudo card stays in J3, so card detect always
 * reads "present".
 */
#ifndef BOARD_H
#define BOARD_H

#include <stdbool.h>
#include <stdint.h>

#include "soc.h"
#include "gpio.h"

#define BOARD_GPIO       SYSTEM_GPIO_0_IO_CTRL
#define BOARD_LED1       (1u << 0)
#define BOARD_LED2       (1u << 1)
#define BOARD_BUTTON_N   (1u << 2)
#define BOARD_SD_DET_N   (1u << 3)

static inline void board_init(void)
{
	gpio_setOutput(BOARD_GPIO, 0u);
	gpio_setOutputEnable(BOARD_GPIO, BOARD_LED1 | BOARD_LED2);
}

static inline bool board_card_present(void)
{
	return (gpio_getInput(BOARD_GPIO) & BOARD_SD_DET_N) == 0u;
}

static inline void board_led(uint32_t const mask, bool const on)
{
	uint32_t const out = gpio_getOutput(BOARD_GPIO);
	if (on)
	{
		gpio_setOutput(BOARD_GPIO, out | mask);
	}
	else
	{
		gpio_setOutput(BOARD_GPIO, out & ~mask);
	}
}

#endif /* BOARD_H */
