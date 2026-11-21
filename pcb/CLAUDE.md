# CLAUDE.md — pcb/

KiCad 9 project of the c1p_floppy board (schematic + 4-layer PCB). Repository-wide context
(layout, git, `TODO.md`) is in `../CLAUDE.md`. Run the commands below from this directory.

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

`./hand_soldered_parts.py` prints the hand-soldered parts as CSV (`-o file.csv` writes a file): the
symbols with "Exclude from bill of materials" set that have an MPN (J1, J4, J5, TP1–TP9), which
Fabrication Toolkit leaves out of `production/bom.csv`.

`--format json` on `erc`/`drc` gives machine-readable reports, which are far easier to diff or
filter than the default text report. `--format kicadxml` on `export netlist` is the easiest way to
check connectivity per ref/pin. `-o -` does **not** mean stdout: it writes a file named `-`.

Put generated reports and exports in the scratchpad directory, not in the project — nothing
generated is gitignored except `fp-info-cache`, `Efinix.bak` and `c1p_floppy-backups/` here,
plus KiCad's per-user view state `c1p_floppy.kicad_prl` (`*.kicad_prl`, untracked since 2026-10-22),
the autosave copies and lock files KiCad writes while a document is open (`_autosave-*`,
`~*.lck`, since 2026-10-23) and `production/`, the output folder of the Fabrication Toolkit
plugin (since 2026-10-25; its settings file `fabrication-toolkit-options.json` is tracked).

## Design architecture

### Three signal domains, enforced by net naming

The whole board is a level-translation bridge, and the net prefix tells you which side a signal
is on. This is the single most important convention here:

- **`C1P_*`** — 5 V signals on the Challenger 1P host bus side (`C1P_A0..A15`, `C1P_D0..D7`,
  `C1P_PHI2`, `C1P_RW`, `C1P_IRQ_N`, `C1P_NMI_N`, `C1P_DD_N`).
- **`T_*`** — the same signals on the 3.3 V FPGA (Trion) side (`T_A*`, `T_D*`, `T_PHI2`, `T_RW`),
  the FPGA's bus controls (`T_DD`, `T_OE_N`, `T_IRQ`, `T_NMI`) and FPGA-only peripherals
  (`T_SD_*`, `T_RV_JTAG_*`, `T_USER_LED_*`, `T_CLK12M`, `T_DBG1`–`T_DBG4`).
- Bare names — power (`VIN_C1P`, `VIN_BENCH`, `VIN`, `+5V`, `VCC`, `VCCIO`, `VCCIO_EN`, `VBUS`,
  `VCORE`, `VPLL`, `VPHY`, `GND`), FPGA configuration/JTAG (`CDONE`, `NSTATUS`, `CSI`, `SS_N`,
  `TCK`/`TMS`/`TDI`/`TDO`, `CBUS*`, `CBSEL*`, `TESTN`, `RESET`) and the FT4232H (`FT_RESET_N`,
  `RXD`, `TXD`, `USB_D+`/`USB_D-`). `VIN_C1P` is the C1P's 5 V on J1 pin 11 but has no `C1P_` prefix on purpose: it
  belongs to the `Power` class. The 600 has no standard 5 V connection on J1: pin 11 needs a
  hand-soldered wire from the 5 V rail (see `../TODO.md`, "600 mod").

The translators between the two domains are two **74ALVC164245** (16-bit, B side = 5 V
`C1P_*`, A side = 3.3 V `T_*`). Each channel `nBk ↔ nAk` carries `C1P_X` / `T_X` with the
same X. The channel order follows the J1 pin order and the planned placement (see `../TODO.md`,
"PCB layout: J1 fan-out"), so don't re-sort it:

- **U6** — address bus, both halves `DIR = OE = GND` (C1P → FPGA only).
- **U11** — half 1 data (`DIR = T_DD`, `OE = T_OE_N`), half 2 `PHI2`/`RW` inputs
  (`DIR = OE = GND`); 2B2–2B7 are unused inputs tied to GND.
- **Q1/Q2/Q3** — open-drain drivers from `T_DD`/`T_NMI`/`T_IRQ` onto `C1P_DD_N`/
  `C1P_NMI_N`/`C1P_IRQ_N`. All MOSFETs (Q1–Q4, Q6, Q7) are NX3008NBK. Q1 since 2026-11-10: the
  600 terminates DD with 220 Ω to +5 V and 390 Ω to GND, so Q1 sinks about 23 mA, and the
  BSS138 used before specifies its on-resistance only from 4.5 V gate drive (NX3008NBK: 2.1 Ω
  at 2.5 V). The others followed on 2026-11-11 to have one transistor type (one JLCPCB
  Extended part instead of two). The symbols keep the `Transistor_FET:BSS138` library symbol.

### Net naming drives the design rules

`c1p_floppy.kicad_pro` assigns net classes by *pattern*, so renaming a net silently changes its
track width:

| Pattern | Net class | Track width |
|---|---|---|
| `/C1P_*` | `C1P` | 0.30 mm |
| `/T_*` | `Default` | 0.20 mm |
| `GND`, `/VCC`, `/VCCIO` | `Plane` | 0.30 mm, vias 0.45 / 0.3 mm |
| `+5V`, `/VIN*` | `Power` | 1.00 mm, vias 0.8 / 0.4 mm |
| `/USB_D*` | `USB` | 0.22 mm, diff pair gap 0.127 mm |

Nets without a matching pattern fall into `Default` (0.20 mm), including the unnamed converter
switch nodes.

`Plane` (since 2026-10-22, split off `Power`) is for the nets that reach their pins through the
In1/In2 planes: short 0.3 mm stubs from a pin to a 0.45 / 0.3 mm via fit at U1/U7's 0.5 mm pitch.
Where a Plane net needs a real run (VCC from L1/C2 to the U1 island, the converter outputs),
pick the 1.0 mm preset while routing. `Power` keeps 1.0 mm for the supply runs +5V and VIN*.

`USB` is the FT4232H's Hi-Speed pair `/USB_D+`/`/USB_D-` (J2 → U13 → U7), 90 Ω differential on
F.Cu/B.Cu over the In1.Cu GND plane with the JLC04161H-7628 stackup (field solver: 89.7 Ω; it
reproduces JLCPCB's calculator at a published data point). Its clearance (0.127 mm) is the pair's
own gap; `c1p_floppy.kicad_dru` keeps other nets' tracks, vias and zones 0.3 mm away (pads are
exempt, or the pair could not enter U7 and J2 between their 0.5/0.65 mm pitch neighbour pins). The `+`/`-` suffixes make KiCad
treat the two nets as a differential pair.

Board constraints: 4 copper layers (`F.Cu`, `In1.Cu` = GND plane, `In2.Cu` = PWR plane, `B.Cu`;
the inner layers carry the user names **`GND.Cu`** / **`PWR.Cu`**, which is what Pcbnew's layer
list shows, while the board file, `kicad-cli --layers` and these docs use `In1.Cu` / `In2.Cu`),
made and SMD-assembled by **JLCPCB**. Stackup JLC04161H-7628 (1.6 mm; 1 oz outer, 0.5 oz inner,
0.21 mm 7628 prepreg to the planes), HASL lead-free, solder mask expansion 0. The Board Setup
constraints come from JLCPCB's 4-layer capabilities page: 0.09 mm track, 0.1 mm clearance,
0.1 mm mask bridge; the copper-to-edge clearance stays at the stricter 1.0 mm. **Capability is
not price:** the capabilities page lists what JLCPCB can make, the quote form what costs extra.
Via holes below 0.3 mm are "high precision" there (for 5 boards €7.13 → €40.96, 2026-10-25), so
the vias are 0.45 / 0.3 mm (JLCPCB's standard "0.3 mm / (0.4 / 0.45 mm)" via; presets 0.45/0.3,
0.6/0.3, 0.8/0.4) with a 0.075 mm minimum via annular ring (Board Setup). Until 2026-10-25 they
were 0.45 / 0.2 mm with a 0.125 mm ring, set up on the wrong assumption that this was the
standard price. Check any new size limit against the quote form, not only the capabilities page. Rules the global constraints cannot express (via to track
0.2 mm, PTH pad to track 0.28 mm, SMD pad to pad 0.15 mm, PTH annular ring 0.15 mm, pad
hole-to-hole 0.45 mm, PTH hole to copper 0.3 mm, NPTH ≥ 0.5 mm) are custom rules in
`c1p_floppy.kicad_dru`, together with one exception: the edge connectors J2 and J3 may have
copper 0.3 mm from the board edge (`A.memberOfFootprint('J2')`; their pads sit 0.5 / ~0.35 mm
from it by design). Board outline: 80 × 90 mm, x 30.48–110.48, y 24.13–114.13 (enlarged from
71.12 × 71.12 mm on 2026-10-22: the parts covered 65 % of the old area).

### Schematic structure

A **single flat sheet** (A2) — there is no sheet hierarchy, so all nets are local labels rather
than global labels (`single_global_label` ERC check is deliberately set to `ignore`, along with
`footprint_filter`, `four_way_junction` and `simulation_model_issue`).

Functional blocks, by designator:

- **U1** — T20Q100F3C4 FPGA (LQFP-100). All I/O banks on `VCCIO` (3.3 V); `VCCA_*` PLL supplies
  stay on `VCC` without a filter.
- **Power path** — `VIN_C1P` (J1 pin 11) → **F1** (750 mA) → `+5V` (also the translators' VCCB)
  → **D7** → `VIN`; bench supply **J4** `VIN_BENCH` → **D8** → `VIN` (diode-OR). USB `VBUS` does
  **not** power the board: it only senses (R44/R45 → `FT_RESET_N`) so the FT4232H stays in reset
  without a host.
- **U2, U3** — LM2832Z buck converters from `VIN`: U2 → `VCC` (1.2 V core), U3 → `VCCIO` (3.3 V).
  **U12** (TPS3808) holds U3's enable (`VCCIO_EN`) until `VCC` is up, so VCC comes before VCCIO.
- **U9** — TPS37042A open-drain supervisor on `VCC`/`VCCIO`, drives `RESET` (CRESET_N) together
  with **SW1** (`CRST`) and the FT4232H (BDBUS5 via R42). It must stay an open-drain variant.
- **U7** — FT4232H (LQFP-64): USB to JTAG + UART, giving both FPGA configuration and the RISC-V
  debug path (`T_RV_JTAG_*`); both JTAG links are intentional. **U8** (93LC56BT) is its
  configuration EEPROM. **U13** (USBLC6-2) is the ESD protection on J2's data lines.
  **U15** (SN74LVC1G125) passes the soft TAP's TDO to ADBUS2 only when ADBUS5 enables it
  (`FT_RV_JTAG_OE_N`, R62 pull-up): in UART mode, the FT4232H's state after reset, ADBUS2 is
  the RTS# output.
- **U10** — SiT1602 12 MHz MEMS oscillator (`T_CLK12M`, 3.2 × 2.5 mm leadless; until 2026-10-26
  the SOT-23-5 SiT2001B, which JLCPCB did not stock), the FPGA PLL reference and the FT4232H clock.
  C66 is its 100 nF.
- **U6, U11, Q1–Q3** — bus translators and open-drain drivers (see above).
- **J1** — C1P expansion bus: Preci-Dip 123-83-640-41-001101 wire-wrap DIP-40 socket (since
  2026-10-30; before, the Mill-Max 126-43-640-41-002000 at more than $20, then two Samtec
  ESQ-120-14-T-S strips). Its 0.635 mm square posts plug into J1 on the OSI 600 from below (a
  stamped socket for flat IC leads), so the board clears the 600's chips by about 5.1 mm; the
  receptacles on top are probe points for round leads 0.40–0.56 mm, not Dupont pins. Pin
  numbers are those of the 600's J1; 5 V on pin 11 is a wire added on the 600. The footprint is
  still `DIP-40_W15.24mm_MillMax_126` (same holes; see `../TODO.md`, "J1").
- **J2** micro-USB (data + `VBUS` sense only), **J3** microSD with card detect (ESD: **U14**,
  USBLC6-4), **J4** 2-pin bench supply header, **J5** 1×5 FPGA debug header (`T_DBG1`–`T_DBG4`
  from the spare U1 pins 80, 79, 78, 77 through 33 Ω R56–R59, pin 5 GND; U1 pin 51 is unused, R55 is
  gone).
- **D3** CDONE (yellow, driven by Q4), **D4** NSTATUS error (red), **D5/D6** user LEDs (yellow,
  driven by Q6/Q7: NX3008NBK with 4.7K gate pull-downs R60/R61, active high); **SW2** user button.
- **TP1–TP16** test points for supplies and signals not reachable through J1: TP1–TP9
  Keystone 5002 loops, TP10–TP16 SMD pads.

### Symbol and footprint libraries

- `Efinix.kicad_sym` is a **project-local** symbol library (`${KIPRJMOD}`) holding the parts KiCad
  does not ship: `T20Q100F3C4`, `LM2832Z`, `74ALVC164245`, `93LC56BT`, `TPS37042A3OFDDFRQ1`,
  `SiT1602` (plus the no longer used `SiT2001B`, `MMUN2211LT1G`, `74LVCH8T245`, `74LVCH2T45`). New non-stock
  parts belong here. The schematic embeds a copy of each symbol; when you edit the library, keep
  the embedded copy identical, or ERC adds a `lib_symbol_mismatch` warning.
- `c1p_floppy.pretty` is a **project-local** footprint library (`fp-lib-table` entry
  `c1p_floppy`) for footprints KiCad does not ship: `DIP-40_W15.24mm_MillMax_126` (J1, made for
  the Mill-Max socket and kept for the Preci-Dip one, 1.1 mm holes, 2.2 × 1.5 mm oval pads so a 0.3 mm track fits between two pins under the 0.28 mm
  PTH-pad-to-track rule) and `D_SOD-123FL_onsemi` (D1/D2/D7/D8, onsemi's recommended 1.34 × 1.80 mm land at
  2.86 mm instead of KiCad's 1.1 × 1.1 mm `D_SOD-123F` pads) and `USB_Micro-B_Molex-105017-0001`
  (J2, a copy of the stock footprint whose two board-edge silkscreen marks are shortened to end
  0.15 mm inside the edge; the stock ones crossed it and gave 2 DRC warnings) and
  `ToolingHole_JLCPCB_1.152mm` (H1/H2, JLCPCB's SMT tooling hole: NPTH 1.152 mm, mask expansion
  0.148 mm, pad clearance 0.5 mm so the inner planes stay clear; board-only, excluded from BOM and
  position files, so no schematic symbol). Editing a footprint
  only on the board gives a `lib_footprint_mismatch` warning, so such changes go into a project
  copy. All other footprints come from stock KiCad libraries. The `footprints` entry in
  `fp-lib-table` points at a Windows path (`E:/Users/stm/...`) that does not resolve on Linux — it is unused
  dead configuration, not a missing dependency. Don't try to "fix" it by inventing a path.

## Current state of the design

- **Schematic:** reviewed and complete. Every symbol has a footprint. ERC is clean (0 errors,
  0 warnings) except for 6 **excluded** warnings, stored with a comment in `.kicad_pro`
  `erc.erc_exclusions`: `pin_to_pin` U11 2B2–2B7 (unused bidirectional inputs tied to GND,
  whose net contains J2's GND pin, typed power output in KiCad's USB_B_Micro symbol). In
  `kicad-cli sch erc --format json` they appear with `"excluded": true`; any non-excluded entry
  is new. An exclusion key is `type|x|y|uuid1|uuid2|sheet|sheet|sheet` (position of the first
  item in 100 nm units, the two pin UUIDs, three times the root sheet path
  `/8705d667-ba14-4cda-b869-479c63c278fe`), so moving U11 or J2 in the schematic makes the
  keys stale and the warnings reappear; exclude them again in Eeschema's ERC dialog. Since 2026-10-22 U9's RESET1/RESET2 are typed
  `open_collector` (they are open-drain), and the embedded BSS138 and USB_B_Micro copies match
  KiCad 9's library (BSS138 is now derived from `Q_NMOS_GSD`; refreshing a derived symbol means
  embedding the parent's drawing and pins with the derived symbol's fields).
- **Ignored ERC checks** (`.kicad_pro`), all still valid as of 2026-10-22: `four_way_junction`
  (7 intended four-wire junctions, all with junction dots), `footprint_filter` (F1's generic
  1206 fuse footprint and J1's Mill-Max footprint don't match their symbols' filters on
  purpose; KiCad reports these as `footprint_link_issues` when the check is enabled),
  `single_global_label` and `simulation_model_issue` (no findings). The pin conflict matrix is
  KiCad's default.
- **PCB: placed and fully routed** (2026-10-25). DRC: 0 violations (no errors, no warnings),
  0 unconnected items, schematic parity clean. Clearances go down to the 0.15 mm net-class minimum at U1's 0.5 mm-pitch pins. Every
  routing step is recorded in `../TODO.md` (sections "PCB layout: …") with its coordinates and the
  reason for the chosen path; read the relevant item before moving a part or track there. FPGA
  pins were swapped for routing (Swaps 1–6, same file). What remains before ordering is the
  finishing list in `../TODO.md` (fabrication outputs, JLCPCB placement preview). Teardrops are
  on the board; the final review of 2026-11-10 found ERC, DRC and parity clean.
  **Teardrops (`60b9669`):** on all vias and the round/oval THT pads, not on SMD pads, the
  rectangular J4.1/J5.1 or J2's shell. Every J1 signal pin has one (since 2026-11-11); the GND
  pins 8–10, 28–30, 37–40 have none because no track enters them (they reach GND through the
  In1.Cu plane, and KiCad builds a teardrop only where a track enters a pad). `60b9669` had left
  pins 22, 24–27, 32, 35, 36 without, because their teardrops came 0.151–0.247 mm from the
  tracks passing between the pins, below the 0.28 mm PTH-pad-to-track clearance
  (`c1p_floppy.kicad_dru`). That rule is not what applies: DRC checks a teardrop as a zone,
  against the 0.15 mm net-class clearance, and a teardrop is etched surface copper like a track
  (JLCPCB minimum 0.1 mm); the 0.28 mm is for the drilled and plated pad. Tightest now: pin 22
  (`C1P_A10`), whose teardrop the zone fill trims to exactly 0.150 mm from `C1P_A6`; pins 24/25
  0.20 mm from `C1P_A4`. For these teardrops the A15, D4, D5 tracks were rerouted to leave their
  pads horizontally, and `C1P_D2` moved.
  **Tracks between J1 pins (2026-11-11):** the router had laid the horizontal runs through the
  right column at exactly the 0.28 mm minimum to one pad. A script moved the 14 horizontal
  segments that pass between two right-column pins (A0–A3, A5–A7, D0–D3, DD_N, IRQ_N, NMI_N) to
  the midpoint between the pins (0.370 mm to both pads), sliding the joints along their 45°
  diagonals. Pins 27–40 now have ≥ 0.370 mm. Pins 21–26 stay at 0.280–0.284 mm: there the
  diagonals of A5–A7 and A3 pass the pad corners and A8 runs below pin 21; A4/A12/A13 between
  pins 24/25 end on U6 pads and were not moved. Pcbnew does not rebuild
  teardrops after a scripted track edit: a teardrop whose track changed is rebuilt by opening
  that pad's Pad Properties and clicking OK (here J1 pins 1, 2, 3, 5, 12, 17, 18, 19). To route
  centred between J1 pins by hand, put the grid origin on a J1 pin and use a 1.27 mm grid; the
  board's grid origin is (82.425, 80.25), saved in the board file, so restore it afterwards.
  Pcbnew's Pad Properties dialog writes its values into the board's default pad on OK, so
  editing a pad there changes `defaults.pads` (drill/width/height) in `.kicad_pro`
  (2026-11-11: J1's 1.1 / 2.2 × 1.5 mm). It only seeds pads placed by hand; leave it.
  Placement basis: footprints imported with "Update PCB from Schematic" (`c0e61d2`), scripted
  initial placement (2026-10-22), then adjusted per routing step. Fixed positions follow `../TODO.md`
  ("PCB layout: J1 fan-out", J2/J3 at the bottom edge, top edge toward the 600's keyboard); the
  other parts sit next to the pins they serve. On the 80 × 90 mm outline: U7 at (86.175, 84) turned 90° (pins
  1–16 face down, USB pins 7/8 straight above U13 and J2; x 85.0–86.35 stays free for the pair),
  converters U2/U3 at y 100 bottom left (input cap, catch diode and inductor in one row above each
  IC, output cap above the inductor) with J4 in the corner, J2 (86, 111.442) and J3 (101.2, 105.48) at the
  bottom edge, SW1/SW2 at the right edge, J5 at the top right (100, 27.6) next to R56–R59. All parts are on F.Cu (one-sided assembly). Reference
  designators are 1.0 mm / 0.15 mm (JLCPCB minimum); where none fits, the silkscreen reference is
  hidden and only the F.Fab one remains. The board text `C1P 610 Emulator Rev ${REVISION}` (bottom
  edge) takes the revision from the board's title block; the schematic has its own title block,
  so a new revision is set in both (File → Page Settings in Pcbnew and Eeschema). Function
  labels on the silkscreen are board texts: `+` at J4, `GND` at J5 pin 5, `USER` at SW2, `CRST`
  at SW1 (2026-11-10). Net names at the test points and LED labels do not fit (see
  `../TODO.md`, "Test points"). No
  `JLCJLCJLCJLC` placeholder: JLCPCB now adds no order-number mark by default and would print it
  literally.
- **Planes (zones, 2026-10-22):** In1.Cu = one `GND` zone over the whole board. In2.Cu is split
  by zone priority: `VCCIO` over the whole board (priority 0), `+5V` x 30.48–60.5 / y 24.13–87.5
  (J1, the translators' 5 V pins 7/18, F1/D7; boundary through the middle of U11/U6), `VIN`
  x 30.48–60.5 / y 87.5–114.13 (converters U2/U3, U12, D8/J4, TP3), and a `VCC`
  island under U1's body (x 72.07–82.87, y 44.13–54.93: 1.6 mm inside the body edge, so U1's VCCIO
  pins get their vias in the VCCIO ring under the body edge). All zones: 0.3 mm clearance, 0.25 mm
  minimum width, thermal reliefs 0.5 / 0.5 mm. VCC reaches the island as a 1 mm trunk from L1/C2
  (F.Cu to TP6, then B.Cu); outside the island VCC is tracks (a B.Cu sense branch to R3, U12, U9).
  VCORE, VPHY and VPLL are tracks, not planes. B.Cu signals reference In2.Cu, so a B.Cu run stays
  over one In2 area (boundaries x 60.5, y 87.5 and the VCC island's edge; one documented exception,
  the static `CDONE`). The unfinished placement
  from before the schematic review is in `git show 8d72e21:c1p_floppy.kicad_pcb` (project then
  at the repository root).
- **`../TODO.md`** collects the open checks (PCB placement and routing notes, gateware pin
  assignments, BOM and first power-up checks), grouped by the review finding they came from.
  Add new open items there. `datasheets/` holds the part datasheets the symbols link to (sources in
  `datasheets/README.md`).

## Working with the files

- `.kicad_sch` / `.kicad_pcb` / `.kicad_pro` are s-expression and JSON text files. Schematic fixes
  are normally scripted edits of `.kicad_sch`, run on a scratchpad copy first. Prove them with a
  before/after netlist diff plus an ERC diff, and render the changed area with
  `kicad-cli sch export pdf`. Keep the file's existing line endings (currently LF).
- Scripted wiring pitfalls: a wire end, or a label, lying on another wire's segment connects to that
  wire; a pin lying mid-wire does **not** connect (split the wire there). Check the target spot
  for crossing wires before placing a stub or label.
- For ERC on a scratchpad copy, also copy `.kicad_pro`, `sym-lib-table`, `fp-lib-table` and
  `Efinix.kicad_sym`, and symlink `c1p_floppy.pretty`, or ERC reports a footprint_link_issues entry for J1.
- A `~c1p_floppy.kicad_sch.lck` lock file means Eeschema currently has the schematic open. Do not
  write to the project files while KiCad is running — your changes will be overwritten on save.
  For `.kicad_pro`, KiCad must be closed **entirely** (`pgrep kicad`): the project manager
  rewrites it from memory. Checking out an older commit while KiCad is open makes it write the
  old `.kicad_pro` back later, so a `.kicad_pro` change nobody made is that, not a pending edit.
- Board scripts via KiCad's Python API: `pcbnew.SaveBoard()` also rewrites the `.kicad_pro` next
  to the board. Run them on a scratch copy of the whole project and copy back only the board.
  Refill the zones before saving (`pcbnew.ZONE_FILLER(board).Fill(board.Zones())`). Check every
  board edit with `kicad-cli pcb drc --format json --schematic-parity` (any violation is new;
  `unconnected_items` lists what is still open) and render
  the area (`kicad-cli pcb export pdf --layers F.Cu,B.Cu,F.Courtyard,Edge.Cuts --mode-single`,
  then `pdftoppm`). Before copying back, make sure no Pcbnew has the board open
  (`~c1p_floppy.kicad_pcb.lck`) and the board is unchanged since the copy (`git diff --quiet`);
  the KiCad project manager alone does not touch the board.
  For DRC on a scratch copy, also copy `c1p_floppy.kicad_dru`, or J2/J3 report board-edge errors.
  After a scripted footprint swap or field change, reload the saved board and list every field
  of the part: custom fields (`Manufacturer`, `MPN`, `LCSC`, …) belong hidden on F.Fab at
  1.0 / 0.15 mm. An empty field left visible on F.SilkS passes DRC and parity, and the next
  "Update PCB from Schematic" fills it in on the silkscreen (U10, 2026-10-26).
- **BOM lines:** Fabrication Toolkit puts parts in one BOM line only if footprint, Value and
  `LCSC` all match (`process.py` of the plugin). Give every part with the same LCSC number the
  same Value. Otherwise JLCPCB's BOM step reports "Multiple lines in the BOM have been matched to
  the same part" and leaves those lines unticked. Put a function name in a visible custom field
  instead (SW1's `Function` = `CRST`).
- `t20_pinout-c1p_floppy.ods` is a working copy of the Efinix T20 pinout table with a bank-colour
  legend. It covers the **FBGA169** package, while this board uses the **Q100** package, so it is
  a bank-planning reference, not an authoritative pin map for this design.

## Antigravity & MCP Tooling Notes

- **Scratchpad location:** Always use `/tmp/c1p_floppy_review` (create with `mkdir -p /tmp/c1p_floppy_review`) for temporary ERC/DRC JSON exports, netlists, PDFs, renders, and scratchpad board copies. Never leave generated test files inside `pcb/`.
- **MCP & Skills usage:** Use the `kicad` MCP server (`pcbnew` tools) and `kicad-happy` analysis scripts for read-only inspection, net tracing, clearance verification, and manufacturing checks. For any write operation on `.kicad_pcb` or `.kicad_sch`, follow the scratchpad copy workflow above and verify no `~*.lck` lock file exists before copying back.
