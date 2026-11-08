# c1p_floppy — open checks

Items to verify before ordering parts or laying out the PCB. Findings refer to the schematic review
("c1p_floppy Schematic Review").

## From the H4 fix (converter parts and footprints)

- [x] **L1, L2 — Taiyo Yuden LCXND4040TKL1R5NDG (1.5 µH, replaces obsolete NR4018T1R5N, H6):**
      Isat 3.3 A max (≥ LM2832's 2.4 A min / 3.25 A typ current limit); DCR 37 / 44.4 mΩ typ / max
      (≈ 0.18 W at 2 A worst case). Footprint `Inductor_SMD:L_Taiyo-Yuden_NR-40xx` matches its land
      pattern.
- [x] **L1, L2 — now Sunlord SWPA4030S1R5NT (LCSC C42100)** (2026-10-25): JLCPCB had 0 of the
      LCXND4040 (C5780818). SWPA4030S1R5NT: 1.5 µH ±30 %, Isat 4.84 A, Irms 3.34 A, DCR 26 mΩ,
      shielded, 4.0 × 4.0 × 3.0 mm (JLCPCB part page; Sunlord SWPA series sheet). More margin than
      the LCXND (Isat 3.3 A, DCR 37 mΩ) above the LM2832's 3.25 A typical current limit. Sunlord's
      land pattern for the whole SWPA 40xx family (pads 1.1 × 3.7 mm, 1.9 mm apart; terminals
      0.95 × 3.3 mm, 2.1 mm apart) sits within the board's `NR-40xx` pads (1.2 × 3.7 mm, 1.6 mm
      apart, 4.0 mm outside), so the footprint stays. Alternatives in stock then: SWPA4020S1R5NT
      (C42099, 2.0 mm, Isat 4.45 A, DCR 35 mΩ), SWPA4018S1R5NT (C80662, 1.8 mm, Isat 3.35 A).
      Schematic and board fields changed (Value, Manufacturer, MPN, LCSC, Datasheet = JLCPCB
      part page); netlist, ERC and DRC unchanged.
- [x] **U2, U3 — LM2832ZMY exposed pad** (2026-10-22): TI's current datasheet (ti.com, appendix)
      gives the drawing DGN0008A: exposed pad 1.58–1.88 × 1.7–2.0 mm, nominal 1.73 × 1.85 mm =
      the footprint's EP1.73×1.85; TI's land example (8 × 1.4 × 0.45 mm pads, 4.4 mm row pitch,
      thermal land up to 1.88 × 2.0 mm, 0.2 mm vias) matches the footprint's 1.425 × 0.4 mm pads
      at 4.33 mm. `MSOP-8-1EP_3x3mm_P0.65mm_EP1.73x1.85mm` stays. TI: vias under paste filled,
      plugged or tented.
- [x] **U2, U3 — PCB:** connect the exposed pad (pad 9) to the GND plane with thermal vias.
      Done 2026-10-25: 4 GND vias (0.45 / 0.2 mm, tented both sides) per IC outside the pad, two
      above and two below it at x ± 0.45, y ± 1.4 from the IC's centre, each tied into the pad by a
      0.4 mm neck; 0.82 mm from the nearest pins, clear of the 4 paste openings. Vias inside the
      pad would sit under the paste (an open 0.2 mm hole holds about as much as one opening's
      solder), and filled vias cost extra; the loss is small anyway (≤ ~90 mW per IC at 0.5 A,
      θJA 80 °C/W → ~7 °C), and the data sheet's "4–6 vias" refers to the WSON package. The pad is
      not a GND return (data sheet): pins 3/5/7 still need their own GND vias.
- [ ] **Cosmetic:** the U2/U3 value "LM2832ZMY" ends just below the "SW" pin name; nudge the field in
      Eeschema.

## From the M2 fix (VCC before VCCIO)

- [ ] **First power-up:** scope VCC and VCCIO together. VCCIO should start about 1.4–3.4 ms
      (nominal 2.4 ms = 330 pF / 175 nF·s + 0.5 ms) after VCC
      passes ~0.87 V (U12 release + C50 330 pF delay) and be stable well within the T20's 10 ms
      maximum after VCC (T20 DS Fig. 28). Repeat with the slow C1P 5 V supply, not only the bench
      header.
- [x] **PCB:** place C49 at U12 VDD and C50 at U12 CT; keep the CT trace short, away from the
      converter switch nodes (stray capacitance shifts the delay). Placed 2026-10-25: C49 1.8 mm
      from U12 pin 6, C50 2.5 mm from pin 4, both below the switch nodes' row; route the CT trace
      directly.

## From the M3 fix (T_D0/T_D1 off the internal flash pins)

- [x] **Gateware / Interface Designer:** `T_D0` = GPIOL_72 (pin 89), `T_D1` = GPIOL_73 (pin 87)
      (swapped in Swap 4; until then D0 on 87, D1 on 89).
      Leave GPIOL_12_CDI2 (pin 8) and GPIOL_13_CDI3 (pin 14) unassigned, with their default weak
      pull-up: they are the internal flash's WP_N and HOLD_N (M3).

## From the M4 fix (decoupling)

- [ ] **PCB:** place each 100 nF (0603) at its pin: C52/C51 at U11 VCCB/VCCA, C54/C56 at U6 VCCB pins 7/18,
      C53/C55 for U6 VCCA pins 31/42 (C53 below pin 25, C55 above pin 48, since the T_A lines leave
      U6's right side; for U6/U11 see "PCB layout: J1 fan-out" below), C57–C60 at U7 VCCIO pins 20/31/42/56, C61 at U7 VREGIN pin 50,
      C62–C64 at U7 VCORE pins 12/37/64, C65 at U8 VCC, C66 at U10 VDD (required by the SiT2001B
      datasheet, and by the SiT1602's that replaced it).
- [ ] **PCB:** place C67 (10 µF, `+5V`) between F1 and D7; C68 (10 µF, `/VCCIO`) next to J3 with C14.
- [ ] **Parts:** pick the 10 µF X5R 0805 part (C67, C68; also C11, C15, C16) and check its DC-bias
      curve, especially C67 at 5 V. They moved from 0603 to 0805 for that reason (2026-10-21).

## From the M5 fix (microSD socket and pull-ups)

- [x] **Datasheet:** Hirose drawing EDC-325165-00-00 is `pcb/datasheets/DM3AT-SF-PEJM5.pdf`, linked from J3.
- [x] **Gateware / Interface Designer:** `T_SD_DET` (U1 pin 65) is active low: the detect switch
      (DET_A pin 10 to GND, DET_B pin 9) is open without a card and closed with a card inserted
      (DM3AT drawing, note 2), and R47 pulls it high. So low = card present.
- [x] **PCB:** place R47–R49 (10K, 0603) next to J3: R47 on `T_SD_DET`, R48 on DAT1, R49 on DAT2.
      Done 2026-10-25 (see "J3 corner" under the routing items).
- [x] **Footprint:** `microSD_HC_Hirose_DM3AT-SF-PEJM5` matches the drawing's recommended PCB layout:
      all 14 pads (position and size) and its 5 F.Cu keepouts = the drawing's hatched areas. Only
      difference: the drawing chamfers one corner of the 1.3 × 1.9 mm shell pad (C0.15).
- [ ] **Fab:** Hirose specifies a 0.12 mm stencil for J3; check it against the rest of the board
      when choosing the stencil.

## microSD extender cable (J3 to outside the housing, 2026-10-31)

- [ ] **Parts:** pick the extender. Adafruit 3688 (DigiKey 1528-3688-ND, €6.17 excl. VAT, 315 in
      stock on 2026-10-31): pseudo microSD card, 68 cm flex cable, microSD socket; same type as the
      45 cm Kuuleyn on Amazon (B09KCJNJ81), whose page showed no specs. Alternatives: Adafruit 6070
      (about 18 cm, round panel-mount microSD socket, 30 mm hole; check that its board end fits J3,
      Adafruit's page does not say) and Adafruit 6060 (23 cm, full-size SD socket; Adafruit does not
      explicitly say the plug is microSD).
- [ ] **Firmware:** with an extender the pseudo card stays in J3, so `T_SD_DET` always reads low
      (card present) and a card swap goes undetected. Add a manual remount command, or swap cards
      only with the power off.
- [ ] **Bring-up:** find the SD clock that works with the real cable. Adafruit warns that
      high-speed or noisy setups may fail, and `fpga/floppy_emulator.md` plans 12.5 or 25 MHz after
      init (`clkDivider` 1 or 0). Start low (`clkDivider` 4 = 5 MHz) and raise it only after testing.
- [ ] **Mechanical:** J3 is a push-push socket: check that the pseudo card locks in it. Secure the
      cable near the board, so pulling on it cannot release the card. The ribbon leaves J3 over
      the 600's chips: check that it has room to pass.

## From the M6 fix (USB ESD protection)

- [x] **Datasheet:** ST DS4260 Rev 7 is `pcb/datasheets/USBLC6-2.pdf`, linked from U13.
- [x] **PCB:** place U13 (USBLC6-2SC6, SOT-23-6) right at J2 and route each line through it: J2 → pin 1 → pin 6 → U7 DP, J2 → pin 3 →
      pin 4 → U7 DM (pins 1/6 and 3/4 are bonded inside, DS4260 Fig. 17). Put C69 at U13 pin 5 and
      give U13 pin 2 and C69 their own GND vias into In1.Cu; ST's example shows 10 mm tracks raising
      the clamping voltage from about 31 V to about 319 V. Done 2026-10-24 (`bbb171f`): each line
      runs straight under U13 from pin 3 to 4 and 1 to 6; U13 pin 2 has its GND via at
      (85.675, 104.25) between the split lines. C69 reaches pin 5 over B.Cu (via under U13's body,
      see "Routing, USB").
- [x] **PCB:** C69's GND pad (C69.2, 83.0 / 106.225) still needs its own GND via. Done 2026-10-24
      (`5eb0246`): via at (82.925, 105.5).
- [x] **Datasheet:** ST DocID11068 Rev 7 is `pcb/datasheets/USBLC6-4.pdf`, linked from U14.
- [x] **PCB:** place U14 (USBLC6-4SC6, SOT-23-6) directly at J3 with the shortest possible stubs to
      CLK, CMD, DAT3/CS and DAT0 (each line has a single TVS pin, no flow-through). C70 (100 nF) at
      U14 pin 5 (DS Fig. 7); own GND vias for U14 pin 2 and C70. Done 2026-10-25 ("J3 corner"):
      stubs 0.7–1.6 mm; C70 sits 5 mm from pin 5 in the resistor column east of CS, each pad on
      its own via (no room next to pin 5 between the D0 line and U14).
- [x] **PCB:** place R50–R54 (0603) right at U1 pins 65–71: the `T_SD_*` nets are now the socket side,
      U1's pins reach them through R51–R54 (33 Ω, also source termination for CLK/CMD/CS) and R50
      (1 kΩ, DET). Done 2026-10-25: two staggered columns east of U1's cap column (see "Routing:
      U1's right side and the eastern channel"), 7–10 mm of track from the pins.

## From the L1 fix (CDONE LED driver)

- [ ] **First power-up:** check that CDONE rises to VCCIO (not about 2 V) after configuration and
      that D3 lights only then.

## From the L2 fix (NSTATUS error LED)

- [x] **Gateware / Interface Designer:** leave GPIOL_71_NSTATUS (pin 88) unassigned so its weak
      pull-up keeps D4 off in user mode. If it is ever used as an output, low lights D4 (sinks
      ~1.3 mA through R29).
- [ ] **First power-up:** D4 (red) must stay off during configuration and after CDONE; corrupt the
      bitstream once (e.g. flip a byte in the flash image) and check that D4 lights with CDONE low.

## From the L3 fix (U10 oscillator)

- [ ] **BOM / ordering:** U10 is now `SiT1602AI-22-33E-12.000000` (LCSC C830041; 2026-10-26: 926 in
      stock, $0.81 from 10), a SiTime MEMS oscillator in a 3.2 × 2.5 mm leadless (PQFN) package,
      3.3 V, output enable on pin 1 tied to VCCIO. Its ±25 ppm includes initial tolerance,
      temperature, supply, load and first-year aging (datasheet Rev 1.2), so it meets the FT4232H's
      12 MHz ±30 ppm at OSCI. Never a ±50 ppm part.
      - It replaces the SOT-23-5 `SiT2001BI-S1-33E-12.000000` (C789221, the fix's first choice),
        which JLCPCB only had as a pre-order. On 2026-10-26 no 12 MHz SOT-23-5 SiTime part was in
        stock there (SiT2001B S1/S2/S3, SiT2018, SiT2024: all 0), so there is no drop-in.
      - Not the cheaper YXC OT2EL89CJI-111YLC-12M (C5280582, 16 638 in stock): ±10 ppm at 25 °C plus
        ±20 ppm over temperature plus 3 ppm/year aging does not stay within ±30 ppm.
      - Symbol `Efinix:SiT1602` (1 OE/ST, 2 GND, 3 OUT, 4 VDD), footprint
        `Oscillator:Oscillator_SMD_SiT_PQFN-4Pin_3.2x2.5mm` (= the datasheet's land pattern: 1.4 × 1.2 mm
        pads at 2.2 × 1.9 mm). Not KiCad's stock `Oscillator:SiT8008xx-2x-xxE`: same pins and
        footprint, but its pin names crowd the waveform in a 10 × 10 mm body. C66 is wired to U10's VCCIO rail in the schematic instead of having a
        `VCCIO` label of its own.
- [ ] **First power-up:** 12 MHz at TP16. The leadless U10's solder joints cannot be inspected
      from above, and replacing it needs hot air, not a soldering iron.

## From L4 (PLL supply, no schematic change)

- [ ] **PCB:** VCCA_BR/TR/TL (U1 pins 50, 72, 84) stay on `/VCC` without a filter; the T20 DS
      asks for none (VCCA = VCC window, Table 69; powered with VCC, Fig. 28). Place one of the
      10 nF caps C25, C27, C28 right at each VCCA pin, each with its own via into the In1.Cu GND
      plane.

## From L5 (SW1 on CRESET_N, no schematic change)

- [ ] **BOM:** U9 must stay an open-drain variant (TPS37042A3**O**F, "O" in the ordering code).
      SW1 and the FT4232H (BDBUS5 via R42; BDBUS4 until 2026-10-26) pull `/RESET` low directly;
      a push-pull "L"/"H" variant would be shorted to GND by SW1. AN006 Fig. 34 wants triggers on
      the supervisor's MR pin, which the TPS3704 lacks; tCRESET_N (320 ns, T20 DS) is met by a
      wide margin anyway.

## From L6 (J5/J6 pinout verified, no schematic change)

- [ ] **Gateware (`fpga/`): DD.** Drive `T_DD` (U1 pin 100) as
      `T_DD = T_PHI2 and T_RW and board_selected`, the same equation as the OSI 610 (sheet 5:
      U8/U7 NAND into a 7417 open collector). `T_DD` high turns Q1 on, so `C1P_DD_N` (J1 pin 3)
      goes low and the 600's 8T28 data buffers turn toward the 6502. The same signal sets
      U11 1DIR high, so U11 drives `T_D*` (A) onto `C1P_D*` (B). Keep `T_DD` low outside
      φ2-high reads from this board's range, otherwise the board fights the 600's data
      buffers. Build it combinationally or from a clock fast enough that DD and the data are
      valid well before φ2 falls (6502 data setup ≈ 100 ns at 1 MHz, φ2-high ≈ 500 ns).
      Until the address decode exists, `top.vhd` ties `T_DD` to `'0'`.
- [ ] **Gateware (`fpga/`): translators with the C1P off** (2026-10-25). On the bench (supply on J4,
      C1P off) U6/U11 have VCC(B) = `+5V` = 0 V and VCC(A) = `VCCIO` on: Nexperia's
      suspend mode, which promises no current from the powered to the unpowered side only if
      "The nAn outputs must be set 3-state and the voltage on the A-bus must be smaller than
      Vdiode (typical 0.7 V)" (74ALVC164245-Q100 datasheet, section 1). The FPGA has no `+5V`
      sense, but without the C1P `T_PHI2` does not toggle (U11 half 2 is high-impedance). So:
      keep `T_OE_N` high (U11 disabled), `T_DD` low and the `T_D*` outputs tri-stated until
      `T_PHI2` has been seen toggling, and drop back to that state when it stops; give `T_D*`
      (and `T_A*`, `T_PHI2`, `T_RW`, the A-side inputs from U6/U11) weak pull-downs in the
      Interface Designer so the A-bus stays below 0.7 V while the 5 V side is off. Power-up
      order is fine as built: `+5V` first, `VCCIO` about 2.4 ms after `VCC` (VCC(B) ≥ VCC(A), as
      Nexperia requires). This is also why U6/U11 must stay Nexperia (see "Ordering: JLCPCB
      stock"): TI's SN74ALVC164245 (SCAS416Q) has no Ioff and asks for VCCA first.

## J1 (Preci-Dip 123-83-640-41-001101, plugs into the 600's J1)

- [x] **Part** (2026-10-30): J1 is the one-piece Preci-Dip **123-83-640-41-001101** wire-wrap
      DIP-40 socket (catalog `pcb/datasheets/CATALOG-DILSOCKETS.pdf`, p. 139, Fig. 24), about
      £7 at DigiKey, 110 in stock on 2026-10-28, factory lead time 30 weeks. It replaces the
      Mill-Max 126-43-640-41-002000 (more than $20 each) and, for one day, two Samtec
      ESQ-120-14-T-S 1×20 strips (`pcb/datasheets/Samtec_ESQ.pdf`). Body 50.8 × 17.7 × 2.8 mm,
      sleeve 2.1 mm below the body, then the 0.635 mm square pointed post, L = 12.95 mm from the
      sleeve's end to the tip; tin sleeve and post, 0.75 µm gold clip (plating code 83). The
      600's J1 is a stamped socket for flat IC leads, one curled spring leaf per cavity (photos
      `PXL_20261029_*.jpg`), and the OMS-SBMF 32K RAM board already plugs into it with long
      square tails, so square posts fit. No board change: 15.24 mm rows, the post (diagonal
      0.9 mm) passes the 1.1 mm holes, and the body (−1.23…16.47 × −1.27…49.53 mm) stays inside
      the footprint's courtyard (−1.53…16.77 × −1.59…49.84 mm).
- [ ] **600 mod: 5 V on J1 pin 11.** The 600 has no standard 5 V connection on its J1: on this
      machine a short, thin hand-soldered wire runs from the 5 V rail to pin 11. `VIN_C1P` and
      `+5V` depend on it, and any other 600 needs the same mod. The wire is upstream of F1, so a
      board fault can pull up to F1's 1.5 A trip current through it, and a short in the wire or
      at J1 is limited only by the C1P's supply. Replace it with stranded 0.25 mm² (AWG 24;
      AWG 26 / 0.14 mm² as the minimum, 4–6 mV drop per 10 cm at 0.45 A), soldered to a wide part
      of the 5 V rail near the supply input, kept short and fixed so that it cannot pull on the
      pin.
- [ ] **Dry fit** before soldering: the catalog gives no PCB hole and no sleeve diameter. Scaled
      from the drawing the sleeve is about 1.35 mm and the collar below it about 0.94 mm, so the
      sleeve's end should rest on the board (body top 4.9 mm above it), like the Mill-Max with
      its 0.043" hole and 4.9 mm above-board height. All heights below assume that seat. Check
      it on a delivered socket; if the sleeve enters the holes, the posts reach about 2 mm
      further down and the board sits that much higher.

- [x] **Clearance on the 600** (2026-10-22): there are no obstacles under this board on the 600
      (photos, see "Mechanics: 600 reference photos" below).
- [x] **Pin length** (2026-10-23, Mill-Max; superseded by "Part" above): J1 was the
      2-level 126-43-640-41-002000 (L = 0.543"), not the 1-level -001000 (L = 0.425"). With the
      1-level part only about 1.3 mm were left between the board's underside and the 600's 8 mm
      chips; the 2-level part raises the board by 3 mm. Same body, tip, footprint and pinout.
      The 3-level -003000 (L = 0.661") would add another 3 mm but lengthen the lever on the 40
      pins that alone hold the board.
- [ ] **Mechanics:** J1 sits on top of the board; its square posts pass through it and plug
      into the 600's J1 socket. About 11.35 mm of post sticks out below the board (12.95 mm −
      1.6 mm board). Nothing stops the insertion (the Mill-Max had a shoulder at its 3.2 mm
      tip): with 3.2 mm in the socket the board's underside is about 8.15 mm above the socket
      top, and every millimetre deeper lowers the board by the same amount.
- [ ] **Mechanics: insertion depth** of the 600's J1: push a wire into a cavity until it stops
      and measure. It sets the clearance below (3.2 mm assumed).
- [ ] **Clearance under the board** (photos and measurements of 2026-10-23): the 600's J1 socket
      is 5 mm tall, so the underside sits about 13.15 mm above the 600's PCB (3.2 mm insertion;
      12.3 mm with the Mill-Max); the socketed chips next to J1 are 8 mm tall, leaving **about
      5.1 mm**. The 80 × 90 mm outline lies over the
      two chip columns beside the socket (board x ≈ 63–74 and 86–98, y ≈ 26–74) and over the near
      half of the 74LS138/7404/74LS138/74LS139 row (y ≈ 103.5 to the bottom edge; under the
      converters, U9/D2, J2 and J3). Positions from `OSISuperboard-Components.jpg` (scale from J1's
      pin pitch, about ±2 mm). THT leads there, trimmed after soldering as usual (≤ 1.5 mm with
      the fillet): TP2 (over a 74125), J5 (since 2026-10-25 at the top right, x 100, just
      east of the chip column that ends at x ≈ 98), TP8 (next to a 7475); J2's 0.6 mm shell tabs over a 74LS138 end inside the 1.6 mm
      board. The 6502 and the 8T28 column stay outside the right edge; the 2114 rows start about
      1.5–2 cm beyond the bottom edge.
- [ ] **Clearance: 600 disc capacitors** standing between the chip columns (two under the board
      at x ≈ 68 / 90, y ≈ 50) and one in the 74LS138 row under J3: measure their height. Above
      about 13 mm they touch the board; bend them over.
- [x] **Clearance: USB plug** at J2: with the receptacle mouth about 1.3 mm above the board top,
      a typical 7–8 mm micro-USB overmold ends about 3–3.5 mm above the 74LS138 under J2 (with
      the 1-level J1 it was only 0.2–0.7 mm).
- [ ] **PCB:** J1 uses the project footprint `c1p_floppy:DIP-40_W15.24mm_MillMax_126` (1.1 mm
      holes, 2.2 × 1.5 mm oval pads since 2026-10-22, before 1.8 mm round; Mill-Max wrapost
      mounting hole 0.043"; kept for the Preci-Dip socket, see "Part"). Place it with pin 1 matching
      pin 1 of the 600's J1 when the board is plugged on (top view, no mirroring).
- [ ] **Assembly:** solder the posts from the bottom close to the board only; keep solder off
      the rest of the post, or it no longer fits the 600's socket.
- [ ] **Probing:** the receptacles on top take round leads 0.40–0.56 mm. Plug in round machined
      pins or wire for scope and logic analyzer clips; Dupont jumpers' 0.64 mm square pins are
      too big and would ruin the contacts. Rated for at least 100 cycles.

## Test points (TP1–TP16)

- [ ] **PCB:** place the loops TP1–TP9 (`TestPoint_Keystone_5000-5004_Miniature`) on top
      with room around each loop for scope hooks and grabbers. Put one GND loop (TP1) near the
      converters U2/U3 and the other (TP2) near U1/U10, and the 12 MHz pad TP16 close to TP2.
- [ ] **PCB:** the loops are THT, so their leads stick out below the board. Trim them flush and
      keep them clear of the 600's parts (see the J1 clearance check above).
- [ ] **PCB:** put the SMD pads TP10–TP16 on F.Cu where a probe tip can reach them with the board
      plugged into the 600.
- [ ] **BOM:** loops in the BOM with field `MPN`: all nine are **Keystone 5002** (white, 0.040" /
      1.02 mm hole; DigiKey 36-5002-ND, €0.19 from 25 pieces, 2026-10-30) since 2026-10-30, one
      part to buy; the silkscreen names the nets. DigiKey ships to Germany free from €75,
      otherwise €25. History: until 2026-10-29 five colours (5000 red VIN / +5V, 5001 black GND,
      5002 white signals, 5003 orange VCCIO, 5004 yellow VCC), then all 5000 (red), then
      Multicomp TEST-1(R) while Keystone seemed to cost €25 extra (`Multicomp_TEST-1.pdf`; it
      and Vero 20-313137 also fit the footprint, but Farnell sells to companies only). The
      pads are not in the BOM. Since 2026-10-25 the loops are
      excluded from the BOM and the position files like all hand-soldered parts (see "Ordering:
      hand-soldered parts"); their `MPN` fields stay for buying them.

## Before PCB layout (2026-10-21)

Decisions that set the outline, the placement sides or footprints; settle them before placing parts.

- [x] **Mechanics: connector access** (2026-10-22): keep the old layout's arrangement (`git show
      8d72e21:c1p_floppy.kicad_pcb`, outline 71.2 × 71.2 mm): J1 along the left edge where the
      two 20-pin headers J5/J6 were, J2 (USB) and J3 (microSD) in the lower-right corner, both
      facing the bottom edge (old positions J2 (77.4, 92.49), J3 (92.32, 86.33), rotation 0).
      Everything else may move.
  - J3 (DM3AT-SF-PEJM5) is a **push-push** socket (Hirose drawing EDC-325165-00-00: card lock
    and eject positions), not push-pull as the KiCad footprint description says. Card end from
    the socket's rear: 16.75 mm over-stroke, 17.55 mm locked (≈1.6 mm beyond the 15.95 mm
    body), 21.55 mm ejected (≈5.6 mm beyond). Put the socket front flush with the board edge so
    a fingertip can push the locked card and the ejected card has room.
  - J2 (Molex 105017-0001): the footprint's "PCB Edge" mark puts the socket front 0.75 mm
    beyond Edge.Cuts; leave room in front for the plug overmold (≈11 × 8 mm). Its four THT
    shell tabs stick out below the board (J1 clearance check).
- [x] **Mechanics: support:** no mounting hole, standoff or spacer (decided 2026-10-22). The board
      is held only by the 40 J1 pins plugged into the 600's J1 socket.
- [x] **Mechanics: 600 obstacles** (2026-10-22): none under this board's outline; no user-layer
      drawing needed. Re-checked for the 80 × 90 mm outline on 2026-10-23: it fits (top edge
      ≈ 1.8 mm beyond the socket's keyboard end, ≥ 1 cm from the keys; bottom edge 1.5–2 cm
      short of the 2114 rows). The vertical gap over the 600's chips was only about 1.3 mm with
      the 1-level J1, so J1 became the 2-level part (about 4.3 mm, see the J1 section).
- [ ] **Mechanics: 600 reference photos** in `~/Dokumente/Vintage Computer/Ohio Scientific
      Challenger 1P/610 Board Emulator/hardware-images` (outside the repository):
      `c1p_floppy.png` (old layout), `OSISuperboard-Components.jpg` (expansion socket = the empty
      40-pin socket at the right edge above the keyboard), `PXL_2025022*` (socket details,
      ruler in cm), `*PXL_20261023_*` (2026-10-23: folding rule from the socket's top edge
      down to the memory chips — it rests on folded segments, so its scale reads about 15 %
      large against the chips' pin pitch; side views with and without the case; measured: the
      600's J1 socket 5 mm tall, the socketed chips beside it 8 mm). Rough readings: the socket's rows run parallel to the 600's right edge, outer
      row ≈ 2.2 cm and inner row ≈ 3.7 cm from the board edge; the socket's keyboard-side end is
      ≈ 1–1.5 cm from the RUB OUT / RETURN keys; ≈ 5 cm between the 600's edge and the case side
      wall.
- [x] **Mechanics: orientation on the 600** (2026-10-22): the 600's socket has pin 1 at the
      keyboard end, in the row next to the 600's edge (pins 1–20 along the outer row away from
      the keyboard, 21–40 back along the inner row). With J1 plugged in unmirrored (pin 1
      top-left, pins 1–20 down this board's left edge), this board's top edge faces the
      keyboard (≈ 4 mm beyond pin 1, still ≈ 0.5–1 cm short of the keys), its left edge lies
      ≈ 2 cm inside the 600's right edge, and the whole board lies over the 600 without
      overhang. J2/J3 at the bottom edge face away from the keyboard toward the 600's interior
      (RAM area): the USB plug and the microSD card go in parallel to the 600, above its chips.
- [x] **Fab and assembly:** JLCPCB, PCB and SMD assembly (2026-10-21). JLCPCB assembles at
      least 2 boards; THT parts (J1, J4, TP1–TP9) can be hand-soldered afterwards.
- [x] **Board Setup:** JLCPCB's 4-layer rules entered (2026-10-21): constraints, via presets
      (0.45/0.2 mm for the LQFP fan-out), stackup JLC04161H-7628, custom rules in
      `pcb/c1p_floppy.kicad_dru` (see `pcb/CLAUDE.md`). Re-check the values against
      jlcpcb.com/capabilities before ordering. Since 2026-10-25 the vias are 0.45/0.3 mm: 0.2 mm
      holes cost extra in the quote form (see "Via hole size vs. JLCPCB price").
- [x] **USB impedance:** nets named `/USB_D+`/`/USB_D-`, net class `USB` (0.22 mm, gap
      0.127 mm, 89.7 Ω differential on F.Cu/B.Cu over In1.Cu with JLC04161H-7628), other nets
      0.3 mm away via `pcb/c1p_floppy.kicad_dru` (2026-10-21).
- [x] **PCB:** route the USB pair with KiCad's differential-pair router on F.Cu over an unbroken
      In1.Cu GND plane, without vias, from J2 through U13 (pins 1→6 and 3→4, see M6) to U7
      DP/DM; keep it short and length-matched. Done 2026-10-24 (`bbb171f`): both lines
      20.917 mm, no skew; coupled from U7 to y 102, single lines around U13 (its pin columns are
      1.9 mm apart) and into J2.
- [ ] **Optional:** confirm 0.22/0.127 mm in JLCPCB's impedance calculator before ordering.
- [x] **Footprints** (2026-10-22) checked against the data sheets: U1 LQFP-100 (Efinix
      packaging guide), U2/U3 (TI DGN0008A), U6/U11 TSSOP-48 (Nexperia SOT362-1), U7 LQFP-64
      (FTDI), U10 SOT-23-5 (SiTime land pattern; since 2026-10-26 the SiT1602's
      3.2 × 2.5 mm PQFN, KiCad's `Oscillator_SMD_SiT_PQFN-4Pin_3.2x2.5mm` = SiTime's land pattern), U12 SOT-23-6 (TI DBV0006A land), U13/U14
      SOT-23-6 (ST SOT23-6L footprint), U8 SOT-23-6 (standard JEDEC, the local Microchip PDF has no
      package pages), U9 SOT-23-8 (TI DDF land), Q1–Q4 BSS138 / Q6–Q7 MMUN2211 SOT-23 (onsemi case
      318 styles 21 / 6 match the symbol pins), SW1/SW2 (Comax: 2 × 1.5 × 1.5 mm at 7.8 mm, exact),
      F1 (Jinrui: 1.0 × 1.9 mm pads, 2.0 mm gap; `Fuse_1206_3216Metric` has the same 4.0 mm outer
      span, a 1.55 mm gap: compatible), TP1–TP9 (Keystone 5000-5004 hole 1.02 mm, footprint drills
      1.0 mm), earlier L1/L2, J3, J1. Generic EIA 0603/0805/1206 passives, LEDs and ferrites use
      KiCad's IPC footprints.
- [x] **D1/D2/D7/D8 SOD-123FL land** (2026-10-22): new project footprint
      `c1p_floppy:D_SOD-123FL_onsemi` with onsemi's land pattern recommendation (case 425AD,
      98AON13725G in `SS24FL.pdf` p. 4): 1.34 × 1.80 mm pads, 2.86 mm center to center (KiCad's
      `D_SOD-123F`: 1.1 × 1.1 mm at 2.8 mm, narrower than the lead's b ≤ 1.15 mm). Body, cathode
      mark (pad 1) and 3D model from `D_SOD-123F`; silkscreen moved out to keep 0.15 mm from the
      pads; DRC clean under the JLCPCB rules.
- [x] **J2 footprint** (2026-10-22): `USB_Micro-B_Molex-105017-0001` matches Molex SD-105017-001
      sheet 1 (`pcb/datasheets/1050170001_sd.pdf`, now J2's Datasheet field): 5 × 0.40 × 1.35 mm
      signal pads at 0.65 mm, Ø0.85/1.45 mm holes 5.00 mm apart, second row 2.70 mm lower with
      1.50 × 1.90 mm pads at ±1.00 mm and 1.80 × 1.90 mm pads with 0.60 × 1.30 mm plated slots at
      ±3.50 mm, PCB edge 1.45 mm beyond that row, connector front 0.70 mm past the edge
      (footprint: 0.75 mm). JLCPCB's part page links sheet 2 (flangeless 105017-1001).
      Since 2026-10-25 J2 uses the project copy `c1p_floppy:USB_Micro-B_Molex-105017-0001`: its
      two board-edge silkscreen marks (x ± 3.9) start at y 2.478 instead of 2.6375 and end 0.15 mm
      inside the board edge. The stock marks crossed the edge by 0.01 mm and were the last 2 DRC
      warnings; DRC now has 0 violations.
- [x] **Spare FPGA pins** (2026-10-22, changed 2026-10-25, see below): brought out to the debug header **J5** (1×6, 2.54 mm,
      `PinHeader_1x06_P2.54mm_Vertical`, hand-soldered, no LCSC number): U1 pin 51 (GPIOB_CLKP0;
      pin 37 until Swap 2) = `T_DBG0`, 79 (GPIOR_77_PLLIN1) = `T_DBG1`, 80 (GPIOR_76_PLLIN0) =
      `T_DBG2` (pins 55/56 until Swap 5), 77
      (GPIOR_79_EXTFB1_CDI30) = `T_DBG3`, 78 (GPIOR_78_EXTFB0_CDI31) = `T_DBG4`, each through a
      33 Ω series resistor R55–R59 (0603, LCSC C23140) to J5 pins 1–5; J5 pin 6 = GND. Pin 27
      (REF_RES) stays floating while no LVDS is used.
      **2026-10-25:** `T_DBG0` and R55 removed, J5 is now 1×5 (`Conn_01x05_Pin`,
      `PinHeader_1x05_P2.54mm_Vertical`): pins 1–4 = `T_DBG1`–`T_DBG4` through R56–R59, pin 5 =
      GND; U1 pin 51 has a no-connect flag. Reason: J5 moved from the right edge to the top right
      next to R56–R59, which frees the east edge for `RESET` → SW1; pin 51 sits at U1's opposite
      corner and its line would have had to cross the channel. With Swap 6 (below) the U1 pins are
      80 = `T_DBG1`, 79 = `T_DBG2`, 78 = `T_DBG3`, 77 = `T_DBG4`.
- [x] **PCB:** place R55–R59 next to U1's pins (source termination for fast edges into probe
      leads), J5 where a logic-analyzer clip or Dupont lead reaches it with the board plugged in.
      Done 2026-10-25: R56–R59 stacked at x 93, 9–12 mm of track from pins 77–80; J5 at
      (100, 27.6) vertical, pins pointing up at the top edge, four F.Cu traces without vias.
- [ ] **Mechanical / first fit:** J5 sits at x 98.7–101.3 (courtyard), the chip column under the
      board ends at x ≈ 98 (±2 mm from the photo): check that J5's trimmed tails clear those
      chips, and that a clip reaches J5 with the board plugged in (top edge toward the keyboard).
- [ ] **Gateware / Interface Designer:** `T_DBG1`–`T_DBG4` are unassigned so far;
      `fpga/tools/pincheck.py` lists them as unused `T_` nets until the design drives them.
      Leave U1 pin 51 (GPIOB_CLKP0) unassigned.
- [x] **Passive size** (2026-10-21, for machine assembly): resistors, capacitors up to 4.7 µF,
      LEDs D3–D6 and ferrites L3/L4 in 0603; the 10 µF C11, C15, C16, C67, C68 in 0805
      (DC-bias derating); the 22/47 µF converter capacitors C2, C4, C5, C45, C46 stay 1206.
      F1 is set by its part choice. Check the DC-bias derating of the 3.3/4.7 µF 0603 parts
      C6, C7, C9 when choosing them.
- [x] **F1:** Jinrui JK-nSMD075/6V, resettable PTC, 1206, 0.75 A hold / 1.5 A trip, 6 V,
      R1max 0.5 Ω (JLCPCB/LCSC C2830242, Extended part; equivalent: Bourns MF-NSMF075-2)
      (2026-10-21). Fields `Manufacturer`, `MPN`, `LCSC` set.
- [ ] **F1 stock:** check JLCPCB stock when ordering (footprint checked, see "Footprints").
- [ ] **Bring-up:** measure the board's current from the C1P's 5 V (estimate 0.3–0.45 A). F1
      holds about 0.6 A at 50 °C; after a trip its resistance (≤ 0.5 Ω) costs ~0.2 V before D7.
- [ ] **Bring-up: J1 as the only supply** (decision 2026-10-30: run from J1 first, add J4 wires
      only if needed). With the board running on the 600, measure 5 V at J1 pin 11 against GND
      and compare it with the voltage at the C1P's supply. Pass: J1 pin 11 stays ≥ about 4.75 V
      (TTL limit of the 600's chips), F1, the J1 socket and the 5 V wire to pin 11 stay cool (see
      "600 mod" under J1), and the 600 runs stably with whatever is connected. The RAM board
      sits in the same J1 socket, so it is normally out while this board is in. The ratings of
      the 600's stamped socket and of the C1P's supply are unknown (not in `docs/osi/`), hence
      the measurement.
- [ ] **If that fails: wires from the C1P's supply to J4.** Add an inline fuse of about 1 A:
      the J4 path has no fuse (`VIN_BENCH` → D8 → `VIN`, F1 is only in the J1 path). D7/D8 keep
      the paths from feeding each other; J4 then carries most of the load and J1 only feeds the
      translators' `+5V`, which must stay on J1. For permanent wires use a locking connector
      (Molex KK 254 22-27-2021 on the J4 holes; check the body against the board edge) or solder
      them.
- [x] **C42 (SW2 debounce):** changed from 10 µF to 100 nF (2026-10-21); with R35 (10K) the rise
      time into U1 pin 52 (pin 35 until Swap 2) is now about 1 ms instead of 100 ms. `btn_usr1_n` goes straight to
      the Sapphire GPIO (`top.vhd`), so the firmware (or added gateware) must debounce it.
- [x] **BOM value spelling:** `0.1µF` → `100nF`, `0.01µF` → `10nF`, `4.7uF` → `4.7µF`,
      `3,3µF` → `3.3µF`, `22µF 10V X5R` → `22µF X5R 10V` (2026-10-21).
- [x] **Q6/Q7 fields:** SnapEDA fields removed (`Package`, `Price`, `Availability`,
      `SnapEDA_Link`, `Purchase-URL`, `Check_prices`), `MF`/`MP` renamed to `Manufacturer`/`MPN`
      like the test points; same change in the `MMUN2211LT1G` symbol of `Efinix.kicad_sym`
      (2026-10-21).
- [x] **BOM part numbers** (2026-10-21): every part JLCPCB places has `Manufacturer`, `MPN` and
      `LCSC` (JLCPCB Basic parts for the 1 % resistors and common capacitors); the MPN fixes
      voltage rating and dielectric. Values updated to the chosen parts: C2 `47µF X5R 10V`
      (Yageo, the Murata part has no JLCPCB stock), C4/C5/C45/C46 `22µF X5R 25V`, C67/C68
      `10µF X5R 25V`, D2 SS14FL → SS24FL (same part as D1/D7/D8; onsemi SS14FL has no stock),
      D3 `LED yellow-green` (KT-0603YG, Vf ~2.1 V; a true green LED stays almost dark at 3.3 V
      through 1K). J1, J4 and TP1–TP9 are hand-soldered and carry no LCSC number.
- [x] **Fewer Extended part types** (2026-10-22): 25 → 18 Extended types (saves 7 × $3 feeder
      fees in Economic assembly). C2 → Samsung CL31A476MPHNNNE (C96123, Basic); C6 3.3 µF →
      4.7 µF CL10A475KO8NNNC (C19666, Basic, FT4232H wants ≥ 3.3 µF on VREGOUT); C50 270 pF →
      330 pF C0G CL10C331JB8NNNC (C1664, Basic); Q1–Q4 → hongjiacheng BSS138 (C7420339,
      Preferred); D3/D5/D6 → NationStar NCD0603Y2 yellow (C89811, Preferred; CDONE is now yellow
      too); Q6/Q7 MMUN2211 → the same BSS138 with 4.7K gate pull-downs R60/R61 (LEDs stay
      active high). Preferred parts are fee-free only in Economic assembly. The remaining 18
      Extended types (ICs, connectors, switches, L1/L2, F1, SS24FL, 0.1 % resistors) have no
      Basic/Preferred alternative or were kept on purpose (SS24FL: SOD-123FL footprint).
      19 since 2026-10-26: U15 (C23654), no 74LVC1G125 is Basic or Preferred.
- [ ] **Ordering: JLCPCB stock** (checked 2026-10-21; order these through JLCPCB's parts sourcing
      or consign them): U1 T20Q100F3C4 (C27162138, 0), U6/U11 Nexperia 74ALVC164245DGG (C5531, 0;
      keep Nexperia for its power-off protection, not the stocked TI SN74ALVC164245: TI's
      SCAS416Q has no Ioff, no guaranteed high-impedance outputs with one supply at 0 V and asks
      for VCCA first, while this board powers `+5V` (VCCB) about 2–3 ms before `VCCIO`), U10
      (C789221, 0; replaced on 2026-10-26 by SiT1602AI-22-33E-12.000000 C830041, 926 in stock), L1/L2 LCXND4040TKL1R5NDG (C5780818, 0; replaced on 2026-10-25 by Sunlord
      SWPA4030S1R5NT C42100, 1306 in stock), U2/U3 LM2832ZMY (C2071347, 5 for 2),
      U9 TPS37042A3OFDDFRQ1 (C5218888, 2 for 1). Recheck every LCSC number's stock before
      ordering.
      Recheck 2026-10-25 (JLCPCB part pages, Mouser/DigiKey prices without VAT):
      - U6/U11: C5531 (74ALVC164245DGG:11) can no longer be bought at JLCPCB (consign or quote
        only), DigiKey lists the `,11`/`,112` codes as obsolete. Switched to Nexperia's
        **74ALVC164245DGG-QJ** (the -Q100 type whose datasheet the symbols already link; IOFF,
        same TSSOP48 SOT362-1), **C703536**: pre-order, minimum 6, $9.64; Mouser 2 520 and DigiKey
        2 248 in stock.
      - U1 T20Q100F3C4 (C27162138): 0, cannot be selected in the BOM step (part page: consign or
        "Request a Quote", estimated $28.87 each); DigiKey 503 in stock at €9.88, not at Mouser.
        Ordered instead through JLCPCB's Parts Manager → Global Sourcing Parts from DigiKey
        (2134-T20Q100F3C4-ND): 3 at €14.50, into the private parts library, no consignment.
      - U10 SiT2001BI-S1-33E-12.000000 (C789221): pre-order, minimum 7, €8.43; Mouser/DigiKey
        have only other variants (S2 = ±25 ppm). Replaced on 2026-10-26 by the stocked SiT1602
        (C830041, see "From the L3 fix").
      - [ ] Parts ordered 2026-10-25 (U1 ×3 global sourcing, C703536 ×6, C789221 ×7). JLCPCB
            cancelled the C789221 pre-order itself (part unavailable, 2026-10-26); U10 is the
            stocked C830041 now. Once U1 and C703536 are in the private
            library: upload the BOM again, select U1, U6, U11, check them and U10 in the placement
            preview, then order the PCBA.
        - Status 2026-10-26: U1 (order DOB202610260556394, 3 × $14.50 via DigiKey
          2134-T20Q100F3C4-ND) "Purchasing", estimated lead time 2026-11-12. The time goes into
          freight to China, import customs and JLCPCB's check-in, not DigiKey's stock (users
          report about two weeks after arrival in China). C703536 ×6 still "Awaiting Quote",
          so U6/U11 has no date yet and now sets the PCBA date.
        - [ ] Fallback for U6/U11 if the quote stalls (as C789221 did): order
              74ALVC164245DGG-QJ through Global Sourcing from DigiKey or Mouser like U1 (stock
              2026-10-25: DigiKey 2 248, Mouser 2 520) and cancel C703536 if JLCPCB allows it.
              JLCPCB confirms a pre-order's price "within 48 hours after the initial payment"
              (help article "What is JLCPCB Parts Pre-order Service?") and emails price and lead
              time; ordered 2026-10-25 22:56, so due by the evening of 2026-10-27. No quote by
              2026-10-28: ask support, then switch. A quote with a lead time clearly after
              mid-November (Global Sourcing ordered 2026-10-28 ≈ 18 days ≈ 2026-11-15) or none:
              switch; around that date or earlier: keep it. U1 arrives ≈ 2026-11-12 either way.
        - For future parts: prefer what LCSC stocks (no extra lead time). Global Sourcing has no
          known China-based partner; the distributors compiled in 2024 (DigiKey, Mouser, TTI,
          Chip1stop, Arrow, Element14 UK, Avnet) all ship from abroad, about 2–3 weeks. Compare
          the lead time each offer shows in JLCPCB's Global Sourcing search.
- [x] **Title block:** the schematic now has title, date, revision 1.0, company and a one-line
      description (2026-10-21). Give the PCB the same title block once it is laid out.

## PCB layout: J1 fan-out

The translator channels of U6/U11 and the T_A* pins on U1 bank B are assigned so that
J1 → U11/U6 → U1 routes without crossings: every channel nBk ↔ nAk carries C1P_X / T_X.

- [x] **Placement:** J1 at the old J5 position: pin 1 at (34.315, 27.94) in the old board
      coordinates, pins 1–20 along the left edge (scripted initial placement, 2026-10-22).
- [x] **Placement:** U11 at (60.5, 43.5) and U6 at (60.5, 67.5), rotation 0 (B side,
      pins 1–24, facing J1; pin 1 at the top). Q3/Q2/Q1 next to J1 pins 1/2/3, staggered
      (x 54.6 / 58.9 / 54.6; SOT-23 courtyards don't fit a 2.54 mm column). U1 at (77.47, 49.53).
      Q4, Q6, Q7 and D3–D6 along the top edge (scripted initial placement, 2026-10-22).
- [x] **Placement, scripted refinement pass** (2026-10-22): data channel next to U1 narrowed to
      U1's bus pins 2–10 (x 65.4–68.6, y 37–48.3), U1 decoupling placed before the RESET/SS_N
      group (C21/C32 now within 3 mm of pins 15/21, C31 4.7 mm from pin 11), R35/C42 at SW2, parts
      snapped to a 0.25 mm grid, reference designators placed by script at 1.0 mm / 0.15 mm
      (JLCPCB minimum) clear of pads, bodies and other texts: 81 on the silkscreen, 94 hidden
      where nothing fits (88 R/C plus TP6, TP8, D2, D7, D8, L3; they stay on F.Fab). DRC: no errors,
      2 silkscreen warnings (J2's outline crosses the board edge by design).
- [x] **Placement, escape lanes at U1/U7** (step 0 before routing, 2026-10-22): every
      decoupling cap of U1/U7 radial and centred on its power pin, with its inner pad 1.0 mm
      (0.75 mm where tight) beyond the pad tips; all other parts, including U10, moved out of the
      3 mm straight escape lane of every connected signal pin. Result: no U1/U7 signal pin is
      blocked by a part; 35 (U1) / 14 (U7) pins are neighbours of a radial cap and bend around it
      in the gap. Routed tracks unchanged; DRC no errors.
- [x] **Board enlarged to 80 × 90 mm** (2026-10-22): outline x 30.48–110.48, y 24.13–114.13
      (top-left corner and all routed parts unchanged; the parts covered 65 % of the old
      71.12 × 71.12 mm, now about 38 %). Placement, step 0 and silkscreen rerun by script, zones
      recreated. U7 at (80, 84), U2/U3 at (40, 100) / (56, 100), F1 (45, 82), J4 (33.02, 108.41),
      J2 (86, 111.442) and J3 (101.2, 105.48) at the bottom edge with the same edge offsets as
      before, SW2/SW1 (105.88, 40 / 52) and J5 (107.94, 62.23) at the right edge. Every
      decoupling cap of U1/U7 now has a radial spot (C31 2 mm from pin 11, at a 0.75 mm gap; U7's
      VPHY/VPLL caps C7/C8/C9/C10 in front of their ferrites L3/L4); the JTAG resistors
      R16–R19 stay at U7 (3–5 mm), R34 5.5 mm from U1 pin 20. Routed tracks unchanged; DRC: no
      errors, same 3 warnings as before.
- [x] **Placement fixes before routing** (2026-10-23, scripted; routed tracks unchanged, DRC no
      errors):
  - U7 turned 90° and moved to (86.175, 84): pins 1–16 face down, USB pins 7/8 sit straight above
    J2's D−/D+. U13 at (85.675, 106.592), turned −90° so the pair passes straight through it.
    x 85.0–86.35 from U7 down to U13 is free of parts. U7's satellites re-placed: R7 (REF) right
    below pin 6, C10 at pin 9, C7/C8 (VPHY) at the lower-left corner, the VCORE cap C62 at pin 37
    (the VCORE pins get joined under the body anyway).
  - Buck stages: per converter one row above the IC, C45 | D1 | L1 and C46 | D2 | L2 (input cap
    with VIN over pins 1/2, diode anode next to the input cap's GND, 2 mm pad to pad), output
    caps C2 / C4 above the inductors (LM2832 data sheet, "PCB layout considerations").
  - VCC island on In2.Cu shrunk to x 72.07–82.87, y 44.13–54.93, leaving a 1.6 mm VCCIO ring under
    U1's body edge for the VCCIO pins' vias.
- [x] **U1 power fan-out and decoupling routed** (2026-10-24): all 27 power pins with stub and via
      under the body (VCC/VCCA on the island, VCCIO in the ring, GND to GND.Cu), the radial caps
      C17–C19, C21–C25, C27, C28, C30–C37, C44 tracked to their pins with a GND via each, the 10 µF
      C15/C16 at 0.5 mm to pins 50/75 with two GND vias each, the 1 µF bulk caps C38/C39 with a via
      at each pad. C11 (10 µF) belongs to U8, not U1 (schematic group with U8/C65): moved below U8,
      a via at each pad. C66 (U10's 100 nF) was left behind when step 0 moved U10: now at
      (99.22, 58.53), 1.9 mm from U10 pin 4.
- [x] **U11's decoupling placed** (2026-10-24): U11's four 100 nF are C52 and C48 (VCCB, +5V,
      pins 7/18) and C47 and C51 (VCCA, VCCIO, pins 31/42); C47/C48 came with review H2, C51/C52 with
      the M4 fix. The script had put C48 at D7, C47 for U1 pin 34 and C51 above U1. Both ends of U11
      and its sides are taken (J1 fan-out, data channel, Q1–Q3/R37/R38 above), so the caps sit in the
      gap below U11, on their side of the +5V / VCCIO split on PWR.Cu (x 60.5): C48 left (4.9 mm
      from pin 18), C47 right (5.0 mm from pin 31), C51 upright at the right edge of the gap. U11's
      supply pins get vias under the body (+5V left of the split, VCCIO right of it), the caps a via
      at each pad; their GND pads can also take a short track to U11's GND pins 24 / 25. The test
      loops stay in the gap, re-packed: TP9 (T_DD) left, TP7 (T_PHI2) and TP8 (T_OE_N) stacked in
      the middle, labels left of their loops (TP8 later moved above U1's corner, see the U11 → U1
      routing item); R26 (U1's CSI pull-up) moved between C48 and C47.
- [x] **U6 power fan-out routed** (2026-10-24): all 16 power pins (GND incl. the DIR/OE pins
      1/24/25/48, +5V 7/18, VCCIO 31/42) with a 0.3 mm stub inward to a 0.45/0.2 via under the
      body: left GND x 58.275, +5V x 59.25, right VCCIO x 61.75, GND x 62.725 (supply vias 1.25 mm
      from the PWR.Cu split at x 60.5). Inward because the left row's neighbours carry the J1
      lines and the right row's pad ends stay free for the 16 T_A lines. C53 moved from the right of
      pins 26–31 (in the way of T_A8/T_A9/T_A7/T_A10) to (63.5, 75.0) at 180° below pin 25,
      mirroring C56. C54/C56/C53: GND pad straight to the via of end pin 1/24/25, supply pad to its
      own via; C55: a via left of each pad. U11's supply pins: same pattern (`0870704`).
- [ ] **Placement, check in KiCad** (by hand, with the ratsnest): still loose are
      R55–R57 (8.5–9.6 mm from U1's pins 51/55/56; R56–R59 moved above SW2 with Swap 5),
      U10 (10.5 mm from U1 pin 54). All parts stay on F.Cu: one-sided
      assembly keeps JLCPCB's Economic PCBA. Keep the channels free: J1 → U11/U6 (x 51.3–55.6),
      U11 → U1 (x 65.4–68.6, y 37–48.3) and the address band under U1 (y 62.5–70). J3 sits so
      that the locked card sticks out about 0.8 mm beyond the bottom edge. For finding parts
      whose reference is hidden, use the F.Fab assembly drawing (`kicad-cli pcb export pdf
      --layers F.Fab,Edge.Cuts`).
- [x] **Routing:** every left-row signal of J1 (pins 1–7, 12–20) runs on F.Cu under the socket and
      crosses the pin 21–40 row in the gap just below its own row position (pin k passes between
      the pins opposite k and k+1; pin 20 passes below pin 21). One 0.3 mm track per gap: it fits
      only because J1's pads are 1.5 mm tall (gap 1.04 mm = 0.3 mm track + 2 × 0.28 mm JLCPCB
      PTH-pad-to-track rule + 0.18 mm); with the old 1.8 mm round pads KiCad refused the track.
      Right-row signals go straight right. No vias. Done (checked 2026-10-25: every `C1P_*` net is
      routed and connected; only `VIN_C1P` is open, see the next item).
- [x] **Routing:** VIN_C1P (J1 pin 11) on B.Cu down the inside of the socket, or an In2.Cu area,
      not F.Cu. Done 2026-10-25: 1.0 mm on B.Cu from pin 11 east to x 37.0, down the inside of the
      socket (1.085 mm from the left-row pads), below J1 east to a 0.8/0.4 via at F1 pin 1; 37 mm,
      all over the In2 +5V area. Kept on purpose (decided 2026-10-25): J1 pin 11 also feeds `+5V`
      for the translators' 5 V side. Wires from the C1P's supply to J4 can be added at
      installation; D7/D8 diode-OR both inputs.
- [x] **Routing, USB:** the pair runs straight down from U7 pins 7/8 through U13 to J2 on F.Cu,
      no vias. U13's VBUS pin 5 sits between the two lines: give VBUS a via and cross on B.Cu.
      REF (pin 6) and VPLL (pin 9) next to the pair leave at 45° away from it at once (other
      nets' tracks stay 0.3 mm from the pair). Done 2026-10-24 (`bbb171f`):
  - REF and VPLL bend away at the pad tip, and the pad stub plus the diagonal are **0.15 mm**
    wide. At 0.5 mm pitch a 0.3 mm track next to the pair is only 0.24 mm away (0.5 − 0.15 −
    0.11), whatever the bend; 0.15 mm gives 0.315 mm, so the 0.3 mm rule holds without an
    exception. Keep this in mind for any other track next to pins 7/8.
  - VBUS: below U13 the lines must rejoin before J2 (J2 pins 1 and 4 sit under U13's pin
    columns), which leaves no spot 0.3 mm from both, so the via sits under U13's body at
    (85.675, 106.75). B.Cu joins it to vias at J2 pin 1, C69 and R44 (both on F.Cu outside the
    pair).
- [x] **Routing, U7 lower-left corner:** the 12 MHz clock (pin 2) leaves along the pad tips to the
      left past pin 1 (GND), the VPHY track from pin 4 to C7 passes below it; or take the clock
      to B.Cu with a via left of pin 1. Done 2026-10-24 (`5eb0246`), differently: the VPHY track
      below pins 1–4 blocks the outward path, so pin 1's GND via moved to the pad tip and the
      clock goes inward to a via under U7's body (82.925, 88.3), then on B.Cu to TP16 and on F.Cu
      to R36.2 and U1 pin 54 (48.6 mm in all).
- [x] **Planes** (2026-10-22): GND zone on In1.Cu; In2.Cu split into VCCIO (base), +5V (J1 and
      the translators' 5 V side, left of x 60.5), VIN (converters, bottom left) and a VCC island
      under U1 (see `pcb/CLAUDE.md`).
- [x] **Net classes for plane stubs** (2026-10-22): GND, /VCC, /VCCIO moved from `Power` (1.0 mm)
      to the new class `Plane` (0.3 mm tracks, 0.45/0.2 mm vias), so a GND/VCC/VCCIO pin of U1 or
      U7 can get a stub and via without covering its neighbours. Through-hole GND pins (J1, test
      loops, J2's shell) need no via: they connect to In1 directly with thermal spokes.
- [ ] **Routing, planes:** VCC from L1/C2 (bottom left) to the VCC island under U1 as a wide
      (≥ 1 mm) track; U1's VCC/VCCA pins reach the island through short tracks under the body to
      vias about 2.2 mm inside the body edge, its VCCIO pins to vias in the VCCIO ring about
      0.9 mm inside, GND pins anywhere under the body (stagger the vias of adjacent pins). U7's four
      VCORE pins (12, 37, 49, 64) are joined by tracks under its body on F.Cu. Until those vias exist, DRC reports the VCC island as `isolated_copper`. Signals on
      B.Cu reference In2.Cu: don't let them cross a boundary between two In2 areas (x 60.5,
      y 87.5, the VCC island's edge; one documented exception: the static `CDONE`, see the SS_N /
      CDONE item); F.Cu signals reference the solid GND plane. Refill the
      zones (B) after every routing step.
- [x] **Decoupling:** C51–C56: the 5 V side of U6/U11 faces J1 and there is no room there, so
      they sit at the package ends (scripted placement). Not on B.Cu: all parts stay on top for
      one-sided assembly.
- [x] **Routing:** U11 → U1 data side (2026-10-24, after Swaps 3 and 4; DRC clean, smallest
      clearance 0.154 mm):
  - `T_D4`, `T_D5`, `T_D2`, `T_D6`, `T_D3`, `T_D7` on F.Cu without crossings: right from U11,
    45° down to verticals at x 68.3 / 67.9 / 67.5 / 67.1 / 66.7 / 66.3, 45° into U1 pins 2–5, 9, 10
    (D3/D7 end their diagonals at x 68.75 to clear C31).
  - The routed `T_DD`/`T_NMI`/`T_IRQ` band (pins 100/99/98 to R37–R39) separates U11 from U1's
    top-row pins, so those nets cross on B.Cu: `T_OE_N` via right of U11.48 → B.Cu → via (70.5,
    37.3), F.Cu up the lane x 74.5 between C44 and CBSEL1 to pin 95 and above `T_IRQ` to R40.
    `T_D0` / `T_D1` vias right of U11.47 / U11.44, B.Cu at y 39.6 / 41.1 to vias in the pocket
    above pins 89 / 87. `T_RW` via inward under U1 (pin 94), B.Cu under the top pads at y 42.3, via
    under U11 (pin 36). `T_PHI2` via right of U11.35, B.Cu to an inward via at pin 7 and down to
    TP7 (through-hole).
  - Pocket at pins 87–89 (closed in by pin 91's VCC stub, C24/C19, C19's VCC track and CBSEL0
    between the caps' pads): a via above each pin; `NSTATUS` (88) on B.Cu up between C24's and
    C19's GND vias, via, F.Cu to TP11 and around R29 to D4.
  - `SS_N` pin 6 (`SPI_CS_N`) inward and down under U1's body to a via, B.Cu along x 70.4 to a via
    at pin 24 (about 10 mm). Pin 24 → R41 / TP13 / R43: see the two items below.
  - `T_DD` → TP9: via at T_DD's bend next to U11 pin 1, B.Cu under U11 (+5V area) to TP9.
  - TP8 (`T_OE_N`) moved from below TP7, where PHI2's branch to TP7 cut it off, to (72.0, 35.6)
    on `T_OE_N`'s F.Cu run above U1's corner; its silkscreen reference is hidden (no room), F.Fab
    keeps it.
  - Every B.Cu run stays over one PWR.Cu area (VCCIO; `T_DD` over +5V).
- [x] **Routing:** `SS_N` / `CDONE` at U1's bottom-left corner (2026-10-24; DRC clean, smallest
      clearance 0.205 mm):
  - `SS_N`: pin 6 ↔ pin 24 under U1 (see above); from pin 24's via B.Cu down to a via at
    (70.3, 58.1) on U1's side of the VCC trunk, F.Cu into R41.1. TP13 first got a 45° B.Cu run to
    a via at (67.05, 61.35); that run cut across the U1 → U7 lane, so TP13 now sits on `SS_N`'s
    run east of the address fan (see the bundle item).
  - R41.2 / R20.2 (VCCIO) joined, one via between the pads.
  - `CDONE`: pin 25 outward, down x 68.6 between TP13 and R41 into R20.1. To Q4.1 (LED driver
    gate) and TP10 at the top-left every route crosses the U11 ↔ U1 band on both layers, so
    `CDONE` takes an inward via at pin 25 and runs on B.Cu **under U1's VCC island** (no vias in
    its middle), out between C28's and C30's GND vias, west at y 33.5 to a via at (66.5, 30.3),
    F.Cu to Q4.1 and TP10 (about 55 mm). **Exception to the split rule:** this run crosses the
    island edge twice; accepted because `CDONE` is static (goes high once after configuration,
    drives only Q4's gate). Alternatives that were rejected: moving the CDONE LED group off the
    top-edge LED row, or a column under U11's body (needs TP7 moved, with no place where PHI2 can
    still reach it).
- [x] **Routing:** U1 → U7 bundle: JTAG (`TDO`, `TCK`, `TMS`, `TDI`), `RESET` and `SS_N`
      (2026-10-24; DRC clean, smallest clearance 0.155 mm, every B.Cu run over VCCIO). The
      earlier note that only one track fits below the address fan was wrong: the fan ends at
      x 82.8, and east of it the lines can rise above C59/C63.
  - West end: vias next to U1 pins 12, 13, 16, 17, 20 in the strip between the pad tips and the
    radial caps; C31 moved 0.245 mm west (U11's courtyard limits it), C21 0.6 mm (R34 moved out
    of the way), GND vias of C31/C21/C32 re-placed.
  - Lane on B.Cu west of the VCC trunk (x 65.3–68.05, pitch 0.55), `SS_N` joining from its R41 via;
    vias on a diagonal at y 73.3–75.95; C53's VCCIO via moved below its pad.
  - Band on F.Cu below the fan: rows y 73.08 / 73.61 / 74.14 / 74.67 / 75.20 / 75.73 (`SS_N`,
    `RESET`, `TDI`, `TMS`, `TCK`, `TDO`), pitch 0.53 so that vias on a row keep 0.2 mm.
  - C59/C63 (U7 pins 42/37) lie flat just above U7's top row (centre y 76.47, courtyards end
    0.01 mm short of U7's); the gap between them stays free for `RXD`/`TXD` vias at U7 pins 38/39
    and a B.Cu column north (checked: no track or pad conflict).
  - `SS_N` and `RESET` rise at x 83.2, dive to B.Cu at x 87.75–87.8 (east of the `RXD`/`TXD`
    column) and reach R43.2 / R42.2 from above. TP13 sits on `SS_N`'s run at (85.8, 71.0).
  - R42/R43 swapped (pin 32 BDBUS5 → R43 left, pin 30 BDBUS4 → R42 right; before, the two lines
    crossed) and moved right of U7's courtyard; BDBUS4/5 run straight up from U7.
    Superseded 2026-10-26: pin 32 BDBUS5 → R42 (`RESET`), pin 33 BDBUS6 → R43 (`SS_N`), pin 30
    free (item "FT4232H channel B: CRESET_N off DTR#").
  - JTAG rises between C63 and R43 (x 89.4–90.9), runs east at y 69.25–70.9 and descends at
    x 96.5–98.9. The pin orders at U1 (TDO, TCK, TMS, TDI) and U7 (TMS, TDO, TDI, TCK) force
    three crossings: TMS hops over TCK and TDO, TDI over TCK (B.Cu), then all four enter U7
    pins 29–26 from the east on F.Cu.
  - R16–R19 in a row above the run (x 90.2–94.85), pads 2 on one VCCIO track with a via at each
    end; TDI taps its resistor directly, TMS/TCK/TDO through short B.Cu bridges.
  - C58 (U7 pin 31) moved below the JTAG rows (94.9, 84.4) with its own vias; R34 (RESET
    pull-up) next to C41, both on a via on `RESET`'s lane line.
  - Silkscreen: references of R16–R19 and C59 hidden (no spot), U7's inside its outline.
  - Lengths: `SS_N` 65.6 mm (6 vias), `RESET` 58.5 mm, JTAG 82–86 mm. `SS_N` load estimate:
    about 0.1 pF/mm (0.2 mm over 0.21 mm prepreg) → ~6–7 pF of trace plus ~2 pF of vias and the
    pads of TP13/R41/R43, well under the 25 pF SPI limit.
- [x] **Routing:** `RESET`'s other legs: SW1 (right edge, (105.88, 55.9)) and U9/TP12 (bottom
      left, ~(61–63, 103)). Both done 2026-10-25; DRC clean, `RESET` fully connected.
  - SW1: B.Cu from R42's via (95.3, 75.2) east along y 75.2 under the channel, a via at
    (105.88, 75.2), F.Cu straight up x 105.88 into SW1 pin 1 (0.88 mm from RXD's via).
  - U9/TP12: `RESET`'s B.Cu lane (x 67.5) extended below the FT JTAG band's vias to a via at
    (67.5, 76.8), clear of the 1 mm VCC trunk on B.Cu; F.Cu down x 70.8 east of the U3 converter
    block (C4/L2/D2/R5/R6 and the future switch-node and feedback tracks stay untouched) and west
    of the U8 group, past C5 on x 73.8, west along y 103.0 under TP5 into TP12, then to U9
    pins 8 and 7 (since U9 moved down: straight down x 63.25 from TP12). Keep x 70.8–73.8 free
    when routing the converter.
- [x] **Placement / routing: U7's EEPROM group** (U8, R8–R11, C65; 2026-10-25, DRC clean, smallest
      clearance 0.225 mm). The EE pins 61–63 can only leave west through the 2.8 mm gap between
      C60 and C64 (C64's VCORE track closes the way south). U8's DI/CLK/CS (pins 3/4/5) run round
      the package in the same sense as U7's DATA/CLK/CS (61/62/63), so one crossing is unavoidable
      in any rotation: CLK takes it on B.Cu.
  - U8 at (73.4, 91.0), rotated 270° (DI, GND, DO face up; CLK, CS, VCC face down), in the free
    block between `RESET` (x 70.8) and C64.
  - DATA: F.Cu through the gap at y 85.0, west, down x 72.45 into DI, past R9.2.
  - CS: F.Cu at y 86.1, down x 75.9 east of U8 (through R10.2), under U8 into CS from below.
  - CLK: F.Cu at y 85.55 to a via at (75.6, 85.55), B.Cu diagonally under U8 to a via below
    CLK (72.45, 93.35); a B.Cu branch down x 76.0 to a via at R11.2 (3 signal vias).
  - R9 (DO → DATA) and R8 (DO pull-up) vertical in the pocket above U8, both straight to DO;
    R8's VCCIO via at (74.15, 86.0), U8's GND via above its GND pin.
  - R10 (CS), C65 and R11 (CLK) in U8's old spot east of the CS track, each with its own plane
    vias; U8's VCC pin has a VCCIO via at (75.15, 91.9), so C65 decouples it through the planes
    (vias about 1.7 mm apart). C11 unchanged.
  - Silkscreen references of U8, R8 and R11 hidden.
- [x] **Placement: converter feedback and supervisors** (2026-10-25, DRC clean). The buck stages
      themselves stay as placed (see "Placement fixes before routing").
  - U3's divider now follows U2's: R6 (bottom, FB → GND) right of the FB pin at (61.0, 100.25),
    R5 (top, VCCIO → FB) vertical below it at (60.9, 102.9). R6 had sat above C46 at
    (56.75, 93.75), 6 mm from the FB pin, with the FB trace past D2 and the switch node.
  - U9 moved down to (61.0, 107.0) to make room; `RESET` runs straight down x 63.25 from TP12
    into U9 pins 8/7. C49 moved next to U12's VDD pin (57.9, 103.6), 1.8 mm away.
  - Silkscreen references of R6 and C49 hidden.
- [x] **Routing: converters** (2026-10-25; DRC clean, every converter, supervisor and power-path
      net in the bottom-left corner connected; smallest clearance 0.20 mm, SW stub to pin 7).
      Both bucks routed the same way:
  - SW: pin 8 east at 0.5 mm (0.2 mm from GND pin 7), 45° up at 0.8 mm into the diode's cathode,
    1.0 mm on to the inductor. The FB resistor's pad sits 0.35 mm below the 0.5 mm stub.
  - VIN: pins 1/2 joined, 0.6 mm straight up into the input cap, two 0.6/0.3 VIN vias beside it.
    Input cap GND and diode anode joined by a 1.2 mm bar with two GND vias on it.
  - GND pins 3/5/7 run into the exposed pad (its 4 thermal vias reach the GND plane).
  - FB: pin 6 → bottom resistor (R2 / R6, GND via each) → top resistor (R3 / R5). R5's VCCIO via
    at (61.6, 104.6).
  - VCC sense: via at L1.2's bottom end, B.Cu over the VIN plane west along y 105.3 to R3 and east
    to U12 SENSE (via between U12's pin rows) and U9 VCC.
  - `VCCIO_EN`: U3 pin 4 → R4, U12 pin 1, TP14. U12 CT → C50 directly (2 mm).
  - U9: VIN via above pin 1, VCCIO via between the pin rows at x 61.0, GND via below pin 4.
  - Output side: C4 – L2 – C5 joined at 1.0 mm with two VCCIO vias; C2/C4/C5 GND vias.
  - D7's VIN end: 1.0 mm east and down x 53.7, past TP4, to two VIN vias at y 88.6 / 89.4.
    F1/D7/C67 joined on +5V with two +5V vias; J4 → D8 (`VIN_BENCH`) 1.0 mm, D8's VIN end two
    vias.
- [x] **Placement / routing: LEDs D3–D6** (2026-10-25; DRC clean, smallest clearance 0.238 mm,
      cathode track to the resistor's VCCIO pad). One column per LED along the top edge (LED
      y 26.6, 1K resistor y 29.0, BSS138 y 32.5). D3, D5, D6 and R28, R30, R31 turned 180°
      (silkscreen references left in place): anode and resistor now on the left (short vertical
      track), cathode on the right straight down into the drain, the resistor's VCCIO end on the
      right with a via below. Before, the cathode had to cross under the resistor to the drain, in
      D3's column through the CDONE track and via. D4 (NSTATUS on its cathode, no transistor)
      unchanged: anode down to R29, R29's VCCIO via above it. GND vias for the sources of Q4/Q6/Q7
      (Q4's between T_OE_N and CDONE's B.Cu run) and for R60/R61. D3/D5/D6 now show their cathode
      mark on the right, D4 on the left.
- [x] **Routing: remaining plane stubs** (2026-10-25). The board is now fully routed: DRC no errors,
      0 unconnected items, schematic parity clean (only the 2 known J2 silkscreen warnings).
      Smallest clearance of these stubs 0.169 mm (R37's GND stub to `T_NMI`).
  - GND vias beside the sources of Q1/Q2/Q3 and at R37/R38/R39 (R37's between `T_NMI` and
    `T_DD`, Q1's 0.3 mm below `C1P_NMI_N`).
  - C41's GND (over the B.Cu JTAG lanes): a track to C55's GND via instead of a via of its own.
  - J2: GND pin 5 tracked to the shell's THT tab; the inner SMD shell pads (x 85.0 / 87.0) tied
    to the outer ones (83.1 / 88.9), whose THT tabs reach the GND plane.
  - U10: GND via left of pin 1; VCCIO pins 3/4 joined, one via; all above y 61.9 (the SOT-23-5;
    re-routed for the SiT1602 on 2026-10-26, see "U10 → SiT1602" under "PCB layout: finishing").
  - SW1/SW2 GND vias east of the pads; R40, R25, R24 VCCIO vias (R24's between the B.Cu lanes
    x 78.75 and 80.35).
- [x] **Routing:** `CSI` (U1 pin 23 → R26 at U11's bottom) through the crowded corner below U11
      (C47, C51, TP7, C32's GND via). Done 2026-10-25 (DRC clean, smallest clearance 0.165 mm to
      C51.2), F.Cu only, 10.1 mm: west from pin 23 at y 54.53, up to y 54.13 between C32's GND via
      and C51 (over the C51.2 → via GND stub), across `T_PHI2`'s B.Cu diagonal, west at y 53.5
      between C47 and TP7 into R26.1 from below.
  - C47's GND via moved from below C47.2 (62.5 / 53.55, it closed the 0.35 mm gap to TP7) to its
    east side (63.35 / 52.525).
  - R26.2 tracked (0.3 mm) to C47's VCCIO track at (61.75 / 50.225); it was still open.
- [x] **Routing:** U1's top-right corner (2026-10-24, after Swap 5; DRC clean, smallest
      clearance 0.154 mm). The top-row pins 77–80 and 85/86 can only leave through the 1.3 mm gap
      between C30 and C37 and through two B.Cu lanes from the pocket under C19's VCC track:
  - C30's and C37's GND vias moved out of the gap ((80.9, 37.2) and (84.25, 38.06)).
  - `CDONE` keeps its run under the island but leaves through the gap on B.Cu at x 82.6
    (before: lane x 80.35), then west at y 33.5 as before.
  - `T_DBG3`/`T_DBG4`/`T_DBG1` (pins 77/78/79) on F.Cu up the gap (x 82.72 / 82.33 / 81.97),
    `T_DBG2` (pin 80) by a via in the pocket under C30 and B.Cu up x 81.45; all four turn east
    at y 35.05–36.55 into R56–R59, now stacked at x 93, y 31.4–36.2 above SW2 (silkscreen
    references hidden; their J5 sides are still open).
  - `T_USER_LED_1`/`_2` (pins 86/85): inward vias under the top pads, B.Cu north on the lanes
    x 78.75 / 80.35, vias, F.Cu to R60/Q6 and (east above Q6) to R61/Q7.
- [ ] **Plan: eastern half** (2026-10-24). One north–south channel east of the JTAG descent
      (x ≥ 99.4) and west of SW2/SW1/J5, y 45–90; B.Cu under it mostly free over VCCIO (J5 is
      through-hole, SW1/SW2 are SMD, so B.Cu passes under them):
  - Channel order west → east, all south-going on F.Cu: **RV JTAG** (U1 pins 55/56/62/63 =
    TMS/TDO/TDI/TCK since Swap 5, the same order as U7 pins 19/18/17 and 16), **SD** (pins
    65–68, 71 → R50–R54 → J3/U14 at the bottom right), **RXD/TXD** (pins 74/73). No crossings:
    RXD/TXD peel off west at y ≈ 64 on B.Cu (under the other two groups) to the column kept
    free at U7's top row; RV JTAG turns west into U7's right side; SD continues to the bottom
    right.
  - J5 lines: obsolete since 2026-10-25 — J5 moved to the top right next to R56–R59 and
    `T_DBG0`/R55 were removed (see "Spare FPGA pins").
  - `RESET` → SW1: B.Cu from R42 east under the channel, via at x ≈ 105.88, F.Cu north into
    SW1 pin 1.
  - U1's right side and the channel: done 2026-10-25 (item below). The CBUS pull-ups ended up
    between the TDI and TDO rows instead of above the RV JTAG rows.
  - Rejected: RXD/TXD ↔ `T_DBG1`/`T_DBG2` (on pins 55/56 their way south runs into the
    `T_CLK12M` loop, R27/R36, U10 and C66; U10 and C66 leave 0.3 mm).
  - Order: U1's right side and the channel (RXD/TXD, SD, RV JTAG), then `RESET` → SW1.
- [x] **Routing:** U1's right side and the eastern channel (2026-10-25; DRC clean except the 5 open
      SD ends below, smallest clearance 0.150 mm = the net-class clearance, at the 0.5 mm-pitch pin
      escapes and where TDO/TMS turn down side by side). All right-side signals on F.Cu, nested in
      pin order, no crossings:
  - Cap column at pins 60–75 re-spaced so the rows fit between the caps (C18 y 43.08, C36 46.58,
    C23 49.18, C35 51.13; C27 stays at 45.03); their GND vias moved from below pad 2 to beside it
    (x 89.8). C16 keeps one GND via ((89.22, 42.28) was in C18's way). C39 (1 µF VCCIO bulk) moved
    out of the fan to (93.5, 42.3), a via at each pad.
  - Rows top → bottom: `RXD`/`TXD` (y 43.86 / 44.26), SD from pins 71, 68–65, `T_RV_JTAG_TCK`/`TDI`
    (49.98 / 50.33), `CBUS2`–`CBUS0`, `T_RV_JTAG_TDO`/`TMS` (53.03 / 53.53, down at x 92.6 / 92.25
    to y 56.0 / 56.4, under R21).
  - SD series resistors in two staggered columns, rows 0.8 mm apart: R54 (CS), R52 (SCLK),
    R50 (DET) at x 92.8; R53 (DI), R51 (D0) at x 95.9.
  - CBUS pull-ups R23 / R22 / R21 stacked at x 95.5, y 51.9–55.1, between the TDI and TDO rows;
    VCCIO ends joined, one via at (97.15, 53.5).
  - `T_CLK12M` now runs straight out of pin 54 along y 54.03 to its lane at x 91.75, and TESTN
    (pin 53) runs under it into R27, moved to (89.4, 55.3) with its VCCIO via at (91.0, 55.3).
    TMS runs 0.3 mm beside the clock for about 6 mm.
  - Channel (F.Cu, 0.4 mm pitch, west → east): TMS 100.7, TDO 101.1, TDI 101.5, TCK 101.9,
    DET 102.3, D0 102.7, SCLK 103.1, DI 103.5, CS 103.9, TXD 104.3, RXD 104.7. Below C66 the nine
    RV JTAG / SD lines jog 0.6 mm west (staggered 0.15 mm, y 59.6–61.4). C66's GND via moved
    above its pad to (100.0, 57.6).
  - `BTNUSR1`: R35 / C42 moved out of the channel top to (101.0, 40.6) / (101.0, 42.2); its B.Cu
    now runs up x 102.775 to a via at (102.775, 42.9) above the RXD row, then F.Cu to C42.1, R35.2
    and SW2.1.
  - RV JTAG: west at y 86.75 / 87.25 / 87.75 into U7 pins 19 / 18 / 17, TCK at y 88.25 and
    diagonally into the inner end of bottom-row pin 16 (clear of pin 15's GND via). C57's GND via
    moved beside its pad to (96.5, 86.0).
  - `RXD`/`TXD`: vias at (105.0, 63.0) / (104.3, 62.4), B.Cu west at y 63.0 / 62.4 under the channel,
    U10 and TP16, down x 89.6 / 89.0 east of `T_CLK12M`'s via, west at y 65.2 / 64.6, north on
    x 86.95 / 86.3 to vias in the C59/C63 gap at (86.95, 76.28) / (86.3, 76.75), F.Cu into U7
    pins 38 / 39. Every B.Cu run over VCCIO.
  - SD continues from the channel's end at y 89.0 (x 101.7–103.3) into the J3 corner (next item).
  - Silkscreen references of R53, R22 and C42 hidden (they overlapped).
  - `RESET` → SW1 routed 2026-10-25 along the east edge (see the `RESET` item). U10's pins 1
    (GND) and 3/4 (VCCIO, with C66.1) got their vias on 2026-10-25 (see "Routing: remaining
    plane stubs"), above y 61.9.
- [x] **Placement / routing: J3 corner** (2026-10-25; DRC clean, smallest clearance 0.175 mm,
      DI's lower via to U14 pin 1). The SD lines arrive from the channel in J3's pin order (DET, D0,
      SCLK, DI, CS = J3 pins 9, 7, 5, 3, 2) and fan out without crossings. With four lines passing
      U14, only three can reach a TVS pin on F.Cu, so DI takes a B.Cu hop:
  - U14 rotated 180° at (101.0, 93.8), pin map unchanged. D0 passes west and touches pin 6, SCLK
    runs through the 0.95 mm gap under the body and touches pin 4's inner end, CS passes east and
    touches pin 1, DI touches pin 3 from above at a via and crosses under U14 on B.Cu to a second
    via above J3.3. Pin 2's GND via between pin 2 and CS (103.2, 93.8), pin 5's VCCIO via west of
    it (98.825, 93.8).
  - Pull-ups: R47 (DET) west of DET's drop, R15 (D0) and R48 (DAT1) in the pocket between the DET
    and D0 drops on one shared VCCIO via, R14 (SCLK) above U14 with its VCCIO end tracked to pin
    5's via, R12 (CS), R13 (DI, reached by a B.Cu branch from DI's upper via), C70 and R49 (DAT2) in
    a column east of CS (x 105.6) with their VCCIO vias at x 107.25.
  - C68 (10 µF) and C14 (100 nF) for the card supply beside that column (x 108.55), on the column's
    VCCIO vias and their own GND vias: about 8 mm from J3.4 through the planes, since the pocket at
    J3.4 has room only for its VCCIO via.
  - J3.4 VCCIO and J3.6 GND: a via right above each pad; J3's other GND pads (shell, DET_A) each
    got a GND via outside the footprint's keepouts.
  - Silkscreen references of U14, R12, R14 and R15 hidden; R46's moved above-left of its pads.
  - Lengths U1 → J3: SD 62–66 mm (DI with 3 vias), well inside SPI timing at 25 MHz.
  - Left free: `FT_RESET_N` from U7 pin 14 along y ≈ 90.9 to TP15/R46.2, and `Net-(R44-Pad2)` from
    R46.1 down x ≈ 92.6 (between TP15 and R47's via) to R44/R45. Both routed 2026-10-25 on F.Cu,
    no vias (DRC clean, smallest clearance 0.20 mm, R44 net to TP15):
    - `FT_RESET_N` (8.2 mm): pin 14 down to y 90.9 under the pin row, east with a stub into
      TP15, 45° up to y 89.675 and into R46.2.
    - `Net-(R44-Pad2)` (19.3 mm): R46.1 west, down x 92.55 between TP15 and R47's VCCIO via, a
      jog to x 92.2 west of R47.1, south to y 105, into R45.1 and on to R44.2.
- [x] **Routing, U1 right side pins 51–59:** plan them as a group (done 2026-10-25, see "Routing:
      U1's right side and the eastern channel"). Their resistors to the right
      are not in pin order, so several nets must cross:
  - **TESTN** (pin 53 → R27.1 at 92.675 / 56.5) is cut off by `T_CLK12M` (pin 54 → lane x 91.75
    → R36.2, routed in `5eb0246`): the clock pin sits above TESTN's, but R36 sits below R27.
    TESTN is a static configuration pin: give it a via and a short B.Cu hop under the clock, or
    move R27 to a spot on TESTN's side. Done: the clock now leaves pin 54 straight east, and R27
    moved to TESTN's side, under it.
  - **CBUS0** (pin 57 → R21.1 at 90.925 / 54.75) goes down across the rows of pins 55/56, which
    since Swap 5 carry `T_RV_JTAG_TMS`/`TDO` east into the channel: R21 moves above (east-half
    plan). R56/R57 (`T_DBG1`/`T_DBG2`) are no longer here. Done: R21–R23 sit between the TDI
    and TDO rows.
  - **Corner pins 51/52** (since Swap 2 `T_DBG0` / `BTNUSR1`): routed 2026-10-24. `T_DBG0` from
    pin 51 down between C15's pads at x 86.25, a 45° jog to x 86.0 between C38's pads and its two
    vias, into R55.1 (87.5 / 63.675), no via (10.4 mm). `BTNUSR1` from pin 52 to a via in the
    pocket at (87.17, 55.6), B.Cu along y 56.4 above TP2 and up x 102.775 to a via at
    (102.775, 45.4), F.Cu to C42.1 and on to SW2.1, plus R35.2 → SW2.1 (SW2's pads are SMD, so
    B.Cu cannot end on them); since 2026-10-25 the via is at (102.775, 42.9), with R35/C42 moved
    above the channel. `T_DBG0` and its track were removed on 2026-10-25 (pin 51 unused).
- [x] **Gateware / Interface Designer (`fpga/`):** the address bus on U1 bank B is now
      (pin, GPIO = net; since Swap 2): 29 GPIOB_TXP01 = T_A2, 30 GPIOB_TXN01 = T_A1,
      32 GPIOB_TXP04 = T_A15, 33 GPIOB_TXN04 = T_A0, 35 GPIOB_TXP07 = T_A14,
      36 GPIOB_TXN07 = T_A3, 37 GPIOB_TXP10 = T_A13, 38 GPIOB_TXN10 = T_A4,
      40 GPIOB_RXP00 = T_A12, 41 GPIOB_RXN00 = T_A5, 43 GPIOB_RXN03 = T_A11,
      44 GPIOB_RXP03 = T_A6, 46 GPIOB_RXP06 = T_A10, 47 GPIOB_RXN06 = T_A7,
      48 GPIOB_RXN09 = T_A9, 49 GPIOB_RXP09 = T_A8: all 16 on U1's bottom edge in U6's pin order,
      so the lines nest without crossings. The data, PHI2 and RW pins on U1 are unchanged.

## PCB layout: finishing (after routing)

- [x] **Teardrops** on vias and through-hole pads only (J1, TP1–TP9, J4, J5). Not on the 0.5 mm-pitch
      SMD pads (U1, U7, U6, U11: no gain, the extra copper eats the clearance to the neighbour pin's
      track) and not on the USB pair. At J1 the 0.3 mm tracks pass between the pins with about
      0.09 mm to spare under the 0.28 mm PTH-pad-to-track rule: check that no teardrop reaches
      toward such a track. Done 2026-10-25: 405 teardrops (375 on vias, 22 on J1, 3 on J5,
      5 on test loops; Pcbnew skips items whose track is too wide for the pad or where there is no
      room), DRC clean, 0 unconnected.
  - KiCad 9 enables teardrops per pad / via (the Board Setup page only holds the shape
    parameters: 50 % / 1 mm length, 100 % / 2 mm width, 90 % track-width limit). Enabled by
    script on all vias and the round/oval THT pads except J2's shell; off on all SMD pads and the
    rectangular J4.1 / J5.1. The teardrop zones themselves are only generated in Pcbnew (Fill All
    Zones, B); the Python API cannot create them.
  - Removed again on J1 pins 22, 24–27, 32, 35, 36 (pad flag off too, so a refill does not bring
    them back): their teardrops came 0.151–0.247 mm from a track passing between the pins. The
    other 22 J1 teardrops keep ≥ 0.28 mm. Elsewhere teardrops go down to the 0.15 mm net-class
    clearance (they fill like zones).
- [x] **Ordering: hand-soldered parts out of JLCPCB's BOM and CPL** (2026-10-25). JLCPCB places only
      SMD parts; the THT parts are soldered by hand and bought separately. Symbols `in_bom no`,
      footprints "Exclude from BOM" + "Exclude from position files" (netlist and ERC unchanged):
  - J1 — Preci-Dip 123-83-640-41-001101 (wire-wrap DIP-40 socket, C1P bus; until 2026-10-29
    Mill-Max 126-43-640-41-002000, then for a day 2 × Samtec ESQ-120-14-T-S)
  - J4 — Würth Elektronik 61300211121 (WR-PHD 1×2 pin header 2.54 mm, bench supply)
  - J5 — Würth Elektronik 61300511121 (WR-PHD 1×5 pin header 2.54 mm, FPGA debug)
  - J1/J4/J5 carry `Manufacturer` / `MPN` fields since 2026-10-25 (the headers: 3 mm tails below
    the board, 6 mm mating pins). A full BOM including these parts:
    `kicad-cli sch export bom --include-excluded-from-bom --fields
    'Reference,Value,Footprint,Manufacturer,MPN,LCSC,${QUANTITY}' --group-by
    'Value,Footprint,MPN,LCSC' -o <scratch>/bom_full.csv c1p_floppy.kicad_sch` (its TP10–TP16 rows
    are bare pads, not parts).
  - TP1–TP9 — Keystone 5002 (white, since 2026-10-30; see "BOM" under "Test points")
  - The SMD pads TP10–TP16 were already excluded (no part).
  Without the flags, Fabrication Toolkit would have listed TP1–TP9 with their `MPN` as
  part number (its fallback when `LCSC` is empty).
- [x] **Fabrication outputs** with the KiCad plugin **Fabrication Toolkit** (bennymeg, Plugin and
      Content Manager): Gerbers, BOM, CPL and a zip for JLCPCB in one step; it reads the `LCSC`
      field and corrects rotations to JLCPCB's conventions (per-part override: field
      `FT Rotation Offset`). Writes into `pcb/production/` (ignored); its settings
      `pcb/fabrication-toolkit-options.json` are tracked (auto zone fill and auto rotation on).
      The zip is named `${TITLE}_${REVISION}.zip` since the board has a title block
      (`C1P_Floppy_Disk_Emulator_and_RAM_Extension_1.0.zip`). The plugin (`process.py`,
      `generate_gerber()`) overrides the board's mask settings before plotting (expansion 0.05 mm,
      mask-to-copper clearance 0.005 mm, minimum mask width 0) and does not restore them
      (`settings = original_settings` only rebinds a name), so a run leaves the board dirty and a
      save writes `solder_mask_to_copper_clearance: 0.005` to `.kicad_pro`. Committed that value
      on 2026-10-25 so runs leave no diff (a DRC-only setting; DRC clean). The mask Gerbers are
      unaffected (identical to a `kicad-cli` export with expansion 0).
      First run checked 2026-10-25:
  - Zip: 4 copper layers, masks, paste, silkscreen, outline, PTH/NPTH drill with maps. Geometry
    identical to a `kicad-cli` export of the committed board, except the silkscreen, from which
    the plugin subtracts the pad openings. Drill file = the board's holes (303 vias, J1 40 ×
    1.1 mm, TP1–TP9/J4/J5 16 × 1.0 mm, J2 2 holes + 2 slots); NPTH empty (no unplated holes).
  - BOM: 155 parts in 40 rows, all with LCSC numbers matching the board; the 12 hand-soldered
    parts absent, J2/J3 present. C15850 appears in two rows (values "10µF" and "10µF X5R 25V").
  - Fixed 2026-10-26: JLCPCB's BOM step flags parts that are matched on several lines ("Multiple
    lines in the BOM have been matched to the same part") and leaves them unticked. The plugin
    groups by footprint + Value + LCSC (`process.py`), so one LCSC part needs one Value:
    C67/C68 → `10µF` like C11/C15/C16 (the longer `10µF X5R 25V` does not fit between C15 and C16;
    X5R 25V is in MPN/LCSC), SW1 `CRST` / SW2 `SW_Push` → `RS-282G05A3`, SW1's function kept in a
    visible `Function` field (`CRST`; on the board hidden on F.Fab). The plugin's CLI on a scratch
    copy: 38 rows, 155 parts, no LCSC number on two rows, positions unchanged. Keep it that way
    for new parts: give every part of one LCSC number the same Value.
  - CPL: the same 155 parts, all top, at the footprint origins (J2/J3 within 0.2 mm of their pad
    centre). Rotated by the plugin: SOT-23 family 180° (Q1–Q7, U8, U9, U10, U12–U14), QFP / TSSOP
    / MSOP 270° (U1, U7, U6, U11, U2, U3).
- [x] **Board identification** (2026-10-25): F.Silkscreen text `C1P Floppy  Rev ${REVISION}`
      (1.5 / 0.2 mm) along the bottom edge between J4 and J2 (x 39.2–63.3, y 110.6–113.1; moved 2 mm right for H2 on 2026-10-25); the
      revision comes from the board's title block, which now matches the schematic's (title, rev
      1.0, date, company, comment). New revision: change Rev in both title blocks (Pcbnew and
      Eeschema: File → Page Settings), then rerun Fabrication Toolkit. No order-number placeholder:
      JLCPCB's quote form (2026-10-25, "Mark on PCB") adds no mark by default ("Remove Mark"
      preselected; optional 2D barcode / serial number at a solid square you place), so a
      `JLCJLCJLCJLC` text would be printed literally; the one added earlier was removed in
      `3b4e828`. Production files must be regenerated after that commit.
- [x] **J4 polarity mark** (2026-10-31): F.Silkscreen `+` (1.0 / 0.15 mm) at (33.02, 106.1) above
      pin 1 (`VIN_BENCH`), since the fitted header hides the square pad. It is board text, not part
      of the footprint, so it does not move with J4, and there is no `lib_footprint_mismatch`.
      J4's F.Fab `Value` field is hidden on the board and keeps its text for parity. DRC 0.
- [ ] **Rerun Fabrication Toolkit before the order:** `production/` is from 2026-10-26, older than
      the board commits of 2026-10-29/30 and the J4 `+`.
- [x] **Via hole size vs. JLCPCB price** (quote form, 2026-10-25): via holes below 0.3 mm count as
      "high precision": for 5 bare boards €7.13 → €40.96 (min via hole 0.2/0.25 mm: via size
      €15.54, forced 4-wire Kelvin test €15.18, forced TG155 €3.11). The board's 285 vias are
      0.45/0.2 mm. Decide: pay, or drill them at 0.3 mm (0.45/0.3 = JLCPCB's standard 0.3 mm
      via, "0.4/0.45 mm"): copper unchanged, ring 0.125 → 0.075 mm, so the via annular-ring
      minimum in Board Setup (0.125 mm, `.kicad_pro`, KiCad fully closed) drops to 0.075 mm; hole
      clearances still hold (≥ 0.15 mm copper gap + 0.075 mm ring ≥ the global 0.2 mm). The
      0.6/0.3 and 0.8/0.4 vias are standard already. Also in the form: LeadFree HASL (default is
      with lead), "Specify Stackup: Yes" with JLC04161H-7628, via covering "Plugged".
  - Decided 2026-10-25: drill at 0.3 mm. Applied to the board and `.kicad_pro` (not committed
    yet): 285 vias 0.45/0.2 → 0.45/0.3; via annular-ring minimum 0.125 → 0.075 mm; via preset and
    the Plane / USB net-class vias 0.45/0.3. Two vias moved so their larger holes keep ≥ 0.2 mm
    hole to hole: U7 pin 11's GND via 0.15 mm up to (87.35, 88.1), U1 pin 75's VCC via 0.2 mm up
    to (82.22, 44.33); teardrops regenerated in Pcbnew. DRC 0, ERC 0, schematic parity clean.
    Margins for the 0.45 mm vias: hole to other copper ≥ 0.225 mm (was 0.275), hole to hole
    ≥ 0.284 mm (was 0.293).
  - Why a 0.075 mm ring is fine: it is JLCPCB's recommended size for a 0.3 mm via (minimum
    0.4 mm diameter = 0.05 mm ring); the ring absorbs drill position error, and a breakout would
    weaken mainly the track-to-via junction, which the teardrops reinforce. The 0.125 mm ring was
    only a side effect of the 0.2 mm holes.
  - Why it came up: the 2026-10-21 rules came from jlcpcb.com/capabilities, which lists what can
    be made (0.2 mm via holes on 4 layers), not what costs extra; `pcb/CLAUDE.md` called them
    "limits at standard price" without a check against the quote form.
  - Accepted in JLCPCB's quote form 2026-10-25: the regenerated zip (298 holes of 0.3 mm, no
    0.2 mm holes) loads as a 4-layer 90 × 80 mm board with "Min via hole size" at
    0.3 mm/(0.4/0.45 mm) by default and no high-precision note; €7.13 for 5 bare boards. JLCPCB's
    engineering review only follows an order ("Confirm Production file: Yes" shows their
    processed files before production).
- [x] **Tooling holes for SMT assembly** (2026-10-25): JLCPCB's "Added by JLCPCB" puts two
      1.152 mm holes in opposite corners wherever it finds room, "If there isn't enough room, holes
      may go in a copper area" (their instruction, jlcpcb.com/help/article/How-to-add-tooling-holes-
      for-PCB-assembly-order). So the board has its own: project footprint
      `c1p_floppy:ToolingHole_JLCPCB_1.152mm` (NPTH 1.152 mm, mask expansion 0.148 mm, pad
      clearance 0.5 mm, board-only, excluded from BOM and position files), H1 top right at
      (108.48, 26.13) and H2 bottom left at (37.30, 112.40), the only two opposite corners with room
      (J1 and J3 take the others). Hole edge to outer-layer copper: H1 > 3 mm, H2 2.47 mm (D8); inner
      planes pulled back 0.5 mm; to the board edge 1.42 / 1.15 mm. The board text moved 2 mm right so
      H2 clears J4's label. DRC 0. In the quote form: "Tooling holes: Added by Customer" (accepted,
      no price change); the zip's NPTH drill file holds exactly these two holes.
- [x] **JLCPCB quote settings** (reference, collected 2026-10-26 from the items above): a new Gerber
      upload resets the form to its defaults, even on an existing quote, so set these again each time.
      Expect about €7.13 for 5 bare boards; much more means a wrong setting (usually the via hole).

      | Field | Setting |
      |---|---|
      | Layers / dimensions | 4, 80 × 90 mm (detected from the zip) |
      | PCB thickness | 1.6 mm |
      | Specify stackup | Yes, JLC04161H-7628 (1 oz outer, 0.5 oz inner; the USB pair's 90 Ω) |
      | Surface finish | LeadFree HASL (the default is HASL with lead) |
      | Via covering | Plugged ("Tented" is not offered) |
      | Min via hole size | 0.3 mm / (0.4/0.45 mm), the default; smaller is "high precision" |
      | Mark on PCB | Remove Mark (preselected; the board has no `JLCJLCJLCJLC`) |
      | Tooling holes | Added by Customer (H1/H2) |
      | Confirm production file | Yes |

      Not recorded yet: solder mask and silkscreen colour, impedance control. Add them here after
      the next quote. Assembly: upload `bom.csv` and `positions.csv` from `pcb/production/`.
- [x] **U10 → SiT1602 (3.2 × 2.5 mm)** (2026-10-26; DRC 0, 0 unconnected, parity clean): new
      footprint in the old place, at (95.645, 59.48) turned 180°, so OE (pad 1, top right) and VDD
      (pad 4, bottom right) face C66 and GND (pad 2) and OUT (pad 3) face R36. Pads 1/4 joined at
      x 96.745 and tracked to C66.1 (y 58.53) and the existing VCCIO via (97.4, 59.55), 0.9 mm from
      VDD. C66 reaches VDD through pad 1 (3.6 mm instead of 1.9 mm); C66 next to pad 4 would collide
      with the track bundle at x ≈ 100.2. GND: new via (94.545, 57.35) above pad 2; the old via
      (93.85, 60.9) and its teardrop are gone. OUT: pad 3 west at y 60.43, then 45° into R36.1.
      Silkscreen reference moved to x 98.4, clear of the new outline.
  - [x] Pcbnew: add the missing teardrop on the new GND via (scripts cannot generate teardrops),
        then DRC. Done 2026-10-26 by hand (via properties); DRC 0.
  - [x] Fabrication Toolkit run again (2026-10-26): U10 in `bom.csv` as C830041, in
        `positions.csv` at (95.645, 59.48) with rotation 180 (no plugin rule for this footprint,
        nor for any oscillator or crystal).
  - [ ] **U10 orientation at JLCPCB:** the placement preview (2026-10-26) shows only a placeholder
        for C830041 (no 3D model) at the right position, so it cannot confirm the rotation. A
        wrong one is fatal: turned 180°, GND (pin 2) lands on a VCCIO pad. When ordering the PCBA,
        ask JLCPCB to confirm the placement (if the form offers it) and state in the remark: pin 1
        (OE) = top-right pad, at the corner of the L-shaped silkscreen mark; pin 3 (OUT)
        bottom-left toward R36. If JLCPCB rotates it, add an `FT Rotation Offset` to U10.
        - No compatible part with a preview model: no SiTime 12 MHz part has an EasyEDA footprint
          (C830041 and LCSC's alternatives SiT1602BI-…, MSTM MST8011), and the 3225 oscillators that
          have one fail or do not prove ±30 ppm (YXC OT…-12M and SJK 3N12000G33YC: ±10 ppm at
          25 °C + ±20 ppm over temperature + aging; JGHC O3212000153350 C437123: "±25 ppm" with no
          definition on a one-page datasheet, part number ending in 50).
        - Indirect check (2026-10-26): with C437123 (same SMD3225-4P package and pinout, has a model)
          temporarily selected for U10 in the BOM step, the preview shows pin 1 top right at
          rotation 180, as the board needs. Evidence for JLCPCB's convention for this package, not
          proof for C830041 (U8 and U13 share a footprint but needed different corrections), so the
          confirmation at order time stays. C830041 must be selected again for the order.
- [ ] **JLCPCB placement preview** after upload: check pin 1 / polarity of the parts the plugin did
      not rotate, D1, D2, D7, D8 (project footprint `D_SOD-123FL_onsemi`), the LEDs D3–D6 (D3, D5,
      D6 turned 180° on the board), J2, J3, SW1, SW2, U15 (C23654, added 2026-10-26), and of the
      corrected U1, U7, U6, U11. Fix a wrong one with an `FT Rotation Offset` field on its symbol
      and run the plugin again.
      First check (2026-10-25, BOM with U1, U6, U11, U10 on "Do not place"): Q1–Q4, Q6, Q7,
      D1–D8, U2, U3, U8, U9, U12, J2 (opening to the edge, VBUS top left), J3 (slot to the edge)
      and SW1/SW2 (no polarity) right. **U7, U13 and U14 were 90° off**: U7's pin-1 dot top left
      instead of bottom left; U13/U14's model leads crossways to their pads, pin-1 dot bottom right
      instead of top right (U13) and bottom left instead of bottom right (U14). The plugin
      corrects per footprint name, but JLCPCB's model orientation depends on the LCSC part: U8
      (C190271) and U13 (C7519) share `SOT-23-6` and CPL rotation 90, only U8 fits. Fixed with
      `FT Rotation Offset` = 90 (counter-clockwise) on U7, U13 and U14, in the schematic and on
      the board, so CPL rotations U7 0 → 90, U13 90 → 180, U14 0 → 90.
      - [x] Run Fabrication Toolkit again, upload the new CPL, check U7, U13, U14 in the preview
            (2026-10-25: all three right).
      - [ ] After the pre-order, select U1, U6, U11 again and check them and U10 (SiT1602 since
            2026-10-26): U7 shows that the
            generic LQFP correction can be wrong for U1, TSSOP for U6/U11.

## PCB layout: FPGA pin swaps

The compiled design (`fpga/`) checks the current U1 pinout. Swapping U1 pins to ease routing is
fine within these rules:

- [ ] **Fixed pins:** `T_CLK12M` stays on pin 54 (GPIOR_157_PLLIN, PLL_BR0 reference); the
      configuration pins stay where they are; pins 8, 14 and 88 stay unassigned; pins 18, 19,
      22 and 26 stay without copper (internal flash, see "Internal SPI flash" below).
- [ ] **PHI2 on a clock pin:** `T_PHI2` stays on a `CLK` pin (now pin 7, GPIOL_24_CLK0), so the
      gateware can use PHI2 as a global clock later. Other CLK pins: 5, 51, 52, 65, 66.
- [ ] **Bank B outputs:** at most 16 outputs/bidirectional pins on the GPIOB (LVDS as GPIO) pins
      (T20 data sheet, switching noise); the address bus there is input only.
- [ ] **After every swap:** update the schematic, export a netlist, move the pin in the Interface
      Designer, compile (`efx_run --prj c1p_floppy.xml -f compile`) and run
      `fpga/tools/pincheck.py`; it must report 0 mismatches.
- [x] **Swap 1** (2026-10-22, for routing): `T_IRQ` from pin 99 to pin 98 (GPIOL_53_CDI10),
      `T_NMI` from pin 98 to pin 99 (GPIOL_54_CDI11); same bank 1D_1E, both plain outputs.
      Schematic labels at U1 swapped (netlist: only U1.98/U1.99 change nets), board pads updated
      (parity with the schematic clean), `fpga/c1p_floppy.peri.xml` updated; compile passes with
      timing met (worst slack +1.09 ns), `pincheck.py` 0 mismatches.
- [x] **Swap 2** (2026-10-24, for routing): `T_A8`/`T_A9` sat on U1's right-side pins 52/51 in a
      corner boxed in by C15/C38/C25, the clock and the VCC trunk, while `BTNUSR1` (pin 35) and
      `T_DBG0` (pin 37) sat inside the address fan and could not get out on F.Cu. Now all 16
      address lines are on the bottom edge 29–49 in U6's order (map under "Gateware / Interface
      Designer" above), `T_DBG0` → pin 51 (GPIOB_CLKP0), `BTNUSR1` → pin 52 (GPIOB_CLKN0, the
      static input next to TESTN, two pins from the PLL input 54). Schematic: 14 labels at U1
      renamed (netlist: only U1 pins 35–52 change nets, ERC unchanged), board pads updated
      (parity clean, none of the nets had tracks), `c1p_floppy.peri.xml`: 12 `t_a[..]` and
      `btn_usr1_n` moved with the Interface Designer API; compile passes with timing met (worst
      slack +0.88 ns), `pincheck.py` 0 mismatches. Bank-B outputs unchanged.
- [x] **Swap 3** (2026-10-24, for routing): U11's A side carries D4, D5, D2, D6, D3, D7 top to
      bottom, U1's left side had D4, D5, D6, D7, (PHI2), D3, D2: six crossings. Now `T_D2` → pin 4
      (GPIOL_32), `T_D6` → pin 5 (GPIOL_31), `T_D7` → pin 10 (GPIOL_20); `T_D4`/`T_D5`/`T_D3` and
      `T_PHI2` (pin 7, CLK) unchanged. Schematic: 3 labels at U1 renamed (netlist: only U1.4/5/10
      change nets, ERC unchanged), board pads updated (parity clean, no copper on these nets),
      `c1p_floppy.peri.xml`: `t_d[2]`/`t_d[6]`/`t_d[7]` moved with the Interface Designer API
      (rotated without a spare pin: pin 14 belongs to the `spi_flash` block); compile passes with
      timing met (worst slack +0.99 ns), `pincheck.py` 0 mismatches.
- [x] **Swap 4** (2026-10-24, for routing): `T_D0` → pin 89 (GPIOL_72), `T_D1` → pin 87
      (GPIOL_73). Both cross the T_DD/T_NMI/T_IRQ band on B.Cu; on U11 D0 sits above D1, and in the
      pocket at pins 87–89 the via above pin 89 is the upper one, so with D1 on 89 the two B.Cu
      runs crossed. Schematic: 2 labels at U1 swapped (netlist: only U1.87/U1.89 change nets, ERC
      unchanged), board pads updated (parity clean), `c1p_floppy.peri.xml`: `t_d[0]`/`t_d[1]` moved
      with the Interface Designer API; compile passes with timing met (worst slack +1.90 ns),
      `pincheck.py` 0 mismatches.
- [x] **Swap 5** (2026-10-24, for routing): RV JTAG off U1's top row, whose corner (pins 77–80,
      85/86, boxed in by C30/C37 and C19's VCC track) cannot pass six signals, and onto right-side
      pins that face the eastern channel, in U7's order: `T_RV_JTAG_TMS` → pin 55 (GPIOR_155),
      `TDO` → 56 (GPIOR_154), `TDI` → 62 (GPIOR_133), `TCK` → 63 (GPIOR_132); the top row takes
      `T_DBG1` → 79, `T_DBG2` → 80, `T_USER_LED_2` → 85, `T_USER_LED_1` → 86 (slow or unused
      signals that tolerate the corner's vias). Schematic: 8 labels at U1 (netlist: only these
      8 U1 pins change nets, ERC unchanged), board pads updated (parity clean),
      `c1p_floppy.peri.xml`: 6 instances moved with the Interface Designer API (`t_dbg*` are not
      in the design yet); compile passes with timing met (worst slack +1.05 ns), `pincheck.py`
      0 mismatches.
- [x] **Swap 6** (2026-10-25, for J5's pin order): the `T_DBG` lines reach R56–R59 in pin order
      80, 79, 78, 77, so `T_DBG1` ↔ `T_DBG2` and `T_DBG3` ↔ `T_DBG4` swapped at U1: 80 = `T_DBG1`,
      79 = `T_DBG2`, 78 = `T_DBG3`, 77 = `T_DBG4`, and J5 pins 1–4 read `T_DBG1`–`T_DBG4` without
      crossings. Done together with removing `T_DBG0`/R55 and J5 → 1×5. Schematic: 4 labels at U1,
      `T_DBG0` labels, R55 and its wires removed, no-connect on pin 51, J5 symbol `Conn_01x05_Pin`
      (netlist diff: only these changes; ERC unchanged, 6 excluded, 0 active). Board: pad nets,
      R56↔R57 and R58↔R59 traded places so each sits on its existing trace, J5 replaced; DRC with
      parity clean. No gateware change (the `T_DBG` pins are not in `c1p_floppy.peri.xml`).

## Follow-ups from earlier fixes (outside the schematic)

- [ ] **FT4232H EEPROM (U8):** configure for self-powered operation (e.g. with FT_PROG); the
      FT4232H is now held in reset via VBUS when no USB host is connected (H3).
- [ ] **Efinity board profile:** copy `fpga/c1p_floppy_ft4232h.json` to
      `$EFINITY_USER_DIR/pgm/boards/` and select "C1P Floppy Board (FT4232H)" in the Programmer; once
      U8 has a product name, add a matching `"desc"` pattern so it is picked automatically (H5).
- [x] **Gateware (`fpga/`):** PLL reference clock = 12 MHz on GPIOR_157_PLLIN (U1 pin 54),
      e.g. M = 50, N = 1, O = 2, C = 15 for 20 MHz; turn off `is_bypass_lock` so the SoC waits for PLL
      lock (C1). Drive `T_DD`, `T_IRQ`, `T_NMI`, `T_OE_N` actively, never as floating inputs (C3).
- [ ] **Programming tools on FT4232H channel B:** any non-Efinity tool (e.g. OpenOCD for the FPGA
      JTAG) must leave BDBUS5/BDBUS6 (CRESET_N, SS_N) as inputs (H5).
- [x] **FT4232H channel B: CRESET_N off DTR#** (2026-10-26). After reset the FT4232H is in UART
      mode, where BDBUS4 is DTR#, an output: any program that opened channel B's serial port
      (`ttyUSB1`; ModemManager, IDE port scans, a wrong port number) asserted DTR and held the FPGA
      in reset through R42. CRESET_N moved to BDBUS5 (pin 32, R42) and SS_N to BDBUS6 (pin 33,
      R43); DSR# and DCD# are inputs in UART mode, so no channel B mode drives either line.
      BDBUS4 is unconnected. BDBUS6 alone for CRESET_N would have needed two vias: pin 33 is the
      corner pin of U7's top row, and R43 with its track sat between it and R42. Board: 7 F.Cu
      segments, no part moved; netlist diff exactly the three pins, ERC unchanged, DRC 0 with
      parity. `fpga/c1p_floppy_ft4232h.json`: `"CRESET_N": "FTDI_BDBUS5"`, `"SS": "FTDI_BDBUS6"`
      (the Programmer's parser `FTDI_([ABC])DBUS(\d)` takes any bit).
- [x] **FT4232H channel A: RV JTAG TDO through a tri-state buffer** (2026-10-26). In UART mode
      (the FT4232H's state after every reset; the EEPROM cannot change it, DS 4.6) ADBUS2 is RTS#,
      an output, and the soft TAP drives `T_RV_JTAG_TDO` as a plain output: both drove the line
      whenever USB was plugged in and OpenOCD was not running. MPSSE reads TDO only on ADBUS2, so
      no pin swap helps. Same scheme as the Xyloni's SN74LV244A (enable on an input-in-UART-mode
      pin with a pull-up): **U15** SN74LVC1G125DBVR (C23654, Extended), A = `T_RV_JTAG_TDO`
      (U1 pin 56), Y = `FT_RV_JTAG_TDO` (U7 pin 18), /OE = `FT_RV_JTAG_OE_N` from U7 pin 22
      (ADBUS5, DSR#) with **R62** 10K to VCCIO, so the buffer is off until OpenOCD drives ADBUS5
      low; **C71** 100 nF. ADBUS7 avoided: Efinity's programmer drives it in SPI mode (Xyloni
      fix). Board: U15 (106.5, 85.5), R62/C71 above it, east of the RV/SD channel; TDO row cut by
      vias at (97.4, 87.3) (FTDI side) and (98.9, 87.3) (FPGA side), B.Cu east under the channel;
      /OE from pin 22 between C58/C57 to a via (97.6, 85.25), then B.Cu. TDO's FTDI-side row
      87.25 → 87.3 and TDI 87.75 → 87.85 for the via clearance (0.225 mm). Netlist diff exact,
      ERC unchanged, DRC 0 with parity. Considered instead: a 1K series resistor in TDO (only
      limits the current) or a tri-state TDO in the gateware (every bitstream must carry it).
  - [x] Pcbnew: generate the teardrops of the 10 new vias (Fill All Zones, B; the teardrop flag
        is set by script, which cannot create the teardrop zones), then DRC. Closest spot: the
        TDO vias (97.4, 87.3) / (98.9, 87.3), 0.225 mm from the TMS and TDI rows. Done
        2026-10-26: 405 → 421 teardrops, DRC 0, schematic parity clean.

## Gateware: first compileable design (fpga/, 2026-10-20)

`top.vhd`, `c1p_bus_monitor.vhd`, `c1p_floppy.peri.xml` and `c1p_floppy.sdc` compile to a
bitstream; the compiled pinout matches the schematic netlist for all 42 assigned pins.

- [x] **Sapphire memory map:** external memory interface off (`DDR = 0`), 48 KB on-chip RAM;
      firmware runs from on-chip RAM (boot case B). The SoC now uses 114 of 204 RAM blocks
      (with SPI1), leaving 90 blocks (~45 KB) for the C1P RAM extension and other gateware.
- [ ] **RISC-V debug:** the Sapphire uses its soft TAP (`SOFT_TAP = 1`) on `T_RV_JTAG_*` =
      FT4232H channel A (ADBUS0–3). The IDE's launch `c1p_floppy_softTap.launch` uses the
      generated `external.cfg`, which targets an FT232H (`0x0403 0x6014`, no channel): add a
      board adapter config in `fpga/firmware/` (`ftdi vid_pid 0x0403 0x6011`, `ftdi channel 0`,
      `ftdi layout_init 0x0008 0x002b`, device description per U8) and point the launch's
      OpenOCD options at it instead of `external.cfg`. TCK (pin 63 since Swap 5, pin 79 before) is not a
      GCLK pin; Efinity routes it as a fabric clock, timing is met at the 10 MHz constraint.
      `layout_init` direction 0x002b includes ADBUS5 as an output driven low: it enables U15, the
      TDO buffer (2026-10-26); without it OpenOCD reads TDO as constant high.
- [ ] **First firmware / bring-up:** with the C1P running, read `c1p_bus_monitor` at APB slave 0
      (`0xF8100000`: LIVE, `+4` LAST, `+8` COUNT) and check every address and data line,
      PHI2 and RW.
- [ ] **Floppy emulator** (plan: `fpga/floppy_emulator.md`, 2026-10-27): decide the drive types
      (5.25″ / 8″), the first image formats and whether the PIA IRQ option (`T_IRQ` / `T_NMI`)
      is needed. 610 decode, port bits, drive select, ACIA clocking, DCD/CTS and IRQ wiring were
      checked against the 610 schematic on 2026-10-27; still open: PB6 (low current or motor
      on), PA3, the 600's φ2 frequency (the bit clock is φ2 ÷ 8).

## Internal SPI flash in user mode (scratchpad test, 2026-10-21)

The T20 data sheet allows the internal flash in user mode only without LVDS TX, and the bank-B
address bus sits partly on GPIOB_TX* pins (29, 30, 32, 33, 36, 38; SW2 on 35). Tested on a copy
of `fpga/`: SPI flash block on `SPI_FLASH0` (x1) in the Interface Designer, Sapphire SPI0 wired
to it in `top.vhd` so CCK toggles in user mode.

- [x] **Interface Designer / compile:** the design check passes, the compile passes with timing
      met (worst slack about +1.5 ns), `fpga/tools/pincheck.py` reports 0 mismatches. The
      Interface Designer rule `spi_flash_rule_cck_pin` (T20Q100F3) only rejects the flash block
      next to a real LVDS TX block; bank-B pins used as GPIO don't count. The current pinout
      needs no change for user-mode flash access.
- [ ] **Gateware:** never instantiate an LVDS TX block while the internal flash is used in user
      mode.
- [ ] **Boot path (bootloader from flash):** `fpga/firmware/bootloader` is set up for SPI0 on the
      internal flash and the application at flash `0x180000` (built and checked by disassembly,
      2026-10-21). Remaining steps:
  - [x] IP Manager: enable SPI1 for the microSD; Interface Designer: add the SPI flash block
        (`SPI_FLASH0`, x1); `top.vhd`: SPI0 → flash ports, SPI1 → `t_sd_*` (2026-10-21:
        compile passes, timing met, `pincheck.py` 0 mismatches).
  - [x] IP Manager, Cache/Memory tab: Custom On-Chip RAM Application →
        `firmware/bootloader/build/bootloader.hex`; regenerate, compile, run `tools/pincheck.py`
        (2026-10-21: the RAM init matches `bootloader.bin`; compile passes, 0 mismatches).
  - [ ] Efinity Programmer: write the application `.bin` to flash `0x180000` next to the
        bitstream; check that it starts after power-up without the debugger.
- [ ] **PCB:** pins 18 (GPIOL_09_CDI1), 19 (GPIOL_08_CDI0), 22 (GPIOL_05_CSO) and 26
      (GPIOL_01_CCK) connect to the internal flash: no traces, pads or test points on them.
- [ ] **PCB:** the total load on each SPI pin of a Q100F3 must stay below 25 pF (T20 DS). Keep the
      `SS_N` trace from U1 pin 24 to pin 6 (SPI_CS_N) and the stubs to R41, R43 and TP13 short.
      Since the U1 → U7 bundle `SS_N` is 65.6 mm long (to R43 at U7): estimate ~10 pF without the
      pin capacitances, see that item.
