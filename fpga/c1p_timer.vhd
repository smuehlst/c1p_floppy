-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_timer: Programmable 4-channel OSI 610 interval timer / Real Time Clock
-- driving PIA CA1, CA2, CB1, CB2.
--
-- Clock base (clock_real):
--   '0' (phi2): advances on phi2_rise (~983.04 kHz on C1P, 610 authentic)
--   '1' (real): advances on peri_clk / REAL_DIV (50 MHz / 50 = 1.000 MHz)
--
-- Each channel has a 24-bit reload period in ticks (0 = disconnected / idle '1',
-- 2..16777215 = 2 us .. 16.77 s at 1 MHz), covering all 74LS390 decade taps
-- (10 us .. 1 s), intermediate QA taps (2 us .. 200 ms), and arbitrary rates
-- (e.g. 50 Hz = 20000, 60 Hz = 16667, 250 ms = 250000).
--
-- Output waveform per enabled channel: 50% duty cycle ('0' for cnt < reload/2,
-- '1' for cnt >= reload/2; falling edge at period wrap).
--
-- Writing to $C020-$C03F (mirrored at $C060, $C0A0, $C0E0) pulses clr_stb,
-- synchronously resetting the real-clock prescaler and all four channel
-- counters to 0 in phase (clr_stb takes priority over tick).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_timer is
    generic (
        REAL_DIV : positive := 50  -- 50 MHz peri_clk / 50 = 1.000 MHz
    );
    port (
        clk        : in  std_logic;
        reset      : in  std_logic;

        -- Control and bus timing
        en         : in  std_logic;
        clock_real : in  std_logic;
        phi2_rise  : in  std_logic;
        clr_stb    : in  std_logic;

        -- Per-channel 24-bit reload periods (0 = disconnected / idle '1')
        ca1_reload : in  std_logic_vector(23 downto 0);
        ca2_reload : in  std_logic_vector(23 downto 0);
        cb1_reload : in  std_logic_vector(23 downto 0);
        cb2_reload : in  std_logic_vector(23 downto 0);

        -- Live channel outputs (bit 0 = CA1 .. bit 3 = CB2) and PIA pins
        outs       : out std_logic_vector(3 downto 0);
        ca1        : out std_logic;
        ca2_in     : out std_logic;
        cb1        : out std_logic;
        cb2_in     : out std_logic
    );
end entity c1p_timer;

architecture rtl of c1p_timer is
    type reload_arr_t is array (0 to 3) of unsigned(23 downto 0);

    signal reloads   : reload_arr_t;
    signal cnts      : reload_arr_t;
    signal real_cnt  : natural range 0 to REAL_DIV - 1;
    signal real_tick : std_logic;
    signal tick      : std_logic;
    signal outs_i    : std_logic_vector(3 downto 0);
begin
    reloads(0) <= unsigned(ca1_reload);
    reloads(1) <= unsigned(ca2_reload);
    reloads(2) <= unsigned(cb1_reload);
    reloads(3) <= unsigned(cb2_reload);

    real_tick <= '1' when (en = '1' and clock_real = '1' and clr_stb = '0'
                           and real_cnt = REAL_DIV - 1) else '0';
    tick      <= real_tick when clock_real = '1' else phi2_rise;

    prescaler : process (clk, reset)
    begin
        if reset = '1' then
            real_cnt <= 0;
        elsif rising_edge(clk) then
            if en = '0' or clock_real = '0' or clr_stb = '1' then
                real_cnt <= 0;
            elsif real_cnt = REAL_DIV - 1 then
                real_cnt <= 0;
            else
                real_cnt <= real_cnt + 1;
            end if;
        end if;
    end process prescaler;

    channels : process (clk, reset)
    begin
        if reset = '1' then
            for i in 0 to 3 loop
                cnts(i) <= (others => '0');
            end loop;
        elsif rising_edge(clk) then
            for i in 0 to 3 loop
                if en = '0' or clr_stb = '1' or reloads(i) = 0 then
                    cnts(i) <= (others => '0');
                elsif tick = '1' then
                    if cnts(i) >= reloads(i) - 1 then
                        cnts(i) <= (others => '0');
                    else
                        cnts(i) <= cnts(i) + 1;
                    end if;
                end if;
            end loop;
        end if;
    end process channels;

    gen_outs : for i in 0 to 3 generate
        outs_i(i) <= '1' when (en = '0' or reloads(i) = 0) else
                     '1' when cnts(i) >= shift_right(reloads(i), 1) else
                     '0';
    end generate gen_outs;

    outs   <= outs_i;
    ca1    <= outs_i(0);
    ca2_in <= outs_i(1);
    cb1    <= outs_i(2);
    cb2_in <= outs_i(3);
end architecture rtl;
