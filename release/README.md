# Release Images

Pre-built combined SPI flash images (`.hex`, Efinix raw hex format) are **not committed to git** to avoid repository bloat. Instead, download them from the [GitHub Releases](https://github.com/smuehlst/c1p_floppy/releases) page (attached as assets to each `fpga-v<major>.<minor>` release).

This directory is kept as the local staging location when building a new combined release image prior to uploading it to GitHub Releases.

## Flash Image Layout

Each combined `.hex` image bundles the FPGA bitstream (with embedded SPI flash bootloader), the Sapphire RISC-V application firmware, and (since `fpga-v1.1`) the 6502 on-screen menu:

| Flash Address | Contents |
|---|---|
| `0x000000` | Trion T20 FPGA bitstream (`c1p_floppy.hex`, includes the custom 1 KB SPI bootloader in on-chip RAM) |
| `0x180000` | `c1p_floppy` RISC-V application firmware (`c1p_floppy_fw.bin`: RAM image up to `0xBC00` / 48,128 bytes at `0x180000`, `0xFF`-padded to `0x18C000`, followed by up to 16 KB of offloaded `.flash_rodata` strings at `0x18C000–0x18FFFF`) |
| `0x190000` | 6502 on-screen disk switcher menu (`c1p_menu.bin`, `"C1PM"` header + CRC-32; `fpga-v1.1` and later) |

## Naming Convention

Release assets follow the pattern:

```text
c1p_floppy_v<major>.<minor>.hex
```

For example: `c1p_floppy_v1.2.hex`.

## Programming a Release Image

Download `c1p_floppy_v<major>.<minor>.hex` from the [GitHub Releases](https://github.com/smuehlst/c1p_floppy/releases) page and program it into the T20's internal SPI flash at starting address **`0x000000`** using the **Efinity Standalone Programmer Full Release** in **`SPI Active using JTAG Bridge`** mode.

See [docs/BOARD_SETUP.md](../docs/BOARD_SETUP.md#4-programming-the-internal-spi-flash) for complete step-by-step Linux instructions.

## Building a New Release Image

See [docs/BUILD.md](../docs/BUILD.md#6-creating-a-combined-release-image) for instructions on generating a new combined `.hex` file into `release/` from compiled FPGA and firmware outputs, ready to upload as a GitHub Release asset.

## License Note

Combined `.hex` release images bundle the compiled Trion T20 FPGA bitstream (which integrates the project's MIT-licensed VHDL gateware with Efinix's Sapphire RISC-V SoC IP and the MIT-licensed SaxonSoc/Efinix bootloader) alongside the MIT-licensed `c1p_floppy` application firmware, the 6502 menu binary, and ChaN's FatFs/`xprintf` modules. The Efinix Sapphire IP portion of any compiled bitstream is subject to Efinix's software/IP license terms and is not covered by the project's MIT license. See [LICENSE](../LICENSE) and [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) for details.
