-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_addr_decode: checks all 65536 addresses against an integer reference.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_addr_decode is
end entity tb_c1p_addr_decode;

architecture sim of tb_c1p_addr_decode is
    signal a         : std_logic_vector(15 downto 0);
    signal sel_ram   : std_logic;
    signal sel_pia   : std_logic;
    signal sel_acia  : std_logic;
    signal sel_timer : std_logic;
    signal sel_mbox  : std_logic;
    signal sel_rom   : std_logic;

    function to_sl(b : boolean) return std_logic is
    begin
        if b then
            return '1';
        end if;
        return '0';
    end function to_sl;
begin
    dut : entity work.c1p_addr_decode
    port map (
        a         => a,
        sel_ram   => sel_ram,
        sel_pia   => sel_pia,
        sel_acia  => sel_acia,
        sel_timer => sel_timer,
        sel_mbox  => sel_mbox,
        sel_rom   => sel_rom
    );

    stim : process
        variable page_c0 : boolean;
        variable func    : natural;   -- (A7..A4) mod 4 = A5..A4
        variable count   : natural := 0;
    begin
        for i in 0 to 65535 loop
            a <= std_logic_vector(to_unsigned(i, 16));
            wait for 1 ns;

            page_c0 := i >= 16#C000# and i <= 16#C0FF#;
            func    := (i / 16) mod 4;

            assert sel_ram = to_sl(i >= 16#2000# and i <= 16#9FFF#)
                report "sel_ram wrong at " & to_hstring(a) severity error;
            assert sel_pia = to_sl(page_c0 and func = 0)
                report "sel_pia wrong at " & to_hstring(a) severity error;
            assert sel_acia = to_sl(page_c0 and func = 1)
                report "sel_acia wrong at " & to_hstring(a) severity error;
            assert sel_timer = to_sl(page_c0 and func >= 2)
                report "sel_timer wrong at " & to_hstring(a) severity error;
            assert sel_mbox = to_sl(i >= 16#C100# and i <= 16#C1FF#)
                report "sel_mbox wrong at " & to_hstring(a) severity error;
            assert sel_rom = to_sl(i >= 16#C800# and i <= 16#C87F#)
                report "sel_rom wrong at " & to_hstring(a) severity error;

            if sel_ram = '1' then
                count := count + 1;
            end if;
        end loop;

        assert count = 32768 report "RAM range is not 32 KB" severity error;
        report "tb_c1p_addr_decode: all 65536 addresses checked";
        finish;
    end process stim;
end architecture sim;
