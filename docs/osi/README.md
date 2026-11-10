# Ohio Scientific reference documentation

Documentation for the Challenger 1P (600 board), the 610 expander and its floppy interface, and
OS-65D, collected as the reference for the floppy emulator (`../../fpga/floppy_emulator.md`).
Catalogued on 2026-10-27. "Text" says whether the PDF has a searchable text layer (OCR); scans
without one have to be read page by page.

## OSI hardware

| File | Document | Pages | Text | Contents / use |
|---|---|---|---|---|
| `600revB.pdf` | Ohio Scientific, *Superboard II / Challenger 1P Users Manual*, preliminary, August 1978 | 64 | no | Setup, cassette, 48-line bus, 65V monitor PROM; appendices: 8K BASIC-in-ROM reference, character graphics reference, Model 600 schematics and memory maps, 6502 specification sheets, the Challenger 1P Technical Report |
| `C1P-Technical-Report.pdf` | Ohio Scientific, *The Challenger 1P Technical Report* — Superboard II, Challenger 1P, Challenger 1P Mini Disk, August 1978 | 31 | no | Hardware description of the 600 board and the mini-disk system; also an appendix of `600revB.pdf` |
| `OSI_600_schematic.pdf` | Ohio Scientific Superboard II / Model 600 schematic | 8 | no | J1 expansion socket and 6502 bus on sheet 1 (PDF p. 1), parts layout on PDF p. 8 (not to scale). Sheet 1 gives J1's signal pins and the hand-drawn DD termination (R9 220 Ω to +5 V, R74 390 Ω to GND), but not J1's ground pins or pin 11: the ground note "7,12,29,34–40" there is not J1's. For the complete J1 pinout see `C1P_sams_jf_300dpi.pdf` |
| `OSI_610_schematic.pdf` | Ohio Scientific, *Model 610 Schematic*, Rev B, 20 Sep 1978 | 11 | no | Cover, sheets 1–9 and the component layout (sheet *n* = PDF page *n* + 1): J1/J2 bus buffers (sheet 1), 2114 RAM, address decoding (sheet 5), interval timer (6), floppy PIA (7) and ACIA (8) |
| `C1P_sams_jf_300dpi.pdf` | Howard W. Sams & Co., *Servicing Data for Computer Boards 600 & 610* (Superboard II, C1P, C1PMF), © 1979 | 26 | yes | Service data for both boards: schematics, parts lists, waveforms, "Minifloppy signal check — 610 board". **Source of the c1p_floppy board's J1 pinout:** the 600 schematic on the fold-out labeled 13/14/15 (PDF p. 12), column "P/J1 used with 610 board", shows all 40 pins: 1 IRQ, 2 NMI, 3 DD, 4–7 BD0–BD3, 8–10 GND, 11 NC, 12/13/14 A2/A1/A0, 15–27 A3–A15, 28–30 GND, 31 φ2, 32 R/W, 33–36 BD7–BD4, 37–40 GND. Compared with the board's netlist on 2026-11-10: no difference (pin 11 = `VIN_C1P`, the 5 V wire added on the 600) |

`c1p_memory_map.md` is the C1P memory map (RAM, ROM, video, keyboard, cassette ACIA) transcribed
from a scanned manual page, with the 610 board's `$C0xx` I/O decoding (floppy PIA, ACIA, timer
reset and their mirrors) added from `OSI_610_schematic.pdf`.

The two schematics were in `../../pcb/datasheets/` until 2026-11-08.

## Chip data sheets

| File | Document | Pages | Text | Contents / use |
|---|---|---|---|---|
| `MC6850.pdf` | Motorola MC6850 ACIA data sheet, DS9493R4, © 1985 | 12 | no | The original data sheet: registers, status flags, ÷1/÷16/÷64, timing |
| `ds6850.pdf` | Altera *a6850 Asynchronous Communications Interface Adapter* MegaCore function data sheet, ver. 1, September 1996 | 15 | yes | An FPGA implementation of the MC6850; its "Variations & Clarifications" section lists where it differs from the original — useful when writing `acia6850` |
| `MC6820.pdf` | *Peripheral Interface Adapter (PIA) — MC6820*, write-up by Michael Holley (2003, from `Hardware_PIA.doc`) | 14 | yes | Registers, CRA/CRB bits, CA/CB modes; not the Motorola data sheet |
| `mcs6500_family_hardware_manual.pdf` | MOS Technology, *MCS6500 Microcomputer Family Hardware Manual*, publication 6500-10A, second edition, January 1976 | 181 | no | 6502 bus timing (φ1/φ2, address and data setup/hold), the basis for the `T_DD` and write-latch timing |

## OS-65D

| File | Document | Pages | Text | Contents / use |
|---|---|---|---|---|
| `OS-65D_V3.0_usermanual.pdf` | Ohio Scientific, *OS-65D V3.0 User's Manual*, © 1978 | 78 | yes | Using the DOS; floppy disk formats, mini-floppy and full-size directories |
| `OS65D Tutorial and Ref Manual.pdf` | Isotron Inc., *65D Tutorial and Reference Manual — A Step by Step Introduction to the Ohio Scientific OS-65D Operating System* | 273 | no | Tutorial and reference for OS-65D users |
| `OS65D_Dissasembly_Manual.pdf` | Software Consultants (Memphis, TN), *OS-65D Version 3.2 Disassembly Manual* | 68 | yes | Commented disassembly of OS-65D V3.2, including the disk routines (step rate, PIA/ACIA set-up) |
| `DiskDriverRoutines.txt` | *Disk Driver Routines for OSI's Disk Basic in RAM*, commented by Chris McIntosh, May 1980 | — | text | PIA (`$C000–$C003`) and ACIA (`$C010/$C011`) programming as OSI uses it: port bits, control words `$03` (master reset) and `$58` (8 bits, even parity, 1 stop bit, interrupts off), the status bits read; commented driver from `$2663` (track 0 seek, step, track and sector I/O) |

## Missing

- Source URLs and download dates of the files above (not recorded yet).
- The Motorola MC6820 (or MC6821) data sheet itself; `MC6820.pdf` is a secondary description.
- Drive documentation: Shugart SA400 OEM manual (5.25″), SA800/SA801 if 8″ is considered.
- A commented listing of the C1P monitor ROM's disk bootstrap. The ROM image is in PCjs
  (`system.hex`, see below); its debugger or any 6502 disassembler can produce the listing.

## Emulators (reference code, not copied into the repository)

### PCjs C1Pjs (JavaScript, in the browser)

- Repository: <https://github.com/jeffpar/pcjs> (© 2012–2026 Jeff Parsons, MIT license).
- Runs online at <https://www.pcjs.org/machines/osi/c1p/>; the variant with debugger,
  <https://www.pcjs.org/machines/osi/c1p/debugger/>, also disassembles memory, so it can list the
  ROMs (BREAK, then D boots a mounted OS-65D disk image).
- Disk controller: [`machines/osi/c1p/modules/v2/disk.js`](https://github.com/jeffpar/pcjs/blob/master/machines/osi/c1p/modules/v2/disk.js).
- ROM images: [`machines/osi/c1p/rom/`](https://github.com/jeffpar/pcjs/tree/master/machines/osi/c1p/rom)
  (`.hex` = whitespace-separated hex bytes, `.json5` = the same as an annotated array).
  [`modules/v2/rom.js`](https://github.com/jeffpar/pcjs/blob/master/machines/osi/c1p/modules/v2/rom.js)
  holds no ROM data; it loads the files that the machine configuration (`c1p8k.json`) names.
  - `system.hex` — the 2 KB SYNMON monitor ROM at `$F800–$FFFF`, byte-identical to
    `synmon.rom` from the local syn600_images collection (see "ROM images (local)" below): C2
    blocks in the lower half, the C1P monitor in `$FC00–$FFFF`.
  - `basic.hex` — the 8 KB Microsoft BASIC-in-ROM; `basic-gcpatch.hex` the same with the 2001
    garbage-collection fix (from osiweb.org's "Fixed BASIC3 ROM"), which the C1P8K machine uses.
- What it models (read on 2026-10-27):
  - PIA at `$C000–$C003` (decoded `$C000–$C00F`), ACIA at `$C010/$C011` (decoded `$C010–$C01F`).
  - Port bit definitions with names, including PA3 = sector hole detect and PB6 = low current
    select.
  - Byte level: each read of the ACIA data register returns the next track byte and sets RDRF.
    The index pulse is a counter driven by reads of port A, not by time.
  - 5.25″, 40 tracks, single-sided, one drive created; writes are not modeled and the disk is
    reported write-protected.
  - Disk images as JSON (heads → tracks → sectors); the comments describe the OS-65D track 0 and
    track/sector layouts.

### W_osi (Windows, C++)

- Source: `~/Dokumente/Vintage Computer/Ohio Scientific Challenger 1P/W_osi_2026/W_osi_20ek_2026`
  (outside the repository), downloaded from
  <http://vintagecomputers.square7.ch/Sapo/Download/W_osi_2026.zip>. *Ohio Scientific Superboard II
  Emulator* V2.0d (`Osi.txt`, file version 2.0.3.0), documentation at
  <http://vintagecomputers.bplaced.net/Emulator.html>. No license stated for the emulator source.
- Disk emulation:
  - `6502.H`: PIA port bit definitions at the top; `ACIA2READ` / `ACIA2WRITE` handle
    `$C000–$C0FF` (PIA below `$C010`, ACIA from `$C010`).
  - `Fileio.h`: track buffer handling — `Get_Track`, `Update_Track` (write-back),
    `Expand_Track`.
  - `HFE.h`: HFE image layout tables.
- Up to four drives (A, B, A2, B2), 35/40- and 80-track images (`.img`, `.65d`), writes
  supported; also YE-OSI DOS and HexDOS.
- Disk images for testing in `Output/MingW/IMG/`: OS-65D V3.0, V3.2, V3.3 tutorial, empty
  disks, YE-OSI DOS, HexDOS (`copyright.txt` there covers HexDOS).

## ROM images (local, outside the repository)

`~/Dokumente/Vintage Computer/Ohio Scientific Challenger 1P/ROMS/syn600_images`: the SYNMON
monitor ROM as 256-byte blocks, named `<machine>_<function>_<address>`, plus `makeroms.sh` /
`makeroms.bat`, which concatenate them into 2 KB images (block files from 2002, the `.rom` images
from 2018).

`synmon.rom` (MD5 `4f70e06b42da873a27ca6e632c82daeb`) is the SYN600 ROM as used in the C1P
(the reset vector in its top block points to the C1P `D/C/W/M ?` code) and the one PCjs uses:

| Address | Block | Contents |
|---|---|---|
| `$F800` | `c2_hdm_FF00` | C2 `H/D/M?` reset block (built for `$FF00`) |
| `$F900` | `c2_key_FD00` | C2 keyboard |
| `$FA00` | `c2_65v_FE00` | C2 65V monitor |
| `$FB00` | `c2_cwm_FF00` | C2 `C/W/M ?` reset block |
| `$FC00` | `c1_disk_FC00` | C1P disk bootstrap |
| `$FD00` | `c1_key_FD00` | C1P keyboard |
| `$FE00` | `c1_65v_FE00` | C1P 65V monitor |
| `$FF00` | `c1_dcwm_FF00` | C1P `D/C/W/M ?` reset block; vectors NMI `$0130`, RESET `$FF00`, IRQ `$01C0` |

The C1P disk bootstrap at `$FC00`: `$FC00` = boot (`JSR $FC0C`, then `JMP ($00FD)` to the loaded
code), `$FC06` = the same returning to the 65V monitor at `$FE00`, `$FC0C` = the loader. The
loader sets up the PIA, steps to track 0 (PA1), loads the head, waits for an index pulse (PA7 low,
then high), resets the ACIA (`$03`) and sets 8E1 ÷1 (`$58`), reads the load address and page
count from the track and loads that many pages. Commented listing with the requirements it puts
on the emulator: `c1p_disk_bootstrap.md`. The C2 reset block at `$F800` contains the same
loader for the C2's 505 board.

`c2_cwmhigh.rom` and `c2_hdmhigh.rom` are C2 monitors (the two prompts in swapped halves);
`c1.rom` is built from `c1_disk_FC00` with the C2 key/65V/`H/D/M?` blocks (the `makeroms.sh`
version of that line is commented out) and is not what PCjs uses.

## Online

- <https://osiweb.org/> — OSI archive: manuals, schematics, software, disk images, forum.
- <https://osi.marks-lab.com/> — Mark's Lab: OSI documentation, software and replacement boards.
