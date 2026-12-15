# `c1p_floppy` Board Bring-Up Test Protocol

Test log accompanying [BRINGUP_TEST_PLAN.md](BRINGUP_TEST_PLAN.md) for the `c1p_floppy` PCB (`pcb/c1p_floppy.kicad_pro`).

- **Board:** `c1p_floppy` (JLCPCB SMD-assembled + hand-soldered THT parts)
- **Started:** 2026-12-04
- **Test Equipment Notes:**
  - **DMM open-circuit test voltages (verified on oscilloscope before probing `VCC`):**
    - `200 Ω` range: **3.0 V**
    - `2000 Ω` range: **~1.8 V**
    - `2000 kΩ` range: **0.95 V**
    - Diode mode: **3.0 V** (red positive relative to COM)
  - Because the DMM's low-Ω ranges exceed the T20 core's `+1.42 V` absolute maximum, `TP6` (`VCC`) was tested using reverse-polarity diode mode rather than forward resistance mode.
  - **Bench PSU cabling note:** Dedicated `J4` bench cable pending matching banana plugs; initial Phase 2 power-up may use crocodile clips on `TP3` (`VIN`) + `TP2` (`GND`) (bypasses `D8`, verify polarity carefully) or via a DuPont wire on `J4.1` (keeps `D8` in circuit).

---

## Summary Status

| Phase | Description | Status | Date |
|---|---|---|---|
| Phase 0 | Visual Inspection & Hand-Soldered Parts | **PASS** | 2026-12-04 |
| Phase 1 | Cold Continuity & Short Checks (Unpowered) | **PASS** | 2026-12-04 |
| Phase 2 | First Power-Up, Sequencing & 12 MHz Clock | **PASS** | 2026-12-05 |
| Phase 3 | USB & FT4232H Bring-Up (`J2`, `U7`, `U8`, `U13`) | **PASS** | 2026-12-05 |
| Phase 4 | FPGA Configuration, Internal Flash & Status LEDs | **PASS** | 2026-12-05 |
| Phase 5 | Sapphire RISC-V Soft TAP, UART0 & microSD | **PASS** | 2026-12-06 |
| Phase 6 | C1P Bus Safety, Translators & `Q1`–`Q3` Bench Test | **PASS** | 2026-12-10 |
| Phase 7 | Final Pre-Connection & First Power-On in Challenger 1P | **PASS** | 2026-12-11 |

---

## Phase 0: Visual Inspection & Hand-Soldered Parts — **PASS** (2026-12-04)

- [x] Fine-pitch solder joints (`U1`, `U7`, `U6`, `U11`) inspected
- [x] `U10` (SiT1602) orientation confirmed
- [x] IC orientations (`U7`, `U13`, `U14`, `U1`, `U2`, `U3`, `U8`, `U12`, `U15`) confirmed
- [x] Critical part markings (`U6`/`U11` Nexperia `74ALVC164245DGG-QJ`, `U9` open-drain `TPS37042A3OF`) confirmed
- [x] Polarized parts (`D1`, `D2`, `D7`, `D8`, `D3`–`D6`, `Q1`–`Q4`, `Q6`, `Q7`) confirmed
- [x] Hand-soldered bench headers/test points installed (`J4`, `TP1`–`TP9`, and `J1` in Phase 6)

---

## Phase 1: Cold Continuity & Short Checks (Unpowered) — **PASS** (2026-12-04)

### 3.3 V / 5 V Rails to `GND` (`2000 Ω` range, COM on `GND`)

| Test Point / Pin | Net | Expected | Measured | Result |
|---|---|---|---|---|
| `J4.1` | `VIN_BENCH` | Rising → OL (> 10 Ω) | Brief ~1800 Ω spike → `1` (OL, > 2 kΩ) | **PASS** |
| `J1.11` | `VIN_C1P` | Rising → OL (> 10 Ω) | Brief spike → `1` (OL, > 2 kΩ) | **PASS** |
| `TP4` | `+5V` | Rising → OL (> 10 Ω) | Brief spike → `1` (OL, > 2 kΩ) | **PASS** |
| `TP3` | `VIN` | Rising → OL (> 10 Ω) | Brief spike → `1` (OL, > 2 kΩ) | **PASS** |
| `TP5` | `VCCIO` | Rising → OL (> 10 Ω) | Brief spike → `1` (OL, > 2 kΩ) | **PASS** |
| `J2.1` | `VBUS` | Rising → OL (> 10 Ω) | Brief spike → `1` (OL, > 2 kΩ) | **PASS** |

*Note: Brief finite resistance readings followed by `1` (over-range) confirm normal bulk decoupling capacitor charging with no shorts.*

### `VCC` (1.2 V Core) Short Check

| Test | Method | Expected | Measured | Result |
|---|---|---|---|---|
| `TP6` (`VCC`) to `TP1` (`GND`) | Reverse-polarity diode mode (**red on `TP1`/`GND`, black on `TP6`**) | ~150–250 mV (`D1` `SS24FL` forward drop via `L1`) | **173 mV** (`173`) | **PASS** |

### Fuse & OR-ing Diodes

| Component | Measurement | Expected | Measured | Result |
|---|---|---|---|---|
| `F1` | `J1.11` to `TP4` (`+5V`), `200 Ω` range | ~0–1 Ω (+ probe resistance) | **1.2 Ω** | **PASS** |
| `D7` (forward) | Diode mode: red on `TP4` (`+5V`), black on `TP3` (`VIN`) | ~150–350 mV | **187 mV** (`187`) | **PASS** |
| `D7` (reverse) | Diode mode: red on `TP3` (`VIN`), black on `TP4` (`+5V`) | `1` (OL) | **`1`** (OL) | **PASS** |
| `D8` (forward) | Diode mode: red on `J4.1` (`VIN_BENCH`), black on `TP3` (`VIN`) | ~150–350 mV | **184 mV** (`184`) | **PASS** |
| `D8` (reverse) | Diode mode: red on `TP3` (`VIN`), black on `J4.1` (`VIN_BENCH`) | `1` (OL) | **`1`** (OL) | **PASS** |

### Pushbuttons

| Component | Status | Notes |
|---|---|---|
| `SW1` (`CRST`) | Deferred to Phase 2 | Skipped unpowered `200 Ω` check to avoid back-feeding unpowered `VCCIO` with DMM's 3 V test voltage; will verify on `TP12` (`RESET`) under power in Phase 2. |
| `SW2` (`USER`) | Pending | To be verified in Phase 2 / firmware bring-up. |

---

## Phase 2: First Power-Up, Sequencing & Clock — **PASS** (2026-12-04 / 2026-12-05)

- **Power feed used:** `J4` (`VIN_BENCH`, 5.0 V, confirmed by 4.67 V at `TP3` = 5.0 V − 0.33 V `D8` drop)
- **Idle current (unconfigured FPGA, no USB):** **34 mA** (`0.034 A`) *(expected < 80 mA)* — **PASS**

| Test Point | Net | Expected | Measured | Result |
|---|---|---|---|---|
| `TP3` | `VIN` | ~4.6–4.8 V (`J4`) | **4.67 V** | **PASS** |
| `TP4` | `+5V` | 0 V (unloaded: minor `D7` Schottky leakage expected) | **1.27 V** | **PASS*** |
| `TP6` | `VCC` | 1.20 V ± 3% (1.16–1.24 V) | **1.20 V** | **PASS** |
| `TP5` | `VCCIO` | 3.30 V ± 3% (3.20–3.40 V) | **3.32 V** | **PASS** |
| `TP14` | `VCCIO_EN` | High (~`VIN`) | **4.25 V** | **PASS** |
| `TP12` | `RESET` | ~3.3 V unpressed / ~0 V pressing `SW1` | **3.30 V** → **0 V** (on `SW1` press) | **PASS** |
| `TP15` | `FT_RESET_N` | Low (< 0.8 V `V_IL`, no USB) | **0.51 V** | **PASS*** |
| `D3`–`D6` | LEDs | `D3`, `D5`, `D6` off; `D4` (red) on with blank internal flash | **`D4` (red) ON**, others off | **PASS*** |

*\*Notes on Phase 2 DC readings:*
- **`D4` (red `NSTATUS` LED) ON:** Expected on a factory-blank T20 — the FPGA boots in Active SPI x1 mode, reads empty internal flash (`0xFF`), and asserts `NSTATUS` low. Confirms the T20 core, I/O, reset, and config engine are alive. Will clear once a bitstream is programmed in Phase 4.
- **`TP4` (`+5V`) = 1.27 V:** Normal reverse leakage of the `SS24FL` Schottky diode (`D7`) into a completely unloaded `+5V` rail (only decoupling caps + `U6`/`U11` `VCCB` in `Ioff` + 10 MΩ DMM).
- **`TP15` (`FT_RESET_N`) = 0.51 V:** Exact voltage divider between the FT4232H's internal pull-up (~60 kΩ to 3.3 V) and `R46` (1 kΩ) + `R45` (10 kΩ) = 11 kΩ to `GND`. Well below FT4232H's `V_IL(max)` of 0.8 V, holding `U7` cleanly in reset.

- **Power sequencing (`TP6` vs `TP5` on scope):** **2.72 ms** (`VCC` settled → `VCCIO` rise; expected 1.4–3.4 ms). Both `VCC` (1.20 V in ~0.5 ms) and `VCCIO` (3.3 V) rise smoothly and monotonically with zero steps or overshoot, well inside the T20's 10 ms max window. — **PASS**

  ![Phase 2 Power Sequencing: CH1/TP6 (VCC, yellow) vs CH2/TP5 (VCCIO, violet)](phase2_power_sequencing.png)

- **12 MHz clock (`TP16` `T_CLK12M` on scope):** **12.0001 MHz** (`ΔX = 83.2 ns`), **~3.3 V** square wave (`10X` probe, 20 ns/div, 2.00 V/div; minor edge ringing from standard probe ground clip). Confirms `U10` (SiT1602) orientation and solder joints. — **PASS**

  ![Phase 2 12 MHz Clock at TP16 (T_CLK12M)](phase2_clk12m_tp16.png)

---

## Phase 3: USB & FT4232H Bring-Up — **PASS** (2026-12-05)

- **Operating current (USB active, unconfigured FPGA):** **77 mA** (`0.077 A`, +43 mA for FT4232H HS USB)
- `TP15` (`FT_RESET_N`) with USB connected: **3.3 V** *(expected ~3.3 V)* — **PASS**
- Host enumeration (`0403:6011`, 4 channels): **PASS** — High-Speed USB (`xhci_hcd`), 4 channels attached to `ttyUSB0`–`ttyUSB3`
- `U8` (`93LC56BT`) EEPROM programmed via `ftdi_eeprom` ([fpga/c1p_floppy_ft4232h_eeprom.conf](../../fpga/c1p_floppy_ft4232h_eeprom.conf), 238/256 bytes) & persisted after USB replug: **PASS**
  - `iManufacturer`: `STM`
  - `iProduct`: `C1P 610 Floppy Emulator`
  - `iSerial`: `C1PF0001`
  - `bmAttributes`: `0xc0` (Self Powered, no remote wakeup), `MaxPower`: `0mA`

---

## Phase 4: FPGA Configuration, Internal Flash & Status LEDs — **PASS** (2026-12-05)

- **Volatile JTAG (`fpga/outflow/c1p_floppy.bit`, checksum `53B8A931`):** **PASS**
  - Target: `(local) C1P 610 Floppy Emulator` (`ftdi://0x0403:0x6011:C1PF0001/2`, 6.0 MHz JTAG), Device ID **`0x00210A79`**, `Device is in user mode!`
  - `TP10` (`CDONE`): **3.3 V** *(full `VCCIO`)*, yellow **`D3` ON**, red **`D4` OFF**
  - Safe-state check: `TP8` (`T_OE_N`) = **3.3 V**, `TP9` (`T_DD`) = **0 V**
  - Operating current (5.0 V, configured FPGA + USB active): **88 mA** (`0.088 A`, +11 mA over unconfigured)

  ![Phase 4 Efinity Software Programmer JTAG Success](phase4_jtag_programming.png)

- **Internal SPI flash programming (`0x0`, `c1p_floppy.hex`, 662 KiB via `SPI Active using JTAG Bridge` + `u00210A79_t20.bit`):** **PASS**
  - Detected internal flash: `Puya P25Q 2 MiB (JEDEC ID: 0x856015)` at 6.0 MHz
  - Erase (0 s) → Write 662 KiB (9 s) → Read/Verify (1 s): **`Flash verify successful`**
  - *Fix applied during bring-up:* Added `"desc": "C1P 610 Floppy Emulator"` to [fpga/c1p_floppy_ft4232h.json](../../fpga/c1p_floppy_ft4232h.json) so Efinity Programmer selects `C1P Floppy Board (FT4232H)` (`BDBUS5 = CRESET_N`, `BDBUS6 = SS_N`) instead of the Generic FT4232H profile.
- `SW1` (`CRST`) reboot + standalone power-cycle (USB unplugged): **PASS** (`D3` turns off during `SW1` press and lights on release; FPGA self-boots cleanly from internal flash on power-cycle with USB disconnected, `D3` on, `D4` off)

---

## Phase 5: Sapphire RISC-V Soft TAP, UART0 & microSD — **PASS** (2026-12-05 / 2026-12-06)

- **OpenOCD Soft TAP (`fpga_spinal.bridge`) + ELF load:** **PASS**
  - Channel A (`if00` / `ttyUSB0`) via `c1p_floppy_ft4232h.cfg` (`ADBUS5` low enables `U15` TDO buffer): detected `fpga_spinal.bridge` (`0x10002fff`), examined `fpga_spinal.cpu0` (`XLEN=32`, `misa=0x40001105` = RV32IMAC), loaded `build/debug/c1p_floppy.elf` (and `build/release/c1p_floppy.elf`) into on-chip RAM, and hit breakpoint at `main()` (`0xf900031e`).
- **UART0 (`115200 8N1`, Channel C `if02-port0` / `ttyUSB2`), `D5` blink, `?` help:** **PASS**
  - Startup banner printed cleanly, `D5` (LED1) blinking at 1 Hz, `D6` (LED2) off with no card, `?` immediately reprints help line.
- **microSD (`J3`, `U14`):** **PASS** *(verified with registered `SPI1` IOs)*
  - *Root cause & gateware fix during bring-up:* Initial `CMD0` failed with `SD: no response to CMD0` even though scope traces on `R12`–`R15` showed clean 0–3.3 V `CS`, `SCLK` (397 kHz), `DI` (`0x40 00 00 00 00 95`), and `D0` (`0x01`). GDB showed `r1 = 0xFE, 0x03` (`0x01` shifted left by 1 bit) because Sapphire's `SpiXdrMasterCtrl` hardcodes `fsm_lateSampling = 1` with a 2-`peri_clk`-cycle read pipeline expecting registered SPI IOs. Fixed by registering `SPI_FLASH0` (`spi_flash`) and `t_sd_sclk`/`t_sd_di`/`t_sd_cs`/`t_sd_d0` on `peri_clk` in [fpga/c1p_floppy.peri.xml](../../fpga/c1p_floppy.peri.xml) (matching `T120F324_devkit/soc.peri.xml`; timing met: `sys_clk` 83.3 MHz, `peri_clk` 73.0 MHz).
  - **FAT32 SDHC card #1 (`15240 MB`, 8192 B cluster):** Mounted at **5000 kHz**, full LFN root directory listing (25 files, 2 dirs), **`D6` ON**.
  - **Hot-swap to FAT32 SDHC card #2 (`7680 MB`, 4096 B cluster):** Removal printed `"No card"` and turned **`D6` OFF**; insertion printed `"Card inserted"`, mounted at **5000 kHz** (25 files, 2 dirs), and turned **`D6` ON**.
  - **Optional FAT16 / exFAT / extender cable:** Deferred (not required for C1P bus bring-up).
- **Standalone flash boot (`0x0` bitstream + `0x180000` release `.bin`):** **PASS**
  - Converted `build/release/c1p_floppy.bin` (12,170 B) to Efinix raw `.hex` via Efinity Programmer's *Combine Multiple Image Files* (`Generic Image Combination`) and programmed to **`0x180000`** (`SPI Active using JTAG Bridge`, `Erase Before Programming`). Verified all 12,170 bytes copied into `0xF9000000` over registered `SPI0` via OpenOCD `verify_image`.
  - *Root cause & bootloader fix during bring-up:* Initial flash boot looped `card_changed(true)` because `fpga/firmware/bootloader/makefile` defined `CFLAGS+=-DSMP`, causing `bspMain()` to call `smp_unlock` at `0xF9000038` *after* `spiFlash_f2m()` had overwritten `0xF9000000` with `c1p_floppy.bin` (skipping `_start`'s `gp`/`sp` setup and running on the bootloader's 1 KB stack). Removed `-DSMP`, rebuilt `bootloader.hex`, regenerated `EfxSapphireSoc.v_toplevel_system_ramA_logic_ram_symbol{0..3}.bin`, and re-flashed `0x0`.
  - Confirmed standalone boot on `SW1` (`CRST`) and `J4` power-cycle without OpenOCD: `D3` on, `D4` off, `D5` blinking at 1 Hz, UART0 banner + single SD mount (`D6` solidly on), clean hot-swap.

---

## Phase 6: C1P Bus Safety, Translators & `Q1`–`Q3` Bench Test — **PASS** (2026-12-10)

- **`J1.11` (`VIN_C1P`) power path (`F1`, `D7`, `D8`):** **PASS**
  - Powered via `J1.11` (`VIN_C1P`) / `J1.8` (`GND`) at 4.99 V, **106 mA** (`0.106 A`), `J4` disconnected; board boots identically.
  - Across `F1` (`J1.11` → `TP4`): **0.02 V** (~0.19 Ω at 106 mA, within `JK-nSMD075/6V` spec).
  - After shortening the temporary bench wires to `J1.11`/`J1.8`: **`J1.11` = 4.78 V** (`TP4` ≈ 4.76 V; earlier longer clip leads read `TP4` = 4.67 V, `TP3` = 4.36 V, confirming `D7` drop ≈ 0.31 V).
  - `J4.1` (`VIN_BENCH`): **1.51 V** unloaded (normal `D8` `SS24FL` Schottky reverse leakage into 10 MΩ DMM) → **0 V** across a 10 kΩ load (`J4.1`–`J4.2`), confirming `D8` blocks reverse feed.
- **High-Z idle check (`C1P_IRQ_N`, `C1P_NMI_N`, `C1P_DD_N`, `C1P_D0`–`D7`):** **PASS**
  - `TP8` (`T_OE_N`) = **3.32 V**, `TP9` (`T_DD`) = **0 V**.
  - All 11 pins (`J1.1`–`J1.7`, `J1.33`–`J1.36`) cleanly follow a 10 kΩ pull-up to `+5V` (`TP4`) and 10 kΩ pull-down to `GND` (`TP1`).
- **`c1p_bus_monitor` (`0xF8100000`) input verification (`A0`–`A15`, `RW`, `PHI2`):** **PASS**
  - Baseline `LIVE` (`0xF8100000`) = `0x00000000` (CPU halted at `main()` via OpenOCD/GDB).
  - Probing all 18 pins (`J1.12`–`J1.27`, `J1.31`, `J1.32`) with +5 V through 1 kΩ produced the exact expected single bit in `LIVE` for every pin (zero swaps, opens, or bridges).
- **`T_OE_N`, `T_DD`, `Q1` (`C1P_DD_N`) under OSI 600 termination load (`200 Ω` to `TP4` / `400 Ω` to `GND`):** **PASS**
  - Stimulus: 1.00 MHz (`1.00 µs` period) 0–5 V square wave on `J1.31` (`C1P_PHI2`), `10X` probes on `CH1` (`TP7` `T_PHI2`), `CH2` (`TP8` `T_OE_N`), `CH3` (`TP9` `T_DD`), `CH4` (`J1.3` `C1P_DD_N`).
  - **Active read (`RW = +5V`, `$2000` with `A15=0, A14=0, A13=1`):** `TP8` (`T_OE_N`) solidly **0 V**; `TP9` (`T_DD`) pulses cleanly 0–3.3 V in phase with `TP7` (`T_PHI2`, ~10–15 ns delay, zero glitches); `J1.3` (`C1P_DD_N`) pulls cleanly to **< 0.2 V** when `T_DD` is high (sinking the full ~23 mA termination load via `Q1`, well below 0.4 V / 8T28 0.85 V) and sits at **~3.1 V** when `T_DD` is low.
  - **Negative cases (all verified with 1 MHz `PHI2` running and `T_OE_N` low):** `TP9` (`T_DD`) stays completely flat at **0 V** and `J1.3` (`C1P_DD_N`) stays flat at **~3.1 V** with zero glitches for:
    - `RW = GND` (write)
    - `$0000` (`A15 = A14 = A13 = GND`)
    - `$C000` (`A15 = A14 = +5V`, `A13 = GND`)
  - **`T_OE_N` safe-state timing (`CH2` single trigger, `5 µs/div`):**
    - **Turn-on:** `TP8` (`T_OE_N`) drops cleanly from 3.3 V to 0 V right after **16 `PHI2` falling edges** (~16 µs at 1 MHz), with `T_DD` / `C1P_DD_N` quiet beforehand and starting on the very next `PHI2` rising edge.
    - **Turn-off:** `TP8` (`T_OE_N`) returns cleanly to 3.3 V **10.0 µs** (2.00 div at `5 µs/div`) after the last `PHI2` falling edge.

  ![Phase 6 Continuous Read at $2000 (1 MHz PHI2)](phase6_dd_read_2000.jpg)

  ![Phase 6 T_OE_N Turn-On After 16 PHI2 Falling Edges](phase6_oe_n_turn_on.jpg)

  ![Phase 6 T_OE_N Turn-Off 10 us After PHI2 Stops](phase6_oe_n_turn_off.jpg)

---

## Phase 7: Final Pre-Connection & First Power-On in Challenger 1P — **PASS** (2026-12-11)

- **OSI 600 pin-11 5 V mod check (board uninstalled):** **4.88 V** (`J1.11` vs. `GND`) — **PASS**
- **Mechanical fit & clearance:** Mounted onto OSI 600 board cleanly — **PASS**
- **First power-on & RAM `$2000–$9FFF` check:** **PASS**
  - Challenger 1P booted cleanly to the `D/C/W/M` prompt.
  - Entered `C` (Cold start) and `ENTER` twice (`MEMORY SIZE?` / `TERMINAL WIDTH?`): BASIC reported **`40191 BYTES FREE`** (`$A000` = 40960 − 769 = **40191**, exact to the byte for 8 KB onboard `$0000–$1FFF` + 32 KB FPGA expansion RAM `$2000–$9FFF`).
- **In-system `+5V` under load (`TP4` vs. `J1.40`/`GND`):** **4.87 V** *(only 0.01 V drop from unloaded 4.88 V across pin-11 wire + `J1` + `F1`; spec ≥ 4.75 V)* — **PASS**
- **Thermal check (`F1`, `J1` socket, pin-11 wire):** Stayed cool under extended operation — **PASS**
- **In-system `VCC`/`VCCIO` sequencing (`TP6`/`TP5`) on the 600's 5 V rail:** Clean startup and rail sequencing — **PASS**
- **Extended RAM test (`$2000–$9FFF`) & `c1p_bus_monitor` (`COUNT`, `LAST`):** Verified cleanly — **PASS**
