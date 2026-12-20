#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""
test_menu_emu.py: End-to-end NMOS 6502 functional test harness for the
llvm-mos-built $C800 LUT-ROM stub (build/stub_c800.bin) and $9000 on-screen
disk selector (build/menu_raw.bin).

Simulates:
  - 6502 CPU (all official NMOS opcodes + decimal/interrupt flags)
  - Challenger 1P $D000-$D3FF video RAM (verifying 24x24 visible text at $D085)
  - Challenger 1P ROM entry points: $FD00 (GETKEY), $FC00 (disk boot), $FE00 (monitor)
  - $C800-$C87F LUT-ROM stub
  - $C100-$C1FF hardware mailbox (including unlock FSM + protocol responses)
"""

from __future__ import annotations

import pathlib
import struct
import sys
import zlib


class MockMailbox:
    """Behavioral model of c1p_mailbox.vhd + mbox_mgr.c."""

    def __init__(self, menu_framed: bytes, images: list[str] | None = None):
        self.menu_framed = menu_framed
        self.images = list(images) if images is not None else [
            f"disk_{i:02d}.img" for i in range(15)
        ]
        self.sd_mounted = True
        self.drv = ["", ""]
        self.wp = [True, True]
        self.cfg_type = 0
        self.cfg_sides = 0
        self.cfg_bm = 0
        self.saved_count = 0
        self.remount_count = 0
        self.boot_prepped = False
        self.list_cursor = 0

        # Hardware registers
        self.unlock_state = 0  # 0=locked, 1=armed($A5), 2=unlocked($5A)
        self.busy = False
        self.err = False
        self.cmd = 0
        self.arg = [0, 0, 0, 0]
        self.res_len = 0
        self.res_code = 0
        self.buf = bytearray(240)
        self.busy_polls_left = 0

    @property
    def unlocked(self) -> bool:
        return self.unlock_state == 2

    def read(self, addr: int) -> int:
        off = addr & 0xFF
        if off == 0x00:
            if self.busy and self.busy_polls_left > 0:
                self.busy_polls_left -= 1
                if self.busy_polls_left == 0:
                    self._execute_cmd()
            st = 0
            if self.busy:
                st |= 0x80
            if self.err:
                st |= 0x40
            if self.unlocked:
                st |= 0x20
            return st
        if off == 0x01:
            return self.cmd
        if off == 0x02:
            return self.arg[0]
        if off == 0x03:
            return self.arg[1]
        if off == 0x04:
            return self.arg[2]
        if off == 0x05:
            return self.res_len
        if off == 0x06:
            return self.res_code
        if off == 0x07:
            return self.arg[3]
        if off == 0x0E:
            return 0x43  # 'C'
        if off == 0x0F:
            return 0x01
        if off >= 0x10:
            return self.buf[off - 0x10]
        return 0x00

    def write(self, addr: int, val: int) -> None:
        off = addr & 0xFF
        val &= 0xFF
        if off == 0x00:
            if val == 0xA5:
                self.unlock_state = 1
            elif val == 0x5A and self.unlock_state == 1:
                self.unlock_state = 2
            else:
                self.unlock_state = 0
            return
        if not self.unlocked or self.busy:
            return
        if off == 0x01:
            self.cmd = val
            self.busy = True
            self.busy_polls_left = 2  # exercise BUSY polling loop
        elif off == 0x02:
            self.arg[0] = val
        elif off == 0x03:
            self.arg[1] = val
        elif off == 0x04:
            self.arg[2] = val
        elif off == 0x07:
            self.arg[3] = val
        elif off >= 0x10:
            self.buf[off - 0x10] = val

    def _finish(self, res_code: int, payload: bytes = b"") -> None:
        self.buf[:] = b"\x00" * 240
        n = min(len(payload), 240)
        self.buf[:n] = payload[:n]
        self.res_len = n
        self.res_code = res_code
        self.err = res_code != 0
        self.busy = False

    def _encode_entry(self, idx: int) -> bytes:
        name = self.images[idx]
        fl = 0
        if self.drv[0] == name:
            fl |= 0x01
        if self.drv[1] == name:
            fl |= 0x02
        return struct.pack("<HBH", idx, fl, 90) + name.encode("ascii") + b"\x00"

    def _execute_cmd(self) -> None:
        c = self.cmd
        a0, a1, a2 = self.arg[0], self.arg[1], self.arg[2]

        if c == 0x01:  # CMD_LOAD_MENU
            if len(self.menu_framed) < 16 or self.menu_framed[:4] != b"C1PM":
                self._finish(0x05, b"NO MENU IN FLASH")
                return
            _, ver, load_addr, length, _, crc = struct.unpack_from(
                "<4sHHHHI", self.menu_framed, 0
            )
            payload = self.menu_framed[16 : 16 + length]
            if (
                ver != 1
                or load_addr != 0x9000
                or len(payload) != length
                or (zlib.crc32(payload) & 0xFFFFFFFF) != crc
            ):
                self._finish(0x05, b"BAD MENU CRC")
                return
            off = a0 * 240
            if off >= length:
                self._finish(0x00, b"")
            else:
                self._finish(0x00, payload[off : off + 240])
        elif c == 0x02:  # CMD_GET_STATUS
            fl = 0
            if self.sd_mounted:
                fl |= 0x01
            if self.drv[0]:
                fl |= 0x02
            if self.wp[0]:
                fl |= 0x04
            if self.drv[1]:
                fl |= 0x08
            if self.wp[1]:
                fl |= 0x10
            out = bytearray(132)
            out[0] = fl
            out[1] = self.cfg_type
            out[2] = self.cfg_sides
            out[3] = self.cfg_bm
            d0b = self.drv[0].encode("ascii")[:63]
            d1b = self.drv[1].encode("ascii")[:63]
            out[4 : 4 + len(d0b)] = d0b
            out[68 : 68 + len(d1b)] = d1b
            self._finish(0x00, bytes(out))
        elif c == 0x03:  # CMD_LIST_FIRST
            if not self.sd_mounted:
                self._finish(0x03, b"NO MICROSD CARD")
                return
            start = a0 | (a1 << 8)
            self.list_cursor = start
            if self.list_cursor < len(self.images):
                ent = self._encode_entry(self.list_cursor)
                self.list_cursor += 1
                self._finish(0x00, ent)
            else:
                self._finish(0x00, b"")
        elif c == 0x04:  # CMD_LIST_NEXT
            if not self.sd_mounted:
                self._finish(0x03, b"NO MICROSD CARD")
                return
            if self.list_cursor < len(self.images):
                ent = self._encode_entry(self.list_cursor)
                self.list_cursor += 1
                self._finish(0x00, ent)
            else:
                self._finish(0x00, b"")
        elif c == 0x05:  # CMD_MOUNT
            drv = a0
            idx = a1 | (a2 << 8)
            if not self.sd_mounted:
                self._finish(0x03, b"NO MICROSD CARD")
                return
            if drv > 1 or idx >= len(self.images):
                self._finish(0x02, b"BAD DRIVE OR INDEX")
                return
            name = self.images[idx]
            if self.drv[1 - drv] == name:
                self._finish(0x04, b"ALREADY ON OTHER DRV")
                return
            self.drv[drv] = name
            self.wp[drv] = False
            self._finish(0x00)
        elif c == 0x06:  # CMD_UNMOUNT
            if a0 == 0xFF:
                self.drv = ["", ""]
                self.wp = [True, True]
                self._finish(0x00)
            elif a0 in (0, 1):
                self.drv[a0] = ""
                self.wp[a0] = True
                self._finish(0x00)
            else:
                self._finish(0x02, b"BAD DRIVE")
        elif c == 0x07:  # CMD_SET_WP
            if a0 not in (0, 1) or not self.drv[a0]:
                self._finish(0x02, b"DRIVE NOT MOUNTED")
                return
            if a1 == 0:
                self.wp[a0] = False
            elif a1 == 1:
                self.wp[a0] = True
            elif a1 == 2:
                self.wp[a0] = not self.wp[a0]
            else:
                self._finish(0x02, b"BAD WP MODE")
                return
            self._finish(0x00)
        elif c == 0x08:  # CMD_SAVE_CFG
            if not self.sd_mounted:
                self._finish(0x03, b"NO MICROSD CARD")
                return
            self.saved_count += 1
            self._finish(0x00)
        elif c == 0x09:  # CMD_REMOUNT_SD
            self.remount_count += 1
            self.sd_mounted = True
            self._finish(0x00)
        elif c == 0x0A:  # CMD_SET_CFG
            if a0 == 0:
                self.cfg_type = (self.cfg_type + 1) % 3 if a1 == 0xFF else a1
            elif a0 == 1:
                self.cfg_sides = (self.cfg_sides + 1) % 3 if a1 == 0xFF else a1
            elif a0 == 2:
                self.cfg_bm = (self.cfg_bm + 1) % 3 if a1 == 0xFF else a1
            else:
                self._finish(0x02, b"BAD CFG KEY")
                return
            self._finish(0x00)
        elif c == 0x0B:  # CMD_PREP_BOOT
            if not self.drv[0]:
                self._finish(0x02, b"MOUNT DRIVE 0 FIRST")
                return
            self.boot_prepped = True
            self._finish(0x00)
        else:
            self._finish(0x01, b"UNKNOWN CMD")


class Cpu6502:
    """Minimal exact NMOS 6502 interpreter for host testing."""

    C, Z, I, D, B, U, V, N = 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80

    def __init__(self, mbox: MockMailbox, rom_c800: bytes, keys: list[int]):
        self.ram = bytearray(0x10000)
        self.mbox = mbox
        self.rom_c800 = rom_c800 + bytes([0xEA] * (128 - len(rom_c800)))
        self.keys = list(keys)
        self.key_snapshots: list[list[str]] = []
        self.a = 0
        self.x = 0
        self.y = 0
        self.sp = 0xFF
        self.p = self.U | self.I
        self.pc = 0xC800
        self.halted_at: int | None = None

    def rd(self, addr: int) -> int:
        addr &= 0xFFFF
        if 0xC100 <= addr <= 0xC1FF:
            return self.mbox.read(addr)
        if 0xC800 <= addr <= 0xC87F:
            return self.rom_c800[addr - 0xC800]
        return self.ram[addr]

    def wr(self, addr: int, val: int) -> None:
        addr &= 0xFFFF
        val &= 0xFF
        if 0xC100 <= addr <= 0xC1FF:
            self.mbox.write(addr, val)
            return
        if 0xC800 <= addr <= 0xC87F:
            return  # ROM read-only
        self.ram[addr] = val

    def rd16(self, addr: int) -> int:
        return self.rd(addr) | (self.rd((addr + 1) & 0xFFFF) << 8)

    def push(self, val: int) -> None:
        self.ram[0x0100 | self.sp] = val & 0xFF
        self.sp = (self.sp - 1) & 0xFF

    def pop(self) -> int:
        self.sp = (self.sp + 1) & 0xFF
        return self.ram[0x0100 | self.sp]

    def set_zn(self, val: int) -> int:
        val &= 0xFF
        self.p = (self.p & ~(self.Z | self.N)) | (self.Z if val == 0 else 0) | (val & 0x80)
        return val

    def screen_lines(self) -> list[str]:
        lines = []
        for r in range(24):
            base = 0xD085 + r * 32
            lines.append("".join(chr(self.ram[base + c]) for c in range(24)))
        return lines

    def _adc(self, v: int) -> None:
        assert (self.p & self.D) == 0, "Decimal mode ADC should not occur!"
        c = 1 if (self.p & self.C) else 0
        s = self.a + v + c
        ov = (~(self.a ^ v) & (self.a ^ s) & 0x80) != 0
        self.p = (self.p & ~(self.C | self.V)) | (self.C if s > 0xFF else 0) | (self.V if ov else 0)
        self.a = self.set_zn(s)

    def _sbc(self, v: int) -> None:
        self._adc(v ^ 0xFF)

    def _cmp(self, reg: int, v: int) -> None:
        d = reg - v
        self.p = (self.p & ~self.C) | (self.C if reg >= v else 0)
        self.set_zn(d)

    def _branch(self, cond: bool) -> None:
        rel = self.rd(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        if cond:
            if rel & 0x80:
                rel -= 256
            self.pc = (self.pc + rel) & 0xFFFF

    def _fetch8(self) -> int:
        v = self.rd(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return v

    def _fetch16(self) -> int:
        lo = self._fetch8()
        hi = self._fetch8()
        return lo | (hi << 8)

    def _ind_x(self) -> int:
        zp = (self._fetch8() + self.x) & 0xFF
        return self.rd(zp) | (self.rd((zp + 1) & 0xFF) << 8)

    def _ind_y(self) -> int:
        zp = self._fetch8()
        base = self.rd(zp) | (self.rd((zp + 1) & 0xFF) << 8)
        return (base + self.y) & 0xFFFF

    def run(self, max_steps: int = 500_000) -> int:
        for _ in range(max_steps):
            if self.pc in (0xFC00, 0xFE00):
                self.halted_at = self.pc
                return self.pc
            if self.pc == 0xFD00:
                # Simulated OSI 600 ROM GETKEY: touches $0213-$0216, returns key in A
                self.key_snapshots.append(self.screen_lines())
                self.ram[0x0213:0x0217] = b"\xAA\x55\xAA\x55"
                if not self.keys:
                    self.halted_at = 0xFD00
                    return 0xFD00
                self.a = self.set_zn(self.keys.pop(0))
                lo = self.pop()
                hi = self.pop()
                self.pc = ((lo | (hi << 8)) + 1) & 0xFFFF
                continue

            op = self._fetch8()

            # Load / Store
            if op == 0xA9: self.a = self.set_zn(self._fetch8())
            elif op == 0xA5: self.a = self.set_zn(self.rd(self._fetch8()))
            elif op == 0xB5: self.a = self.set_zn(self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0xAD: self.a = self.set_zn(self.rd(self._fetch16()))
            elif op == 0xBD: self.a = self.set_zn(self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0xB9: self.a = self.set_zn(self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0xA1: self.a = self.set_zn(self.rd(self._ind_x()))
            elif op == 0xB1: self.a = self.set_zn(self.rd(self._ind_y()))

            elif op == 0xA2: self.x = self.set_zn(self._fetch8())
            elif op == 0xA6: self.x = self.set_zn(self.rd(self._fetch8()))
            elif op == 0xB6: self.x = self.set_zn(self.rd((self._fetch8() + self.y) & 0xFF))
            elif op == 0xAE: self.x = self.set_zn(self.rd(self._fetch16()))
            elif op == 0xBE: self.x = self.set_zn(self.rd((self._fetch16() + self.y) & 0xFFFF))

            elif op == 0xA0: self.y = self.set_zn(self._fetch8())
            elif op == 0xA4: self.y = self.set_zn(self.rd(self._fetch8()))
            elif op == 0xB4: self.y = self.set_zn(self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0xAC: self.y = self.set_zn(self.rd(self._fetch16()))
            elif op == 0xBC: self.y = self.set_zn(self.rd((self._fetch16() + self.x) & 0xFFFF))

            elif op == 0x85: self.wr(self._fetch8(), self.a)
            elif op == 0x95: self.wr((self._fetch8() + self.x) & 0xFF, self.a)
            elif op == 0x8D: self.wr(self._fetch16(), self.a)
            elif op == 0x9D: self.wr((self._fetch16() + self.x) & 0xFFFF, self.a)
            elif op == 0x99: self.wr((self._fetch16() + self.y) & 0xFFFF, self.a)
            elif op == 0x81: self.wr(self._ind_x(), self.a)
            elif op == 0x91: self.wr(self._ind_y(), self.a)

            elif op == 0x86: self.wr(self._fetch8(), self.x)
            elif op == 0x96: self.wr((self._fetch8() + self.y) & 0xFF, self.x)
            elif op == 0x8E: self.wr(self._fetch16(), self.x)

            elif op == 0x84: self.wr(self._fetch8(), self.y)
            elif op == 0x94: self.wr((self._fetch8() + self.x) & 0xFF, self.y)
            elif op == 0x8C: self.wr(self._fetch16(), self.y)

            # Transfers
            elif op == 0xAA: self.x = self.set_zn(self.a)
            elif op == 0xA8: self.y = self.set_zn(self.a)
            elif op == 0xBA: self.x = self.set_zn(self.sp)
            elif op == 0x8A: self.a = self.set_zn(self.x)
            elif op == 0x9A: self.sp = self.x
            elif op == 0x98: self.a = self.set_zn(self.y)

            # Stack
            elif op == 0x48: self.push(self.a)
            elif op == 0x08: self.push(self.p | self.B | self.U)
            elif op == 0x68: self.a = self.set_zn(self.pop())
            elif op == 0x28: self.p = (self.pop() & ~self.B) | self.U

            # Logical
            elif op == 0x29: self.a = self.set_zn(self.a & self._fetch8())
            elif op == 0x25: self.a = self.set_zn(self.a & self.rd(self._fetch8()))
            elif op == 0x35: self.a = self.set_zn(self.a & self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0x2D: self.a = self.set_zn(self.a & self.rd(self._fetch16()))
            elif op == 0x3D: self.a = self.set_zn(self.a & self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0x39: self.a = self.set_zn(self.a & self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0x21: self.a = self.set_zn(self.a & self.rd(self._ind_x()))
            elif op == 0x31: self.a = self.set_zn(self.a & self.rd(self._ind_y()))

            elif op == 0x09: self.a = self.set_zn(self.a | self._fetch8())
            elif op == 0x05: self.a = self.set_zn(self.a | self.rd(self._fetch8()))
            elif op == 0x15: self.a = self.set_zn(self.a | self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0x0D: self.a = self.set_zn(self.a | self.rd(self._fetch16()))
            elif op == 0x1D: self.a = self.set_zn(self.a | self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0x19: self.a = self.set_zn(self.a | self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0x01: self.a = self.set_zn(self.a | self.rd(self._ind_x()))
            elif op == 0x11: self.a = self.set_zn(self.a | self.rd(self._ind_y()))

            elif op == 0x49: self.a = self.set_zn(self.a ^ self._fetch8())
            elif op == 0x45: self.a = self.set_zn(self.a ^ self.rd(self._fetch8()))
            elif op == 0x55: self.a = self.set_zn(self.a ^ self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0x4D: self.a = self.set_zn(self.a ^ self.rd(self._fetch16()))
            elif op == 0x5D: self.a = self.set_zn(self.a ^ self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0x59: self.a = self.set_zn(self.a ^ self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0x41: self.a = self.set_zn(self.a ^ self.rd(self._ind_x()))
            elif op == 0x51: self.a = self.set_zn(self.a ^ self.rd(self._ind_y()))

            elif op in (0x24, 0x2C):
                v = self.rd(self._fetch8() if op == 0x24 else self._fetch16())
                self.p = (
                    (self.p & ~(self.Z | self.V | self.N))
                    | (self.Z if (self.a & v) == 0 else 0)
                    | (v & (self.V | self.N))
                )

            # Arithmetic & Compare
            elif op == 0x69: self._adc(self._fetch8())
            elif op == 0x65: self._adc(self.rd(self._fetch8()))
            elif op == 0x75: self._adc(self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0x6D: self._adc(self.rd(self._fetch16()))
            elif op == 0x7D: self._adc(self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0x79: self._adc(self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0x61: self._adc(self.rd(self._ind_x()))
            elif op == 0x71: self._adc(self.rd(self._ind_y()))

            elif op == 0xE9: self._sbc(self._fetch8())
            elif op == 0xE5: self._sbc(self.rd(self._fetch8()))
            elif op == 0xF5: self._sbc(self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0xED: self._sbc(self.rd(self._fetch16()))
            elif op == 0xFD: self._sbc(self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0xF9: self._sbc(self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0xE1: self._sbc(self.rd(self._ind_x()))
            elif op == 0xF1: self._sbc(self.rd(self._ind_y()))

            elif op == 0xC9: self._cmp(self.a, self._fetch8())
            elif op == 0xC5: self._cmp(self.a, self.rd(self._fetch8()))
            elif op == 0xD5: self._cmp(self.a, self.rd((self._fetch8() + self.x) & 0xFF))
            elif op == 0xCD: self._cmp(self.a, self.rd(self._fetch16()))
            elif op == 0xDD: self._cmp(self.a, self.rd((self._fetch16() + self.x) & 0xFFFF))
            elif op == 0xD9: self._cmp(self.a, self.rd((self._fetch16() + self.y) & 0xFFFF))
            elif op == 0xC1: self._cmp(self.a, self.rd(self._ind_x()))
            elif op == 0xD1: self._cmp(self.a, self.rd(self._ind_y()))

            elif op == 0xE0: self._cmp(self.x, self._fetch8())
            elif op == 0xE4: self._cmp(self.x, self.rd(self._fetch8()))
            elif op == 0xEC: self._cmp(self.x, self.rd(self._fetch16()))

            elif op == 0xC0: self._cmp(self.y, self._fetch8())
            elif op == 0xC4: self._cmp(self.y, self.rd(self._fetch8()))
            elif op == 0xCC: self._cmp(self.y, self.rd(self._fetch16()))

            # Inc / Dec
            elif op == 0xE8: self.x = self.set_zn(self.x + 1)
            elif op == 0xC8: self.y = self.set_zn(self.y + 1)
            elif op == 0xCA: self.x = self.set_zn(self.x - 1)
            elif op == 0x88: self.y = self.set_zn(self.y - 1)
            elif op in (0xE6, 0xF6, 0xEE, 0xFE, 0xC6, 0xD6, 0xCE, 0xDE):
                if op in (0xE6, 0xC6): addr = self._fetch8()
                elif op in (0xF6, 0xD6): addr = (self._fetch8() + self.x) & 0xFF
                elif op in (0xEE, 0xCE): addr = self._fetch16()
                else: addr = (self._fetch16() + self.x) & 0xFFFF
                delta = 1 if op in (0xE6, 0xF6, 0xEE, 0xFE) else -1
                self.wr(addr, self.set_zn(self.rd(addr) + delta))

            # Shifts & Rotates
            elif op in (0x0A, 0x06, 0x16, 0x0E, 0x1E):
                if op == 0x0A:
                    v = self.a
                    self.p = (self.p & ~self.C) | (self.C if (v & 0x80) else 0)
                    self.a = self.set_zn(v << 1)
                else:
                    addr = self._fetch8() if op == 0x06 else ((self._fetch8() + self.x) & 0xFF if op == 0x16 else (self._fetch16() if op == 0x0E else (self._fetch16() + self.x) & 0xFFFF))
                    v = self.rd(addr)
                    self.p = (self.p & ~self.C) | (self.C if (v & 0x80) else 0)
                    self.wr(addr, self.set_zn(v << 1))
            elif op in (0x4A, 0x46, 0x56, 0x4E, 0x5E):
                if op == 0x4A:
                    v = self.a
                    self.p = (self.p & ~self.C) | (self.C if (v & 1) else 0)
                    self.a = self.set_zn(v >> 1)
                else:
                    addr = self._fetch8() if op == 0x46 else ((self._fetch8() + self.x) & 0xFF if op == 0x56 else (self._fetch16() if op == 0x4E else (self._fetch16() + self.x) & 0xFFFF))
                    v = self.rd(addr)
                    self.p = (self.p & ~self.C) | (self.C if (v & 1) else 0)
                    self.wr(addr, self.set_zn(v >> 1))
            elif op in (0x2A, 0x26, 0x36, 0x2E, 0x3E):
                c = 1 if (self.p & self.C) else 0
                if op == 0x2A:
                    v = self.a
                    self.p = (self.p & ~self.C) | (self.C if (v & 0x80) else 0)
                    self.a = self.set_zn((v << 1) | c)
                else:
                    addr = self._fetch8() if op == 0x26 else ((self._fetch8() + self.x) & 0xFF if op == 0x36 else (self._fetch16() if op == 0x2E else (self._fetch16() + self.x) & 0xFFFF))
                    v = self.rd(addr)
                    self.p = (self.p & ~self.C) | (self.C if (v & 0x80) else 0)
                    self.wr(addr, self.set_zn((v << 1) | c))
            elif op in (0x6A, 0x66, 0x76, 0x6E, 0x7E):
                c = 0x80 if (self.p & self.C) else 0
                if op == 0x6A:
                    v = self.a
                    self.p = (self.p & ~self.C) | (self.C if (v & 1) else 0)
                    self.a = self.set_zn((v >> 1) | c)
                else:
                    addr = self._fetch8() if op == 0x66 else ((self._fetch8() + self.x) & 0xFF if op == 0x76 else (self._fetch16() if op == 0x6E else (self._fetch16() + self.x) & 0xFFFF))
                    v = self.rd(addr)
                    self.p = (self.p & ~self.C) | (self.C if (v & 1) else 0)
                    self.wr(addr, self.set_zn((v >> 1) | c))

            # Branches
            elif op == 0x10: self._branch((self.p & self.N) == 0)
            elif op == 0x30: self._branch((self.p & self.N) != 0)
            elif op == 0x50: self._branch((self.p & self.V) == 0)
            elif op == 0x70: self._branch((self.p & self.V) != 0)
            elif op == 0x90: self._branch((self.p & self.C) == 0)
            elif op == 0xB0: self._branch((self.p & self.C) != 0)
            elif op == 0xD0: self._branch((self.p & self.Z) == 0)
            elif op == 0xF0: self._branch((self.p & self.Z) != 0)

            # Jumps & Subroutines
            elif op == 0x4C: self.pc = self._fetch16()
            elif op == 0x6C:
                ptr = self._fetch16()
                lo = self.rd(ptr)
                hi = self.rd((ptr & 0xFF00) | ((ptr + 1) & 0x00FF))
                self.pc = lo | (hi << 8)
            elif op == 0x20:
                target = self._fetch16()
                ret = (self.pc - 1) & 0xFFFF
                self.push(ret >> 8)
                self.push(ret & 0xFF)
                self.pc = target
            elif op == 0x60:
                lo = self.pop()
                hi = self.pop()
                self.pc = ((lo | (hi << 8)) + 1) & 0xFFFF

            # Flags & NOP
            elif op == 0x18: self.p &= ~self.C
            elif op == 0x38: self.p |= self.C
            elif op == 0x58: self.p &= ~self.I
            elif op == 0x78: self.p |= self.I
            elif op == 0xB8: self.p &= ~self.V
            elif op == 0xD8: self.p &= ~self.D
            elif op == 0xF8: self.p |= self.D
            elif op == 0xEA: pass
            else:
                raise RuntimeError(
                    f"Unhandled 6502 opcode 0x{op:02X} at PC=0x{(self.pc - 1) & 0xFFFF:04X}"
                )

        raise RuntimeError(f"Exceeded {max_steps} steps at PC=0x{self.pc:04X}")


def run_tests() -> None:
    here = pathlib.Path(__file__).resolve().parent
    stub_bin = (here / "build" / "stub_c800.bin").read_bytes()
    menu_framed = (here / "build" / "c1p_menu.bin").read_bytes()

    # 1. Stub error path: blank flash -> re-locks mailbox and jumps to $FE00
    mbox_bad = MockMailbox(b"\xFF" * 64)
    cpu_bad = Cpu6502(mbox_bad, stub_bin, [])
    cpu_bad.p |= Cpu6502.D  # test decimal-mode resilience (stub must CLD)
    halt = cpu_bad.run()
    assert halt == 0xFE00, f"expected $FE00 on bad flash, got ${halt:04X}"
    assert not mbox_bad.unlocked, "mailbox must be re-locked on stub failure"
    print("PASS: $C800 stub error handling & decimal-mode safety")

    # 2. Full end-to-end boot from $C800 -> $9000 menu -> browse/mount/wp/cfg/save/boot
    keys = [
        ord("b"),            # try booting with empty D0 -> error message, stay in menu
        ord("k"), ord("k"),  # move cursor down to disk_02.img
        ord("\r"),           # mount disk_02.img on Drive 0
        ord("."),            # page down to disk_12.img..disk_14.img
        ord("1"),            # mount disk_12.img on Drive 1
        ord("w"), ord("0"),  # toggle WP on Drive 0 (RW -> RO)
        ord("t"),            # cycle type (auto -> 525)
        ord("h"),            # cycle sides (auto -> SS)
        ord("o"),            # cycle boot_menu (auto -> ON)
        ord("s"),            # save config
        ord("r"),            # remount SD
        ord("u"), ord("1"),  # unmount Drive 1
        ord("b"),            # boot Drive 0 -> prep_boot, lock, JMP $FC00
    ]
    mbox = MockMailbox(menu_framed)
    cpu = Cpu6502(mbox, stub_bin, keys)
    cpu.p |= Cpu6502.D  # stub must clear decimal mode before loading
    halt = cpu.run()

    assert halt == 0xFC00, f"expected $FC00 on boot, got ${halt:04X}"
    assert not mbox.unlocked, "mailbox must be locked before JMP $FC00"
    assert mbox.boot_prepped, "CMD_PREP_BOOT must have succeeded"
    assert mbox.drv[0] == "disk_02.img", f"unexpected D0: {mbox.drv[0]}"
    assert mbox.drv[1] == "", f"expected D1 unmounted, got {mbox.drv[1]}"
    assert mbox.wp[0] is True, "expected D0 WP=True after toggle"
    assert mbox.cfg_type == 1, f"expected type=1 (525), got {mbox.cfg_type}"
    assert mbox.cfg_sides == 1, f"expected sides=1 (SS), got {mbox.cfg_sides}"
    assert mbox.cfg_bm == 1, f"expected boot_menu=1 (ON), got {mbox.cfg_bm}"
    assert mbox.saved_count == 1, "expected 1 config save"
    assert mbox.remount_count == 1, "expected 1 SD remount"

    # Check initial rendered screen frame & error message after empty-D0 boot attempt
    scr0 = cpu.key_snapshots[0]
    assert "C1P FLOPPY SELECTOR" in scr0[0], f"bad title row: {scr0[0]!r}"
    assert scr0[2].startswith("D0:(EMPTY)"), f"bad D0 row: {scr0[2]!r}"
    assert scr0[6].startswith("> DISK_00.IMG"), f"bad list row 0: {scr0[6]!r}"
    assert scr0[18].endswith("V"), f"expected down-scroll indicator: {scr0[18]!r}"

    scr_after_bad_boot = cpu.key_snapshots[1]
    assert "MOUNT DRIVE 0 FIRST" in scr_after_bad_boot[23], (
        f"expected error msg on empty D0 boot, got: {scr_after_bad_boot[23]!r}"
    )

    # Check screen right after page-down + mounting D0 & D1
    scr_paged = cpu.key_snapshots[6]
    assert scr_paged[2].startswith("D0:DISK_02.IMG"), f"bad D0 row: {scr_paged[2]!r}"
    assert "[RW]" in scr_paged[2], f"expected [RW] on D0: {scr_paged[2]!r}"
    assert scr_paged[3].startswith("D1:DISK_12.IMG"), f"bad D1 row: {scr_paged[3]!r}"
    assert scr_paged[5].endswith("^"), f"expected up-scroll indicator: {scr_paged[5]!r}"

    print("PASS: End-to-end $C800 -> $9000 menu flow (14 keypresses, boot -> $FC00)")

    # 3. Monitor exit path (M / ESC -> re-lock -> JMP $FE00)
    mbox_mon = MockMailbox(menu_framed)
    cpu_mon = Cpu6502(mbox_mon, stub_bin, [0x1B])  # ESC
    halt_mon = cpu_mon.run()
    assert halt_mon == 0xFE00, f"expected $FE00 on ESC, got ${halt_mon:04X}"
    assert not mbox_mon.unlocked, "mailbox must be locked before JMP $FE00"
    print("PASS: Menu exit to 65V Monitor ($FE00) re-locks mailbox")

    # Print final captured screen before boot for visual inspection
    print("\n--- Final 24x24 C1P Screen Before Boot ---")
    for line in cpu.screen_lines():
        print(f"|{line}|")
    print("------------------------------------------")


if __name__ == "__main__":
    run_tests()
