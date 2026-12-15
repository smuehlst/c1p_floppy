#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

"""List the hand-soldered parts of the board as CSV.

The hand-soldered parts are the schematic symbols with "Exclude from bill of
materials" set: Fabrication Toolkit leaves them out of production/bom.csv, so
JLCPCB does not place them. Symbols without an MPN (the SMD test pads) are
bare copper and are skipped.

Usage:
    ./hand_soldered_parts.py                 # CSV to stdout
    ./hand_soldered_parts.py -o parts.csv    # CSV to a file
    ./hand_soldered_parts.py other.kicad_sch
"""

import argparse
import collections
import csv
import pathlib
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


def export_netlist(schematic: pathlib.Path, netlist: pathlib.Path) -> None:
    """Export the schematic as a KiCad XML netlist, which keeps excluded symbols."""
    result = subprocess.run(
        ["kicad-cli", "sch", "export", "netlist", "--format", "kicadxml",
         "-o", str(netlist), str(schematic)],
        capture_output=True, text=True, check=False)
    if result.returncode != 0 or not netlist.exists():
        sys.exit(f"kicad-cli failed:\n{result.stdout}{result.stderr}")


def reference_key(reference: str) -> tuple[str, int]:
    """Sort key that orders TP2 before TP10."""
    match = re.fullmatch(r"(\D*)(\d*)(.*)", reference)
    return (match.group(1), int(match.group(2) or 0))


def hand_soldered_parts(netlist: pathlib.Path) -> list[list[str]]:
    """Return one row per part type: quantity, references, manufacturer, MPN, footprint."""
    groups = collections.defaultdict(list)
    for comp in ET.parse(netlist).getroot().iter("comp"):
        properties = {prop.get("name") for prop in comp.iter("property")}
        if "exclude_from_bom" not in properties:
            continue
        fields = {field.get("name"): field.text or "" for field in comp.iter("field")}
        if not fields.get("MPN"):
            continue
        key = (fields.get("Manufacturer", ""), fields["MPN"], comp.findtext("footprint") or "")
        groups[key].append(comp.get("ref"))

    rows = []
    for key, references in groups.items():
        references.sort(key=reference_key)
        rows.append([str(len(references)), " ".join(references), *key])
    rows.sort(key=lambda row: reference_key(row[1].split()[0]))
    return rows


def main() -> None:
    here = pathlib.Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description="List the hand-soldered parts as CSV.")
    parser.add_argument("schematic", nargs="?", type=pathlib.Path,
                        default=here / "c1p_floppy.kicad_sch")
    parser.add_argument("-o", "--output", type=pathlib.Path,
                        help="write the CSV to this file instead of stdout")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        netlist = pathlib.Path(tmp) / "netlist.xml"
        export_netlist(args.schematic, netlist)
        rows = hand_soldered_parts(netlist)

    header = ["Qty", "References", "Manufacturer", "MPN", "Footprint"]
    if args.output:
        with open(args.output, "w", newline="", encoding="utf-8") as file:
            csv.writer(file).writerows([header, *rows])
    else:
        csv.writer(sys.stdout).writerows([header, *rows])


if __name__ == "__main__":
    main()
