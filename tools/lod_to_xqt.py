#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""Convert an OSI Challenger 1P 65V monitor .lod file to an OS-65D XQT executable.

OSI .lod files are ASCII command streams for the 65V machine monitor (.XXXX/ to
set a load address, one hex byte per line, optional additional .XXXX/ segments,
and .XXXXG to start execution).

OS-65D's XQT command loads a named file into the OS-65D workspace ($3279 on
5.25" mini-floppies, $3179 on 8" floppies), reads the track count from byte +4
($327D / $317D), and jumps to $327E ($317E on 8").

This tool wraps the parsed .lod segments in a small, zero-page-clean 6502
relocator stub so programs targeting arbitrary C1P RAM addresses (including low
RAM $0000-$3278 or regions overlapping $3279+) unpack cleanly and start via
OS-65D's XQT command.
"""

from __future__ import annotations

import argparse
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

try:
    from os65d import DiskFormat, get_format
except ImportError:  # pragma: no cover - when imported as tools.lod_to_xqt
    from tools.os65d import DiskFormat, get_format


@dataclass(frozen=True)
class LodSegment:
    """One contiguous memory block from a .lod file."""

    addr: int
    data: bytes

    @property
    def end(self) -> int:
        return self.addr + len(self.data)


@dataclass(frozen=True)
class LodProgram:
    """Parsed contents of an OSI 65V monitor .lod file (single- or two-stage)."""

    segments: tuple[LodSegment, ...]
    entry: int | None
    stage2_format: str | None = None  # None, "mos-hex", or "osi-binary"
    stage1_entry: int | None = None


@dataclass(frozen=True)
class XqtBuildResult:
    """Generated OS-65D XQT file bytes and layout metadata."""

    data: bytes
    tracks: int
    entry: int
    staged_at: int | None
    segments: tuple[LodSegment, ...]
    warnings: tuple[str, ...]
    stage2_format: str | None = None


# ---- Minimal symbolic 6502 assembler (used only for the unpacker stubs) -----

_IMP_OPS = {
    "SEI": 0x78,
    "CLD": 0xD8,
    "RTS": 0x60,
}

_IMM_OPS = {
    "LDA": 0xA9,
}

_ABS_OPS = {
    "LDA": 0xAD,
    "STA": 0x8D,
    "ORA": 0x0D,
    "INC": 0xEE,
    "DEC": 0xCE,
    "JSR": 0x20,
    "JMP": 0x4C,
}

_REL_OPS = {
    "BEQ": 0xF0,
    "BNE": 0xD0,
}


def _assemble_6502(origin: int, items: Sequence[tuple]) -> tuple[bytes, dict[str, int]]:
    """Two-pass assembler for the tiny relocator stubs.

    Each item in `items` is one of:
      ("LABEL", name)
      ("OP", mnemonic)                      # implied (1 byte)
      ("IMM", mnemonic, value)              # immediate (2 bytes)
      ("ABS", mnemonic, target, offset)     # absolute (3 bytes), target is label or int
      ("REL", mnemonic, label)              # relative branch (2 bytes)
      ("BYTE", value)                       # raw byte
    """
    labels: dict[str, int] = {}
    pc = origin
    for item in items:
        kind = item[0]
        if kind == "LABEL":
            name = item[1]
            if name in labels:
                raise ValueError(f"Duplicate label {name!r}")
            labels[name] = pc
        elif kind == "OP":
            pc += 1
        elif kind == "IMM":
            pc += 2
        elif kind == "ABS":
            pc += 3
        elif kind == "REL":
            pc += 2
        elif kind == "BYTE":
            pc += 1
        else:
            raise ValueError(f"Unknown asm item kind {kind!r}")

    out = bytearray()
    pc = origin
    for item in items:
        kind = item[0]
        if kind == "LABEL":
            continue
        if kind == "OP":
            out.append(_IMP_OPS[item[1]])
            pc += 1
        elif kind == "IMM":
            out.append(_IMM_OPS[item[1]])
            out.append(item[2] & 0xFF)
            pc += 2
        elif kind == "ABS":
            _, mnem, target, offset = item
            addr = (labels[target] if isinstance(target, str) else int(target)) + offset
            if not (0 <= addr <= 0xFFFF):
                raise ValueError(f"Address out of range: 0x{addr:X}")
            out.append(_ABS_OPS[mnem])
            out.append(addr & 0xFF)
            out.append((addr >> 8) & 0xFF)
            pc += 3
        elif kind == "REL":
            _, mnem, target = item
            addr = labels[target]
            disp = addr - (pc + 2)
            if not (-128 <= disp <= 127):
                raise ValueError(f"Branch to {target!r} out of range ({disp})")
            out.append(_REL_OPS[mnem])
            out.append(disp & 0xFF)
            pc += 2
        elif kind == "BYTE":
            out.append(item[1] & 0xFF)
            pc += 1
    return bytes(out), labels


def _assemble_unpacker(origin: int, entry_addr: int) -> bytes:
    """Assemble the zero-page-clean segment unpacker at `origin`.

    Clears C1P cassette LOAD/SAVE flags ($0203/$0205) *before* unpacking so
    programs that do not overwrite $0203/$0205 (e.g. Sargon II, OSI Chess) get
    keyboard/screen I/O instead of leftover Disk BASIC bytes, while programs
    that do load into $0200-$02FF overwrite those addresses with their own data.

    The packed segment table starts immediately after the returned code bytes:
      repeated: [len_lo, len_hi, dst_lo, dst_hi, data[len]]
      terminator: [0x00, 0x00]
    """
    program = [
        ("LABEL", "start"),
        ("OP", "SEI"),
        ("OP", "CLD"),
        ("IMM", "LDA", 0x00),
        ("ABS", "STA", 0x0203, 0),  # clear C1P cassette LOAD flag
        ("ABS", "STA", 0x0205, 0),  # clear C1P cassette SAVE flag
        ("LABEL", "next_seg"),
        ("ABS", "JSR", "get_byte", 0),
        ("ABS", "STA", "len_lo", 0),
        ("ABS", "JSR", "get_byte", 0),
        ("ABS", "STA", "len_hi", 0),
        ("ABS", "ORA", "len_lo", 0),
        ("REL", "BEQ", "done"),
        ("ABS", "JSR", "get_byte", 0),
        ("ABS", "STA", "put_op", 1),
        ("ABS", "JSR", "get_byte", 0),
        ("ABS", "STA", "put_op", 2),
        ("LABEL", "copy_loop"),
        ("ABS", "JSR", "get_byte", 0),
        ("LABEL", "put_op"),
        ("ABS", "STA", 0x0000, 0),
        ("ABS", "INC", "put_op", 1),
        ("REL", "BNE", "no_dst_carry"),
        ("ABS", "INC", "put_op", 2),
        ("LABEL", "no_dst_carry"),
        ("ABS", "LDA", "len_lo", 0),
        ("REL", "BNE", "dec_lo"),
        ("ABS", "DEC", "len_hi", 0),
        ("LABEL", "dec_lo"),
        ("ABS", "DEC", "len_lo", 0),
        ("ABS", "LDA", "len_lo", 0),
        ("ABS", "ORA", "len_hi", 0),
        ("REL", "BNE", "copy_loop"),
        ("REL", "BEQ", "next_seg"),
        ("LABEL", "get_byte"),
        ("LABEL", "get_op"),
        ("ABS", "LDA", "table", 0),
        ("ABS", "INC", "get_op", 1),
        ("REL", "BNE", "get_ret"),
        ("ABS", "INC", "get_op", 2),
        ("LABEL", "get_ret"),
        ("OP", "RTS"),
        ("LABEL", "done"),
        ("ABS", "JMP", entry_addr, 0),
        ("LABEL", "len_lo"),
        ("BYTE", 0),
        ("LABEL", "len_hi"),
        ("BYTE", 0),
        ("LABEL", "table"),
    ]
    code, _ = _assemble_6502(origin, program)
    return code


def _assemble_stage_copy(
    origin: int, src_addr: int, dst_addr: int, count: int, backwards: bool
) -> bytes:
    """Assemble a prologue that copies `count` bytes from src_addr to dst_addr and jumps to dst_addr."""
    if not (1 <= count <= 0xFFFF):
        raise ValueError(f"Invalid stage copy count {count}")

    if backwards:
        src_init = src_addr + count - 1
        dst_init = dst_addr + count - 1
        program = [
            ("LABEL", "start"),
            ("OP", "SEI"),
            ("OP", "CLD"),
            ("LABEL", "loop"),
            ("LABEL", "src_op"),
            ("ABS", "LDA", src_init, 0),
            ("LABEL", "dst_op"),
            ("ABS", "STA", dst_init, 0),
            ("ABS", "LDA", "src_op", 1),
            ("REL", "BNE", "dec_src_lo"),
            ("ABS", "DEC", "src_op", 2),
            ("LABEL", "dec_src_lo"),
            ("ABS", "DEC", "src_op", 1),
            ("ABS", "LDA", "dst_op", 1),
            ("REL", "BNE", "dec_dst_lo"),
            ("ABS", "DEC", "dst_op", 2),
            ("LABEL", "dec_dst_lo"),
            ("ABS", "DEC", "dst_op", 1),
            ("ABS", "LDA", "cnt_lo", 0),
            ("REL", "BNE", "dec_cnt_lo"),
            ("ABS", "DEC", "cnt_hi", 0),
            ("LABEL", "dec_cnt_lo"),
            ("ABS", "DEC", "cnt_lo", 0),
            ("ABS", "LDA", "cnt_lo", 0),
            ("ABS", "ORA", "cnt_hi", 0),
            ("REL", "BNE", "loop"),
            ("ABS", "JMP", dst_addr, 0),
            ("LABEL", "cnt_lo"),
            ("BYTE", count & 0xFF),
            ("LABEL", "cnt_hi"),
            ("BYTE", (count >> 8) & 0xFF),
        ]
    else:
        program = [
            ("LABEL", "start"),
            ("OP", "SEI"),
            ("OP", "CLD"),
            ("LABEL", "loop"),
            ("LABEL", "src_op"),
            ("ABS", "LDA", src_addr, 0),
            ("LABEL", "dst_op"),
            ("ABS", "STA", dst_addr, 0),
            ("ABS", "INC", "src_op", 1),
            ("REL", "BNE", "no_src_carry"),
            ("ABS", "INC", "src_op", 2),
            ("LABEL", "no_src_carry"),
            ("ABS", "INC", "dst_op", 1),
            ("REL", "BNE", "no_dst_carry"),
            ("ABS", "INC", "dst_op", 2),
            ("LABEL", "no_dst_carry"),
            ("ABS", "LDA", "cnt_lo", 0),
            ("REL", "BNE", "dec_cnt_lo"),
            ("ABS", "DEC", "cnt_hi", 0),
            ("LABEL", "dec_cnt_lo"),
            ("ABS", "DEC", "cnt_lo", 0),
            ("ABS", "LDA", "cnt_lo", 0),
            ("ABS", "ORA", "cnt_hi", 0),
            ("REL", "BNE", "loop"),
            ("ABS", "JMP", dst_addr, 0),
            ("LABEL", "cnt_lo"),
            ("BYTE", count & 0xFF),
            ("LABEL", "cnt_hi"),
            ("BYTE", (count >> 8) & 0xFF),
        ]

    code, _ = _assemble_6502(origin, program)
    return code


# ---- OSI 65V Monitor .lod + Stage-2 (MOS-hex / OSI-binary) parser -----------

_HEX_BYTE_VALS: dict[int, int] = {}
for _d in range(10):
    _HEX_BYTE_VALS[ord("0") + _d] = _d
for _d in range(6):
    _HEX_BYTE_VALS[ord("A") + _d] = 10 + _d
    _HEX_BYTE_VALS[ord("a") + _d] = 10 + _d


def _coalesce_mem(mem: dict[int, int]) -> tuple[LodSegment, ...]:
    if not mem:
        raise ValueError("No memory data found in .lod file")
    sorted_addrs = sorted(mem.keys())
    segments: list[LodSegment] = []
    seg_start = sorted_addrs[0]
    seg_buf = bytearray([mem[seg_start]])
    prev = seg_start
    for a in sorted_addrs[1:]:
        if a == prev + 1:
            seg_buf.append(mem[a])
        else:
            segments.append(LodSegment(seg_start, bytes(seg_buf)))
            seg_start = a
            seg_buf = bytearray([mem[a]])
        prev = a
    segments.append(LodSegment(seg_start, bytes(seg_buf)))
    return tuple(segments)


def _probe_mos_hex_first_record(s2: bytes) -> bool:
    """Return True if the first ';' record in `s2` is a valid checksummed MOS-hex record."""
    idx = s2.find(b";")
    if idx < 0 or idx + 11 > len(s2):
        return False
    # Check LL AAAA are ASCII hex digits
    if not all(b in _HEX_BYTE_VALS for b in s2[idx + 1 : idx + 7]):
        return False
    n = int(s2[idx + 1 : idx + 3].decode("ascii"), 16)
    rec_end = idx + 7 + 2 * n + 4
    if rec_end > len(s2):
        return False
    if not all(b in _HEX_BYTE_VALS for b in s2[idx + 7 : rec_end]):
        return False
    hi = int(s2[idx + 3 : idx + 5].decode("ascii"), 16)
    lo = int(s2[idx + 5 : idx + 7].decode("ascii"), 16)
    data = bytes.fromhex(s2[idx + 7 : idx + 7 + 2 * n].decode("ascii"))
    chk = int(s2[idx + 7 + 2 * n : rec_end].decode("ascii"), 16)
    return ((n + hi + lo + sum(data)) & 0xFFFF) == chk


def _probe_osi_binary_first_record(s2: bytes) -> bool:
    """Return True if the first ';' record in `s2` is a valid checksummed OSI-binary record."""
    idx = s2.find(b";")
    if idx < 0 or idx + 6 > len(s2):
        return False
    n = s2[idx + 1]
    rec_end = idx + 4 + n + 2
    if rec_end > len(s2):
        return False
    hi = s2[idx + 2]
    lo = s2[idx + 3]
    data = s2[idx + 4 : idx + 4 + n]
    chk = (s2[idx + 4 + n] << 8) | s2[idx + 5 + n]
    return ((n + hi + lo + sum(data)) & 0xFFFF) == chk


def _parse_mos_hex_stage2(
    s2: bytes, stage1_addrs: set[int], stage1_entry: int | None
) -> tuple[dict[int, int], int | None]:
    """Parse MOS Technology ASCII hex records (;LLAAAA<hex>CCCC) and $AAAA jump."""
    text = s2.replace(b"\x00", b"").replace(b"\r\n", b"\n").replace(b"\r", b"\n").decode("latin-1")
    mem: dict[int, int] = {}
    entry: int | None = None
    rec_count = 0

    for line_no, raw_line in enumerate(text.split("\n"), start=1):
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith(";"):
            if len(line) < 11:
                raise ValueError(f"Stage-2 MOS-hex line {line_no}: record too short")
            n = int(line[1:3], 16)
            hi = int(line[3:5], 16)
            lo = int(line[5:7], 16)
            addr = (hi << 8) | lo
            if n == 0:
                # Standard MOS Technology end-of-file record count (;00<count><chk>)
                if len(line) >= 11:
                    chk = int(line[7:11], 16)
                    if ((hi + lo) & 0xFFFF) != chk:
                        raise ValueError(
                            f"Stage-2 MOS-hex line {line_no}: EOF checksum mismatch "
                            f"(got ${chk:04X}, expected ${(hi + lo) & 0xFFFF:04X})"
                        )
                continue
            expected_len = 7 + 2 * n + 4
            if len(line) < expected_len:
                raise ValueError(
                    f"Stage-2 MOS-hex line {line_no}: truncated record at ${addr:04X}"
                )
            data = bytes.fromhex(line[7 : 7 + 2 * n])
            chk = int(line[7 + 2 * n : expected_len], 16)
            calc = (n + hi + lo + sum(data)) & 0xFFFF
            if chk != calc:
                raise ValueError(
                    f"Stage-2 MOS-hex line {line_no}: checksum mismatch at ${addr:04X} "
                    f"(got ${chk:04X}, expected ${calc:04X})"
                )
            for k, b in enumerate(data):
                mem[(addr + k) & 0xFFFF] = b
            rec_count += 1
        elif line.startswith("$"):
            if len(line) < 5:
                raise ValueError(f"Stage-2 MOS-hex line {line_no}: truncated '$' jump address")
            jaddr = int(line[1:5], 16)
            if jaddr != stage1_entry and jaddr not in stage1_addrs:
                entry = jaddr
        else:
            # Ignore trailing monitor 'G' if present after $AAAA
            if entry is not None and line.upper() == "G":
                break
            raise ValueError(
                f"Stage-2 MOS-hex line {line_no}: unexpected line {line[:24]!r}"
            )

    if rec_count == 0 or not mem:
        raise ValueError("Stage-2 MOS-hex section contained no data records")
    return mem, entry


def _parse_osi_binary_stage2(
    s2: bytes, stage1_addrs: set[int], stage1_entry: int | None
) -> tuple[dict[int, int], int | None]:
    """Parse OSI Fast Binary records (; <len> <hi> <lo> <raw> <chk_hi> <chk_lo>) and $<hi><lo>."""
    mem: dict[int, int] = {}
    entry: int | None = None
    rec_count = 0
    i = 0
    total = len(s2)

    while i < total:
        ch = s2[i]
        i += 1
        if ch == 0x3B:  # ';' record start
            if i + 5 > total:
                raise ValueError(
                    f"Stage-2 OSI-binary offset {i - 1}: truncated record header"
                )
            n = s2[i]
            hi = s2[i + 1]
            lo = s2[i + 2]
            i += 3
            if i + n + 2 > total:
                raise ValueError(
                    f"Stage-2 OSI-binary offset {i - 4}: truncated {n}-byte record "
                    f"at ${(hi << 8) | lo:04X}"
                )
            addr = (hi << 8) | lo
            data = s2[i : i + n]
            i += n
            chk = (s2[i] << 8) | s2[i + 1]
            i += 2
            calc = (n + hi + lo + sum(data)) & 0xFFFF
            if chk != calc:
                raise ValueError(
                    f"Stage-2 OSI-binary record #{rec_count + 1} at ${addr:04X}: "
                    f"checksum mismatch (got ${chk:04X}, expected ${calc:04X})"
                )
            for k, b in enumerate(data):
                mem[(addr + k) & 0xFFFF] = b
            rec_count += 1
        elif ch == 0x24:  # '$' jump address (2 raw big-endian bytes)
            if i + 2 > total:
                raise ValueError(
                    f"Stage-2 OSI-binary offset {i - 1}: truncated '$' jump address"
                )
            jaddr = (s2[i] << 8) | s2[i + 1]
            i += 2
            # Some OSI tapes (e.g. OSIChessOrigC1) emit a mid-stream jump back into the
            # Stage-1 loader ($0F00) between zero-page and main-RAM blocks; keep reading
            # if more ';' records follow.
            if (jaddr == stage1_entry or jaddr in stage1_addrs) and b";" in s2[i:]:
                continue
            entry = jaddr
            break
        else:
            # Real $0F00 binary loaders ignore inter-record CR/LF/NUL/sync bytes until ';' or '$'.
            continue

    if rec_count == 0 or not mem:
        raise ValueError("Stage-2 OSI-binary section contained no data records")
    return mem, entry


def parse_lod_bytes(raw: bytes) -> LodProgram:
    """Parse an OSI 65V monitor .lod file (single-stage or two-stage MOS-hex/OSI-binary)."""
    mem: dict[int, int] = {}
    mode = "ADDR"  # "ADDR" or "DATA"
    addr = 0
    addr_digits = 0
    data_val = 0
    data_digits = 0
    entry: int | None = None
    saw_any_command = False
    stage2_offset: int | None = None
    line_no = 1
    at_line_start = True

    def commit_byte() -> None:
        nonlocal addr, data_val, data_digits
        if data_digits > 0:
            mem[addr & 0xFFFF] = data_val & 0xFF
            addr = (addr + 1) & 0xFFFF
            data_val = 0
            data_digits = 0

    i = 0
    n = len(raw)
    while i < n:
        b = raw[i]
        i += 1

        if b == 0x00:
            continue

        if b in (0x0D, 0x0A):  # CR or LF
            if mode == "DATA":
                commit_byte()
            if b == 0x0D and i < n and raw[i] == 0x0A:
                i += 1
            line_no += 1
            at_line_start = True
            continue

        if b in (0x20, 0x09):  # space or tab
            if mode == "DATA":
                commit_byte()
            continue

        # Allow an optional leading 65V monitor 'L' (Load) command before any address.
        if not saw_any_command and at_line_start and b in (ord("L"), ord("l")):
            at_line_start = False
            continue

        at_line_start = False

        if b == ord("."):
            if mode == "DATA":
                commit_byte()
            mode = "ADDR"
            addr = 0
            addr_digits = 0
            saw_any_command = True
            continue

        if b == ord("/"):
            if mode == "ADDR":
                if addr_digits == 0:
                    raise ValueError(
                        f"Line {line_no}: '/' without preceding hex address"
                    )
                mode = "DATA"
                data_val = 0
                data_digits = 0
                saw_any_command = True
            else:
                commit_byte()
            continue

        if b in (ord("G"), ord("g")):
            if mode == "DATA":
                commit_byte()
            if mode == "ADDR" and addr_digits == 0 and not saw_any_command:
                raise ValueError(f"Line {line_no}: 'G' without preceding address")
            entry = addr & 0xFFFF
            stage2_offset = i
            break

        if b in _HEX_BYTE_VALS:
            nib = _HEX_BYTE_VALS[b]
            saw_any_command = True
            if mode == "ADDR":
                addr = ((addr << 4) | nib) & 0xFFFF
                addr_digits += 1
            else:
                data_val = ((data_val << 4) | nib) & 0xFF
                data_digits += 1
                if data_digits == 2 and i < n and raw[i] in _HEX_BYTE_VALS:
                    commit_byte()
            continue

        raise ValueError(
            f"Line {line_no}: unexpected character {chr(b)!r} in .lod input"
        )

    if stage2_offset is None and mode == "DATA":
        commit_byte()

    if not mem:
        raise ValueError("No memory data found in .lod file")

    # Detect and decode Stage-2 payload following .XXXXG (if present).
    if stage2_offset is not None:
        trailing = raw[stage2_offset:]
        stripped = trailing.lstrip(b"\r\n\x00 \t")
        if stripped:
            stage1_addrs = set(mem.keys())
            if _probe_mos_hex_first_record(stripped):
                s2_mem, s2_entry = _parse_mos_hex_stage2(stripped, stage1_addrs, entry)
                return LodProgram(
                    segments=_coalesce_mem(s2_mem),
                    entry=s2_entry,
                    stage2_format="mos-hex",
                    stage1_entry=entry,
                )
            if _probe_osi_binary_first_record(stripped):
                s2_mem, s2_entry = _parse_osi_binary_stage2(stripped, stage1_addrs, entry)
                return LodProgram(
                    segments=_coalesce_mem(s2_mem),
                    entry=s2_entry,
                    stage2_format="osi-binary",
                    stage1_entry=entry,
                )
            raise ValueError(
                f"Unrecognized Stage-2 data ({len(stripped)} bytes) after .{(entry or 0):04X}G "
                "(expected MOS-hex or OSI-binary ';' records)"
            )

    return LodProgram(segments=_coalesce_mem(mem), entry=entry)


def parse_lod(text: str) -> LodProgram:
    """Parse an OSI 65V Machine Monitor .lod text stream."""
    return parse_lod_bytes(text.encode("latin-1"))


# ---- Packing, overlap detection, and XQT builder ----------------------------

def _pack_segments(segments: Sequence[LodSegment]) -> bytes:
    """Encode segments as [len_lo, len_hi, dst_lo, dst_hi, data...], ending with 0x0000."""
    out = bytearray()
    for seg in segments:
        length = len(seg.data)
        if not (1 <= length <= 0xFFFF):
            raise ValueError(f"Segment at 0x{seg.addr:04X} has unsupported length {length}")
        out.append(length & 0xFF)
        out.append((length >> 8) & 0xFF)
        out.append(seg.addr & 0xFF)
        out.append((seg.addr >> 8) & 0xFF)
        out.extend(seg.data)
    out.extend(b"\x00\x00")
    return bytes(out)


def _ranges_overlap(a_start: int, a_end: int, b_start: int, b_end: int) -> bool:
    return a_start < b_end and b_start < a_end


def _find_stage_address(
    segments: Sequence[LodSegment],
    payload_len: int,
    exec_base: int,
    prologue_len: int,
    ram_top: int,
    *,
    prefer_above: int | None = None,
    require_below: int | None = None,
) -> int | None:
    """Find the highest free RAM start address for staging `payload_len` bytes.

    The chosen range [addr, addr + payload_len) is guaranteed disjoint from all
    destination segments and from [exec_base, exec_base + prologue_len).
    """
    min_addr = 0x0200
    max_end = ram_top
    if require_below is not None:
        max_end = min(max_end, require_below)

    blocked: list[tuple[int, int]] = [(exec_base, exec_base + prologue_len)]
    for seg in segments:
        blocked.append((seg.addr, seg.end))
    blocked.sort()

    # Merge blocked intervals
    merged: list[tuple[int, int]] = []
    for s, e in blocked:
        if merged and s <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], e))
        else:
            merged.append((s, e))

    # Build free intervals within [min_addr, max_end)
    free_gaps: list[tuple[int, int]] = []
    cursor = min_addr
    for s, e in merged:
        if s > cursor:
            gap_end = min(s, max_end)
            if gap_end > cursor:
                free_gaps.append((cursor, gap_end))
        cursor = max(cursor, e)
        if cursor >= max_end:
            break
    if cursor < max_end:
        free_gaps.append((cursor, max_end))

    # Prefer the highest fitting gap
    for g_start, g_end in reversed(free_gaps):
        if prefer_above is not None:
            g_start = max(g_start, prefer_above)
        if g_end - g_start >= payload_len:
            return g_end - payload_len
    return None


def _check_segment_warnings(segments: Sequence[LodSegment]) -> list[str]:
    warnings: list[str] = []
    for seg in segments:
        if _ranges_overlap(seg.addr, seg.end, 0x0100, 0x0200):
            warnings.append(
                f"Segment 0x{seg.addr:04X}-0x{seg.end - 1:04X} writes into stack page $0100-$01FF"
            )
        if _ranges_overlap(seg.addr, seg.end, 0xA000, 0xC000):
            warnings.append(
                f"Segment 0x{seg.addr:04X}-0x{seg.end - 1:04X} targets BASIC ROM $A000-$BFFF"
            )
        if _ranges_overlap(seg.addr, seg.end, 0xC000, 0xD000):
            warnings.append(
                f"Segment 0x{seg.addr:04X}-0x{seg.end - 1:04X} targets I/O space $C000-$CFFF"
            )
        if _ranges_overlap(seg.addr, seg.end, 0xDF00, 0xE000) or _ranges_overlap(
            seg.addr, seg.end, 0xF000, 0xF800
        ):
            warnings.append(
                f"Segment 0x{seg.addr:04X}-0x{seg.end - 1:04X} targets C1P I/O registers"
            )
        if _ranges_overlap(seg.addr, seg.end, 0xF800, 0x10000):
            warnings.append(
                f"Segment 0x{seg.addr:04X}-0x{seg.end - 1:04X} targets Monitor ROM $F800-$FFFF"
            )
    return warnings


def build_xqt(
    program: LodProgram,
    fmt: DiskFormat,
    *,
    entry_override: int | None = None,
    ram_top: int = 0xA000,
) -> XqtBuildResult:
    """Build an OS-65D XQT binary image (starting with the 5-byte $3279/$3179 header)."""
    entry = entry_override if entry_override is not None else program.entry
    if entry is None:
        first_addr = program.segments[0].addr
        raise ValueError(
            "No execution address (.XXXXG) found in .lod file; "
            f"pass --entry 0x{first_addr:04X} (or the desired start address)"
        )
    if not (0 <= entry <= 0xFFFF):
        raise ValueError(f"Entry address out of 16-bit range: 0x{entry:X}")
    if ram_top <= fmt.exec_base or ram_top > 0x10000:
        raise ValueError(
            f"ram_top 0x{ram_top:04X} must be between 0x{fmt.exec_base + 1:04X} and 0x10000"
        )

    packed = _pack_segments(program.segments)
    direct_stub = _assemble_unpacker(fmt.exec_base, entry)
    direct_end = fmt.exec_base + len(direct_stub) + len(packed)

    overlaps_direct = any(
        _ranges_overlap(seg.addr, seg.end, fmt.exec_base, direct_end)
        for seg in program.segments
    )

    staged_at: int | None = None
    if not overlaps_direct:
        body = direct_stub + packed
    else:
        # Compute staged payload length (unpacker size is invariant to origin).
        payload_len = len(direct_stub) + len(packed)

        # Measure exact prologue lengths for backwards vs forwards stage copy.
        back_len = len(_assemble_stage_copy(fmt.exec_base, 0x4000, 0x8000, payload_len, True))
        fwd_len = len(_assemble_stage_copy(fmt.exec_base, 0x4000, 0x0400, payload_len, False))

        # Prefer high RAM (backwards copy, stage_addr > src_payload)
        stage_addr = _find_stage_address(
            program.segments,
            payload_len,
            fmt.exec_base,
            back_len,
            ram_top,
            prefer_above=fmt.exec_base + back_len + 1,
        )
        if stage_addr is not None:
            src_payload = fmt.exec_base + back_len
            prologue = _assemble_stage_copy(
                fmt.exec_base, src_payload, stage_addr, payload_len, backwards=True
            )
            assert len(prologue) == back_len
        else:
            # Fall back to low RAM (forwards copy, stage_addr < exec_base)
            stage_addr = _find_stage_address(
                program.segments,
                payload_len,
                fmt.exec_base,
                fwd_len,
                ram_top,
                require_below=fmt.exec_base,
            )
            if stage_addr is None:
                raise ValueError(
                    f"Program overlaps OS-65D workspace 0x{fmt.exec_base:04X}-0x{direct_end - 1:04X} "
                    f"and no free {payload_len}-byte staging window exists below 0x{ram_top:04X}"
                )
            src_payload = fmt.exec_base + fwd_len
            prologue = _assemble_stage_copy(
                fmt.exec_base, src_payload, stage_addr, payload_len, backwards=False
            )
            assert len(prologue) == fwd_len

        staged_stub = _assemble_unpacker(stage_addr, entry)
        assert len(staged_stub) == len(direct_stub)
        body = prologue + staged_stub + packed
        staged_at = stage_addr

    total_len = 5 + len(body)
    tracks = math.ceil(total_len / fmt.track_payload_bytes)
    if tracks > 255:
        raise ValueError(f"XQT image requires {tracks} tracks, exceeding OS-65D 1-byte limit")

    load_span_end = fmt.load_base + tracks * fmt.track_payload_bytes
    if load_span_end > ram_top:
        raise ValueError(
            f"OS-65D LOAD of {tracks} track(s) reaches 0x{load_span_end:04X}, "
            f"exceeding RAM top 0x{ram_top:04X}"
        )

    end_addr = (fmt.load_base + total_len) & 0xFFFF
    header = bytes(
        [
            fmt.exec_base & 0xFF,
            (fmt.exec_base >> 8) & 0xFF,
            end_addr & 0xFF,
            (end_addr >> 8) & 0xFF,
            tracks,
        ]
    )
    xqt_bytes = header + body

    warnings = tuple(_check_segment_warnings(program.segments))
    return XqtBuildResult(
        data=xqt_bytes,
        tracks=tracks,
        entry=entry,
        staged_at=staged_at,
        segments=program.segments,
        warnings=warnings,
        stage2_format=program.stage2_format,
    )


def convert_lod_file(
    src_path: Path,
    fmt: DiskFormat,
    *,
    entry_override: int | None = None,
    ram_top: int = 0xA000,
) -> XqtBuildResult:
    """Read, parse, and convert a .lod file into an OS-65D XQT image."""
    raw = src_path.read_bytes()
    program = parse_lod_bytes(raw)
    return build_xqt(program, fmt, entry_override=entry_override, ram_top=ram_top)


def _parse_hex_addr(value: str) -> int:
    s = value.strip()
    if s.startswith("$"):
        s = "0x" + s[1:]
    try:
        addr = int(s, 16) if not s.lower().startswith("0x") else int(s, 16)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"Invalid hex address {value!r}") from exc
    if not (0 <= addr <= 0x10000):
        raise argparse.ArgumentTypeError(f"Address out of range: {value!r}")
    return addr


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Convert an OSI C1P 65V monitor .lod file to an OS-65D XQT executable."
    )
    parser.add_argument("input", type=Path, help="Input .lod file")
    parser.add_argument(
        "output",
        type=Path,
        nargs="?",
        help="Output .xqt file (default: input path with .xqt extension)",
    )
    parser.add_argument(
        "--format",
        default="525",
        choices=("525", "8"),
        help='Target OS-65D format: "525" ($3279/$327E, default) or "8" ($3179/$317E)',
    )
    parser.add_argument(
        "--entry",
        type=_parse_hex_addr,
        default=None,
        help="Execution entry address in hex (e.g. 0300 or 0x0300); overrides .XXXXG",
    )
    parser.add_argument(
        "--ram-top",
        type=_parse_hex_addr,
        default=0xA000,
        help="Exclusive upper RAM limit in hex for LOAD/staging (default: 0xA000 = 40 KB)",
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true", help="Print parsed segments and layout details"
    )
    args = parser.parse_args(argv)

    dst_path = args.output if args.output is not None else args.input.with_suffix(".xqt")
    if dst_path.resolve() == args.input.resolve():
        parser.error("output path must differ from input path")

    fmt = get_format(args.format)
    try:
        res = convert_lod_file(
            args.input, fmt, entry_override=args.entry, ram_top=args.ram_top
        )
        dst_path.write_bytes(res.data)
    except (OSError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    for warn in res.warnings:
        print(f"Warning: {warn}", file=sys.stderr)

    if args.verbose:
        print(f"Format:   OS-65D {fmt.name}\" (load ${fmt.load_base:04X}, XQT ${fmt.exec_base:04X})")
        if res.stage2_format is not None:
            print(f"Source:   two-stage .lod ({res.stage2_format} Stage 2)")
        else:
            print("Source:   single-stage 65V .lod")
        print(f"Entry:    ${res.entry:04X}")
        print(f"Segments: {len(res.segments)}")
        for idx, seg in enumerate(res.segments, start=1):
            print(
                f"  [{idx}] ${seg.addr:04X}-${seg.end - 1:04X} ({len(seg.data)} bytes)"
            )
        if res.staged_at is not None:
            print(f"Staging:  relocated unpacker to ${res.staged_at:04X} (workspace overlap)")
        else:
            print(f"Staging:  in-place at ${fmt.exec_base:04X}")

    print(
        f"Wrote {dst_path}: {len(res.data)} bytes "
        f"({res.tracks} OS-65D {fmt.name}\" track(s), entry ${res.entry:04X})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
