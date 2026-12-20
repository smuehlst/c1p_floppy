# `c1p_floppy` Board Bring-Up & Pre-C1P Test Plan

Step-by-step verification checklist for the `c1p_floppy` PCB (`pcb/c1p_floppy.kicad_pro`) before connecting it to the Ohio Scientific Challenger 1P (OSI 600).

---

## Test Point & LED Quick Reference

| Test Point | Net | Test Point | Net | LED | Function |
|---|---|---|---|---|---|
| `TP1`, `TP2` | `GND` | `TP9` | `T_DD` | `D3` (yellow) | `CDONE` (on when configured) |
| `TP3` | `VIN` | `TP10` | `CDONE` | `D4` (red) | `NSTATUS` (on on config error) |
| `TP4` | `+5V` | `TP11` | `NSTATUS` | `D5` (yellow) | User LED1 (blinks in bring-up FW) |
| `TP5` | `VCCIO` (3.3 V) | `TP12` | `RESET` (`CRESET_N`) | `D6` (yellow) | User LED2 (SD mounted) |
| `TP6` | `VCC` (1.2 V) | `TP13` | `SS_N` | | |
| `TP7` | `T_PHI2` | `TP14` | `VCCIO_EN` | | |
| `TP8` | `T_OE_N` | `TP15` | `FT_RESET_N` | | |
| | | `TP16` | `T_CLK12M` | | |

---

## Phase 0: Visual Inspection & Hand-Soldered Parts (Unpowered)

- [ ] **Fine-pitch solder joints:** Inspect `U1` (T20Q100F3C4), `U7` (FT4232H), and `U6`/`U11` (TSSOP-48) under magnification for bridges, opens, or tombstoned passives.
- [ ] **`U10` (SiT1602, leadless PQFN):** Confirm pin 1 (`OE`) is at the top-right corner of the L-shaped silkscreen mark and pin 3 (`OUT`) is bottom-left toward `R36` *(a 180° error shorts `VCCIO` to `GND`)*.
- [ ] **IC orientations:** Confirm pin-1 dot on `U7` (bottom-left), `U13`, `U14`, `U1`, `U2`, `U3`, `U8`, `U12`, `U15`.
- [ ] **Critical part markings:**
  - `U6`, `U11`: Nexperia `74ALVC164245DGG-QJ` (required for `Ioff` power-off isolation, not TI).
  - `U9`: open-drain `TPS37042A3OF` (not push-pull, which `SW1` would short to `GND`).
- [ ] **Polarized parts:** Check `D1`, `D2`, `D7`, `D8`, LEDs `D3`–`D6` (`D3`, `D5`, `D6` are rotated 180° on the board), and MOSFETs `Q1`–`Q4`, `Q6`, `Q7` (all `NX3008NBK`).
- [ ] **Hand-solder bench headers first:** Solder `J4` (2-pin bench supply), `J5` (1×5 debug header), and `TP1`–`TP9` (Keystone 5002 loops). Hold off on soldering `J1` until Phase 6 (dry-fit `J1` in the PCB holes first to verify fit) so the board sits flat on the bench during Phases 1–5.

---

## Phase 1: Cold Continuity & Short Checks (Unpowered)

Use a multimeter with **no power and no USB connected**:

> **Warning (`VCC` / `TP6`):** The T20 core supply absolute maximum rating is **−0.5 V to +1.42 V** (`T20_Trion_DS_v6.0.pdf`, Table 68). **Never use diode mode with red on `TP6` (`VCC`)** (DMM diode mode typically outputs 2.5–3.5 V), and only use resistance (`Ω`) mode on `TP6` if your DMM's open-circuit test voltage on that range is **≤ 1.2 V**.

- [ ] **3.3 V / 5 V rails to `GND` (`TP1`/`TP2`):** In resistance mode, measure `VIN_BENCH` (`J4.1`), `VIN_C1P` (`J1.11`), `+5V` (`TP4`), `VIN` (`TP3`), `VCCIO` (`TP5`), and `VBUS` (`J2.1`).
  - Expect high resistance (rising as capacitors charge). **Stop if any rail reads < 10 Ω** (if `VCCIO` is shorted, re-check `U10` orientation first).
- [ ] **`VCC` (1.2 V core, `TP6`) short check — use one of these safe methods:**
  - *Resistance mode (only if DMM open-circuit voltage ≤ 1.2 V / low-voltage ohms mode):* expect tens to hundreds of ohms; stop if < 10 Ω.
  - *Reverse-polarity diode mode (always safe):* **black on `TP6` (`VCC`), red on `GND` (`TP1`/`TP2`)**. `D1` (`SS24FL` via `L1`) clamps `VCC` to ~−0.15 to −0.25 V (safe). Expect **~0.15–0.25 V**; a dead short reads **~0.00 V**.
  - *Bench PSU check (always safe):* apply **0.5 V** with a **20–50 mA** current limit across `TP6` / `TP1`; should draw < 1 mA (not hit current limit).
- [ ] **Fuse & OR-ing diodes:**
  - `F1`: ~0–1 Ω between `J1.11` and `TP4` (`+5V`).
  - `D7` (`TP4` → `TP3`) and `D8` (`J4.1` → `TP3`) in diode mode: ~0.2–0.35 V Schottky forward drop, open in reverse.
- [ ] **Pushbuttons:**
  - `SW1` (`CRST`): pulls `TP12` (`RESET`) to `GND` only while pressed.
  - `SW2` (`USER`): pulls `BTNUSR1` to `GND` only while pressed.

---

## Phase 2: First Power-Up, Sequencing & Clock (Bench PSU on `J4`, No USB)

> **Warning:** `J4` has no on-board fuse (`F1` only protects `J1.11`). Always use a current-limited bench power supply on `J4`.

- [ ] **Initial power-on:** Apply **5.0 V** to `J4` (`J4.1` = `+5V`, `J4.2` = `GND`) with current limit set to **150 mA**.
  - Expected idle current (unconfigured FPGA, FT4232H in reset): **< 80 mA**.
  - Check `U2`, `U3`, `U1`, `U7`, `U10` for any abnormal heating.
- [ ] **DC rail measurements** (referenced to `TP1`/`TP2`):
  - `TP3` (`VIN`): ~4.6–4.8 V (`5.0 V − V_f(D8)`)
  - `TP4` (`+5V`): **0 V** *(confirms `D7` blocks back-feeding toward the C1P)*
  - `TP6` (`VCC`): **1.20 V ± 3%**
  - `TP5` (`VCCIO`): **3.30 V ± 3%**
  - `TP14` (`VCCIO_EN`): high (~3.3 V / `VIN`)
  - `TP12` (`RESET`): high (~3.3 V); press `SW1` (`CRST`) and confirm it pulls cleanly to ~0 V with **no current spike** *(confirms `U9` is open-drain)*
  - `TP15` (`FT_RESET_N`): **0 V** *(USB unplugged, FT4232H held in reset)*
  - LEDs `D3`–`D6`: all **off**
- [ ] **Power sequencing (oscilloscope):** Power-cycle `J4` and capture `TP6` (`VCC`) and `TP5` (`VCCIO`) together.
  - **Pass:** `VCC` rises first; `VCCIO` starts **1.4–3.4 ms** (nominal 2.4 ms via `U12` + `C50`) after `VCC` passes ~0.87 V, and stabilizes well within the T20's **10 ms** max window.
- [ ] **12 MHz clock (oscilloscope):** Probe `TP16` (`T_CLK12M`).
  - **Pass:** Clean 3.3 V **12.000 MHz** square wave *(confirms `U10` solder joints and orientation)*.

---

## Phase 3: USB & FT4232H Bring-Up (`J2`, `U7`, `U8`, `U13`)

- [ ] Raise `J4` current limit to **500 mA** and connect USB to `J2`.
- [ ] Verify `TP15` (`FT_RESET_N`) rises to ~3.3 V (`VBUS` sense via `R44`/`R45`).
- [ ] Confirm on the host (`lsusb` / `dmesg`) that FTDI **`0403:6011`** (FT4232H) enumerates cleanly with 4 channels.
- [ ] Program `U8` (`93LC56BT`) via `ftdi_eeprom` using [`fpga/c1p_floppy_ft4232h_eeprom.conf`](../../fpga/c1p_floppy_ft4232h_eeprom.conf) (sets **self-powered** mode, `MaxPower = 0 mA`, and `product="C1P 610 Floppy Emulator"` to match `fpga/c1p_floppy_ft4232h.json`; increment `serial` e.g. `C1PF0001` → `C1PF0002` for each additional board):
  ```bash
  sudo ftdi_eeprom --read-eeprom  fpga/c1p_floppy_ft4232h_eeprom.conf
  sudo ftdi_eeprom --flash-eeprom fpga/c1p_floppy_ft4232h_eeprom.conf
  ```
  Replug USB and verify the settings persist:
  ```bash
  lsusb -v -d 0403:6011 2>/dev/null | grep -E "iManufacturer|iProduct|iSerial|bmAttributes|MaxPower"
  ```
  *(Expect `iProduct` = `C1P 610 Floppy Emulator`, `bmAttributes` = `0xc0` Self Powered, `MaxPower` = `0mA`.)*

---

## Phase 4: FPGA Configuration, Internal Flash & Status LEDs (`U1`)

- [ ] Copy `fpga/c1p_floppy_ft4232h.json` to `$EFINITY_USER_DIR/pgm/boards/` and select **"C1P Floppy Board (FT4232H)"** in Efinity Programmer (FT4232H Channel B).
- [ ] **Volatile JTAG configuration:** Program `fpga/outflow/c1p_floppy.bit`.
  - `TP10` (`CDONE`) rises to full **`VCCIO` (~3.3 V)** (not ~2 V) and yellow **`D3`** lights.
  - `TP11` (`NSTATUS`) stays high and red **`D4`** stays off.
  - **Safe-state check:** `TP8` (`T_OE_N`) = **3.3 V (high)** and `TP9` (`T_DD`) = **0 V (low)** *(confirms `c1p_bus_if` stays tri-stated with no `PHI2` activity)*.
  - Record total 5 V operating current (expected ~0.3–0.45 A max).
- [ ] **Internal SPI flash boot:** Program `fpga/outflow/c1p_floppy.hex` to internal flash at **`0x000000`** in Efinity Programmer:
  - Programming Mode: **`SPI Active using JTAG Bridge`** (`Erase Before Programming` enabled)
  - JTAG Bridge Bitstream: **`u00210A79_t20.bit`** (matching T20Q100F3C4 Device ID `0x00210A79`, in Efinity's `pgm/bitstream/` directory)
  - Press `SW1` (`CRST`): `D3` turns off and lights again on release.
  - Power-cycle `J4` with USB disconnected: FPGA self-boots from internal flash (`D3` on, `D4` off).
- [ ] **Optional `NSTATUS` error LED test:** Flash a 1-byte-corrupted image once to verify red `D4` lights with `CDONE` low, then restore the valid bitstream.

---

## Phase 5: Sapphire RISC-V Soft TAP, UART0 & microSD

- [ ] Open a serial terminal (`115200 8N1`) on **FT4232H Channel C** (UART0).
- [ ] **Soft TAP debug (Channel A):** Launch `fpga/firmware/c1p_floppy/c1p_floppy_softTap.launch` (uses `fpga/firmware/c1p_floppy_ft4232h.cfg`, driving `ADBUS5` low to enable `U15`'s TDO buffer).
  - OpenOCD detects the `fpga_spinal` TAP, halts the core, and loads `build/debug/c1p_floppy.elf` into on-chip RAM.
- [ ] **Bring-up firmware checks:**
  - Startup banner prints on UART0; **`D5`** (LED1) blinks; `?` prints help.
  - **microSD (`J3`, `U14`):**
    - No card → `"No card"`, **`D6`** off.
    - Insert FAT32 SDHC card → `"Card inserted"`, card/volume info and root directory listing match PC, **`D6`** on; `l` remounts and lists again.
    - Remove card → `"No card"`, **`D6`** off.
    - Test a FAT16 card and an unformatted/exFAT card (expects clean `FR_NO_FILESYSTEM`).
    - If using a microSD extender cable, confirm card retention and stable reads at `SD_FAST_DIV = 4` (5 MHz).
- [ ] **Standalone flash boot:** Program `fpga/outflow/c1p_floppy_fw.hex` to internal flash at **`0x180000`** (next to the bitstream at `0x000000`) using **`SPI Active using JTAG Bridge`** with bridge bitstream **`u00210A79_t20.bit`** and `Erase Before Programming` enabled.
  - *(If rebuilding release firmware, regenerate `fpga/outflow/c1p_floppy_fw.hex` from `fpga/firmware/c1p_floppy/build/release/c1p_floppy.bin` via Efinity Programmer's **File → Combine Multiple Image Files** → `Generic Image Combination` at offset `0x0`.)*
  - Power-cycle without OpenOCD and confirm the bootloader starts the application automatically (`D3` on, `D4` off, `D5` blinking, UART0 banner).

---

## Phase 6: C1P Bus Safety, Translators (`U6`, `U11`) & `Q1`–`Q3` Bench Test

Solder `J1` (after dry-fitting) or probe directly at `J1` pads/pins:

- [ ] **`J1` power path (`VIN_C1P` → `F1` → `+5V` → `D7` → `VIN`):**
  - Disconnect `J4`. Apply **5.0 V (500 mA limit)** to **`J1.11` (`VIN_C1P`)** and **`J1.8` (`GND`)**.
  - Verify `TP4` (`+5V`) ≈ 5.0 V, `TP3` (`VIN`) ≈ 4.7 V, **`J4.1` (`VIN_BENCH`) = 0 V** *(confirms `D8` blocks reverse feed)*, and the board boots identically.
- [ ] **Idle / safe-state check on the 5 V bus (no `PHI2` clock):**
  - Confirm `TP8` (`T_OE_N`) = **3.3 V** and `TP9` (`T_DD`) = **0 V**.
  - Pull `J1.1` (`C1P_IRQ_N`), `J1.2` (`C1P_NMI_N`), `J1.3` (`C1P_DD_N`), and `C1P_D0`–`D7` (`J1.4`–`7`, `J1.33`–`36`) lightly to `+5V` (10 kΩ) and to `GND` (10 kΩ): all must remain **high-Z**.
- [ ] **Verify all input lines via `c1p_bus_monitor` (`0xF8100000`):**
  - Read `LIVE` (`0xF8100000`) via GDB while touching each input pin with 5 V through a **1 kΩ series resistor**:
    - `C1P_A0`–`A15` (`J1.14, 13, 12, 15..27`) → bits `[15:0]`
    - `C1P_RW` (`J1.32`) → bit `[24]`
    - `C1P_PHI2` (`J1.31`) → bit `[25]`
  - Confirms no pin-swap mismatches, opens, or bridges on `U6`/`U11` or `U1`.
- [ ] **Verify `T_OE_N`, `T_DD`, and `Q1` (`C1P_DD_N`) under the 600's real load:**
  - Add the OSI 600's exact DD termination on `J1.3` (`C1P_DD_N`): **220 Ω to `+5V` (`TP4`) and 390 Ω to `GND`**.
  - Feed a 5 V square wave (e.g., 500 kHz–1 MHz) into `J1.31` (`C1P_PHI2`), set `J1.32` (`C1P_RW`) = **5 V (Read)**, and apply an address in `$2000–$9FFF` (e.g., `J1.25` `C1P_A13` = 5 V, other address pins GND).
  - Scope `TP7` (`T_PHI2`), `TP8` (`T_OE_N`), `TP9` (`T_DD`), and `J1.3` (`C1P_DD_N`):
    - `TP8` (`T_OE_N`) drops **low** after 16 `PHI2` falling edges and returns **high** ~10 µs after `PHI2` stops.
    - `TP9` (`T_DD`) goes **high** **only** while `PHI2 = 1`, `RW = 1`, and address ∈ `$2000–$9FFF` — **never** when `PHI2 = 0`, **never** when `RW = 0` (write), and **never** for `$0000` or `$C000`.
    - `J1.3` (`C1P_DD_N`) pulls down to **< 0.4 V** when `T_DD` is high *(8T28 needs < 0.85 V; confirms `Q1` sinks the ~23 mA load)* and sits at **~3.2 V** when `T_DD` is low.

---

## Phase 7: Final Pre-Connection & First Power-On in the Challenger 1P

- [ ] **Inspect the 600's pin-11 5 V mod:** Confirm the wire to `J1` pin 11 on the 600 is stranded ≥ AWG 24/26, short, strain-relieved, and soldered to a wide 5 V rail ([reference photo](../c1p_expansion_socket_5V_pin_11.jpg)). With the 600 powered on (board **not** installed), measure **+5.0 V** at socket pin 11 vs. pin 8/40 (`GND`).
- [ ] **Mechanical fit (600 powered off):** Seat the board into `J1` and verify clearance over the 600's socketed ICs (~5.1 mm under the board; verify trimmed `J5` tails clear the chip column) and keyboard/case clearance.
- [ ] **First power-on in the 600:**
  - Re-verify `VCC`/`VCCIO` sequencing (`TP6`/`TP5`) on the C1P's slower 5 V rail.
  - Measure `J1.11` (`VIN_C1P`) under load: must stay **≥ 4.75 V**, and `F1`, the `J1` socket, and the pin-11 wire must stay cool.
  - Read `c1p_bus_monitor` (`COUNT`, `LAST`) and verify RAM `$2000–$9FFF` from the 65V monitor and BASIC (`MEMORY SIZE?`).
