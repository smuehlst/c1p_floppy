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
| Q1–Q4, Q6, Q7 | hongjiacheng BSS138 | `BSS138_hongjiacheng.pdf` | Zhuhai Hongjiacheng BSS138 Rev 2.1 (pinout 1 G, 2 S, 3 D; Vth 0.8–1.6 V), JLCPCB part C7420339, downloaded 2026-10-22 | `C7420339.pdf` |
| — | onsemi BSS138 | `BSS138.pdf` | onsemi BSS138/D (former Q1–Q4 part, kept for reference) | `BSS138-D.PDF` |
| — | MMUN2211LT1G | `MMUN2211.pdf` | onsemi DTC114E/D Rev. 9 (former Q6/Q7 part, kept for reference) | `DTC114E-D.PDF` |
| D1, D2, D7, D8 | SS24FL | `SS24FL.pdf` | onsemi SS24FL, SS26FL | `SS26FL-D.PDF` |
| L1, L2 | Taiyo Yuden LCXND4040TKL1R5NDG | `LCXND4040TKL1R5NDG.pdf` | Taiyo Yuden spec sheet (previous PN NRS4018T1R5NDGJV): 1.5 µH, Isat 3.3 A max, DCR 37 / 44.4 mΩ typ / max | `LCXND4040TKL1R5NDG.PDF` |
| L1, L2 (since 2026-10-25) | Sunlord SWPA4030S1R5NT | — (Datasheet field: jlcpcb.com/partdetail/C42100) | Sunlord SWPA series specification (2016 revision found on e2e.ti.com: land pattern and ratings); replaces the LCXND4040 above, which JLCPCB had no stock of | — |
| J2 | Molex 105017-0001 | `1050170001_sd.pdf` | Molex sales drawing SD-105017-001 (sheet 1: 105017-0001 with recommended PCB pattern; sheet 2: flangeless 105017-1001), downloaded 2026-10-22 | `1050170001_sd.pdf` |
| J2 | Molex 105017-0001 | `105017-0001.pdf` | Molex product page (ratings; no drawing) | `1050170001.pdf` |
| J3 | Hirose DM3AT-SF-PEJM5 | `DM3AT-SF-PEJM5.pdf` | Hirose drawing EDC-325165-00-00 (CL0609-0031-0-00): dimensions, PCB layout, detect switch (open without card, closed with card) | `DM3AT-SF-PEJM5.pdf` |
| SW1, SW2 | C&K RS-282G05A3-SM RT | `RS-282G05A3.pdf` | Comax drawing RS-282G05A-SM RT (force code 3 = 250 gf, blue) | `RS-282G05A-SM_RT.pdf` |
| J1 | Mill-Max 126-43-640-41-002000 | `MillMax_126-43-640-41-002000.pdf` | Mill-Max data sheet: pluggable wrapost DIP socket, 40 pins, 0.600", L = 0.543" (2-level wrapost), 0.018" × 0.126" pluggable tip, accepts 0.015–0.025" leads; downloaded 2026-10-23 | `126-43-640-41-002000.pdf` |
| — | Mill-Max 126-43-640-41-001000 | `MillMax_126-43-640-41-001000.pdf` | 1-level version of J1 (L = 0.425"), the former part, kept for reference; same body and tip | `126-43-640-41-001000.pdf` |
| J1 | Mill-Max 123-43-640-41-001000 | `MillMax_123-43-640-41-001000.pdf` | Mill-Max data sheet of the plain wire-wrap socket with the same pin sleeve; source of the 0.043" (1.09 mm) mounting hole used for J1's footprint | `123-43-640-41-001000.pdf` |
| J1 | OSI 600 expansion connector J1 | `OSI_600_schematic.pdf` | Ohio Scientific Superboard II / 600 schematic, scanned; J1 + 6502 bus on sheet 1 (PDF p. 1), parts layout on PDF p. 8 | — |
| J1 | OSI 610 expander, other end of the J1 cable | `OSI_610_schematic.pdf` | Ohio Scientific Model 610 schematic Rev B (20 Sep 1978), scanned; J1/J2 bus buffers on sheet 1 (PDF p. 2) | — |

Note: L1/L2 replace the obsolete NR4018T1R5N (review H6). The LCXN land pattern
(2 × 1.2 × 3.7 mm pads, 2.8 mm pitch) matches `Inductor_SMD:L_Taiyo-Yuden_NR-40xx`.

## Missing

The ICs, connectors, switches, transistors, diodes and L1/L2 have their datasheets here. The
generic JLCPCB parts chosen on 2026-10-21 (resistors, capacitors, LEDs, ferrites; see the
`Manufacturer`/`MPN`/`LCSC` fields) do not; their JLCPCB/LCSC download links are signed and
expire. Look them up by LCSC number. Parts whose Datasheet field links the JLCPCB part page:

- F1 Jinrui JK-nSMD075/6V (LCSC C2830242)
- C2 Yageo CC1206MKX5R6BB476 (LCSC C513711, replaces the Murata GRM31CR60J476KE19, which has no
  JLCPCB stock)

No longer used by any symbol (kept for reference): `SS14FL.pdf` (D2 is now an SS24FL),
`GRM31CR60J476KE19.pdf` (old C2).

App notes, user guides and the WEBENCH designs for U2/U3 are in `../../docs/` (repo root, not tracked).
