#!/bin/sh
# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

# Runs the gateware testbenches with GHDL (VHDL-2008). Work files go to sim/work/.
# Usage: fpga/sim/run.sh  (from any directory). Exits non-zero on the first failure.
set -e

SIM_DIR=$(cd "$(dirname "$0")" && pwd)
SRC_DIR=$(dirname "$SIM_DIR")
WORK_DIR="$SIM_DIR/work"
GHDL_FLAGS="--std=08 --workdir=$WORK_DIR"

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

ghdl -a $GHDL_FLAGS \
    "$SRC_DIR/c1p_addr_decode.vhd" \
    "$SRC_DIR/c1p_ram.vhd" \
    "$SRC_DIR/c1p_bus_if.vhd" \
    "$SRC_DIR/c1p_bus_monitor.vhd" \
    "$SRC_DIR/pia6820.vhd" \
    "$SRC_DIR/acia6850.vhd" \
    "$SRC_DIR/track_ram.vhd" \
    "$SRC_DIR/floppy_drive.vhd" \
    "$SRC_DIR/c1p_boot_rom.vhd" \
    "$SRC_DIR/c1p_mailbox.vhd" \
    "$SRC_DIR/c1p_timer.vhd" \
    "$SRC_DIR/c1p_floppy_apb.vhd" \
    "$SIM_DIR/tb_c1p_addr_decode.vhd" \
    "$SIM_DIR/tb_c1p_bus_if.vhd" \
    "$SIM_DIR/tb_c1p_bus_monitor.vhd" \
    "$SIM_DIR/tb_pia6820.vhd" \
    "$SIM_DIR/tb_acia6850.vhd" \
    "$SIM_DIR/tb_floppy_drive.vhd" \
    "$SIM_DIR/tb_c1p_mailbox.vhd" \
    "$SIM_DIR/tb_c1p_timer.vhd" \
    "$SIM_DIR/tb_c1p_floppy_apb.vhd"

for tb in tb_c1p_addr_decode tb_c1p_bus_if tb_c1p_bus_monitor tb_pia6820 tb_acia6850 tb_floppy_drive tb_c1p_mailbox tb_c1p_timer tb_c1p_floppy_apb; do
    echo "== $tb"
    ghdl -e $GHDL_FLAGS "$tb"
    ghdl -r $GHDL_FLAGS "$tb" --assert-level=error
done
echo "== all testbenches passed"
