/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * floppy_regs: APB3 slave 0 register map (c1p_floppy_apb.vhd).
 *
 * Base address: IO_APB_SLAVE_0_INPUT (0xF8100000, 4 KB window).
 *   0x000..0x018  Floppy drive controller + 8 KB track buffer window
 *   0x100..0x114  c1p_bus_monitor (LIVE, LAST, COUNT, LAST_IO, IO_COUNT)
 */
#ifndef FLOPPY_REGS_H
#define FLOPPY_REGS_H

#include "soc.h"

#define FLOPPY_BASE             IO_APB_SLAVE_0_INPUT

#define FLOPPY_CTRL             (FLOPPY_BASE + 0x000u)
#define FLOPPY_STATUS           (FLOPPY_BASE + 0x004u)
#define FLOPPY_DRIVE0           (FLOPPY_BASE + 0x008u)
#define FLOPPY_DRIVE1           (FLOPPY_BASE + 0x00Cu)
#define FLOPPY_TRACKLEN         (FLOPPY_BASE + 0x010u)
#define FLOPPY_BUFADDR          (FLOPPY_BASE + 0x014u)
#define FLOPPY_BUFDATA          (FLOPPY_BASE + 0x018u)

/* Programmable 610 interval timer / RTC at offsets 0x020..0x030 */
#define FLOPPY_RTC_CTRL         (FLOPPY_BASE + 0x020u)
#define FLOPPY_RTC_CA1          (FLOPPY_BASE + 0x024u)
#define FLOPPY_RTC_CA2          (FLOPPY_BASE + 0x028u)
#define FLOPPY_RTC_CB1          (FLOPPY_BASE + 0x02Cu)
#define FLOPPY_RTC_CB2          (FLOPPY_BASE + 0x030u)
#define FLOPPY_RTC_CH_REG(idx)  (FLOPPY_RTC_CA1 + ((uint32_t) (idx) << 2))

/* RTC_CTRL bits */
#define FLOPPY_RTC_EN           (1u << 0)
#define FLOPPY_RTC_CLK_REAL     (1u << 1)
#define FLOPPY_RTC_IRQA_SHIFT   2u
#define FLOPPY_RTC_IRQB_SHIFT   4u
#define FLOPPY_RTC_IRQ_MASK     0x03u
#define FLOPPY_RTC_IRQA_ACT     (1u << 24)
#define FLOPPY_RTC_IRQB_ACT     (1u << 25)
#define FLOPPY_RTC_OUTS_SHIFT   26u
#define FLOPPY_RTC_OUTS_MASK    0x0Fu

/* RTC interrupt routing modes (2 bits per PIA IRQ line) */
#define FLOPPY_RTC_IRQ_OFF      0u
#define FLOPPY_RTC_IRQ_IRQ      1u
#define FLOPPY_RTC_IRQ_NMI      2u
#define FLOPPY_RTC_IRQ_BOTH     3u

/* 24-bit reload period range in ticks (0 = off, 2..16777215) */
#define FLOPPY_RTC_MIN_RELOAD   2u
#define FLOPPY_RTC_MAX_RELOAD   0xFFFFFFu

/* CTRL bits */
#define FLOPPY_CTRL_EN          (1u << 0)
#define FLOPPY_CTRL_8INCH       (1u << 1)
#define FLOPPY_CTRL_DS          (1u << 2)

/* STATUS bits: [3:0] sticky W1C events, [15:8] live flags, [31:16] bit_pos */
#define FLOPPY_EV_TRACK         (1u << 0)
#define FLOPPY_EV_DRIVE         (1u << 1)
#define FLOPPY_EV_SIDE          (1u << 2)
#define FLOPPY_EV_WRITTEN       (1u << 3)
#define FLOPPY_EV_ALL           0x0Fu

#define FLOPPY_ST_CUR_DRIVE     (1u << 8)
#define FLOPPY_ST_CUR_SIDE      (1u << 9)
#define FLOPPY_ST_DRIVE_EN      (1u << 10)
#define FLOPPY_ST_HEAD_LOAD     (1u << 11)
#define FLOPPY_ST_WRITE_EN      (1u << 12)
#define FLOPPY_ST_INDEX         (1u << 13)
#define FLOPPY_ST_TRACK_VALID   (1u << 14)
#define FLOPPY_ST_BUS_ACTIVE    (1u << 15)
#define FLOPPY_ST_BITPOS_SHIFT  16u
#define FLOPPY_ST_BITPOS_MASK   0xFFFFu

/* DRIVE0 / DRIVE1 bits */
#define FLOPPY_DRV_MOUNTED      (1u << 0)
#define FLOPPY_DRV_WP           (1u << 1)
#define FLOPPY_DRV_VALID        (1u << 2)
#define FLOPPY_DRV_FAULT        (1u << 3)
#define FLOPPY_DRV_SIDE         (1u << 4)
#define FLOPPY_DRV_TRACK_SHIFT  8u
#define FLOPPY_DRV_TRACK_MASK   0x7Fu

/* Track buffer geometry */
#define FLOPPY_BUF_WORDS        2048u
#define FLOPPY_TRACKLEN_525     25000u
#define FLOPPY_TRACKLEN_8       41667u

/* c1p_bus_monitor at offset 0x100 inside APB slave 0 */
#define BUS_MON_BASE            (FLOPPY_BASE + 0x100u)
#define BUS_MON_LIVE            (BUS_MON_BASE + 0x00u)
#define BUS_MON_LAST            (BUS_MON_BASE + 0x04u)
#define BUS_MON_COUNT           (BUS_MON_BASE + 0x08u)
#define BUS_MON_LAST_IO         (BUS_MON_BASE + 0x10u)
#define BUS_MON_IO_COUNT        (BUS_MON_BASE + 0x14u)

/* c1p_mailbox at offsets 0x200..0x20C (regs) and 0x400..0x7FC (256 B BRAM) */
#define MBOX_BASE               (FLOPPY_BASE + 0x200u)
#define MBOX_CTRL               (MBOX_BASE + 0x00u)
#define MBOX_STATUS             (MBOX_BASE + 0x04u)
#define MBOX_ARGS               (MBOX_BASE + 0x08u)
#define MBOX_RESP               (MBOX_BASE + 0x0Cu)
#define MBOX_BUF_BASE           (FLOPPY_BASE + 0x400u)
#define MBOX_BUF_REG(off)       (MBOX_BUF_BASE + ((uint32_t) (off) << 2))

/* MBOX_CTRL bits */
#define MBOX_CTRL_EN            (1u << 0)
#define MBOX_CTRL_FORCE_LOCK    (1u << 1)

/* MBOX_STATUS bits */
#define MBOX_ST_BUSY            (1u << 0)
#define MBOX_ST_ERR             (1u << 1)
#define MBOX_ST_UNLOCKED        (1u << 2)
#define MBOX_ST_CMD_SHIFT       8u
#define MBOX_ST_ARG0_SHIFT      16u
#define MBOX_ST_ARG1_SHIFT      24u

/* MBOX_ARGS bits */
#define MBOX_ARGS_ARG2_SHIFT    0u
#define MBOX_ARGS_ARG3_SHIFT    8u

/* MBOX_RESP bits (write atomically publishes response and clears BUSY) */
#define MBOX_RESP_LEN_SHIFT     0u
#define MBOX_RESP_CODE_SHIFT    8u
#define MBOX_RESP_ERR           (1u << 16)

#endif /* FLOPPY_REGS_H */
