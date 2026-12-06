PROJ_NAME=bootloader

STANDALONE = ../../embedded_sw/sapphire/software/standalone
BSP ?= efinix/EfxSapphireSoc
# Without -O0 debug code (soc.mk defaults to DEBUG=yes) the bootloader does not fit its 1 KB.
DEBUG ?= no
# Single-core Sapphire in on-chip RAM: do not define -DSMP, because
# spiFlash_f2m() overwrites 0xF9000000 (where smp_unlock lives) before jumping.

SRCS = 	$(wildcard src/*.c) \
		$(wildcard src/*.cpp) \
		$(wildcard src/*.S) \
        ${STANDALONE}/common/start.S

include ${STANDALONE}/common/bsp.mk
include ${STANDALONE}/common/riscv64-unknown-elf.mk
include ${STANDALONE}/common/standalone.mk

LDSCRIPT = ${BSP_PATH}/linker/bootloader.ld

