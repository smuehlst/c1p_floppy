# GEMINI.md

This file provides guidance for AI coding and hardware review agents working in this repository.

# fpga/ — Efinity design for the T20

Gateware for U1 (Trion T20Q100F3, timing model C4) on the c1p_floppy board. Repository-wide
context (layout, git) is in `../GEMINI.md`; the board, its net naming (`C1P_*` /
`T_*`) and the translators the FPGA drives are described in `../pcb/GEMINI.md`.

## Contents

The Efinity project lives directly in this directory (Efinity 2026.2):

- `c1p_floppy.xml` — the project file.
- `top.vhd` — top level (entity `c1p_floppy`, architecture `top`): Sapphire instance,
  `c1p_bus_if`, UART/SPI/GPIO/JTAG wiring.
- `c1p_bus_monitor.vhd` — read-only APB3 slave on Sapphire APB slave 0 (see below).
- `c1p_bus_if.vhd` — the board's slave interface on the C1P bus: synchronizers, PHI2
  activity / safe state, `T_DD`, `T_OE_N`, `T_D`, and the RAM extension (see "C1P bus" below).
- `c1p_addr_decode.vhd` — combinational C1P address decoder (RAM, PIA, ACIA, timer, mailbox `$C100–$C1FF`, LUT-ROM `$C800–$C87F`).
- `c1p_ram.vhd` — 32 KB inferred simple dual-port RAM (64 RAM blocks).
- `c1p_boot_rom.vhd` — combinational 128×8 LUT-ROM loader stub at `$C800–$C87F` (0 BRAM), generated from `c1p_menu/stub_c800.S`.
- `c1p_mailbox.vhd` — `$C100–$C1FF` host mailbox (unlock FSM, command/status regs, 1 RAM5K SDP block for `$C110–$C1FF`) bridged to APB offsets `0x200..0x20C` and `0x400..0x7FC`.
- `c1p_timer.vhd` — programmable 4-channel 610 interval timer / Real Time Clock driving PIA `CA1`/`CA2`/`CB1`/`CB2` (24-bit reload periods, `phi2` or `peri_clk ÷ 50` 1.000 MHz `real` clock base, synchronous `$C020–$C03F` clear) bridged to APB offsets `0x020..0x030`.
- `c1p_menu/` — `llvm-mos-sdk` (`~/local/llvm-mos`) project building `stub_c800.S` (`$C800`), the `$9000` C on-screen disk selector (`menu.c` + `c1p_hw.S`), SPI flash image (`0x190000`), and 6502 emulator test (`test_menu_emu.py`).
- `sim/` — GHDL testbenches for the decoder, `c1p_bus_if` and `c1p_bus_monitor`; run `sim/run.sh` (VHDL-2008,
  work files in `sim/work/`, ignored by git). GHDL 5 is installed from Ubuntu's `ghdl` package.
  It is VHDL only: Verilog (`sapphire.v`) and Efinix primitives cannot be simulated with it.
- `floppy_emulator.md` — design plan for the 610 floppy interface (6820 PIA, 6850 ACIA, drive
  model, firmware split); the bus interface and decode exist, the rest is not implemented yet.
- `c1p_floppy.peri.xml` — Interface Designer file: pin assignments, PLL_BR0, pull-ups, the
  internal SPI flash block. It was generated once with the Interface Designer Python API; edit
  it in the GUI from now on (or load, change and save it through the API with the GUI closed).
- `c1p_floppy.sdc` — clocks `sys_clk` (75 MHz), `peri_clk` (50 MHz), `t_rv_jtag_tck` (10 MHz),
  asynchronous to each other.
- `outflow/`, `work_*/` — flow outputs (ignored by git).
- `tools/gen_peri.py` — the one-shot Interface Designer API script that created
  `c1p_floppy.peri.xml`; a record only, re-running it overwrites the GUI edits.
- `tools/pincheck.py` — compares `outflow/c1p_floppy.pinout.csv` with a schematic netlist
  export; run it after any pinout change (usage in the file header).
- `firmware/c1p_floppy/` — the Sapphire application (card detect, FatFs, line-based serial
  console and YMODEM upload on UART0), an Efinity RISC-V IDE project (see "Firmware" below).
  `build/` is ignored by git.
- `firmware/c1p_floppy_ft4232h.cfg` — OpenOCD adapter config for the soft TAP on FT4232H
  channel A (see "Firmware").
- `firmware/bootloader/` — the project's SPI flash bootloader (makefile project, see "Firmware").
- `c1p_floppy_ft4232h.json` — Efinity Programmer board profile for the board's FT4232H
  (JTAG on BDBUS0–3, CRESET_N = BDBUS5, SS = BDBUS6; both are inputs in the FT4232H's
  UART mode, so opening channel B's serial port cannot reset the FPGA). It is used from
  `$EFINITY_USER_DIR/pgm/boards/`, not from here.

## Toolchain

Efinity 2026.2 is installed in `~/local/efinity/2026.2`. Source its environment before using the
command-line tools:

```bash
source ~/local/efinity/2026.2/bin/setup.sh
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64   # if the default JVM is too new
export PATH="$JAVA_HOME/bin:$PATH"
efx_run --prj c1p_floppy.xml -f compile   # synthesis + place & route + bitstream
```

The compile passes with timing met; the remaining synthesis warnings come from `sapphire.v`,
except the two on the undecoded address bits in `c1p_addr_decode.vhd` (intended).

`efx_run --help` lists the other flows (`map`, `pnr`, `pgm`, `rtlsim`, `program`, ...). The
Efinity GUI keeps `.lock` while it has the project open; like with KiCad, don't edit
`c1p_floppy.xml`, `c1p_floppy.peri.xml` or the IP settings while the GUI is running — it writes its in-memory state back.
`efx_run` itself rewrites `c1p_floppy.xml` in its own formatting (`" />"`, attribute order, no
final newline); restore the file from git afterwards when only the formatting changed.

## Firmware (`firmware/`)

The Efinity RISC-V IDE 2026.2 is installed in `~/local/efinity/efinity-riscv-ide-2026.2`; the user
starts it from Efinity. It brings its own GCC 13.4 (`toolchain/bin`, prefix `riscv-none-elf-`)
and OpenOCD. Its Eclipse workspace is `embedded_sw/sapphire/` (`.metadata` there), which also
sets the workspace variable `BSP=efinix/EfxSapphireSoc`.

- `firmware/c1p_floppy/` is registered in that workspace by path. It was created
  inside `embedded_sw/` and moved here; after a move, delete it from the workspace (keeping the
  contents) and re-import it without copying. `.project`, `.cproject` and
  `c1p_floppy_softTap.launch` use project-relative Eclipse variables (`PARENT-2-PROJECT_LOC`,
  `${ProjDirPath}`, `${project_loc:c1p_floppy}`, `${eclipse_home}`) for the BSP, drivers,
  toolchain headers, and OpenOCD configs.
- Its `makefile` takes the BSP, drivers and `start.S` from the generated tree
  (`STANDALONE = ../../embedded_sw/sapphire/software/standalone`) and defaults
  `BSP ?= efinix/EfxSapphireSoc`, so it also builds from the command line:

```bash
cd firmware/c1p_floppy
PATH=~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin:$PATH make            # -Og -g3 → build/debug/
PATH=~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin:$PATH make DEBUG=no   # -Os → build/release/ (flash boot)
```

- Debug / release: `DEBUG` (`soc.mk`: `DEBUG ?= yes`, `DEBUG_OG ?= yes`) selects the flags in
  `riscv64-unknown-elf.mk`: `yes` → `-g3 -Og` (`-O0` with `DEBUG_OG=no`), `no` → `-Os` (`-O3`
  with `BENCH=yes`). The project makefile gives each variant its own `OBJDIR`
  (`build/debug`, `build/release`), so switching needs no clean and `make clean` removes only
  the current variant. Efinix's `standalone.mk` has no header dependencies; the project
  makefile adds them (`CFLAGS += -MMD -MP` before the includes, because `standalone.mk`
  bakes `CFLAGS` into its `$(eval)` compile rules, then `-include` of the `.d` files, which
  also cover the BSP headers), and every object depends on the makefile itself. The
  bootloader's makefile does not have this. The Eclipse project has two
  configurations, **Debug** (`make DEBUG=yes`) and **Release** (`make DEBUG=no`), as build
  command arguments in `.cproject`; the launch always builds Debug and loads
  `build/debug/c1p_floppy.elf`.
- The makefile lists every source file explicitly (no wildcards); a new file must be added to
  `SRCS` (or `OS_SRCS` for stable modules compiled with `-Os` even in Debug builds: currently
  `mbox_mgr.c`, `osi_disk.c`, `sd_spi.c`, `ymodem.c`, alongside `FATFS_SRCS`). After linking, the ELF recipe
  extracts `c1p_floppy_str.bin`, patches its `{length, CRC-32}` (`pack_fw.py --id`) into the
  8-byte `.flash_str_id` RAM section via `objcopy --update-section`, and clears
  `ALLOC`/`LOAD` on `.flash_rodata` in `c1p_floppy.elf` (so GDB `load` and `standalone.mk`'s
  `%.bin` touch only `0xF9000000` RAM); `pack_fw.py` checks
  that `c1p_floppy.bin` fits the bootloader's `0xBC00` bytes and `.flash_rodata` fits `0x4000`
  bytes, then packs RAM (`0x0000`) + `0xFF` pad + strings (`0xC000`, flash `0x18C000`) into
  `c1p_floppy_fw.bin` and `c1p_floppy_fw.hex`.
- SPI0 flash string offloading (`src/spi_flash.c/.h`, `c1p_floppy.ld`): Sapphire has no
  memory-mapped SPI flash; the linker's `flash_str` region (`ORIGIN = 0x0018C000, LENGTH = 16K`,
  `:NONE` segment) is used purely as an automatic string packer and SPI-address calculator.
  `flash_puts("...")` places each plain literal into `.flash_rodata.str`, `ld` patches its exact
  24-bit SPI0 address into `flash_puts_addr()` at link time (0 B OCR, no lookup table), and
  `spi_flash.c` shares the SPI0 `0x0B` Fast Read driver with `mbox_mgr.c` (`0x190000` menu).
  During OpenOCD/GDB RAM debugging, ensure `c1p_floppy_fw.hex` is flashed at `0x180000` whenever
  `flash_puts()` strings change. `spi_flash_init()` CRCs flash `0x18C000..+length` at boot and
  compares it with `.flash_str_id`; on mismatch (blank or stale table) the boot banner prints a
  `WARNING`, every `flash_puts()` prints `<str@18C2D8>` (address → `c1p_floppy.map`) instead of
  text from wrong offsets, and the `menu` command shows `STRINGS: … STALE/missing`. Code-only edits
  leave the table and its CRC unchanged, so no reflash is needed then. The startup banner,
  this warning and tiny prompt/echo strings stay in RAM via `xputs()`.
- Code style for project-owned C (`src/` and any future firmware sources): BSD/Allman, as
  Eclipse CDT's built-in "BSD/Allman" formatter profile does it — braces on their own line,
  indentation with tabs (width 4), lines up to 80 columns, `*` attached to the name
  (`uint8_t const *buf`). Plus the global rules: East const, `const` on every local assigned
  once, braces on every block. Format new code that way; the user formats with the Eclipse
  formatter (profile set in the workspace `.metadata`, not in git). Third-party code keeps its
  own style and is never reformatted: `src/fatfs/` (ChaN's FatFs and xprintf) and the
  generated BSP/drivers in `embedded_sw/`.
- Application (`firmware/c1p_floppy/src/`): `c1p_floppy.c` (main loop: LED1 blinks and toggles
  per packet during YMODEM, LED2 = card mounted, card detect debounced 50 ms, on insertion mount
  and list `/`; non-blocking line-based UART0 console with `ls`/`l`, `mount`, `rx` YMODEM upload
  with `FA_CREATE_NEW` refusing overwrites, `rm <file>` with `[y/N]` prompt, `mv <old> <new>`,
  `help`/`?`), `ymodem.c/.h` (transport-agnostic YMODEM-128/1K CRC-16 receiver with callback
  I/O and sink), `board.h` (GPIO0 bits), `sd_spi.c/.h` (SD/SDHC in SPI mode on SPI1, own driver:
  init at 397 kHz, then `SD_FAST_DIV` = 4 → 5 MHz; every receive sends 0xFF because `top.vhd`
  ignores the SPI master's write enable), `diskio.c` (FatFs glue, card detect → `STA_NODISK`).
  Output with ChaN's `xprintf` (`bsp_printf` has no widths or `%u`).
- `src/fatfs/` is ChaN's FatFs **R0.16 w/patch 2** (`ff16.zip` from elm-chan.org/fsw/ff/,
  then `patch/ff16p1.diff` and `patch/ff16p2.diff` on `ff.c`; patch-2 fixes CVE-2026-6682/6683/
  6687, malformed FAT/exFAT boot sectors). Files unchanged except CRLF → LF (the patches are LF)
  and `ffconf.h`: from R0.16's default, changed only `FF_CODE_PAGE` 437, `FF_USE_LFN` 1 (static
  buffer), `FF_FS_NORTC` 1 with a fixed date; mkfs, chmod, label, relative paths and exFAT are
  off by default. The separate `ffunicode.zip` patch only shrinks DBCS tables (not 437). Check
  the patches page for newer patches before updating. The copy is needed because `ff.h`
  includes `"ffconf.h"` from its own directory. `xprintf.c/.h` (ChaN, 2021) come from the
  BSP's `app/fatfs` with Efinix's `bsp.h` include and `bsp_read()` removed; `xprintf.h`: input,
  dump and long long off.
- Size (2026-12-29, floppy + mailbox + programmable 610 RTC + flash-offloaded plain strings):
  `DEBUG=no` 40 026 B `c1p_floppy.bin` + 2 706 B `.flash_rodata` (`@ 0x18C000`), RAM used
  46 656 B (94.92%) of 48 KB including the 4 KB stack (**2 496 B free**); `DEBUG=yes` (with
  `-Os` on `mbox_mgr.c`, `osi_disk.c`, `sd_spi.c`, `ymodem.c`, and FatFs) 41 930 B `c1p_floppy.bin`
  + 2 706 B `.flash_rodata`, RAM used 48 560 B (98.80%, **592 B free**).
- `firmware/bootloader/` is a copy of the generated `software/standalone/bootloader` with its
  own `src/bootloaderConfig.h`: SPI0 (the internal flash), application at flash
  `0x180000`, 0xBC00 bytes to `0xF9000000`. It uses the generated
  `bsp/.../linker/bootloader.ld` (`start` 512 B at `0xF9000000`, `ram` 1 KB at `0xF900BC00`,
  which the IP Manager sizes for the 48 KB RAM). Its makefile sets `DEBUG ?= no` (-Os): the
  debug build (-O0, the `soc.mk` default) and the guide's `BENCH=yes` (-O3) both overflow the
  1 KB `ram` region. Build with `make` as above; `build/bootloader.hex` is the file for the IP
  Manager's Custom On-Chip RAM Application.
- Both projects are Eclipse projects of the same kind and are imported into the workspace with
  File → Import → Existing Projects into Workspace, "Copy projects into workspace" off; then
  Build Project. Their `.cproject` uses "No ToolChain" with CDT's Gnu Make Builder (runs the
  project's `makefile`; `PATH` to the toolchain and `BSP` come from the workspace environment)
  and lists the BSP/driver include paths for the indexer. The bootloader's `.project` and
  `.cproject` are copies of the application's with only the project name changed — a new
  firmware project can be set up the same way. Don't use "Makefile Project with Existing
  Code" with the "RISC-V Cross GCC" toolchain: it leaves the build command empty and the build
  fails with `Program "" not found in PATH`.
- After rebuilding the bootloader, regenerate the Sapphire in the IP Manager (it reads the
  `.hex` again), then compile or use the BRAM Initial Content Updater (see "Custom RAM
  contents" below). The IDE build and the command-line build give the same `bootloader.bin`.
- Flashing firmware to internal SPI flash (Efinity Programmer, without recompiling the FPGA;
  see also `../docs/riscv-sapphire-ug-v8.2.pdf` pp. 52–55):
  1. Build the release image (`make DEBUG=no` or Eclipse **Release** configuration). In addition
     to `c1p_floppy.bin` (and `standalone.mk`'s Intel-HEX `c1p_floppy.hex`, which Efinity
     Programmer rejects), the makefile automatically generates
     `firmware/c1p_floppy/build/release/c1p_floppy_fw.hex` in Efinix raw hex format (one uppercase
     hex byte per line, identical to **Combine Multiple Image Files** output).
  2. In Efinity Programmer, select USB Target **C1P Floppy Board (FT4232H)** (channel B,
     `c1p_floppy_ft4232h.json`), Image `firmware/c1p_floppy/build/release/c1p_floppy_fw.hex`,
     Programming Mode **`SPI Active using JTAG Bridge`** with JTAG Bridge image
     **`u00210A79_t20.bit`** (in Efinity's `pgm/bitstream/` directory), **Starting Flash Address
     `0x180000`**, and **`Erase Before Programming`** enabled (erases only the target address
     range, leaving the bitstream at `0x0` intact). Click **Start Program** / **Program Flash**,
     then press `SW1` (`CRST`) or power-cycle to boot.
  - To program bitstream, firmware + flash strings, and 6502 menu in a single pass instead,
    run `python3 fpga/c1p_menu/pack_menu.py --combine release/c1p_floppy_vX.Y.hex outflow/c1p_floppy.hex firmware/c1p_floppy/build/release/c1p_floppy_fw.bin c1p_menu/build/c1p_menu.bin`
    (or open **File → Combine Multiple Image Files** in Efinity Programmer with `c1p_floppy.hex`
    at `0x0`, `c1p_floppy_fw.bin` at `0x180000`, and `c1p_menu.bin` at `0x190000`) and program
    the combined `.hex` at Starting Flash Address `0x0`.
- Debugging: `firmware/c1p_floppy/c1p_floppy_softTap.launch` (GDB Hardware Debugging with
  "GNU MCU OpenOCD", created by the IDE with the project). It starts the IDE's OpenOCD
  (`${eclipse_home}/../openocd/bin/openocd`) with `-c 'set bsp_loc {…/embedded_sw/sapphire}'`
  and two configs: `firmware/c1p_floppy_ft4232h.cfg` (the board's FTDI adapter, below) and
  `debug_softTap.cfg` from `embedded_sw/sapphire/bsp/efinix/EfxSapphireSoc/openocd/` (800 kHz
  TCK, TAP `fpga_spinal`, irlen 5, `riscv` target with work area at `0xF9000000`, then `init`
  and `halt`). GDB connects
  on port 3333 with `set arch riscv:rv32`, resets with `init`, loads `build/debug/c1p_floppy.elf` into
  the on-chip RAM ("debug in RAM"), resets with `halt` and continues; semihosting is on. Register
  and peripheral views use `sapphire_soc_32bit-reg.xml` and `sapphire_soc_xsvd.json` from the same
  folder. The soft TAP is part of the gateware, so the FPGA must be configured first.
- The generated `external.cfg` does **not** match this board: it targets an FT232H
  (`ftdi vid_pid 0x0403 0x6014`, no `ftdi channel`, `ftdi device_desc "sapphireBoard_rev0"` from
  the IP setting `DEVKIT_CUSTOM`), and regenerating the IP rewrites it. The launch uses
  `firmware/c1p_floppy_ft4232h.cfg` instead: FT4232H `0x0403 0x6011`, `ftdi channel 0`
  (ADBUS0–3 = `T_RV_JTAG_TCK/TDI/TDO/TMS`), `ftdi layout_init 0x0008 0x002b` — ADBUS5
  (`FT_RV_JTAG_OE_N`) is an output driven low, which enables U15, the TDO buffer; without it
  OpenOCD reads TDO as constant high. It sets `LEGACY_IDE`, `STANDARD_DEBUG` and `_CPUTAPID`
  like `external.cfg`, because `debug_softTap.cfg` reads them. No `ftdi device_desc` until U8
  is programmed. Channel B stays with the Efinity Programmer, so both can be connected at the
  same time.
- Keep project software (applications, a custom bootloader) out of `embedded_sw/`: it is
  git-ignored, and regenerating the IP rewrites its files, including
  `software/standalone/bootloader/src/bootloaderConfig.h`.

## Project settings worth knowing

- Top level: entity `c1p_floppy`, architecture `top`, in `top.vhd`; VHDL defaults to
  VHDL-2008, Verilog to Verilog-2001. Synthesis includes `ip/sapphire`.
- Bitstream: active SPI x1 (the T20's internal flash), compression on, `io_weak_pullup` on. The
  weak pull-ups matter for pins that must stay unassigned.

## Sapphire RISC-V SoC (`ip/sapphire/`)

Generated by the IP Manager (efx_soc 3.4.1). `settings.json` is the source of truth — change the
SoC through the IP Manager and regenerate, never by editing the generated Verilog.

- `sapphire.v` is the SoC instance source added to the project; `sapphire_tmpl.vhd` is the
  component/instantiation template to copy into the VHDL top level.
- `*_devkit/` (T120F324, Ti180J484, Tz170J484) and `Testbench/` are Efinix's generated example
  designs and testbench for **other devices**. Use them as reference only; their
  pins, clocks and constraints do not apply to this board.
- Only `settings.json`, `sapphire.v`, `sapphire_define.vh`, the templates, the RAM init `.bin`
  files and `ipm/` are committed. `*_devkit/`, `Testbench/`, `source/` and
  `../embedded_sw/` are git-ignored; the IP Manager recreates them when it regenerates the IP.
- Current configuration: 1 core at 75 MHz with the M, A and C extensions (`soc.mk`: `RV_M`,
  `RV_A`, `RV_C`; Efinix's makefile adds `a` to `-march` whenever `RV_C` is set), 1 KB I/D caches, 48 KB on-chip RAM at
  `0xF9000000`, no external memory interface (`DDR = 0`; the board has no DRAM), UART0, SPI0
  (`0xF8014000`, internal flash), SPI1 (`0xF8015000`, microSD; 8-bit words), GPIO0 (4 bits), user timer 0, APB slave 0, debug enabled with `SOFT_TAP = 1`:
  the soft TAP sits on `T_RV_JTAG_*` = FT4232H channel A, independent of the configuration
  JTAG on channel B. Peripheral clock 50 MHz.
- Boot: the IP Manager's Custom On-Chip RAM Application is `firmware/bootloader/build/bootloader.hex`
  (since commit e1a8794), so the RAM init `.bin` files, and with them the bitstream, hold the
  project's bootloader (top 1 KB of the RAM, `0xF900BC00`). After configuration it reads 0xBC00
  bytes from flash address `0x180000` through SPI0 into `0xF9000000` and jumps there. The
  application is therefore not part of the bitstream: `firmware/c1p_floppy/build/release/c1p_floppy.bin`
  is written to the internal flash at `0x180000` via Efinity Programmer (see "Flashing firmware"
  under "Firmware" above), next to the bitstream at `0x0` (~663 KB compressed, 2 MB flash), so
  changing the firmware needs no FPGA compile. Efinix's default bootloader (only written while
  the option is off) reads from `0x380000`, beyond the 2 MB flash.
- Custom RAM contents (Sapphire UG, "Modify the Bootloader", `../docs/riscv-sapphire-ug-v8.2.pdf`
  pp. 25–31): in the IP Manager's Cache/Memory tab, turn on **Custom On-Chip RAM Application**
  and select a `.hex` (`settings.json`: `HexFile_PathEnable`, `HexFile_Path`, stored relative).
  Every regeneration then builds the RAM init `.bin` files from that `.hex`; only while the
  option is off does it write the default bootloader. The **BRAM Initial Content Updater** in
  Efinity loads new `.bin` files into the bitstream without synthesis or place & route.
  `embedded_sw/sapphire/tool/binGen.py` is the manual alternative to the IP Manager step.
- RAM block budget (T20: 204 blocks of 512 bytes in byte-wide modes, ~102 KB): the SoC uses
  114 (96 for the on-chip RAM, 18 for CPU register file, caches and UART/SPI FIFOs), the C1P
  RAM extension 64 (`c1p_ram`): 178 of 204 used, 26 blocks (~13 KB) left for the floppy track
  buffer and other gateware.
- `embedded_sw/sapphire/` is the matching generated BSP (`bsp/efinix/`), drivers and
  example software (`software/standalone/`, `software/freeRTOS/`) and the bootloader binary.
  The examples, including the bootloader's configuration, are Efinix defaults, not the
  project's software (that is in `firmware/`).

## Pinout and gateware requirements

The schematic (`../pcb/c1p_floppy.kicad_sch`) is the source of truth for every U1 pin: each pin
carries a `T_*` net. Get the current map from a netlist export (`../pcb/GEMINI.md`) rather than
from memory or the Efinix example designs.

Key gateware / Interface Designer requirements from the schematic review (the ones that can damage
or lock up the host if missed):

- `T_DD = T_PHI2 and T_RW and board_selected`, low at all other times; otherwise the board
  fights the 600's 8T28 data buffers. `T_DD` also sets U11's direction.
- Drive `T_DD`, `T_IRQ`, `T_NMI`, `T_OE_N` actively, never leave them as floating inputs.
- Leave pins 8, 14 (internal flash WP_N/HOLD_N) and 88 (NSTATUS, red LED) unassigned.
- PLL reference: 12 MHz `T_CLK12M` on GPIOR_157_PLLIN (pin 54); turn off `is_bypass_lock`.
- The address bus on bank B is scrambled for routing (e.g. pin 33 = `T_A0`, pin 32 = `T_A15`);
  get the exact mapping from the schematic netlist or `c1p_floppy.peri.xml`.

## Top-level wiring

Core names are lower case in both `top.vhd` and `c1p_floppy.peri.xml`; the pin map follows the
schematic netlist (verified against the compiled `outflow/c1p_floppy.pinout.csv`).

- Clocks: `t_clk12m` (pin 54) → PLL_BR0 (M 50, N 1, O 2; bypass lock off) → `sys_clk` 75 MHz
  (C 4), `peri_clk` 50 MHz (C 6). The SoC alone reaches ~100 MHz on the T20 (scratchpad compile
  with a 10 ns constraint); with the 75 MHz constraint place & route stops at an fmax of
  ~82 MHz (setup slack ~1.1 ns, 2026-10-21 with SPI1). A new system
  clock has to change in three places together: the IP Manager's Frequency (BSP clock
  constants), the PLL CLKOUT0 divider and the `sys_clk` period in `c1p_floppy.sdc`. Sapphire reset = `not pll_locked`.
- C1P bus: `t_a`, `t_d_in`, `t_phi2`, `t_rw` in; `t_dd`, `t_oe_n`, `t_d_out`, `t_d_oe` from
  `c1p_bus_if` (below); `t_irq`, `t_nmi` driven from PIA `irqa_n`/`irqb_n` via independent
  2-bit routing in `RTC_CTRL` (`0x020`), gated by `bus_active` and `RTC_CTRL.EN` (`'0'` at reset).
- UART0 on FT4232H channel C (`RXD` pin 74, `TXD` pin 73); SPI1 on the microSD in SPI mode
  (SCLK 67, CMD/MOSI 68, DAT0/MISO 66, DAT3/CS 71).
- SPI0 on the internal flash through the Interface Designer block `spi_flash` (`SPI_FLASH0`,
  x1): ports `spi_flash_sclk`, `_cs_n`, `_mosi`, `_miso`; `_wp_n` and `_hold_n` driven `'1'`.
  The block uses pins 8, 14, 18, 19, 22, 26 inside the package; none of them is a GPIO in the
  design. No LVDS TX block may be added while it is used (T20Q100F3 rule).
- GPIO0: bit 0/1 = user LEDs D5/D6 (high = on), bit 2 = SW2 (low = pressed), bit 3 = card
  detect (low = card present).
- Weak pull-ups on the UART RX and the soft-TAP inputs, which float while the FT4232H is idle.
- Weak pull-downs on `t_d[7:0]`, `t_phi2` and `t_rw` (2026-11-10), which float while the
  translators' 5 V side is off (C1P powered off). The address
  inputs `t_a[15:0]` have none: the bank-B pins (LVDS as GPIO) support no weak pull-down, and
  the Interface Designer's design check fails if one is set there.

`c1p_bus_monitor` (APB slave 0 at `0xF8100000`, `IO_APB_SLAVE_0_INPUT` in the BSP's `soc.h`)
synchronizes the bus into `peri_clk` and latches it at each falling PHI2 edge:

| Offset | Register | Contents |
|---|---|---|
| `0x0` | LIVE | [15:0] A, [23:16] D, [24] RW, [25] PHI2, synchronized pins now |
| `0x4` | LAST | same layout, latched at the last PHI2 falling edge |
| `0x8` | COUNT | number of PHI2 falling edges |

### C1P bus (`c1p_bus_if`, `peri_clk`)

- **Decode** (`c1p_addr_decode`): RAM `$2000–$9FFF` (the 600 has `$0000–$1FFF`), index =
  A14..A0 (no subtractor: `$8000–$9FFF` lands on 0–`$1FFF`). `$C0xx` as on the 610: A5..A4 =
  00 PIA, 01 ACIA, 1x timer clear; A7, A6, A3, A2 are not decoded, so the registers repeat
  (synthesis warns that these bits are unused). `$C100–$C1FF` selects `c1p_mailbox` and
  `$C800–$C87F` selects `c1p_boot_rom` (both gated by `MBOX_CTRL.EN`, latched at `phi2_fall`).
- **Safe state:** `T_OE_N` high, `T_DD` low, `T_D` released until 16 synchronized falling PHI2
  edges have been seen; back there after 10 µs without one (generics `ACTIVE_EDGES`,
  `IDLE_CLKS`).
- **Read:** `T_DD = active and T_PHI2 and T_RW and sel_ram(T_A)` from the pins, without a
  clock (610 equation); `t_d_oe` is the same net. The RAM is read every clock at the
  synchronized address, so `t_d_out` is valid ~60 ns after the address pins settle.
- **Write:** at the synchronized falling PHI2 edge from stage 4 (A, D, RW sampled 20–40 ns
  before PHI2 fell).

## Antigravity & Agent Tooling Notes

- **Repository Rules:** This file is read alongside `../GEMINI.md` and `../pcb/GEMINI.md`.
- **CLI-only Execution:** Only invoke non-interactive CLI tools (`sim/run.sh`, `tools/pincheck.py`, `efx_run`, and `make` with `~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin`). Never launch the Efinity GUI or the Eclipse IDE from agent commands.
- **Project & Interface Designer Files:** Never edit `c1p_floppy.xml` or `c1p_floppy.peri.xml` while `.lock` exists. When running `efx_run`, restore `c1p_floppy.xml` via `git checkout -- c1p_floppy.xml` afterward if only XML whitespace/attribute order changed.
- **Context Hygiene:** Do not read `work_*/`, `embedded_sw/`, or raw `sapphire.v` unless specifically debugging SoC integration; inspect `outflow/c1p_floppy.pinout.csv` and `.rpt` summary files selectively.

## VHDL Guidelines

- **Initialization:**: Never initalize signals via assignment in the declaration. Signals must always be initialized via asynchronuous reset.