# C1P disk bootstrap (SYNMON `$FC00–$FCFF`)

Commented disassembly of the C1P's disk boot code, the first code the floppy emulator
(`../../fpga/floppy_emulator.md`) has to satisfy. Source: block `c1_disk_FC00` of the local
syn600_images collection (MD5 `cd39853de5b8d7f20772d1f8f827790b`), offset `$400` of
`synmon.rom` = PCjs `system.hex` (see `README.md`). Disassembled 2026-10-27.

Port bit meanings are those of `DiskDriverRoutines.txt` (Chris McIntosh, 1980). Times are
6502 cycles; "ms" assumes a 1 MHz φ2, which the C1P's clock is close to.

## Entry points

| Address | Called from | Function |
|---|---|---|
| `$FC00` | `$FF5C`, the `D` answer to `D/C/W/M ?` | Boot: load track 0, then `JMP ($00FD)` to the load address |
| `$FC06` | — (no caller in the C1P blocks) | Load track 0, then return to the 65V monitor at `$FE00` |
| `$FC0C` | `$FC00`, `$FC06` | The loader (subroutine) |
| `$FCA6`… | reset, monitor, keyboard | Serial ACIA and keyboard helpers, not disk related (last section) |

## Listing

```
                ; ---- entry points -------------------------------------------------
FC00  20 0C FC  BOOT:   JSR LOAD        ; load track 0
FC03  6C FD 00          JMP ($00FD)     ; run it at its load address
FC06  20 0C FC  LOADMON:JSR LOAD        ; load track 0
FC09  4C 00 FE          JMP $FE00       ; back to the 65V monitor

                ; ---- PIA set-up ----------------------------------------------------
FC0C  A0 00     LOAD:   LDY #$00
FC0E  8C 01 C0          STY $C001       ; CRA = $00: address 0 = DDRA
FC11  8C 00 C0          STY $C000       ; DDRA = $00: port A all inputs (PA6 too)
FC14  A2 04             LDX #$04
FC16  8E 01 C0          STX $C001       ; CRA = $04: address 0 = port A; CA1/CA2 IRQs off
FC19  8C 03 C0          STY $C003       ; CRB = $00: address 2 = DDRB
FC1C  88                DEY             ; Y = $FF
FC1D  8C 02 C0          STY $C002       ; DDRB = $FF: port B all outputs
FC20  8E 03 C0          STX $C003       ; CRB = $04: address 2 = port B; CB1/CB2 IRQs off
FC23  8C 02 C0          STY $C002       ; ORB = $FF: no write/erase, step high, head
                                        ;   lifted; PB5 = 1 ("drive on")

                ; ---- seek track 0 --------------------------------------------------
                ; First pass: one step towards track 39 (PB2 = 0); every further
                ; pass: one step towards track 0 (PB2 = 1) until PA1 reads 0.
FC26  A9 FB             LDA #$FB        ; ORB value: PB2 = 0 (direction: to track 39)
FC28  D0 09             BNE STEP        ; (always)
FC2A  A9 02     TRK0:   LDA #$02
FC2C  2C 00 C0          BIT $C000       ; PA1 = 0: head on track 0?
FC2F  F0 1C             BEQ HEAD        ; yes: done
FC31  A9 FF             LDA #$FF        ; ORB value: PB2 = 1 (direction: to track 0)
FC33  8D 02 C0  STEP:   STA $C002       ; set direction, PB3 (step) high
FC36  20 A5 FC          JSR RET         ; 12-cycle delay (JSR to an RTS)
FC39  29 F7             AND #$F7
FC3B  8D 02 C0          STA $C002       ; PB3 low: step (moves on the 1 -> 0 change)
FC3E  20 A5 FC          JSR RET         ; 12-cycle delay
FC41  09 08             ORA #$08
FC43  8D 02 C0          STA $C002       ; PB3 high again (low for 18 cycles)
FC46  A2 18             LDX #$18
FC48  20 91 FC          JSR DELAY       ; 24 x 1.25 ms = 30 ms step time
FC4B  F0 DD             BEQ TRK0        ; (always: DELAY returns with Z = 1)

                ; ---- load head, wait for index -------------------------------------
FC4D  A2 7F     HEAD:   LDX #$7F
FC4F  8E 02 C0          STX $C002       ; ORB = $7F: PB7 = 0, head on disk
FC52  20 91 FC          JSR DELAY       ; 127 x 1.25 ms = 159 ms head settle
FC55  AD 00 C0  IDX1:   LDA $C000
FC58  30 FB             BMI IDX1        ; wait for PA7 = 0 (index hole)
FC5A  AD 00 C0  IDX2:   LDA $C000
FC5D  10 FB             BPL IDX2        ; wait for PA7 = 1 (end of index pulse)

                ; ---- ACIA set-up ---------------------------------------------------
FC5F  A9 03             LDA #$03
FC61  8D 10 C0          STA $C010       ; CR = $03: master reset
FC64  A9 58             LDA #$58
FC66  8D 10 C0          STA $C010       ; CR = $58: /1, 8 data bits, even parity, 1 stop,
                                        ;   RTS high, TX and RX interrupts off

                ; ---- read track 0 header and data ----------------------------------
FC69  20 9C FC          JSR RDBYTE
FC6C  85 FE             STA $FE         ; byte 0: load address, high byte
FC6E  AA                TAX             ;   (kept in X)
FC6F  20 9C FC          JSR RDBYTE
FC72  85 FD             STA $FD         ; byte 1: load address, low byte
FC74  20 9C FC          JSR RDBYTE
FC77  85 FF             STA $FF         ; byte 2: number of 256-byte pages
FC79  A0 00             LDY #$00
FC7B  20 9C FC  PAGE:   JSR RDBYTE
FC7E  91 FD             STA ($FD),Y     ; store at load address + offset
FC80  C8                INY
FC81  D0 F8             BNE PAGE        ; 256 bytes per page
FC83  E6 FE             INC $FE         ; next page
FC85  C6 FF             DEC $FF
FC87  D0 F2             BNE PAGE        ; until the page count is used up
FC89  86 FE             STX $FE         ; ($FD) = load address again, for JMP ($00FD)
FC8B  A9 FF             LDA #$FF
FC8D  8D 02 C0          STA $C002       ; ORB = $FF: head lifted
FC90  60                RTS

                ; ---- DELAY: X x 1250 cycles (+11) -----------------------------------
FC91  A0 F8     DELAY:  LDY #$F8
FC93  88        DLY1:   DEY
FC94  D0 FD             BNE DLY1        ; 248 x 5 - 1 = 1239 cycles
FC96  55 FF             EOR $FF,X       ; 4-cycle filler; A is garbage afterwards
FC98  CA                DEX
FC99  D0 F6             BNE DELAY
FC9B  60                RTS             ; returns with Z = 1 (from DEX)

                ; ---- RDBYTE: wait for the ACIA, return the byte in A ---------------
FC9C  AD 10 C0  RDBYTE: LDA $C010       ; status register
FC9F  4A                LSR A           ; bit 0 (RDRF) -> carry
FCA0  90 FA             BCC RDBYTE      ; no byte yet: wait (no timeout)
FCA2  AD 11 C0          LDA $C011       ; data register (clears RDRF)
FCA5  60        RET:    RTS             ; also the target of the 12-cycle delay JSRs

                ; ---- not disk related ----------------------------------------------
FCA6  A9 03     SERINI: LDA #$03
FCA8  8D 00 F0          STA $F000       ; serial (cassette) ACIA: master reset
FCAB  A9 11             LDA #$11
FCAD  8D 00 F0          STA $F000       ; /16, 8 data bits, no parity, 2 stop
FCB0  60                RTS             ; (called by the reset code at $FF0F)
FCB1  48        SEROUT: PHA
FCB2  AD 00 F0  SER1:   LDA $F000
FCB5  4A                LSR A
FCB6  4A                LSR A           ; bit 1 (TDRE) -> carry
FCB7  90 F9             BCC SER1        ; wait until the transmitter is free
FCB9  68                PLA
FCBA  8D 01 F0          STA $F001       ; send the byte
FCBD  60                RTS
FCBE  49 FF     KEYROW: EOR #$FF
FCC0  8D 00 DF          STA $DF00       ; select keyboard row(s), active low
FCC3  49 FF             EOR #$FF
FCC5  60                RTS
FCC6  48        KEYCOL: PHA
FCC7  20 CF FC          JSR KEYRD
FCCA  AA                TAX             ; X = column bits
FCCB  68                PLA
FCCC  CA                DEX
FCCD  E8                INX             ; Z = 1 if no key in the row
FCCE  60                RTS
FCCF  AD 00 DF  KEYRD:  LDA $DF00
FCD2  49 FF             EOR #$FF        ; columns, inverted to active high
FCD4  60                RTS

FCD5–FCFF       FF ...                  ; unused
```

## What the emulator has to provide

- **Registers used:** PIA `$C000–$C003` (DDR/port select through CRx bit 2, no CA/CB lines,
  no interrupts) and ACIA `$C010/$C011` (control `$03` then `$58`, status bit 0 only). Parity,
  framing and overrun errors are never checked.
- **Drive selection:** the bootstrap never touches drive select. PA6 stays an input (DDRA = 0)
  and ORB bit 5 is 1 throughout, so the boot drive is whatever the 610 selects in that state
  (**verify** on the 610 schematic). Drive ready (PA0) is not checked either.
- **Seek:** one step towards track 39 first, then steps towards track 0 until PA1 = 0. Direction
  is set 18 cycles before the falling step edge and stays put for the 30 ms step time; the step
  pulse is low for 18 cycles. The drive model has to count a step on the 1 → 0 change of PB3
  (`DiskDriverRoutines.txt`) and report track 0 on PA1 as soon as the head arrives — the loop
  tests it right after each step delay, with no settle time of its own.
- **Head load:** PB7 = 0 (`ORB = $7F`), then 159 ms delay; lifted again with `ORB = $FF` at the
  end.
- **Index:** waits for PA7 low, then high: data reading starts at the end of the index pulse.
  Neither wait has a timeout, so a missing index pulse hangs the boot.
- **Gap after index:** the ACIA is reset only about 25 cycles after the end of the index pulse.
  A start bit that arrives earlier is lost or misframed, so track 0 must stay idle (mark) from
  the index pulse until well after that — the image conversion has to put a gap there.
- **Track 0 format:** after the gap, byte 0 = load address high, byte 1 = load address low,
  byte 2 = page count, then page count × 256 data bytes, each as an 8E1 frame. The bootstrap
  jumps to the load address afterwards (`JMP ($00FD)`).
- **Byte rate margin:** the read loop needs 35 cycles per byte (47 at a page end). A frame takes
  11 bit times: 88 µs at 125 kbit/s (5.25″), 44 µs at 250 kbit/s (8″). The ACIA's receive data
  register buffers one byte while the next shifts in, so even 8″ timing is met.
- **No timeouts anywhere:** `RDBYTE` waits forever for RDRF. If the emulated drive delivers no
  data (no image mounted, track not loaded yet), the C1P hangs in the loop at `$FC9C` instead of
  reporting an error.
