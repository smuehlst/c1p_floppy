# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

PROJ_NAME=c1p_floppy
STANDALONE = ../../embedded_sw/sapphire/software/standalone
BSP ?= efinix/EfxSapphireSoc


# Every source file is listed explicitly; add new ones here.
SRCS = 	src/c1p_floppy.c \
		src/floppy_mgr.c \
		src/osi_disk.c \
		src/sd_spi.c \
		src/diskio.c \
		src/ymodem.c \
		src/fatfs/ff.c \
		src/fatfs/ffunicode.c \
		src/fatfs/xprintf.c \
		${STANDALONE}/common/start.S

CFLAGS += -Isrc -Isrc/fatfs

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

# Header dependencies from the .d files (see -MMD above). Objects also depend on
# this makefile, so changed flags rebuild everything.
-include $(OBJS:.o=.d)
$(OBJS): makefile

# Flash boot: firmware/bootloader copies USER_SOFTWARE_SIZE = 0xBC00 bytes from
# flash 0x180000 into the on-chip RAM, so the image must not be larger.
MAX_BIN_SIZE = 48128

all: check-size $(OBJDIR)/$(PROJ_NAME)_fw.hex

# Raw hex (one uppercase byte per line) for Efinity Programmer SPI Active flash
# programming at 0x180000; standalone.mk's .hex is Intel HEX and rejected by it.
$(OBJDIR)/$(PROJ_NAME)_fw.hex: $(OBJDIR)/$(PROJ_NAME).bin
	@hexdump -v -e '1/1 "%02X\n"' $< > $@

.PHONY: check-size
check-size: $(OBJDIR)/$(PROJ_NAME).bin
	@size=$$(stat -c %s $<); \
	echo "$(PROJ_NAME).bin: $$size of $(MAX_BIN_SIZE) bytes for flash boot"; \
	if [ $$size -gt $(MAX_BIN_SIZE) ]; then \
		echo "error: $(PROJ_NAME).bin is too large for the flash bootloader"; exit 1; \
	fi
