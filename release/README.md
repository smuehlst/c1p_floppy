# Release Images

This directory holds versioned, combined SPI flash images (`.hex`, Efinix raw hex format) containing both the FPGA bitstream (with embedded SPI flash bootloader) and the Sapphire RISC-V application firmware:

| Flash Address | Contents |
|---|---|
| `0x000000` | Trion T20 FPGA bitstream (`c1p_floppy.hex`, includes the custom 1 KB SPI bootloader in on-chip RAM) |
| `0x180000` | `c1p_floppy` RISC-V application firmware (`c1p_floppy.bin`, up to `0xBC00` / 48,128 bytes) |

## Naming Convention

Release files follow the pattern:

```text
release/c1p_floppy_v<major>.<minor>.hex
```

For example: `release/c1p_floppy_v1.0.hex`.

## Programming a Release Image

Program the combined `.hex` file into the T20's internal SPI flash at starting address **`0x000000`** using the **Efinity Standalone Programmer Full Release** in **`SPI Active using JTAG Bridge`** mode.

See [docs/BOARD_SETUP.md](../docs/BOARD_SETUP.md#4-programming-the-internal-spi-flash) for complete step-by-step Linux instructions.

## Building a New Release Image

See [docs/BUILD.md](../docs/BUILD.md#6-creating-a-combined-release-image) for instructions on generating a new combined `.hex` file from compiled FPGA and firmware outputs.

## License Note

Combined `.hex` release images bundle the compiled Trion T20 FPGA bitstream (which integrates the project's MIT-licensed VHDL gateware with Efinix's Sapphire RISC-V SoC IP and the MIT-licensed SaxonSoc/Efinix bootloader) alongside the MIT-licensed `c1p_floppy` application firmware and ChaN's FatFs/`xprintf` modules. The Efinix Sapphire IP portion of any compiled bitstream is subject to Efinix's software/IP license terms and is not covered by the project's MIT license. See [LICENSE](../LICENSE) and [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) for details.
