# SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
# SPDX-License-Identifier: MIT

# One-shot generator for c1p_floppy.peri.xml (Efinity Interface Designer Python API), kept as a
# record of how the file was created. The .peri.xml is the source now: re-running this script
# overwrites it and loses every change made in the Interface Designer GUI since.
# Usage (Efinity environment: setup.sh + Java 21, see ../GEMINI.md): python3 gen_peri.py <output dir>
import os
import sys
import pprint

sys.path.append(os.environ['EFXPT_HOME'] + "/bin")
from api_service.design import DesignAPI

out_dir = sys.argv[1]
d = DesignAPI(False)
d.create("c1p_floppy", "T20Q100F3", out_dir, overwrite=True)

# Package pins from the schematic netlist (U1 pin -> T_* net).
T_A = {0: "33", 1: "30", 2: "29", 3: "38", 4: "41", 5: "44", 6: "47", 7: "49",
       8: "52", 9: "51", 10: "48", 11: "46", 12: "43", 13: "40", 14: "36", 15: "32"}
T_D = {0: "87", 1: "89", 2: "10", 3: "9", 4: "2", 5: "3", 6: "4", 7: "5"}

INPUTS = {
    "t_phi2": "7",
    "t_rw": "94",
    "system_uart_0_io_rxd": "74",
    "btn_usr1_n": "35",
    "t_sd_d0": "66",
    "t_sd_det_n": "65",
    "t_rv_jtag_tck": "79",
    "t_rv_jtag_tdi": "80",
    "t_rv_jtag_tms": "86",
}
OUTPUTS = {
    "t_dd": "100",
    "t_oe_n": "95",
    "t_nmi": "98",
    "t_irq": "99",
    "system_uart_0_io_txd": "73",
    "t_user_led_1": "63",
    "t_user_led_2": "62",
    "t_sd_sclk": "67",
    "t_sd_di": "68",
    "t_sd_cs": "71",
    "t_rv_jtag_tdo": "85",
}
# Inputs that float while their driver is idle (FT4232H channel A/C tristated or in reset).
WEAK_PULLUP = ("system_uart_0_io_rxd", "t_rv_jtag_tck", "t_rv_jtag_tdi", "t_rv_jtag_tms")

d.create_input_gpio("t_a", 15, 0)
for bit, pin in T_A.items():
    d.assign_pkg_pin("t_a[%d]" % bit, pin)

d.create_inout_gpio("t_d", 7, 0)
for bit, pin in T_D.items():
    name = "t_d[%d]" % bit
    d.assign_pkg_pin(name, pin)
    d.set_property(name, {"IN_PIN": "t_d_in[%d]" % bit,
                          "OUT_PIN": "t_d_out[%d]" % bit,
                          "OE_PIN": "t_d_oe[%d]" % bit})

for name, pin in INPUTS.items():
    d.create_input_gpio(name)
    d.assign_pkg_pin(name, pin)
for name in WEAK_PULLUP:
    d.set_property(name, "PULL_OPTION", "WEAK_PULLUP")
for name, pin in OUTPUTS.items():
    d.create_output_gpio(name)
    d.assign_pkg_pin(name, pin)

# PLL_BR0, external clock 1 = GPIOR_157_PLLIN (pin 54): 12 MHz -> 20 MHz system, 50 MHz peripheral.
d.create_block("pll_sys", block_type="PLL")
d.gen_pll_ref_clock("pll_sys", pll_res="PLL_BR0", refclk_src="EXTERNAL",
                    refclk_name="t_clk12m", ext_refclk_no="1")
d.set_property("pll_sys", {
    "REFCLK_FREQ": "12",
    "M": "50",
    "N": "1",
    "O": "2",
    "CLKOUT0_EN": "1",
    "CLKOUT0_DIV": "15",
    "CLKOUT0_PIN": "sys_clk",
    "CLKOUT1_EN": "1",
    "CLKOUT1_DIV": "6",
    "CLKOUT1_PIN": "peri_clk",
    "LOCKED_PIN": "pll_locked",
    "RSTN_PIN": "pll_rstn",
}, block_type="PLL")
d.calc_pll_clock("pll_sys")
# The public API has no IS_BYPASS_LOCK property; set it on the design object (GUI: "Bypass Lock" off),
# so the PLL outputs stay off until lock.
pll_obj = d._get_internal_design().get_block("pll_sys", "PLL")
pll_obj.is_bypass_lock = False
print("is_bypass_lock:", pll_obj.is_bypass_lock)
pprint.pprint(d.get_property("pll_sys", ["RESOURCE", "EXT_CLK", "REFCLK_FREQ", "VCO_FREQ", "PLL_FREQ",
                                         "CLKOUT0_FREQ", "CLKOUT1_FREQ"],
                             block_type="PLL"))
print("t_clk12m on pin", d.get_pkg_pin("t_clk12m"))

d.set_gpio_unused_state("input with weak pullup")
print("check_design:", d.check_design())
pprint.pprint(d.get_design_check_issue())
d.save()
