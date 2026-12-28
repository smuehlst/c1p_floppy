#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""Automated tests for tools/os65d.py, tools/lod_to_xqt.py, and tools/mk_os65d_disk.py.

Includes:
  - .lod parser edge-case tests
  - Real NMOS 6502 execution tests (reusing Cpu6502 from fpga/c1p_menu/test_menu_emu.py)
    verifying direct and high/low-RAM staged XQT unpackers
  - OS-65D Drive B image layout, directory FNDFL/DIR/CREATE semantics, and Track 12 skipping
  - End-to-end firmware round-trip against fpga/firmware/c1p_floppy/src/osi_disk.c
    (geometry detection, 8E1 bitstream encoding, ACIA decode, simulated OS-65D LOAD+XQT,
    and 6502 execution)
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "tools"))
sys.path.insert(0, str(REPO_ROOT / "fpga" / "c1p_menu"))

import lod_to_xqt  # noqa: E402
import mk_os65d_disk  # noqa: E402
import os65d  # noqa: E402
from test_menu_emu import Cpu6502  # noqa: E402


class FlatCpu6502(Cpu6502):
    """Cpu6502 subclass with flat 64 KB RAM and per-instruction breakpoints."""

    def __init__(self, stop_pcs: set[int] | None = None):
        self.ram = bytearray(0x10000)
        self.a = 0
        self.x = 0
        self.y = 0
        self.sp = 0xFF
        self.p = self.U | self.I
        self.pc = 0x0000
        self.halted_at: int | None = None
        self.stop_pcs = set(stop_pcs or ())

    def rd(self, addr: int) -> int:
        return self.ram[addr & 0xFFFF]

    def wr(self, addr: int, val: int) -> None:
        self.ram[addr & 0xFFFF] = val & 0xFF

    def step(self) -> None:
        op = self._fetch8()
        if op == 0xA9:
            self.a = self.set_zn(self._fetch8())
        elif op == 0xA5:
            self.a = self.set_zn(self.rd(self._fetch8()))
        elif op == 0xAD:
            self.a = self.set_zn(self.rd(self._fetch16()))
        elif op == 0x85:
            self.wr(self._fetch8(), self.a)
        elif op == 0x8D:
            self.wr(self._fetch16(), self.a)
        elif op == 0x0D:
            self.a = self.set_zn(self.a | self.rd(self._fetch16()))
        elif op == 0xEE:
            addr = self._fetch16()
            self.wr(addr, self.set_zn(self.rd(addr) + 1))
        elif op == 0xCE:
            addr = self._fetch16()
            self.wr(addr, self.set_zn(self.rd(addr) - 1))
        elif op == 0xD0:
            self._branch((self.p & self.Z) == 0)
        elif op == 0xF0:
            self._branch((self.p & self.Z) != 0)
        elif op == 0x4C:
            self.pc = self._fetch16()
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
        elif op == 0x78:
            self.p |= self.I
        elif op == 0xD8:
            self.p &= ~self.D
        elif op == 0xEA:
            pass
        else:
            raise RuntimeError(
                f"Unhandled 6502 opcode 0x{op:02X} at PC=0x{(self.pc - 1) & 0xFFFF:04X}"
            )

    def run_until(self, target_pcs: set[int], max_steps: int = 500_000) -> int:
        for _ in range(max_steps):
            if self.pc in target_pcs:
                return self.pc
            self.step()
        raise AssertionError(
            f"6502 did not reach {[hex(p) for p in target_pcs]} within {max_steps} steps "
            f"(stuck at ${self.pc:04X})"
        )


def make_lod(segments: list[tuple[int, bytes]], entry: int | None = None, eol: str = "\r") -> str:
    """Format (addr, bytes) segments as an OSI 65V monitor .lod string."""
    lines: list[str] = []
    for addr, data in segments:
        assert len(data) > 0
        lines.append(f".{addr:04X}/{data[0]:02X}")
        for b in data[1:]:
            lines.append(f"{b:02X}")
    if entry is not None:
        lines.append(f".{entry:04X}G")
    return eol.join(lines) + eol


def simulate_os65d_xqt(
    xqt_bytes: bytes,
    fmt: os65d.DiskFormat,
    *,
    stop_at_entry: int | None = None,
    return_pc: int = 0x2A51,
    max_steps: int = 1_000_000,
) -> tuple[FlatCpu6502, bytes]:
    """Simulate OS-65D LOAD + XQT on FlatCpu6502.

    Returns (cpu, initial_zero_page_bytes).
    """
    assert len(xqt_bytes) >= 5
    hdr_tracks = xqt_bytes[4]
    padded_len = hdr_tracks * fmt.track_payload_bytes
    assert len(xqt_bytes) <= padded_len

    cpu = FlatCpu6502()
    # Pre-fill RAM with sentinel pattern and unique zero-page values to detect clobbering.
    cpu.ram[:] = bytes([0xA5]) * 0x10000
    init_zp = bytes((i ^ 0x5A) for i in range(256))
    cpu.ram[0x0000:0x0100] = init_zp

    # Simulate OS-65D LOAD: loads whole tracks into [load_base, load_base + padded_len)
    padded = xqt_bytes.ljust(padded_len, b"\x00")
    cpu.ram[fmt.load_base : fmt.load_base + padded_len] = padded

    # Push OS-65D return address - 1 on stack so RTS returns to return_pc
    ret = (return_pc - 1) & 0xFFFF
    cpu.sp = 0xF8
    cpu.ram[0x01F8] = (ret >> 8) & 0xFF
    cpu.ram[0x01F7] = ret & 0xFF
    cpu.sp = 0xF6

    # Start with D=1, I=0 to verify the unpacker sets I=1 and clears D=0.
    cpu.p = Cpu6502.U | Cpu6502.D
    cpu.pc = fmt.exec_base

    targets = {return_pc}
    if stop_at_entry is not None:
        targets.add(stop_at_entry)
    cpu.run_until(targets, max_steps=max_steps)
    return cpu, init_zp


# ---- 1. .lod parser tests ---------------------------------------------------

def test_parse_lod_standard_and_multisegment() -> None:
    lod = (
        ".00FB/00\r"
        ".0300/A9\r42\r8D\r00\r02\r60\r"
        ".0300G\r"
    )
    prog = lod_to_xqt.parse_lod(lod)
    assert prog.entry == 0x0300
    assert len(prog.segments) == 2
    assert prog.segments[0] == lod_to_xqt.LodSegment(0x00FB, b"\x00")
    assert prog.segments[1] == lod_to_xqt.LodSegment(0x0300, b"\xA9\x42\x8D\x00\x02\x60")


def test_parse_lod_variations_nul_lowercase_prefix_and_patches() -> None:
    lod = (
        "L\x00\r\n"
        "0200/a9\r\n"          # missing leading '.', lowercase hex, CRLF
        "00\x00\r\n"           # NUL pacing byte
        "\r\n"                 # blank line
        ".0202/\n"             # newline immediately after '/'
        "ea\n"
        "60\n"
        ".0201/77\n"           # patch byte at $0201
        ".0200g\n"             # lowercase G
    )
    prog = lod_to_xqt.parse_lod(lod)
    assert prog.entry == 0x0200
    assert len(prog.segments) == 1
    assert prog.segments[0] == lod_to_xqt.LodSegment(0x0200, b"\xA9\x77\xEA\x60")


def test_parse_lod_errors() -> None:
    with pytest.raises(ValueError, match="No memory data"):
        lod_to_xqt.parse_lod("   \r\n  ")
    with pytest.raises(ValueError, match="without preceding hex address"):
        lod_to_xqt.parse_lod("./A9\n")
    with pytest.raises(ValueError, match="unexpected character"):
        lod_to_xqt.parse_lod(".0300/ZZ\n")

    prog = lod_to_xqt.parse_lod(".0300/EA\n60\n")
    assert prog.entry is None
    with pytest.raises(ValueError, match="No execution address"):
        lod_to_xqt.build_xqt(prog, os65d.FMT_525)


# ---- 2. 6502 execution tests for XQT unpacker -------------------------------

def test_xqt_direct_unpack_and_execute_525() -> None:
    # Program: loads $42 into $0250, reads $0012 (from ZP segment) into $0251, then RTS!
    code = bytes([
        0xA9, 0x42,        # LDA #$42
        0x8D, 0x50, 0x02,  # STA $0250
        0xA5, 0x12,        # LDA $12
        0x8D, 0x51, 0x02,  # STA $0251
        0x60,              # RTS (returns cleanly to OS-65D $2A51)
    ])
    zp_seg = bytes(range(0x10, 0x20))
    # Also include an exact 256-byte segment to test page-boundary counter logic
    page_seg = bytes((i * 7 + 3) & 0xFF for i in range(256))

    lod = make_lod([(0x0010, zp_seg), (0x0300, code), (0x0400, page_seg)], entry=0x0300)
    prog = lod_to_xqt.parse_lod(lod)
    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525)

    assert res.staged_at is None
    assert res.tracks == 1
    assert res.data[0:2] == b"\x7E\x32"  # $327E
    assert res.data[4] == 1

    # First verify state right at entry ($0300)
    cpu, init_zp = simulate_os65d_xqt(res.data, os65d.FMT_525, stop_at_entry=0x0300)
    assert cpu.pc == 0x0300
    assert (cpu.p & Cpu6502.D) == 0
    assert (cpu.p & Cpu6502.I) != 0
    assert cpu.sp == 0xF6  # stack completely preserved
    assert cpu.ram[0x0203] == 0x00  # C1P cassette LOAD flag cleared
    assert cpu.ram[0x0205] == 0x00  # C1P cassette SAVE flag cleared
    assert bytes(cpu.ram[0x0010:0x0020]) == zp_seg
    assert bytes(cpu.ram[0x0300 : 0x0300 + len(code)]) == code
    assert bytes(cpu.ram[0x0400:0x0500]) == page_seg
    # All untouched zero-page bytes must remain intact
    assert bytes(cpu.ram[0x0000:0x0010]) == init_zp[0x00:0x10]
    assert bytes(cpu.ram[0x0020:0x0100]) == init_zp[0x20:0x100]

    # Now continue running the unpacked 6502 program until RTS back to $2A51
    cpu.run_until({0x2A51})
    assert cpu.pc == 0x2A51
    assert cpu.ram[0x0250] == 0x42
    assert cpu.ram[0x0251] == 0x12


def test_xqt_preserves_0203_when_lod_covers_0200() -> None:
    # When a .lod explicitly loads bytes across $0200-$0207, those bytes must win
    # over the unpacker's initial $0203/$0205 clear.
    seg = bytes([0x60, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77])
    prog = lod_to_xqt.parse_lod(make_lod([(0x0200, seg)], entry=0x0200))
    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525)
    cpu, _ = simulate_os65d_xqt(res.data, os65d.FMT_525, stop_at_entry=0x0200)
    assert bytes(cpu.ram[0x0200:0x0208]) == seg


def _make_mos_hex_record(addr: int, data: bytes) -> str:
    n = len(data)
    hi = (addr >> 8) & 0xFF
    lo = addr & 0xFF
    chk = (n + hi + lo + sum(data)) & 0xFFFF
    return f";{n:02X}{hi:02X}{lo:02X}{data.hex().upper()}{chk:04X}\r"


def _make_osi_bin_record(addr: int, data: bytes) -> bytes:
    n = len(data)
    hi = (addr >> 8) & 0xFF
    lo = addr & 0xFF
    chk = (n + hi + lo + sum(data)) & 0xFFFF
    return bytes([0x3B, n, hi, lo]) + data + bytes([(chk >> 8) & 0xFF, chk & 0xFF])


def test_parse_and_run_two_stage_mos_hex() -> None:
    stage1 = ".3000/EA\rEA\r.3000G\r"
    code = bytes([0xA9, 0x33, 0x8D, 0x90, 0x02, 0x60])  # LDA #$33; STA $0290; RTS
    stage2 = (
        _make_mos_hex_record(0x0300, b"\xAA\xBB\xCC")
        + _make_mos_hex_record(0x0A5B, code)
        + ";0000020002\r"  # optional MOS EOF record
        + "$0A5B"
    )
    prog = lod_to_xqt.parse_lod_bytes((stage1 + stage2).encode("ascii"))
    assert prog.stage2_format == "mos-hex"
    assert prog.entry == 0x0A5B
    assert prog.segments == (
        lod_to_xqt.LodSegment(0x0300, b"\xAA\xBB\xCC"),
        lod_to_xqt.LodSegment(0x0A5B, code),
    )

    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525)
    cpu, _ = simulate_os65d_xqt(res.data, os65d.FMT_525)
    assert cpu.pc == 0x2A51
    assert cpu.ram[0x0203] == 0x00
    assert cpu.ram[0x0290] == 0x33
    assert bytes(cpu.ram[0x0300:0x0303]) == b"\xAA\xBB\xCC"

    # Bad checksum must be rejected
    bad_rec = _make_mos_hex_record(0x0300, b"\xAA\xBB\xCC")[:-5] + "FFFF\r"
    with pytest.raises(ValueError, match="checksum mismatch"):
        lod_to_xqt.parse_lod_bytes((stage1 + _make_mos_hex_record(0x0300, b"\x01") + bad_rec + "$0300").encode("ascii"))


def test_parse_and_run_two_stage_osi_binary_with_reentry_and_full_zp() -> None:
    stage1 = b".0F00/D8\rEA\r.0F00G"
    zp_all = bytes((i * 5 + 1) & 0xFF for i in range(256))
    code = bytes([0xA5, 0xFE, 0x8D, 0x91, 0x02, 0x60])  # LDA $FE; STA $0291; RTS
    stage2 = (
        _make_osi_bin_record(0x0000, zp_all[:128])
        + b"\x24\x0F\x00"  # mid-stream re-entry jump to Stage-1 loader $0F00 (like OSIChessOrigC1)
        + _make_osi_bin_record(0x0080, zp_all[128:])
        + b"\r"  # inter-record CR filler (like OSIChessGfxC1P)
        + _make_osi_bin_record(0x0263, code)
        + b"\x24\x02\x63G"  # final entry $0263 + trailing G
    )
    prog = lod_to_xqt.parse_lod_bytes(stage1 + stage2)
    assert prog.stage2_format == "osi-binary"
    assert prog.entry == 0x0263
    assert prog.segments == (
        lod_to_xqt.LodSegment(0x0000, zp_all),
        lod_to_xqt.LodSegment(0x0263, code),
    )

    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525)
    cpu, _ = simulate_os65d_xqt(res.data, os65d.FMT_525)
    assert cpu.pc == 0x2A51
    assert bytes(cpu.ram[0x0000:0x0100]) == zp_all
    assert cpu.ram[0x0291] == zp_all[0xFE]
    assert cpu.ram[0x0203] == 0x00

    # Bad checksum in 2nd record must be rejected
    bad_bin = bytearray(_make_osi_bin_record(0x0263, code))
    bad_bin[-1] ^= 0x01
    with pytest.raises(ValueError, match="checksum mismatch"):
        lod_to_xqt.parse_lod_bytes(
            stage1 + _make_osi_bin_record(0x0000, b"\x01") + bytes(bad_bin) + b"\x24\x02\x63"
        )


def test_xqt_multitrack_525_and_8inch() -> None:
    # 3,100-byte program at $0300 -> 2 tracks on 5.25" (2048 B/trk) and 2 tracks on 8" (2816 B/trk)
    payload = bytearray(3100)
    for i in range(len(payload)):
        payload[i] = (i * 13 + 5) & 0xFF
    # Put RTS at $0300
    payload[0] = 0x60

    prog = lod_to_xqt.parse_lod(make_lod([(0x0300, bytes(payload))], entry=0x0300))

    for fmt, expected_base in ((os65d.FMT_525, 0x327E), (os65d.FMT_8, 0x317E)):
        res = lod_to_xqt.build_xqt(prog, fmt)
        assert res.staged_at is None
        assert res.tracks == 2
        assert (res.data[0] | (res.data[1] << 8)) == expected_base
        assert res.data[4] == 2

        cpu, _ = simulate_os65d_xqt(res.data, fmt, stop_at_entry=0x0300)
        assert cpu.pc == 0x0300
        assert bytes(cpu.ram[0x0300 : 0x0300 + len(payload)]) == bytes(payload)


def test_xqt_overlap_backwards_high_ram_staging() -> None:
    # Large 12 KB program spanning $2000-$4FFF — directly overlaps $3279-$6xxx!
    size = 0x3000
    payload = bytearray((i * 29 + 11) & 0xFF for i in range(size))
    payload[0] = 0x60  # RTS at $2000

    prog = lod_to_xqt.parse_lod(make_lod([(0x2000, bytes(payload))], entry=0x2000))
    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525, ram_top=0xA000)

    assert res.staged_at is not None
    assert res.staged_at >= 0x5000  # staged safely above $2000-$4FFF
    assert res.staged_at < 0xA000

    cpu, init_zp = simulate_os65d_xqt(res.data, os65d.FMT_525, stop_at_entry=0x2000)
    assert cpu.pc == 0x2000
    assert bytes(cpu.ram[0x2000 : 0x2000 + size]) == bytes(payload)
    assert bytes(cpu.ram[0x0000:0x0100]) == init_zp
    assert cpu.ram[0xA000] == 0xA5  # nothing written at/above ram_top


def test_xqt_overlap_backwards_when_src_and_stage_overlap() -> None:
    # 16 KB program at $0300-$42FF -> src_payload ($32B4..$73xx) literally overlaps
    # stage_addr ($5Fxx..$9FFF), exercising overlap-safe backwards copy!
    size = 0x4000
    payload = bytearray((i * 37 + 19) & 0xFF for i in range(size))
    payload[0] = 0x60  # RTS at $0300

    prog = lod_to_xqt.parse_lod(make_lod([(0x0300, bytes(payload))], entry=0x0300))
    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525, ram_top=0xA000)

    assert res.staged_at is not None
    src_end = os65d.FMT_525.load_base + len(res.data)
    assert res.staged_at < src_end  # confirm src and stage ranges truly overlap

    cpu, init_zp = simulate_os65d_xqt(
        res.data, os65d.FMT_525, stop_at_entry=0x0300, max_steps=1_500_000
    )
    assert cpu.pc == 0x0300
    assert bytes(cpu.ram[0x0300 : 0x0300 + size]) == bytes(payload)
    assert bytes(cpu.ram[0x0000:0x0100]) == init_zp
    assert cpu.ram[0xA000] == 0xA5


def test_xqt_overlap_forwards_low_ram_staging_fallback() -> None:
    # Program targets $3200-$3BFF and also occupies $6000-$9FFF so no high RAM gap exists;
    # must fall back to forwards copy into low RAM (< $327E).
    seg_mid = bytes((i * 3 + 1) & 0xFF for i in range(0x0A00))
    seg_hi = bytes((i * 5 + 2) & 0xFF for i in range(0x1000))
    # Fill $4200-$9FFF? Keep total <= 10 KB so it fits in low RAM $0200-$31FF (12 KB).
    # Block high RAM with small sentinel at $9800 so gap above $3C00 isn't big enough,
    # Wait: put seg_hi at $4600..$55FF and set ram_top = $5700 to force low-RAM fallback!
    prog = lod_to_xqt.parse_lod(
        make_lod([(0x3200, b"\x60" + seg_mid[1:]), (0x4600, seg_hi)], entry=0x3200)
    )
    res = lod_to_xqt.build_xqt(prog, os65d.FMT_525, ram_top=0x5700)

    assert res.staged_at is not None
    assert res.staged_at < os65d.FMT_525.exec_base

    cpu, init_zp = simulate_os65d_xqt(res.data, os65d.FMT_525, stop_at_entry=0x3200)
    assert cpu.pc == 0x3200
    assert bytes(cpu.ram[0x3200 : 0x3200 + len(seg_mid)]) == b"\x60" + seg_mid[1:]
    assert bytes(cpu.ram[0x4600 : 0x4600 + len(seg_hi)]) == seg_hi
    assert bytes(cpu.ram[0x0000:0x0100]) == init_zp


# ---- 3. Drive B .65d builder & OS-65D directory semantics tests -------------

def _simulate_fndfl(image: bytes, fmt: os65d.DiskFormat, query_name: str) -> tuple[int, int] | None:
    """Simulate OS-65D kernel FNDFL ($2DA6) lookup on Track 12 (or 8) Sectors 1 & 2."""
    off = fmt.dir_track * fmt.raw_track_bytes
    sectors = os65d.extract_track_sectors(
        image[off : off + fmt.raw_track_bytes],
        fmt.dir_track,
        max_pages=15 if fmt.is_8inch else 9,
    )
    target = query_name.upper().encode("ascii").ljust(6, b" ")
    for sec_num in (1, 2):
        buf = sectors[sec_num]
        for i in range(0, 256, 8):
            if buf[i : i + 6] == target:
                return os65d.from_bcd(buf[i + 6]), os65d.from_bcd(buf[i + 7])
    return None


def test_mk_disk_track12_skip_and_dir_semantics() -> None:
    # Fill 9 tracks (T01-T09), then a 4-track file (must skip T10-T12 and land on T13-T16!),
    # then a 2-track file (must pack cleanly into remaining T10-T11!).
    f1 = mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("BIG1"), b"\x11" * (9 * 2048), "f1")
    f2 = mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("SPAN"), b"\x22" * (4 * 2048), "f2")
    f3 = mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("FIT2"), b"\x33" * (2 * 2048), "f3")

    res = mk_os65d_disk.build_os65d_disk([f1, f2, f3], os65d.FMT_525, tracks=40)
    assert len(res.image) == 40 * 2304
    assert res.free_tracks == 38 - 15

    # Track 0 must be blank (all zeros)
    assert res.image[:2304] == bytes(2304)

    # Verify exact allocations via FNDFL simulation
    assert _simulate_fndfl(res.image, os65d.FMT_525, "BIG1") == (1, 9)
    assert _simulate_fndfl(res.image, os65d.FMT_525, "SPAN") == (13, 16)
    assert _simulate_fndfl(res.image, os65d.FMT_525, "FIT2") == (10, 11)
    assert _simulate_fndfl(res.image, os65d.FMT_525, "NOPE") is None

    # Verify OS-65D DIR/CREATE empty-slot convention: unused slots must start with '#' (0x23)
    dir_off = 12 * 2304
    dir_secs = os65d.extract_track_sectors(res.image[dir_off : dir_off + 2304], 12, max_pages=9)
    raw_dir = dir_secs[1] + dir_secs[2]
    free_slots = sum(1 for i in range(0, 512, 8) if raw_dir[i] == 0x23)
    assert free_slots == 64 - 3
    for i in range(3 * 8, 512, 8):
        assert raw_dir[i : i + 8] == b"######\x00\x00"

    # Verify unused data tracks (e.g. T17..T39) carry valid OS-65D track headers 43 57 <BCD> 58
    for trk in range(17, 40):
        off = trk * 2304
        assert res.image[off : off + 4] == bytes([0x43, 0x57, os65d.to_bcd(trk), 0x58])
        assert res.image[off + 4 : off + 2304] == bytes(2300)


def test_mk_disk_35_track_and_8inch_and_validation_errors() -> None:
    # 35-track 5.25"
    f = mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("A"), b"\xAA" * 500, "a")
    res35 = mk_os65d_disk.build_os65d_disk([f], os65d.FMT_525, tracks=35)
    assert len(res35.image) == 35 * 2304
    assert os65d.detect_image_format(res35.image) == (os65d.FMT_525, 35)

    # 77-track 8"
    res8 = mk_os65d_disk.build_os65d_disk([f], os65d.FMT_8)
    assert len(res8.image) == 77 * 3584
    assert _simulate_fndfl(res8.image, os65d.FMT_8, "A") == (1, 1)

    # Duplicate filename rejected
    with pytest.raises(ValueError, match="Duplicate"):
        mk_os65d_disk.build_os65d_disk([f, f], os65d.FMT_525)

    # Invalid OS-65D names rejected
    for bad in ("", "1ABC", "TOOLONG", "AB CD", "#BAD"):
        with pytest.raises(ValueError):
            os65d.normalize_os65d_name(bad)

    # Disk full rejected cleanly
    huge = mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("HUGE"), b"\x00" * (30 * 2048), "h")
    with pytest.raises(ValueError, match="Cannot fit"):
        mk_os65d_disk.build_os65d_disk([huge], os65d.FMT_525, tracks=40)

    # Mismatched .xqt header format (8" XQT placed onto 5.25" disk) rejected
    prog = lod_to_xqt.parse_lod(".0300/60\n.0300G\n")
    xqt8 = lod_to_xqt.build_xqt(prog, os65d.FMT_8)
    bad_xqt = mk_os65d_disk.DiskFileInput(
        os65d.normalize_os65d_name("TEST"), xqt8.data, "test.xqt", is_xqt=True
    )
    with pytest.raises(ValueError, match="XQT header start address"):
        mk_os65d_disk.build_os65d_disk([bad_xqt], os65d.FMT_525)


def test_cli_end_to_end_with_list_and_convert_lod(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    lod1 = tmp_path / "hello_world.lod"
    lod1.write_text(".0300/A9\n55\n8D\n00\n02\n60\n.0300G\n", encoding="ascii")
    xqt1 = tmp_path / "hello.xqt"
    assert lod_to_xqt.main([str(lod1), str(xqt1), "-v"]) == 0
    assert xqt1.exists()

    lod2 = tmp_path / "prog2.lod"
    lod2.write_text(".0400/A9\nAA\n60\n.0400G\n", encoding="ascii")

    disk = tmp_path / "diskb.65d"
    # Raw .lod without --convert-lod must fail cleanly
    assert mk_os65d_disk.main(["-o", str(disk), str(lod2)]) == 1

    # Mixing .xqt and --convert-lod .lod succeeds
    assert (
        mk_os65d_disk.main(
            ["-o", str(disk), "--convert-lod", f"HELLO={xqt1}", f"PROG2={lod2}", "-v"]
        )
        == 0
    )
    assert disk.stat().st_size == 40 * 2304

    capsys.readouterr()
    assert mk_os65d_disk.main(["--list", str(disk)]) == 0
    listed = capsys.readouterr().out
    assert "HELLO" in listed
    assert "PROG2" in listed
    assert "62 ENTRIES FREE OUT OF 64" in listed


# ---- 4. End-to-end firmware osi_disk.c + ACIA 8E1 + 6502 execution test -----

_C_VERIFIER_SRC = r"""
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "osi_disk.h"

typedef struct {
    uint8_t const *data;
    uint32_t size;
} mem_img_t;

static bool mem_read_at(void *const ctx, uint32_t const offset,
                        uint8_t *const buf, size_t const len) {
    mem_img_t const *const img = (mem_img_t const *)ctx;
    if ((offset > img->size) || (len > (size_t)(img->size - offset))) {
        return false;
    }
    memcpy(buf, img->data + offset, len);
    return true;
}

typedef struct {
    uint32_t words[2048];
    uint32_t count;
} word_buf_t;

static void wb_write(void *const ctx, uint32_t const word) {
    word_buf_t *const wb = (word_buf_t *)ctx;
    assert(wb->count < 2048u);
    wb->words[wb->count++] = word;
}

static uint32_t get_bit(word_buf_t const *const wb, uint32_t const pos) {
    return (wb->words[pos >> 5] >> (pos & 31u)) & 1u;
}

/* Decode 8E1 bitstream from ACIA perspective; fail on any parity/framing error. */
static size_t acia_decode(word_buf_t const *const wb, uint32_t const bit_len,
                          uint8_t *const out, size_t const max_out) {
    size_t n = 0;
    uint32_t pos = 0;
    while (pos < bit_len) {
        if (get_bit(wb, pos) == 1u) {
            pos++;
            continue;
        }
        if ((pos + 11u) > bit_len) {
            fprintf(stderr, "Truncated frame at bit %u\n", pos);
            exit(2);
        }
        uint8_t b = 0, par = 0;
        for (uint32_t i = 0; i < 8u; i++) {
            uint32_t bit = get_bit(wb, pos + 1u + i);
            b |= (uint8_t)(bit << i);
            par ^= (uint8_t)bit;
        }
        if (get_bit(wb, pos + 9u) != par) {
            fprintf(stderr, "Parity error at bit %u\n", pos);
            exit(3);
        }
        if (get_bit(wb, pos + 10u) != 1u) {
            fprintf(stderr, "Framing error at bit %u\n", pos);
            exit(4);
        }
        assert(n < max_out);
        out[n++] = b;
        pos += 11u;
    }
    return n;
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "Usage: %s <img.65d> <expect_8inch> <expect_tracks> <out_dir>\n", argv[0]);
        return 1;
    }
    int const exp_8 = atoi(argv[2]);
    int const exp_tracks = atoi(argv[3]);
    char const *const out_dir = argv[4];

    FILE *f = fopen(argv[1], "rb");
    assert(f != NULL);
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    assert(sz > 0);
    uint8_t *buf = malloc((size_t)sz);
    assert(buf != NULL);
    assert(fread(buf, 1, (size_t)sz, f) == (size_t)sz);
    fclose(f);

    mem_img_t mi = { buf, (uint32_t)sz };
    osi_geom_t g;
    if (!osi_disk_detect_geom(argv[1], (uint32_t)sz, mem_read_at, &mi, -1, 0u, &g)) {
        fprintf(stderr, "osi_disk_detect_geom failed\n");
        return 5;
    }
    if ((g.is_8inch ? 1 : 0) != exp_8 || g.tracks != (uint8_t)exp_tracks || g.sides != 1u) {
        fprintf(stderr, "Unexpected geom: 8inch=%d tracks=%u sides=%u\n",
                g.is_8inch, g.tracks, g.sides);
        return 6;
    }

    uint8_t decoded[4096];
    for (uint8_t trk = 0; trk < g.tracks; trk++) {
        word_buf_t wb;
        memset(&wb, 0, sizeof wb);
        osi_encode_stats_t st;
        uint32_t off = osi_disk_track_offset(&g, trk, 0u);
        assert(osi_disk_encode_track(&g, trk, mem_read_at, &mi, off, wb_write, &wb, &st));
        if (st.truncated) {
            fprintf(stderr, "Track %u truncated during 8E1 encoding\n", trk);
            return 7;
        }
        if (trk == 0u) {
            assert(st.kind == OSI_TRK_BLANK);
            continue;
        }
        assert(st.kind == OSI_TRK_OS65D);
        size_t n = acia_decode(&wb, g.bit_track_len, decoded, sizeof decoded);
        assert(n >= 4u);
        assert(decoded[0] == 0x43u && decoded[1] == 0x57u
               && decoded[2] == osi_to_bcd(trk) && decoded[3] == 0x58u);

        char path[512];
        snprintf(path, sizeof path, "%s/trk_%02u.bin", out_dir, trk);
        FILE *tf = fopen(path, "wb");
        assert(tf != NULL);
        assert(fwrite(decoded, 1, n, tf) == n);
        fclose(tf);
    }

    free(buf);
    return 0;
}
"""


@pytest.mark.parametrize(
    ("fmt", "exp_8", "exp_tracks"),
    [
        (os65d.FMT_525, 0, 40),
        (os65d.FMT_8, 1, 77),
    ],
)
def test_end_to_end_firmware_osi_disk_and_6502(
    tmp_path: Path, fmt: os65d.DiskFormat, exp_8: int, exp_tracks: int
) -> None:
    """Full round-trip: .lod -> .xqt -> .65d -> firmware osi_disk.c 8E1 -> ACIA -> OS-65D LOAD+XQT -> 6502."""
    # Compile the C verifier against the real firmware osi_disk.c
    src_c = tmp_path / "verify_osi.c"
    exe = tmp_path / "verify_osi"
    src_c.write_text(_C_VERIFIER_SRC, encoding="ascii")
    fw_src = REPO_ROOT / "fpga" / "firmware" / "c1p_floppy" / "src"
    subprocess.run(
        [
            "gcc",
            "-Wall",
            "-Wextra",
            f"-I{fw_src}",
            str(fw_src / "osi_disk.c"),
            str(src_c),
            "-o",
            str(exe),
        ],
        check=True,
    )

    # Create two real 6502 .lod programs:
    #  1) PROG1: multi-segment (ZP $0040 + code at $0300, ~2.5 KB -> multi-track on 5.25")
    code1 = bytearray([
        0xA5, 0x40,        # LDA $40  (loaded from ZP segment = $7B)
        0x8D, 0x80, 0x02,  # STA $0280
        0xAD, 0xFF, 0x0C,  # LDA $0CFF (last byte of 2560-byte data tail = $E7)
        0x8D, 0x81, 0x02,  # STA $0281
        0x60,              # RTS
    ])
    code1.extend(bytes((i * 17) & 0xFF for i in range(0x0A00 - len(code1))))
    code1[-1] = 0xE7  # at $0300 + $09FF = $0CFF
    lod1 = make_lod([(0x0040, b"\x7B"), (0x0300, bytes(code1))], entry=0x0300)

    #  2) BIGOV: large overlapping program ($2800-$45FF) exercising staged relocation!
    ov_data = bytearray((i * 31 + 7) & 0xFF for i in range(0x1E00))
    ov_data[0:6] = bytes([0xA9, 0x99, 0x8D, 0x82, 0x02, 0x60])  # LDA #$99; STA $0282; RTS
    lod2 = make_lod([(0x2800, bytes(ov_data))], entry=0x2800)

    xqt1 = lod_to_xqt.build_xqt(lod_to_xqt.parse_lod(lod1), fmt)
    xqt2 = lod_to_xqt.build_xqt(lod_to_xqt.parse_lod(lod2), fmt)
    assert xqt2.staged_at is not None

    disk_res = mk_os65d_disk.build_os65d_disk(
        [
            mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("PROG1"), xqt1.data, "p1", is_xqt=True),
            mk_os65d_disk.DiskFileInput(os65d.normalize_os65d_name("BIGOV"), xqt2.data, "p2", is_xqt=True),
        ],
        fmt,
    )
    img_path = tmp_path / f"diskb_{fmt.name}.65d"
    img_path.write_bytes(disk_res.image)

    # Run firmware osi_disk.c encoder + ACIA 8E1 decoder on every track
    decoded_dir = tmp_path / f"dec_{fmt.name}"
    decoded_dir.mkdir()
    subprocess.run(
        [str(exe), str(img_path), str(exp_8), str(exp_tracks), str(decoded_dir)],
        check=True,
    )

    # Reconstruct directory strictly from the ACIA-decoded bitstream of dir_track!
    dir_stream = (decoded_dir / f"trk_{fmt.dir_track:02d}.bin").read_bytes()
    dir_secs = os65d.extract_track_sectors(
        dir_stream, fmt.dir_track, max_pages=15 if fmt.is_8inch else 9
    )
    assert 1 in dir_secs and 2 in dir_secs

    def acia_load_and_xqt(filename: str) -> FlatCpu6502:
        # FNDFL lookup in ACIA-decoded directory sectors
        target = filename.encode("ascii").ljust(6, b" ")
        found: tuple[int, int] | None = None
        for sn in (1, 2):
            for i in range(0, 256, 8):
                if dir_secs[sn][i : i + 6] == target:
                    found = (
                        os65d.from_bcd(dir_secs[sn][i + 6]),
                        os65d.from_bcd(dir_secs[sn][i + 7]),
                    )
                    break
        assert found is not None, f"{filename} not found in ACIA-decoded directory"
        first_trk, last_trk = found

        # OS-65D LOAD: read Track first_trk Sector 1 into load_base, read track count at load_base+4,
        # then read remaining tracks checking track <= last_trk (no Error D!).
        buf = bytearray()
        trk = first_trk
        trk_stream = (decoded_dir / f"trk_{trk:02d}.bin").read_bytes()
        secs = os65d.extract_track_sectors(trk_stream, trk, max_pages=15 if fmt.is_8inch else 9)
        assert 1 in secs and len(secs[1]) == fmt.track_payload_bytes
        buf.extend(secs[1])
        tracks_to_read = buf[4]
        assert tracks_to_read >= 1
        for _ in range(tracks_to_read - 1):
            trk += 1
            assert trk <= last_trk, "OS-65D Error D: read past end of named file"
            trk_stream = (decoded_dir / f"trk_{trk:02d}.bin").read_bytes()
            secs = os65d.extract_track_sectors(trk_stream, trk, max_pages=15 if fmt.is_8inch else 9)
            assert 1 in secs and len(secs[1]) == fmt.track_payload_bytes
            buf.extend(secs[1])

        cpu, _ = simulate_os65d_xqt(bytes(buf), fmt)
        return cpu

    cpu1 = acia_load_and_xqt("PROG1")
    assert cpu1.pc == 0x2A51
    assert cpu1.ram[0x0280] == 0x7B
    assert cpu1.ram[0x0281] == 0xE7

    cpu2 = acia_load_and_xqt("BIGOV")
    assert cpu2.pc == 0x2A51
    assert cpu2.ram[0x0282] == 0x99
    assert bytes(cpu2.ram[0x2800 : 0x2800 + len(ov_data)]) == bytes(ov_data)
