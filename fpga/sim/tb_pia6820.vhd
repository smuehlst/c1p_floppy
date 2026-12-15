-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_pia6820: GHDL testbench for pia6820 (MC6820 PIA).
--
-- Checks MC6820 datasheet behavior:
--   1. Reset state (all registers zero, IRQs inactive, CA2/CB2 inputs, no
--      spurious edge interrupts on idle-high or idle-low inputs).
--   2. DDRA/DDRB vs. Port A/B selection via CRx(2), read-only CRx(7:6).
--   3. Port A (reads pin levels pa_in) vs. Port B (reads ORB for outputs,
--      pb_in for inputs).
--   4. CA1/CB1 falling & rising edge detection, IRQ masking, read side effects
--      (Port A/B read clears only its own side; DDR/CR reads & writes do not).
--   5. CA2/CB2 input modes (edge polarity, masking, cleared on port read and
--      when switching CRx(5) to output mode).
--   6. CA2 output modes: 100 handshake, 101 E-restore pulse, 110 low, 111 high.
--   7. CB2 output modes: 100 handshake, 101 E-restore pulse, 110 low, 111 high.
--   8. OSI 610 bootstrap PIA initialization and seek/head/index sequence.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_pia6820 is
end entity tb_pia6820;

architecture sim of tb_pia6820 is
    constant CLK_PERIOD : time := 20 ns;

    signal clk      : std_logic := '0';
    signal reset    : std_logic := '1';

    signal rs       : std_logic_vector(1 downto 0) := "00";
    signal wdata    : std_logic_vector(7 downto 0) := (others => '0');
    signal rdata    : std_logic_vector(7 downto 0);
    signal wr_stb   : std_logic := '0';
    signal rd_stb   : std_logic := '0';
    signal e_rise   : std_logic := '0';
    signal e_fall   : std_logic := '0';

    signal irqa_n   : std_logic;
    signal irqb_n   : std_logic;

    signal pa_in    : std_logic_vector(7 downto 0) := x"FF";
    signal pa_out   : std_logic_vector(7 downto 0);
    signal pa_ddr   : std_logic_vector(7 downto 0);

    signal pb_in    : std_logic_vector(7 downto 0) := x"00";
    signal pb_out   : std_logic_vector(7 downto 0);
    signal pb_ddr   : std_logic_vector(7 downto 0);

    signal ca1      : std_logic := '1';
    signal ca2_in   : std_logic := '1';
    signal ca2_out  : std_logic;
    signal ca2_oe   : std_logic;

    signal cb1      : std_logic := '1';
    signal cb2_in   : std_logic := '1';
    signal cb2_out  : std_logic;
    signal cb2_oe   : std_logic;

    signal done     : boolean := false;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.pia6820
    port map (
        clk      => clk,
        reset    => reset,
        rs       => rs,
        wdata    => wdata,
        rdata    => rdata,
        wr_stb   => wr_stb,
        rd_stb   => rd_stb,
        e_rise   => e_rise,
        e_fall   => e_fall,
        irqa_n   => irqa_n,
        irqb_n   => irqb_n,
        pa_in    => pa_in,
        pa_out   => pa_out,
        pa_ddr   => pa_ddr,
        pb_in    => pb_in,
        pb_out   => pb_out,
        pb_ddr   => pb_ddr,
        ca1      => ca1,
        ca2_in   => ca2_in,
        ca2_out  => ca2_out,
        ca2_oe   => ca2_oe,
        cb1      => cb1,
        cb2_in   => cb2_in,
        cb2_out  => cb2_out,
        cb2_oe   => cb2_oe
    );

    stim : process
        procedure tick(n : in natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure tick;

        -- Simulate one E (PHI2) bus cycle with no PIA access (for E-restore tests)
        procedure e_idle_cycle is
        begin
            wait until rising_edge(clk);
            e_rise <= '1';
            wait until rising_edge(clk);
            e_rise <= '0';
            tick(2);
            e_fall <= '1';
            wait until rising_edge(clk);
            e_fall <= '0';
            tick(1);
        end procedure e_idle_cycle;

        -- Simulate one E (PHI2) write cycle to PIA register reg
        procedure pia_write(reg  : in std_logic_vector(1 downto 0);
                            data : in std_logic_vector(7 downto 0)) is
        begin
            wait until rising_edge(clk);
            rs     <= reg;
            wdata  <= data;
            e_rise <= '1';
            wait until rising_edge(clk);
            e_rise <= '0';
            tick(2);
            wr_stb <= '1';
            e_fall <= '1';
            wait until rising_edge(clk);
            wr_stb <= '0';
            e_fall <= '0';
            tick(1);
        end procedure pia_write;

        -- Simulate one E (PHI2) read cycle from PIA register reg.
        -- Samples rdata during E high (before rd_stb/e_fall side effects).
        procedure pia_read(reg : in  std_logic_vector(1 downto 0);
                           val : out std_logic_vector(7 downto 0)) is
        begin
            wait until rising_edge(clk);
            rs     <= reg;
            e_rise <= '1';
            wait until rising_edge(clk);
            e_rise <= '0';
            tick(1);
            val := rdata;
            tick(1);
            rd_stb <= '1';
            e_fall <= '1';
            wait until rising_edge(clk);
            rd_stb <= '0';
            e_fall <= '0';
            tick(1);
        end procedure pia_read;

        procedure check_read(reg      : in std_logic_vector(1 downto 0);
                             expected : in std_logic_vector(7 downto 0);
                             msg      : in string) is
            variable got : std_logic_vector(7 downto 0);
        begin
            pia_read(reg, got);
            assert got = expected
                report msg & ": got " & to_hstring(got) & ", expected " & to_hstring(expected)
                severity error;
        end procedure check_read;

        variable v : std_logic_vector(7 downto 0);
    begin
        -- 1. Reset state (with CA1/CA2/CB1/CB2 idle high: no false edges!)
        tick(3);
        reset <= '0';
        tick(3);

        assert pa_ddr = x"00" and pb_ddr = x"00" and pa_out = x"00" and pb_out = x"00"
            report "port outputs/DDR non-zero after reset" severity error;
        assert irqa_n = '1' and irqb_n = '1'
            report "IRQs active after reset" severity error;
        assert ca2_oe = '0' and cb2_oe = '0'
            report "CA2/CB2 oe high after reset" severity error;

        check_read("00", x"00", "DDRA after reset");
        check_read("01", x"00", "CRA after reset");
        check_read("10", x"00", "DDRB after reset");
        check_read("11", x"00", "CRB after reset");

        -- Also verify reset with CA1/CA2/CB1/CB2 idle low produces no false edges
        ca1 <= '0'; ca2_in <= '0'; cb1 <= '0'; cb2_in <= '0';
        reset <= '1';
        tick(2);
        reset <= '0';
        tick(3);
        check_read("01", x"00", "CRA after idle-low reset");
        check_read("11", x"00", "CRB after idle-low reset");

        -- 2. DDRA/DDRB vs Port A/B selection, and read-only bits 7:6 of CRA/CRB
        pia_write("00", x"0F");  -- DDRA = $0F (CRA(2)=0)
        pia_write("10", x"F0");  -- DDRB = $F0 (CRB(2)=0)
        assert pa_ddr = x"0F" and pb_ddr = x"F0"
            report "DDR outputs mismatch" severity error;
        check_read("00", x"0F", "DDRA readback");
        check_read("10", x"F0", "DDRB readback");

        -- Attempting to write bits 7:6 of CRA/CRB must be ignored
        pia_write("01", x"C4");  -- bit 2 = 1, bits 7:6 = 11 (must not stick)
        pia_write("11", x"C4");
        check_read("01", x"04", "CRA bits 7:6 must be read-only");
        check_read("11", x"04", "CRB bits 7:6 must be read-only");

        -- 3. Port A vs Port B readback semantics
        -- Port A: ORA = $A5, DDRA = $0F, pa_in = $53 -> reading Port A returns pa_in ($53)
        pa_in <= x"53";
        pia_write("00", x"A5");
        assert pa_out = x"A5" report "pa_out mismatch" severity error;
        check_read("00", x"53", "Port A must return pin levels pa_in");

        -- Port B: ORB = $A5, DDRB = $F0, pb_in = $3C -> upper nibble from ORB ($A),
        -- lower nibble from pb_in ($C) => $AC (ignoring pb_in(7:4) = $3)
        pb_in <= x"3C";
        pia_write("10", x"A5");
        assert pb_out = x"A5" report "pb_out mismatch" severity error;
        check_read("10", x"AC", "Port B must return ORB on outputs, pb_in on inputs");

        -- Verify DDRA/DDRB preserved when CRx(2) switched back to 0
        pia_write("01", x"00");
        pia_write("11", x"00");
        check_read("00", x"0F", "DDRA preserved");
        check_read("10", x"F0", "DDRB preserved");
        pia_write("01", x"04");
        pia_write("11", x"04");

        -- 4. CA1 & CB1 edge detection, masking, and read side effects
        -- Falling-edge mode (CRx(1)=0), IRQ masked (CRx(0)=0)
        ca1 <= '0';
        tick(2);
        ca1 <= '1';  -- rising edge: must be ignored when CRA(1)=0
        tick(2);
        check_read("01", x"04", "CA1 rising edge ignored in falling mode");
        assert irqa_n = '1' report "irqa_n low on ignored edge" severity error;

        ca1 <= '0';  -- falling edge: sets IRQA1 (bit 7), but masked so irqa_n stays '1'
        tick(2);
        check_read("01", x"84", "CA1 falling edge sets IRQA1");
        assert irqa_n = '1' report "irqa_n low while masked" severity error;

        -- Unmask CA1 IRQ (CRA(0)=1): irqa_n must assert immediately
        pia_write("01", x"05");
        assert irqa_n = '0' report "irqa_n not asserted after unmasking" severity error;

        -- Reading DDRA (CRA(2)=0), writing Port A, or reading Port B must NOT clear IRQA1
        pia_write("01", x"01");  -- CRA(2)=0
        check_read("00", x"0F", "DDRA read");
        assert irqa_n = '0' report "DDRA read falsely cleared IRQA1" severity error;
        pia_write("01", x"05");  -- CRA(2)=1
        pia_write("00", x"55");  -- Port A write
        assert irqa_n = '0' report "Port A write falsely cleared IRQA1" severity error;
        check_read("10", x"AC", "Port B read");
        assert irqa_n = '0' report "Port B read falsely cleared IRQA1" severity error;

        -- Note: merely putting rs="00" without rd_stb must NOT clear IRQA1
        rs <= "00";
        tick(3);
        assert irqa_n = '0' report "IRQA1 cleared without rd_stb" severity error;

        -- Reading Port A (with rd_stb) clears IRQA1 and deasserts irqa_n
        check_read("00", x"53", "Port A read clears IRQA1");
        assert irqa_n = '1' report "irqa_n not cleared by Port A read" severity error;
        check_read("01", x"05", "IRQA1 cleared in CRA");

        -- Rising-edge mode on CB1 (CRB(1)=1, CRB(0)=1 -> $07)
        cb1 <= '1';
        tick(2);
        pia_write("11", x"07");
        cb1 <= '0';  -- falling edge ignored in rising mode
        tick(2);
        check_read("11", x"07", "CB1 falling edge ignored in rising mode");
        assert irqb_n = '1' report "irqb_n low on ignored CB1 edge" severity error;

        cb1 <= '1';  -- rising edge sets IRQB1 and asserts irqb_n
        tick(2);
        assert irqb_n = '0' report "irqb_n not asserted on CB1 rising edge" severity error;
        check_read("11", x"87", "IRQB1 set in CRB");

        -- Reading Port A must NOT clear IRQB1; reading Port B clears IRQB1
        check_read("00", x"53", "Port A read does not clear IRQB1");
        assert irqb_n = '0' report "Port A read falsely cleared IRQB1" severity error;
        check_read("10", x"AC", "Port B read clears IRQB1");
        assert irqb_n = '1' report "irqb_n not cleared by Port B read" severity error;
        check_read("11", x"07", "IRQB1 cleared in CRB");

        -- 5. CA2 & CB2 input modes (CRx(5)=0)
        -- CA2 rising edge, IRQ enabled: CRA = 0001_1100 = $1C (bit 4=1, bit 3=1, bit 2=1)
        ca2_in <= '0';
        tick(2);
        pia_write("01", x"1C");
        assert ca2_oe = '0' report "ca2_oe high in input mode" severity error;
        ca2_in <= '1';
        tick(2);
        assert irqa_n = '0' report "irqa_n not asserted on CA2 rising edge" severity error;
        check_read("01", x"5C", "IRQA2 set in CRA");
        -- Switching CRA(5)=1 (output mode) must clear IRQA2 and deassert irqa_n
        pia_write("01", x"3C"); -- bits 5:3 = 111 (manual high)
        assert irqa_n = '1' report "irqa_n stayed low after switching CA2 to output" severity error;
        check_read("01", x"3C", "IRQA2 cleared when CA2 switched to output");
        -- Edges on ca2_in in output mode must be ignored
        ca2_in <= '0'; tick(2); ca2_in <= '1'; tick(2);
        check_read("01", x"3C", "CA2 edges ignored in output mode");

        -- CB2 falling edge, masked (CRB = $04), then enabled ($0C), then cleared by Port B read
        cb2_in <= '1';
        tick(2);
        pia_write("11", x"04");
        assert cb2_oe = '0' report "cb2_oe high in input mode" severity error;
        cb2_in <= '0';
        tick(2);
        check_read("11", x"44", "IRQB2 set on CB2 falling edge");
        assert irqb_n = '1' report "irqb_n low while CB2 IRQ masked" severity error;
        pia_write("11", x"0C");
        assert irqb_n = '0' report "irqb_n not low after unmasking CB2 IRQ" severity error;
        check_read("10", x"AC", "Port B read clears IRQB2");
        assert irqb_n = '1' report "irqb_n not cleared after Port B read" severity error;

        -- 6. CA2 output modes (CRA(5)=1)
        -- 6a. Manual low (110 -> CRA = $34) and manual high (111 -> CRA = $3C)
        pia_write("01", x"34");
        assert ca2_oe = '1' and ca2_out = '0' report "CA2 manual low failed" severity error;
        pia_write("01", x"3C");
        assert ca2_oe = '1' and ca2_out = '1' report "CA2 manual high failed" severity error;

        -- 6b. Handshake mode (100 -> CRA = $24, CA1 falling edge active)
        ca1 <= '1';
        tick(2);
        pia_write("01", x"24");
        assert ca2_oe = '1' and ca2_out = '1' report "CA2 handshake should start high" severity error;
        -- Reading Port B must not drop CA2
        pia_read("10", v);
        assert ca2_out = '1' report "Port B read falsely dropped CA2" severity error;
        -- Reading Port A drops CA2 low on E falling edge
        pia_read("00", v);
        assert ca2_out = '0' report "CA2 handshake did not go low on Port A read" severity error;
        -- Idle E cycles must NOT restore CA2 in handshake mode
        e_idle_cycle;
        assert ca2_out = '0' report "CA2 handshake falsely restored on E edge" severity error;
        -- Active CA1 transition (falling edge) restores CA2 high and sets IRQA1
        ca1 <= '0';
        tick(2);
        assert ca2_out = '1' report "CA2 handshake did not restore on CA1 active edge" severity error;
        check_read("01", x"A4", "IRQA1 set by CA1 handshake ack");

        -- 6c. E-restore pulse mode (101 -> CRA = $2C)
        pia_write("01", x"2C");
        assert ca2_out = '1' report "CA2 pulse should start high" severity error;
        pia_read("00", v);  -- also clears IRQA1
        assert ca2_out = '0' report "CA2 pulse did not go low on Port A read" severity error;
        -- Next E falling edge restores CA2 high
        e_idle_cycle;
        assert ca2_out = '1' report "CA2 pulse did not restore on next E falling edge" severity error;
        -- Back-to-back Port A reads keep CA2 low until following non-read E fall
        pia_read("00", v);
        assert ca2_out = '0' report "CA2 pulse low after 1st read" severity error;
        pia_read("00", v);
        assert ca2_out = '0' report "CA2 pulse must stay low on back-to-back read" severity error;
        e_idle_cycle;
        assert ca2_out = '1' report "CA2 pulse restored after back-to-back reads" severity error;

        -- 7. CB2 output modes (CRB(5)=1)
        -- 7a. Manual low (110 -> CRB = $34) and manual high (111 -> CRB = $3C)
        pia_write("11", x"34");
        assert cb2_oe = '1' and cb2_out = '0' report "CB2 manual low failed" severity error;
        pia_write("11", x"3C");
        assert cb2_oe = '1' and cb2_out = '1' report "CB2 manual high failed" severity error;

        -- 7b. Handshake mode (100 -> CRB = $26, CB1 rising edge active)
        cb1 <= '0';
        tick(2);
        pia_write("11", x"26");
        assert cb2_oe = '1' and cb2_out = '1' report "CB2 handshake should start high" severity error;
        -- Writing Port A must not drop CB2
        pia_write("00", x"11");
        e_idle_cycle;
        assert cb2_out = '1' report "Port A write falsely dropped CB2" severity error;
        -- Writing Port B: CB2 stays high right after wr_stb (E fall), drops on NEXT E rise!
        pia_write("10", x"77");
        assert cb2_out = '1' report "CB2 handshake dropped before next E rise" severity error;
        wait until rising_edge(clk);
        e_rise <= '1';
        wait until rising_edge(clk);
        e_rise <= '0';
        tick(1);
        assert cb2_out = '0' report "CB2 handshake did not go low on next E rise" severity error;
        -- Subsequent E cycles must NOT restore CB2 in handshake mode
        e_idle_cycle;
        assert cb2_out = '0' report "CB2 handshake falsely restored on E edge" severity error;
        -- Active CB1 transition (rising edge) restores CB2 high
        cb1 <= '1';
        tick(2);
        assert cb2_out = '1' report "CB2 handshake did not restore on CB1 active edge" severity error;
        check_read("11", x"A6", "IRQB1 set by CB1 handshake ack");

        -- 7c. E-restore pulse mode (101 -> CRB = $2C)
        pia_write("11", x"2C");
        pia_read("10", v); -- clear IRQB1
        assert cb2_out = '1' report "CB2 pulse should start high" severity error;
        pia_write("10", x"88");
        assert cb2_out = '1' report "CB2 pulse dropped before first E rise" severity error;
        -- First E rise after write -> CB2 goes low
        wait until rising_edge(clk);
        e_rise <= '1';
        wait until rising_edge(clk);
        e_rise <= '0';
        tick(1);
        assert cb2_out = '0' report "CB2 pulse did not go low on first E rise" severity error;
        -- E fall does NOT restore CB2
        wait until rising_edge(clk);
        e_fall <= '1';
        wait until rising_edge(clk);
        e_fall <= '0';
        tick(1);
        assert cb2_out = '0' report "CB2 pulse restored on E fall instead of E rise" severity error;
        -- Next E rise -> CB2 restores high
        wait until rising_edge(clk);
        e_rise <= '1';
        wait until rising_edge(clk);
        e_rise <= '0';
        tick(1);
        assert cb2_out = '1' report "CB2 pulse did not restore on next E rise" severity error;

        -- 8. OSI 610 bootstrap PIA sequence (docs/osi/c1p_disk_bootstrap.md $FC0C-$FC5D)
        reset <= '1'; tick(2); reset <= '0'; tick(2);
        pa_in <= x"FE"; -- Drive 1 ready (PA0=0), not track 0 (PA1=1), no index (PA7=1)
        pia_write("01", x"00"); -- CRA = $00 (select DDRA)
        pia_write("00", x"00"); -- DDRA = $00 (all inputs)
        pia_write("01", x"04"); -- CRA = $04 (select Port A)
        pia_write("11", x"00"); -- CRB = $00 (select DDRB)
        pia_write("10", x"FF"); -- DDRB = $FF (all outputs)
        pia_write("11", x"04"); -- CRB = $04 (select Port B)
        pia_write("10", x"FF"); -- ORB = $FF (head lifted, step high, PB5=1)
        assert pa_ddr = x"00" and pb_ddr = x"FF" and pb_out = x"FF"
            report "OSI bootstrap PIA setup mismatch" severity error;

        -- Step toward track 39 (PB2=0, PB3 1->0->1)
        pia_write("10", x"FB");
        assert pb_out = x"FB" report "bootstrap direction set mismatch" severity error;
        pia_write("10", x"F3"); -- PB3 low
        assert pb_out = x"F3" report "bootstrap step low mismatch" severity error;
        pia_write("10", x"FB"); -- PB3 high
        -- Track 0 reached (PA1=0)
        pa_in <= x"FC";
        check_read("00", x"FC", "bootstrap track 0 read");
        -- Load head (PB7=0 -> ORB=$7F) and poll index (PA7=0 then PA7=1)
        pia_write("10", x"7F");
        assert pb_out = x"7F" report "bootstrap head load mismatch" severity error;
        pa_in <= x"7C"; -- index hole active (PA7=0)
        check_read("00", x"7C", "bootstrap index active read");
        pa_in <= x"FC"; -- index hole ended (PA7=1)
        check_read("00", x"FC", "bootstrap index inactive read");

        report "tb_pia6820: all checks passed";
        done <= true;
        finish;
    end process stim;
end architecture sim;
