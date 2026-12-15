-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_acia6850: GHDL testbench for acia6850 (MC6850 ACIA).
--
-- Checks MC6850 datasheet behavior:
--   1. Reset and master reset (status cleared, TDRE inhibited while held,
--      external CTS/DCD preserved, RTS_N controlled by CR6:5).
--   2. All 8 word formats (7E2, 7O2, 7E1, 7O1, 8N2, 8N1, 8E1, 8O1): verifies
--      exact bit-serial TX waveform (start, LSB-first data, parity, 1/2 stop)
--      and RX loopback, including bit-7 stripping/don't-care in 7-bit modes.
--   3. All 3 clock divide ratios (/1, /16, /64), back-to-back double-buffered
--      TX/RX streaming, and false start bit rejection in /16 and /64.
--   4. Error flags: PE (even/odd/none), FE (missing stop bit, cleared on next
--      valid char), and deferred OVRN (RDR preserved until prior byte read,
--      OVRN + RDRF remain set until second read).
--   5. Read side effects occur only on rd_stb (not rs change or SR read).
--   6. Modem control & break: RTS_N, break level, CTS_N inhibiting TDRE/TX IRQ,
--      DCD_N carrier-loss latch, receiver inhibit, and SR->RDR clear sequence
--      (both transient DCD pulse and persistent DCD high).
--   7. TX and RX interrupt generation and clearing (irq_n and Status bit 7).
--   8. OSI 610 bootstrap ACIA sequence ($03, $58, /1 8E1, mid-stream resync).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_acia6850 is
end entity tb_acia6850;

architecture sim of tb_acia6850 is
    constant CLK_PERIOD : time := 20 ns;

    -- Status register bit indices
    constant ST_RDRF : natural := 0;
    constant ST_TDRE : natural := 1;
    constant ST_DCD  : natural := 2;
    constant ST_CTS  : natural := 3;
    constant ST_FE   : natural := 4;
    constant ST_OVRN : natural := 5;
    constant ST_PE   : natural := 6;
    constant ST_IRQ  : natural := 7;

    signal clk        : std_logic := '0';
    signal reset      : std_logic := '1';

    signal rs         : std_logic := '0';
    signal wdata      : std_logic_vector(7 downto 0) := (others => '0');
    signal rdata      : std_logic_vector(7 downto 0);
    signal wr_stb     : std_logic := '0';
    signal rd_stb     : std_logic := '0';

    signal irq_n      : std_logic;
    signal rx_ce      : std_logic := '0';
    signal rxd        : std_logic;
    signal tx_ce      : std_logic := '0';
    signal txd        : std_logic;

    signal dcd_n      : std_logic := '0';
    signal cts_n      : std_logic := '0';
    signal rts_n      : std_logic;

    signal loopback   : boolean := false;
    signal rxd_ext    : std_logic := '1';
    signal done       : boolean := false;

    function calc_parity(data    : std_logic_vector(7 downto 0);
                         is_8bit : boolean;
                         is_odd  : boolean) return std_logic is
        variable p : std_logic;
    begin
        p := data(0) xor data(1) xor data(2) xor data(3) xor
             data(4) xor data(5) xor data(6);
        if is_8bit then
            p := p xor data(7);
        end if;
        if is_odd then
            return not p;
        else
            return p;
        end if;
    end function calc_parity;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;
    rxd <= txd when loopback else rxd_ext;

    dut : entity work.acia6850
    port map (
        clk    => clk,
        reset  => reset,
        rs     => rs,
        wdata  => wdata,
        rdata  => rdata,
        wr_stb => wr_stb,
        rd_stb => rd_stb,
        irq_n  => irq_n,
        rx_ce  => rx_ce,
        rxd    => rxd,
        tx_ce  => tx_ce,
        txd    => txd,
        dcd_n  => dcd_n,
        cts_n  => cts_n,
        rts_n  => rts_n
    );

    stim : process
        procedure tick(n : in natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure tick;

        procedure acia_write(reg  : in std_logic;
                             data : in std_logic_vector(7 downto 0)) is
        begin
            wait until rising_edge(clk);
            rs     <= reg;
            wdata  <= data;
            wr_stb <= '1';
            wait until rising_edge(clk);
            wr_stb <= '0';
            wait until rising_edge(clk);
        end procedure acia_write;

        procedure acia_read(reg : in  std_logic;
                            val : out std_logic_vector(7 downto 0)) is
        begin
            wait until rising_edge(clk);
            rs <= reg;
            wait for 1 ns;
            val := rdata;
            rd_stb <= '1';
            wait until rising_edge(clk);
            rd_stb <= '0';
            wait until rising_edge(clk);
        end procedure acia_read;

        procedure pulse_rx(n : in natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
                rx_ce <= '1';
                wait until rising_edge(clk);
                rx_ce <= '0';
                wait for 1 ns;
            end loop;
        end procedure pulse_rx;

        procedure pulse_tx(n : in natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
                tx_ce <= '1';
                wait until rising_edge(clk);
                tx_ce <= '0';
                wait for 1 ns;
            end loop;
        end procedure pulse_tx;

        procedure pulse_both(n : in natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
                rx_ce <= '1';
                tx_ce <= '1';
                wait until rising_edge(clk);
                rx_ce <= '0';
                tx_ce <= '0';
                wait for 1 ns;
            end loop;
        end procedure pulse_both;

        -- Send one external bit to rxd_ext for `div` rx_ce ticks
        procedure rx_send_bit(b : in std_logic; div : in positive) is
        begin
            rxd_ext <= b;
            pulse_rx(div);
        end procedure rx_send_bit;

        -- Send one complete external frame to rxd_ext
        procedure rx_send_frame(data       : in std_logic_vector(7 downto 0);
                                is_8bit    : in boolean;
                                has_parity : in boolean;
                                is_odd     : in boolean;
                                div        : in positive;
                                bad_parity : in boolean := false;
                                bad_stop   : in boolean := false) is
            variable nbits : natural;
            variable pbit  : std_logic;
        begin
            if is_8bit then
                nbits := 8;
            else
                nbits := 7;
            end if;
            -- Start bit
            rx_send_bit('0', div);
            -- Data bits LSB first
            for i in 0 to nbits - 1 loop
                rx_send_bit(data(i), div);
            end loop;
            -- Optional parity bit
            if has_parity then
                pbit := calc_parity(data, is_8bit, is_odd);
                if bad_parity then
                    pbit := not pbit;
                end if;
                rx_send_bit(pbit, div);
            end if;
            -- Stop bit (1st)
            if bad_stop then
                rx_send_bit('0', div);
            else
                rx_send_bit('1', div);
            end if;
        end procedure rx_send_frame;

        -- Verify one word format (TX bit-by-bit AND RX loopback) in /1 mode
        procedure test_word_format(ws_bits    : in std_logic_vector(2 downto 0);
                                   is_8bit    : in boolean;
                                   has_parity : in boolean;
                                   is_odd     : in boolean;
                                   two_stop   : in boolean;
                                   test_byte  : in std_logic_vector(7 downto 0)) is
            variable cr_val     : std_logic_vector(7 downto 0);
            variable sr         : std_logic_vector(7 downto 0);
            variable got        : std_logic_vector(7 downto 0);
            variable exp_rx     : std_logic_vector(7 downto 0);
            variable nbits      : natural;
            variable exp_parity : std_logic;
        begin
            cr_val := "000" & ws_bits & "00"; -- /1, RTS_N low, IRQs off
            loopback <= true;
            acia_write('0', x"03"); -- master reset
            acia_write('0', cr_val);

            acia_read('0', sr);
            assert sr(ST_TDRE) = '1' and sr(ST_RDRF) = '0'
                report "format " & to_string(ws_bits) & ": bad initial status " & to_hstring(sr)
                severity error;

            -- Write TDR -> TDRE drops to 0
            acia_write('1', test_byte);
            acia_read('0', sr);
            assert sr(ST_TDRE) = '0'
                report "format " & to_string(ws_bits) & ": TDRE did not clear after TDR write"
                severity error;

            -- Tick 0: TX loads shift reg (TDRE->1) and outputs start bit '0'
            pulse_both(1);
            assert txd = '0'
                report "format " & to_string(ws_bits) & ": missing start bit" severity error;
            acia_read('0', sr);
            assert sr(ST_TDRE) = '1'
                report "format " & to_string(ws_bits) & ": TDRE did not set after TX load"
                severity error;

            if is_8bit then
                nbits := 8;
                exp_rx := test_byte;
            else
                nbits := 7;
                exp_rx := '0' & test_byte(6 downto 0);
            end if;

            -- Data bits LSB first
            for i in 0 to nbits - 1 loop
                pulse_both(1);
                assert txd = test_byte(i)
                    report "format " & to_string(ws_bits) & ": TX bit " & integer'image(i) &
                           " mismatch" severity error;
            end loop;

            -- Optional parity bit
            if has_parity then
                exp_parity := calc_parity(test_byte, is_8bit, is_odd);
                pulse_both(1);
                assert txd = exp_parity
                    report "format " & to_string(ws_bits) & ": TX parity bit mismatch"
                    severity error;
            end if;

            -- Stop bit 1 (also RX samples previous bit here, then stop bit on next tick)
            pulse_both(1);
            assert txd = '1'
                report "format " & to_string(ws_bits) & ": TX stop bit 1 not high"
                severity error;

            if two_stop then
                -- Next tick: RX samples stop bit 1 (completing RX!), TX outputs stop bit 2
                pulse_both(1);
                assert txd = '1'
                    report "format " & to_string(ws_bits) & ": TX stop bit 2 not high"
                    severity error;
                -- Verify TX is STILL in stop bit 2 by writing a 2nd byte and checking
                -- start bit doesn't appear until AFTER stop bit 2 ends!
                acia_write('1', x"55");
                pulse_tx(1);
                assert txd = '0'
                    report "format " & to_string(ws_bits) & ": 2-stop TX next start bit timing off"
                    severity error;
                -- Master reset clears the 2nd byte after we check the 1st byte in RDR
            else
                -- Next tick: RX samples stop bit 1 -> RDRF = 1
                pulse_both(1);
            end if;

            acia_read('0', sr);
            assert sr(ST_RDRF) = '1' and sr(ST_FE) = '0' and sr(ST_PE) = '0' and sr(ST_OVRN) = '0'
                report "format " & to_string(ws_bits) & ": bad RX status " & to_hstring(sr)
                severity error;

            acia_read('1', got);
            assert got = exp_rx
                report "format " & to_string(ws_bits) & ": RX got " & to_hstring(got) &
                       ", expected " & to_hstring(exp_rx) severity error;

            acia_read('0', sr);
            assert sr(ST_RDRF) = '0'
                report "format " & to_string(ws_bits) & ": RDRF did not clear after RDR read"
                severity error;

            loopback <= false;
        end procedure test_word_format;

        -- Test streaming 3 back-to-back bytes in loopback at divider /1, /16, or /64
        procedure test_divider_stream(cds_bits : in std_logic_vector(1 downto 0);
                                      div      : in positive) is
            type byte_arr_t is array (0 to 2) of std_logic_vector(7 downto 0);
            constant BYTES : byte_arr_t := (x"A5", x"3C", x"F1");
            variable sr  : std_logic_vector(7 downto 0);
            variable got : std_logic_vector(7 downto 0);
            variable rx_idx : natural := 0;
            variable tx_idx : natural := 0;
            variable guard  : natural := 0;
        begin
            loopback <= true;
            acia_write('0', x"03");
            acia_write('0', "000110" & cds_bits); -- 8E1 (11 bits/frame) + selected divider

            -- Queue byte 0 immediately
            acia_write('1', BYTES(0));
            tx_idx := 1;

            while rx_idx < 3 loop
                pulse_both(1);
                acia_read('0', sr);
                if sr(ST_TDRE) = '1' and tx_idx < 3 then
                    acia_write('1', BYTES(tx_idx));
                    tx_idx := tx_idx + 1;
                end if;
                if sr(ST_RDRF) = '1' then
                    assert sr(ST_FE) = '0' and sr(ST_PE) = '0' and sr(ST_OVRN) = '0'
                        report "div " & integer'image(div) & " stream error status " & to_hstring(sr)
                        severity error;
                    acia_read('1', got);
                    assert got = BYTES(rx_idx)
                        report "div " & integer'image(div) & " byte " & integer'image(rx_idx) &
                               " got " & to_hstring(got) & ", expected " & to_hstring(BYTES(rx_idx))
                        severity error;
                    rx_idx := rx_idx + 1;
                end if;
                guard := guard + 1;
                assert guard < 40 * div
                    report "div " & integer'image(div) & " stream timed out" severity failure;
            end loop;

            loopback <= false;
        end procedure test_divider_stream;

        variable sr  : std_logic_vector(7 downto 0);
        variable got : std_logic_vector(7 downto 0);
        type byte_vec_t is array (natural range <>) of std_logic_vector(7 downto 0);
        constant BOOT_BYTES : byte_vec_t(0 to 4) := (x"22", x"00", x"08", x"4C", x"AA");
        constant SIM_BYTE   : std_logic_vector(7 downto 0) := x"48";
    begin
        ------------------------------------------------------------------------
        -- 1. Reset & Master Reset
        ------------------------------------------------------------------------
        tick(3);
        reset <= '0';
        tick(2);

        -- Right after async reset: in master reset, TDRE inhibited (0), RTS_N high, IRQ off
        assert irq_n = '1' and txd = '1' and rts_n = '1'
            report "bad pin state after async reset" severity error;
        acia_read('0', sr);
        assert sr = x"00"
            report "status after reset expected 00, got " & to_hstring(sr) severity error;

        -- External CTS_N and DCD_N show in status even during master reset
        cts_n <= '1';
        dcd_n <= '1';
        tick(2);
        acia_read('0', sr);
        assert sr = x"0C"
            report "external CTS/DCD not reflected during master reset: " & to_hstring(sr)
            severity error;
        cts_n <= '0';
        dcd_n <= '0';
        tick(2);

        -- Release master reset (8E1, /1, RTS_N low): TDRE becomes 1
        acia_write('0', x"18");
        assert rts_n = '0' report "RTS_N should be low for CR6:5=00" severity error;
        acia_read('0', sr);
        assert sr = x"02"
            report "status after releasing master reset expected 02, got " & to_hstring(sr)
            severity error;

        -- Master reset with CR6:5 = 10 sets RTS_N high and inhibits TDRE again
        acia_write('0', x"43");
        assert rts_n = '1' report "RTS_N should be high for CR6:5=10 in master reset" severity error;
        acia_read('0', sr);
        assert sr = x"00" report "TDRE not inhibited during master reset" severity error;

        ------------------------------------------------------------------------
        -- 2. All 8 Word Formats (TX waveform + RX loopback)
        ------------------------------------------------------------------------
        -- Test with bit 7 = '1' on 7-bit formats to verify bit 7 is ignored on TX
        -- and stripped to '0' on RX!
        test_word_format("000", false, true,  false, true,  x"D5"); -- 7E2 (7-bit: $55)
        test_word_format("001", false, true,  true,  true,  x"A3"); -- 7O2 (7-bit: $23)
        test_word_format("010", false, true,  false, false, x"C1"); -- 7E1 (7-bit: $41)
        test_word_format("011", false, true,  true,  false, x"FE"); -- 7O1 (7-bit: $7E)
        test_word_format("100", true,  false, false, true,  x"96"); -- 8N2
        test_word_format("101", true,  false, false, false, x"E7"); -- 8N1
        test_word_format("110", true,  true,  false, false, x"5A"); -- 8E1
        test_word_format("111", true,  true,  true,  false, x"81"); -- 8O1

        ------------------------------------------------------------------------
        -- 3. All 3 Clock Divide Ratios (/1, /16, /64) + back-to-back streaming
        ------------------------------------------------------------------------
        test_divider_stream("00", 1);
        test_divider_stream("01", 16);
        test_divider_stream("10", 64);

        -- False start bit rejection in /16 (7 low ticks then high -> ignored)
        loopback <= false;
        rxd_ext  <= '1';
        acia_write('0', x"03");
        acia_write('0', x"19"); -- 8E1, /16
        rxd_ext <= '0';
        pulse_rx(7);
        rxd_ext <= '1';
        pulse_rx(200);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0'
            report "/16 false start bit (7 ticks) was not rejected" severity error;

        -- False start bit rejection in /64 (31 low ticks then high -> ignored)
        acia_write('0', x"03");
        acia_write('0', x"1A"); -- 8E1, /64
        rxd_ext <= '0';
        pulse_rx(31);
        rxd_ext <= '1';
        pulse_rx(800);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0'
            report "/64 false start bit (31 ticks) was not rejected" severity error;

        ------------------------------------------------------------------------
        -- 4. Error Flags: PE, FE, and Deferred OVRN
        ------------------------------------------------------------------------
        -- 4a. Parity Error (even parity, 8E1, /1)
        rxd_ext <= '1';
        acia_write('0', x"03");
        acia_write('0', x"18"); -- 8E1, /1
        rx_send_frame(x"5A", true, true, false, 1, bad_parity => true);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_PE) = '1' and sr(ST_FE) = '0'
            report "PE not set on bad even parity: " & to_hstring(sr) severity error;
        -- Reading SR must NOT clear RDRF or PE; reading RDR clears both
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_PE) = '1'
            report "SR read cleared RDRF/PE" severity error;
        acia_read('1', got);
        assert got = x"5A" report "PE byte data mismatch" severity error;
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0' and sr(ST_PE) = '0'
            report "RDR read did not clear RDRF/PE" severity error;

        -- 4b. Parity Error in odd parity (8O1, /1)
        acia_write('0', x"1C"); -- 8O1, /1
        rx_send_frame(x"33", true, true, true, 1, bad_parity => true);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_PE) = '1'
            report "PE not set on bad odd parity" severity error;
        acia_read('1', got);

        -- 4c. No parity mode (8N1): PE must stay 0
        acia_write('0', x"14"); -- 8N1, /1
        rx_send_frame(x"FF", true, false, false, 1);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_PE) = '0'
            report "PE set in no-parity mode" severity error;
        acia_read('1', got);

        -- 4d. Framing Error (missing stop bit)
        acia_write('0', x"18"); -- 8E1, /1
        rx_send_frame(x"42", true, true, false, 1, bad_stop => true);
        rxd_ext <= '1';
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_FE) = '1' and sr(ST_PE) = '0'
            report "FE not set on missing stop bit: " & to_hstring(sr) severity error;
        acia_read('1', got);
        assert got = x"42" report "FE byte data mismatch" severity error;
        -- Next valid frame clears FE
        rx_send_frame(x"43", true, true, false, 1);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_FE) = '0'
            report "FE did not clear on next valid character" severity error;
        acia_read('1', got);
        assert got = x"43" report "post-FE valid byte mismatch" severity error;

        -- 4e. Deferred Overrun (OVRN) per MC6850 datasheet pp. 8-9
        -- Send char 1 ($11), do NOT read; send char 2 ($22); send char 3 ($33).
        rx_send_frame(x"11", true, true, false, 1);
        rx_send_frame(x"22", true, true, false, 1);
        -- Before reading char 1: OVRN must still be 0, and RDR must hold $11!
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_OVRN) = '0'
            report "OVRN appeared before valid prior byte was read: " & to_hstring(sr)
            severity error;
        rx_send_frame(x"33", true, true, false, 1);
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_OVRN) = '0'
            report "OVRN appeared after 3rd byte before 1st byte read" severity error;

        -- Read #1 returns intact char 1 ($11) and NOW exposes OVRN=1 with RDRF=1
        acia_read('1', got);
        assert got = x"11"
            report "OVRN corrupted prior unread byte: got " & to_hstring(got) severity error;
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_OVRN) = '1'
            report "OVRN/RDRF not set after reading prior byte: " & to_hstring(sr)
            severity error;

        -- Read #2 returns last shift-reg byte ($33) and clears OVRN and RDRF
        acia_read('1', got);
        assert got = x"33"
            report "post-OVRN byte expected 33, got " & to_hstring(got) severity error;
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0' and sr(ST_OVRN) = '0'
            report "OVRN/RDRF not cleared after 2nd RDR read: " & to_hstring(sr)
            severity error;

        ------------------------------------------------------------------------
        -- 5. Read side effects only on rd_stb (changing rs alone does nothing)
        ------------------------------------------------------------------------
        rx_send_frame(x"77", true, true, false, 1);
        rs <= '1';
        tick(4);
        assert rdata = x"77" report "combinational RDR read mismatch" severity error;
        rs <= '0';
        tick(2);
        assert rdata(ST_RDRF) = '1' report "RDRF cleared without rd_stb" severity error;
        acia_read('1', got);
        assert got = x"77" report "RDR read after rs toggle mismatch" severity error;

        ------------------------------------------------------------------------
        -- 6. Modem control (RTS_N, Break, CTS_N, DCD_N) and Interrupts
        ------------------------------------------------------------------------
        -- RTS_N and Break for all 4 CR6:5 settings
        acia_write('0', x"18"); -- TC = 00: RTS_N=0, TX IRQ off, no break
        assert rts_n = '0' and txd = '1' and irq_n = '1' report "TC=00 failed" severity error;
        acia_write('0', x"38"); -- TC = 01: RTS_N=0, TX IRQ on (TDRE=1 -> irq_n=0!)
        assert rts_n = '0' and txd = '1' and irq_n = '0' report "TC=01 TX IRQ failed" severity error;
        acia_read('0', sr);
        assert sr(ST_IRQ) = '1' and sr(ST_TDRE) = '1' report "TX IRQ bit 7 not set" severity error;

        -- Writing TDR clears TDRE and TX IRQ
        acia_write('1', x"AA");
        assert irq_n = '1' report "TDR write did not clear TX IRQ" severity error;
        -- Shifting out byte makes TDRE=1 and re-asserts TX IRQ
        pulse_tx(1);
        assert irq_n = '0' report "TX load did not re-assert TX IRQ" severity error;

        -- CTS_N high inhibits TDRE and TX IRQ
        cts_n <= '1';
        tick(2);
        acia_read('0', sr);
        assert sr(ST_CTS) = '1' and sr(ST_TDRE) = '0' and sr(ST_IRQ) = '0' and irq_n = '1'
            report "CTS_N high did not inhibit TDRE/TX IRQ: " & to_hstring(sr) severity error;
        cts_n <= '0';
        tick(2);
        assert irq_n = '0' report "CTS_N low did not restore TX IRQ" severity error;

        -- TC = 10: RTS_N=1, TX IRQ off
        acia_write('0', x"58");
        assert rts_n = '1' and irq_n = '1' report "TC=10 failed" severity error;

        -- TC = 11: RTS_N=0, Break (txd = '0')
        acia_write('0', x"78");
        assert rts_n = '0' and txd = '0' and irq_n = '1' report "TC=11 Break failed" severity error;
        acia_write('0', x"03"); -- master reset cancels break
        assert txd = '1' report "master reset did not cancel break" severity error;

        -- RX IRQ on RDRF and OVRN (CR7 = 1 -> $98: RIE=1, TC=00, 8E1, /1)
        acia_write('0', x"98");
        assert irq_n = '1' report "spurious RX IRQ when empty" severity error;
        rx_send_frame(x"55", true, true, false, 1);
        assert irq_n = '0' report "RDRF did not assert RX IRQ" severity error;
        acia_read('0', sr);
        assert sr(ST_IRQ) = '1' and sr(ST_RDRF) = '1' report "SR IRQ/RDRF mismatch" severity error;
        acia_read('1', got);
        assert irq_n = '1' report "RDR read did not clear RX IRQ" severity error;

        -- OVRN keeps RX IRQ asserted until the overrun is read and cleared
        rx_send_frame(x"A1", true, true, false, 1);
        rx_send_frame(x"B2", true, true, false, 1);
        acia_read('1', got);
        assert got = x"A1" and irq_n = '0'
            report "OVRN RX IRQ not asserted after reading valid prior byte" severity error;
        acia_read('0', sr);
        assert sr(ST_IRQ) = '1' and sr(ST_OVRN) = '1' and sr(ST_RDRF) = '1'
            report "OVRN RX IRQ status mismatch: " & to_hstring(sr) severity error;
        acia_read('1', got);
        assert got = x"B2" and irq_n = '1'
            report "OVRN RX IRQ did not clear on 2nd RDR read" severity error;

        -- Simultaneous RDR read and incoming stop bit on the exact same clock edge:
        -- must transfer the new byte without false overrun!
        rx_send_frame(x"24", true, true, false, 1);
        -- Shift in next byte ($48, even parity = 0) up to the parity bit, leaving stop bit
        rx_send_bit('0', 1);           -- start
        for i in 0 to 7 loop
            rx_send_bit(SIM_BYTE(i), 1);
        end loop;
        rx_send_bit('0', 1);           -- even parity for $48 (2 ones -> 0)
        -- Drive stop bit ('1') + rx_ce='1' + rd_stb='1' on RDR simultaneously!
        wait until rising_edge(clk);
        rxd_ext <= '1';
        rs      <= '1';
        wait for 1 ns;
        got     := rdata;
        rx_ce   <= '1';
        rd_stb  <= '1';
        wait until rising_edge(clk);
        rx_ce   <= '0';
        rd_stb  <= '0';
        wait for 1 ns;
        assert got = x"24" report "simultaneous read/rx old byte mismatch" severity error;
        acia_read('0', sr);
        assert sr(ST_RDRF) = '1' and sr(ST_OVRN) = '0' and sr(ST_FE) = '0' and sr(ST_PE) = '0'
            report "simultaneous read/rx caused false overrun or missed byte: " & to_hstring(sr)
            severity error;
        acia_read('1', got);
        assert got = x"48" report "simultaneous read/rx new byte mismatch" severity error;
        assert irq_n = '1' report "simultaneous read/rx IRQ did not clear" severity error;

        -- DCD_N Case A: transient 0 -> 1 -> 0 pulse latches DCD & IRQ; requires SR then RDR read
        rx_send_frame(x"66", true, true, false, 1); -- put a byte in RDR first
        dcd_n <= '1';
        tick(2);
        -- DCD high initializes receiver (RDRF cleared) and latches DCD + IRQ
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0' and sr(ST_DCD) = '1' and sr(ST_IRQ) = '1' and irq_n = '0'
            report "DCD high did not clear RDRF / assert IRQ: " & to_hstring(sr) severity error;
        -- Drop DCD_N back low BEFORE we test RDR-only vs SR-then-RDR:
        -- Reset cleanly and test reading RDR WITHOUT reading SR first!
        acia_read('1', got); -- clears the previous one since we just read SR
        dcd_n <= '0';
        tick(2);
        assert irq_n = '1' report "DCD IRQ did not clear" severity error;

        -- Pulse DCD_N 0 -> 1 -> 0
        dcd_n <= '1'; tick(2);
        dcd_n <= '0'; tick(2);
        assert irq_n = '0' report "DCD transient pulse did not latch IRQ" severity error;
        -- Reading RDR alone (without reading SR first) must NOT clear DCD latch!
        acia_read('1', got);
        assert irq_n = '0' report "RDR read without prior SR read falsely cleared DCD" severity error;
        -- Now read SR, then read RDR -> clears both DCD status bit and IRQ
        acia_read('0', sr);
        assert sr(ST_DCD) = '1' and sr(ST_IRQ) = '1' report "DCD not latched before SR->RDR" severity error;
        acia_read('1', got);
        acia_read('0', sr);
        assert sr(ST_DCD) = '0' and sr(ST_IRQ) = '0' and irq_n = '1'
            report "SR->RDR did not clear transient DCD: " & to_hstring(sr) severity error;

        -- DCD_N Case B: persistent DCD_N = '1' -> SR then RDR clears IRQ, bit 2 stays '1'
        dcd_n <= '1';
        tick(2);
        assert irq_n = '0' report "persistent DCD did not assert IRQ" severity error;
        acia_read('0', sr);
        assert sr(ST_DCD) = '1' and sr(ST_IRQ) = '1' report "persistent DCD SR mismatch" severity error;
        acia_read('1', got);
        acia_read('0', sr);
        assert sr(ST_DCD) = '1' and sr(ST_IRQ) = '0' and irq_n = '1'
            report "persistent DCD: IRQ must clear while DCD bit stays 1: " & to_hstring(sr)
            severity error;
        dcd_n <= '0';
        tick(2);
        acia_read('0', sr);
        assert sr(ST_DCD) = '0' report "DCD bit did not follow dcd_n low" severity error;

        ------------------------------------------------------------------------
        -- 7. OSI 610 bootstrap sequence ($03, $58, /1 8E1, gap + header + resync)
        ------------------------------------------------------------------------
        -- Start with mid-stream garbage (arbitrary disk position), then an idle
        -- mark gap of 12 ones, then the bootstrap master reset ($03) + $58,
        -- then back-to-back 8E1 frames (header: $22, $00, $08, $4C, $AA).
        acia_write('0', x"03");
        acia_write('0', x"58"); -- /1, 8E1, RTS_N=1, IRQs off
        assert rts_n = '1' and irq_n = '1' report "bootstrap CR=$58 pin mismatch" severity error;

        -- Arbitrary misaligned stream (e.g. starting mid-byte), followed by idle mark gap
        rx_send_bit('0', 1);
        rx_send_bit('1', 1);
        rx_send_bit('0', 1);
        rx_send_bit('0', 1);
        for i in 1 to 12 loop
            rx_send_bit('1', 1);
        end loop;
        -- Drain any garbage byte framed during misaligned bits, then master reset as bootstrap does
        acia_write('0', x"03");
        acia_write('0', x"58");
        -- Gap of idle 1s after index / ACIA reset
        for i in 1 to 5 loop
            rx_send_bit('1', 1);
        end loop;
        acia_read('0', sr);
        assert sr(ST_RDRF) = '0' report "bootstrap RDRF set during idle gap" severity error;

        -- Stream back-to-back bytes with zero idle bits between frames
        for idx in BOOT_BYTES'range loop
            rx_send_frame(BOOT_BYTES(idx), true, true, false, 1);
            acia_read('0', sr);
            assert sr(ST_RDRF) = '1' and sr(ST_FE) = '0' and sr(ST_PE) = '0' and sr(ST_OVRN) = '0'
                report "bootstrap byte " & integer'image(idx) & " status error " & to_hstring(sr)
                severity error;
            acia_read('1', got);
            assert got = BOOT_BYTES(idx)
                report "bootstrap byte " & integer'image(idx) & " got " & to_hstring(got) &
                       ", expected " & to_hstring(BOOT_BYTES(idx)) severity error;
        end loop;

        report "tb_acia6850: all checks passed";
        done <= true;
        finish;
    end process stim;
end architecture sim;
