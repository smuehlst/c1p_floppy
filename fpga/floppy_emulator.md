# Floppy emulator — design plan

Plan for emulating the OSI 610 floppy disk interface (6820 PIA + 6850 ACIA) and the disk drives
on the c1p_floppy board. The 610's memory expansion is out of scope here. Status (2026-12-13):
steps 1–5 (bus interface, PIA, ACIA, drive model + APB wrapper, and raw OSI disk-image firmware)
and raw OSI write-back from step 6 are implemented; HFE image support remains future work.

Facts marked **(verify)** still have to be checked before the design relies on them. The 610 facts
were checked on 2026-10-27 against `../docs/osi/OSI_610_schematic.pdf` (Rev B, sheets 6–8),
the Sams servicing data and `DiskDriverRoutines.txt`; the boot requirements come from the
commented bootstrap `../docs/osi/c1p_disk_bootstrap.md`. The reference documents and emulators
are catalogued in `../docs/osi/README.md`.

## 0. How the 610 drives the disk

The 610 controls neither rotation nor head position directly. The drive spins on its own and
steps its head on request; the PIA only drives and reads the drive's control lines, the ACIA
turns bytes into a serial bit stream, and two one-shot circuits convert between that stream and
the FM flux pulses on the disk.

```
6502 ─ PIA U72 ─ port B ─ 7417 drivers ─────────────► J3 ─► drive: head load, step,
       │                                                    direction, write/erase
       └─ port A ◄─ terminators ◄───────────────────── J3 ◄─ drive: index, track 0,
                                                             ready, write protect
6502 ─ ACIA U71 ─ TxDATA ─ FM encoder (U68) ─ 7417 ─► J3-9 write data
         ▲ TxCLK = φ2 ÷ 8 = 125 kHz (U12, sheet 6)
         └ RxCLK / RxDATA ◄─ data separator (U70) ◄── J3-10 / J3-11 read pulses
```

- **Head:** software only. The drive moves one track per step pulse; the only feedback is the
  track 0 sensor, so software keeps the track number in RAM. Step rate and head settle time are
  6502 delay loops; the 610 adds no timing.
- **Rotation:** the computer sees one index pulse per revolution (PA7) and nothing else. A track
  position is time since index. There are no hardware sectors: a track is one stream of ACIA
  frames, idle (1) between frames, and sector boundaries are bytes OS-65D recognizes.
- **Writing:** TxCLK = φ2 ÷ 8 (125 kHz, 8 µs cells; 250 kHz is a jumper option). U68 makes a
  400 ns clock pulse at every TxCLK falling edge (where the ACIA shifts out the next bit) and a
  400 ns data pulse at the rising edge (mid-cell) when TxDATA = 0 (gates as drawn): FM with the
  data sense inverted, an idle line is clock pulses only. Out on J3-9 (write data); PB0/PB1
  enable writing and erasing in the drive.
- **Reading:** J3-10 triggers a 1 µs one-shot (U70a) = RxCLK; J3-11 triggers a 6 µs retriggerable
  one-shot (U70b) whose /Q = RxDATA. At each RxCLK the ACIA (÷1) samples RxDATA: low = a data pulse
  in the last 6 µs, i.e. mid-cell 4 µs earlier = 0; high = only the clock pulse 8 µs earlier = 1.
  This only works if J3-10 carries the clock pulses alone and J3-11 all pulses, so the drive side
  must supply separated clock (inferred; not shown on the 610 schematic).
- **Consequence:** the read side is clocked by the disk, the write side by the CPU. For the
  emulator the FM encoding, the one-shots and J3 disappear; what remains is one RxCLK per bit
  cell with the decoded bit on RxDATA, and TxDATA sampled once per cell while writing.

## 1. Partitioning: logic versus firmware

The 6502 expects the answer to a read from `$C000` within the same φ2-high phase: about 500 ns at
1 MHz, with the data valid about 100 ns before φ2 falls. Reads also have side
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

Implemented for the RAM extension (2026-11-08): `c1p_bus_if.vhd` (synchronization, safe states,
`T_DD`, RAM read/write) and `c1p_addr_decode.vhd` (the decode below, plus RAM `$2000–$9FFF`). The
PIA and ACIA selects are decoded but not connected; adding a chip means ORing its select into
`board_read_sel` and muxing its read data onto `t_d_out`. Still to do from this section: read side
effects and the interrupt routing.

- **Synchronization:** A, D, RW and PHI2 through two-flop synchronizers plus a third stage, as in
  the monitor. Latency at 50 MHz is about 40–60 ns, small against the φ2-high window.
- **Decode** (sheets 7/8): both chips sit in the `$C0xx` page (`C0XX` from the 610's decoder).
  PIA: CS1 = /A5, /CS2 = A4, RS1/RS0 = A1/A0, so `$C000–$C00F` with the four registers mirrored
  four times. ACIA: CS0 = /A5, CS1 = A4, RS = A0, so `$C010–$C01F` with its two registers
  mirrored eight times. `$C020–$C0FF` is not decoded by these chips. The C1P has no device of its
  own at `$Cxxx`.
- **Read cycle:** `T_DD = T_PHI2 and T_RW and board_selected` (the 610's equation),
  low at all other times. While `T_DD` is high, drive `T_D` with the register selected by the
  synchronized address.
- **Read side effects** (clear ACIA RDRF, clear PIA CRA/CRB bits 7/6) at the synchronized falling
  φ2 edge, as the original chips do. Applying them earlier could clear a flag before the 6502 has
  latched the data.
- **Write cycle:** at the synchronized falling φ2 edge, latch D from stage 4 (sampled 20–40 ns
  before φ2 fell), as the monitor does for LAST. The 6502 holds the data only about 10–30 ns after φ2
  falls, so the edge itself is too late.
- **Safe states:** `T_OE_N` high, `T_DD` low and `T_D` tri-stated until
  PHI2 has been seen toggling; back to that state when it stops. `T_DD`, `T_IRQ`, `T_NMI` and
  `T_OE_N` are always driven.
- **Interrupts & interval timer:** *(implemented 2026-12-29)* `c1p_timer.vhd` provides four
  independent 24-bit programmable reload channels driving PIA `CA1`/`CA2`/`CB1`/`CB2` (covering
  all 610 74LS390 decade taps `10 µs..1 s`, intermediate `2 µs..200 ms` taps, and arbitrary rates
  like `50 Hz`/`60 Hz`/`250 ms`), selectable `phi2` or `real` (`peri_clk ÷ 50` = 1.000 MHz) clock
  base, synchronous clear on `$C020–$C03F` writes (`sel_timer`), and independent PIA `/IRQA` /
  `/IRQB` routing to `T_IRQ` and/or `T_NMI` (gated by `bus_active` and `RTC_CTRL.EN`; disabled at
  reset). Configured via APB `0x020–0x030`, `/c1p_floppy.cfg`, and `fdc rtc`.

## 4. 6820 PIA (`pia6820`)

Register-level implementation of the datasheet:

| Offset | CRx bit 2 = 0 | CRx bit 2 = 1 |
|---|---|---|
| 0 | DDRA | Port A (peripheral register) |
| 1 | CRA | CRA |
| 2 | DDRB | Port B (output register) |
| 3 | CRB | CRB |

RS1/RS0 = A1/A0 (610 sheet 7).

- CRx bits 1:0 — CA1/CB1 edge and IRQ enable; bit 7 — CA1/CB1 flag.
- CRx bits 5:3 — CA2/CB2 input (edge, IRQ enable) or output (handshake, pulse, manual); bit 6 —
  CA2/CB2 flag.
- Reading port A/B clears the flags of that side; CB2 handshake is triggered by a write to port B,
  CA2 by a read of port A.
- Reading port A returns the pin levels; reading port B returns the output register for output
  bits and the pin level for input bits.

The ports are not FPGA pins; they connect internally to the drive model. On the 610, port B goes
through open-collector 7417 buffers to J3 (bit = 0 pulls the line low = active) and port A comes
back from J3 through 220/390 Ω terminators (sheet 7). Meanings from `DiskDriverRoutines.txt`:

| Bit | Port A (`$C000`) | J3 | Port B (`$C002`) | J3 |
|---|---|---|---|---|
| 0 | Drive 1 ready (0 = ready) | 24 | Write enable (0 = write) | 8 |
| 1 | Track 0 (0 = head on track 0) | 23 | Erase enable (0 = erase) | 7 |
| 2 | Fault (0 = fault) | 22 | Direction (0 = to track 39, 1 = to track 0) | 6 |
| 3 | Unused on soft-sectored OSI disks (PCjs: sector hole); tied `'1'` (inactive) | 21 | Step (moves on 1 → 0) | 5 |
| 4 | Drive 2 ready (0 = ready) | 20 | Fault reset (0 = reset) | 4 |
| 5 | Write protect (0 = protected) | 19 | Drive enable (0 = no drive selected), or side select in double-sided mode | via U67 |
| 6 | Drive select (1 = drive 1, 0 = drive 2) | via U67 | Low current (8″) / motor on (W_osi); ignored by drive model | 2 |
| 7 | Index (0 = index hole) | 17 | Head load (0 = head on disk) | 1 |

- **Drive select & double-sided** (U67/U69): in single-sided mode, J3-3 (drive 1) is active when
  PB5 = 1 and PA6 = 1, J3-18 (drive 2) when PB5 = 1 and PA6 = 0. PA6 has no J3 input; left as an
  input (DDRA bit 6 = 0, as the bootstrap does) it reads high, so the bootstrap boots drive 1. In
  double-sided mode (selected via `CTRL`), PB5 acts as side select (as with the 610's jumpers)
  while PA6 selects drive 1 vs. drive 2. The drive model takes the select from the port outputs,
  with an input PA6 counting as 1.
- **PB6 and PA3:** PB6 is ignored (the emulated disk spins whenever an image is mounted; gating
  rotation on PB6 = 0 would hang the C1P boot ROM, which keeps PB6 = 1). PA3 is tied `'1'`
  (inactive, matching soft-sectored drives).
- **CA1/CA2/CB1/CB2** have nothing to do with the disk: jumpers can connect them to a φ2-derived
  timer chain with 10 µs … 1 s outputs (U9–U11, sheet 6). Leave them inactive at first; a timer
  source for them is a later option.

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
- **Serial side:** real RX and TX shift registers. On the 610 the ACIA runs at ÷1 (OS-65D and the
  bootstrap write `$58`): RxCLK from the data separator, TxCLK = φ2 ÷ 8 (section 0). Here the
  drive model supplies both clocks and RxD, so they are synchronous by construction. ÷1 needs no
  start-bit oversampling; ÷16 and ÷64 are cheap to add for completeness.
- **DCD/CTS:** both tied low (asserted) on the 610 (sheet 8), so DCD never reports a loss of
  carrier and CTS never blocks TDRE. RTS is not connected.

The ACIA stays bit-serial rather than becoming a byte-level shortcut that hands whole bytes to
RDR. The 6850 finds frames by looking for start bits in the stream, and OS65D's synchronization
depends on that, including starting to read at an arbitrary position on the track. A real
shifter reproduces that without special cases.

## 6. Drive model (`floppy_drive`)

- **Rotation:** a bit-cell counter wrapping at the track length; an index pulse of a few ms from
  position 0.
- **Bit clock = φ2 ÷ 8** (5.25″) or **φ2 ÷ 4** (8″), counted from the synchronized falling φ2 edges
  the bus interface detects anyway. The 610 writes at φ2 ÷ 8 (or ÷ 4), and OS-65D's delays and read
  loops count 6502 cycles; a bit clock locked to φ2 keeps serial framing and disk timing in the same
  relation to the CPU regardless of the host's exact crystal frequency. Without φ2 (C1P off) the
  disk stands still, which is harmless.

  | Drive | Bit clock | Speed | Bits per track (at φ2 = 1 MHz) | Track buffer |
  |---|---|---|---|---|
  | 5.25″ | φ2 ÷ 8 = 125 kHz | 300 rpm | 25,000 | ~3.1 KB |
  | 8″ | φ2 ÷ 4 = 250 kHz | 360 rpm | ~41,700 | ~5.2 KB (8 KB / 16 blocks allocated) |

  `TRACKLEN` is a firmware-writable register set to a fixed value per drive/image type (no runtime
  φ2 measurement via `COUNT` is needed: the ~1.7% difference between 983.04 kHz and 1 MHz is
  smaller than real drive motor tolerance and invisible to the 6502).
- **Head:** a step is counted on the 1 → 0 change of PB3 (with PB2 for the direction), while the
  drive is selected; track 0 on PA1 as soon as the head is there (the bootstrap tests it right after
  its 30 ms step delay). Head load is PB7 = 0.
- **Index and gap:** the bootstrap starts reading at the end of the index pulse and resets the
  ACIA only about 25 cycles later, with no timeouts anywhere (`c1p_disk_bootstrap.md`). Track 0 has
  to stay idle (1) from the index pulse until well after that; the image conversion puts the gap
  there.
- **Track buffer:** one dual-port BRAM (8 KB = 16 blocks, enough for 8″ and 5.25″), one bit per
  bit cell, holding the decoded NRZ level the ACIA sees after the data separator. No FM encoding or
  decoding in the FPGA. Port A belongs to the drive model, port B to the APB side. Double-sided
  drives need no extra BRAM because only one side of one drive is active at a time.
- **Read:** buffer[pos] → ACIA RxD, plus the bit-clock tick.
- **Write:** while write enable is active (and `track_valid = 1` and not write-protected), ACIA
  TxD → buffer[pos]; set the dirty flag. (Kept in gateware for future write-back; firmware keeps
  drives write-protected for the initial read-only milestone.)
- **Per-drive state (2 drives, single- or double-sided):** head position, side, mounted, ready,
  write protect. Track 0 comes from the head position. A step, a drive-select change, or a
  side-select change raises a "track changed" event and immediately clears `track_valid`.
- **Fault:** stays inactive unless a write is attempted on a write-protected disk; cleared by fault
  reset.
- **While a track loads (`track_valid = 0`):** buffer writes are blocked and reads return all ones
  (idle line, no start bits), which looks to the 6502 like a drive that is still settling.

**BRAM budget** (`GEMINI.md`): 90 of 204 blocks are free after the SoC. The 32 KB RAM expansion
takes 64, leaving 26 blocks (~13 KB). One 8 KB track buffer (16 blocks) covers both 5.25″ and 8″,
single- or double-sided, leaving 10 blocks free.

## 7. Firmware

- **Images & auto-mount:** FatFs on the microSD over SPI1 and the non-blocking UART0 console are
  already implemented in `firmware/c1p_floppy/` (`sd_spi.c/.h`, `diskio.c`, ChaN's FatFs R0.16,
  `c1p_floppy.c`). Boot-time auto-mount is driven by a human-editable plain-text configuration file
  on the SD card (e.g. `/c1p_floppy.cfg` with simple `key=value` lines for `drive0`, `drive1`,
  drive type / sides), which can also be modified and saved via the UART0 serial CLI.
- **SD card layer** *(implemented)*: `sd_spi.c/.h` + `diskio.c` on SPI1 (init at 397 kHz, fast at
  5 MHz; every receive sends `0xFF` because `top.vhd` ignores `writeEnable`; fixed date for
  `FF_FS_NORTC`). Kept out of the SD Host Controller IP because the board only wires 1-bit/SPI and
  the IP core would consume ~3,600 LUTs and 16 BRAM blocks.
- **Track change:** on a "track changed" event, write the old `(drive, track, side)` back if dirty
  (once write-back is implemented), convert the new track from the image into the bit buffer, then
  mark `track_valid`. A track is 3–5 KB over SPI, a few ms, below the step rate plus head-settle
  time OS-65D waits anyway. During multi-track seeks, firmware should re-check `head_pos` (and/or
  debounce briefly) so it does not waste time loading intermediate tracks.
- **Event handling:** poll the sticky `STATUS` register in the non-blocking main loop (keeps the
  Sapphire IP unchanged; FatFs/SPI1 is not reentrant anyway). The floppy APB block exposes an
  `irq_o` output (left `open` in `top.vhd`) in case Sapphire User Interrupt A is ever wanted later.
- **Write-back** *(implemented for raw OSI images)*: mounts default to read/write (falling back to
  read-only if the FAT read-only attribute is set, or via `ro` / `fdc wp <0|1> on` / `wp0`/`wp1`
  in `/c1p_floppy.cfg`). Dirty tracks are decoded from BRAM and synced back to microSD on
  track/side/drive change, head unload, drive deselect, unmount, `fdc flush`, and after a 500 ms
  idle timeout. OS-65D tracks are encoded with OS-65D's proportional `DSKWRT` inter-sector gaps
  so in-place sector rewrites do not clobber the following sector.
- **Image formats:** because the buffer holds bit cells, the logic does not depend on the image
  format; converting is firmware work.
  - **First:** headerless raw OSI byte-level track images as in W_osi (`.65d`, `.img`,
    5.25″ and 8″, single- and double-sided): add start, even parity, stop bits, gaps and sync.
    `osiemu` `OSIDISKBITSTREAM` `.os5` containers can be converted to `.65d` on the host with
    `tools/os5_to_65d.py`.
  - **Later:** flux/bitstream images (HFE from Greaseweazle or HxC): FM-decode the bit cells.

### APB register map (proposal)

Window: APB slave 0, `0xF8100000` (`IO_APB_SLAVE_0_INPUT`), 4 KB. The bus monitor moves to an
offset inside the same window.

| Offset | Register | Contents |
|---|---|---|
| `0x000` | CTRL | C1P floppy interface enable, drive type (5.25″ φ2 ÷ 8 or 8″ φ2 ÷ 4), double-sided mode (PB5 as side select) |
| `0x004` | STATUS | events (sticky, write 1 to clear): track changed, drive select changed, side changed, written |
| `0x008` | DRIVE0 | mounted, write protect, head position (read), side (read), track valid |
| `0x00C` | DRIVE1 | same for drive 1 |
| `0x010` | TRACKLEN | bits per track |
| `0x014` | BUFADDR | buffer word address, auto-increment |
| `0x018` | BUFDATA | 32 bit cells per access |
| `0x020` | RTC_CTRL | 610 interval timer enable, `phi2`/`real` clock select, independent `IRQA`/`IRQB` routing (`off`/`irq`/`nmi`/`both`), live status |
| `0x024–0x030` | RTC_CA1..CB2 | 24-bit reload period in ticks per PIA control line (`0` = off, `2..16777215`) |
| `0x100` | MONITOR | `c1p_bus_monitor` LIVE / LAST / COUNT |

The address/data pair keeps the buffer out of the 4 KB window; at 50 MHz APB it moves a 5.2 KB
track in well under a millisecond. A directly mapped buffer would need `APBSlave0_Size` raised
to 64 KB in the IP Manager.

## 8. Steps

1. **`acia6850` and `pia6820`** as standalone VHDL cores, each with a GHDL testbench checking the
   datasheet behavior: flags, read side effects, word formats, CA/CB modes.
2. **`c1p_bus_if`:** *(RAM decode, `T_DD`, tri-state, safe states and testbench are done)* — wire
   PIA and ACIA selects, read data mux, write strobes, and read side effects at `phi2_fall`.
3. **PIA on hardware:** the 6502 writes and reads `$C000–$C003` from the C1P monitor ROM;
   `c1p_bus_monitor` and TP9 (`T_DD`) confirm the timing.
4. **Drive model (`floppy_drive`) + APB wrapper:** 8 KB track buffer, rotation/index, step/side/
   select logic, merged with `c1p_bus_monitor` in APB slave 0; verify with a fixed test track in
   BRAM and a read loop on the C1P.
5. **Firmware (read-only first):** raw OSI image parser (5.25″/8″, single-/double-sided), boot-time
   auto-mount, UART0 mount/unmount/status commands, polled track loading; then boot OS-65D.
6. **Later:** write-back to raw OSI images *(implemented)* and/or HFE image support.

## 9. Decisions & remaining open items

Settled (2026-12-12):
- **Drive types & geometry:** 5.25″ and 8″, single- and double-sided (one 8 KB / 16-block track
  buffer).
- **Image format & write support:** raw OSI images (as in W_osi), read-only first.
- **Interrupts & timer:** implemented (`c1p_timer.vhd`, APB `0x020–0x030`, `fdc rtc` CLI and
  `/c1p_floppy.cfg`; disabled at reset so polling software like OS-65D is unaffected).
- **PB6 & PA3:** ignore PB6 (spin whenever mounted); tie PA3 = `'1'` (inactive).
- **φ2 timing:** fixed `TRACKLEN` per drive/image type; do not measure φ2 at runtime.
- **Firmware events:** poll APB `STATUS` in the main loop (leave `irq_o` unconnected for now).
- **Mounting:** auto-mount at boot time from a human-editable plain-text config file on the SD card,
  also modifiable via the UART0 serial CLI.

No open design decisions remain for steps 1–5.
