#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""Build an OS-65D Drive B data disk image (.65d) from one or multiple files.

Intended for use as Drive B (Drive 1 on c1p_floppy) together with a standard
OS-65D boot disk in Drive A (Drive 0).

Layout:
  - Track 0: blank (unbootable).
  - Track 12 (5.25") or Track 8 (8"): OS-65D directory (Sectors 1 & 2,
    64 x 8-byte entries; empty entries filled with '######\\x00\\x00' as
    required by OS-65D's DIR, CREATE, and DELETE utilities).
  - All other tracks 1..N-1: initialized with OS-65D track headers
    (43 57 <BCD> 58); allocated file tracks carry Sector 1 payloads
    (8 pages = 2,048 B/track on 5.25", 11 pages = 2,816 B/track on 8").
"""

from __future__ import annotations

import argparse
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

try:
    from lod_to_xqt import convert_lod_file
    from os65d import (
        MAX_DIR_ENTRIES,
        DirEntry,
        DiskFormat,
        build_blank_track,
        build_dir_track,
        build_empty_track,
        build_file_track,
        derive_os65d_name,
        detect_image_format,
        get_format,
        normalize_os65d_name,
        read_directory,
    )
except ImportError:  # pragma: no cover - when imported as tools.mk_os65d_disk
    from tools.lod_to_xqt import convert_lod_file
    from tools.os65d import (
        MAX_DIR_ENTRIES,
        DirEntry,
        DiskFormat,
        build_blank_track,
        build_dir_track,
        build_empty_track,
        build_file_track,
        derive_os65d_name,
        detect_image_format,
        get_format,
        normalize_os65d_name,
        read_directory,
    )


@dataclass(frozen=True)
class DiskFileInput:
    """One named file to place onto the OS-65D Drive B image."""

    name_bytes: bytes  # 6-byte uppercase space-padded OS-65D name
    data: bytes
    source_label: str
    is_xqt: bool = False

    @property
    def name(self) -> str:
        return self.name_bytes.decode("ascii").rstrip(" ")


@dataclass(frozen=True)
class DiskBuildResult:
    """Generated .65d disk image and allocation summary."""

    image: bytes
    fmt: DiskFormat
    tracks: int
    entries: tuple[DirEntry, ...]
    free_tracks: int


def parse_file_spec(spec: str) -> tuple[bytes, Path]:
    """Parse either 'path' or 'OSNAME=path' into (name_bytes, Path)."""
    if "=" in spec:
        raw_name, raw_path = spec.split("=", 1)
        if not raw_path:
            raise ValueError(f"Empty path in file specification {spec!r}")
        return normalize_os65d_name(raw_name), Path(raw_path)
    path = Path(spec)
    return derive_os65d_name(path), path


def _validate_xqt_header(file_in: DiskFileInput, fmt: DiskFormat, tracks_needed: int) -> None:
    """Verify the 5-byte OS-65D workspace header track count on .xqt inputs."""
    if len(file_in.data) < 5:
        raise ValueError(
            f"{file_in.source_label}: .xqt file is too short ({len(file_in.data)} bytes)"
        )
    start_addr = file_in.data[0] | (file_in.data[1] << 8)
    hdr_tracks = file_in.data[4]
    if start_addr != fmt.exec_base:
        raise ValueError(
            f"{file_in.source_label}: XQT header start address is ${start_addr:04X}, "
            f"expected ${fmt.exec_base:04X} for OS-65D {fmt.name}\" format"
        )
    if hdr_tracks != tracks_needed:
        raise ValueError(
            f"{file_in.source_label}: XQT header track count is {hdr_tracks}, "
            f"but file size ({len(file_in.data)} B) requires {tracks_needed} "
            f"{fmt.name}\" track(s)"
        )


def build_os65d_disk(
    files: Sequence[DiskFileInput],
    fmt: DiskFormat,
    *,
    tracks: int | None = None,
) -> DiskBuildResult:
    """Build a complete single-sided OS-65D Drive B .65d image."""
    total_tracks = fmt.default_tracks if tracks is None else tracks
    if not (fmt.min_tracks <= total_tracks <= fmt.max_tracks):
        raise ValueError(
            f"Track count {total_tracks} out of range {fmt.min_tracks}..{fmt.max_tracks} "
            f"for {fmt.name}\" format"
        )
    if len(files) > MAX_DIR_ENTRIES:
        raise ValueError(
            f"Too many files ({len(files)}); OS-65D directory holds at most {MAX_DIR_ENTRIES}"
        )

    seen_names: set[bytes] = set()
    for f in files:
        if f.name_bytes in seen_names:
            raise ValueError(f"Duplicate OS-65D filename {f.name!r}")
        seen_names.add(f.name_bytes)

    # Free contiguous regions on Drive B (never Track 0, never dir_track).
    # Region 1: tracks 1 .. dir_track - 1  (e.g. 1..11 on 5.25")
    # Region 2: tracks dir_track + 1 .. total_tracks - 1 (e.g. 13..39 on 40T 5.25")
    # Allocating Region 1 first then Region 2 keeps files within tracks 1..34
    # for <= 66 KB total, working on both 35-track and 40-track OS-65D boot disks.
    regions: list[list[int]] = []
    if fmt.dir_track > 1:
        regions.append([1, fmt.dir_track - 1])
    if total_tracks - 1 > fmt.dir_track:
        regions.append([fmt.dir_track + 1, total_tracks - 1])

    track_payloads: dict[int, bytes] = {}
    entries: list[DirEntry] = []

    for f in files:
        if len(f.data) == 0:
            tracks_needed = 1
        else:
            tracks_needed = math.ceil(len(f.data) / fmt.track_payload_bytes)

        if f.is_xqt:
            _validate_xqt_header(f, fmt, tracks_needed)

        first_track: int | None = None
        for reg in regions:
            avail = reg[1] - reg[0] + 1
            if avail >= tracks_needed:
                first_track = reg[0]
                reg[0] += tracks_needed
                break

        if first_track is None:
            free_summary = ", ".join(
                f"{r[1] - r[0] + 1} track(s) at T{r[0]:02d}-T{r[1]:02d}"
                for r in regions
                if r[0] <= r[1]
            ) or "0 tracks"
            raise ValueError(
                f"Cannot fit {f.name!r} ({len(f.data)} B = {tracks_needed} track(s)) "
                f"into remaining contiguous space ({free_summary})"
            )

        last_track = first_track + tracks_needed - 1
        entries.append(
            DirEntry(
                name_bytes=f.name_bytes,
                first_track=first_track,
                last_track=last_track,
            )
        )

        chunk_size = fmt.track_payload_bytes
        for idx in range(tracks_needed):
            chunk = f.data[idx * chunk_size : (idx + 1) * chunk_size]
            track_payloads[first_track + idx] = chunk

    # Assemble all tracks 0..total_tracks-1
    image = bytearray()
    for trk in range(total_tracks):
        if trk == 0:
            image.extend(build_blank_track(fmt))
        elif trk == fmt.dir_track:
            image.extend(build_dir_track(entries, fmt))
        elif trk in track_payloads:
            image.extend(build_file_track(trk, track_payloads[trk], fmt))
        else:
            image.extend(build_empty_track(trk, fmt))

    usable_tracks = total_tracks - 2  # excluding Track 0 and directory track
    used_tracks = len(track_payloads)
    return DiskBuildResult(
        image=bytes(image),
        fmt=fmt,
        tracks=total_tracks,
        entries=tuple(entries),
        free_tracks=usable_tracks - used_tracks,
    )


def _print_directory(path: Path, fmt: DiskFormat, tracks: int, entries: Sequence[DirEntry]) -> None:
    print(f"{path}: OS-65D {fmt.name}\" ({tracks} tracks, dir T{fmt.dir_track:02d})")
    print("FILE NAME   TRACK RANGE   TRACKS")
    print("---------   -----------   ------")
    used = 0
    for e in entries:
        print(f"{e.name:<9s}   {e.first_track:02d} - {e.last_track:02d}       {e.track_count:2d}")
        used += e.track_count
    usable = tracks - 2
    print(
        f"\n{MAX_DIR_ENTRIES - len(entries)} ENTRIES FREE OUT OF {MAX_DIR_ENTRIES}; "
        f"{usable - used} DATA TRACK(S) FREE OUT OF {usable}"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=(
            "Build an OS-65D Drive B .65d disk image from one or more files, "
            "or list the directory of an existing .65d image."
        )
    )
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=None,
        help="Output .65d disk image path (required unless --list is used)",
    )
    parser.add_argument(
        "files",
        nargs="+",
        help="Input file(s) as PATH or OSNAME=PATH (or existing .65d image with --list)",
    )
    parser.add_argument(
        "--format",
        default="525",
        choices=("525", "8"),
        help='OS-65D disk format: "525" (default) or "8"',
    )
    parser.add_argument(
        "--tracks",
        type=int,
        default=None,
        help="Number of tracks (default: 40 for 525, 77 for 8; e.g. 35, 40, or 80 for 525)",
    )
    parser.add_argument(
        "--convert-lod",
        action="store_true",
        help="Automatically convert any .lod input files via lod_to_xqt before packing",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="Inspect and print the OS-65D directory of the given .65d image file(s)",
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true", help="Print directory table after building"
    )
    args = parser.parse_args(argv)

    if args.list:
        for spec in args.files:
            img_path = Path(spec)
            try:
                raw = img_path.read_bytes()
                fmt, tracks = detect_image_format(raw)
                entries = read_directory(raw, fmt)
            except (OSError, ValueError) as exc:
                print(f"Error: {img_path}: {exc}", file=sys.stderr)
                return 1
            _print_directory(img_path, fmt, tracks, entries)
        return 0

    if args.output is None:
        parser.error("-o/--output is required when building a disk image")

    fmt = get_format(args.format)
    disk_files: list[DiskFileInput] = []
    try:
        for spec in args.files:
            name_bytes, path = parse_file_spec(spec)
            suffix = path.suffix.lower()
            if suffix == ".lod":
                if not args.convert_lod:
                    raise ValueError(
                        f"{path}: raw .lod files must be converted with lod_to_xqt.py first "
                        "(or pass --convert-lod)"
                    )
                xqt_res = convert_lod_file(path, fmt)
                for warn in xqt_res.warnings:
                    print(f"Warning ({path.name}): {warn}", file=sys.stderr)
                disk_files.append(
                    DiskFileInput(
                        name_bytes=name_bytes,
                        data=xqt_res.data,
                        source_label=str(path),
                        is_xqt=True,
                    )
                )
            else:
                data = path.read_bytes()
                is_xqt = suffix == ".xqt"
                disk_files.append(
                    DiskFileInput(
                        name_bytes=name_bytes,
                        data=data,
                        source_label=str(path),
                        is_xqt=is_xqt,
                    )
                )

        result = build_os65d_disk(disk_files, fmt, tracks=args.tracks)
        args.output.write_bytes(result.image)
    except (OSError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    if args.verbose:
        _print_directory(args.output, result.fmt, result.tracks, result.entries)
    else:
        print(
            f"Wrote {args.output}: {len(result.image)} bytes "
            f"({result.tracks} {result.fmt.name}\" tracks, "
            f"{len(result.entries)} file(s), {result.free_tracks} data track(s) free)"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
