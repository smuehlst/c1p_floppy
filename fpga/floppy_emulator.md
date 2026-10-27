# Floppy emulator — design plan

Plan for emulating the OSI 610 floppy disk interface (6820 PIA + 6850 ACIA) and the disk drives
on the c1p_floppy board. The 610's memory expansion is out of scope here. Status: design only,
nothing of this is implemented yet (2026-10-27).

Facts marked **(verify)** are from memory of the OSI 610/470 documentation and OS65D and must be
checked against the 610 schematic or the OS65D source before the design relies on them. The
reference documents and emulators are catalogued in `../docs/osi/README.md`.

## 1. Partitioning: logic versus firmware

The 6502 expects the answer to a read from `$C000` within the same φ2-high phase: about 500 ns at
1 MHz, with the data valid about 100 ns before φ2 falls (`../TODO.md`, "DD"). Reads also have side
effects (reading the ACIA data register clears RDRF, reading a PIA port clears its IRQ flags).
Interrupt latency plus an APB round trip on the Sapphire cannot meet that reliably.

- **FPGA logic:** the bus interface, the PIA, the ACIA and the time-critical part of the drives
  (rotation, index, bit stream, head position).
- **Sapphire firmware:** everything on a millisecond scale — the microSD card, disk image files,
  loading and writing back tracks, the user interface.

Firmware never takes part in a 6502 bus cycle; it only exchanges whole tracks with the logic.

## 2. Block diagram

```
 C1P bus (J1) ─ U6/U11 ─┐
                        ▼
              ┌───────────────────┐  sel_pia / sel_acia, rd/wr strobes,
              │ c1p_bus_if        │  T_DD, T_D output enable, T_IRQ
              │ sync + decode     │
              └──┬─────────────┬──┘
                 ▼             ▼
          ┌──────────┐  ┌──────────┐
          │ pia6820  │  │ acia6850 │
          └──┬───────┘  └──┬───────┘
     PA in ▲ │ PB out  RxD ▲ │ TxD, bit clock
           │ ▼             │ ▼
          ┌──────────────────────────┐  dual-port BRAM
          │ floppy_drive (2 drives,  │◄─── track buffer ───┐
          │ 1 track buffer)          │                     │
          └────────────┬─────────────┘                     │
                       │ events, status                    │
                       ▼                                   │
                APB slave 0 (Sapphire) ────────────────────┘
                       │
             firmware: FatFs on microSD (SPI1), UART0 menu
```

All blocks run in one clock domain, `peri_clk` (50 MHz), the clock of the APB slaves. The 6502
bus is oversampled in that domain.

Clocking the chip cores from PHI2 (`T_PHI2` is on a CLK pin) would be closer to the original
chips, but it would put the 6502 side into its own clock domain with a crossing for every APB and
drive-model signal. The single oversampled domain is simpler and fast enough.

## 3. Bus interface (`c1p_bus_if`)

Grows out of `c1p_bus_monitor.vhd`, which already has the sampling scheme.

- **Synchronization:** A, D, RW and PHI2 through two-flop synchronizers plus a third stage, as in
  the monitor. Latency at 50 MHz is about 40–60 ns, small against the φ2-high window.
- **Decode:** the 610 puts the PIA at `$C000–$C003` and the ACIA at `$C010/$C011`. Whether the
  610 decodes partially, and so mirrors them elsewhere in `$C0xx`, is **(verify)**. The C1P has no
  device of its own at `$Cxxx`.
- **Read cycle:** `T_DD = T_PHI2 and T_RW and board_selected` (the 610's equation, `../TODO.md`),
  low at all other times. While `T_DD` is high, drive `T_D` with the register selected by the
  synchronized address.
- **Read side effects** (clear ACIA RDRF, clear PIA CRA/CRB bits 7/6) at the synchronized falling
  φ2 edge, as the original chips do. Applying them earlier could clear a flag before the 6502 has
  latched the data.
- **Write cycle:** at the synchronized falling φ2 edge, latch D from stage 3 (sampled while φ2 was
  still high), as the monitor does for LAST. The 6502 holds the data only about 10–30 ns after φ2
  falls, so the edge itself is too late.
- **Safe states** (`../TODO.md`, L6 items): `T_OE_N` high, `T_DD` low and `T_D` tri-stated until
  PHI2 has been seen toggling; back to that state when it stops. `T_DD`, `T_IRQ`, `T_NMI` and
  `T_OE_N` are always driven.
- **Interrupts:** `T_IRQ` = OR of the PIA IRQA/IRQB and ACIA IRQ outputs, behind an enable bit
  (the firmware sets it). OS65D polls the disk interface; whether the 610 connects the chips'
  IRQs at all (jumper?) is **(verify)**.

## 4. 6820 PIA (`pia6820`)

Register-level implementation of the datasheet:

| Offset | CRx bit 2 = 0 | CRx bit 2 = 1 |
|---|---|---|
| 0 | DDRA | Port A (peripheral register) |
| 1 | CRA | CRA |
| 2 | DDRB | Port B (output register) |
| 3 | CRB | CRB |

RS1/RS0 = A1/A0 **(verify** on the 610 schematic).

- CRx bits 1:0 — CA1/CB1 edge and IRQ enable; bit 7 — CA1/CB1 flag.
- CRx bits 5:3 — CA2/CB2 input (edge, IRQ enable) or output (handshake, pulse, manual); bit 6 —
  CA2/CB2 flag.
- Reading port A/B clears the flags of that side; CB2 handshake is triggered by a write to port B,
  CA2 by a read of port A.
- Reading port A returns the pin levels; reading port B returns the output register for output
  bits and the pin level for input bits.

The ports are not FPGA pins; they connect internally to the drive model. Bit assignment
**(verify)**:

| Bit | Port A (`$C000`), mostly inputs | Port B (`$C002`), outputs |
|---|---|---|
| 0 | Drive 0 ready (low = ready) | Write enable (low) |
| 1 | Track 0 (low = at track 0) | Erase enable (low) |
| 2 | Fault (low) | Step direction |
| 3 | — | Step (pulse) |
| 4 | Drive 1 ready (low) | Fault reset (low) |
| 5 | Write protect (low) | Side / drive select |
| 6 | Drive select (output) | Low current (low) |
| 7 | Index (low) | Head load (low) |

Which of CA1/CA2/CB1/CB2 the 610 connects (for example the index pulse) is **(verify)**.

## 5. 6850 ACIA (`acia6850`)

| Offset | Read | Write |
|---|---|---|
| 0 | Status register | Control register |
| 1 | Receive data register | Transmit data register |

- **Control register:** bits 1:0 counter divide (÷1, ÷16, ÷64, master reset); bits 4:2 word
  format (7/8 data bits, parity, 1/2 stop bits); bits 6:5 RTS and TX interrupt; bit 7 RX interrupt
  enable.
- **Status register:** RDRF, TDRE, DCD, CTS, FE, OVRN, PE, IRQ. FE and OVRN are needed: OS65D's
  read loop is timed, and a byte it misses must show up as it would on real hardware.
- **Serial side:** real RX and TX shift registers. On the 610 the ACIA runs at ÷1 with the bit
  clock from the data separator **(verify)**; here the drive model supplies the bit clock and RxD
  together, so they are synchronous by construction. ÷1 needs no start-bit oversampling; ÷16 and
  ÷64 are cheap to add for completeness.
- **DCD/CTS:** tied as on the 610 **(verify)**.

The ACIA stays bit-serial rather than becoming a byte-level shortcut that hands whole bytes to
RDR. The 6850 finds frames by looking for start bits in the stream, and OS65D's synchronization
depends on that, including starting to read at an arbitrary position on the track. A real
shifter reproduces that without special cases.

## 6. Drive model (`floppy_drive`)

- **Rotation:** a bit-cell counter at the data rate, wrapping at the track length; an index pulse
  of a few ms from position 0.

  | Drive | Data rate | Speed | Bits per track | Track buffer |
  |---|---|---|---|---|
  | 5.25″ | 125 kbit/s | 300 rpm | ~25,000 | ~3.1 KB (7 blocks) |
  | 8″ | 250 kbit/s | 360 rpm | ~41,700 | ~5.2 KB (11 blocks) |

  Data rates nominal **(verify)**; the track length is a register, so the firmware can match it to
  the image.
- **Track buffer:** one dual-port BRAM, one bit per bit cell, holding the decoded NRZ level the
  ACIA sees after the data separator. No FM encoding or decoding in the FPGA. Port A belongs to
  the drive model, port B to the APB side.
- **Read:** buffer[pos] → ACIA RxD, plus the bit-clock tick.
- **Write:** while write enable is active, ACIA TxD → buffer[pos]; set the dirty flag.
- **Per-drive state (2 drives):** head position, mounted, ready, write protect. Track 0 comes from
  the head position. A step pulse moves the head in the direction given by PB2 and raises a
  "track changed" event; so does a change of the drive select.
- **Fault:** stays inactive unless a write is attempted on a write-protected disk (to decide);
  cleared by fault reset.
- **While a track loads:** the buffer reads as all ones (idle line, no start bits), which looks to
  the 6502 like a drive that is still settling.

**BRAM budget** (`CLAUDE.md`): 90 of 204 blocks are free after the SoC. The 32 KB RAM expansion
takes 64, leaving 26 blocks (~13 KB). One track buffer fits for either drive size; two (double
buffering) would fit for 5.25″ only and are not needed (see section 7).

## 7. Firmware

- **Images:** FatFs on the microSD over SPI1 (the BSP ships `app/fatfs`); images are mounted to
  drive 0/1 from a menu on UART0 (FT4232H channel C).
- **Track change:** on a "track changed" event, write the old track back if dirty, convert the new
  track from the image into the bit buffer, then mark it valid. A track is 3–5 KB over SPI, a few
  ms, below the step rate plus head-settle time OS65D waits anyway.
- **Event signal:** User Interrupt A of the Sapphire (IP Manager, User Interrupt tab; Sapphire UG
  Table 10, `userInterruptDemo`), or polling a sticky status bit at first.
- **Write-back:** also when the head unloads, on drive deselect, and after a timeout, so a power-off
  loses as little as possible.
- **Image formats:** because the buffer holds bit cells, the logic does not depend on the image
  format; converting is firmware work.
  - OSI byte-level track images: add the start, parity and stop bits, gaps and sync.
  - Flux images (HFE from Greaseweazle or HxC): FM-decode the bit cells.

### APB register map (proposal)

Window: APB slave 0, `0xF8100000` (`IO_APB_SLAVE_0_INPUT`), 4 KB. The bus monitor moves to an
offset inside the same window.

| Offset | Register | Contents |
|---|---|---|
| `0x000` | CTRL | enables (C1P interface, `T_IRQ`), drive type / data rate |
| `0x004` | STATUS | events (sticky, write 1 to clear): track changed, drive select changed, written |
| `0x008` | DRIVE0 | mounted, write protect, head position (read), track valid |
| `0x00C` | DRIVE1 | same for drive 1 |
| `0x010` | TRACKLEN | bits per track |
| `0x014` | BUFADDR | buffer word address, auto-increment |
| `0x018` | BUFDATA | 32 bit cells per access |
| `0x100` | MONITOR | `c1p_bus_monitor` LIVE / LAST / COUNT |

The address/data pair keeps the buffer out of the 4 KB window; at 50 MHz APB it moves a 5.2 KB
track in well under a millisecond. A directly mapped buffer would need `APBSlave0_Size` raised
to 64 KB in the IP Manager.

## 8. Steps

1. **`acia6850` and `pia6820`** as standalone VHDL cores, each with a testbench checking the
   datasheet behavior: flags, read side effects, word formats, CA/CB modes.
2. **`c1p_bus_if`:** decode, `T_DD`, tri-state and safe states; testbench with a 6502 bus-cycle
   model at real timing, asynchronous to `peri_clk`.
3. **PIA on hardware:** the 6502 writes and reads `$C000–$C003` from the C1P monitor ROM;
   `c1p_bus_monitor` and TP9 (`T_DD`) confirm the timing.
4. **Drive model** with a fixed test track in the BRAM initialization; read loop on the C1P.
5. **Firmware:** microSD, image loading, track change, write-back; then boot OS65D.

## 9. Open decisions

- Drive types: 5.25″ only, or 8″ as well (buffer size, data rate).
- Which image formats to support first.
- Whether the PIA/ACIA IRQs reach `T_IRQ` at all.
- The **(verify)** items above, to be checked against the 610 schematic and the OS65D source.
