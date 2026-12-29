# Building the FPGA Gateware & Firmware

This guide describes how to regenerate the Sapphire RISC-V SoC IP, build the bootloader and application firmware, compile the FPGA bitstream, create a combined flash release image, and run tests on Linux.

---

## 1. Prerequisites

Install the following Efinix tools (available from the Efinix Support Center):

- **Efinity 2026.2** (synthesis, Interface Designer, IP Manager, place & route, bitstream generation, Programmer)
- **Efinity RISC-V Embedded Software IDE v2026.2** (includes the `riscv-none-elf-` GCC toolchain and OpenOCD)
- **llvm-mos-sdk** (prebuilt Linux archive `llvm-mos-linux.tar.xz` from [llvm-mos/llvm-mos-sdk Releases](https://github.com/llvm-mos/llvm-mos-sdk/releases), e.g. extracted to `~/local/llvm-mos`) for building the 6502 `$C800` loader stub and `$9000` on-screen disk selector
- **Java 21 (OpenJDK 21)** if your system's default JVM is newer than what Efinity expects (for example `/usr/lib/jvm/java-21-openjdk-amd64`)
- **GNU Make 4.3 or newer** (the firmware makefile uses grouped targets `&:`)
- **Python 3** (used by `pack_fw.py` during the firmware build, `pack_menu.py`, and `fpga/tools/pincheck.py`)

Optional tools for simulation and host testing:

- **GHDL** (VHDL-2008, e.g. `sudo apt install ghdl`) for running the gateware testbenches in `fpga/sim/`
- **Host `gcc`** for running the `osi_disk.c` unit tests

Adjust the installation paths in the commands below to match where you installed Efinity (the examples assume `~/local/efinity/2026.2` and `~/local/efinity/efinity-riscv-ide-2026.2`).

---

## 2. Regenerating the Sapphire RISC-V SoC (2-Pass Bootstrap)

To avoid redistributing proprietary Efinix IP files, this repository commits only the Sapphire IP Manager configuration ([fpga/ip/sapphire/settings.json](../fpga/ip/sapphire/settings.json)). All generated RTL (`sapphire.v`), RAM initialization `.bin` files, and the software BSP (`fpga/embedded_sw/sapphire/`) are git-ignored and must be generated locally on a fresh clone.

Because `settings.json` embeds the project's custom SPI flash bootloader (`firmware/bootloader/build/bootloader.hex`), and building that bootloader requires the generated BSP (`fpga/embedded_sw/sapphire/`), a clean checkout requires a **two-pass bootstrap**:

### Pass 1: Generate the BSP (`fpga/embedded_sw/sapphire/`)

1. Open `fpga/c1p_floppy.xml` in **Efinity 2026.2**.
2. Open the **`sapphire`** IP in **IP Manager** (under *IP* in the Project pane).
3. In the **Cache/Memory** tab, temporarily **uncheck *Custom On-Chip RAM Application*** (this switches from `bootloader.hex` to Efinix's default placeholder bootloader).
4. Click **Generate**. This creates `fpga/ip/sapphire/sapphire.v` and the BSP under `fpga/embedded_sw/sapphire/`.

### Build the Custom SPI Flash Bootloader

The board's T20 has a 2 MB internal SPI flash, so the project uses a custom 1 KB bootloader (`fpga/firmware/bootloader/`) that loads up to `0xBC00` bytes (48,128 bytes) of application firmware from flash address **`0x180000`** into on-chip RAM (`0xF9000000`). (Efinix's default bootloader reads from `0x380000`, which is past the end of the 2 MB flash.)

Build the bootloader from the command line:

```bash
cd fpga/firmware/bootloader
PATH=~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin:$PATH make
```

> [!NOTE]
> The bootloader makefile sets `DEBUG ?= no` (`-Os`). Do not build it with `DEBUG=yes` (`-O0`) or `BENCH=yes` (`-O3`), as both exceed the 1 KB `ram` linker region (`0xF900BC00`).

This produces `fpga/firmware/bootloader/build/bootloader.hex`.

### Pass 2: Re-enable Custom RAM Initialization & Regenerate

1. Restore `settings.json` so **Custom On-Chip RAM Application** points to `firmware/bootloader/build/bootloader.hex` again:
   ```bash
   git checkout -- fpga/ip/sapphire/settings.json
   ```
   *(If IP Manager is still open, close it first so it does not overwrite the restored `settings.json`, then reopen it.)*
2. Reopen the **`sapphire`** IP in **IP Manager** and click **Generate** again.

IP Manager now generates `EfxSapphireSoc.v_toplevel_system_ramA_logic_ram_symbol{0..3}.bin` containing the custom bootloader.

> [!TIP]
> You only need this two-pass bootstrap on a fresh clone. Afterward, if you modify the bootloader and rebuild it, a single **Generate** pass (or Efinity's **BRAM Initial Content Updater**) updates the `.bin` files.

---

## 3. Building the FPGA Bitstream

### Command-Line Build

Source the Efinity 2026.2 environment and run the full compile flow (synthesis, place & route, bitstream):

```bash
cd fpga
source ~/local/efinity/2026.2/bin/setup.sh
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
efx_run --prj c1p_floppy.xml -f compile
```

Outputs are written to `fpga/outflow/`:
- `fpga/outflow/c1p_floppy.bit` — volatile JTAG configuration bitstream
- `fpga/outflow/c1p_floppy.hex` — SPI flash bitstream (Efinix raw hex format)
- `fpga/outflow/c1p_floppy.pinout.csv` — compiled pin assignment report

> [!NOTE]
> `efx_run` sometimes reformats `fpga/c1p_floppy.xml` (whitespace / attribute order). If only formatting changed, restore it with `git checkout -- fpga/c1p_floppy.xml`. Also avoid editing `.xml` / `.peri.xml` files while the Efinity GUI is open (`.lock` present).

### GUI Build

Open `fpga/c1p_floppy.xml` in Efinity 2026.2 and run **Synthesis → Place → Route → Generate Bitstream** (or **Run All**).

### Pinout Verification (After Schematic or Interface Designer Changes)

Whenever an FPGA pin changes in the schematic or `fpga/c1p_floppy.peri.xml`, cross-check the compiled pinout against a KiCad XML netlist export:

```bash
kicad-cli sch export netlist --format kicadxml -o /tmp/c1p_floppy.xml pcb/c1p_floppy.kicad_sch
python3 fpga/tools/pincheck.py /tmp/c1p_floppy.xml fpga/outflow/c1p_floppy.pinout.csv
```

---

## 4. Building the Application Firmware

The RISC-V firmware lives in `fpga/firmware/c1p_floppy/` and uses the BSP generated in `fpga/embedded_sw/sapphire/`.

### Command-Line Build (`make`)

```bash
cd fpga/firmware/c1p_floppy

# Debug build (-g3 -Og) -> build/debug/c1p_floppy.elf (for OpenOCD/GDB RAM debugging)
PATH=~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin:$PATH make

# Release build (-Os) -> build/release/c1p_floppy.bin, c1p_floppy_fw.bin & c1p_floppy_fw.hex
PATH=~/local/efinity/efinity-riscv-ide-2026.2/toolchain/bin:$PATH make DEBUG=no
```

Both variants use separate output directories (`build/debug/` and `build/release/`), so switching requires no `make clean`. After linking:
- Stable modules (`mbox_mgr.c`, `sd_spi.c`, `ymodem.c`) and third-party FatFs/`xprintf` are compiled with `-Os` even in Debug builds (keeping `-g3` symbols) to preserve 48 KB OCR headroom.
- Long plain console strings (`flash_puts()`, declared in `src/spi_flash.h`) are placed in linker section `.flash_rodata` at virtual/SPI address **`0x0018C000`** (`flash_str` region in `c1p_floppy.ld`, 16 KB max). Sapphire has no memory-mapped SPI flash; the linker uses `0x0018C000` purely to compute each literal's exact 24-bit SPI0 flash address and patch it directly as an immediate argument to `flash_puts_addr()` (0 bytes of OCR, no runtime offset table). Post-link, the makefile extracts `c1p_floppy_str.bin`, patches its `{length, CRC-32}` (`pack_fw.py --id`) into the 8-byte `.flash_str_id` RAM section, and clears `ALLOC`/`LOAD` on `.flash_rodata` in `c1p_floppy.elf` so OpenOCD/GDB `load` only writes `0xF9000000` RAM. At boot the firmware CRCs the flash table and compares; a missing or stale table is reported (boot `WARNING`, `<str@…>` placeholders, `STRINGS:` line of the `menu` command).
- `pack_fw.py` verifies `c1p_floppy.bin` fits within the bootloader's **48,128-byte (`0xBC00`)** limit and `.flash_rodata` fits within **16,384 bytes (`0x4000`)**, then packs the RAM image (`0x0000`), `0xFF` padding (`0xBC00–0xBFFF`), and string table (`0xC000` → flash `0x18C000`) into **`c1p_floppy_fw.bin`** and **`c1p_floppy_fw.hex`** (one uppercase hex byte per line) for Efinity Programmer at **`0x180000`**.

### Building in Efinity RISC-V Embedded Software IDE v2026.2

1. Launch **Efinity RISC-V Embedded Software IDE v2026.2** (from Efinity or standalone) and open `fpga/embedded_sw/sapphire/` as the Eclipse workspace.
2. Import the firmware project via **File → Import → General → Existing Projects into Workspace**, pointing to `fpga/firmware/c1p_floppy/` with **"Copy projects into workspace" unchecked**.
   - *(Optional)* Import `fpga/firmware/bootloader/` the same way if you want to build the bootloader from the IDE.
3. **Check workspace environment:** The committed `.project`, `.cproject`, and `c1p_floppy_softTap.launch` files use project-relative Eclipse variables (`PARENT-2-PROJECT_LOC`, `${ProjDirPath}`, `${project_loc:c1p_floppy}`, `${eclipse_home}`). Verify that the workspace environment sets `BSP=efinix/EfxSapphireSoc` and includes the IDE's `toolchain/bin` on `PATH`.
4. Select either the **Debug** (`make DEBUG=yes`) or **Release** (`make DEBUG=no`) build configuration and build the project.

---

## 4b. Building the 6502 Loader Stub & On-Screen Menu (`fpga/c1p_menu/`)

The `$C800` combinational LUT-ROM stub (`stub_c800.S`) and the `$9000` Challenger 1P on-screen disk selector (`menu.c` + `c1p_hw.S`) are built with **`llvm-mos-sdk`** (`mos-common-clang`):

```bash
make -C fpga/c1p_menu
```

This produces:
- `fpga/c1p_boot_rom.vhd` — combinational 128×8 LUT-ROM entity (0 BRAM) compiled into the FPGA bitstream
- `fpga/c1p_menu/build/c1p_menu.bin` — 16-byte `"C1PM"` + CRC-32 framed binary (can also be placed on the microSD root as `/c1p_menu.bin` as a development fallback when SPI flash `0x190000` is blank)
- `fpga/c1p_menu/build/c1p_menu_spi.hex` — Efinix raw hex file for programming internal SPI flash at **`0x190000`**

Override the toolchain location with `LLVM_MOS_DIR=/path/to/llvm-mos` if installed outside `~/local/llvm-mos`.

---

## 5. Fast Firmware / 6502 Menu Flash Updates

Because the application firmware (`0x180000`) and 6502 menu (`0x190000`) sit in separate 64 KB-aligned regions of the 2 MB internal SPI flash, updating either one does **not** require recompiling the FPGA:

1. Build the release firmware (`make DEBUG=no`) and/or the 6502 menu (`make -C fpga/c1p_menu`).
2. In **Efinity Programmer** (with `fpga/c1p_floppy_ft4232h.json` installed in `$EFINITY_USER_DIR/pgm/boards/`, see [BOARD_SETUP.md](BOARD_SETUP.md#4-programming-the-internal-spi-flash)):
   - **USB Target:** `C1P Floppy Board (FT4232H)` (FT4232H Channel B)
   - **Programming Mode:** `SPI Active using JTAG Bridge` with JTAG Bridge Image `u00210A79_t20.bit`
   - **Firmware image:** `fpga/firmware/c1p_floppy/build/release/c1p_floppy_fw.hex` at Starting Flash Address **`0x180000`**
   - **6502 menu image:** `fpga/c1p_menu/build/c1p_menu_spi.hex` at Starting Flash Address **`0x190000`**
   - **Erase Before Programming:** Checked (erases only the target address range, preserving the bitstream at `0x000000`)
3. Click **Start Program**, then press `SW1` (`CRST`) or power-cycle the board.

> [!WARNING]
> Always program `c1p_floppy_fw.hex` (raw hex generated by the makefile), **not** `c1p_floppy.hex` (Intel HEX generated by Efinix's `standalone.mk`, which Efinity Programmer rejects).

---

## 6. Creating a Combined Release Image

To produce a single-pass 3-image flash file for `release/` (bitstream + Sapphire firmware + 6502 menu):

- **Command line (`pack_menu.py`):**
  ```bash
  python3 fpga/c1p_menu/pack_menu.py --combine \
    release/c1p_floppy_v<major>.<minor>.hex \
    fpga/outflow/c1p_floppy.hex \
    fpga/firmware/c1p_floppy/build/release/c1p_floppy_fw.bin \
    fpga/c1p_menu/build/c1p_menu.bin
  ```
- **Or in Efinity Programmer:** open **File → Combine Multiple Image Files** (**Mode: Generic Image Combination**) and add:
  - `fpga/outflow/c1p_floppy.hex` at address **`0x000000`**
  - `fpga/firmware/c1p_floppy/build/release/c1p_floppy_fw.bin` at address **`0x180000`** (bundles RAM image at `0x180000` + offloaded strings at `0x18C000`)
  - `fpga/c1p_menu/build/c1p_menu.bin` at address **`0x190000`**

This combined file can be flashed at starting address `0x000000` in a single pass using the Efinity Standalone Programmer (see [BOARD_SETUP.md](BOARD_SETUP.md#4-programming-the-internal-spi-flash)).

---

## 7. Testing & Debugging

### Gateware Simulation (GHDL)

Run all VHDL-2008 testbenches (`c1p_addr_decode`, `c1p_bus_if`, `c1p_bus_monitor`, `pia6820`, `acia6850`, `floppy_drive`, `c1p_mailbox`, `c1p_floppy_apb`):

```bash
fpga/sim/run.sh
```

*(GHDL simulates the VHDL gateware only; Verilog `sapphire.v` and Efinix primitives are not included.)*

### 6502 Stub & Menu Emulator Test

Verifies `c1p_boot_rom.vhd` matches `stub_c800.bin` and runs the real `llvm-mos`-compiled `$C800` stub and `$9000` menu inside a functional NMOS 6502 emulator:

```bash
make -C fpga/c1p_menu check-rom
python3 fpga/c1p_menu/test_menu_emu.py
```

### Firmware Host Unit Tests (`osi_disk` & `mbox_mgr`)

`osi_disk.c` and the transport-agnostic `mbox_mgr.c` helpers (CRC-32, `"C1PM"` header parser, filename filter, virtual boot Track 0 8E1 encoder) run natively on Linux:

```bash
gcc -Wall -Wextra -Ifpga/firmware/c1p_floppy/src \
  fpga/firmware/c1p_floppy/src/osi_disk.c \
  fpga/firmware/c1p_floppy/tests/test_osi_disk.c \
  -o /tmp/test_osi_disk && /tmp/test_osi_disk

gcc -Wall -Wextra -DMBOX_HOST_TEST -Ifpga/firmware/c1p_floppy/src \
  fpga/firmware/c1p_floppy/src/osi_disk.c \
  fpga/firmware/c1p_floppy/src/mbox_mgr.c \
  fpga/firmware/c1p_floppy/tests/test_mbox.c \
  -o /tmp/test_mbox && /tmp/test_mbox
```

### Live GDB Debugging via Soft TAP (OpenOCD)

The Sapphire SoC enables a Soft TAP routed to **FT4232H Channel A** (independent of FPGA configuration JTAG on Channel B and the UART console on Channel C):

- The FPGA must already be configured (from flash or volatile JTAG).
- Use `fpga/firmware/c1p_floppy_ft4232h.cfg` (do **not** use the auto-generated `external.cfg`, which targets an FT232H and does not drive `ADBUS5` low to enable the TDO buffer `U15`).
- In Efinity RISC-V IDE, launch the `c1p_floppy_softTap.launch` debug configuration to halt the core and load `build/debug/c1p_floppy.elf` into on-chip RAM.
  - Because `flash_puts()` reads offloaded plain strings from internal SPI0 flash at `0x18C000`, make sure `c1p_floppy_fw.hex` has been programmed to `0x180000` whenever `flash_puts()` strings are added or changed. (If the table at `0x18C000` is blank or from a different build, the length/CRC check fails: the boot banner prints a `WARNING` and `flash_puts()` prints `<str@18C2D8>` placeholders — look the address up in `c1p_floppy.map`. Code-only changes keep the table's CRC, so no reflash is needed. The startup build banner and console prompt remain in RAM.)
