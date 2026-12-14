# PCB Design & KiCad 9 Setup

The hardware design lives in `pcb/` and was created with **KiCad 9** (verified with `kicad-cli` 9.0.8). It is a 4-layer, 80 × 90 mm board with single-sided SMD assembly (top side only) and a small set of through-hole connectors and test loops soldered by hand.

---

## 1. Hardware Summary

- **FPGA:** Efinix Trion `T20Q100F3C4` (`U1`, QFP-100, internal 2 MB SPI flash)
- **USB Interface:** FTDI `FT4232H` (`U7`) + `93LC56BT` EEPROM (`U8`) + `USBLC6-2` ESD (`U13`) on micro-USB (`J2`)
- **Level Translation:** Two Nexperia `74ALVC164245DGG-QJ` 16-bit translators (`U6` address bus, `U11` data/control bus) + three `NX3008NBK` open-drain drivers (`Q1`–`Q3`) for `C1P_DD_N`, `C1P_NMI_N`, `C1P_IRQ_N`
- **Power & Sequencing:** Dual `LM2832Z` buck converters (`U2` 1.2 V `VCC`, `U3` 3.3 V `VCCIO`), `TPS3808` sequencing delay (`U12`, `VCC` before `VCCIO` by ~2.4 ms), open-drain `TPS37042A3OF` dual voltage supervisor (`U9`), OR-ing Schottky diodes (`D7`/`D8`) between C1P `J1.11` (with `F1` PTC fuse) and bench supply header `J4`
- **Clock:** `SiT1602` 12 MHz MEMS oscillator (`U10`) feeding both the FPGA PLL (`T_CLK12M`) and the FT4232H
- **Storage & I/O:** Hirose `DM3AT-SF-PEJM5` microSD socket (`J3`) with `USBLC6-4` ESD (`U14`), 40-pin wire-wrap expansion socket (`J1`), debug header (`J5`), user/reset buttons (`SW2`/`SW1`), status LEDs (`D3`–`D6`), and test points (`TP1`–`TP16`)

> [!CAUTION]
> **Do not substitute these two parts during assembly:**
> 1. **`U6`, `U11` (`74ALVC164245DGG-QJ`, Nexperia):** Must be the Nexperia part with `Ioff` partial-power-down isolation. Do **not** substitute TI's `SN74ALVC164245`, which lacks power-off isolation when the C1P is powered off while the board is bench-powered (or vice versa).
> 2. **`U9` (`TPS37042A3OF`):** Must be the **open-drain** (`O`) variant so pressing `SW1` (`CRST`) safely pulls `RESET` low without shorting a push-pull output.

---

## 2. Opening the Project in KiCad 9

1. Install **KiCad 9** (tested with 9.0.8).
2. Open `pcb/c1p_floppy.kicad_pro`.

### Project-Local Libraries

All non-stock symbols and footprints are bundled in the repository and referenced via `${KIPRJMOD}` so the project opens cleanly without external library setup:

- **Symbols (`pcb/sym-lib-table`):** `pcb/Efinix.kicad_sym` contains `T20Q100F3C4`, `LM2832Z`, `74ALVC164245`, `93LC56BT`, `TPS37042A3OFDDFRQ1`, and `SiT1602`.
- **Footprints (`pcb/fp-lib-table`):** `pcb/c1p_floppy.pretty/` contains:
  - `DIP-40_W15.24mm_MillMax_126` (`J1` wire-wrap socket)
  - `D_SOD-123FL_onsemi` (`D1`, `D2`, `D7`, `D8`)
  - `USB_Micro-B_Molex-105017-0001` (`J2`)
  - `ToolingHole_JLCPCB_1.152mm` (`H1`, `H2` SMT tooling holes)
- All other symbols and footprints come from KiCad 9's standard libraries.
- *(Note: `pcb/fp-lib-table` contains a legacy unused `footprints` entry pointing to a Windows path; it is harmless and does not affect any footprint on the board.)*

### Stackup & Design Rules

- **Layer stackup:** 4 layers — `F.Cu` (signals/components), `In1.Cu` (solid `GND` plane), `In2.Cu` (split power planes: `VCCIO`, `+5V`, `VIN`, `VCC` island), `B.Cu` (signals). Designed for JLCPCB **`JLC04161H-7628`** (1.6 mm, 1 oz outer, 0.5 oz inner, 90 Ω USB differential pair).
- **Custom DRC rules:** `pcb/c1p_floppy.kicad_dru` enforces PTH-pad-to-track clearances around `J1` and manufacturing constraints.

---

## 3. Running ERC & DRC Checks

You can run Electrical Rules Check and Design Rules Check either in the KiCad GUI or from the command line inside `pcb/`:

```bash
cd pcb
kicad-cli sch erc --severity-error --exit-code-violations -o /tmp/erc.rpt c1p_floppy.kicad_sch
kicad-cli pcb drc --severity-error -o /tmp/drc.rpt c1p_floppy.kicad_pcb
```

Expected results on an unmodified checkout:
- **ERC:** 0 errors, 0 active warnings. Six intentional `pin_to_pin` warnings on `U11` unused bidirectional inputs (`2B2`–`2B7` tied to `GND`) are stored as documented exclusions in `pcb/c1p_floppy.kicad_pro`.
- **DRC:** 0 errors, 0 warnings, 0 unconnected items.

---

## 4. Generating Manufacturing Outputs (Gerbers, BOM, CPL)

The project uses the KiCad **Fabrication Toolkit** plugin (available in KiCad's **Plugin and Content Manager**). Its configuration is stored in `pcb/fabrication-toolkit-options.json`.

1. Open `pcb/c1p_floppy.kicad_pcb` in Pcbnew and verify DRC is clean.
2. Click the **Fabrication Toolkit** toolbar button.
3. The plugin writes the fabrication package into `pcb/production/` (git-ignored):
   - `C1P_Floppy_Disk_Emulator_and_RAM_Extension_<rev>.zip` — Gerbers and drill files
   - `bom.csv` — SMD assembly Bill of Materials (with LCSC part numbers)
   - `positions.csv` — SMD Component Placement List (CPL)

### Ordering from JLCPCB

For the exact JLCPCB PCB quote settings, PCBA upload steps, pre-ordered / private-stock parts (`U1`, `U6`/`U11`), and placement preview checks (notably verifying `U10` SiT1602 pin-1 orientation), follow:

- **[pcb/JLCPCB_ORDER.md](../pcb/JLCPCB_ORDER.md)**

---

## 5. Hand-Soldered Through-Hole Parts

Parts excluded from the SMD PCBA BOM (`J1`, `J4`, `J5`, `TP1`–`TP9`) must be sourced separately and soldered by hand. Generate their exact CSV parts list (quantities, references, manufacturer, MPN, footprint) with:

```bash
cd pcb
./hand_soldered_parts.py
# or write to a file:
./hand_soldered_parts.py -o /tmp/hand_soldered.csv
```

The expansion bus socket **`J1`** is a **Preci-Dip `123-83-640-41-001101`** 40-pin wire-wrap DIP socket whose 0.635 mm square posts plug directly into the OSI 600's `J1` socket while giving ~5.1 mm clearance above neighboring ICs.

---

## 6. Component Datasheets

Component datasheets referenced by the schematic symbols are catalogued in [pcb/datasheets/README.md](../pcb/datasheets/README.md) (proprietary Efinix PDFs are excluded from the public repository and can be downloaded directly from Efinix).
