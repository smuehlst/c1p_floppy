PROJ_NAME=bootloader

STANDALONE = ../../embedded_sw/sapphire/software/standalone
BSP ?= efinix/EfxSapphireSoc
# Without -O0 debug code (soc.mk defaults to DEBUG=yes) the bootloader does not fit its 1 KB.
DEBUG ?= no

CFLAGS+=-DSMP

SRCS = 	$(wildcard src/*.c) \
		$(wildcard src/*.cpp) \
		$(wildcard src/*.S) \
        ${STANDALONE}/common/start.S

include ${STANDALONE}/common/bsp.mk
include ${STANDALONE}/common/riscv64-unknown-elf.mk
include ${STANDALONE}/common/standalone.mk

LDSCRIPT = ${BSP_PATH}/linker/bootloader.ld

