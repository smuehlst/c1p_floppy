# c1p_floppy — Floppy Disk Emulator & 32 KB RAM Extension for the Ohio Scientific Challenger 1P

`c1p_floppy` is an open-hardware expansion board and FPGA/RISC-V design that plugs directly into the **Ohio Scientific Challenger 1P (OSI 600)** 40-pin expansion bus (`J1`) and provides:

- **32 KB RAM extension** (`$2000–$9FFF`), expanding a standard 8 KB Challenger 1P to 40 KB of contiguous RAM.
- **Dual-drive OSI 610 floppy disk controller emulation** (`$C000–$C01F`, 6820 PIA + 6850 ACIA) supporting **5.25"** and **8"** single- and double-sided raw OSI disk images (`.65d`, `.img`) for **OS-65D** (with host utilities in `tools/` to convert `.os5` `OSIDISKBITSTREAM` images, convert C1P `.lod` programs to OS-65D `XQT` executables, and build OS-65D Drive B `.65d` disk images).
- **microSD card storage** (FAT12/FAT16/FAT32) with automatic disk mounting via `/c1p_floppy.cfg` and automatic dirty-track write-back.
- **USB serial management console** (115200 8N1 over FT4232H) with live disk mounting, write-protect control, YMODEM image uploads, and a real-time 6502 bus monitor.
- **Self-contained single-board design** built around an **Efinix Trion T20Q100F3C4** FPGA (with internal SPI flash and a Sapphire RISC-V soft SoC) and safe 5 V ↔ 3.3 V level translation (`74ALVC164245` with `Ioff` power-off isolation).

> [!IMPORTANT]
> **OSI 600 (+5 V on J1 pin 11) modification required:** The original OSI 600 mainboard does not route +5 V to expansion connector `J1` pin 11. To power the board from the Challenger 1P, solder a short wire on the bottom of the OSI 600 PCB from the +5 V rail to `J1` pin 11 (see [User Guide](docs/USER_GUIDE.md#1-connecting-to-the-challenger-1p-osi-600) and [modification photo](docs/c1p_expansion_socket_5V_pin_11.jpg)). For standalone bench testing, the board can be powered via its 2-pin `J4` header instead.

| `c1p_floppy` Rev 1.0 PCB (SMD-assembled) | Installed on a Challenger 1P (OSI 600) |
|:---:|:---:|
| ![c1p_floppy Rev 1.0 PCB](docs/c1p_floppy.jpg) | ![c1p_floppy installed on Challenger 1P](docs/c1p_floppy_installed.jpg) |

---

## Architecture Overview

```mermaid
flowchart LR
    C1P["Challenger 1P<br/>(OSI 600, 6502 Bus J1)"] <-->|"5 V Bus"| XLAT["Level Translators<br/>U6 / U11 (74ALVC164245)<br/>+ Q1–Q3 Open-Drain"]
    XLAT <-->|"3.3 V Bus"| BUSIF["c1p_bus_if<br/>(Sync, Safe State, Decode)"]
    subgraph FPGA["Efinix Trion T20Q100F3C4 FPGA"]
        BUSIF <--> RAM["32 KB RAM<br/>$2000–$9FFF"]
        BUSIF <--> FDC["6820 PIA + 6850 ACIA<br/>+ Floppy Drive Logic"]
        FDC <-->|"8 KB Track BRAM<br/>+ APB3 Regs"| SOC["Sapphire RISC-V SoC<br/>(75 MHz, 48 KB RAM)"]
        BUSIF -.->|"APB3 Monitor"| SOC
    end
    SOC <-->|"SPI1"| SD["microSD Socket (J3)<br/>Disk Images + /c1p_floppy.cfg"]
    SOC <-->|"UART0 (Ch C)<br/>Soft TAP (Ch A)"| FTDI["FT4232H USB (J2)"]
    FPGA <-->|"JTAG (Ch B)"| FTDI
```

- **Time-critical 6502 bus cycles and floppy bit-cell timing** run entirely in FPGA logic (`peri_clk` at 50 MHz), meeting the 6502's ~500 ns `φ2` read/write window and exact 8E1 serial bitstream timing.
- **High-level storage and user interaction** (FatFs on microSD, OSI track encoding/decoding, `/c1p_floppy.cfg`, YMODEM, and the serial CLI) run on the embedded **Sapphire RISC-V SoC** (75 MHz) booted from the T20's internal 2 MB SPI flash.

---

## Documentation

Choose the guide that matches what you want to do:

| Audience | Document | Description |
|---|---|---|
| **End Users** | [docs/USER_GUIDE.md](docs/USER_GUIDE.md) | Connecting to a Challenger 1P, microSD preparation, `/c1p_floppy.cfg` format, serial CLI reference, and booting OS-65D. |
| **Board Builders (Linux)** | [docs/BOARD_SETUP.md](docs/BOARD_SETUP.md) | Hand-soldering remaining parts, bench power checks, programming the FT4232H EEPROM (`U8`), and flashing the release image with Efinity Standalone Programmer. |
| **PCB Fabrication** | [docs/PCB.md](docs/PCB.md) | KiCad 9 project setup, local libraries, ERC/DRC checks, generating Gerbers/BOM/CPL, and ordering at JLCPCB ([pcb/JLCPCB_ORDER.md](pcb/JLCPCB_ORDER.md)). |
| **FPGA & Firmware Developers** | [docs/BUILD.md](docs/BUILD.md) | Building the Sapphire SoC, FPGA bitstream, bootloader, and application firmware with **Efinity 2026.2** and **Efinity RISC-V Embedded Software IDE v2026.2**, plus simulation and OpenOCD debugging. |
| **Pre-Built Images** | [release/README.md](release/README.md) | Combined FPGA + firmware `.hex` release images for single-pass SPI flash programming. |

---

## Repository Layout

```text
c1p_floppy/
├── README.md                  # This overview
├── docs/                      # User, setup, PCB, and build documentation
│   ├── USER_GUIDE.md          # End-user guide (C1P, SD card, config, CLI)
│   ├── BOARD_SETUP.md         # Linux board initialization (EEPROM + flash)
│   ├── PCB.md                 # KiCad 9 setup and PCB manufacturing guide
│   ├── BUILD.md               # Efinity 2026.2 & RISC-V IDE v2026.2 build guide
│   ├── bringup/               # Hardware bring-up test plan, protocol, and scope captures
│   └── osi/                   # Ohio Scientific 600/610/OS-65D reference notes & manuals
├── fpga/                      # Efinity 2026.2 FPGA project, VHDL gateware, and RISC-V firmware
│   ├── firmware/              # Bootloader and c1p_floppy RISC-V application (C + FatFs)
│   ├── ip/sapphire/           # Sapphire RISC-V SoC IP Manager configuration (settings.json)
│   ├── sim/                   # GHDL VHDL-2008 gateware testbenches
│   └── tools/                 # Interface Designer & pinout verification scripts
├── pcb/                       # KiCad 9 schematic, 4-layer PCB, local libraries, JLCPCB guide
├── release/                   # Versioned combined flash images (release/c1p_floppy_v1.0.hex)
└── tools/                     # Host utilities (os5_to_65d.py, lod_to_xqt.py, mk_os65d_disk.py)
```

---

## Credits & References

- **Ohio Scientific 600 / 610 hardware & OS-65D references:** Catalogued in [docs/osi/README.md](docs/osi/README.md), including the OSI 600/610 schematics and the `W_osi` emulator used to cross-check raw track formats.
- **FatFs:** Generic FAT filesystem module by ChaN (`fpga/firmware/c1p_floppy/src/fatfs/`).
- **Hardware bring-up & design notes:** Detailed hardware bring-up measurements are documented in [docs/bringup/BRINGUP_TEST_PLAN.md](docs/bringup/BRINGUP_TEST_PLAN.md) and [docs/bringup/BRINGUP_TEST_PROTOCOL.md](docs/bringup/BRINGUP_TEST_PROTOCOL.md); gateware architecture notes are in [fpga/floppy_emulator.md](fpga/floppy_emulator.md).

---

## License

Original works in `c1p_floppy` (Copyright © 2023–2026 Stephan Mühlstrasser) are licensed by domain:

| Component | Path | License |
|---|---|---|
| **PCB & Hardware Design** | `pcb/` | [CERN-OHL-P-2.0](LICENSES/CERN-OHL-P-2.0.txt) |
| **FPGA Gateware & Tooling** | `fpga/*.vhd`, `fpga/sim/`, `fpga/tools/` | [MIT](LICENSES/MIT.txt) |
| **RISC-V Firmware & Scripts** | `fpga/firmware/c1p_floppy/`, `pcb/hand_soldered_parts.py`, `tools/` | [MIT](LICENSES/MIT.txt) |
| **Documentation & Media** | `README.md`, `docs/*.md`, `docs/bringup/` | [CC-BY-4.0](LICENSES/CC-BY-4.0.txt) |

See [LICENSE](LICENSE) for the full summary and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party components (ChaN's FatFs/`xprintf`, SaxonSoc/Efinix bootloader & Sapphire IP, KiCad-derived footprints) and excluded reference PDFs (`pcb/datasheets/`, `docs/osi/`).
