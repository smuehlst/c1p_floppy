#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""
pack_fw.py: Assemble the 0x180000 SPI0 flash firmware image (c1p_floppy_fw.bin).

Flash layout within the 64 KB firmware slot (0x180000-0x18FFFF):
  0x0000..0xBBFF  Application RAM image (c1p_floppy.bin, max 0xBC00 = 48,128 B;
                  copied to 0xF9000000 by the 1 KB SPI flash bootloader)
  0xBC00..0xBFFF  0xFF padding (aligns strings to a 4 KB flash sector boundary)
  0xC000..0xFFFF  Offloaded .flash_rodata strings (c1p_floppy_str.bin, max 16 KB,
                  read at runtime via SPI0 at 0x18C000+ by flash_puts())

Usage:
  pack_fw.py <ram.bin> <str.bin> <out_fw.bin>
"""

from __future__ import annotations

import pathlib
import sys

RAM_MAX_BYTES = 0xBC00      # 48,128 B (USER_SOFTWARE_SIZE in bootloaderConfig.h)
STR_OFFSET = 0xC000         # 0x18C000 - 0x180000
STR_MAX_BYTES = 0x4000      # 16,384 B (0x18C000..0x18FFFF, before 0x190000 menu)


def main() -> int:
    if len(sys.argv) != 4:
        print(
            f"Usage: {sys.argv[0]} <ram.bin> <str.bin> <out_fw.bin>",
            file=sys.stderr,
        )
        return 2

    ram_path = pathlib.Path(sys.argv[1])
    str_path = pathlib.Path(sys.argv[2])
    out_path = pathlib.Path(sys.argv[3])

    ram_bytes = ram_path.read_bytes()
    str_bytes = str_path.read_bytes()

    if len(ram_bytes) > RAM_MAX_BYTES:
        print(
            f"error: {ram_path.name} is {len(ram_bytes)} bytes "
            f"(exceeds bootloader limit {RAM_MAX_BYTES} / 0x{RAM_MAX_BYTES:X})",
            file=sys.stderr,
        )
        return 1

    if len(str_bytes) > STR_MAX_BYTES:
        print(
            f"error: {str_path.name} is {len(str_bytes)} bytes "
            f"(exceeds 0x18C000 flash string window {STR_MAX_BYTES} / "
            f"0x{STR_MAX_BYTES:X})",
            file=sys.stderr,
        )
        return 1

    if str_bytes:
        image = bytearray(b"\xFF" * (STR_OFFSET + len(str_bytes)))
        image[0 : len(ram_bytes)] = ram_bytes
        image[STR_OFFSET : STR_OFFSET + len(str_bytes)] = str_bytes
    else:
        image = bytearray(ram_bytes)

    out_path.write_bytes(image)
    print(
        f"{ram_path.name}: {len(ram_bytes)} / {RAM_MAX_BYTES} B (0xBC00), "
        f"flash strings: {len(str_bytes)} / {STR_MAX_BYTES} B (@ 0x18C000), "
        f"packed {out_path.name}: {len(image)} B"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
