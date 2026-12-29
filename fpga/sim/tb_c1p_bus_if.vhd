-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_bus_if: 6502 bus cycles against c1p_bus_if with RAM, pia6820, and
-- acia6850 connected.
--
-- phi2 about 0.983 MHz (phi1 509 ns, phi2 508 ns), asynchronous to the 50 MHz
-- clk. Address and RW change 100 ns after phi2 falls; write data appears
-- 150 ns after phi2 rises and is held 20 ns after it falls (0 ns in phase
-- sweep tests). Read data and T_DD are checked 100 ns before phi2 falls
-- (6502 data setup).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_bus_if is
end entity tb_c1p_bus_if;

architecture sim of tb_c1p_bus_if is
    constant CLK_PERIOD  : time := 20 ns;
    constant PHI1_TIME   : time := 509 ns;
    constant PHI2_TIME   : time := 508 ns;
    constant ADDR_DELAY  : time := 100 ns;   -- A/RW valid after phi2 falls
    constant WDATA_DELAY : time := 150 ns;   -- write data valid after phi2 rises
    constant WDATA_HOLD  : time := 20 ns;    -- write data hold after phi2 falls
    constant RDATA_SETUP : time := 100 ns;   -- read data needed before phi2 falls

    signal clk         : std_logic := '0';
    signal reset       : std_logic := '1';
    signal t_a         : std_logic_vector(15 downto 0) := (others => '0');
    signal t_d_in      : std_logic_vector(7 downto 0) := (others => '0');
    signal t_d_out     : std_logic_vector(7 downto 0);
    signal t_d_oe      : std_logic_vector(7 downto 0);
    signal t_phi2      : std_logic := '0';
    signal t_rw        : std_logic := '1';
    signal t_dd        : std_logic;
    signal t_oe_n      : std_logic;
    signal bus_active  : std_logic;
    signal phi2_rise   : std_logic;
    signal phi2_fall   : std_logic;
    signal io_wdata    : std_logic_vector(7 downto 0);

    -- PIA signals
    signal pia_en      : std_logic := '0';
    signal pia_rs      : std_logic_vector(1 downto 0);
    signal pia_rdata   : std_logic_vector(7 downto 0);
    signal pia_wr_stb  : std_logic;
    signal pia_rd_stb  : std_logic;
    signal pia_irqa_n  : std_logic;
    signal pia_irqb_n  : std_logic;
    signal pa_in       : std_logic_vector(7 downto 0) := (others => '1');
    signal pa_out      : std_logic_vector(7 downto 0);
    signal pa_ddr      : std_logic_vector(7 downto 0);
    signal pb_in       : std_logic_vector(7 downto 0) := (others => '1');
    signal pb_out      : std_logic_vector(7 downto 0);
    signal pb_ddr      : std_logic_vector(7 downto 0);
    signal ca1         : std_logic := '1';
    signal ca2_in      : std_logic := '1';
    signal ca2_out     : std_logic;
    signal ca2_oe      : std_logic;
    signal cb1         : std_logic := '1';
    signal cb2_in      : std_logic := '1';
    signal cb2_out     : std_logic;
    signal cb2_oe      : std_logic;

    -- ACIA signals
    signal acia_en       : std_logic := '0';
    signal acia_rs       : std_logic;
    signal acia_rdata    : std_logic_vector(7 downto 0);
    signal acia_wr_stb   : std_logic;
    signal acia_rd_stb   : std_logic;
    signal acia_irq_n    : std_logic;
    signal acia_rx_ce    : std_logic := '0';
    signal acia_rxd      : std_logic := '1';
    signal acia_tx_ce    : std_logic := '0';
    signal acia_txd      : std_logic;
    signal acia_dcd_n    : std_logic := '0';
    signal acia_cts_n    : std_logic := '0';
    signal acia_rts_n    : std_logic;

    -- Timer clear signals
    signal timer_en      : std_logic := '0';
    signal timer_clr_stb : std_logic;
    signal timer_clr_cnt : natural := 0;

    signal done        : boolean := false;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.c1p_bus_if
    port map (
        clk         => clk,
        reset       => reset,
        t_a         => t_a,
        t_d_in      => t_d_in,
        t_d_out     => t_d_out,
        t_d_oe      => t_d_oe,
        t_phi2      => t_phi2,
        t_rw        => t_rw,
        t_dd        => t_dd,
        t_oe_n      => t_oe_n,
        bus_active  => bus_active,
        phi2_rise   => phi2_rise,
        phi2_fall   => phi2_fall,
        io_wdata    => io_wdata,
        pia_en      => pia_en,
        pia_rs      => pia_rs,
        pia_rdata   => pia_rdata,
        pia_wr_stb  => pia_wr_stb,
        pia_rd_stb  => pia_rd_stb,
        acia_en     => acia_en,
        acia_rs     => acia_rs,
        acia_rdata  => acia_rdata,
        acia_wr_stb   => acia_wr_stb,
        acia_rd_stb   => acia_rd_stb,
        timer_en      => timer_en,
        timer_clr_stb => timer_clr_stb,
        mbox_en       => '0',
        mbox_raddr  => open,
        mbox_waddr  => open,
        mbox_rdata  => x"00",
        mbox_wr_stb => open,
        rom_raddr   => open,
        rom_rdata   => x"00"
    );

    u_pia : entity work.pia6820
    port map (
        clk     => clk,
        reset   => reset,
        rs      => pia_rs,
        wdata   => io_wdata,
        rdata   => pia_rdata,
        wr_stb  => pia_wr_stb,
        rd_stb  => pia_rd_stb,
        e_rise  => phi2_rise,
        e_fall  => phi2_fall,
        irqa_n  => pia_irqa_n,
        irqb_n  => pia_irqb_n,
        pa_in   => pa_in,
        pa_out  => pa_out,
        pa_ddr  => pa_ddr,
        pb_in   => pb_in,
        pb_out  => pb_out,
        pb_ddr  => pb_ddr,
        ca1     => ca1,
        ca2_in  => ca2_in,
        ca2_out => ca2_out,
        ca2_oe  => ca2_oe,
        cb1     => cb1,
        cb2_in  => cb2_in,
        cb2_out => cb2_out,
        cb2_oe  => cb2_oe
    );

    u_acia : entity work.acia6850
    port map (
        clk    => clk,
        reset  => reset,
        rs     => acia_rs,
        wdata  => io_wdata,
        rdata  => acia_rdata,
        wr_stb => acia_wr_stb,
        rd_stb => acia_rd_stb,
        irq_n  => acia_irq_n,
        rx_ce  => acia_rx_ce,
        rxd    => acia_rxd,
        tx_ce  => acia_tx_ce,
        txd    => acia_txd,
        dcd_n  => acia_dcd_n,
        cts_n  => acia_cts_n,
        rts_n  => acia_rts_n
    );

    -- T_DD and T_D_OE are the same signal; T_DD is never high in phi1 or during
    -- a write; no peripheral strobes or PHI2 edges fire while bus_active = '0'.
    monitor : process (clk)
    begin
        if rising_edge(clk) then
            assert t_d_oe = (t_d_oe'range => t_dd)
                report "t_d_oe differs from t_dd" severity error;
            assert not (t_phi2 = '0' and t_dd = '1')
                report "t_dd high during phi1" severity error;
            assert not (t_rw = '0' and t_dd = '1')
                report "t_dd high during write" severity error;
            assert not (bus_active = '0' and (pia_wr_stb = '1' or pia_rd_stb = '1' or
                                              acia_wr_stb = '1' or acia_rd_stb = '1' or
                                              timer_clr_stb = '1' or
                                              phi2_rise = '1' or phi2_fall = '1'))
                report "peripheral strobe or phi2 edge while bus_active = '0'" severity error;
            if timer_clr_stb = '1' then
                timer_clr_cnt <= timer_clr_cnt + 1;
            end if;
            assert not (pia_wr_stb = '1' and pia_rd_stb = '1')
                report "pia_wr_stb and pia_rd_stb both high" severity error;
            assert not (acia_wr_stb = '1' and acia_rd_stb = '1')
                report "acia_wr_stb and acia_rd_stb both high" severity error;
        end if;
    end process monitor;

    stim : process
        -- Write data hold after phi2 falls; phase-sweep tests set it to 0 ns.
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

        -- Shift one 8E1 byte into the ACIA in /1 mode (synchronous to clk).
        -- Runs in ~220 ns (well inside a single phi1 or idle interval).
        procedure acia_rx_8e1(byte_val : in std_logic_vector(7 downto 0)) is
            variable parity : std_logic := '0';
        begin
            for b in 0 to 7 loop
                parity := parity xor byte_val(b);
            end loop;

            -- Start bit (0)
            wait until falling_edge(clk);
            acia_rxd   <= '0';
            acia_rx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_rx_ce <= '0';

            -- 8 data bits LSB first
            for b in 0 to 7 loop
                acia_rxd   <= byte_val(b);
                acia_rx_ce <= '1';
                wait until rising_edge(clk);
                wait until falling_edge(clk);
                acia_rx_ce <= '0';
            end loop;

            -- Even parity bit
            acia_rxd   <= parity;
            acia_rx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_rx_ce <= '0';

            -- Stop bit (1)
            acia_rxd   <= '1';
            acia_rx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_rx_ce <= '0';
        end procedure acia_rx_8e1;

        -- Clock out one 8E1 frame from ACIA TX in /1 mode and check bits.
        procedure acia_tx_check_8e1(expected : in std_logic_vector(7 downto 0)) is
            variable parity : std_logic := '0';
        begin
            for b in 0 to 7 loop
                parity := parity xor expected(b);
            end loop;

            -- Start bit
            wait until falling_edge(clk);
            acia_tx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_tx_ce <= '0';
            assert acia_txd = '0' report "ACIA TX expected start bit 0" severity error;

            -- 8 data bits LSB first
            for b in 0 to 7 loop
                acia_tx_ce <= '1';
                wait until rising_edge(clk);
                wait until falling_edge(clk);
                acia_tx_ce <= '0';
                assert acia_txd = expected(b)
                    report "ACIA TX bit " & integer'image(b) & " mismatch" severity error;
            end loop;

            -- Even parity bit
            acia_tx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_tx_ce <= '0';
            assert acia_txd = parity report "ACIA TX parity mismatch" severity error;

            -- Stop bit
            acia_tx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_tx_ce <= '0';
            assert acia_txd = '1' report "ACIA TX expected stop bit 1" severity error;

            -- Return to idle
            acia_tx_ce <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            acia_tx_ce <= '0';
            assert acia_txd = '1' report "ACIA TX expected idle 1" severity error;
        end procedure acia_tx_check_8e1;

        type addr_list_t is array (natural range <>) of std_logic_vector(15 downto 0);
        type data_list_t is array (natural range <>) of std_logic_vector(7 downto 0);
        constant ADDRS : addr_list_t := (
            x"2000", x"4000", x"4010", x"4020", x"5A5A", x"7FFF", x"8000", x"9FFF"
        );
        constant DATAS : data_list_t := (
            x"11",   x"40",   x"41",   x"42",   x"A5",   x"7E",   x"80",   x"C3"
        );
        variable saved_ddra : std_logic_vector(7 downto 0);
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

        -- 3. Writes, then read back (with pia_en = '0', acia_en = '0')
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
        -- While pia_en = '0', the earlier write to $C000 must not have touched DDRA
        assert pa_ddr = x"00"
            report "PIA DDRA modified while pia_en = '0'" severity error;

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

        -- 4. No T_DD outside the RAM range while pia_en = '0' and acia_en = '0'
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

        ------------------------------------------------------------------------
        -- 6. PIA integration through c1p_bus_if (pia_en = '1', acia_en = '0')
        ------------------------------------------------------------------------
        pia_en <= '1';
        -- One cycle so pia_en latches at phi2_fall
        rd(x"1FFF", '0', x"00");

        -- ACIA still disabled while PIA is enabled
        rd(x"C010", '0', x"00");
        rd(x"C020", '0', x"00");

        -- Write DDRA and DDRB, read back directly and via mirrors
        wr(x"C000", x"F0");
        wr(x"C002", x"0F");
        rd(x"C000", '1', x"F0");
        rd(x"C040", '1', x"F0");
        rd(x"C084", '1', x"F0");
        rd(x"C0CC", '1', x"F0");
        rd(x"C002", '1', x"0F");
        rd(x"C082", '1', x"0F");
        assert pa_ddr = x"F0" and pb_ddr = x"0F"
            report "PIA DDR outputs mismatch" severity error;

        -- Select Port A/B data registers (CRA = $05: IRQA1 enabled, falling CA1; CRB = $04)
        wr(x"C001", x"05");
        wr(x"C003", x"04");
        rd(x"C001", '1', x"05");
        rd(x"C045", '1', x"05");
        rd(x"C003", '1', x"04");
        rd(x"C0C7", '1', x"04");

        -- Port A readback returns pa_in; Port B returns ORB on outputs, pb_in on inputs
        pa_in <= x"A5";
        pb_in <= x"B7";
        wr(x"C000", x"3C");
        wr(x"C002", x"96");
        rd(x"C000", '1', x"A5");
        rd(x"C0C4", '1', x"A5");
        rd(x"C002", '1', x"B6");
        rd(x"C046", '1', x"B6");
        assert pa_out = x"3C" and pb_out = x"96"
            report "PIA ORA/ORB outputs mismatch" severity error;

        -- Read side-effect timing on PIA: trigger CA1 falling edge -> IRQA1 = 1
        ca1 <= '0';
        wait for 60 ns;
        assert pia_irqa_n = '0' report "PIA IRQA_N did not assert on CA1 fall" severity error;
        ca1 <= '1';

        -- Reading CRA must show IRQA1 = 1 and NOT clear it
        rd(x"C001", '1', x"85");
        wait for 100 ns;
        assert pia_irqa_n = '0' report "Reading CRA cleared IRQA1" severity error;

        -- Reading Port A must NOT clear IRQA1 before PHI2 falls, and MUST clear it after
        wait for ADDR_DELAY;
        t_a    <= x"C000";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for PHI2_TIME - 10 ns;
        assert t_dd = '1' and t_d_out = x"A5"
            report "PIA Port A read mismatch during PHI2 high" severity error;
        assert pia_irqa_n = '0'
            report "PIA IRQA1 cleared early (before PHI2 fell)" severity error;
        wait for 10 ns;
        t_phi2 <= '0';
        wait for 100 ns;
        assert pia_irqa_n = '1'
            report "PIA IRQA1 not cleared after PHI2 fell" severity error;
        -- Confirm via CRA read on the next cycle
        rd(x"C001", '1', x"05");

        -- CA2 E-restore pulse mode (CRA = $2C): goes low after Port A read phi2_fall,
        -- restores high on the next phi2_fall
        wr(x"C001", x"2C");
        wait for 100 ns;
        assert ca2_oe = '1' and ca2_out = '1'
            report "PIA CA2 E-restore idle state wrong" severity error;
        wait for ADDR_DELAY;
        t_a    <= x"C000";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for PHI2_TIME - 10 ns;
        assert ca2_out = '1'
            report "PIA CA2 pulsed low before PHI2 fell" severity error;
        wait for 10 ns;
        t_phi2 <= '0';
        wait for 100 ns;
        assert ca2_out = '0'
            report "PIA CA2 did not pulse low after Port A read" severity error;
        rd(x"1FFF", '0', x"00");
        wait for 100 ns;
        assert ca2_out = '1'
            report "PIA CA2 did not restore high on next phi2_fall" severity error;

        -- CB2 E-restore pulse mode (CRB = $2C): goes low on first phi2_rise after
        -- Port B write, restores high on the following phi2_rise
        wr(x"C003", x"2C");
        wait for 100 ns;
        assert cb2_oe = '1' and cb2_out = '1'
            report "PIA CB2 E-restore idle state wrong" severity error;
        wr(x"C002", x"55");
        wait for 100 ns;
        assert cb2_out = '1'
            report "PIA CB2 went low before next phi2_rise" severity error;
        -- Cycle 1 after write: CB2 goes low after phi2_rise
        wait for ADDR_DELAY;
        t_a    <= x"1FFF";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 120 ns;
        assert cb2_out = '0'
            report "PIA CB2 did not go low on first phi2_rise after write" severity error;
        wait for PHI2_TIME - 120 ns;
        t_phi2 <= '0';
        -- Cycle 2 after write: CB2 restores high after next phi2_rise
        wait for ADDR_DELAY;
        t_a    <= x"1FFF";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 120 ns;
        assert cb2_out = '1'
            report "PIA CB2 did not restore high on second phi2_rise" severity error;
        wait for PHI2_TIME - 120 ns;
        t_phi2 <= '0';

        -- 20-cycle phase sweep with 0 ns write hold time on PIA DDRA
        wr(x"C001", x"00");
        hold_time := 0 ns;
        for i in 0 to 19 loop
            wr(x"C000", std_logic_vector(to_unsigned(16#10# + i, 8)));
            rd(x"C040", '1', std_logic_vector(to_unsigned(16#10# + i, 8)));
        end loop;
        hold_time := WDATA_HOLD;
        saved_ddra := std_logic_vector(to_unsigned(16#10# + 19, 8));

        ------------------------------------------------------------------------
        -- 7. ACIA integration through c1p_bus_if (pia_en = '1', acia_en = '1')
        ------------------------------------------------------------------------
        acia_en <= '1';
        rd(x"1FFF", '0', x"00");

        -- Master reset, then /1, 8E1, RX IRQ enabled (CR = $98)
        wr(x"C010", x"03");
        wr(x"C010", x"98");
        -- Status: TDRE=1, RDRF=0, IRQ=0 -> $02; verify mirrors too
        rd(x"C010", '1', x"02");
        rd(x"C012", '1', x"02");
        rd(x"C050", '1', x"02");
        rd(x"C094", '1', x"02");
        rd(x"C0DE", '1', x"02");

        -- Receive 0x5A on serial RX and verify read side-effect timing
        acia_rx_8e1(x"5A");
        wait for 40 ns;
        assert acia_irq_n = '0' report "ACIA IRQ_N did not assert on RDRF" severity error;

        -- Reading status shows IRQ=1, TDRE=1, RDRF=1 ($83) and does not clear RDRF
        rd(x"C010", '1', x"83");
        wait for 100 ns;
        assert acia_irq_n = '0' report "Reading ACIA status cleared RDRF" severity error;

        -- Reading RDR ($C011) must NOT clear RDRF before PHI2 falls, and MUST clear after
        wait for ADDR_DELAY;
        t_a    <= x"C011";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for PHI2_TIME - 10 ns;
        assert t_dd = '1' and t_d_out = x"5A"
            report "ACIA RDR read mismatch during PHI2 high" severity error;
        assert acia_irq_n = '0'
            report "ACIA RDRF cleared early (before PHI2 fell)" severity error;
        wait for 10 ns;
        t_phi2 <= '0';
        wait for 100 ns;
        assert acia_irq_n = '1'
            report "ACIA RDRF not cleared after PHI2 fell" severity error;
        rd(x"C010", '1', x"02");

        -- Deferred OVRN through c1p_bus_if (including ACIA mirrors)
        acia_rx_8e1(x"11");
        acia_rx_8e1(x"22");
        rd(x"C010", '1', x"83"); -- RDRF=1, OVRN=0 (deferred)
        rd(x"C051", '1', x"11"); -- first byte intact; phi2_fall exposes OVRN + $22
        rd(x"C010", '1', x"A3"); -- IRQ=1, OVRN=1, TDRE=1, RDRF=1
        rd(x"C0D1", '1', x"22"); -- overrun byte; phi2_fall clears RDRF and OVRN
        rd(x"C010", '1', x"02"); -- clean again

        -- TX through c1p_bus_if (write TDR, check TDRE=0, shift out 8E1, check TDRE=1)
        wr(x"C011", x"A3");
        rd(x"C010", '1', x"00"); -- TDRE=0
        acia_tx_check_8e1(x"A3");
        rd(x"C010", '1', x"02"); -- TDRE=1

        -- Timer range ($C020-$C03F, $C060, $C0E0) still never asserts T_DD
        rd(x"C020", '0', x"00");
        rd(x"C03F", '0', x"00");
        rd(x"C060", '0', x"00");
        rd(x"C0E0", '0', x"00");

        -- RAM at $4000/$4010 was never disturbed by PIA/ACIA accesses at $C000/$C010
        rd(x"4000", '1', x"40");
        rd(x"4010", '1', x"41");

        ------------------------------------------------------------------------
        -- 8. Glitch-free pia_en switching mid-PHI2-high
        ------------------------------------------------------------------------
        -- Turn PIA off mid-cycle during an active $C000 read: T_DD must stay '1'
        -- until PHI2 falls, then drop to '0' on the following cycle.
        wait for ADDR_DELAY;
        t_a    <= x"C000";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 100 ns;
        assert t_dd = '1' report "t_dd low before mid-cycle pia_en=0" severity error;
        pia_en <= '0';
        wait for 150 ns;
        assert t_dd = '1'
            report "t_dd glitched low mid-PHI2-high when pia_en dropped" severity error;
        wait for PHI2_TIME - 250 ns;
        t_phi2 <= '0';
        -- Next cycle: pia_en_r is now '0', so T_DD must stay '0'
        -- Turn PIA back on mid-cycle: T_DD must stay '0' until PHI2 falls
        wait for ADDR_DELAY;
        t_a    <= x"C000";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 100 ns;
        assert t_dd = '0' report "t_dd high after pia_en dropped" severity error;
        pia_en <= '1';
        wait for 150 ns;
        assert t_dd = '0'
            report "t_dd glitched high mid-PHI2-high when pia_en rose" severity error;
        wait for PHI2_TIME - 250 ns;
        t_phi2 <= '0';
        -- Next cycle: pia_en_r is '1' again
        rd(x"C000", '1', saved_ddra);

        ------------------------------------------------------------------------
        -- 9. Mid-cycle PHI2 dropout safety on ACIA read and PIA write
        ------------------------------------------------------------------------
        -- ACIA read dropout: RDRF must NOT be cleared by the late falling edge
        acia_rx_8e1(x"77");
        wait for ADDR_DELAY;
        t_a    <= x"C011";
        t_rw   <= '1';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for 100 ns;
        assert t_dd = '1' and t_d_out = x"77"
            report "ACIA RDR read wrong before dropout" severity error;
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1' and t_dd = '0'
            report "not in safe state after ACIA read PHI2 dropout" severity error;
        t_phi2 <= '0';
        wait for 100 ns;
        for i in 1 to 16 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        rd(x"C010", '1', x"83"); -- RDRF still set!
        rd(x"C011", '1', x"77"); -- byte still intact!

        -- PIA write dropout: DDRA must NOT be overwritten by the late falling edge
        wait for ADDR_DELAY;
        t_a    <= x"C000";
        t_rw   <= '0';
        wait for PHI1_TIME - ADDR_DELAY;
        t_phi2 <= '1';
        wait for WDATA_DELAY;
        t_d_in <= x"EE";
        wait for 15 us;
        assert bus_active = '0' and t_oe_n = '1'
            report "not in safe state after PIA write PHI2 dropout" severity error;
        t_phi2 <= '0';
        wait for WDATA_HOLD;
        t_d_in <= x"00";
        t_rw   <= '1';
        for i in 1 to 16 loop
            rd(x"1FFF", '0', x"00");
        end loop;
        rd(x"C000", '1', saved_ddra);

        -- 10. Interval timer clear strobes ($C020-$C03F, mirrored at $C060/$C0A0/$C0E0)
        assert timer_clr_cnt = 0
            report "timer_clr_stb pulsed while timer_en = '0'" severity error;
        timer_en <= '1';
        rd(x"1FFF", '0', x"00"); -- latch timer_en
        rd(x"C020", '0', x"00"); -- read must not assert T_DD or clear timer
        wait for 100 ns;
        assert timer_clr_cnt = 0
            report "read from $C020 pulsed timer_clr_stb" severity error;
        wr(x"C020", x"00");
        wr(x"C03F", x"00");
        wr(x"C060", x"00");
        wr(x"C0A0", x"00");
        wr(x"C0E0", x"00");
        wait for 100 ns;
        assert timer_clr_cnt = 5
            report "expected 5 timer_clr_stb pulses, got " & integer'image(timer_clr_cnt)
            severity error;

        report "tb_c1p_bus_if: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
