# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

# Compare the compiled pinout with the schematic: every core name in outflow/c1p_floppy.pinout.csv
# must sit on the U1 pin whose net the schematic gives it; also lists T_* nets the design leaves
# unused and checks that pins 8, 14 and 88 stay unassigned.
# Usage: kicad-cli sch export netlist --format kicadxml -o c1p.xml ../pcb/c1p_floppy.kicad_sch
#        python3 tools/pincheck.py c1p.xml outflow/c1p_floppy.pinout.csv
import sys, re, xml.etree.ElementTree as ET
net_xml, pinout = sys.argv[1], sys.argv[2]
# schematic: U1 pin -> net
u1 = {}
for n in ET.parse(net_xml).getroot().iter('net'):
    for nd in n.iter('node'):
        if nd.get('ref') == 'U1':
            u1[nd.get('pin')] = n.get('name').lstrip('/')
# design name -> expected net
special = {"system_uart_0_io_rxd": "RXD", "system_uart_0_io_txd": "TXD", "btn_usr1_n": "BTNUSR1",
           "t_sd_d0": "Net-(U1-GPIOR_122_CLK13_CDI21)", "t_sd_det_n": "Net-(U1-GPIOR_123_CLK12_CDI20)",
           "t_sd_sclk": "Net-(U1-GPIOR_117_CTRL14)", "t_sd_di": "Net-(U1-GPIOR_116_CTRL15)",
           "t_sd_cs": "Net-(U1-GPIOR_94_CDI27)"}
def expected(name):
    if name in special:
        return special[name]
    m = re.fullmatch(r"t_(a|d)\[(\d+)\]", name)
    if m:
        return "T_%s%s" % (m.group(1).upper(), m.group(2))
    return name.upper().replace("T_SD_DET_N", "T_SD_DET")
bad = 0; used = set()
for line in open(pinout):
    f = line.strip().split(",")
    if len(f) < 4 or not f[0].isdigit() or not f[2]:
        continue
    pin, name = f[0], f[2].split(".")[0]
    used.add(pin)
    exp, got = expected(name), u1.get(pin)
    ok = exp == got
    bad += not ok
    print("%-4s %-22s %-34s %s" % (pin, name, got, "ok" if ok else "MISMATCH, expected " + exp))
missing = sorted((p for p, n in u1.items() if n.startswith("T_") and p not in used), key=int)
print("T_ nets on U1 not in the design:", [(p, u1[p]) for p in missing])
print("pins 8/14/88 used:", [p for p in ("8", "14", "88") if p in used])
print("mismatches:", bad)
