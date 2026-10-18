# c1p_floppy — open checks

Items to verify before ordering parts or laying out the PCB. Findings refer to the schematic review
("c1p_floppy Schematic Review").

## From the H4 fix (converter parts and footprints)

- [x] **L1, L2 — Taiyo Yuden LCXND4040TKL1R5NDG (1.5 µH, replaces obsolete NR4018T1R5N, H6):**
      Isat 3.3 A max (≥ LM2832's 2.4 A min / 3.25 A typ current limit); DCR 37 / 44.4 mΩ typ / max
      (≈ 0.18 W at 2 A worst case). Footprint `Inductor_SMD:L_Taiyo-Yuden_NR-40xx` matches its land
      pattern.
- [ ] **PCB:** run "Update PCB from Schematic" so L1/L2 pick up the new value (H6).
- [ ] **U2, U3 — LM2832ZMY exposed pad:** check the thermal-pad size in TI's current LM2832 DGN
      (HVSSOP-8 PowerPAD) mechanical / land-pattern drawing. The local datasheet only has TI's generic
      package view. The chosen footprint `Package_SO:MSOP-8-1EP_3x3mm_P0.65mm_EP1.73x1.85mm` is
      KiCad's footprint for the LM25085, another ex-National part in the same MUY08A package; switch to
      `HVSSOP-8-1EP_3x3mm_P0.65mm_EP1.57x1.89mm` if TI's drawing says so.
- [ ] **U2, U3 — PCB:** connect the exposed pad (pad 9) to the GND plane with the 4–6 thermal vias
      the LM2832 datasheet recommends.
- [ ] **Cosmetic:** the U2/U3 value "LM2832ZMY" ends just below the "SW" pin name; nudge the field in
      Eeschema.

## From the M2 fix (VCC before VCCIO)

- [ ] **First power-up:** scope VCC and VCCIO together. VCCIO should start 1.2–2.9 ms after VCC
      passes ~0.87 V (U12 release + C50 270 pF delay) and be stable well within the T20's 10 ms
      maximum after VCC (T20 DS Fig. 28). Repeat with the slow C1P 5 V supply, not only the bench
      header.
- [ ] **PCB:** place C49 at U12 VDD and C50 at U12 CT; keep the CT trace short, away from the
      converter switch nodes (stray capacitance shifts the delay).

## From the M3 fix (T_D0/T_D1 off the internal flash pins)

- [ ] **PCB:** run "Update PCB from Schematic"; `/T_D0` moved from U1 pin 8 to pin 87 and `/T_D1`
      from pin 14 to pin 89 (M3).
- [ ] **Gateware / Interface Designer:** `T_D0` = GPIOL_73 (pin 87), `T_D1` = GPIOL_72 (pin 89).
      Leave GPIOL_12_CDI2 (pin 8) and GPIOL_13_CDI3 (pin 14) unassigned, with their default weak
      pull-up: they are the internal flash's WP_N and HOLD_N (M3).

## Follow-ups from earlier fixes (outside the schematic)

- [ ] **FT4232H EEPROM (U8):** configure for self-powered operation (e.g. with FT_PROG); the
      FT4232H is now held in reset via VBUS when no USB host is connected (H3).
- [ ] **Efinity board profile:** copy `efinity/c1p_floppy_ft4232h.json` to
      `$EFINITY_USER_DIR/pgm/boards/` and select "C1P Floppy Board (FT4232H)" in the Programmer; once
      U8 has a product name, add a matching `"desc"` pattern so it is picked automatically (H5).
- [ ] **Gateware (`../soc_c1p`):** PLL reference clock = 12 MHz on GPIOR_157_PLLIN (U1 pin 54),
      e.g. M = 50, N = 1, O = 2, C = 15 for 20 MHz; turn off `is_bypass_lock` so the SoC waits for PLL
      lock (C1). Drive `T_DD`, `T_IRQ`, `T_NMI`, `T_OE_N` actively, never as floating inputs (C3).
- [ ] **Programming tools on FT4232H channel B:** any non-Efinity tool (e.g. OpenOCD for the FPGA
      JTAG) must leave BDBUS4/BDBUS5 (CRESET_N, SS_N) as inputs (H5).
