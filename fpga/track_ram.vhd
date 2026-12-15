-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- track_ram: 8 KB (2048 x 32) simple dual-port RAM for the floppy track bit
-- buffer (one write port, one registered read port, single clock).
--
-- Written for BRAM inference (matching c1p_ram): Efinity maps 2048 x 32 SDP
-- to 16 RAM5K blocks on the Trion T20 (2048 x 2 SDP, READ_FIRST).
-- Bit 0 of word N holds bit cell 32*N; bit 31 holds bit cell 32*N + 31.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity track_ram is
    port (
        clk   : in  std_logic;

        we    : in  std_logic;
        waddr : in  std_logic_vector(10 downto 0);
        wdata : in  std_logic_vector(31 downto 0);

        raddr : in  std_logic_vector(10 downto 0);
        rdata : out std_logic_vector(31 downto 0)
    );
end entity track_ram;

architecture rtl of track_ram is
    type ram_t is array (0 to 2047) of std_logic_vector(31 downto 0);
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
