# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

LLVM_MOS_DIR ?= $(HOME)/local/llvm-mos
CC           := $(LLVM_MOS_DIR)/bin/mos-common-clang
OBJDUMP      := $(LLVM_MOS_DIR)/bin/llvm-objdump
PYTHON       ?= python3

BUILD_DIR    := build
PROTO_INC    := ../firmware/c1p_floppy/src
ROM_VHD      := ../c1p_boot_rom.vhd

CFLAGS       := -Oz -flto -Wall -Wextra -I$(PROTO_INC)

.PHONY: all clean check-rom disasm

all: $(ROM_VHD) $(BUILD_DIR)/c1p_menu.bin $(BUILD_DIR)/c1p_menu_spi.hex

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/stub_c800.bin: stub_c800.S stub_c800.ld | $(BUILD_DIR)
	$(CC) -nostdlib -T stub_c800.ld stub_c800.S -o $@

$(ROM_VHD): $(BUILD_DIR)/stub_c800.bin pack_menu.py
	$(PYTHON) pack_menu.py --rom $< $@

$(BUILD_DIR)/menu_raw.bin: menu.c c1p_hw.S menu.ld $(PROTO_INC)/mbox_proto.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -T menu.ld menu.c c1p_hw.S -o $@

$(BUILD_DIR)/c1p_menu.bin $(BUILD_DIR)/c1p_menu_spi.hex: $(BUILD_DIR)/menu_raw.bin pack_menu.py
	$(PYTHON) pack_menu.py --pack $< $(BUILD_DIR)

check-rom: $(BUILD_DIR)/stub_c800.bin pack_menu.py
	$(PYTHON) pack_menu.py --check $< $(ROM_VHD)

disasm: $(BUILD_DIR)/stub_c800.bin $(BUILD_DIR)/menu_raw.bin
	$(OBJDUMP) -d $(BUILD_DIR)/stub_c800.bin.elf
	$(OBJDUMP) -d $(BUILD_DIR)/menu_raw.bin.elf

clean:
	rm -rf $(BUILD_DIR)
