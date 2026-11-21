# Datasheets

Referenced from the symbols' Datasheet fields as `${KIPRJMOD}/datasheets/<file>`.
Initial set copied on 2026-10-18 from `~/Dokumente/FPGA/Efinix/Bauteile SOC C1P`;
further files downloaded on 2026-10-18.

| Refs | Part | File | Document | Original file name |
|---|---|---|---|---|
| U1 | T20Q100F3C4 | `T20_Trion_DS_v6.0.pdf` | Efinix Trion T20 Data Sheet v6.0 | `trion20-ds-v6.0.pdf` |
| U2, U3 | LM2832Z | `LM2832.pdf` | TI LM2832 (SNVS455A) | `Spannungsregler/lm2832.pdf` |
| U6, U11 | 74ALVC164245 | `74ALVC164245-Q100.pdf` | Nexperia 74ALVC164245-Q100 Rev. 5 | `74ALVC164245_Q100.pdf` |
| U7 | FT4232H | `FT4232H.pdf` | FTDI DS_FT4232H | `DS_FT4232H.pdf` |
| U8 | 93LC56BT | `93LC56.pdf` | Microchip DS21794G | `21794G.pdf` |
| U9 | TPS37042A3OFDDFRQ1 | `TPS3704-Q1.pdf` | TI TPS3704-Q1 | `tps3704-q1.pdf` |
| U10 | SiT1602AI-22-33E-12.000000 | `SiT1602.pdf` | SiTime SiT1602 Rev 1.2 (March 2015): ordering code, ±25 ppm all-inclusive stability, 3.2 × 2.5 mm land pattern; JLCPCB part C830041, downloaded 2026-10-26 | `C830041.pdf` |
| — | SiT2001B | `SiT2001B.pdf` | SiTime SiT2001B (former U10 part, SOT-23-5, kept for reference) | `12MHz Oscillator.pdf` |
| U12 | TPS3808G09DBVR | `TPS3808.pdf` | TI TPS3808 (SBVS050N, rev. August 2026) | `tps3808.pdf` |
| U13 | USBLC6-2SC6 | `USBLC6-2.pdf` | ST USBLC6-2 (DS4260 Rev 7, December 2021) | `usblc6-2.pdf` |
| U14 | USBLC6-4SC6 | `USBLC6-4.pdf` | ST USBLC6-4 (DocID11068 Rev 7, November 2015) | `USBLC6-4.pdf` |
| U15 | SN74LVC1G125DBVR | `sn74lvc1g125.pdf` | TI SN74LVC1G125 (SCES223U, rev. August 2026), downloaded 2026-10-27 | `sn74lvc1g125.pdf` |
| Q1–Q4, Q6, Q7 | Nexperia NX3008NBK | `NX3008NBK.pdf` | Nexperia NX3008NBK product data sheet, 5 November 2022 (pinout 1 G, 2 S, 3 D; Vth 0.6–1.1 V; RDSon max 2.1 Ω at 2.5 V, 2.8 Ω at 1.8 V), JLCPCB part C179399 (NX3008NBK,215), downloaded 2026-11-10 | `NX3008NBK.pdf` |
| — | hongjiacheng BSS138 | `BSS138_hongjiacheng.pdf` | Zhuhai Hongjiacheng BSS138 Rev 2.1 (pinout 1 G, 2 S, 3 D; Vth 0.8–1.6 V), JLCPCB part C7420339, downloaded 2026-10-22 (Q2–Q4, Q6, Q7 until 2026-11-11, kept for reference) | `C7420339.pdf` |
| — | onsemi BSS138 | `BSS138.pdf` | onsemi BSS138/D (former Q1–Q4 part, kept for reference) | `BSS138-D.PDF` |
| — | MMUN2211LT1G | `MMUN2211.pdf` | onsemi DTC114E/D Rev. 9 (former Q6/Q7 part, kept for reference) | `DTC114E-D.PDF` |
| D1, D2, D7, D8 | SS24FL | `SS24FL.pdf` | onsemi SS24FL, SS26FL | `SS26FL-D.PDF` |
| C2 | Samsung CL31A476MPHNNNE | `CL31A476MPHNNNE.pdf` | Samsung specification (reference sheet), issued 2025-05-20: 47 µF ±20 %, 10 V, X5R, 1206, T 1.60 ± 0.20 mm, plus Samsung's MLCC application notes (no DC-bias curve for this part); "Specsheet" download from product.samsungsem.com, JLCPCB part C96123, downloaded 2026-10-27 | `SpecSheet_CL31A476MPHNNN_20261028.pdf` |
| F1 | Jinrui JK-nSMD075/6V | `JK-nSMD.pdf` | ShenZhen JinRui JK-nSMD series (1206 PTC fuses; JK-nSMD075: 6.0 V, Ihold 0.75 A, Itrip 1.50 A, R 0.090 Ω min, 0.500 Ω max after trip), JLCPCB part C2830242, downloaded 2026-10-27 | — (LCSC download) |
| L1, L2 | Sunlord SWPA4030S1R5NT | `Sunlord_SWPA.pdf` | Sunlord SWPA series catalog, revised 2023/06/01, scanned (no text layer): SWPA4030S1R5NT on PDF p. 8 (1.5 µH ±30 %, DCR 20 / 26 mΩ typ / max, Isat 4.84 A, Irms 3.34 A), dimensions and land pattern on p. 2; JLCPCB part C42100, downloaded 2026-10-27; since 2026-10-25 replaces the LCXND4040 below, which JLCPCB had no stock of | — (LCSC download) |
| — | Taiyo Yuden LCXND4040TKL1R5NDG | `LCXND4040TKL1R5NDG.pdf` | Taiyo Yuden spec sheet (previous PN NRS4018T1R5NDGJV): 1.5 µH, Isat 3.3 A max, DCR 37 / 44.4 mΩ typ / max (former L1/L2 part, kept for reference) | `LCXND4040TKL1R5NDG.PDF` |
| J2 | Molex 105017-0001 | `1050170001_sd.pdf` | Molex sales drawing SD-105017-001 (sheet 1: 105017-0001 with recommended PCB pattern; sheet 2: flangeless 105017-1001), downloaded 2026-10-22 | `1050170001_sd.pdf` |
| J2 | Molex 105017-0001 | `105017-0001.pdf` | Molex product page (ratings; no drawing) | `1050170001.pdf` |
| J3 | Hirose DM3AT-SF-PEJM5 | `DM3AT-SF-PEJM5.pdf` | Hirose drawing EDC-325165-00-00 (CL0609-0031-0-00): dimensions, PCB layout, detect switch (open without card, closed with card) | `DM3AT-SF-PEJM5.pdf` |
| — (J3 accessory) | Adafruit 3688 | `Adafruit_3688_microSD_extender.pdf` | Adafruit product sheet "Micro SD Card Extender – 68cm (26 inch) long cable", product ID 3688 (2 pages): pseudo microSD card on one end, push-push microSD socket on the other; warns that high-speed and high-noise setups may not work. Candidate extender to bring J3 outside the housing (`../../TODO.md`, "microSD extender cable"); downloaded 2026-10-31 | `3688_Web.pdf` |
| SW1, SW2 | XKB Connection TS-1101-C-W | `TS-1101-C-W.pdf` | XKB drawing TS-1101-C-W Rev A2 (2025-12-15): 6.05 × 3.70 × 2.50 mm, 8.00 mm terminal span, 0.60 mm leads, 260 gf (code C), white actuator (code W), 12 V / 50 mA; JLCPCB part C318938, downloaded 2026-11-21; replaces the C&K RS-282G05A3 below (JLCPCB stock 2) on the same `SW_SPST_CK_RS282G05A3` footprint | — (LCSC download) |
| — | C&K RS-282G05A3-SM RT | `RS-282G05A3.pdf` | Comax drawing RS-282G05A-SM RT (force code 3 = 250 gf, blue; former SW1/SW2 part until 2026-11-21, kept for reference and for the footprint dimensions) | `RS-282G05A-SM_RT.pdf` |
| — | Multicomp TEST-1(R) | `Multicomp_TEST-1.pdf` | Multicomp data sheet "Test Pin, PCB" V1.1 (06/06/12): wire loop Ø3.2–3.5 mm, 0.35 mm wire, 6.3 mm legs, PCB hole Ø1 to Ø1.8 mm, gold-plated phosphor bronze, PBT body; downloaded 2026-10-29 from farnell.com | `1662407.pdf` |
| J1 | Preci-Dip 123-83-640-41-001101 | `CATALOG-DILSOCKETS.pdf` | Preci-Dip DIL sockets catalog (30 pages, created 2018-03-20); wire-wrap series 123 on catalog p. 139 (PDF p. 17): 40 poles = Fig. 24, 0.635 mm square post, L = 12.95 mm, body 50.8 × 17.7 × 2.8 mm, accepts round pins 0.40–0.56 mm, plating code 83 = tin sleeve, 0.75 µm gold clip; same file name as the precidip.com link on DigiKey's part page, saved 2026-10-28 | `CATALOG-DILSOCKETS.pdf` |
| — | Samtec ESQ-120-14-T-S | `Samtec_ESQ.pdf` | Samtec drawing ESQ STRIP ASM. (ESQ-1XX-XX-X-X-XXX-XX-X-XX) rev BT, sheet 1: lead style -14 = tail ("B") 0.480" / 12.19 mm, body ("C") 0.435" / 11.05 mm; -T tin plating; single-row width 0.095"; downloaded 2026-10-29 from suddendocs.samtec.com | `esq-mkt.pdf` |
| — | Mill-Max 126-43-640-41-002000 | `MillMax_126-43-640-41-002000.pdf` | Mill-Max data sheet: pluggable wrapost DIP socket, 40 pins, 0.600", L = 0.543" (2-level wrapost), 0.018" × 0.126" pluggable tip, accepts 0.015–0.025" leads; downloaded 2026-10-23 | `126-43-640-41-002000.pdf` |
| — | Mill-Max 126-43-640-41-001000 | `MillMax_126-43-640-41-001000.pdf` | 1-level version of J1 (L = 0.425"), the former part, kept for reference; same body and tip | `126-43-640-41-001000.pdf` |
| J1 (footprint) | Mill-Max 123-43-640-41-001000 | `MillMax_123-43-640-41-001000.pdf` | Mill-Max data sheet of the plain wire-wrap socket with the same pin sleeve; source of the 0.043" (1.09 mm) mounting hole used for J1's footprint | `123-43-640-41-001000.pdf` |

The OSI 600 and 610 schematics, the reference for J1's pinout (600 sheet 1) and for the 610 end of
the bus (610 sheet 1), are in `../../docs/osi/` (`OSI_600_schematic.pdf`, `OSI_610_schematic.pdf`).

Note: L1/L2 replace the obsolete NR4018T1R5N (review H6). Their footprint is
`Inductor_SMD:L_Taiyo-Yuden_NR-40xx` (2 × 1.2 × 3.7 mm pads, 2.8 mm pitch), which matches the
LCXN land pattern. Sunlord recommends 1.1 × 3.7 mm pads with a 1.9 mm gap for the SWPA4030S
(3.0 mm pitch); its 0.95 mm terminals sit fully on the NR-40xx pads, so the footprint stayed.

## Missing

The ICs, the connectors J1–J3, the switches, transistors, diodes, L1/L2, F1 and C2 have their
datasheets here. The generic JLCPCB parts chosen on 2026-10-21 (resistors, the other capacitors,
LEDs, ferrites L3/L4; see the `Manufacturer`/`MPN`/`LCSC` fields), the pin headers J4/J5 (Würth
61300211121 / 61300511121) and the test points TP1–TP9 (Keystone 5002) do not; JLCPCB/LCSC
download links are signed and expire, so look them up by LCSC number or MPN. No Datasheet field
links a JLCPCB part page any more.

C2 has been the Samsung CL31A476MPHNNNE since 2026-10-22. Before that it was the Yageo
CC1206MKX5R6BB476 (C513711), which had replaced the Murata GRM31CR60J476KE19 without JLCPCB
stock. LCSC's datasheet for C2 is Samsung's general MLCC catalog (November 2015), which lists
only the ±10 % CL31A476KPHNNN, so the part's own spec sheet from Samsung is kept instead.

No longer used by any symbol (kept for reference): `SS14FL.pdf` (D2 is now an SS24FL),
`GRM31CR60J476KE19.pdf` (old C2) and the table rows with `—` as Refs (former parts SiT2001B,
onsemi and hongjiacheng BSS138, MMUN2211, LCXND4040, RS-282G05A3, the 1- and 2-level Mill-Max sockets and the Samtec ESQ strips,
J1 until 2026-10-30, and the Multicomp test pins, TP1–TP9 until 2026-10-30).

App notes, user guides and the WEBENCH designs for U2/U3 are in `../../docs/` (repo root, not tracked).
