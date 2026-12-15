-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_bus_monitor: read-only APB3 view of the C1P bus (J1) for bring-up.
--
-- The 6502 bus is asynchronous to clk, so every input goes through a two-flop
-- synchronizer plus two pipeline stages. On the synchronized falling edge of
-- PHI2 (stage 2 low, stage 3 high) the stage-4 values are latched: they were
-- sampled 20-40 ns before PHI2 fell, well inside the 6502's data-valid window.
--
-- Register map (byte offsets in the APB slave window, word access):
--   0x000 LIVE      [15:0] A, [23:16] D, [24] RW, [25] PHI2   synchronized pins now
--   0x004 LAST      same layout, latched at the last PHI2 falling edge
--   0x008 COUNT     number of PHI2 falling edges (wraps)
--   0x010 LAST_IO   same layout, latched at the last $C0xx PHI2 falling edge
--   0x014 IO_COUNT  number of $C0xx PHI2 falling edges (wraps)
-- Writes are ignored.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_bus_monitor is
    port (
        clk         : in  std_logic;
        reset       : in  std_logic;

        -- C1P bus, FPGA side of U6/U11
        t_a         : in  std_logic_vector(15 downto 0);
        t_d         : in  std_logic_vector(7 downto 0);
        t_phi2      : in  std_logic;
        t_rw        : in  std_logic;

        -- APB3 slave
        apb_paddr   : in  std_logic_vector(11 downto 0);
        apb_psel    : in  std_logic;
        apb_penable : in  std_logic;
        apb_pwrite  : in  std_logic;
        apb_pwdata  : in  std_logic_vector(31 downto 0);
        apb_prdata  : out std_logic_vector(31 downto 0);
        apb_pready  : out std_logic;
        apb_pslverr : out std_logic
    );
end entity c1p_bus_monitor;

architecture rtl of c1p_bus_monitor is
    -- PHI2 & RW & D & A, the LIVE/LAST register layout
    subtype bus_word_t is std_logic_vector(25 downto 0);

    signal bus_s1   : bus_word_t;
    signal bus_s2   : bus_word_t;
    signal bus_s3   : bus_word_t;
    signal bus_s4   : bus_word_t;
    signal bus_last : bus_word_t;
    signal count    : unsigned(31 downto 0);
    signal io_last  : bus_word_t;
    signal io_count : unsigned(31 downto 0);

    attribute async_reg : boolean;
    attribute async_reg of bus_s1 : signal is true;
    attribute async_reg of bus_s2 : signal is true;
begin
    sample : process (clk, reset)
    begin
        if reset = '1' then
            bus_s1 <= (others => '0');
            bus_s2 <= (others => '0');
            bus_s3 <= (others => '0');
            bus_s4 <= (others => '0');
        elsif rising_edge(clk) then
            bus_s1 <= t_phi2 & t_rw & t_d & t_a;
            bus_s2 <= bus_s1;
            bus_s3 <= bus_s2;
            bus_s4 <= bus_s3;
        end if;
    end process sample;

    capture : process (clk, reset)
    begin
        if reset = '1' then
            bus_last <= (others => '0');
            count    <= (others => '0');
            io_last  <= (others => '0');
            io_count <= (others => '0');
        elsif rising_edge(clk) then
            if bus_s2(25) = '0' and bus_s3(25) = '1' then
                bus_last <= bus_s4;
                count    <= count + 1;
                if bus_s4(15 downto 8) = x"C0" then
                    io_last  <= bus_s4;
                    io_count <= io_count + 1;
                end if;
            end if;
        end if;
    end process capture;

    with apb_paddr(4 downto 2) select apb_prdata <=
        "000000" & bus_s2               when "000",
        "000000" & bus_last             when "001",
        std_logic_vector(count)         when "010",
        "000000" & io_last              when "100",
        std_logic_vector(io_count)      when "101",
        (others => '0')                 when others;

    apb_pready  <= '1';
    apb_pslverr <= '0';
end architecture rtl;
