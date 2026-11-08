# Challenger 1P memory map

Transcribed from a scanned page of an OSI manual (screenshot, 2026-11-08; the source document is not
recorded yet). Entries marked "▸" are single addresses inside the range above them (marked `*` in
the original). Address ranges not listed here are not described on that page.

## RAM

| Address | Contents |
|---|---|
| `$0000–$00FF` | Page zero |
| `$0100–$01FF` | Stack |
| ▸ `$0130` | NMI vector |
| ▸ `$01C0` | IRQ vector |
| `$0200–$0221` | BASIC flags & vectors |
| ▸ `$0203` | LOAD flag |
| ▸ `$0205` | SAVE flag |
| ▸ `$0218` | Input vector |
| ▸ `$021A` | Output vector |
| ▸ `$021C` | Control-C check vector |
| ▸ `$021E` | Load vector |
| ▸ `$0220` | Save vector |
| `$0222–$02FA` | Unused |
| `$0300`–end of RAM | BASIC workspace |

## ROM and I/O

| Address | Contents |
|---|---|
| `$A000–$BFFF` | BASIC-in-ROM |
| `$C000–$C00F` | 610 board: floppy PIA (MC6820, U72) ¹ |
| ▸ `$C000` | Port A data / DDRA (CRA bit 2 selects) — drive status inputs |
| ▸ `$C001` | CRA |
| ▸ `$C002` | Port B data / DDRB (CRB bit 2 selects) — drive control outputs |
| ▸ `$C003` | CRB |
| `$C010–$C01F` | 610 board: floppy ACIA (MC6850, U71) ¹ |
| ▸ `$C010` | Control register (write) / status register (read) |
| ▸ `$C011` | Transmit data (write) / receive data (read) |
| `$C020–$C03F` | 610 board: write = reset the interval timer (`/CLR`) ¹ |
| `$D000–$D3FF` | Video RAM |
| `$DF00` | Polled keyboard |
| `$F000–$F001` | ACIA serial cassette port |
| `$F800–$FBFF` | ROM |
| `$FC00–$FCFF` | ROM — floppy bootstrap |
| `$FD00–$FDFF` | ROM — polled keyboard input routine |
| `$FE00–$FEFF` | ROM — 65V monitor |
| `$FF00–$FFFF` | ROM — BASIC support |
| ▸ `$FFFA` | NMI vector |
| ▸ `$FFFC` | Reset vector |
| ▸ `$FFFE` | IRQ vector |

The hardware vectors at `$FFFA–$FFFF` point into RAM for NMI (`$0130`) and IRQ (`$01C0`), and to
`$FF00` for reset (see "ROM images" in `README.md`). The floppy bootstrap at `$FC00` is listed in
`c1p_disk_bootstrap.md`.

¹ Not on the scanned page; added from the 610 schematic (`OSI_610_schematic.pdf`, Rev B, 20 Sep 1978;
sheet *n* is PDF page *n* + 1). The OS-65D driver in `DiskDriverRoutines.txt` and the ROM
bootstrap in `c1p_disk_bootstrap.md` use only `$C000–$C003` and `$C010/$C011`.

## 610 board I/O decoding

From sheets 5, 6, 7 and 8 of the 610 schematic:

- **Page select** (sheet 5): U18 (74LS138, BA13–BA15, always enabled) gives `/Y6` =
  `$C000–$DFFF`; U6 (74LS02) and U7 (74LS10) add BA8–BA12 = 0, so `/C0XX` is exactly
  `$C000–$C0FF`. U5 inverts it to `C0XX`.
- **PIA U72** (sheet 7): CS0 = `C0XX`, CS1 = `/BA5`, `/CS2` = BA4, RS1/RS0 = BA1/BA0, E = Bφ2.
  Selected for A5 = 0, A4 = 0.
- **ACIA U71** (sheet 8): CS0 = `/BA5`, CS1 = BA4, `/CS2` = `/C0XX`, RS = BA0, E = Bφ2.
  Selected for A5 = 0, A4 = 1.
- **`/CLR`** (sheet 5, U8 74LS20): BA5 · `C0XX` · write · Bφ2, i.e. a write with A5 = 1. On
  sheet 6 it clears a 74LS390 counter chain (U9–U11) clocked by `/φ2`, with taps labelled
  10 µs, 100 µs, 1 ms, 10 ms, 100 ms and 1 s on jumper pads next to the PIA's CA1, CA2, CB1 and
  CB2 lines: an interval timer that interrupts through the PIA when jumpered. The PIA's IRQA/IRQB
  go to `/IRQ` or `/NMI` by jumper as well (sheet 7).

A6 and A7 are not decoded, and the PIA ignores A2/A3 and the ACIA A1–A3 as well. So the
registers repeat:

| A7–A4 | Device | Ranges |
|---|---|---|
| `x x 0 0` | PIA, 4 registers repeated four times | `$C000–$C00F`, `$C040–$C04F`, `$C080–$C08F`, `$C0C0–$C0CF` |
| `x x 0 1` | ACIA, 2 registers repeated eight times | `$C010–$C01F`, `$C050–$C05F`, `$C090–$C09F`, `$C0D0–$C0DF` |
| `x x 1 x` | Timer reset on write | `$C020–$C03F`, `$C060–$C07F`, `$C0A0–$C0BF`, `$C0E0–$C0FF` |

Bus direction: the other U8 gate on sheet 5 includes `/C0XX` in the term that drives `DD` for
reads (via U7). So a read anywhere in `$C0xx`, including the timer range where no chip drives the
data bus, turns the 610's data buffers towards the C1P, and the CPU reads an undefined value.

PCjs decodes only `$C000–$C01F` and W_osi the whole `$C000–$C0FF` page (see `README.md`);
neither models the mirrors at `$C040`/`$C080`/`$C0C0` or the timer.
