PROJ_NAME=c1p_floppy
STANDALONE = ../../embedded_sw/sapphire/software/standalone
BSP ?= efinix/EfxSapphireSoc


# Every source file is listed explicitly; add new ones here.
SRCS = 	src/c1p_floppy.c \
		src/sd_spi.c \
		src/diskio.c \
		src/fatfs/ff.c \
		src/fatfs/ffunicode.c \
		src/fatfs/xprintf.c \
		${STANDALONE}/common/start.S

CFLAGS += -Isrc -Isrc/fatfs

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

LDSCRIPT =  ${BSP_PATH}/linker/default.ld

# Flash boot: firmware/bootloader copies USER_SOFTWARE_SIZE = 0xBC00 bytes from
# flash 0x180000 into the on-chip RAM, so the image must not be larger.
MAX_BIN_SIZE = 48128

all: check-size

.PHONY: check-size
check-size: $(OBJDIR)/$(PROJ_NAME).bin
	@size=$$(stat -c %s $<); \
	echo "$(PROJ_NAME).bin: $$size of $(MAX_BIN_SIZE) bytes for flash boot"; \
	if [ $$size -gt $(MAX_BIN_SIZE) ]; then \
		echo "error: $(PROJ_NAME).bin is too large for the flash bootloader"; exit 1; \
	fi
