# Board Initialization Guide (Linux)

This guide walks through initializing a freshly produced and SMD-assembled `c1p_floppy` PCB from a **Linux** host: soldering the remaining through-hole parts, checking power rails, programming the FT4232H EEPROM (`U8`), and flashing the combined FPGA + firmware release image using the **Efinity Standalone Programmer Full Release**.

For a detailed oscilloscope-level bring-up checklist (power sequencing, 12 MHz clock verification, safe-state measurements), see [docs/bringup/BRINGUP_TEST_PLAN.md](bringup/BRINGUP_TEST_PLAN.md).

---

## What You Need

- Assembled `c1p_floppy` PCB + hand-soldered through-hole parts (see `pcb/hand_soldered_parts.py`)
- Current-limited 5 V bench power supply (for `J4`) and a multimeter
- Micro-USB data cable (connected to `J2`)
- A Linux PC with:
  - `ftdi_eeprom` (e.g. `sudo apt install ftdi-eeprom`)
  - **Efinix Standalone Programmer Full Release** (available from the Efinix Support Center; full Efinity IDE is **not** required just to flash a release image)
  - A serial terminal such as `picocom`, `minicom`, or `screen`
- A pre-built combined release image from `release/` (for example `release/c1p_floppy_v1.0.hex`)

---

## 1. Visual Inspection & Hand-Soldering

Before applying power:

1. **Inspect critical SMD parts under magnification:**
   - Check fine-pitch solder joints on `U1` (T20Q100F3C4), `U7` (FT4232H), and `U6`/`U11` (TSSOP-48).
   - Verify `U10` (`SiT1602`, leadless oscillator) orientation: pin 1 (`OE`) is at the top-right corner of the L-shaped silkscreen mark and pin 3 (`OUT`) is bottom-left toward `R36` *(a 180° rotation shorts `VCCIO` to `GND`)*.
   - Verify markings on `U6`/`U11` (Nexperia `74ALVC164245DGG-QJ`) and `U9` (open-drain `TPS37042A3OF`).
2. **Hand-solder bench headers first:**
   - Solder `J4` (2-pin bench power header), `J5` (1×5 debug header), and `TP1`–`TP9` (Keystone 5002 test loops).
   - **Wait to solder `J1`** (the 40-pin wire-wrap socket) until after Steps 2–5 pass (dry-fit it first to verify hole clearance). Leaving `J1` off during bring-up lets the board sit flat on the bench.
3. **Cold short check (unpowered, no USB):**
   - Measure resistance from `GND` (`TP1`/`TP2`) to `J4.1` (`VIN_BENCH`), `TP4` (`+5V`), `TP3` (`VIN`), `TP5` (`VCCIO`), and `J2.1` (`VBUS`). Stop if any rail reads < 10 Ω.
   - > [!CAUTION]
     > **Never probe `TP6` (`VCC`, 1.2 V core) with DMM diode mode (red on `TP6`)!** Most multimeters output 2.5–3.5 V in diode mode, exceeding the T20's +1.42 V absolute maximum rating. To check `TP6` safely, either use reverse-polarity diode mode (**black on `TP6`**, red on `GND` → expect ~0.15–0.25 V across `D1`), or apply 0.5 V / 20 mA from a bench PSU.

---

## 2. Bench Power-Up

> [!WARNING]
> `J4` has **no on-board fuse** (`F1` only protects `J1` pin 11). Always use a current-limited bench power supply on `J4`.

1. Connect **5.0 V** to `J4` (`J4.1` = `+`, `J4.2` = `GND`) with the current limit set to **150 mA**.
2. Verify idle current is **< 80 mA** (unconfigured FPGA, FT4232H held in reset because USB is unplugged) and check that no IC gets warm.
3. Measure the DC rails against `TP1`/`TP2` (`GND`):
   - `TP3` (`VIN`): ~4.6–4.8 V
   - `TP4` (`+5V`): **0 V** (confirms `D7` prevents back-feeding `J1`)
   - `TP6` (`VCC`): **1.20 V ± 3%**
   - `TP5` (`VCCIO`): **3.30 V ± 3%**
   - `TP12` (`RESET`): ~3.3 V; pressing `SW1` (`CRST`) pulls it cleanly to 0 V without a current spike
   - `TP15` (`FT_RESET_N`): **0 V** (USB unplugged)
   - LEDs `D3`–`D6`: all **off**

---

## 3. Programming the FT4232H EEPROM (`U8`)

The on-board `93LC56BT` EEPROM (`U8`) configures the FT4232H (`U7`) as **self-powered** (`MaxPower = 0 mA`) and sets its USB product string to `"C1P 610 Floppy Emulator"` so Efinity Programmer recognizes the board profile automatically. All four channels remain in their default UART mode at power-up so Channel B's `CRESET_N` (`BDBUS5`) and `SS` (`BDBUS6`) stay high-impedance until Efinity Programmer switches Channel B to MPSSE.

1. Raise the `J4` bench PSU current limit to **500 mA** and plug a micro-USB cable into `J2`.
2. Verify that `TP15` (`FT_RESET_N`) rises to ~3.3 V and that Linux enumerates the FT4232H:
   ```bash
   lsusb -d 0403:6011
   ```
3. *(Optional)* If you are building more than one board, edit `serial=` in [fpga/c1p_floppy_ft4232h_eeprom.conf](../fpga/c1p_floppy_ft4232h_eeprom.conf) (e.g. `C1PF0001`, `C1PF0002`).
4. Read (sanity check) and flash the EEPROM from the repository root:
   ```bash
   sudo ftdi_eeprom --read-eeprom  fpga/c1p_floppy_ft4232h_eeprom.conf
   sudo ftdi_eeprom --flash-eeprom fpga/c1p_floppy_ft4232h_eeprom.conf
   ```
5. **Unplug and replug the USB cable**, then verify the programmed descriptors:
   ```bash
   lsusb -v -d 0403:6011 2>/dev/null | grep -E "iManufacturer|iProduct|iSerial|bmAttributes|MaxPower"
   ```
   Expected output:
   - `iProduct`: `C1P 610 Floppy Emulator`
   - `bmAttributes`: `0xc0` (Self Powered)
   - `MaxPower`: `0mA`

---

## 4. Programming the Internal SPI Flash

Flash the combined FPGA + firmware release image (`release/c1p_floppy_v1.0.hex`) into the Trion T20's internal SPI flash using the **Efinix Standalone Programmer Full Release**:

### 4.1 Install the Board Profile & USB Permissions

1. Locate your Efinity user directory (`$EFINITY_USER_DIR`, typically `~/.efinity/` or shown in the Programmer's preferences) and copy the board profile into its `pgm/boards/` directory:
   ```bash
   mkdir -p "${EFINITY_USER_DIR:-$HOME/.efinity}/pgm/boards"
   cp fpga/c1p_floppy_ft4232h.json "${EFINITY_USER_DIR:-$HOME/.efinity}/pgm/boards/"
   ```
2. Make sure your Linux user has permission to access FTDI USB devices and serial ports:
   - Add your user to the `dialout` (and `plugdev` if used by your distribution) group: `sudo usermod -aG dialout "$USER"` (log out and back in).
   - Install the FTDI udev rules provided with the Efinity Standalone Programmer (usually under `<programmer-dir>/udev/`), then reload udev (`sudo udevadm control --reload-rules && sudo udevadm trigger`).

### 4.2 Flash `release/c1p_floppy_v1.0.hex`

1. Launch **Efinity Programmer** (from the Standalone Programmer Full Release).
2. Under **USB Target**, click Refresh and select **`C1P Floppy Board (FT4232H)`** (this uses FT4232H Channel B).
3. Configure the programming settings:
   - **Image File:** `release/c1p_floppy_v1.0.hex`
   - **Programming Mode:** `SPI Active using JTAG Bridge`
   - **JTAG Bridge Image:** `u00210A79_t20.bit` *(located in the Standalone Programmer's `pgm/bitstream/` directory; matches T20Q100F3C4 Device ID `0x00210A79`)*
   - **Starting Flash Address:** `0x000000`
   - **Erase Before Programming:** **Enabled**
4. Click **Start Program** and wait for programming and verification to succeed.

---

## 5. Verifying Self-Boot & Serial Console

1. Press `SW1` (`CRST`) — yellow LED **`D3`** (`CDONE`) turns off while pressed and lights on release. Red LED **`D4`** (`NSTATUS`) must stay off.
2. Yellow LED **`D5`** (User LED1) should begin blinking (~1 Hz), confirming the Sapphire RISC-V bootloader loaded the application firmware from `0x180000` and started running.
3. Verify standalone boot by **unplugging USB** and power-cycling `J4`: `D3` lights and `D5` blinks without a host attached.
4. Reconnect USB and open a serial terminal (**115200 8N1**, no flow control) on **FT4232H Channel C** (`-if02-port0`):
   ```bash
   picocom -b 115200 /dev/serial/by-id/usb-STM_C1P_610_Floppy_Emulator_*-if02-port0
   ```
   Press `Enter` or type `?` to confirm the console responds with the command list.
5. *(Optional safe-state check before installing on the C1P)* With no C1P connected, measure `TP8` (`T_OE_N`) = **3.3 V** and `TP9` (`T_DD`) = **0 V**, confirming the data bus translator stays tri-stated when `PHI2` is idle.

---

## 6. Final Assembly & Next Steps

1. Disconnect power and USB, then solder **`J1`** (Preci-Dip `123-83-640-41-001101`).
2. Continue to **[docs/USER_GUIDE.md](USER_GUIDE.md)** for the required OSI 600 J1 pin 11 (+5 V) wire modification, microSD card setup, `/c1p_floppy.cfg`, and Challenger 1P operation.
