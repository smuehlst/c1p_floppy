/*
 * SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
 * SPDX-License-Identifier: MIT
 */
/*
 * mbox_proto.h: Shared protocol definitions between the Challenger 1P 6502
 * on-screen disk selector (fpga/c1p_menu/) and the Sapphire RISC-V firmware
 * (fpga/firmware/c1p_floppy/src/mbox_mgr.c).
 *
 * C1P bus map ($C100-$C1FF, decoded by c1p_addr_decode / c1p_mailbox):
 *   $C100       STATUS (R) / UNLOCK (W: $A5 then $5A; any other value locks)
 *   $C101       CMD    (R/W; write while UNLOCKED & !BUSY triggers command)
 *   $C102       ARG0   (R/W)
 *   $C103       ARG1   (R/W)
 *   $C104       ARG2   (R/W)
 *   $C105       RES_LEN  (RO; payload bytes in $C110..$C1FF, 0..240)
 *   $C106       RES_CODE (RO; 0 = OK, non-zero = error code)
 *   $C107       ARG3 / REQ_LEN (R/W)
 *   $C108-$C10D Reserved (RO, reads $00)
 *   $C10E       MAGIC   (RO, fixed $43 = 'C')
 *   $C10F       VERSION (RO, fixed $01)
 *   $C110-$C1FF BUF[0..239] (R/W, 240-byte shared data window in 1 BRAM block)
 */
#ifndef MBOX_PROTO_H
#define MBOX_PROTO_H

#include <stdint.h>

/* C1P bus addresses */
#define C1P_MBOX_BASE           0xC100u
#define C1P_MBOX_STATUS         0xC100u
#define C1P_MBOX_UNLOCK         0xC100u
#define C1P_MBOX_CMD            0xC101u
#define C1P_MBOX_ARG0           0xC102u
#define C1P_MBOX_ARG1           0xC103u
#define C1P_MBOX_ARG2           0xC104u
#define C1P_MBOX_RES_LEN        0xC105u
#define C1P_MBOX_RES_CODE       0xC106u
#define C1P_MBOX_ARG3           0xC107u
#define C1P_MBOX_MAGIC          0xC10Eu
#define C1P_MBOX_VERSION        0xC10Fu
#define C1P_MBOX_BUF            0xC110u

#define C1P_MBOX_BUF_OFFSET     0x10u
#define C1P_MBOX_BUF_SIZE       240u

#define C1P_MBOX_UNLOCK_1       0xA5u
#define C1P_MBOX_UNLOCK_2       0x5Au
#define C1P_MBOX_LOCK_VAL       0x00u

#define C1P_MBOX_MAGIC_VAL      0x43u   /* 'C' */
#define C1P_MBOX_PROTO_VER      0x01u

/* C1P-side STATUS register ($C100) bits */
#define C1P_MBOX_ST_BUSY        0x80u
#define C1P_MBOX_ST_ERR         0x40u
#define C1P_MBOX_ST_UNLOCKED    0x20u

/* Mailbox commands ($C101) */
#define MBOX_CMD_LOAD_MENU      0x01u   /* ARG0 = chunk index (0..17) */
#define MBOX_CMD_GET_STATUS     0x02u   /* -> MBOX_ST_* binary record */
#define MBOX_CMD_LIST_FIRST     0x03u   /* ARG0/1 = start idx u16, ARG2 = flt */
#define MBOX_CMD_LIST_NEXT      0x04u   /* -> next directory entry */
#define MBOX_CMD_MOUNT          0x05u   /* ARG0 = drv, ARG1/2 = idx (or ARG3) */
#define MBOX_CMD_UNMOUNT        0x06u   /* ARG0 = 0, 1, or 0xFF (all) */
#define MBOX_CMD_SET_WP         0x07u   /* ARG0 = drv, ARG1 = 0 RW/1 RO/2 tog */
#define MBOX_CMD_SAVE_CFG       0x08u   /* save /c1p_floppy.cfg */
#define MBOX_CMD_REMOUNT_SD     0x09u   /* re-init SD and reload config */
#define MBOX_CMD_SET_CFG        0x0Au   /* ARG0 = key, ARG1 = val (0xFF cyc) */
#define MBOX_CMD_PREP_BOOT      0x0Bu   /* verify D0, clear vboot, load T0 */

/* Result codes ($C106) */
#define MBOX_OK                 0x00u
#define MBOX_ERR_BAD_CMD        0x01u
#define MBOX_ERR_BAD_ARG        0x02u
#define MBOX_ERR_NO_CARD        0x03u
#define MBOX_ERR_IO             0x04u
#define MBOX_ERR_NO_MENU        0x05u

/* MBOX_CMD_GET_STATUS response payload layout ($C110..) */
#define MBOX_STAT_OFF_FLAGS     0u
#define MBOX_STAT_OFF_TYPE      1u      /* 0=auto, 1=525, 2=8 */
#define MBOX_STAT_OFF_SIDES     2u      /* 0=auto, 1=SS, 2=DS */
#define MBOX_STAT_OFF_BOOTMENU  3u      /* 0=auto, 1=on, 2=off */
#define MBOX_STAT_OFF_D0_NAME   4u      /* 64 B NUL-terminated */
#define MBOX_STAT_OFF_D1_NAME   68u     /* 64 B NUL-terminated */
#define MBOX_STAT_NAME_SLOT     64u
#define MBOX_STAT_TOTAL_LEN     132u

/* MBOX_STAT_OFF_FLAGS bits */
#define MBOX_STAT_FL_SD_MOUNTED 0x01u
#define MBOX_STAT_FL_D0_MOUNTED 0x02u
#define MBOX_STAT_FL_D0_WP      0x04u
#define MBOX_STAT_FL_D1_MOUNTED 0x08u
#define MBOX_STAT_FL_D1_WP      0x10u
#define MBOX_STAT_FL_VBOOT      0x20u
#define MBOX_STAT_FL_DIRTY      0x40u

/* MBOX_CMD_LIST_FIRST filter flags (ARG2) */
#define MBOX_LIST_FLT_IMAGES    0x01u   /* .img / .65d / .os5 / .os8 only */

/* MBOX_CMD_LIST_FIRST / LIST_NEXT response payload layout ($C110..) */
#define MBOX_ENT_OFF_IDX_LO     0u
#define MBOX_ENT_OFF_IDX_HI     1u
#define MBOX_ENT_OFF_FLAGS      2u
#define MBOX_ENT_OFF_KB_LO      3u
#define MBOX_ENT_OFF_KB_HI      4u
#define MBOX_ENT_OFF_NAME       5u      /* NUL-terminated filename */

/* MBOX_ENT_OFF_FLAGS bits */
#define MBOX_ENT_FL_MOUNTED_D0  0x01u
#define MBOX_ENT_FL_MOUNTED_D1  0x02u
#define MBOX_ENT_FL_READONLY    0x04u

/* MBOX_CMD_SET_WP modes (ARG1) */
#define MBOX_WP_OFF             0u
#define MBOX_WP_ON              1u
#define MBOX_WP_TOGGLE          2u

/* MBOX_CMD_UNMOUNT special drive index (ARG0) */
#define MBOX_DRV_ALL            0xFFu

/* MBOX_CMD_SET_CFG keys (ARG0) and cycle sentinel (ARG1) */
#define MBOX_CFG_KEY_TYPE       0u
#define MBOX_CFG_KEY_SIDES      1u
#define MBOX_CFG_KEY_BOOTMENU   2u
#define MBOX_CFG_VAL_CYCLE      0xFFu

/* Config values for TYPE / SIDES / BOOTMENU */
#define MBOX_TYPE_AUTO          0u
#define MBOX_TYPE_525           1u
#define MBOX_TYPE_8             2u

#define MBOX_SIDES_AUTO         0u
#define MBOX_SIDES_1            1u
#define MBOX_SIDES_2            2u

#define MBOX_BM_AUTO            0u
#define MBOX_BM_ON              1u
#define MBOX_BM_OFF             2u

/* Internal SPI flash menu image header ("C1PM", 16 bytes LE at 0x190000) */
#define MBOX_MENU_FLASH_ADDR    0x00190000u
#define MBOX_MENU_SD_FALLBACK   "/c1p_menu.bin"
#define MBOX_MENU_HDR_SIZE      16u
#define MBOX_MENU_LOAD_ADDR     0x9000u
#define MBOX_MENU_MAX_SIZE      3840u   /* $9000-$9EFF; $9F00-$9FFF soft stack */
#define MBOX_MENU_MAGIC_0       0x43u   /* 'C' */
#define MBOX_MENU_MAGIC_1       0x31u   /* '1' */
#define MBOX_MENU_MAGIC_2       0x50u   /* 'P' */
#define MBOX_MENU_MAGIC_3       0x4Du   /* 'M' */
#define MBOX_MENU_FMT_VER       0x0001u

#endif /* MBOX_PROTO_H */
