# c1p_floppy timing constraints

# PLL_BR0 outputs (c1p_floppy.peri.xml): 75 MHz Sapphire system clock, 50 MHz peripheral clock
create_clock -period 13.333 -name sys_clk [get_ports {sys_clk}]
create_clock -period 20.000 -name peri_clk [get_ports {peri_clk}]

# RISC-V soft JTAG TAP clock from the FT4232H channel A (pin 79); 10 MHz upper bound
create_clock -period 100.000 -name t_rv_jtag_tck [get_ports {t_rv_jtag_tck}]

# The Sapphire synchronizes between its clock domains; the J1 bus inputs are asynchronous
# and go through c1p_bus_monitor's synchronizers, so they get no I/O delays.
set_clock_groups -asynchronous -group {sys_clk} -group {peri_clk} -group {t_rv_jtag_tck}
