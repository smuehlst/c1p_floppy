# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

`c1p_floppy` is an expansion board that plugs into the Ohio Scientific Challenger 1P (OSI 600)
6502 bus and bridges it to an **Efinix Trion T20Q100F3C4 FPGA**, plus the FPGA design that runs
on it. The deliverables are the schematic, the board and its fabrication outputs, and the
Efinity project.

The goal is to implement a working floppy disk emulator and RAM extension
for the Ohio Scientific Challenger 1P computer.

## Repository layout

- `pcb/` — the KiCad 9 project (schematic, PCB, project-local symbol and footprint libraries,
  `datasheets/`). Board conventions and the KiCad workflow are in **`pcb/CLAUDE.md`**.
- `fpga/` — the Efinity design for the T20 (just started with a
  Sapphire RISC-V SoC) and the Efinity Programmer board profile `c1p_floppy_ft4232h.json` for
  the board's FT4232H. Toolchain and design notes are in **`fpga/CLAUDE.md`**.
- `TODO.md` — open checks for both sides: PCB placement and routing, gateware / Interface
  Designer pin assignments, BOM, first power-up. Add new open items there.
- `docs/` — app notes, user guides; `docs/osi/` holds the Ohio Scientific references (C1P/600,
  610, 6850/6820/6502, OS-65D) and the emulators used as reference, catalogued in its `README.md`.

## Board ↔ FPGA

The schematic is the source of truth for the FPGA pinout: each U1 pin carries a `T_*` net (see
the signal domains in `pcb/CLAUDE.md`). When a schematic change moves an FPGA pin, record the new
assignment in `TODO.md` as a gateware / Interface Designer item, and update the Efinity project
once it exists. `TODO.md` already lists the gateware requirements found during the schematic review
(DD equation, PLL reference clock, pins to leave unassigned, the bank-B address map).

## Git

- Own repository since 2026-10-19, split from the `fpga` monorepo
  (`~/Dokumente/FPGA/Altera/fpga`, folder `efinix/c1p_floppy`) with its history. Commit hashes
  differ from the ones in the `fpga` repo; the old `soc_c1p` test design stayed there and is not
  part of this project.
- Branch `master`, no remote yet.
