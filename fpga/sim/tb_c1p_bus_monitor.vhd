-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_bus_monitor: APB3 register checks against c1p_bus_monitor.
--
-- Word layout for LIVE (0x000), LAST (0x004), and LAST_IO (0x010):
--   [15:0]  A
--   [23:16] D
--   [24]    RW
--   [25]    PHI2
--   [31:26] "000000"
-- COUNT (0x008) counts synchronized PHI2 falling edges; LAST_IO (0x010) and
-- IO_COUNT (0x014) capture $C0xx cycles only. Unmapped offsets read 0 and APB
-- writes are ignored.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_bus_monitor is
end entity tb_c1p_bus_monitor;

architecture sim of tb_c1p_bus_monitor is
    constant CLK_PERIOD : time := 20 ns;
    constant PHI1_TIME  : time := 509 ns;
    constant PHI2_TIME  : time := 508 ns;

    signal clk         : std_logic := '0';
    signal reset       : std_logic := '1';
    signal t_a         : std_logic_vector(15 downto 0) := (others => '0');
    signal t_d         : std_logic_vector(7 downto 0) := (others => '0');
    signal t_phi2      : std_logic := '0';
    signal t_rw        : std_logic := '1';

    signal apb_paddr   : std_logic_vector(11 downto 0) := (others => '0');
    signal apb_psel    : std_logic := '0';
    signal apb_penable : std_logic := '0';
    signal apb_pwrite  : std_logic := '0';
    signal apb_pwdata  : std_logic_vector(31 downto 0) := (others => '0');
    signal apb_prdata  : std_logic_vector(31 downto 0);
    signal apb_pready  : std_logic;
    signal apb_pslverr : std_logic;

    signal done        : boolean := false;

    function pack_bus(a    : std_logic_vector(15 downto 0);
                      d    : std_logic_vector(7 downto 0);
                      rw   : std_logic;
                      phi2 : std_logic) return std_logic_vector is
        variable v : std_logic_vector(31 downto 0) := (others => '0');
    begin
        v(15 downto 0)  := a;
        v(23 downto 16) := d;
        v(24)           := rw;
        v(25)           := phi2;
        return v;
    end function pack_bus;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.c1p_bus_monitor
    port map (
        clk         => clk,
        reset       => reset,
        t_a         => t_a,
        t_d         => t_d,
        t_phi2      => t_phi2,
        t_rw        => t_rw,
        apb_paddr   => apb_paddr,
        apb_psel    => apb_psel,
        apb_penable => apb_penable,
        apb_pwrite  => apb_pwrite,
        apb_pwdata  => apb_pwdata,
        apb_prdata  => apb_prdata,
        apb_pready  => apb_pready,
        apb_pslverr => apb_pslverr
    );

    monitor : process (clk)
    begin
        if rising_edge(clk) then
            assert apb_pready = '1' and apb_pslverr = '0'
                report "APB handshake signals wrong" severity error;
        end if;
    end process monitor;

    stim : process
        procedure apb_read(addr : in std_logic_vector(11 downto 0);
                           val  : out std_logic_vector(31 downto 0)) is
        begin
            wait until rising_edge(clk);
            apb_paddr   <= addr;
            apb_psel    <= '1';
            apb_penable <= '0';
            apb_pwrite  <= '0';
            wait until rising_edge(clk);
            apb_penable <= '1';
            wait until rising_edge(clk);
            val := apb_prdata;
            apb_psel    <= '0';
            apb_penable <= '0';
        end procedure apb_read;

        procedure apb_write(addr : in std_logic_vector(11 downto 0);
                            data : in std_logic_vector(31 downto 0)) is
        begin
            wait until rising_edge(clk);
            apb_paddr   <= addr;
            apb_pwdata  <= data;
            apb_psel    <= '1';
            apb_penable <= '0';
            apb_pwrite  <= '1';
            wait until rising_edge(clk);
            apb_penable <= '1';
            wait until rising_edge(clk);
            apb_psel    <= '0';
            apb_penable <= '0';
            apb_pwrite  <= '0';
        end procedure apb_write;

        procedure bus_cycle(addr : in std_logic_vector(15 downto 0);
                            data : in std_logic_vector(7 downto 0);
                            rw   : in std_logic) is
        begin
            t_a    <= addr;
            t_d    <= data;
            t_rw   <= rw;
            t_phi2 <= '0';
            wait for PHI1_TIME;
            t_phi2 <= '1';
            wait for PHI2_TIME;
            t_phi2 <= '0';
            -- Hold A/D/RW for 30 ns after PHI2 falls, then change them to
            -- confirm LAST captured the pre-edge state.
            wait for 30 ns;
            t_a    <= not addr;
            t_d    <= not data;
            t_rw   <= not rw;
            wait for 100 ns;
        end procedure bus_cycle;

        variable rdata : std_logic_vector(31 downto 0);
    begin
        wait for 100 ns;
        reset <= '0';
        wait for 100 ns;

        -- 1. After reset: LAST and COUNT are 0, LIVE matches idle bus (RW='1', PHI2='0')
        apb_read(x"000", rdata);
        assert rdata = pack_bus(x"0000", x"00", '1', '0')
            report "LIVE mismatch at idle: " & to_hstring(rdata) severity error;
        apb_read(x"004", rdata);
        assert rdata = x"00000000"
            report "LAST non-zero after reset: " & to_hstring(rdata) severity error;
        apb_read(x"008", rdata);
        assert rdata = x"00000000"
            report "COUNT non-zero after reset: " & to_hstring(rdata) severity error;
        apb_read(x"010", rdata);
        assert rdata = x"00000000"
            report "LAST_IO non-zero after reset: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000000"
            report "IO_COUNT non-zero after reset: " & to_hstring(rdata) severity error;

        -- 2. Check LIVE bit positions explicitly ([15:0]=A, [23:16]=D, [24]=RW, [25]=PHI2)
        t_a    <= x"CAFE";
        t_d    <= x"5A";
        t_rw   <= '0';
        t_phi2 <= '1';
        wait for 100 ns;
        apb_read(x"000", rdata);
        assert rdata(15 downto 0)  = x"CAFE"
           and rdata(23 downto 16) = x"5A"
           and rdata(24)           = '0'
           and rdata(25)           = '1'
           and rdata(31 downto 26) = "000000"
            report "LIVE bit layout mismatch (RW=0, PHI2=1): " & to_hstring(rdata) severity error;

        -- Drop PHI2 -> edge 1 captured in LAST with PHI2='1', RW='0'
        t_phi2 <= '0';
        wait for 100 ns;
        apb_read(x"004", rdata);
        assert rdata = pack_bus(x"CAFE", x"5A", '0', '1')
            report "LAST mismatch after edge 1: " & to_hstring(rdata) severity error;
        apb_read(x"008", rdata);
        assert rdata = x"00000001"
            report "COUNT mismatch after edge 1: " & to_hstring(rdata) severity error;

        -- 3. Read cycle (RW='1') and write cycle (RW='0'): LAST latches pre-edge state
        bus_cycle(x"2345", x"9E", '1');
        apb_read(x"004", rdata);
        assert rdata = pack_bus(x"2345", x"9E", '1', '1')
            report "LAST mismatch after read cycle: " & to_hstring(rdata) severity error;
        apb_read(x"008", rdata);
        assert rdata = x"00000002"
            report "COUNT mismatch after edge 2: " & to_hstring(rdata) severity error;

        bus_cycle(x"8765", x"C3", '0');
        apb_read(x"004", rdata);
        assert rdata = pack_bus(x"8765", x"C3", '0', '1')
            report "LAST mismatch after write cycle: " & to_hstring(rdata) severity error;
        apb_read(x"008", rdata);
        assert rdata = x"00000003"
            report "COUNT mismatch after edge 3: " & to_hstring(rdata) severity error;

        -- 4. $C0xx capture (LAST_IO / IO_COUNT) ignores non-$C0xx cycles and
        --    persists across subsequent non-$C0xx traffic
        apb_read(x"010", rdata);
        assert rdata = x"00000000"
            report "LAST_IO updated by non-$C0xx cycle: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000000"
            report "IO_COUNT updated by non-$C0xx cycle: " & to_hstring(rdata) severity error;

        bus_cycle(x"BFFF", x"11", '1');
        bus_cycle(x"C100", x"22", '0');
        apb_read(x"014", rdata);
        assert rdata = x"00000000"
            report "IO_COUNT updated by $BFFF/$C100: " & to_hstring(rdata) severity error;

        -- Write to PIA $C000
        bus_cycle(x"C000", x"5A", '0');
        apb_read(x"010", rdata);
        assert rdata = pack_bus(x"C000", x"5A", '0', '1')
            report "LAST_IO mismatch after $C000 write: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000001"
            report "IO_COUNT mismatch after $C000 write: " & to_hstring(rdata) severity error;

        -- Subsequent non-$C0xx cycle overwrites LAST but preserves LAST_IO
        bus_cycle(x"FE00", x"EA", '1');
        apb_read(x"004", rdata);
        assert rdata = pack_bus(x"FE00", x"EA", '1', '1')
            report "LAST mismatch after $FE00 read: " & to_hstring(rdata) severity error;
        apb_read(x"010", rdata);
        assert rdata = pack_bus(x"C000", x"5A", '0', '1')
            report "LAST_IO clobbered by $FE00 read: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000001"
            report "IO_COUNT clobbered by $FE00 read: " & to_hstring(rdata) severity error;

        -- Read from PIA $C003 and edge of $C0xx page ($C0FF)
        bus_cycle(x"C003", x"04", '1');
        apb_read(x"010", rdata);
        assert rdata = pack_bus(x"C003", x"04", '1', '1')
            report "LAST_IO mismatch after $C003 read: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000002"
            report "IO_COUNT mismatch after $C003 read: " & to_hstring(rdata) severity error;

        bus_cycle(x"C0FF", x"A5", '1');
        apb_read(x"010", rdata);
        assert rdata = pack_bus(x"C0FF", x"A5", '1', '1')
            report "LAST_IO mismatch after $C0FF read: " & to_hstring(rdata) severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000003"
            report "IO_COUNT mismatch after $C0FF read: " & to_hstring(rdata) severity error;

        -- 5. Unmapped offsets return 0; APB writes are ignored
        apb_read(x"00C", rdata);
        assert rdata = x"00000000"
            report "offset 0x00C non-zero: " & to_hstring(rdata) severity error;
        apb_read(x"018", rdata);
        assert rdata = x"00000000"
            report "offset 0x018 non-zero: " & to_hstring(rdata) severity error;
        apb_read(x"01C", rdata);
        assert rdata = x"00000000"
            report "offset 0x01C non-zero: " & to_hstring(rdata) severity error;

        apb_write(x"000", x"FFFFFFFF");
        apb_write(x"004", x"FFFFFFFF");
        apb_write(x"008", x"FFFFFFFF");
        apb_write(x"010", x"FFFFFFFF");
        apb_write(x"014", x"FFFFFFFF");
        apb_read(x"004", rdata);
        assert rdata = pack_bus(x"C0FF", x"A5", '1', '1')
            report "LAST modified by APB write" severity error;
        apb_read(x"008", rdata);
        assert rdata = x"00000009"
            report "COUNT modified by APB write: " & to_hstring(rdata) severity error;
        apb_read(x"010", rdata);
        assert rdata = pack_bus(x"C0FF", x"A5", '1', '1')
            report "LAST_IO modified by APB write" severity error;
        apb_read(x"014", rdata);
        assert rdata = x"00000003"
            report "IO_COUNT modified by APB write" severity error;

        report "tb_c1p_bus_monitor: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
