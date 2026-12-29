-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_timer: unit testbench for programmable 4-channel c1p_timer.
--
-- Verifies:
--   1. Disabled state (en='0' and reload=0) holds all outputs idle '1'.
--   2. phi2 clock base: reload=2 (2 us), reload=10 (10 us), odd reload=17.
--   3. clr_stb resets all channels synchronously and has priority over tick.
--   4. real clock base (REAL_DIV=5): prescaler ticks every 5 clocks and
--      clr_stb resets prescaler + counters in phase.
--   5. Lowering reload mid-count wraps cleanly without overshoot.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_timer is
end entity tb_c1p_timer;

architecture sim of tb_c1p_timer is
    constant CLK_PERIOD : time     := 20 ns;
    constant TEST_DIV   : positive := 5;

    signal clk        : std_logic := '0';
    signal reset      : std_logic := '1';
    signal en         : std_logic := '0';
    signal clock_real : std_logic := '0';
    signal phi2_rise  : std_logic := '0';
    signal clr_stb    : std_logic := '0';
    signal ca1_reload : std_logic_vector(23 downto 0) := (others => '0');
    signal ca2_reload : std_logic_vector(23 downto 0) := (others => '0');
    signal cb1_reload : std_logic_vector(23 downto 0) := (others => '0');
    signal cb2_reload : std_logic_vector(23 downto 0) := (others => '0');
    signal outs       : std_logic_vector(3 downto 0);
    signal ca1        : std_logic;
    signal ca2_in     : std_logic;
    signal cb1        : std_logic;
    signal cb2_in     : std_logic;
    signal done       : boolean := false;

    function u24(n : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(n, 24));
    end function u24;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.c1p_timer
    generic map (
        REAL_DIV => TEST_DIV
    )
    port map (
        clk        => clk,
        reset      => reset,
        en         => en,
        clock_real => clock_real,
        phi2_rise  => phi2_rise,
        clr_stb    => clr_stb,
        ca1_reload => ca1_reload,
        ca2_reload => ca2_reload,
        cb1_reload => cb1_reload,
        cb2_reload => cb2_reload,
        outs       => outs,
        ca1        => ca1,
        ca2_in     => ca2_in,
        cb1        => cb1,
        cb2_in     => cb2_in
    );

    stim : process
        procedure pulse_phi2(n : positive := 1) is
        begin
            for i in 1 to n loop
                wait until falling_edge(clk);
                phi2_rise <= '1';
                wait until rising_edge(clk);
                wait until falling_edge(clk);
                phi2_rise <= '0';
            end loop;
        end procedure pulse_phi2;

        procedure pulse_clr(with_phi2 : boolean := false) is
        begin
            wait until falling_edge(clk);
            clr_stb <= '1';
            if with_phi2 then
                phi2_rise <= '1';
            end if;
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            clr_stb   <= '0';
            phi2_rise <= '0';
        end procedure pulse_clr;
    begin
        wait for 60 ns;
        reset <= '0';
        wait for 20 ns;

        -- 1. Disabled state: outputs all idle '1'
        ca1_reload <= u24(2);
        ca2_reload <= u24(10);
        cb1_reload <= u24(17);
        cb2_reload <= u24(0); -- disconnected
        pulse_phi2(10);
        assert outs = "1111" and ca1 = '1' and ca2_in = '1' and cb1 = '1' and cb2_in = '1'
            report "outputs not idle '1' while en = '0'" severity error;

        -- 2. Enable in phi2 mode: active channels start at '0', cb2 stays '1'
        en <= '1';
        wait for 1 ns;
        assert outs = "1000" and ca1 = '0' and ca2_in = '0' and cb1 = '0' and cb2_in = '1'
            report "initial enabled outputs mismatch: " & to_string(outs) severity error;

        -- reload=2 (ca1): 0 -> 1 -> 0
        pulse_phi2(1); -- cnt=1
        assert ca1 = '1' and ca2_in = '0' and cb1 = '0'
            report "ca1 (reload=2) did not rise at tick 1" severity error;
        pulse_phi2(1); -- cnt=2 (ca1 wraps to 0)
        assert ca1 = '0' and ca2_in = '0'
            report "ca1 (reload=2) did not wrap at tick 2" severity error;

        -- reload=10 (ca2): low for 0..4, high for 5..9
        pulse_phi2(2); -- cnt=4
        assert ca2_in = '0' report "ca2 rose early at tick 4" severity error;
        pulse_phi2(1); -- cnt=5
        assert ca2_in = '1' report "ca2 did not rise at tick 5" severity error;
        pulse_phi2(4); -- cnt=9
        assert ca2_in = '1' and cb1 = '1' -- cb1 (reload=17) rose at 8
            report "ca2/cb1 mismatch at tick 9" severity error;
        pulse_phi2(1); -- cnt=10 (ca2 wraps to 0)
        assert ca2_in = '0' and cb1 = '1'
            report "ca2 did not wrap at tick 10" severity error;

        -- reload=17 (cb1): still high at 16, wraps at 17
        pulse_phi2(6); -- cnt=16
        assert cb1 = '1' report "cb1 dropped early at tick 16" severity error;
        pulse_phi2(1); -- cnt=17
        assert cb1 = '0' report "cb1 did not wrap at tick 17" severity error;

        -- 3. clr_stb with simultaneous phi2_rise resets all counters to 0
        pulse_phi2(9);
        assert cb1 = '1' report "cb1 not high before clear" severity error;
        pulse_clr(true);
        assert outs = "1000"
            report "clr_stb did not clear enabled channels to '0'" severity error;

        -- 4. Lowering reload mid-count wraps cleanly without overshoot
        ca2_reload <= u24(100);
        pulse_clr;
        pulse_phi2(40);
        ca2_reload <= u24(10); -- cnt=40 >= 9 -> wraps to 0 on next tick
        pulse_phi2(1);
        assert ca2_in = '0' report "lowering reload mid-count did not wrap to 0" severity error;
        pulse_phi2(5); -- now cnt=5 -> high
        assert ca2_in = '1' report "post-lower reload count wrong" severity error;

        -- 5. real clock base (TEST_DIV = 5 peri_clk cycles per tick)
        clock_real <= '1';
        ca1_reload <= u24(4); -- low for ticks 0..1 (10 clks), high for ticks 2..3 (10 clks)
        ca2_reload <= u24(0);
        cb1_reload <= u24(0);
        cb2_reload <= u24(0);
        pulse_clr;
        assert ca1 = '0' report "real mode did not start low after clear" severity error;

        -- 9 clocks: still tick 1 -> ca1='0'
        for k in 1 to 9 loop
            wait until rising_edge(clk);
        end loop;
        wait for 1 ns;
        assert ca1 = '0' report "real mode ca1 rose early at clk 9" severity error;
        -- 10th clock: tick 2 -> ca1='1'
        wait until rising_edge(clk);
        wait for 1 ns;
        assert ca1 = '1' report "real mode ca1 did not rise at clk 10" severity error;
        -- 10 more clocks (clk 20): tick 4 wraps to 0 -> ca1='0'
        for k in 1 to 10 loop
            wait until rising_edge(clk);
        end loop;
        wait for 1 ns;
        assert ca1 = '0' report "real mode ca1 did not wrap at clk 20" severity error;

        report "tb_c1p_timer: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
