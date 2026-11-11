# Ordering the board at JLCPCB

How to generate the production files, upload them to JLCPCB and fill in the quote form for the
PCB and its SMD assembly (PCBA). The settings are the ones recorded in `../TODO.md`
("PCB layout: finishing", "Ordering: JLCPCB stock"); open checks stay there.

JLCPCB changes its form from time to time. Settings marked *(recorded)* were set and checked on
the site (2026-10-25/26, test upload 2026-11-10). The other steps describe the usual flow, so
the labels on the site may differ.

## 1. Generate the production files

1. Open the board in Pcbnew. Run DRC (0 violations, 0 unconnected, parity clean) and check that
   the revision in the title block is the one to order (File → Page Settings; the schematic has
   its own).
2. Run **Fabrication Toolkit** (toolbar button). Its options are stored in
   `fabrication-toolkit-options.json`; leave them as they are.
3. The plugin writes `production/` (not tracked by git):

   | File | Used for |
   |---|---|
   | `C1P_Floppy_Disk_Emulator_and_RAM_Extension_<rev>.zip` | Gerbers and drill files, the PCB upload |
   | `bom.csv` | PCBA: bill of materials (Designator, Footprint, Quantity, Value, LCSC Part #) |
   | `positions.csv` | PCBA: placement file (CPL) |
   | `designators.csv`, `netlist.ipc` | not uploaded |

Rerun the plugin after every board or schematic change. `production/` must be newer than
`c1p_floppy.kicad_pcb`.

## 2. Upload the Gerbers and configure the PCB

1. Go to <https://jlcpcb.com>, sign in, and choose **Order now** / **Instant Quote**.
2. Upload the zip from `production/`. JLCPCB detects 4 layers and 80 × 90 mm and shows a
   preview. Check the outline and that both tooling holes H1/H2 are there.
3. Set the form. **A new Gerber upload resets every field to its default, even on an existing
   quote, so set them again each time.**

   | Field | Setting | |
   |---|---|---|
   | Layers / dimensions | 4, 80 × 90 mm (detected from the zip) | *(recorded)* |
   | PCB quantity | 5 (the minimum) | *(recorded price basis)* |
   | PCB thickness | 1.6 mm | *(recorded)* |
   | Specify stackup | Yes, **JLC04161H-7628** (1 oz outer, 0.5 oz inner) | *(recorded)* |
   | Surface finish | **LeadFree HASL** (the default is HASL with lead) | *(recorded)* |
   | Via covering | **Plugged** ("Tented" is not offered) | *(recorded)* |
   | Min via hole size / diameter | **0.3 mm / (0.4/0.45 mm)**, the default | *(recorded)* |
   | Mark on PCB | **Remove Mark** (preselected; the board has no `JLCJLCJLCJLC` text) | *(recorded)* |
   | Tooling holes | **Added by Customer** (H1/H2) | *(recorded)* |
   | Confirm production file | **Yes** | *(recorded)* |
   | Solder mask / silkscreen colour | not recorded yet; add here after the next quote | |
   | Impedance control | not recorded yet. The USB pair is designed for 90 Ω on this stackup | |

4. Check the price: about **€7.13 for 5 bare boards** (2026-10-25). Much more means a wrong
   setting. The usual cause is the via hole: anything below 0.3 mm is "high precision"
   (€40.96 for the same 5 boards).

## 3. Add the assembly (PCBA)

1. Switch on **PCB Assembly** at the bottom of the same form. The board is assembled on the
   **top side** only.
2. Leave **Tooling holes: Added by Customer** here as well if the assembly section asks again.
3. Enable **Confirm parts placement** if the form offers it. It is needed for U10 (step 5.3).
4. Continue. On the upload page give `production/bom.csv` as the BOM and
   `production/positions.csv` as the CPL file.

## 4. BOM step

JLCPCB matches each BOM line to a part by its LCSC number. Check every line:

- **All lines ticked and matched.** "Multiple lines in the BOM have been matched to the same
  part" means two parts with the same LCSC number have different Values in the schematic; give
  them the same Value and rerun the plugin.
- **Parts that are not in JLCPCB's stock** have to be selected by hand from the private parts
  library (they were bought in advance, see `../TODO.md`, "Ordering: JLCPCB stock"):
  - **U1** T20Q100F3C4, bought through Parts Manager → Global Sourcing Parts (DigiKey).
  - **U6, U11** Nexperia 74ALVC164245DGG-QJ (C703536), pre-order. Do not accept the stocked TI
    SN74ALVC164245 as a substitute: it lacks the power-off protection this board relies on.
- **U10** must be C830041 (SiT1602AI-22-33E-12.000000). Select it again if another part was
  chosen for a preview test.
- **U9** must stay the open-drain variant TPS37042A3**O**F (C5218888).
- **Stock:** recheck the parts that were short before: U2/U3 (C2071347), U9 (C5218888), F1,
  L1/L2 (C42100), U10 (C830041).
- **Not in the BOM, soldered by hand:** J1, J4, J5 and the test points. JLCPCB lists them as
  not placed; that is intended. `./hand_soldered_parts.py` lists them with their part numbers.
- The transistors Q1–Q4, Q6, Q7 are one BOM line (NX3008NBK, C179399), an Extended part; each
  distinct Extended part adds a loading fee.

## 5. Placement preview

Check pin 1 and polarity in the preview before paying. The plugin corrects rotations per
footprint name, but JLCPCB's model orientation depends on the LCSC part, so a part with a new
LCSC number needs a new check.

1. **Corrected with `FT Rotation Offset` = 90:** U7, U13, U14. U7's pin-1 dot must be bottom
   left.
2. **Selected by hand:** U1, U6, U11. The generic LQFP / TSSOP correction can be wrong for them
   (it was for U7).
3. **U10** shows only a placeholder (C830041 has no 3D model), so the preview cannot confirm
   its rotation, and a 180° error puts GND on a VCCIO pad. Write in the order remark:
   *"U10: pin 1 (OE) = top-right pad, at the corner of the L-shaped silkscreen mark; pin 3
   (OUT) bottom-left toward R36. Please confirm the placement."*
4. **Polarity of the rest:** Q1–Q4, Q6, Q7 (all C179399; Q1 was confirmed with this part), the diodes D1, D2, D7, D8, the LEDs D3–D6 (D3, D5,
   D6 are turned 180° on the board), U2, U3, U8, U9, U12, U15, J2 (opening toward the board
   edge, VBUS top left), J3 (slot toward the edge).

A wrong rotation is fixed in the design, not on the site: add or change the `FT Rotation Offset`
field on the symbol, update the board, rerun the plugin and upload the files again.

## 6. Before paying

- The PCB settings of section 2 are still set (they reset with every Gerber upload).
- The price of the bare boards is in the expected range.
- The U10 remark is in the order.
- With "Confirm production file" and "Confirm parts placement" JLCPCB sends files for approval
  after the order; production starts only after you approve them.
