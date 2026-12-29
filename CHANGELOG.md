# Changelog

PCB hardware revisions (`pcb-vX.Y`) and FPGA/firmware releases (`fpga-vX.Y`, with pre-built combined SPI flash images `c1p_floppy_vX.Y.hex` attached to GitHub Releases) are versioned independently.

## [fpga-v1.2] - 2026-12-29

Compatible with `pcb-v1.0`. Pre-built combined SPI flash image: `c1p_floppy_v1.2.hex` (attached to the GitHub Release; FPGA bitstream at `0x000000`, Sapphire firmware at `0x180000`, 6502 menu at `0x190000`).

### Added
- **`.lod`-to-OS-65D `XQT` converter (`tools/lod_to_xqt.py`):** Converts plain 65V machine-monitor `.lod` files as well as two-stage MOS-hex and OSI-binary cassette `.lod` files into OS-65D `XQT` executables wrapped in a zero-page-safe 6502 relocator stub (targeting `$327E` on 5.25" or `$317E` on 8").
- **OS-65D Drive B `.65d` disk image generator (`tools/mk_os65d_disk.py`):** Builds 5.25" and 8" OS-65D Drive B `.65d` data disk images from `.xqt` or raw OS-65D files (with optional `--convert-lod` auto-conversion and `--list` directory inspection), backed by shared OS-65D format helpers (`tools/os65d.py`), automated tests (`tools/test_os65d_tools.py`), and usage documentation in `docs/USER_GUIDE.md`.

### Changed
- **Release image distribution (`release/README.md`):** Stopped committing pre-built combined `.hex` flash images to git and removed the previously committed `.hex` files from `release/`; pre-built images are now distributed as GitHub Release assets.

### Fixed
- **Floppy index-pulse race during track reload (`fpga/floppy_drive.vhd`):** Gated the emulated drive's index pulse (`PA7`) on `active_valid = '1'` so OS-65D `RSACIA` cannot synchronize to an index pulse while the newly stepped track is still loading from microSD into BRAM, preventing deterministic `ERR #9` failures on phase-locked seeks (with regression coverage in `fpga/sim/tb_floppy_drive.vhd`).

## [fpga-v1.1] - 2026-12-20

Compatible with `pcb-v1.0`. Pre-built combined SPI flash image: `release/c1p_floppy_v1.1.hex` (FPGA bitstream at `0x000000`, Sapphire firmware at `0x180000`, 6502 menu at `0x190000`).

### Added
- **C1P on-screen disk switcher** — standalone floppy disk image selection directly on the Challenger 1P monitor and keyboard with no PCB changes:
  - **Gateware:** `$C100–$C1FF` host mailbox (`fpga/c1p_mailbox.vhd`, 1 `RAM5K` block, `$A5`/`$5A` unlock FSM, atomic APB `MBOX_RESP` handshake) and combinational 128-byte `$C800–$C87F` LUT-ROM loader stub (`fpga/c1p_boot_rom.vhd`, 0 BRAM).
  - **6502 stub & menu (`fpga/c1p_menu/`):** Built with `llvm-mos`. The `$C800` stub streams the `$9000` menu binary from internal SPI flash `0x190000` (`"C1PM"` header + CRC-32, with `/c1p_menu.bin` microSD fallback). The 24×24 menu supports browsing `.65d`/`.img` images, mounting Drive 0/1, unmounting, write-protect toggle, drive type/sides/`boot_menu` configuration, saving `/c1p_floppy.cfg`, SD remount, booting (`$FC00`), and exiting to the monitor (`$FE00`).
  - **Firmware:** Mailbox manager (`mbox_mgr.c/.h`), SPI flash menu reader, virtual Track 0 boot-menu disk on `D` (`boot_menu=auto|on|off`), and `menu` / `fdc bootmenu` serial CLI commands.
  - **Tooling & tests:** `fpga/c1p_menu/pack_menu.py` (LUT-ROM generator, `"C1PM"` framing, 3-image combined `.hex` builder), `fpga/c1p_menu/test_menu_emu.py` (6502 emulator test), `fpga/sim/tb_c1p_mailbox.vhd`, and `fpga/firmware/c1p_floppy/tests/test_mbox.c`.
- **`.os5`-to-`.65d` disk image converter (`tools/os5_to_65d.py`):** Decodes 5.25" `osiemu` `OSIDISKBITSTREAM` (`.os5`) images (such as CP/M-65) into native headerless raw 2,304 B/track `.65d` images.
- **OSI 600 modification photo (`docs/c1p_expansion_socket_5V_pin_11.jpg`):** Annotated bottom-view photo of the required `+5 V` jumper wire on `J1` pin 11, integrated into `README.md`, `docs/USER_GUIDE.md`, and `docs/bringup/BRINGUP_TEST_PLAN.md`.
- **IDE build target:** Eclipse build target in `fpga/firmware/c1p_floppy/.cproject` for generating the raw firmware `.hex` file.

### Changed
- **Firmware code-size optimization:** Third-party FatFs is compiled with `-Os` and `-msave-restore` is enabled so both Release and Debug builds fit within the 48 KB on-chip RAM.
- **Disk image format handling & docs:** Restricted native mounting and the on-screen menu filter to headerless raw byte-level `.65d`/`.img` images, removed the unused `.os8` extension helper, and aligned format documentation across `README.md`, `docs/USER_GUIDE.md`, and `fpga/floppy_emulator.md`.

## [fpga-v1.0] - 2026-12-15

Compatible with `pcb-v1.0`. Pre-built combined SPI flash image: `release/c1p_floppy_v1.0.hex` (FPGA bitstream at `0x000000`, Sapphire firmware at `0x180000`).

### Added
- **Initial public FPGA & RISC-V firmware release** targeting the Efinix Trion T20Q100F3C4 (Efinity 2026.2, 75 MHz Sapphire RISC-V SoC with 48 KB on-chip RAM and 1 KB SPI flash bootloader):
  - **32 KB RAM expansion (`$2000–$9FFF`):** Expands a standard 8 KB Ohio Scientific Challenger 1P (OSI 600) to 40 KB of contiguous RAM.
  - **Dual-drive OSI 610 floppy disk controller emulation (`$C000–$C01F`):** Hardware 6820 PIA, 6850 ACIA, and 8 KB track BRAM supporting 5.25" and 8" single- and double-sided raw `.65d`/`.img` disk images for OS-65D with automatic dirty-track write-back.
  - **microSD storage:** FAT12/FAT16/FAT32 support (ChaN FatFs) with automatic disk mounting via `/c1p_floppy.cfg`.
  - **USB serial console (115200 8N1 over FT4232H Channel C):** Live mount/unmount, write-protect control, YMODEM image uploads, and a real-time 6502 bus monitor.
  - **Verification & documentation:** GHDL VHDL-2008 gateware testbenches (`fpga/sim/`), host unit tests, end-user/setup/build guides (`README.md`, `docs/USER_GUIDE.md`, `docs/BOARD_SETUP.md`, `docs/BUILD.md`, `docs/bringup/`), and open-source REUSE licensing metadata (`LICENSE`, `REUSE.toml`, `THIRD_PARTY_NOTICES.md`).

## [pcb-v1.0] - 2026-12-15

### Added
- **Initial public `c1p_floppy` Rev 1.0 hardware release (`pcb/`):**
  - 4-layer KiCad 9 schematic and PCB layout for the OSI 600 40-pin expansion bus (`J1`) built around the Efinix Trion T20Q100F3C4 FPGA and safe 5 V ↔ 3.3 V level translation (`74ALVC164245` with `Ioff` power-off isolation and open-drain control lines).
  - FT4232H USB interface for FPGA JTAG (Channel B), Sapphire Soft TAP (Channel A), and UART console (Channel C), plus microSD socket (`J3`) and standalone bench power header (`J4`).
  - Project-local KiCad symbol and footprint libraries, JLCPCB fabrication/assembly guide (`pcb/JLCPCB_ORDER.md`), hand-soldered parts helper (`pcb/hand_soldered_parts.py`), and `docs/PCB.md`.

[Unreleased]: https://github.com/smuehlst/c1p_floppy/compare/fpga-v1.2...HEAD
[fpga-v1.2]: https://github.com/smuehlst/c1p_floppy/compare/fpga-v1.1...fpga-v1.2
[fpga-v1.1]: https://github.com/smuehlst/c1p_floppy/compare/fpga-v1.0...fpga-v1.1
[fpga-v1.0]: https://github.com/smuehlst/c1p_floppy/releases/tag/fpga-v1.0
[pcb-v1.0]: https://github.com/smuehlst/c1p_floppy/releases/tag/pcb-v1.0
