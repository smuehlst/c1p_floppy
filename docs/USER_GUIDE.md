# User Guide — Challenger 1P Setup, microSD, Configuration & Serial CLI

This guide is for users who have an assembled and programmed `c1p_floppy` board and want to install and operate it with an **Ohio Scientific Challenger 1P (OSI 600)**.

---

## 1. Connecting to the Challenger 1P (OSI 600)

### Required OSI 600 Modification (+5 V on J1 Pin 11)

> [!IMPORTANT]
> The factory OSI 600 mainboard does **not** supply +5 V on expansion connector `J1` pin 11. Before plugging `c1p_floppy` into your Challenger 1P for bus-powered operation, solder a short wire on the **bottom side** of the OSI 600 mainboard from the wide **+5 V rail** to **`J1` pin 11** (verify +5.0 V at pin 11 vs. `GND` on pin 8 or 40 before plugging in `c1p_floppy`).

`c1p_floppy` protects `J1` pin 11 with a resettable 0.75 A PTC fuse (`F1`) and an OR-ing Schottky diode (`D7`). Because `D7` and `D8` isolate the C1P supply from the bench header `J4`, you can also leave `J4` unused during normal C1P operation.

![Challenger 1P (OSI 600) bottom-side modification: short wire soldered from the wide +5 V rail to pin 11 of the 40-pin J1 expansion socket](c1p_expansion_socket_5V_pin_11.jpg)

### Seating the Board

1. Power off the Challenger 1P.
2. Plug `c1p_floppy`'s 40-pin wire-wrap socket (`J1`) into the OSI 600's `J1` expansion socket.
   - **Orientation:** The board's bottom edge (`J2` micro-USB and `J3` microSD) faces away from the keyboard; the top edge faces toward the OSI 600's keyboard. Always verify pin 1 alignment before pressing the board down.
3. Plug a micro-USB cable into `J2` if you want to use the serial management console (USB is optional during normal operation once `/c1p_floppy.cfg` is set up; the board is self-powered and draws no power from USB `VBUS`).

![c1p_floppy installed on an Ohio Scientific Model 600 (Challenger 1P) mainboard](c1p_floppy_installed.jpg)

### Using a microSD Extender Cable

If your Challenger 1P is inside its enclosure, you can bring the microSD slot outside using a ribbon extender (such as the Adafruit 3688).

> [!NOTE]
> With a microSD extender cable, the pseudo-card stays permanently plugged into `J3`, so the hardware card-detect switch (`T_SD_DET_N`) always reads "present". After swapping the real microSD card at the far end of the extender, run `mount` in the serial console (or press `SW1` to reset the board) so the firmware re-initializes the card and reloads `/c1p_floppy.cfg`.

---

## 2. Indicators & Controls

| Ref | Function | Behavior |
|---|---|---|
| `D3` (yellow) | `CDONE` | On when the FPGA is configured. |
| `D4` (red) | `NSTATUS` | Off during normal operation; lights if FPGA configuration fails. |
| `D5` (yellow) | User LED1 | Blinks (~1 Hz) while firmware is running; toggles per packet during YMODEM uploads. |
| `D6` (yellow) | User LED2 | On while a microSD card is mounted. |
| `SW1` (`CRST`) | FPGA Reset | Reconfigures the FPGA from internal SPI flash and restarts the firmware. |
| `SW2` (`USER`) | User Button | Connected to Sapphire GPIO0 bit 2 (reserved for future use). |

---

## 3. Challenger 1P Memory Map & Booting OS-65D

Once `c1p_floppy` detects the 6502 `PHI2` clock toggling, it automatically enables its bus interface:

- **`$2000–$9FFF` (32 KB RAM Extension):** Always active alongside the OSI 600's built-in 8 KB RAM (`$0000–$1FFF`), giving 40 KB of contiguous RAM.
- **`$C000–$C01F` (OSI 610 Floppy Controller):** Emulated 6820 PIA (`$C000–$C00F`) and 6850 ACIA (`$C010–$C01F`), mirrored across `$C0xx` as on the original OSI 610 board. Active whenever at least one disk image or the virtual boot-menu disk is active.
- **`$C020–$C03F` (OSI 610 Interval Timer / RTC Clear):** Write-only synchronous clear for the programmable 4-channel interval timer (mirrored at `$C060`, `$C0A0`, `$C0E0`; reads do not drive the bus). Timer outputs feed PIA `CA1`/`CA2`/`CB1`/`CB2`, and PIA `/IRQA` and `/IRQB` can be independently routed to C1P `/IRQ` or `/NMI` (disabled at reset; see [Section 7](#7-programmable-610-interval-timer-real-time-clock)).
- **`$C100–$C1FF` (Host Mailbox):** Command/status registers (`$C100–$C10F`, protected by an `$A5`/`$5A` unlock sequence) and a 240-byte shared data window (`$C110–$C1FF`) bridged to the Sapphire RISC-V SoC.
- **`$C800–$C87F` (Built-in Loader LUT-ROM):** Read-only 6502 loader stub that streams the on-screen disk selector from internal SPI flash (`0x190000`) into `$9000` and launches it.

### Booting from Disk & Standalone On-Screen Disk Selector

1. **Direct disk boot:** Configure `drive0` in `/c1p_floppy.cfg` (or mount via the on-screen menu / serial console), reset the Challenger 1P, and press **`D`** at `D/C/W/M?`.
2. **Launch the on-screen disk selector from any state (`RESET → M → C800G`):**
   - Press **RESET / BREAK**, press **`M`** to enter the 65V Monitor, and type **`C800G`**.
   - The `$C800` LUT-ROM stub unlocks `$C100`, streams the 6502 selector binary from internal SPI flash into `$9000`, and opens the 24×24 selector screen — even if no disk image is mounted, no SD card is inserted, or the previously booted disk lacks any menu utility.
3. **Automatic virtual boot-menu disk on `D`:**
   - With the default `boot_menu=auto`, pressing **`D`** when `drive0` is empty serves a synthetic 1-page Track 0 (`JMP $C800`) instead of hanging in the ROM bootstrap.
   - Setting `boot_menu=on` in `/c1p_floppy.cfg` (or pressing **`O`** in the selector) always shows the on-screen menu on `D`, with your configured `drive0`/`drive1` pre-mounted; press **`B`** to boot Drive 0 via `$FC00`.
   - Setting `boot_menu=off` disables the virtual Track 0 completely (the menu remains reachable via `M → C800G`).

#### On-Screen Selector Controls (Stock 53-Key C1P Keyboard, Case-Insensitive)

| Key(s) | Action |
|---|---|
| `I` / `K` (or `-` / `+`, `P` / `N`, `SPACE`) | Move selection cursor up / down |
| `,` / `.` | Page up / page down (12 entries per page) |
| `0` or `RETURN` | Mount highlighted image on **Drive 0** |
| `1` | Mount highlighted image on **Drive 1** |
| `U` → `0` / `1` / `A` | Flush and unmount Drive 0, Drive 1, or All |
| `W` → `0` / `1` | Toggle Write-Protect (`[RO]` / `[RW]`) on Drive 0 or Drive 1 |
| `T` / `H` / `O` | Cycle default Type (`AUTO`/`525`/`8"`), Sides (`AUTO`/`SS`/`DS`), or Boot-Menu (`AUTO`/`ON`/`OFF`) |
| `S` | Save current mounts and preferences to `/c1p_floppy.cfg` |
| `R` | Remount microSD card and reload `/c1p_floppy.cfg` (useful with a microSD extender cable) |
| `B` | Prepare Drive 0, lock `$C100`, and boot immediately via `JMP $FC00` |
| `M` or `ESC` | Lock `$C100` and return to the 65V Monitor (`JMP $FE00`) |

### Safe Write-Back & Power-Off

Disk writes from the Challenger 1P go into an 8 KB BRAM track buffer and are written back to the microSD card automatically whenever:
- the C1P steps to another track, switches drives, or switches sides,
- the C1P unloads the head or deselects the drive, or
- an idle timeout elapses after the last write.

Before removing the microSD card or powering off immediately after a disk write, wait a moment or run **`fdc flush`** (or `fdc unmount all`) in the serial console to guarantee all modified tracks are written to the card.

---

## 4. microSD Card & Supported Disk Images

### Card Formatting & Layout

- Format the microSD card as **FAT12**, **FAT16**, or **FAT32** (standard SD / SDHC / SDXC cards in SPI mode).
- Place disk images and the optional `/c1p_floppy.cfg` file in the **root directory (`/`)**.
- Maximum filename length is **63 characters** (avoid spaces in filenames so they can be passed directly to CLI commands).

### Supported OSI Disk Image Formats

`c1p_floppy` natively supports headerless raw byte-level Ohio Scientific track images (the `W_osi` format). The on-screen disk selector (`C800G`) lists `.65d` and `.img` files in `/`:

| Format | Extensions | Bytes / Track | Tracks / Side | Sides |
|---|---|---|---|---|
| **5.25"** (125 kbit/s, `φ2/8`) | `.65d`, `.img` | 2,304 (`0x0900`, 9 pages) | 35, 40, or 80 | Single- or double-sided |
| **8"** (250 kbit/s, `φ2/4`) | `.65d`, `.img` | 3,072 / 3,328 / 3,584 / 3,840 (12–15 pages) | 77 | Single- or double-sided |

Geometry (5.25" vs. 8", single- vs. double-sided, side-sequential vs. cylinder-interleaved DS layout) is auto-detected from file size and track header probing. If an ambiguous image needs a hint, override it via `/c1p_floppy.cfg` (`type`, `sides`) or `fdc mount` options (`525`/`8`, `ss`/`ds`).

#### Converting `.os5` (`OSIDISKBITSTREAM`) Images

`.os5` files used by `osiemu` and distributions such as **CP/M-65** (`osi600mf.os5`) are **bitstream containers** (a 256-byte `OSIDISKBITSTREAM` header followed by 3,328-byte pre-framed 8E1 tracks), not headerless raw `.65d` images. Convert them to `.65d` on your host PC before copying to the microSD card using [tools/os5_to_65d.py](../tools/os5_to_65d.py):

```bash
python3 tools/os5_to_65d.py osi600mf.os5
# writes osi600mf.65d (40 tracks, 92,160 bytes)
```

#### Packaging C1P `.lod` Programs onto an OS-65D Drive B Disk Image

To run 65V machine-monitor `.lod` programs from **OS-65D** via the `XQT` command on Drive B (with your standard OS-65D boot disk in Drive A):

1. Convert each `.lod` file into an OS-65D `XQT` executable with [tools/lod_to_xqt.py](../tools/lod_to_xqt.py) (supports plain 65V `.lod` as well as two-stage MOS-hex and OSI-binary cassette `.lod` files, wrapping the segments in a zero-page-safe 6502 relocator stub at `$327E` for 5.25" or `$317E` for 8"):

   ```bash
   python3 tools/lod_to_xqt.py myprog.lod myprog.xqt -v
   ```

2. Build a Drive B `.65d` data disk image from one or more `.xqt` (or raw OS-65D) files with [tools/mk_os65d_disk.py](../tools/mk_os65d_disk.py):

   ```bash
   python3 tools/mk_os65d_disk.py -o diskb.65d MYPROG=myprog.xqt OTHER=other.xqt -v
   # or auto-convert .lod inputs directly:
   python3 tools/mk_os65d_disk.py -o diskb.65d --convert-lod MYPROG=myprog.lod -v
   # inspect an existing .65d directory:
   python3 tools/mk_os65d_disk.py --list diskb.65d
   ```

3. Copy `diskb.65d` to the microSD card (or upload via `rx`), mount your OS-65D boot disk on **Drive 0** and `diskb.65d` on **Drive 1**, boot OS-65D (`D`), and run:
   - From the `A*` kernel prompt: `SELECT B`, then `XQT MYPROG`
   - From BASIC: `DISK! "SELECT B"`, then `DISK! "XQT MYPROG"` (or `RUN "DIR"` to list Drive B)

---

## 5. Configuration File (`/c1p_floppy.cfg`)

Whenever a microSD card is inserted or mounted (or when you run `fdc reload`), the firmware reads `/c1p_floppy.cfg` from the root of the card and automatically mounts the listed images.

### Syntax

- Plain text `key=value` lines (keys and values are case-insensitive; surrounding whitespace is ignored).
- Comments start with `#` or `;` and run to the end of the line.
- Blank lines are ignored.

| Key | Accepted Values | Default | Description |
|---|---|---|---|
| `drive0` | `<filename>` | *(none)* | Disk image in `/` to auto-mount on Drive 0 (boot drive). |
| `drive1` | `<filename>` | *(none)* | Disk image in `/` to auto-mount on Drive 1. |
| `wp0` | `on`/`off`, `ro`/`rw`, `1`/`0`, `true`/`false`, `yes`/`no` | auto (RW unless FAT read-only) | Write-protect tab for Drive 0. |
| `wp1` | `on`/`off`, `ro`/`rw`, `1`/`0`, `true`/`false`, `yes`/`no` | auto (RW unless FAT read-only) | Write-protect tab for Drive 1. |
| `type` | `auto`, `525` (`5.25`), `8` (`8inch`) | `auto` | Default drive speed/size geometry hint for mounts. |
| `sides` | `auto`, `1` (`ss`), `2` (`ds`) | `auto` | Default single-/double-sided hint for mounts. |
| `boot_menu` | `auto`, `on`, `off` | `auto` | Virtual Track 0 boot-menu disk behavior on `D` (`auto` = when `drive0` empty, `on` = always, `off` = disabled). |
| `rtc_clock` | `phi2`, `real` | `phi2` | Interval timer clock base: `phi2` (~983.04 kHz C1P bus clock, 610-authentic) or `real` (exact 1.000 MHz from the board oscillator). |
| `rtc_ca1` .. `rtc_cb2` | `off`, `<N>us`, `<N>ms`, `<N>s`, `<N>hz` | `off` | Programmable reload period (2 µs – 16.77 s) for each PIA control line (`rtc_ca1`, `rtc_ca2`, `rtc_cb1`, `rtc_cb2`). |
| `rtc_irqa`, `rtc_irqb` | `off`, `irq`, `nmi`, `both` | `off` | Independent interrupt routing from PIA `/IRQA` (`CA1`/`CA2`) and `/IRQB` (`CB1`/`CB2`) to C1P `/IRQ` and/or `/NMI`. |

### Example `/c1p_floppy.cfg`

```ini
# c1p_floppy auto-mount configuration
drive0=os65d_v32.img
wp0=on
drive1=work.img
wp1=off
type=auto
sides=auto
boot_menu=auto
rtc_clock=phi2
rtc_ca1=off
rtc_ca2=off
rtc_cb1=off
rtc_cb2=off
rtc_irqa=off
rtc_irqb=off
```

You can also configure drives interactively over the serial console and save the current state directly to `/c1p_floppy.cfg` using **`fdc save`**.

---

## 6. Serial Command Line Interface (CLI)

### Connecting from Linux

The board's FT4232H exposes four USB interfaces:
- **Channel A (`if00`):** Sapphire RISC-V Soft TAP (OpenOCD debugging)
- **Channel B (`if01`):** FPGA configuration JTAG (Efinity Programmer)
- **Channel C (`if02`):** **Serial Console (`115200 8N1`, no flow control)**
- **Channel D (`if03`):** Unused

Connect to Channel C using its persistent `/dev/serial/by-id/` symlink (typically `/dev/ttyUSB2` when no other FTDI device is attached):

```bash
picocom -b 115200 /dev/serial/by-id/usb-STM_C1P_610_Floppy_Emulator_*-if02-port0
```

*(Any terminal emulator—`minicom`, `screen`, `tio`, `putty`—works at `115200 8N1` with hardware/software flow control off.)*

### Command Reference

#### microSD Card & File Management

| Command | Description |
|---|---|
| `ls` (or `l`) | List all files and directories in `/` (auto-mounts the card if not yet mounted). |
| `mount` | Unmount and remount the microSD card, list `/`, and reload `/c1p_floppy.cfg`. Use after swapping cards on an extender cable. |
| `rx` | Upload a file to `/` over UART0 using **YMODEM** (flushes dirty tracks first; refuses to overwrite an existing file—`rm` it first; press `Ctrl-X` twice to cancel). |
| `rm <file>` | Delete a file from `/` after interactive `[y/N]` confirmation (refuses to delete a currently mounted image). |
| `mv <old> <new>` | Rename a file on `/` (refuses to rename a currently mounted image). |

**Uploading a disk image via YMODEM on Linux:**
1. Run `rx` in the `c1p_floppy` console.
2. In `picocom`, press `Ctrl-A Ctrl-S` (with `sb` from `lrzsz` installed: `sudo apt install lrzsz`) and enter the path to your local disk image file; or in `minicom`, press `Ctrl-A S` → **ymodem**.

#### Floppy Controller & Drive Management

| Command | Description |
|---|---|
| `fdc` / `fdc status` | Show controller registers, active drive/track/side, mounted image details, and load/save counts. |
| `fdc mount <0\|1> <file> [525\|8] [ss\|ds] [ro\|rw]` | Mount a raw OSI disk image onto Drive 0 or Drive 1. Optional hints override auto-detection (`5.25` is accepted for `525`; `1`/`2` for `ss`/`ds`; `wp` for `ro`). Default is `rw` unless the file has the FAT read-only attribute. |
| `fdc unmount <0\|1\|all>` | Flush dirty tracks and unmount Drive 0, Drive 1, or both (`umount` is accepted as an alias). |
| `fdc wp <0\|1> [on\|off]` | Toggle or set the write-protect tab on Drive 0 or 1 (`1`/`ro` = `on`, `0`/`rw` = `off`). Flushes any dirty track before switching to read-only. |
| `fdc flush` | Immediately write any dirty track in BRAM back to the microSD card (`sync` is accepted as an alias). |
| `fdc config` | Print current default `type`/`sides`/`boot_menu` preferences, mounted drive paths, and RTC settings. |
| `fdc save` | Write the current mounted drives, write-protect states, `type`/`sides`/`boot_menu` preferences, and RTC settings to `/c1p_floppy.cfg`. |
| `fdc reload` | Unmount all drives and re-read `/c1p_floppy.cfg` from the microSD card. |
| `fdc type <auto\|525\|8>` | Set the default drive type preference for future mounts and `fdc save`. |
| `fdc sides <auto\|1\|2\|ss\|ds>` | Set the default sides preference for future mounts and `fdc save`. |
| `fdc bootmenu <auto\|on\|off>` | Set virtual Track 0 boot-menu disk mode (`auto`, `on`, `off`). |
| `fdc rtc` | Show current RTC configuration (`en`, `clk`, `irqa`, `irqb`, `ca1..cb2`) and live PIA interrupt/output status. |
| `fdc rtc off` | Disconnect all four RTC channels and disable both `irqa` and `irqb` interrupt routes. |
| `fdc rtc clock <phi2\|real>` | Select the RTC clock base (`phi2` = C1P `PHI2`, `real` = 1.000 MHz board oscillator). |
| `fdc rtc <ca1\|ca2\|cb1\|cb2> <off\|rate>` | Set the period for a PIA control line (`off`, `<N>us`, `<N>ms`, `<N>s`, `<N>hz`, or raw ticks, 2 µs – 16.77 s). |
| `fdc rtc <irqa\|irqb> <off\|irq\|nmi\|both>` | Independently route PIA `/IRQA` or `/IRQB` to C1P `/IRQ`, `/NMI`, both, or neither. |
| `fdc trace [on\|off]` | Toggle or set verbose track load/save trace logging on the serial console. |

#### Diagnostics & Help

| Command | Description |
|---|---|
| `bus` | Sample the 6502 bus monitor for 100 ms and print `LIVE`, `LAST`, `COUNT` (with measured `PHI2` frequency in kHz), `LAST_IO`, and `IO_CNT` (`$C0xx` accesses). |
| `menu` | Print `$C100` mailbox status and verify the 6502 menu binary in internal SPI flash (`0x190000`) or SD fallback (`/c1p_menu.bin`). |
| `fdc test` | Unmount SD images and load a synthetic 5.25" read-only test track (`$00..$FF` in 8E1) into BRAM for hardware testing. |
| `fdc valid` | Debug helper: clear sticky events and assert `MOUNTED` + `VALID` on Drive 0. |
| `fdc clear` | Debug helper: clear sticky controller status/event flags. |
| `fdc off` | Unmount all drives and disable the C1P floppy controller. |
| `help` (or `?`) | Print the built-in command summary. |

---

## 7. Programmable 610 Interval Timer (Real Time Clock)

`c1p_floppy` emulates and extends the OSI 610 expander board's interval timer (`U9–U11`, 74LS390) and its optional jumper pads to the 6820 PIA (`U72`) and CPU interrupt lines:

- **Four independent 24-bit programmable reload channels** drive PIA `CA1`, `CA2`, `CB1`, and `CB2`. Each channel accepts any period from **2 µs to 16.77 s** (`<N>us`, `<N>ms`, `<N>s`, `<N>hz`, or raw tick count; `off` disconnects the channel and holds it idle high). This covers all classic 610 74LS390 decade taps (`10us`, `100us`, `1ms`, `10ms`, `100ms`, `1s`), intermediate `QA` taps (`2us`–`200ms`), and arbitrary rates such as `50hz`, `60hz`, or `250ms`.
- **Selectable clock base (`rtc_clock`):**
  - `phi2` *(default)*: clocks from the Challenger 1P's rising `PHI2` (~983.04 kHz), matching original 610 hardware.
  - `real`: clocks from an internal `50 MHz ÷ 50` prescaler (**exact 1.000 MHz**, ±50 ppm from the board's 12 MHz oscillator), eliminating the ~1.72% (~1 min/hr) wall-clock drift of the C1P's `PHI2` clock.
- **Synchronous clear:** Any 6502 write to `$C020–$C03F` (mirrored at `$C060`, `$C0A0`, `$C0E0`) resets the `real` prescaler and all four channel counters to 0 in phase.
- **Independent interrupt routing:** PIA `/IRQA` (driven by `CA1`/`CA2`) and `/IRQB` (driven by `CB1`/`CB2`) can each be independently routed to `off`, `irq` (J1 pin 1), `nmi` (J1 pin 2), or `both`. Both outputs are gated by `bus_active` and disabled at reset so polling software such as OS-65D is unaffected.

### PIA Control Lines (`CA1`, `CA2`, `CB1`, `CB2`)

The MC6820 PIA at `$C000–$C003` provides four peripheral control lines grouped into two symmetric halves:

- **Side A (`CRA` at `$C001`, drives `/IRQA`):** `CA1` (input-only) and `CA2` (dual-purpose input/output).
- **Side B (`CRB` at `$C003`, drives `/IRQB`):** `CB1` (input-only) and `CB2` (dual-purpose input/output).

On each side (`CRA` for Side A, `CRB` for Side B):
- **`CA1` / `CB1` (always interrupt inputs):** `CRx` bit 1 selects the active edge (`0` = falling, `1` = rising). An active transition latches `CRx` bit 7 (`IRQA1` / `IRQB1`), and asserts `/IRQA` / `/IRQB` when `CRx` bit 0 = `1`.
- **`CA2` / `CB2` (dual-purpose):** When `CRx` bit 5 = `0`, `CA2` / `CB2` operates as a second edge-triggered interrupt input: `CRx` bit 4 selects the active edge (`0` = falling, `1` = rising), latching `CRx` bit 6 (`IRQA2` / `IRQB2`) and asserting `/IRQA` / `/IRQB` when `CRx` bit 3 = `1`. *(When `CRx` bit 5 = `1`, `CA2` / `CB2` switches to output mode—handshake, pulse, or manual—and `IRQA2` / `IRQB2` is disabled.)*
- **Clearing flags:** Reading Port A (`$C000`, with `CRA` bit 2 = `1`) clears `IRQA1` and `IRQA2` and releases `/IRQA`; reading Port B (`$C002`, with `CRB` bit 2 = `1`) clears `IRQB1` and `IRQB2` and releases `/IRQB`.

On an original OSI 610 board, timer taps and `/IRQA`/`/IRQB` were routed to these lines via solder jumpers; `c1p_floppy` replaces those jumpers with `fdc rtc` and `/c1p_floppy.cfg`.

### HexDOS RTC Interrupt Test Example (`RTCTEST.BAS`)

**Why HexDOS uses `CA2` and `/NMI`:** During boot, HexDOS writes `$0C` (`0000_1100b`) to `$C001` (`CRA`), which selects Port A (bit 2 = `1`), configures **`CA2`** as a falling-edge interrupt input (bits 5:4 = `00`), enables `IRQA2` → `/IRQA` (bit 3 = `1`), and leaves `CA1` (`IRQA1`) disabled (bit 0 = `0`). HexDOS expects the 1-second tick on **`CA2`** routed through `/IRQA` to the 6502's **`/NMI`** input (`fdc rtc ca2 1s` and `fdc rtc irqa nmi`).

The standalone BASIC test program is included in [docs/examples/RTCTEST.BAS](examples/RTCTEST.BAS).

1. **Configure the RTC on the serial console** to generate 1-second NMI interrupts on `CA2` (run `fdc save` afterwards if you want to persist this in `/c1p_floppy.cfg`):

   ```text
   fdc rtc off
   fdc rtc clock real
   fdc rtc ca2 1s
   fdc rtc irqa nmi
   ```

2. **Boot HexDOS** (`D` at `D/C/W/M?`, press `RETURN` at `MEMORY SIZE?` and `TERMINAL WIDTH?`), and run `RTCTEST` (source in [docs/examples/RTCTEST.BAS](examples/RTCTEST.BAS)):

   ```basic
   0 IF F THEN POKE 236,1:GOTO 10
   5 GOTO 100
   10 REM --- HEXDOS RTC INTERRUPT HANDLER (CALLED VIA GOSUB 0) ---
   11 REM HEXDOS EXECUTES GOSUB 0 BEFORE A LINE WHEN PEEK(236)=0
   12 REM AND PEEK(239)=0. LINE 0 CHECKS F SO RUN JUMPS TO 100,
   13 REM WHILE AN INTERRUPT SETS 236=1 TO PREVENT RE-ENTRY.
   20 N=N+1
   25 REM READ 3-BYTE RTC (SECONDS SINCE BOOT, $E8-$EA):
   26 REM USR(-4)=LSB, USR(-3)=MID, USR(-2)=MSB
   30 T=USR(-4)+256*USR(-3)+65536*USR(-2)
   40 PRINT "INT";N;"T=";T;"C=";C
   50 C=0
   55 REM RE-ARM FOR NEXT 1S NMI: POKE 239 THEN 238 WITH 255 ($FFFF
   56 REM = TWO'S COMPLEMENT OF 1), THEN ENABLE WITH POKE 236,0
   60 IF N<10 THEN POKE 239,255:POKE 238,255:POKE 236,0
   70 RETURN
   100 REM --- MAIN PROGRAM ---
   101 REM LOC 236 ($EC): 0=ENABLE GOSUB 0, NONZERO=DISABLE
   102 REM LOC 238 ($EE): COUNTDOWN LOW BYTE (INC ON EACH NMI)
   103 REM LOC 239 ($EF): COUNTDOWN HIGH BYTE (OVERFLOW TO 0)
   110 F=1:N=0:C=0
   120 PRINT "RTC INTERRUPT TEST"
   130 PRINT "WAITING FOR 10 TICKS..."
   140 POKE 239,255:POKE 238,255:POKE 236,0
   150 C=C+1
   160 IF N<10 THEN 150
   170 POKE 236,1
   180 PRINT "DONE!"
   190 END
   ```

3. **Expected HexDOS session output** (`T` is HexDOS's 3-byte uptime in seconds from `$E8–$EA`, incrementing by 1 each second; `C` is the main-loop iteration count between interrupts):

   ```text
   OK
   LIST

    2 HEXASM
    9 RTCTEST
    10 *
   OK
   RUN "RTCTEST"
   RTC INTERRUPT TEST
   WAITING FOR 10 TICKS...
   INT 1 T= 20 C= 137
   INT 2 T= 21 C= 188
   INT 3 T= 22 C= 187
   INT 4 T= 23 C= 188
   INT 5 T= 24 C= 188
   INT 6 T= 25 C= 188
   INT 7 T= 26 C= 188
   INT 8 T= 27 C= 188
   INT 9 T= 28 C= 187
   INT 10 T= 29 C= 188
   DONE!
   OK
   ```
