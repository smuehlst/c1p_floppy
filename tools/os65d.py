#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""Shared OS-65D disk format definitions, track builders, and directory helpers."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

TRACK_HDR_MAGIC = b"\x43\x57"
TRACK_TYPE_CODE = 0x58
SECTOR_HDR_MAGIC = 0x76
SECTOR_TRAILER = b"\x47\x53"

DIR_ENTRY_SIZE = 8
DIR_SECTORS = 2
DIR_SECTOR_PAGES = 1
MAX_DIR_ENTRIES = (DIR_SECTORS * DIR_SECTOR_PAGES * 256) // DIR_ENTRY_SIZE  # 64
EMPTY_DIR_ENTRY = b"######\x00\x00"  # OS-65D DIR/CREATE/DELETE check byte 0 == '#' (35)

# Supported 8" raw track sizes in c1p_floppy (osi_disk.c)
RAW_TRACK_SIZES_8 = (3584, 3328, 3840, 3072)


@dataclass(frozen=True)
class DiskFormat:
    """Geometry and OS-65D V3.x workspace parameters for 5.25" or 8" disks."""

    name: str
    is_8inch: bool
    raw_track_bytes: int
    file_pages: int
    dir_track: int
    load_base: int
    exec_base: int
    default_tracks: int
    min_tracks: int
    max_tracks: int

    @property
    def track_payload_bytes(self) -> int:
        return self.file_pages * 256


FMT_525 = DiskFormat(
    name="525",
    is_8inch=False,
    raw_track_bytes=2304,  # 0x0900 (9 pages)
    file_pages=8,          # 2,048 B/track for PUT/LOAD/XQT
    dir_track=12,          # Track 12, Sectors 1 & 2
    load_base=0x3279,      # 5-byte OS-65D header at $3279-$327D
    exec_base=0x327E,      # XQT entry point on mini-floppy OS-65D
    default_tracks=40,
    min_tracks=14,
    max_tracks=80,
)

FMT_8 = DiskFormat(
    name="8",
    is_8inch=True,
    raw_track_bytes=3584,  # 0x0E00 (14 pages, standard W_osi / c1p_floppy 8")
    file_pages=11,         # 2,816 B/track for PUT/LOAD/XQT
    dir_track=8,           # Track 8, Sectors 1 & 2
    load_base=0x3179,      # 5-byte OS-65D header at $3179-$317D
    exec_base=0x317E,      # XQT entry point on 8" OS-65D
    default_tracks=77,
    min_tracks=77,
    max_tracks=77,
)

FORMATS: dict[str, DiskFormat] = {
    "525": FMT_525,
    "5.25": FMT_525,
    "8": FMT_8,
    "8inch": FMT_8,
}


def get_format(name: str) -> DiskFormat:
    key = name.strip().lower()
    if key not in FORMATS:
        raise ValueError(f"Unsupported format {name!r}; expected '525' or '8'")
    return FORMATS[key]


def to_bcd(value: int) -> int:
    if not (0 <= value <= 99):
        raise ValueError(f"Track number {value} out of BCD range 0..99")
    return ((value // 10) << 4) | (value % 10)


def from_bcd(value: int) -> int:
    hi = (value >> 4) & 0x0F
    lo = value & 0x0F
    if hi > 9 or lo > 9:
        raise ValueError(f"Invalid BCD byte 0x{value:02X}")
    return hi * 10 + lo


def normalize_os65d_name(name: str) -> bytes:
    """Validate and encode a 1..6 character OS-65D directory filename (space-padded)."""
    cleaned = name.strip().upper()
    if not (1 <= len(cleaned) <= 6):
        raise ValueError(
            f"OS-65D filename {name!r} must be 1 to 6 characters (got {len(cleaned)})"
        )
    if not ("A" <= cleaned[0] <= "Z"):
        raise ValueError(
            f"OS-65D filename {name!r} must start with an ASCII letter A-Z"
        )
    for ch in cleaned:
        code = ord(ch)
        if code < 0x21 or code > 0x7E:
            raise ValueError(
                f"OS-65D filename {name!r} contains invalid character {ch!r} "
                "(spaces and non-ASCII characters are not allowed)"
            )
    return cleaned.encode("ascii").ljust(6, b" ")


def derive_os65d_name(path: Path) -> bytes:
    """Derive a valid 1..6 character OS-65D filename from a host file path."""
    stem = path.stem.upper()
    filtered = "".join(
        ch for ch in stem if ("A" <= ch <= "Z") or ("0" <= ch <= "9") or ch in "-*"
    )
    candidate = filtered[:6]
    if not candidate or not ("A" <= candidate[0] <= "Z"):
        raise ValueError(
            f"Cannot derive a valid OS-65D filename from {path.name!r} "
            "(must start with A-Z); specify an explicit name as NAME=path"
        )
    return normalize_os65d_name(candidate)


@dataclass(frozen=True)
class DirEntry:
    """One active 8-byte OS-65D directory entry."""

    name_bytes: bytes  # 6 bytes, uppercase ASCII space-padded
    first_track: int
    last_track: int

    @property
    def name(self) -> str:
        return self.name_bytes.decode("ascii").rstrip(" ")

    @property
    def track_count(self) -> int:
        return self.last_track - self.first_track + 1

    def encode(self) -> bytes:
        if len(self.name_bytes) != 6:
            raise ValueError("DirEntry name_bytes must be exactly 6 bytes")
        return self.name_bytes + bytes([to_bcd(self.first_track), to_bcd(self.last_track)])


def build_blank_track(fmt: DiskFormat) -> bytes:
    """Return a zero-filled track slot (used for Track 0 on Drive B)."""
    return bytes(fmt.raw_track_bytes)


def build_empty_track(track: int, fmt: DiskFormat) -> bytes:
    """Return an OS-65D initialized empty track (43 57 <BCD> 58, zero-padded)."""
    if track <= 0:
        raise ValueError("Data track number must be >= 1")
    hdr = TRACK_HDR_MAGIC + bytes([to_bcd(track), TRACK_TYPE_CODE])
    return hdr.ljust(fmt.raw_track_bytes, b"\x00")


def build_sector(sector_num: int, data: bytes, pages: int) -> bytes:
    """Encode one OS-65D sector ($76 <sec> <pages> <data> $47 $53)."""
    if not (1 <= sector_num <= 255):
        raise ValueError(f"Invalid sector number {sector_num}")
    if not (1 <= pages <= 13):
        raise ValueError(f"Invalid sector page count {pages}")
    expected_len = pages * 256
    if len(data) > expected_len:
        raise ValueError(
            f"Sector {sector_num} data ({len(data)} B) exceeds {pages} pages ({expected_len} B)"
        )
    padded = data.ljust(expected_len, b"\x00")
    return bytes([SECTOR_HDR_MAGIC, sector_num, pages]) + padded + SECTOR_TRAILER


def build_file_track(track: int, data: bytes, fmt: DiskFormat) -> bytes:
    """Build a single-sector OS-65D file track (Sector 1, file_pages pages)."""
    if track <= 0 or track == fmt.dir_track:
        raise ValueError(f"Track {track} cannot hold file data")
    hdr = TRACK_HDR_MAGIC + bytes([to_bcd(track), TRACK_TYPE_CODE])
    sec = build_sector(1, data, fmt.file_pages)
    raw = hdr + sec
    if len(raw) > fmt.raw_track_bytes:
        raise ValueError(
            f"Track {track} raw size ({len(raw)} B) exceeds {fmt.raw_track_bytes} B"
        )
    return raw.ljust(fmt.raw_track_bytes, b"\x00")


def build_dir_track(entries: Sequence[DirEntry], fmt: DiskFormat) -> bytes:
    """Build the OS-65D directory track (Sectors 1 & 2, 64 x 8-byte entries)."""
    if len(entries) > MAX_DIR_ENTRIES:
        raise ValueError(
            f"Too many directory entries ({len(entries)}); OS-65D maximum is {MAX_DIR_ENTRIES}"
        )
    table = bytearray()
    for entry in entries:
        table.extend(entry.encode())
    for _ in range(MAX_DIR_ENTRIES - len(entries)):
        table.extend(EMPTY_DIR_ENTRY)

    hdr = TRACK_HDR_MAGIC + bytes([to_bcd(fmt.dir_track), TRACK_TYPE_CODE])
    sec1 = build_sector(1, bytes(table[:256]), DIR_SECTOR_PAGES)
    sec2 = build_sector(2, bytes(table[256:512]), DIR_SECTOR_PAGES)
    raw = hdr + sec1 + sec2
    if len(raw) > fmt.raw_track_bytes:
        raise ValueError(
            f"Directory track size ({len(raw)} B) exceeds {fmt.raw_track_bytes} B"
        )
    return raw.ljust(fmt.raw_track_bytes, b"\x00")


def extract_track_sectors(
    track_bytes: bytes, expected_track: int, max_pages: int
) -> dict[int, bytes]:
    """Parse an OS-65D raw track into {sector_number: payload_bytes}."""
    hdr = TRACK_HDR_MAGIC + bytes([to_bcd(expected_track), TRACK_TYPE_CODE])
    pos = track_bytes.find(hdr, 0, min(32, len(track_bytes)))
    if pos < 0:
        raise ValueError(
            f"Track {expected_track}: missing OS-65D track header {hdr.hex(' ').upper()}"
        )
    p = pos + 4
    n = len(track_bytes)
    sectors: dict[int, bytes] = {}
    expected_sec = 1

    while p + 3 <= n:
        if track_bytes[p] == SECTOR_HDR_MAGIC:
            sec_num = track_bytes[p + 1]
            pages = track_bytes[p + 2]
            sec_bytes = 3 + pages * 256
            if sec_num == expected_sec and 1 <= pages <= max_pages and p + sec_bytes <= n:
                sectors[sec_num] = track_bytes[p + 3 : p + sec_bytes]
                p += sec_bytes
                if p + 2 <= n and track_bytes[p : p + 2] == SECTOR_TRAILER:
                    p += 2
                expected_sec += 1
                continue
        p += 1
    return sectors


def detect_image_format(image: bytes) -> tuple[DiskFormat, int]:
    """Detect (DiskFormat, track_count) of a raw single-sided .65d image."""
    size = len(image)
    if size > 0 and size % FMT_525.raw_track_bytes == 0:
        tracks = size // FMT_525.raw_track_bytes
        if FMT_525.min_tracks <= tracks <= FMT_525.max_tracks:
            return FMT_525, tracks
    for tb in RAW_TRACK_SIZES_8:
        if size == 77 * tb:
            fmt = DiskFormat(
                name="8",
                is_8inch=True,
                raw_track_bytes=tb,
                file_pages=FMT_8.file_pages,
                dir_track=FMT_8.dir_track,
                load_base=FMT_8.load_base,
                exec_base=FMT_8.exec_base,
                default_tracks=77,
                min_tracks=77,
                max_tracks=77,
            )
            return fmt, 77
    raise ValueError(
        f"Unrecognized single-sided .65d image size: {size} bytes"
    )


def read_directory(image: bytes, fmt: DiskFormat) -> list[DirEntry]:
    """Read all active directory entries from an OS-65D .65d image."""
    off = fmt.dir_track * fmt.raw_track_bytes
    if off + fmt.raw_track_bytes > len(image):
        raise ValueError(
            f"Image too small to contain directory track {fmt.dir_track}"
        )
    track_bytes = image[off : off + fmt.raw_track_bytes]
    sectors = extract_track_sectors(
        track_bytes, fmt.dir_track, max_pages=15 if fmt.is_8inch else 9
    )
    if 1 not in sectors or 2 not in sectors:
        raise ValueError(
            f"Directory track {fmt.dir_track} is missing Sector 1 or Sector 2"
        )
    raw_dir = sectors[1][:256] + sectors[2][:256]
    entries: list[DirEntry] = []
    for i in range(0, 512, DIR_ENTRY_SIZE):
        slot = raw_dir[i : i + DIR_ENTRY_SIZE]
        if slot[0] in (0x23, 0x00):  # '#' or null -> free entry
            continue
        entries.append(
            DirEntry(
                name_bytes=slot[:6],
                first_track=from_bcd(slot[6]),
                last_track=from_bcd(slot[7]),
            )
        )
    return entries
