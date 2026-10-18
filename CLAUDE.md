# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

`c1p_floppy` is a **KiCad 9 hardware design** (schematic + 4-layer PCB) for an expansion board
that plugs into the Ohio Scientific Challenger 1P 6502 bus and bridges it to an **Efinix Trion
T20Q100F3I4 FPGA**. There is no software in this directory — the deliverables are the schematic,
the board, and fabrication outputs.

The FPGA gateware that runs on this board lives in the sibling project `../soc_c1p` (Efinix
Sapphire RISC-V SoC, VHDL + cocotb). Signal names here must stay consistent with the port names
and Interface Designer pin assignments over there.

## Repository context

This directory is **not** the git root. The repo root is `../../` (`fpga/`) and holds several
unrelated FPGA projects:

- `efinix/c1p_floppy` — this board
- `efinix/soc_c1p` — the Trion gateware/SoC for this board
- `efinix/xy2_100`, `efinix/xyloni_test` — other Efinix projects
- `altera/` — Quartus projects (`aufgaben/`, `xy2_100/`)

Commit only files under `efinix/c1p_floppy` unless asked otherwise; `git status` from here shows
churn from every other project in the repo.

## Commands

All verified with `kicad-cli` 9.0.8. **Note:** `kicad-cli` output is localized — on this machine
reports and messages come back in German.

```bash
# Electrical rules check (nonzero exit when violations exist)
kicad-cli sch erc --severity-error --exit-code-violations -o erc.rpt c1p_floppy.kicad_sch

# Design rules check
kicad-cli pcb drc --severity-error -o drc.rpt c1p_floppy.kicad_pcb

# Netlist / BOM / schematic PDF
kicad-cli sch export netlist -o c1p_floppy.net c1p_floppy.kicad_sch
kicad-cli sch export bom     -o bom.csv        c1p_floppy.kicad_sch
kicad-cli sch export pdf     -o c1p_floppy.pdf c1p_floppy.kicad_sch

# Fabrication outputs
kicad-cli pcb export gerbers -o gerbers/ c1p_floppy.kicad_pcb
kicad-cli pcb export drill   -o gerbers/ c1p_floppy.kicad_pcb
kicad-cli pcb render -o board.png c1p_floppy.kicad_pcb
```

`--format json` on `erc`/`drc` gives machine-readable reports, which are far easier to diff or
filter than the default text report.

Put generated reports and exports in the scratchpad directory, not in the project — nothing
generated is gitignored except `fp-info-cache`, `Efinix.bak` and `c1p_floppy-backups/`.

## Design architecture

### Three signal domains, enforced by net naming

The whole board is a level-translation bridge, and the net prefix tells you which side a signal
is on. This is the single most important convention here:

- **`C1P_*`** — 5 V signals on the Challenger 1P host bus side (`C1P_A0..A15`, `C1P_D0..D7`,
  `C1P_PHI2`, `C1P_RW`, `C1P_IRQ_N`, `C1P_NMI_N`, `C1P_DD_N`).
- **`T_*`** — the same signals on the 3.3 V FPGA (Trion) side (`T_A*`, `T_D*`, `T_PHI2`, `T_RW`,
  plus FPGA-only peripherals: `T_SD_*`, `T_RV_JTAG_*`, `T_USER_LED_*`, `T_OE_N`).
- Bare names — power rails (`+5V`, `VCC`, `VCCIO`, `VPLL`, `VPHY`, `GND`) and FPGA
  configuration/JTAG (`CDONE`, `NSTATUS`, `CSI`, `TCK`/`TMS`/`TDI`/`TDO`, `CBUS*`, `CBSEL*`,
  `TESTN`, `RESET`).

The translators between the two domains are **U4** (74LVCH8T245, 8-bit), **U5** (74LVCH2T45,
2-bit) and **U6** (74ALVC164245, 16-bit).

### Net naming drives the design rules

`c1p_floppy.kicad_pro` assigns net classes by *pattern*, so renaming a net silently changes its
track width:

| Pattern | Net class | Track width |
|---|---|---|
| `/C1P_*` | `C1P` | 0.30 mm |
| `/T_*` | `Default` | 0.20 mm |
| `GND`, `+5V`, `/VCC`, `/VCCIO` | `Power` | 1.00 mm |

Board constraints: 4 copper layers (`F.Cu`, `In1.Cu` = GND plane, `In2.Cu` = PWR plane, `B.Cu`),
1.6 mm stackup, 71.1 × 71.1 mm outline, 0.127 mm minimum track/clearance, 1.0 mm copper-to-edge.

### Schematic structure

A **single flat sheet** (A2) — there is no sheet hierarchy, so all nets are local labels rather
than global labels (`single_global_label` ERC check is deliberately set to `ignore`, along with
`footprint_filter`, `four_way_junction` and `simulation_model_issue`).

Functional blocks, by designator:

- **U1** — T20Q100F3I4 FPGA (LQFP-100). Multiple `VCCIO` bank rails (1A/1B/1C, 1D/1E, 3A, 3B/3C,
  3D/3E, 4A, 4B) plus `VCCA_*` PLL supplies.
- **U2, U3** — LM2832Z buck converters generating the FPGA core and I/O rails from +5 V.
- **U9** — TPS37042A voltage supervisor / reset generator; **SW1** is the manual reset (`CRST`).
- **U7** — FT4232H (LQFP-64): USB to JTAG + UART, giving both FPGA configuration and the RISC-V
  debug path (`T_RV_JTAG_*`). **U8** (93LC56BT) is its configuration EEPROM.
- **U10** — SiT2001B 12 MHz MEMS oscillator, the FPGA reference clock.
- **J1** — C1P expansion bus: Mill-Max 126-43-640-41-001000 pluggable wrapost DIP-40 socket. Its
  pins plug into J1 on the OSI 600 from below, its receptacles on top are probe points; pin
  numbers are those of the 600's J1.
- **J2** micro-USB (also the +5 V source), **J3** microSD with card detect, **J4** 2-pin header.
- **D3..D6** user/status LEDs.

### Symbol and footprint libraries

- `Efinix.kicad_sym` is a **project-local** symbol library (`${KIPRJMOD}`) holding the parts KiCad
  does not ship: `T20Q100F3I4`, `LM2832Z`, `74ALVC164245`, `74LVCH8T245`, `74LVCH2T45`,
  `93LC56BT`, `TPS37042A3OFDDFRQ1`, `SiT2001B`, `MMUN2211LT1G`. New non-stock parts belong here.
- `c1p_floppy.pretty` is a **project-local** footprint library (`fp-lib-table` entry
  `c1p_floppy`) for footprints KiCad does not ship: `DIP-40_W15.24mm_MillMax_126` (J1, 1.1 mm
  holes). All other footprints come from stock KiCad libraries. The `footprints` entry in
  `fp-lib-table` points at a Windows path (`E:/Users/stm/...`) that does not resolve on Linux — it is unused
  dead configuration, not a missing dependency. Don't try to "fix" it by inventing a path.

## Current state of the design

As of the last commit (`e802d76 All symbols placed`) the board is **placed but not routed**:
DRC reports ~330 unconnected items. Treat unconnected-item counts as expected, not as regressions.

Two known open issues, both real:

- ERC: `pin_to_pin` error — U9 pins 7 (`RESET2`) and 8 (`RESET1`) are both output type and tied
  together.
- DRC: 16 `copper_edge_clearance` errors (pads of C5, R34, Q4 and J3 closer than 1.0 mm to
  `Edge.Cuts`).

## Working with the files

- `.kicad_sch` / `.kicad_pcb` / `.kicad_pro` are s-expression and JSON text files. Scripted edits
  are possible but KiCad rewrites formatting wholesale on save, so prefer making structural
  changes in the GUI and use the CLI for checking and exporting.
- A `~c1p_floppy.kicad_sch.lck` lock file means Eeschema currently has the schematic open. Do not
  write to the project files while KiCad is running — your changes will be overwritten on save.
- `t20_pinout-c1p_floppy.ods` is a working copy of the Efinix T20 pinout table with a bank-colour
  legend. It covers the **FBGA169** package, while this board uses the **Q100** package, so it is
  a bank-planning reference, not an authoritative pin map for this design.
