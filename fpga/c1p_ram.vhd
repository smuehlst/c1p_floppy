-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_ram: 32 KB simple dual-port RAM (one write port, one registered read
-- port, one clock), written for inference: Efinity maps it to 64 RAM5K blocks
-- on the T20 (4096 x 1 SDP, READ_FIRST). A read and a write to the same
-- address in the same cycle return the old data.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_ram is
    port (
        clk   : in  std_logic;

        we    : in  std_logic;
        waddr : in  std_logic_vector(14 downto 0);
        wdata : in  std_logic_vector(7 downto 0);

        raddr : in  std_logic_vector(14 downto 0);
        rdata : out std_logic_vector(7 downto 0)
    );
end entity c1p_ram;

architecture rtl of c1p_ram is
    type ram_t is array (0 to 2**15 - 1) of std_logic_vector(7 downto 0);
    signal ram : ram_t;
begin
    process (clk)
    begin
        if rising_edge(clk) then
            if we = '1' then
                ram(to_integer(unsigned(waddr))) <= wdata;
            end if;
            rdata <= ram(to_integer(unsigned(raddr)));
        end if;
    end process;
end architecture rtl;
