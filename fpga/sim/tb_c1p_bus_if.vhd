--------------------------------------------------------------------------------
-- tb_c1p_bus_if: 6502 bus cycles against c1p_bus_if (RAM extension).
--
-- phi2 about 0.983 MHz (phi1 509 ns, phi2 508 ns), asynchronous to the 50 MHz
-- clk. Address and RW change 100 ns after phi2 falls; write data appears
-- 150 ns after phi2 rises and is held 20 ns after it falls (0 ns in one test).
-- Read data and T_DD are checked 100 ns before phi2 falls (6502 data setup).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_bus_if is
end entity tb_c1p_bus_if;

architecture sim of tb_c1p_bus_if is
    constant CLK_PERIOD : time := 20 ns;
    constant PHI1_TIME     : time := 509 ns;
    constant PHI2_TIME     : time := 508 ns;
    constant ADDR_DELAY     : time := 100 ns;   -- A/RW valid after phi2 falls
    constant WDATA_DELAY    : time := 150 ns;   -- write data valid after phi2 rises
    constant WDATA_HOLD     : time := 20 ns;    -- write data hold after phi2 falls
    constant RDATA_SETUP    : time := 100 ns;   -- read data needed before phi2 falls

    signal clk        : std_logic := '0';
    signal reset      : std_logic := '1';
    signal t_a        : std_logic_vector(15 downto 0) := (others => '0');
    signal t_d_in     : std_logic_vector(7 downto 0) := (others => '0');
    signal t_d_out    : std_logic_vector(7 downto 0);
    signal t_d_oe     : std_logic_vector(7 downto 0);
    signal t_phi2     : std_logic := '0';
    signal t_rw       : std_logic := '1';
    signal t_dd       : std_logic;
    signal t_oe_n     : std_logic;
    signal bus_active : std_logic;

    signal done       : boolean := false;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.c1p_bus_if
    port map (
        clk        => clk,
        reset      => reset,
        t_a        => t_a,
        t_d_in     => t_d_in,
        t_d_out    => t_d_out,
        t_d_oe     => t_d_oe,
        t_phi2     => t_phi2,
        t_rw       => t_rw,
        t_dd       => t_dd,
        t_oe_n     => t_oe_n,
        bus_active => bus_active
    );

    -- T_DD and T_D_OE are the same signal; T_DD is never high in phi1 or during
    -- a write. Checked at every clock edge, which samples phi1 and phi2 hundreds
    -- of times per cycle.
    monitor : process (clk)
    begin
        if rising_edge(clk) then
            assert t_d_oe = (t_d_oe'range => t_dd)
                report "t_d_oe differs from t_dd" severity error;
            assert not (t_phi2 = '0' and t_dd = '1')
                report "t_dd high during phi1" severity error;
            assert not (t_rw = '0' and t_dd = '1')
                report "t_dd high during write" severity error;
        end if;
    end process monitor;

    stim : process
        -- Write data hold after phi2 falls; one test sets it to 0 ns.
        variable hold_time : time := WDATA_HOLD;

        -- One bus cycle, starting at a falling phi2 edge (or at idle).
        -- expect_dd / expect_data are checked RDATA_SETUP before phi2 falls.
        procedure cycle(addr        : in std_logic_vector(15 downto 0);
                        rw          : in std_logic;
                        wdata       : in std_logic_vector(7 downto 0);
                        expect_dd   : in std_logic;
                        expect_data : in std_logic_vector(7 downto 0)) is
        begin
            wait for hold_time;
            t_d_in <= x"00";
            wait for ADDR_DELAY - hold_time;
            t_a  <= addr;
            t_rw <= rw;
            wait for PHI1_TIME - ADDR_DELAY;
            t_phi2 <= '1';
            if rw = '0' then
                wait for WDATA_DELAY;
                t_d_in <= wdata;
                wait for PHI2_TIME - WDATA_DELAY - RDATA_SETUP;
            else
                wait for PHI2_TIME - RDATA_SETUP;
            end if;
            assert t_dd = expect_dd
                report "t_dd = " & std_logic'image(t_dd) & " at " & to_hstring(addr)
                       & ", rw " & std_logic'image(rw) severity error;
            if rw = '1' and expect_dd = '1' then
                assert t_d_out = expect_data
                    report "read " & to_hstring(t_d_out) & " at " & to_hstring(addr)
                           & ", expected " & to_hstring(expect_data) severity error;
            end if;
            wait for RDATA_SETUP;
            t_phi2 <= '0';
        end procedure cycle;

        procedure wr(addr : in std_logic_vector(15 downto 0);
                     data : in std_logic_vector(7 downto 0)) is
        begin
            cycle(addr, '0', data, '0', x"00");
        end procedure wr;

        procedure rd(addr        : in std_logic_vector(15 downto 0);
                     expect_dd   : in std_logic;
                     expect_data : in std_logic_vector(7 downto 0)) is
        begin
            cycle(addr, '1', x"00", expect_dd, expect_data);
        end procedure rd;

        type addr_list_t is array (natural range <>) of std_logic_vector(15 downto 0);
        type data_list_t is array (natural range <>) of std_logic_vector(7 downto 0);
        constant ADDRS : addr_list_t := (
            x"2000", x"4000", x"4010", x"4020", x"5A5A", x"7FFF", x"8000", x"9FFF"
        );
        constant DATAS : data_list_t := (
            x"11",   x"40",   x"41",   x"42",   x"A5",   x"7E",   x"80",   x"C3"
        );
    begin
        wait for 100 ns;
        reset <= '0';

        -- 1. PHI2 idle: safe state
        wait for 2 us;
        assert t_oe_n = '1' and t_dd = '0' and t_d_oe = x"00" and bus_active = '0'
            report "not in safe state with PHI2 idle" severity error;

        -- 1b. Interrupted startup: 10 edges followed by a 15 us idle timeout must
        -- reset edge_count to 0 so the next 10 edges do not activate the bus.
        for i in 1 to 10 loop
            rd(x"3000", '0', x"00");
        end loop;
        assert bus_active = '0' and t_oe_n = '1'
            report "bus active after 10 edges" severity error;
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1'
            report "not in safe state after interrupted startup timeout" severity error;

        -- 2. PHI2 starts: no T_DD until ACTIVE_EDGES (16) falling edges, even for RAM reads
        for i in 1 to 8 loop
            rd(x"3000", '0', x"00");
        end loop;
        assert t_oe_n = '1' report "t_oe_n low too early" severity error;
        for i in 1 to 7 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        -- Wait for the 15th falling edge to propagate through bus_s1..s3;
        -- still 1 edge short of ACTIVE_EDGES.
        wait for 100 ns;
        assert bus_active = '0' and t_oe_n = '1'
            report "bus active after only 15 PHI2 edges" severity error;
        -- 16th cycle: still inactive during phi2, becomes active right after phi2 falls.
        -- (The 100 ns waits before and after cycle 16 stretch those phi1 phases to 609 ns.)
        rd(x"3000", '0', x"00");
        wait for 100 ns;
        assert bus_active = '1' and t_oe_n = '0'
            report "bus not active after 16 PHI2 cycles" severity error;
        -- Cycles 17 and 18, the first ones after activation: a write must reach
        -- the RAM and a RAM read must assert T_DD.
        wr(x"3000", x"5B");
        rd(x"3000", '1', x"5B");

        -- 3. Writes, then read back
        for i in ADDRS'range loop
            wr(ADDRS(i), DATAS(i));
        end loop;
        -- Writes outside the range must not reach the RAM: in A14..A0,
        -- $0000 aliases $8000, $1FFF aliases $9FFF, $A000 aliases $2000,
        -- $C000/$C010/$C020 alias $4000/$4010/$4020, and $FFFF aliases $7FFF.
        wr(x"0000", x"EE");
        wr(x"1FFF", x"DD");
        wr(x"A000", x"77");
        wr(x"C000", x"55");
        wr(x"C010", x"66");
        wr(x"C020", x"88");
        wr(x"FFFF", x"99");
        for i in ADDRS'range loop
            rd(ADDRS(i), '1', DATAS(i));
        end loop;
        -- Back-to-back: write and read the same address in consecutive cycles
        wr(x"4321", x"3C");
        rd(x"4321", '1', x"3C");

        -- 6502 RMW sequence (read -> write old -> write new -> read new)
        rd(x"2000", '1', x"11");
        wr(x"2000", x"11");
        wr(x"2000", x"12");
        rd(x"2000", '1', x"12");

        -- 20-cycle write/read loop: PHI1_TIME + PHI2_TIME = 1017 ns shifts by
        -- 17 ns per cycle against the 20 ns clk, checking write/read logic across
        -- all twenty 1 ns phase offsets.
        for i in 0 to 19 loop
            wr(std_logic_vector(to_unsigned(16#2100# + i, 16)),
               std_logic_vector(to_unsigned(16#A0# + i, 8)));
            rd(std_logic_vector(to_unsigned(16#2100# + i, 16)),
               '1',
               std_logic_vector(to_unsigned(16#A0# + i, 8)));
        end loop;

        -- The same loop with no write data hold: D changes together with the
        -- falling phi2 edge. The write must use a sample taken before the edge;
        -- one taken after it (stage 2) stores the $00 that follows.
        hold_time := 0 ns;
        for i in 0 to 19 loop
            wr(std_logic_vector(to_unsigned(16#2200# + i, 16)),
               std_logic_vector(to_unsigned(16#C0# + i, 8)));
            rd(std_logic_vector(to_unsigned(16#2200# + i, 16)),
               '1',
               std_logic_vector(to_unsigned(16#C0# + i, 8)));
        end loop;
        hold_time := WDATA_HOLD;

        -- 4. No T_DD outside the RAM range
        -- Note: $C0xx reads (PIA at $C000 and mirrors $C040/$C080/$C0C0, ACIA at
        -- $C010 and mirrors $C050/$C090/$C0D0, and timer clear at $C020 where A5=1)
        -- expect_dd = '0' only until the PIA/ACIA are connected.
        rd(x"1FFF", '0', x"00");
        rd(x"A000", '0', x"00");
        rd(x"C000", '0', x"00");
        rd(x"C040", '0', x"00");
        rd(x"C080", '0', x"00");
        rd(x"C0C0", '0', x"00");
        rd(x"C010", '0', x"00");
        rd(x"C050", '0', x"00");
        rd(x"C090", '0', x"00");
        rd(x"C0D0", '0', x"00");
        rd(x"C020", '0', x"00");
        rd(x"FFFC", '0', x"00");
        rd(x"0000", '0', x"00");

        -- 5a. PHI2 stops low: back to the safe state
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1' and t_dd = '0'
            report "not back in safe state after PHI2 stopped low" severity error;

        -- 5b. Restart, then PHI2 stops high during a RAM read: T_DD must drop
        for i in 1 to 20 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        assert bus_active = '1' report "bus not active after restart" severity error;
        wait for ADDR_DELAY;
        t_a  <= x"2000";
        t_rw <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 100 ns;
        assert t_dd = '1' report "t_dd low in RAM read before stop" severity error;
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1' and t_dd = '0'
            report "not back in safe state after PHI2 stopped high" severity error;
        t_phi2 <= '0';
        wait for 100 ns;

        -- 5c. Restart, then PHI2 drops out mid-write cycle: the late falling edge
        -- arrives while active = '0' and must not overwrite RAM.
        for i in 1 to 16 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        wait for 100 ns;
        assert bus_active = '1' report "bus not active before mid-write dropout" severity error;
        wait for ADDR_DELAY;
        t_a    <= x"2000";
        t_rw   <= '0';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for WDATA_DELAY;
        t_d_in <= x"FE";
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1'
            report "not in safe state after mid-write PHI2 dropout" severity error;
        t_phi2 <= '0';
        wait for WDATA_HOLD;
        t_d_in <= x"00";
        t_rw   <= '1';
        for i in 1 to 16 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        rd(x"2000", '1', x"12");

        report "tb_c1p_bus_if: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
