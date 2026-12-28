-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- floppy_drive: OSI 610 floppy drive model (2 drives, 5.25" / 8", single- or
-- double-sided) with a shared 8 KB (65,536-bit) track buffer in BRAM.
--
-- Runs entirely in peri_clk (50 MHz), locked to the 6502 bus via phi2_fall
-- strobes from c1p_bus_if:
--   - Bit clock: phi2 / 8 (5.25", 125 kbit/s) or phi2 / 4 (8", 250 kbit/s).
--   - At cell_start (phi2_div = 0): pulses tx_ce so acia6850 updates txd for
--     the current bit cell, and prefetches the 32-bit track word from BRAM.
--   - At cell_mid (phi2_div = 4 for 5.25", 2 for 8"): presents the bit cell
--     on rxd and pulses rx_ce so acia6850 samples it; when writing, captures
--     acia6850's stable mid-cell txd into the track buffer; advances bit_pos
--     wrapping at track_len (1..65536).
--
-- Drive numbering:
--   - Index 0 (DRIVE0) = OSI Drive 1 (PA0 ready, PA6 = '1')
--   - Index 1 (DRIVE1) = OSI Drive 2 (PA4 ready, PA6 = '0')
--
-- PIA port mapping (active-low J3 signals, open-collector Port B with pull-ups):
--   Port A (to pia6820 pa_in):
--     PA0: Drive 1 ready (0 = ready = mounted(0))
--     PA1: Track 0 (0 = selected drive head on track 0)
--     PA2: Fault (0 = write attempted on write-protected disk)
--     PA3: Unused (soft-sectored), tied '1'
--     PA4: Drive 2 ready (0 = ready = mounted(1))
--     PA5: Write protect (0 = selected drive protected)
--     PA6: Drive select readback (1 = drive 1, 0 = drive 2; input counts as 1)
--     PA7: Index (0 = index hole, bit_pos < INDEX_BITS when selected, mounted,
--                 and active track buffer is valid)
--   Port B (from pia6820 pb_out/pb_ddr, pulled up when input):
--     PB0: Write enable (0 = write)
--     PB1: Erase enable (0 = erase; tracked via PB0)
--     PB2: Direction (0 = step in toward higher track, 1 = step out toward 0)
--     PB3: Step (1 -> 0 transition moves selected drive one track)
--     PB4: Fault reset (0 = clear fault on selected drive)
--     PB5: Single-sided: drive enable (1 = enabled, 0 = none);
--          Double-sided: side select (1 = side 0, 0 = side 1)
--     PB6: Low current / motor on (ignored; mounted drives always spin)
--     PB7: Head load (0 = head on disk)
--
-- Track buffer arbitration:
--   The 2048 x 32 simple dual-port BRAM is shared between APB (buf_*) and the
--   drive model. APB read setup (buf_rd_setup) has priority on the read port
--   and APB write (buf_wr_en) has priority on the write port, so APB transfers
--   complete with zero wait states. Because APB uses each port at most every
--   other cycle, pending drive reads/writes are served within 1-2 clocks
--   (20-40 ns) against a 2000-4000 ns half-bit-cell window.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity floppy_drive is
    generic (
        INDEX_BITS : positive := 500;   -- index pulse width in bit cells (4 ms / 2 ms)
        MAX_TRACK  : positive := 79     -- maximum track index (0..79)
    );
    port (
        clk            : in  std_logic;
        reset          : in  std_logic;

        -- Synchronized PHI2 falling-edge strobe from c1p_bus_if
        phi2_fall      : in  std_logic;

        -- 6820 PIA ports
        pa_in          : out std_logic_vector(7 downto 0);
        pa_out         : in  std_logic_vector(7 downto 0);
        pa_ddr         : in  std_logic_vector(7 downto 0);
        pb_out         : in  std_logic_vector(7 downto 0);
        pb_ddr         : in  std_logic_vector(7 downto 0);

        -- 6850 ACIA serial interface
        rx_ce          : out std_logic;
        rxd            : out std_logic;
        tx_ce          : out std_logic;
        txd            : in  std_logic;

        -- Control & per-drive configuration from APB
        drive_8inch    : in  std_logic;
        double_sided   : in  std_logic;
        track_len      : in  unsigned(16 downto 0);
        mounted        : in  std_logic_vector(1 downto 0);
        wp             : in  std_logic_vector(1 downto 0);
        track_valid_wr : in  std_logic_vector(1 downto 0);
        track_valid_in : in  std_logic;

        -- APB track buffer port (zero wait states)
        buf_rd_setup   : in  std_logic;
        buf_wr_en      : in  std_logic;
        buf_addr       : in  std_logic_vector(10 downto 0);
        buf_wdata      : in  std_logic_vector(31 downto 0);
        buf_rdata      : out std_logic_vector(31 downto 0);

        -- One-cycle event pulses to APB sticky STATUS register
        ev_track_chg   : out std_logic;
        ev_drive_chg   : out std_logic;
        ev_side_chg    : out std_logic;
        ev_written     : out std_logic;

        -- Live status to APB registers
        cur_drive_o    : out std_logic;
        cur_side_o     : out std_logic;
        drive_en_o     : out std_logic;
        head_load_o    : out std_logic;
        write_en_o     : out std_logic;
        index_o        : out std_logic;
        track_valid_o  : out std_logic;
        buf_drive_o    : out std_logic;
        bit_pos_o      : out std_logic_vector(15 downto 0);
        head_pos_0_o   : out std_logic_vector(6 downto 0);
        head_pos_1_o   : out std_logic_vector(6 downto 0);
        drive_side_o   : out std_logic_vector(1 downto 0);
        fault_o        : out std_logic_vector(1 downto 0)
    );
end entity floppy_drive;

architecture rtl of floppy_drive is
    type head_pos_arr_t is array (0 to 1) of unsigned(6 downto 0);

    -- Effective pulled-up PIA port signals
    signal pa6_eff        : std_logic;
    signal pb_eff         : std_logic_vector(7 downto 0);
    signal pb_write_en_n  : std_logic;
    signal pb_dir         : std_logic;
    signal pb_step_n      : std_logic;
    signal pb_fault_rst_n : std_logic;
    signal pb_bit5        : std_logic;
    signal pb_head_load_n : std_logic;

    -- Decoded drive selection
    signal cur_drive      : std_logic;
    signal drive_en       : std_logic;
    signal cur_side       : std_logic;
    signal sel_idx        : natural range 0 to 1;

    -- Per-drive state
    signal head_pos       : head_pos_arr_t;
    signal drive_side     : std_logic_vector(1 downto 0);
    signal fault          : std_logic_vector(1 downto 0);
    signal pb_step_prev   : std_logic;
    signal last_drive     : std_logic;
    signal last_side      : std_logic;

    -- Track buffer ownership & validity
    signal track_valid    : std_logic;
    signal buf_drive      : std_logic;
    signal active_valid   : std_logic;

    -- Rotation & bit-clock timing
    signal phi2_div       : unsigned(2 downto 0);
    signal bit_pos        : unsigned(15 downto 0);
    signal index_active   : std_logic;

    -- Registered ACIA serial outputs
    signal rx_ce_r        : std_logic;
    signal rxd_r          : std_logic;
    signal tx_ce_r        : std_logic;

    -- Track RAM signals & arbitration
    signal ram_we         : std_logic;
    signal ram_waddr      : std_logic_vector(10 downto 0);
    signal ram_wdata      : std_logic_vector(31 downto 0);
    signal ram_raddr      : std_logic_vector(10 downto 0);
    signal ram_rdata      : std_logic_vector(31 downto 0);

    signal drive_rd_pend  : std_logic;
    signal drive_rd_valid : std_logic;
    signal drive_raddr    : std_logic_vector(10 downto 0);
    signal drive_word     : std_logic_vector(31 downto 0);

    signal drive_wr_pend  : std_logic;
    signal drive_wr_addr  : std_logic_vector(10 downto 0);
    signal drive_wr_data  : std_logic_vector(31 downto 0);

    -- Registered one-cycle event pulses
    signal ev_track_r     : std_logic;
    signal ev_drive_r     : std_logic;
    signal ev_side_r      : std_logic;
    signal ev_written_r   : std_logic;
begin
    -- Pull-up modeling on PIA outputs: input bits count as '1'
    pa6_eff        <= pa_out(6) or (not pa_ddr(6));
    pb_eff         <= pb_out or (not pb_ddr);
    pb_write_en_n  <= pb_eff(0);
    pb_dir         <= pb_eff(2);
    pb_step_n      <= pb_eff(3);
    pb_fault_rst_n <= pb_eff(4);
    pb_bit5        <= pb_eff(5);
    pb_head_load_n <= pb_eff(7);

    -- Drive and side decode (PA6: 1 = drive 0 / OSI 1, 0 = drive 1 / OSI 2)
    cur_drive <= not pa6_eff;
    sel_idx   <= 1 when cur_drive = '1' else 0;
    drive_en  <= '1' when double_sided = '1' else pb_bit5;
    cur_side  <= (not pb_bit5) when double_sided = '1' else '0';

    -- Track buffer is valid for the currently selected drive
    active_valid <= '1' when (track_valid = '1' and buf_drive = cur_drive) else '0';

    -- Index pulse from position 0 for INDEX_BITS bit cells when selected, mounted,
    -- and track buffer is valid (suppressing index while firmware reloads BRAM so
    -- OS-65D RSACIA never syncs to a track that is still being read from microSD)
    index_active <= '1' when (drive_en = '1'
                              and mounted(sel_idx) = '1'
                              and active_valid = '1'
                              and to_integer(bit_pos) < INDEX_BITS) else '0';

    -- Track RAM (8 KB, 2048 x 32 SDP): APB has priority on its active slot
    ram_we    <= buf_wr_en or drive_wr_pend;
    ram_waddr <= buf_addr  when buf_wr_en = '1' else drive_wr_addr;
    ram_wdata <= buf_wdata when buf_wr_en = '1' else drive_wr_data;
    ram_raddr <= buf_addr  when buf_rd_setup = '1' else drive_raddr;

    u_track_ram : entity work.track_ram
    port map (
        clk   => clk,
        we    => ram_we,
        waddr => ram_waddr,
        wdata => ram_wdata,
        raddr => ram_raddr,
        rdata => ram_rdata
    );

    buf_rdata <= ram_rdata;

    main : process (clk, reset)
        variable div_max       : unsigned(2 downto 0);
        variable div_mid       : unsigned(2 downto 0);
        variable hw_invalidate : std_logic;
        variable can_read      : std_logic;
        variable can_write     : std_logic;
        variable bit_idx       : natural range 0 to 31;
        variable cur_word      : std_logic_vector(31 downto 0);
        variable next_word     : std_logic_vector(31 downto 0);
        variable eff_len       : unsigned(16 downto 0);
    begin
        if reset = '1' then
            head_pos       <= (others => (others => '0'));
            drive_side     <= (others => '0');
            fault          <= (others => '0');
            pb_step_prev   <= '1';
            last_drive     <= '0';
            last_side      <= '0';

            track_valid    <= '0';
            buf_drive      <= '0';

            phi2_div       <= (others => '0');
            bit_pos        <= (others => '0');

            rx_ce_r        <= '0';
            rxd_r          <= '1';
            tx_ce_r        <= '0';

            drive_rd_pend  <= '0';
            drive_rd_valid <= '0';
            drive_raddr    <= (others => '0');
            drive_word     <= (others => '1');

            drive_wr_pend  <= '0';
            drive_wr_addr  <= (others => '0');
            drive_wr_data  <= (others => '1');

            ev_track_r     <= '0';
            ev_drive_r     <= '0';
            ev_side_r      <= '0';
            ev_written_r   <= '0';
        elsif rising_edge(clk) then
            -- Default single-cycle pulses
            rx_ce_r      <= '0';
            tx_ce_r      <= '0';
            ev_track_r   <= '0';
            ev_drive_r   <= '0';
            ev_side_r    <= '0';
            ev_written_r <= '0';

            --------------------------------------------------------------------
            -- Complete pending BRAM transfers (when APB is not using the port)
            --------------------------------------------------------------------
            cur_word := drive_word;
            if drive_rd_valid = '1' then
                cur_word       := ram_rdata;
                drive_word     <= ram_rdata;
                drive_rd_valid <= '0';
            end if;

            if drive_rd_pend = '1' and buf_rd_setup = '0' then
                drive_rd_pend  <= '0';
                drive_rd_valid <= '1';
            end if;

            if drive_wr_pend = '1' and buf_wr_en = '0' then
                drive_wr_pend <= '0';
            end if;

            --------------------------------------------------------------------
            -- Drive select, side select, head stepping, and fault handling
            --------------------------------------------------------------------
            pb_step_prev  <= pb_step_n;
            hw_invalidate := '0';

            if drive_en = '1' then
                drive_side(sel_idx) <= cur_side;

                if cur_drive /= last_drive then
                    last_drive    <= cur_drive;
                    ev_drive_r    <= '1';
                    hw_invalidate := '1';
                end if;

                if cur_side /= last_side then
                    last_side     <= cur_side;
                    ev_side_r     <= '1';
                    hw_invalidate := '1';
                end if;

                -- Step on 1 -> 0 transition of PB3
                if pb_step_prev = '1' and pb_step_n = '0' then
                    if pb_dir = '0' then
                        if to_integer(head_pos(sel_idx)) < MAX_TRACK then
                            head_pos(sel_idx) <= head_pos(sel_idx) + 1;
                            ev_track_r        <= '1';
                            hw_invalidate     := '1';
                        end if;
                    else
                        if head_pos(sel_idx) > 0 then
                            head_pos(sel_idx) <= head_pos(sel_idx) - 1;
                            ev_track_r        <= '1';
                            hw_invalidate     := '1';
                        end if;
                    end if;
                end if;

                -- Fault latch: set on write attempt while write-protected,
                -- cleared by fault reset (PB4 = 0)
                if pb_fault_rst_n = '0' then
                    fault(sel_idx) <= '0';
                elsif pb_write_en_n = '0' and mounted(sel_idx) = '1' and wp(sel_idx) = '1' then
                    fault(sel_idx) <= '1';
                end if;
            end if;

            -- Clear fault when a drive is unmounted
            for i in 0 to 1 loop
                if mounted(i) = '0' then
                    fault(i) <= '0';
                end if;
            end loop;

            --------------------------------------------------------------------
            -- Track buffer validity (HW invalidation has priority over APB set)
            --------------------------------------------------------------------
            if hw_invalidate = '1' then
                track_valid <= '0';
            elsif track_valid_wr(0) = '1' then
                if track_valid_in = '1' then
                    track_valid   <= '1';
                    buf_drive     <= '0';
                    drive_raddr   <= std_logic_vector(bit_pos(15 downto 5));
                    drive_rd_pend <= '1';
                elsif buf_drive = '0' then
                    track_valid <= '0';
                end if;
            elsif track_valid_wr(1) = '1' then
                if track_valid_in = '1' then
                    track_valid   <= '1';
                    buf_drive     <= '1';
                    drive_raddr   <= std_logic_vector(bit_pos(15 downto 5));
                    drive_rd_pend <= '1';
                elsif buf_drive = '1' then
                    track_valid <= '0';
                end if;
            elsif (buf_drive = '0' and mounted(0) = '0')
                  or (buf_drive = '1' and mounted(1) = '0') then
                track_valid <= '0';
            end if;

            --------------------------------------------------------------------
            -- Bit clock, rotation, serial read and write
            --------------------------------------------------------------------
            if drive_8inch = '1' then
                div_max := to_unsigned(3, 3);
                div_mid := to_unsigned(2, 3);
            else
                div_max := to_unsigned(7, 3);
                div_mid := to_unsigned(4, 3);
            end if;

            if track_len = 0 then
                eff_len := to_unsigned(1, 17);
            else
                eff_len := track_len;
            end if;

            if phi2_fall = '1' then
                -- Start of bit cell: advance ACIA TX and prefetch track word
                if phi2_div = 0 then
                    tx_ce_r       <= '1';
                    drive_raddr   <= std_logic_vector(bit_pos(15 downto 5));
                    drive_rd_pend <= '1';
                end if;

                -- Mid-cell: sample read bit for ACIA RX, capture TX bit on write,
                -- and advance bit position
                if phi2_div = div_mid then
                    can_read := '0';
                    if drive_en = '1'
                       and mounted(sel_idx) = '1'
                       and pb_head_load_n = '0'
                       and pb_write_en_n = '1'
                       and active_valid = '1'
                       and hw_invalidate = '0' then
                        can_read := '1';
                    end if;

                    can_write := '0';
                    if drive_en = '1'
                       and mounted(sel_idx) = '1'
                       and pb_head_load_n = '0'
                       and pb_write_en_n = '0'
                       and wp(sel_idx) = '0'
                       and active_valid = '1'
                       and hw_invalidate = '0' then
                        can_write := '1';
                    end if;

                    bit_idx := to_integer(bit_pos(4 downto 0));
                    rx_ce_r <= '1';
                    if can_read = '1' then
                        rxd_r <= cur_word(bit_idx);
                    else
                        rxd_r <= '1';
                    end if;

                    if can_write = '1' then
                        next_word          := cur_word;
                        next_word(bit_idx) := txd;
                        drive_word         <= next_word;
                        drive_wr_addr      <= std_logic_vector(bit_pos(15 downto 5));
                        drive_wr_data      <= next_word;
                        drive_wr_pend      <= '1';
                        ev_written_r       <= '1';
                    end if;

                    if ('0' & bit_pos) >= (eff_len - 1) then
                        bit_pos <= (others => '0');
                    else
                        bit_pos <= bit_pos + 1;
                    end if;
                end if;

                if phi2_div >= div_max then
                    phi2_div <= (others => '0');
                else
                    phi2_div <= phi2_div + 1;
                end if;
            end if;
        end if;
    end process main;

    -- PIA Port A status inputs (active low except PA6)
    pa_in(0) <= not mounted(0);
    pa_in(1) <= '0' when (drive_en = '1' and head_pos(sel_idx) = 0) else '1';
    pa_in(2) <= (not fault(sel_idx)) when drive_en = '1' else '1';
    pa_in(3) <= '1';
    pa_in(4) <= not mounted(1);
    pa_in(5) <= (not wp(sel_idx)) when drive_en = '1' else '1';
    pa_in(6) <= pa6_eff;
    pa_in(7) <= not index_active;

    -- ACIA serial outputs
    rx_ce <= rx_ce_r;
    rxd   <= rxd_r;
    tx_ce <= tx_ce_r;

    -- Event pulses
    ev_track_chg <= ev_track_r;
    ev_drive_chg <= ev_drive_r;
    ev_side_chg  <= ev_side_r;
    ev_written   <= ev_written_r;

    -- Live status outputs
    cur_drive_o   <= cur_drive;
    cur_side_o    <= cur_side;
    drive_en_o    <= drive_en;
    head_load_o   <= not pb_head_load_n;
    write_en_o    <= not pb_write_en_n;
    index_o       <= index_active;
    track_valid_o <= track_valid;
    buf_drive_o   <= buf_drive;
    bit_pos_o     <= std_logic_vector(bit_pos);
    head_pos_0_o  <= std_logic_vector(head_pos(0));
    head_pos_1_o  <= std_logic_vector(head_pos(1));
    drive_side_o  <= drive_side;
    fault_o       <= fault;
end architecture rtl;
