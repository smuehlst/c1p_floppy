--------------------------------------------------------------------------------
-- tb_c1p_bus_if: 6502 bus cycles against c1p_bus_if (RAM extension).
--
-- phi2 about 0.983 MHz (phi1 509 ns, phi2 508 ns), asynchronous to the 50 MHz
-- clk. Address and RW change 100 ns after phi2 falls; write data appears
-- 150 ns after phi2 rises and is held 20 ns after it falls. Read data and T_DD
-- are checked 100 ns before phi2 falls (6502 data setup).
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

    -- T_DD and T_D_OE are the same signal; T_DD is never high in phi1. Checked
    -- at every clock edge, which samples phi1 and phi2 hundreds of times per cycle.
    monitor : process (clk)
    begin
        if rising_edge(clk) then
            assert t_d_oe = (t_d_oe'range => t_dd)
                report "t_d_oe differs from t_dd" severity error;
            assert not (t_phi2 = '0' and t_dd = '1')
                report "t_dd high during phi1" severity error;
        end if;
    end process monitor;

    stim : process
        -- One bus cycle, starting at a falling phi2 edge (or at idle).
        -- expect_dd / expect_data are checked RDATA_SETUP before phi2 falls.
        procedure cycle(addr        : in std_logic_vector(15 downto 0);
                        rw          : in std_logic;
                        wdata       : in std_logic_vector(7 downto 0);
                        expect_dd   : in std_logic;
                        expect_data : in std_logic_vector(7 downto 0)) is
        begin
            wait for WDATA_HOLD;
            t_d_in <= x"00";
            wait for ADDR_DELAY - WDATA_HOLD;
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
        constant ADDRS : addr_list_t := (x"2000", x"5A5A", x"7FFF", x"8000", x"9FFF");
        constant DATAS : data_list_t := (x"11",   x"A5",   x"7E",   x"80",   x"C3");
    begin
        wait for 100 ns;
        reset <= '0';

        -- 1. PHI2 idle: safe state
        wait for 2 us;
        assert t_oe_n = '1' and t_dd = '0' and t_d_oe = x"00" and bus_active = '0'
            report "not in safe state with PHI2 idle" severity error;

        -- 2. PHI2 starts: no T_DD until ACTIVE_EDGES edges, even for RAM reads
        for i in 1 to 8 loop
            rd(x"3000", '0', x"00");
        end loop;
        assert t_oe_n = '1' report "t_oe_n low too early" severity error;
        for i in 1 to 12 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        assert bus_active = '1' and t_oe_n = '0'
            report "bus not active after 20 PHI2 cycles" severity error;

        -- 3. Writes, then read back
        for i in ADDRS'range loop
            wr(ADDRS(i), DATAS(i));
        end loop;
        -- Writes outside the range must not reach the RAM: $0000 aliases $8000
        -- and $A000 aliases $2000 in A14..A0.
        wr(x"0000", x"EE");
        wr(x"A000", x"77");
        wr(x"C000", x"55");
        for i in ADDRS'range loop
            rd(ADDRS(i), '1', DATAS(i));
        end loop;
        -- Back-to-back: write and read the same address in consecutive cycles
        wr(x"4321", x"3C");
        rd(x"4321", '1', x"3C");

        -- 4. No T_DD outside the RAM range
        rd(x"1FFF", '0', x"00");
        rd(x"A000", '0', x"00");
        rd(x"C000", '0', x"00");
        rd(x"C010", '0', x"00");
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

        report "tb_c1p_bus_if: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
