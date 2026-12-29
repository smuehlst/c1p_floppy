# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

PROJ_NAME=c1p_floppy
STANDALONE = ../../embedded_sw/sapphire/software/standalone
BSP ?= efinix/EfxSapphireSoc
PYTHON ?= python3


# Actively developed project sources (Debug uses -g3 -Og; Release uses -Os).
# Every project source file is listed explicitly; add new ones here.
SRCS = 	src/c1p_floppy.c \
		src/floppy_mgr.c \
		src/osi_disk.c \
		src/diskio.c \
		src/spi_flash.c \
		${STANDALONE}/common/start.S

# Stable project sources compiled with -Os even in Debug builds (keeps -g3) to
# preserve 48 KB OCR headroom during OpenOCD/GDB debugging.
OS_SRCS = src/mbox_mgr.c \
		src/sd_spi.c \
		src/ymodem.c

# Third-party FatFs / xprintf sources: compiled with -Os even in Debug builds.
FATFS_SRCS = src/fatfs/ff.c \
		src/fatfs/ffunicode.c \
		src/fatfs/xprintf.c

CFLAGS += -Isrc -Isrc/fatfs -msave-restore

# Header dependencies, which Efinix's standalone.mk does not track: GCC writes a
# .d file next to every object (-MMD: user headers only, including the BSP's;
# -MP: dummy targets, so a deleted header does not break the build). This has
# to come before the includes: standalone.mk creates its compile rules with
# $(eval), which expands CFLAGS at that point. The .d files are included below.
CFLAGS += -MMD -MP

# Build variants (Eclipse configurations Debug / Release):
#   make            DEBUG=yes: -g3 -Og (soc.mk default), output in build/debug
#   make DEBUG=no   -Os, output in build/release (the image for flash boot)
# Each variant has its own OBJDIR, so switching needs no "make clean";
# "make clean" removes only the current variant's folder.
DEBUG ?= yes
ifeq ($(DEBUG),yes)
    OBJDIR ?= build/debug
else
    OBJDIR ?= build/release
endif


include ${STANDALONE}/common/bsp.mk
include ${STANDALONE}/common/riscv64-unknown-elf.mk
include ${STANDALONE}/common/standalone.mk

# Project-local linker script (48K RAM, 4 KB stack; efx_soc 4.0.1 caps 48K OCR at 32K).
LDSCRIPT = c1p_floppy.ld

OS_OBJS = $(addprefix $(OBJDIR)/obj_files/,$(notdir $(OS_SRCS:.c=.o)))
FATFS_OBJS = $(addprefix $(OBJDIR)/obj_files/,$(notdir $(FATFS_SRCS:.c=.o)))
OBJS += $(OS_OBJS) $(FATFS_OBJS)

# Explicit link rule (overrides standalone.mk's pattern rule). After linking:
#  1. extract .flash_rodata (0x18C000 SPI0 strings) into c1p_floppy_str.bin,
#  2. compute its {length, CRC-32} (pack_fw.py --id) and patch it into the
#     8-byte .flash_str_id RAM section, which spi_flash.c checks against flash
#     at boot (detects missing/stale strings, e.g. GDB load over old flash),
#  3. clear ALLOC/LOAD on .flash_rodata. Because 0x0018C000 is SPI0 flash (not
#     CPU-mapped memory), this prevents both OpenOCD/GDB 'load' and
#     standalone.mk's 'objcopy -O binary' from trying to access 0x0018C000
#     while preserving the string bytes and symbols in the ELF.
# .DELETE_ON_ERROR removes a half-made target (e.g. an ELF whose objcopy step
# failed and still has .flash_rodata ALLOC/LOAD) so the next make rebuilds it.
.DELETE_ON_ERROR:

$(OBJDIR)/$(PROJ_NAME).elf $(OBJDIR)/$(PROJ_NAME)_str.bin &: $(OBJS) $(LDSCRIPT) pack_fw.py | $(OBJDIR)
	@echo "LD $(PROJ_NAME)"
	@$(RISCV_CC) $(CFLAGS) -o $(OBJDIR)/$(PROJ_NAME).elf $(OBJS) $(LDFLAGS) $(LIBS)
	@$(RISCV_OBJCOPY) -O binary -j .flash_rodata $(OBJDIR)/$(PROJ_NAME).elf $(OBJDIR)/$(PROJ_NAME)_str.bin
	@$(PYTHON) pack_fw.py --id $(OBJDIR)/$(PROJ_NAME)_str.bin $(OBJDIR)/$(PROJ_NAME)_strid.bin
	@$(RISCV_OBJCOPY) --update-section .flash_str_id=$(OBJDIR)/$(PROJ_NAME)_strid.bin \
		--set-section-flags .flash_rodata=contents,readonly $(OBJDIR)/$(PROJ_NAME).elf
	@rm -f $(OBJDIR)/$(PROJ_NAME)_strid.bin

$(OS_OBJS): $(OBJDIR)/obj_files/%.o: src/%.c | $(OBJDIR)/obj_files
	@echo "CC $< (-Os)"
	@$(RISCV_CC) -c $(CFLAGS) -Os $(INC) -o $@ $<

$(OBJDIR)/obj_files/%.o: src/fatfs/%.c | $(OBJDIR)/obj_files
	@echo "CC $< (-Os)"
	@$(RISCV_CC) -c $(CFLAGS) -Os $(INC) -o $@ $<

# Header dependencies from the .d files (see -MMD above). Objects also depend on
# this makefile, so changed flags rebuild everything.
-include $(OBJS:.o=.d)
$(OBJS): makefile

# Pack the string table (written by the ELF recipe above) after the RAM image
# (padded with 0xFF to offset 0xC000) into c1p_floppy_fw.bin and Efinix raw hex
# c1p_floppy_fw.hex for SPI Active programming at 0x180000.
all: $(OBJDIR)/$(PROJ_NAME)_fw.hex

$(OBJDIR)/$(PROJ_NAME)_fw.bin: $(OBJDIR)/$(PROJ_NAME).bin $(OBJDIR)/$(PROJ_NAME)_str.bin pack_fw.py
	@$(PYTHON) pack_fw.py $(OBJDIR)/$(PROJ_NAME).bin $(OBJDIR)/$(PROJ_NAME)_str.bin $@

$(OBJDIR)/$(PROJ_NAME)_fw.hex: $(OBJDIR)/$(PROJ_NAME)_fw.bin
	@hexdump -v -e '1/1 "%02X\n"' $< > $@
