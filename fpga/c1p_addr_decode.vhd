-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_addr_decode: address decoder for the C1P bus (J1), combinational.
--
--   $2000-$9FFF  sel_ram    32 KB RAM extension (the 600 has $0000-$1FFF)
--   $C0xx        sel_pia    A5..A4 = 00: 610 floppy PIA (6820), RS1..RS0 = A1..A0
--                sel_acia   A5..A4 = 01: 610 floppy ACIA (6850), RS = A0
--                sel_timer  A5 = 1:      610 interval timer clear (write)
--   $C100-$C1FF  sel_mbox   256-byte host mailbox (regs $C100-$C10F, buf $C110-$C1FF)
--   $C800-$C87F  sel_rom    128-byte combinational LUT-ROM loader stub
--
-- The $C0xx decode is the 610's (docs/osi/c1p_memory_map.md, "610 board I/O
-- decoding"): A7, A6, A3 and A2 are not decoded, so the PIA repeats at $C000,
-- $C040, $C080, $C0C0 and the ACIA at $C010, $C050, $C090, $C0D0.
--
-- RAM index: use A14..A0 directly. $2000-$7FFF maps to $2000-$7FFF and
-- $8000-$9FFF to $0000-$1FFF, so the range covers 0 to $7FFF exactly once.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity c1p_addr_decode is
    port (
        a         : in  std_logic_vector(15 downto 0);
        sel_ram   : out std_logic;
        sel_pia   : out std_logic;
        sel_acia  : out std_logic;
        sel_timer : out std_logic;
        sel_mbox  : out std_logic;
        sel_rom   : out std_logic
    );
end entity c1p_addr_decode;

architecture rtl of c1p_addr_decode is
    signal page_c0 : std_logic;
begin
    with a(15 downto 13) select sel_ram <=
        '1' when "001" | "010" | "011" | "100",
        '0' when others;

    page_c0 <= '1' when a(15 downto 8) = x"C0" else '0';

    sel_pia   <= page_c0 when a(5 downto 4) = "00" else '0';
    sel_acia  <= page_c0 when a(5 downto 4) = "01" else '0';
    sel_timer <= page_c0 and a(5);

    sel_mbox  <= '1' when a(15 downto 8) = x"C1" else '0';
    sel_rom   <= '1' when a(15 downto 7) = (x"C8" & '0') else '0';
end architecture rtl;
