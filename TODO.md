# c1p_floppy — open checks

Items to verify before ordering parts or laying out the PCB. Findings refer to the schematic review
("c1p_floppy Schematic Review").

## From the H4 fix (converter parts and footprints)

- [ ] **Cosmetic:** the U2/U3 value "LM2832ZMY" ends just below the "SW" pin name; nudge the field in
      Eeschema.

## From the M2 fix (VCC before VCCIO)

- [ ] **First power-up:** scope VCC and VCCIO together. VCCIO should start about 1.4–3.4 ms
      (nominal 2.4 ms = 330 pF / 175 nF·s + 0.5 ms) after VCC
      passes ~0.87 V (U12 release + C50 330 pF delay) and be stable well within the T20's 10 ms
      maximum after VCC (T20 DS Fig. 28). Repeat with the slow C1P 5 V supply, not only the bench
      header.

## From the M4 fix (decoupling)

- [ ] **Parts:** pick the 10 µF X5R 0805 part (C67, C68; also C11, C15, C16) and check its DC-bias
      curve, especially C67 at 5 V. They moved from 0603 to 0805 for that reason (2026-10-21).

## From the M5 fix (microSD socket and pull-ups)

- [ ] **Fab:** Hirose specifies a 0.12 mm stencil for J3; check it against the rest of the board
      when choosing the stencil.

## microSD extender cable (J3 to outside the housing, 2026-10-31)

- [ ] **Parts:** pick the extender. Adafruit 3688 (DigiKey 1528-3688-ND, €6.17 excl. VAT, 315 in
      stock on 2026-10-31): pseudo microSD card, 68 cm flex cable, microSD socket; same type as the
      45 cm Kuuleyn on Amazon (B09KCJNJ81), whose page showed no specs. Alternatives: Adafruit 6070
      (about 18 cm, round panel-mount microSD socket, 30 mm hole; check that its board end fits J3,
      Adafruit's page does not say) and Adafruit 6060 (23 cm, full-size SD socket; Adafruit does not
      explicitly say the plug is microSD).
- [x] **Firmware:** with an extender the pseudo card stays in J3, so `T_SD_DET` always reads low
      (card present) and a card swap goes undetected. Add a manual remount command, or swap cards
      only with the power off. Done 2026-11-09 in the bring-up firmware: UART command `l`
      initializes the card again, remounts and lists it.
- [ ] **Bring-up:** find the SD clock that works with the real cable. Adafruit warns that
      high-speed or noisy setups may fail, and `fpga/floppy_emulator.md` plans 12.5 or 25 MHz after
      init (`clkDivider` 1 or 0). Start low (`clkDivider` 4 = 5 MHz) and raise it only after testing.
      The firmware's setting is `SD_FAST_DIV` in `fpga/firmware/c1p_floppy/src/sd_spi.h`
      (default 4); the banner line "Card: … SPI clock" shows the clock in use.
- [ ] **Mechanical:** J3 is a push-push socket: check that the pseudo card locks in it. Secure the
      cable near the board, so pulling on it cannot release the card. The ribbon leaves J3 over
      the 600's chips: check that it has room to pass.

## From the L1 fix (CDONE LED driver)

- [ ] **First power-up:** check that CDONE rises to VCCIO (not about 2 V) after configuration and
      that D3 lights only then.

## From the L2 fix (NSTATUS error LED)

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

## From L5 (SW1 on CRESET_N, no schematic change)

- [ ] **BOM:** U9 must stay an open-drain variant (TPS37042A3**O**F, "O" in the ordering code).
      SW1 and the FT4232H (BDBUS5 via R42; BDBUS4 until 2026-10-26) pull `/RESET` low directly;
      a push-pull "L"/"H" variant would be shorted to GND by SW1. AN006 Fig. 34 wants triggers on
      the supervisor's MR pin, which the TPS3704 lacks; tCRESET_N (320 ns, T20 DS) is met by a
      wide margin anyway.

## From L6 (J5/J6 pinout verified, no schematic change)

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
      Gateware part done 2026-11-08 (`fpga/c1p_bus_if.vhd`: 16 PHI2 edges to activate, 10 µs
      without one to drop back). Weak pull-downs done 2026-11-10 on `t_d[7:0]`, `t_phi2` and
      `t_rw` (bank 1, set through the Interface Designer API; compiled, timing met, pincheck
      0 mismatches). **Not possible on `T_A0`–`T_A15`:** the bank-B pins (LVDS as GPIO)
      have no weak pull-down ("Resource GPIOB_… does not support weak pull down", and an
      error in input mode), so the address inputs float while `+5V` is off. Accepted: it
      only happens on the bench (J4 without the C1P), the bus interface stays in its safe
      state until `T_PHI2` toggles, and `T_PHI2` is now held low. A hardware fix would be 16
      external pull-downs on `T_A*` in a later board revision. Until the FPGA is
      configured, the bitstream's `io_weak_pullup` pulls all pins up instead.

## J1 (Preci-Dip 123-83-640-41-001101, plugs into the 600's J1)

- [ ] **600 mod: 5 V on J1 pin 11.** The 600 has no standard 5 V connection on its J1: on this
      machine a short, thin hand-soldered wire runs from the 5 V rail to pin 11. `VIN_C1P` and
      `+5V` depend on it, and any other 600 needs the same mod. The wire is upstream of F1, so a
      board fault can pull up to F1's 1.5 A trip current through it, and a short in the wire or
      at J1 is limited only by the C1P's supply. Replace it with stranded 0.25 mm² (AWG 24;
      AWG 26 / 0.14 mm² as the minimum, 4–6 mV drop per 10 cm at 0.45 A), soldered to a wide part
      of the 5 V rail near the supply input, kept short and fixed so that it cannot pull on the
      pin.
- [ ] **Bring-up: DD low level** (final review, 2026-11-10). The 600 terminates DD with R9
      220 Ω to +5 V and R74 390 Ω to GND (`docs/osi/OSI_600_schematic.pdf` sheet 1, also in
      the Sams schematic), so Q1 sinks about 23 mA when `T_DD` is high. Q1 is therefore an
      NX3008NBK (C179399, JLCPCB Extended part) since 2026-11-10: RDSon max 2.1 Ω at 2.5 V
      gate drive, so about 0.05 V. The BSS138 (C7420339, still Q2–Q4, Q6, Q7) specifies
      RDSon only at 4.5 V and 10 V. Measure J1 pin 3 against GND during a read from
      `$2000–$9FFF`: low below 0.4 V (the 8T28 enables need < 0.85 V), high about 3.2 V.
- [ ] **Dry fit** before soldering: the catalog gives no PCB hole and no sleeve diameter. Scaled
      from the drawing the sleeve is about 1.35 mm and the collar below it about 0.94 mm, so the
      sleeve's end should rest on the board (body top 4.9 mm above it), like the Mill-Max with
      its 0.043" hole and 4.9 mm above-board height. All heights below assume that seat. Check
      it on a delivered socket; if the sleeve enters the holes, the posts reach about 2 mm
      further down and the board sits that much higher.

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
- [ ] **Assembly:** solder the posts from the bottom close to the board only; keep solder off
      the rest of the post, or it no longer fits the 600's socket.
- [ ] **Probing:** the receptacles on top take round leads 0.40–0.56 mm. Plug in round machined
      pins or wire for scope and logic analyzer clips; Dupont jumpers' 0.64 mm square pins are
      too big and would ruin the contacts. Rated for at least 100 cycles.

## Test points (TP1–TP16)

- [ ] **PCB:** the loops are THT, so their leads stick out below the board. Trim them flush and
      keep them clear of the 600's parts (see the J1 clearance check above).
- [ ] **BOM:** loops in the BOM with field `MPN`: all nine are **Keystone 5002** (white, 0.040" /
      1.02 mm hole; DigiKey 36-5002-ND, €0.19 from 25 pieces, 2026-10-30) since 2026-10-30, one
      part to buy. The silkscreen shows only the numbers `TP1`–`TP16` (none at TP8, where no
      text fits); the nets are: TP1, TP2 GND; TP3 VIN; TP4 +5V; TP5 VCCIO; TP6 VCC; TP7 T_PHI2;
      TP8 T_OE_N; TP9 T_DD; TP10 CDONE; TP11 NSTATUS; TP12 RESET; TP13 SS_N; TP14 VCCIO_EN;
      TP15 FT_RESET_N; TP16 T_CLK12M. Net names next to the numbers were tried on 2026-11-10
      and fit at only 8 of the 16 points, so none were added. LEDs from left to right: D3
      CDONE, D4 NSTATUS error, D5 LED1, D6 LED2 (labels fit at only one of the four). DigiKey ships to Germany free from €75,
      otherwise €25. History: until 2026-10-29 five colours (5000 red VIN / +5V, 5001 black GND,
      5002 white signals, 5003 orange VCCIO, 5004 yellow VCC), then all 5000 (red), then
      Multicomp TEST-1(R) while Keystone seemed to cost €25 extra (`Multicomp_TEST-1.pdf`; it
      and Vero 20-313137 also fit the footprint, but Farnell sells to companies only). The
      pads are not in the BOM. Since 2026-10-25 the loops are
      excluded from the BOM and the position files like all hand-soldered parts;
      their `MPN` fields stay for buying them.

## Before PCB layout (2026-10-21)

Decisions that set the outline, the placement sides or footprints; settle them before placing parts.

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
- [ ] **Optional:** confirm 0.22/0.127 mm in JLCPCB's impedance calculator before ordering.
- [ ] **Mechanical / first fit:** J5 sits at x 98.7–101.3 (courtyard), the chip column under the
      board ends at x ≈ 98 (±2 mm from the photo): check that J5's trimmed tails clear those
      chips, and that a clip reaches J5 with the board plugged in (top edge toward the keyboard).
- [ ] **Gateware / Interface Designer:** `T_DBG1`–`T_DBG4` are unassigned so far;
      `fpga/tools/pincheck.py` lists them as unused `T_` nets until the design drives them.
      Leave U1 pin 51 (GPIOB_CLKP0) unassigned.
- [ ] **F1 stock:** check JLCPCB stock when ordering (footprint checked 2026-10-22).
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

## PCB layout: finishing (after routing)

- [ ] **Rerun Fabrication Toolkit before the order:** `production/` is from 2026-10-26, older than
      the board commits of 2026-10-29/30, the J4 `+` and the silkscreen labels of 2026-11-10
      (`GND` at J5, `USER`, `CRST`).
- **JLCPCB quote settings** (reference, collected 2026-10-26): a new Gerber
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
      not rotate, Q1 (NX3008NBK C179399 since 2026-11-10; placement confirmed in the preview of the
      test upload on 2026-11-10), D1,
      D2, D7, D8 (project footprint `D_SOD-123FL_onsemi`), the LEDs D3–D6 (D3, D5,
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

## Follow-ups from earlier fixes (outside the schematic)

- [ ] **FT4232H EEPROM (U8):** configure for self-powered operation (e.g. with FT_PROG); the
      FT4232H is now held in reset via VBUS when no USB host is connected (H3).
- [ ] **Efinity board profile:** copy `fpga/c1p_floppy_ft4232h.json` to
      `$EFINITY_USER_DIR/pgm/boards/` and select "C1P Floppy Board (FT4232H)" in the Programmer; once
      U8 has a product name, add a matching `"desc"` pattern so it is picked automatically (H5).
- [ ] **Programming tools on FT4232H channel B:** any non-Efinity tool (e.g. OpenOCD for the FPGA
      JTAG) must leave BDBUS5/BDBUS6 (CRESET_N, SS_N) as inputs (H5).

## Gateware: first compileable design (fpga/, 2026-10-20)

`top.vhd`, `c1p_bus_monitor.vhd`, `c1p_floppy.peri.xml` and `c1p_floppy.sdc` compile to a
bitstream; the compiled pinout matches the schematic netlist for all 42 assigned pins.

- [ ] **RISC-V debug:** the Sapphire uses its soft TAP (`SOFT_TAP = 1`) on `T_RV_JTAG_*` =
      FT4232H channel A (ADBUS0–3). Adapter config done 2026-11-09:
      `fpga/firmware/c1p_floppy_ft4232h.cfg` (`ftdi vid_pid 0x0403 0x6011`, `ftdi channel 0`,
      `ftdi layout_init 0x0008 0x002b`), and `c1p_floppy_softTap.launch` uses it instead of the
      generated `external.cfg`; OpenOCD parses it. **Still open:** connect on the board (FPGA
      configured first), load and run the ELF; add `ftdi device_desc` once U8 is programmed.
      TCK (pin 63 since Swap 5, pin 79 before) is not a
      GCLK pin; Efinity routes it as a fabric clock, timing is met at the 10 MHz constraint.
      `layout_init` direction 0x002b includes ADBUS5 as an output driven low: it enables U15, the
      TDO buffer (2026-10-26); without it OpenOCD reads TDO as constant high.
- [ ] **Bring-up firmware: microSD** (`fpga/firmware/c1p_floppy`, 2026-11-09, built, not run
      yet). Terminal on FT4232H channel C (115200 8N1). Check: banner and blinking LED1; no
      card → "No card"; a FAT32 SDHC card with known files → "Card inserted", card and volume
      info and a root listing that matches a PC's; removing it → "No card", LED2 off; `l` lists
      again; a FAT16 card works; an exFAT or unformatted card gives a clean `FR_NO_FILESYSTEM`.
- [ ] **First firmware / bring-up:** with the C1P running, read `c1p_bus_monitor` at APB slave 0
      (`0xF8100000`: LIVE, `+4` LAST, `+8` COUNT) and check every address and data line,
      PHI2 and RW.
- [ ] **Floppy emulator** (plan: `fpga/floppy_emulator.md`, 2026-10-27): decide the drive types
      (5.25″ / 8″), the first image formats and whether the PIA IRQ option (`T_IRQ` / `T_NMI`)
      is needed. 610 decode, port bits, drive select, ACIA clocking, DCD/CTS and IRQ wiring were
      checked against the 610 schematic on 2026-10-27; still open: PB6 (low current or motor
      on), PA3, the 600's φ2 frequency (the bit clock is φ2 ÷ 8).
- [ ] **Bring-up: RAM extension** (`fpga/c1p_bus_if.vhd`, 32 KB at `$2000–$9FFF`, 2026-11-08;
      simulation passes, compile: 178/204 RAM blocks, timing met). After the bus monitor check
      above:
  - Scope TP9 (`T_DD`) with PHI2: high only in φ2-high reads from `$2000–$9FFF`, never in φ1,
    never on writes. TP8 (`T_OE_N`) goes low only once the C1P runs.
  - 65V monitor: write and read back `$2000`, `$7FFF`, `$8000`, `$9FFF`; `$0000`/`$8000` and
    `$2000`/`$A000` must not alias.
  - Cold start, BASIC "MEMORY SIZE?" → Enter: BASIC should find RAM up to `$9FFF`.
- [ ] **Fallback: existing RAM board instead of the FPGA RAM** (2026-11-08). If the floppy
      emulator needs the 64 RAM blocks of `c1p_ram` (track buffer mapping worse than 7/11
      blocks, firmware outgrowing the 48 KB Sapphire RAM, double buffering), drop the FPGA RAM
      and plug the OMS-SBMF 32K RAM board into the receptacles on top of this board's J1.
      Removing `c1p_ram` leaves 90 free blocks instead of 26. Gateware then: add a generic
      `RAM_ENABLE` to `c1p_bus_if` (off: no RAM, T_DD does not answer `$2000–$9FFF`); never
      run both RAMs, or U11 and the RAM board both drive the data bus on reads. Check before
      relying on it:
  - **Plug-in:** J1's top receptacles take round leads 0.40–0.56 mm (see "Probing" under J1);
    the RAM board's stacking headers have square tails (~0.64 mm) that would ruin them. Find an
    adapter with round tails ≤ 0.56 mm below and contacts that take square tails on top.
  - **Height:** the RAM board's tails (plus the adapter) must clear this board's tallest parts
    under its outline (J1 body 4.9 mm; J5 pin header ~8.5 mm, J2, J3, SW1/SW2).
  - **5 V:** the RAM board draws from J1 pin 11 on the C1P side, ahead of F1, so both boards'
    current goes through the 600's hand-wired pin 11 and its socket contact, and the RAM
    board is not fused here. Repeat "Bring-up: J1 as the only supply" with both boards in,
    or use the J4 wiring.
  - **Address range** of the OMS-SBMF board (fixed or jumpered): confirm it is `$2000–$9FFF`
    and that it does not respond in `$C0xx`.

## Internal SPI flash in user mode (scratchpad test, 2026-10-21)

The T20 data sheet allows the internal flash in user mode only without LVDS TX, and the bank-B
address bus sits partly on GPIOB_TX* pins (29, 30, 32, 33, 36, 38; SW2 on 35). Tested on a copy
of `fpga/`: SPI flash block on `SPI_FLASH0` (x1) in the Interface Designer, Sapphire SPI0 wired
to it in `top.vhd` so CCK toggles in user mode.

- [ ] **Gateware:** never instantiate an LVDS TX block while the internal flash is used in user
      mode.
- [ ] **Boot path (bootloader from flash):** `fpga/firmware/bootloader` is set up for SPI0 on the
      internal flash and the application at flash `0x180000` (built and checked by disassembly,
      2026-10-21). Remaining steps:
  - [ ] Efinity Programmer: write the application `.bin` to flash `0x180000` next to the
        bitstream; check that it starts after power-up without the debugger. Build it with
        `make DEBUG=no` / Eclipse configuration Release, file
        `build/release/c1p_floppy.bin` (the makefile fails if it exceeds 0xBC00 bytes; the bring-up
        firmware has 13 370). Look up in the Efinity Programmer docs how to combine the
        bitstream with a binary at an address; the bitstream (~663 KB) must end below
        `0x180000`.
- [ ] **PCB:** pins 18 (GPIOL_09_CDI1), 19 (GPIOL_08_CDI0), 22 (GPIOL_05_CSO) and 26
      (GPIOL_01_CCK) connect to the internal flash: no traces, pads or test points on them.
- [ ] **PCB:** the total load on each SPI pin of a Q100F3 must stay below 25 pF (T20 DS). Keep the
      `SS_N` trace from U1 pin 24 to pin 6 (SPI_CS_N) and the stubs to R41, R43 and TP13 short.
      Since the U1 → U7 bundle `SS_N` is 65.6 mm long (to R43 at U7): estimate ~10 pF without the
      pin capacitances.
