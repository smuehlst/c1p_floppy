# Third-Party Notices & Attributions

This document lists third-party code, hardware libraries, vendor IP, and reference materials used in or alongside `c1p_floppy`, together with their original copyright and license terms.

---

## 1. FatFs & xprintf (ChaN)

- **Location:** `fpga/firmware/c1p_floppy/src/fatfs/` (`ff.c`, `ff.h`, `ffconf.h`, `ffunicode.c`, `diskio.h`, `xprintf.c`, `xprintf.h`, `00history.txt`, `00readme.txt`, `LICENSE.txt`)
- **Upstream:** ChaN (<https://elm-chan.org/fsw/ff/>) — FatFs R0.16 w/ patch 1 & patch 2, and `xprintf` (2021)
- **License:** FatFs / `xprintf` 1-clause BSD-style license (see [LICENSE.txt](fpga/firmware/c1p_floppy/src/fatfs/LICENSE.txt) and [LICENSES/LicenseRef-FatFs.txt](LICENSES/LicenseRef-FatFs.txt))

---

## 2. SaxonSoc / Efinix Sapphire Bootloader & BSP Drivers

- **Location (tracked):** `fpga/firmware/bootloader/src/main.c`, `fpga/firmware/bootloader/src/bootloaderConfig.h` (plus `fpga/firmware/c1p_floppy/c1p_floppy.ld`, adapted from Efinix's generated `default.ld`)
- **Location (generated locally, gitignored):** `fpga/embedded_sw/sapphire/`
- **Upstream:** SaxonSoc contributors / Efinix Inc. (Efinity IP Manager `efx_soc`)
- **License:** MIT License (`Copyright (c) 2023-2025 SaxonSoc contributors`; see [LICENSES/MIT.txt](LICENSES/MIT.txt)). Generated Efinix BSP wrapper headers (such as `bsp.h` and `soc.h`) carry Efinix's copyright and warranty disclaimer notice (`Copyright (C) 2013-2025 Efinix Inc. All rights reserved.`).

---

## 3. Efinix Sapphire RISC-V SoC IP & Compiled Release Images

- **Configuration (tracked):** `fpga/ip/sapphire/settings.json` (project configuration parameters)
- **Generated IP (gitignored):** `fpga/ip/sapphire/sapphire.v` and associated RAM initialization files are generated locally by the Efinity IP Manager (`efx_soc`) and carry Efinix's proprietary notice (`Copyright (C) 2013-2026 Efinix Inc. All rights reserved.`). They are **not** redistributed in source form in this repository.
- **Compiled release images (`release/*.hex`):** Combined SPI flash images contain the Trion T20 bitstream (including the compiled Efinix Sapphire SoC IP) together with the compiled bootloader and application firmware. The Efinix IP portion of any compiled bitstream is subject to Efinix's software and IP license terms rather than the MIT license of the project's original VHDL sources (see [LICENSES/LicenseRef-Efinix-IP.txt](LICENSES/LicenseRef-Efinix-IP.txt)).

---

## 4. KiCad Official Library Derivatives

- **Embedded symbols & footprints:** `pcb/c1p_floppy.kicad_sch` and `pcb/c1p_floppy.kicad_pcb` embed stock symbols and footprints from the KiCad official libraries. Under the KiCad Library License Exception (below), the resulting schematic and PCB design are **not** subject to the ShareAlike condition and are licensed under `CERN-OHL-P-2.0`.
- **Modified standalone footprints (tracked):** Three footprints in `pcb/c1p_floppy.pretty/` are modified copies of stock KiCad footprints:
  - `pcb/c1p_floppy.pretty/DIP-40_W15.24mm_MillMax_126.kicad_mod` (based on KiCad's `DIP-40_W15.24mm_Socket`)
  - `pcb/c1p_floppy.pretty/D_SOD-123FL_onsemi.kicad_mod` (body, polarity mark, and 3D model from KiCad's `D_SOD-123F`)
  - `pcb/c1p_floppy.pretty/USB_Micro-B_Molex-105017-0001.kicad_mod` (copy of KiCad's `USB_Micro-B_Molex-105017-0001` with shortened board-edge silkscreen marks)
- **License:** Creative Commons Attribution-ShareAlike 4.0 International ([LICENSES/CC-BY-SA-4.0.txt](LICENSES/CC-BY-SA-4.0.txt)) with the **KiCad Library License Exception** (<https://www.kicad.org/libraries/license/>):

> To the extent that the creation of electronic designs that use 'Licensed Material' can be considered to be 'Adapted Material', then the copyright holder waives article 3 of the license with respect to these designs and any generated files which use data provided as part of the 'Licensed Material'.

---

## 5. Reference Datasheets & Vintage Documentation (Excluded from Open-Source License)

The following third-party reference documents are copyrighted by their respective original manufacturers, authors, or publishers and are **explicitly excluded** from the open-source licenses of this repository (`CERN-OHL-P-2.0`, `MIT`, `CC-BY-4.0`):

- **`pcb/datasheets/*.pdf`** — Component datasheets and mechanical drawings from Texas Instruments, Nexperia, FTDI, Microchip, SiTime, STMicroelectronics, onsemi, Samsung, JinRui, Sunlord, Taiyo Yuden, Molex, Hirose, Adafruit, XKB Connection, Comax/C&K, Multicomp, Preci-Dip, Samtec, and Mill-Max (catalogued in [pcb/datasheets/README.md](pcb/datasheets/README.md)).
- **`docs/osi/DiskDriverRoutines.txt`** — Chris McIntosh's commented disk driver listing (*Disk Driver Routines for OSI's Disk Basic in RAM*, May 1980; catalogued in [docs/osi/README.md](docs/osi/README.md)). Vintage OSI 600/610, OS-65D, and chip reference PDFs catalogued in [docs/osi/README.md](docs/osi/README.md) are **not** distributed in this repository.
