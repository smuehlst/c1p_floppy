-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_floppy_drive: unit testbench for floppy_drive + track_ram.
--
-- Covers:
--   1. Reset defaults and PIA Port A status bits (PA0..PA7).
--   2. Single-sided drive enable (PB5) and drive select (PA6 input/output).
--   3. Stepping (PB3 1->0, PB2 direction), Track 0 sensor (PA1), clamping at
--      0 and MAX_TRACK, invalidation of track_valid, no false step on PB5 rise.
--   4. Double-sided mode (PB5 = side select, ev_side_chg, per-drive side).
--   5. Index pulse width and rotation wrap at track_len (5.25" /8 and 8" /4).
--   6. Bit-stream reading across 32-bit word boundaries; idle '1' gating when
--      track_valid = 0, head unloaded, unmounted, or deselected.
--   7. Write-protect fault latch (PA2) and fault reset (PB4), plus writable
--      bit capture into track_ram and readback on next revolution.
--   8. Simultaneous APB buffer read/write collision with drive accesses.
--   9. Regression: index pulse (PA7) suppressed while track_valid = 0 during
--      step/reload, then resumes cleanly with valid data once track_valid = 1.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_floppy_drive is
end entity tb_floppy_drive;

architecture sim of tb_floppy_drive is
    constant CLK_PERIOD : time     := 20 ns;
    constant IDX_BITS   : positive := 16;
    constant MAX_TRK    : positive := 39;

    signal clk            : std_logic := '0';
    signal reset          : std_logic := '1';
    signal phi2_fall      : std_logic := '0';

    signal pa_in          : std_logic_vector(7 downto 0);
    signal pa_out         : std_logic_vector(7 downto 0) := (others => '1');
    signal pa_ddr         : std_logic_vector(7 downto 0) := (others => '0');
    signal pb_out         : std_logic_vector(7 downto 0) := (others => '1');
    signal pb_ddr         : std_logic_vector(7 downto 0) := (others => '1');

    signal rx_ce          : std_logic;
    signal rxd            : std_logic;
    signal tx_ce          : std_logic;
    signal txd            : std_logic := '1';

    signal drive_8inch    : std_logic := '0';
    signal double_sided   : std_logic := '0';
    signal track_len      : unsigned(16 downto 0) := to_unsigned(96, 17);
    signal mounted        : std_logic_vector(1 downto 0) := "00";
    signal wp             : std_logic_vector(1 downto 0) := "11";
    signal track_valid_wr : std_logic_vector(1 downto 0) := "00";
    signal track_valid_in : std_logic := '0';

    signal buf_rd_setup   : std_logic := '0';
    signal buf_wr_en      : std_logic := '0';
    signal buf_addr       : std_logic_vector(10 downto 0) := (others => '0');
    signal buf_wdata      : std_logic_vector(31 downto 0) := (others => '0');
    signal buf_rdata      : std_logic_vector(31 downto 0);

    signal ev_track_chg   : std_logic;
    signal ev_drive_chg   : std_logic;
    signal ev_side_chg    : std_logic;
    signal ev_written     : std_logic;

    signal cur_drive_o    : std_logic;
    signal cur_side_o     : std_logic;
    signal drive_en_o     : std_logic;
    signal head_load_o    : std_logic;
    signal write_en_o     : std_logic;
    signal index_o        : std_logic;
    signal track_valid_o  : std_logic;
    signal buf_drive_o    : std_logic;
    signal bit_pos_o      : std_logic_vector(15 downto 0);
    signal head_pos_0_o   : std_logic_vector(6 downto 0);
    signal head_pos_1_o   : std_logic_vector(6 downto 0);
    signal drive_side_o   : std_logic_vector(1 downto 0);
    signal fault_o        : std_logic_vector(1 downto 0);

    -- Sticky monitors for single-cycle event pulses
    signal seen_track_chg : std_logic := '0';
    signal seen_drive_chg : std_logic := '0';
    signal seen_side_chg  : std_logic := '0';
    signal seen_written   : std_logic := '0';
    signal clear_seen     : std_logic := '0';

    signal done           : boolean := false;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.floppy_drive
    generic map (
        INDEX_BITS => IDX_BITS,
        MAX_TRACK  => MAX_TRK
    )
    port map (
        clk            => clk,
        reset          => reset,
        phi2_fall      => phi2_fall,
        pa_in          => pa_in,
        pa_out         => pa_out,
        pa_ddr         => pa_ddr,
        pb_out         => pb_out,
        pb_ddr         => pb_ddr,
        rx_ce          => rx_ce,
        rxd            => rxd,
        tx_ce          => tx_ce,
        txd            => txd,
        drive_8inch    => drive_8inch,
        double_sided   => double_sided,
        track_len      => track_len,
        mounted        => mounted,
        wp             => wp,
        track_valid_wr => track_valid_wr,
        track_valid_in => track_valid_in,
        buf_rd_setup   => buf_rd_setup,
        buf_wr_en      => buf_wr_en,
        buf_addr       => buf_addr,
        buf_wdata      => buf_wdata,
        buf_rdata      => buf_rdata,
        ev_track_chg   => ev_track_chg,
        ev_drive_chg   => ev_drive_chg,
        ev_side_chg    => ev_side_chg,
        ev_written     => ev_written,
        cur_drive_o    => cur_drive_o,
        cur_side_o     => cur_side_o,
        drive_en_o     => drive_en_o,
        head_load_o    => head_load_o,
        write_en_o     => write_en_o,
        index_o        => index_o,
        track_valid_o  => track_valid_o,
        buf_drive_o    => buf_drive_o,
        bit_pos_o      => bit_pos_o,
        head_pos_0_o   => head_pos_0_o,
        head_pos_1_o   => head_pos_1_o,
        drive_side_o   => drive_side_o,
        fault_o        => fault_o
    );

    ev_latch : process (clk)
    begin
        if rising_edge(clk) then
            if clear_seen = '1' then
                seen_track_chg <= '0';
                seen_drive_chg <= '0';
                seen_side_chg  <= '0';
                seen_written   <= '0';
            else
                if ev_track_chg = '1' then seen_track_chg <= '1'; end if;
                if ev_drive_chg = '1' then seen_drive_chg <= '1'; end if;
                if ev_side_chg  = '1' then seen_side_chg  <= '1'; end if;
                if ev_written   = '1' then seen_written   <= '1'; end if;
            end if;
        end if;
    end process ev_latch;

    stim : process
        procedure tick(n : natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure tick;

        procedure clear_events is
        begin
            clear_seen <= '1';
            tick(1);
            clear_seen <= '0';
            tick(1);
        end procedure clear_events;

        procedure pulse_phi2(n : natural := 1) is
        begin
            for i in 1 to n loop
                phi2_fall <= '1';
                tick(1);
                phi2_fall <= '0';
                tick(4); -- 5 peri_clk cycles per phi2 (fast simulation)
            end loop;
        end procedure pulse_phi2;

        procedure buf_write_word(addr : natural; data : std_logic_vector(31 downto 0)) is
        begin
            buf_addr  <= std_logic_vector(to_unsigned(addr, 11));
            buf_wdata <= data;
            buf_wr_en <= '1';
            tick(1);
            buf_wr_en <= '0';
            tick(1);
        end procedure buf_write_word;

        procedure buf_read_word(addr : natural; data : out std_logic_vector(31 downto 0)) is
        begin
            buf_addr     <= std_logic_vector(to_unsigned(addr, 11));
            buf_rd_setup <= '1';
            tick(1);
            buf_rd_setup <= '0';
            wait for 1 ns;
            data := buf_rdata;
            tick(1);
        end procedure buf_read_word;

        procedure set_valid(drv : natural; val : std_logic) is
        begin
            track_valid_in <= val;
            if drv = 0 then
                track_valid_wr <= "01";
            else
                track_valid_wr <= "10";
            end if;
            tick(1);
            track_valid_wr <= "00";
            tick(3); -- let prefetch complete
        end procedure set_valid;

        procedure step_once(dir_to_0 : std_logic) is
        begin
            pb_out(2) <= dir_to_0;
            pb_out(3) <= '1';
            tick(2);
            pb_out(3) <= '0';
            tick(2);
            pb_out(3) <= '1';
            tick(2);
        end procedure step_once;

        procedure advance_one_bit(is_8inch : std_logic;
                                  got_bit  : out std_logic;
                                  rx_cnt   : out natural;
                                  tx_cnt   : out natural) is
            variable n_phi2 : natural;
            variable rc     : natural := 0;
            variable tc     : natural := 0;
            variable b      : std_logic := '1';
        begin
            if is_8inch = '1' then
                n_phi2 := 4;
            else
                n_phi2 := 8;
            end if;
            for p in 1 to n_phi2 loop
                phi2_fall <= '1';
                tick(1);
                if rx_ce = '1' then rc := rc + 1; b := rxd; end if;
                if tx_ce = '1' then tc := tc + 1; end if;
                phi2_fall <= '0';
                for k in 1 to 4 loop
                    tick(1);
                    if rx_ce = '1' then rc := rc + 1; b := rxd; end if;
                    if tx_ce = '1' then tc := tc + 1; end if;
                end loop;
            end loop;
            got_bit := b;
            rx_cnt  := rc;
            tx_cnt  := tc;
        end procedure advance_one_bit;

        constant WR_PAT  : std_logic_vector(31 downto 0) := x"DEADBEEF";
        variable b       : std_logic;
        variable rc      : natural;
        variable tc      : natural;
        variable word    : std_logic_vector(31 downto 0);
        variable w0      : std_logic_vector(31 downto 0);
        variable w1      : std_logic_vector(31 downto 0);
        variable w2      : std_logic_vector(31 downto 0);
        variable exp_bit : std_logic;
    begin
        tick(4);
        reset <= '0';
        tick(2);

        -- 1. Reset defaults: not mounted, WP=1, track 0, drive 0 selected (PB5=1, PA6 input=1)
        assert pa_in(0) = '1' and pa_in(4) = '1'
            report "Unmounted drives must report not ready (PA0/PA4=1)" severity error;
        assert pa_in(1) = '0'
            report "Track 0 sensor PA1 must be 0 at reset when selected" severity error;
        assert pa_in(2) = '1' and pa_in(3) = '1'
            report "Fault (PA2) and unused (PA3) must be 1 at reset" severity error;
        assert pa_in(5) = '0'
            report "WP (PA5) must be 0 when wp=1" severity error;
        assert pa_in(6) = '1'
            report "PA6 input must read back as 1 (drive 0)" severity error;
        assert pa_in(7) = '1'
            report "Index (PA7) must be 1 when unmounted" severity error;
        assert track_valid_o = '0' and rxd = '1'
            report "track_valid must be 0 and rxd idle high after reset" severity error;

        -- 2. Single-sided PB5=0 deselects drive: PA1/PA2/PA5/PA7 all go inactive '1'.
        --    Also verify PA7 stays inactive ('1') while mounted with track_valid=0,
        --    and activates once track_valid=1.
        mounted <= "01"; -- mount drive 0
        tick(2);
        assert pa_in(0) = '0' and pa_in(4) = '1'
            report "Mounted drive 0 must assert PA0=0, PA4=1" severity error;
        assert pa_in(7) = '1' and index_o = '0'
            report "Index must stay inactive while track_valid=0" severity error;

        set_valid(0, '1');
        assert pa_in(7) = '0' and index_o = '1'
            report "Index must be active at bit_pos=0 when mounted, selected, and valid" severity error;

        pb_out(5) <= '0';
        tick(2);
        assert drive_en_o = '0' and pa_in(1) = '1' and pa_in(5) = '1' and pa_in(7) = '1'
            report "PB5=0 in single-sided mode must deselect drive" severity error;
        -- Stepping while deselected must be ignored
        clear_events;
        step_once('0');
        assert unsigned(head_pos_0_o) = 0 and seen_track_chg = '0'
            report "Step while deselected must be ignored" severity error;
        -- Lowering PB3 while deselected then raising PB5 must NOT trigger a false step
        pb_out(3) <= '0';
        tick(2);
        pb_out(5) <= '1';
        tick(2);
        assert unsigned(head_pos_0_o) = 0 and seen_track_chg = '0'
            report "PB5 rise with PB3 already low must not cause false step" severity error;
        pb_out(3) <= '1';
        tick(2);
        set_valid(0, '0');

        -- 3. Stepping drive 0 in/out, Track 0 sensor, clamping, and track_valid clearing
        set_valid(0, '1');
        assert track_valid_o = '1' and buf_drive_o = '0'
            report "set_valid(0) failed" severity error;

        clear_events;
        -- Stepping out at track 0 must clamp at 0 and NOT invalidate track_valid
        step_once('1');
        assert unsigned(head_pos_0_o) = 0 and seen_track_chg = '0' and track_valid_o = '1'
            report "Step out at track 0 must not change track or invalidate" severity error;

        -- Step in to track 1
        step_once('0');
        assert unsigned(head_pos_0_o) = 1 and pa_in(1) = '1'
               and seen_track_chg = '1' and track_valid_o = '0'
            report "Step in to track 1 failed" severity error;

        -- Step in to MAX_TRK + 2 -> must clamp at MAX_TRK
        for i in 1 to MAX_TRK + 2 loop
            step_once('0');
        end loop;
        assert unsigned(head_pos_0_o) = MAX_TRK
            report "Head position did not clamp at MAX_TRACK" severity error;

        -- Step back to track 0
        for i in 1 to MAX_TRK loop
            step_once('1');
        end loop;
        assert unsigned(head_pos_0_o) = 0 and pa_in(1) = '0'
            report "Seek back to track 0 failed" severity error;

        -- 4. Drive 1 selection via PA6 (DDRA(6)=1, ORA(6)=0)
        mounted <= "11";
        set_valid(0, '1');
        clear_events;
        pa_ddr(6) <= '1';
        pa_out(6) <= '0';
        tick(3);
        assert cur_drive_o = '1' and pa_in(6) = '0'
               and seen_drive_chg = '1' and track_valid_o = '0'
            report "Switching to drive 1 failed" severity error;

        -- Step drive 1 to track 3; drive 0 must stay at track 0
        step_once('0');
        step_once('0');
        step_once('0');
        assert unsigned(head_pos_1_o) = 3 and unsigned(head_pos_0_o) = 0
            report "Per-drive head position isolation failed" severity error;

        -- Switch back to drive 0 via PA6 input (DDRA(6)=0 counts as 1)
        clear_events;
        pa_ddr(6) <= '0';
        tick(3);
        assert cur_drive_o = '0' and pa_in(6) = '1' and pa_in(1) = '0'
               and seen_drive_chg = '1'
            report "Switching back to drive 0 via PA6 input failed" severity error;

        -- 5. Double-sided mode: PB5=1 -> side 0, PB5=0 -> side 1
        double_sided <= '1';
        set_valid(0, '1');
        clear_events;
        pb_out(5) <= '0';
        tick(3);
        assert drive_en_o = '1' and cur_side_o = '1' and drive_side_o(0) = '1'
               and seen_side_chg = '1' and track_valid_o = '0'
            report "Double-sided switch to side 1 failed" severity error;
        clear_events;
        pb_out(5) <= '1';
        tick(3);
        assert cur_side_o = '0' and drive_side_o(0) = '0' and seen_side_chg = '1'
            report "Double-sided switch back to side 0 failed" severity error;
        double_sided <= '0';

        -- 6. Bit-stream reading across 32-bit word boundaries (5.25", track_len=96)
        w0 := x"A5C35A0F";
        w1 := x"12345678";
        w2 := x"FEDCBA98";
        buf_write_word(0, w0);
        buf_write_word(1, w1);
        buf_write_word(2, w2);
        track_len <= to_unsigned(96, 17);

        -- Head unloaded (PB7=1): rxd must stay '1' even with track_valid=1
        set_valid(0, '1');
        pb_out(7) <= '1';
        advance_one_bit('0', b, rc, tc);
        assert b = '1' and rc = 1 and tc = 1
            report "Head unloaded must output idle mark '1'" severity error;

        -- Reset rotation to bit 0 cleanly by advancing remaining 95 bits, then load head
        for i in 1 to 95 loop
            advance_one_bit('0', b, rc, tc);
        end loop;
        assert unsigned(bit_pos_o) = 0
            report "bit_pos did not wrap to 0 at track_len=96: "
                   & integer'image(to_integer(unsigned(bit_pos_o))) severity error;

        -- Load head and read all 96 bits; verify index pulse for 0..IDX_BITS-1
        pb_out(7) <= '0';
        tick(2);
        for pos in 0 to 95 loop
            if pos < IDX_BITS then
                assert index_o = '1' and pa_in(7) = '0'
                    report "Index must be active at pos " & integer'image(pos) severity error;
            else
                assert index_o = '0' and pa_in(7) = '1'
                    report "Index must be inactive at pos " & integer'image(pos) severity error;
            end if;

            advance_one_bit('0', b, rc, tc);
            assert rc = 1 and tc = 1
                report "Expected exactly 1 rx_ce and 1 tx_ce per 5.25-inch bit cell" severity error;

            if pos < 32 then
                exp_bit := w0(pos);
            elsif pos < 64 then
                exp_bit := w1(pos - 32);
            else
                exp_bit := w2(pos - 64);
            end if;
            assert b = exp_bit
                report "Read bit mismatch at pos " & integer'image(pos) severity error;
        end loop;
        assert unsigned(bit_pos_o) = 0
            report "bit_pos did not wrap after 96 bits" severity error;

        -- Verify track_valid=0 forces idle '1' even with head loaded
        set_valid(0, '0');
        advance_one_bit('0', b, rc, tc);
        assert b = '1'
            report "track_valid=0 must output idle mark '1'" severity error;
        for i in 1 to 95 loop
            advance_one_bit('0', b, rc, tc);
        end loop;

        -- 7. Write-protect fault latch & fault reset (PB4=0)
        set_valid(0, '1');
        clear_events;
        wp <= "11";
        txd <= '0';
        pb_out(0) <= '0'; -- write enable active while WP=1
        tick(2);
        assert fault_o(0) = '1' and pa_in(2) = '0'
            report "Write attempt on WP disk must latch fault (PA2=0)" severity error;
        advance_one_bit('0', b, rc, tc);
        assert seen_written = '0'
            report "Write on WP disk must not set ev_written" severity error;
        buf_read_word(0, word);
        assert word = w0
            report "Write on WP disk must not alter track buffer" severity error;
        pb_out(0) <= '1';
        tick(2);
        -- Fault stays latched until PB4=0
        assert fault_o(0) = '1' and pa_in(2) = '0'
            report "Fault must stay latched after write_en deasserts" severity error;
        pb_out(4) <= '0';
        tick(2);
        pb_out(4) <= '1';
        tick(2);
        assert fault_o(0) = '0' and pa_in(2) = '1'
            report "Fault reset (PB4=0) must clear fault" severity error;

        -- Finish revolution back to bit 0
        for i in 1 to 95 loop
            advance_one_bit('0', b, rc, tc);
        end loop;

        -- 8. Writable 8" mode (phi2/4): write 32 bits of 0xDEADBEEF into word 0
        --    while stressing concurrent APB reads on word 1, then verify readback
        drive_8inch <= '1';
        wp          <= "10"; -- drive 0 writable
        clear_events;
        pb_out(0)   <= '0'; -- write enable active
        for pos in 0 to 31 loop
            txd <= WR_PAT(pos);
            -- Issue an APB buffer read during the bit cell to test arbitration
            buf_addr     <= std_logic_vector(to_unsigned(1, 11));
            buf_rd_setup <= '1';
            phi2_fall    <= '1'; -- phi2_div = 0 (cell_start collides with APB read!)
            tick(1);
            buf_rd_setup <= '0';
            phi2_fall    <= '0';
            wait for 1 ns;
            assert buf_rdata = w1
                report "APB read corrupted during drive collision at pos "
                       & integer'image(pos) severity error;
            tick(4);
            -- Remaining 3 phi2_fall edges of the 8-inch bit cell
            pulse_phi2(3);
        end loop;
        pb_out(0) <= '1';
        tick(3);

        assert seen_written = '1'
            report "Writable track write must pulse ev_written" severity error;
        buf_read_word(0, word);
        assert word = x"DEADBEEF"
            report "Track buffer write mismatch: got " & to_hstring(word) severity error;

        -- Finish revolution (64 remaining bits) and read word 0 back via rxd
        for i in 1 to 64 loop
            advance_one_bit('1', b, rc, tc);
        end loop;
        assert unsigned(bit_pos_o) = 0
            report "bit_pos did not wrap in 8-inch mode" severity error;

        for pos in 0 to 31 loop
            advance_one_bit('1', b, rc, tc);
            assert rc = 1 and tc = 1
                report "Expected 1 rx_ce and 1 tx_ce per 8-inch bit cell" severity error;
            assert b = WR_PAT(pos)
                report "8-inch readback mismatch at pos " & integer'image(pos) severity error;
        end loop;

        -- 9. Regression (OS-65D ERR #9 on step/reload):
        --    Select drive 1, step across the index window while track_valid=0
        --    (simulating SD reload latency), verify PA7 never asserts during the
        --    invalid sweep, then set_valid(1, '1') and verify the next index pulse
        --    and immediately following track data read back cleanly.
        drive_8inch <= '0';
        wp          <= "11";
        pa_ddr(6)   <= '1';
        pa_out(6)   <= '0'; -- select drive 1
        pb_out(7)   <= '0'; -- head loaded
        tick(3);
        assert cur_drive_o = '1' and track_valid_o = '0'
            report "Drive 1 select did not invalidate track buffer" severity error;

        -- Advance to bit_pos = 0 first
        while unsigned(bit_pos_o) /= 0 loop
            advance_one_bit('0', b, rc, tc);
        end loop;

        -- Sweep across an entire revolution while track_valid=0:
        -- PA7 must stay '1' (no false index pulse) and rxd must stay idle '1'
        for pos in 0 to 95 loop
            assert index_o = '0' and pa_in(7) = '1'
                report "Index must stay suppressed while track_valid=0 at pos "
                       & integer'image(pos) severity error;
            advance_one_bit('0', b, rc, tc);
            assert b = '1'
                report "rxd must stay idle '1' while track_valid=0 at pos "
                       & integer'image(pos) severity error;
        end loop;
        assert unsigned(bit_pos_o) = 0
            report "bit_pos did not wrap cleanly during invalid sweep" severity error;

        -- Simulate firmware completing SD load of drive 1 track (word 0 = w0, word 1 = w1)
        -- right after bit_pos has passed IDX_BITS (the exact XQT CHESS1 failure case)
        buf_write_word(0, w0);
        buf_write_word(1, w1);
        buf_write_word(2, w2);
        for pos in 0 to IDX_BITS + 3 loop
            assert index_o = '0' and pa_in(7) = '1'
                report "Index must remain suppressed before set_valid at pos "
                       & integer'image(pos) severity error;
            advance_one_bit('0', b, rc, tc);
        end loop;

        set_valid(1, '1');
        assert index_o = '0' and pa_in(7) = '1'
            report "Index must be inactive past IDX_BITS even after set_valid" severity error;

        -- Advance to next wrap (bit_pos = 0); now index pulse must fire and data must follow
        while unsigned(bit_pos_o) /= 0 loop
            advance_one_bit('0', b, rc, tc);
        end loop;
        for pos in 0 to 31 loop
            if pos < IDX_BITS then
                assert index_o = '1' and pa_in(7) = '0'
                    report "Index must assert after set_valid at pos "
                           & integer'image(pos) severity error;
            else
                assert index_o = '0' and pa_in(7) = '1'
                    report "Index must deassert at IDX_BITS (pos "
                           & integer'image(pos) & ")" severity error;
            end if;
            advance_one_bit('0', b, rc, tc);
            assert b = w0(pos)
                report "Drive 1 post-index read mismatch at pos "
                       & integer'image(pos) severity error;
        end loop;

        report "tb_floppy_drive: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
