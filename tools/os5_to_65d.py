#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT
"""Convert 5.25" OSIDISKBITSTREAM (.os5) disk images to raw .65d format.

osiemu / CP/M-65 .os5 files wrap each track as a 3,328-byte (0x0D00) MSB-first
8E1 serial bitstream after a 256-byte "OSIDISKBITSTREAM" header.  c1p_floppy
natively mounts headerless raw byte-level track images (.65d / .img, W_osi
format, 2,304 bytes per 5.25" track).

This tool decodes every 8E1 bitstream track back into raw bytes and writes a
zero-padded 2,304 B/track .65d image suitable for c1p_floppy.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

OS5_MAGIC = b"OSIDISKBITSTREAM"
OS5_HEADER_BYTES = 256
OS5_TRACK_BYTES = 3328   # 0x0D00 bytes/track (26,624 bit cells)
RAW_TRACK_BYTES = 2304   # 0x0900 bytes/track (9 pages, 5.25" .65d / W_osi)


def decode_8e1_msb(track_bytes: bytes) -> tuple[bytes, int, int]:
    """Decode an MSB-first 8E1 serial bitstream track into raw bytes.

    Returns (decoded_bytes, framing_errors, parity_errors).
    """
    bits = [(byte >> shift) & 1 for byte in track_bytes for shift in range(7, -1, -1)]
    out = bytearray()
    i = 0
    n = len(bits)
    framing_errors = 0
    parity_errors = 0

    while i + 10 < n:
        if bits[i] == 0:  # start bit
            val = 0
            for b in range(8):
                val |= bits[i + 1 + b] << b
            parity = bits[i + 9]
            stop = bits[i + 10]
            if (val.bit_count() + parity) & 1:
                parity_errors += 1
            if stop != 1:
                framing_errors += 1
            out.append(val)
            i += 11
        else:
            i += 1

    return bytes(out), framing_errors, parity_errors


def convert_os5_to_65d(src_path: Path, dst_path: Path, *, verbose: bool = False) -> tuple[int, int]:
    """Convert src_path (.os5) to dst_path (.65d).

    Returns (track_count, output_bytes).
    """
    src = src_path.read_bytes()
    if len(src) < OS5_HEADER_BYTES or src[: len(OS5_MAGIC)] != OS5_MAGIC:
        raise ValueError(
            f"{src_path}: missing {OS5_MAGIC.decode('ascii')!r} header "
            "(not an OSIDISKBITSTREAM .os5 image)"
        )

    payload = src[OS5_HEADER_BYTES:]
    if len(payload) == 0 or (len(payload) % OS5_TRACK_BYTES) != 0:
        raise ValueError(
            f"{src_path}: payload size {len(payload)} bytes is not a positive "
            f"multiple of {OS5_TRACK_BYTES} bytes/track"
        )

    tracks = len(payload) // OS5_TRACK_BYTES
    out = bytearray()

    for track in range(tracks):
        start = track * OS5_TRACK_BYTES
        dec, fe, pe = decode_8e1_msb(payload[start : start + OS5_TRACK_BYTES])
        if fe or pe:
            print(
                f"Warning: track {track}: framing_errors={fe}, parity_errors={pe}",
                file=sys.stderr,
            )
        if len(dec) > RAW_TRACK_BYTES:
            raise ValueError(
                f"{src_path}: track {track} decoded to {len(dec)} bytes, "
                f"exceeding {RAW_TRACK_BYTES}-byte 5.25\" .65d track limit"
            )
        if verbose:
            print(f"Track {track:02d}: {len(dec):4d} bytes (fe={fe}, pe={pe})")
        out.extend(dec.ljust(RAW_TRACK_BYTES, b"\x00"))

    dst_path.write_bytes(out)
    return tracks, len(out)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description='Convert a 5.25" OSIDISKBITSTREAM (.os5) image to raw .65d format.'
    )
    parser.add_argument("input", type=Path, help="Input .os5 image file")
    parser.add_argument(
        "output",
        type=Path,
        nargs="?",
        help="Output .65d image file (default: input path with .65d extension)",
    )
    parser.add_argument(
        "-v", "--verbose", action="store_true", help="Print decoded byte count per track"
    )
    args = parser.parse_args(argv)

    dst_path = args.output if args.output is not None else args.input.with_suffix(".65d")
    if dst_path.resolve() == args.input.resolve():
        parser.error("output path must differ from input path")

    try:
        tracks, out_bytes = convert_os5_to_65d(args.input, dst_path, verbose=args.verbose)
    except (OSError, ValueError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    print(f"Wrote {dst_path}: {tracks} tracks, {out_bytes} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
