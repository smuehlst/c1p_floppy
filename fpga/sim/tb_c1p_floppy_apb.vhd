-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_floppy_apb: end-to-end integration testbench for step 4.
--
-- Instantiates the full C1P floppy datapath matching top.vhd:
--   c1p_bus_if + pia6820 + acia6850 + c1p_floppy_apb (floppy_drive +
--   track_ram + c1p_bus_monitor at 0x100).
--
-- Verifies:
--   1. APB register reset defaults, unmapped offsets, TRACKLEN clamping, and
--      zero-wait-state BUFADDR/BUFDATA streaming write & back-to-back read.
--   2. CTRL.EN gating of PIA/ACIA on the C1P bus (T_DD stays 0 when disabled).
--   3. c1p_bus_monitor at offset 0x100..0x114 alongside floppy registers.
--   4. Full C1P disk bootstrap sequence (docs/osi/c1p_disk_bootstrap.md) in
--      5.25" mode (phi2/8): PIA setup, step in -> track 1, step out -> track 0,
--      sticky STATUS/irq_o handling, head load, index wait, ACIA $03/$58 setup,
--      and 8E1 byte reads with zero FE/PE/OVRN errors.
--   5. 8" double-sided mode (phi2/4, PB5 = side select): side switch event,
--      6502 ACIA TX write to track buffer (PB0=0), EV_WRITTEN event, and
--      subsequent 6502 readback of the written bytes on the next revolution.
--   6. Drive 2 (DRIVE1) selection via PA6 and per-drive isolation.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_floppy_apb is
end entity tb_c1p_floppy_apb;

architecture sim of tb_c1p_floppy_apb is
    constant CLK_PERIOD : time     := 20 ns;  -- 50 MHz peri_clk
    constant PHI1_TIME  : time     := 500 ns; -- 1 MHz 6502 bus
    constant PHI2_TIME  : time     := 500 ns;
    constant IDX_BITS   : positive := 16;

    -- APB register offsets
    constant REG_CTRL     : std_logic_vector(11 downto 0) := x"000";
    constant REG_STATUS   : std_logic_vector(11 downto 0) := x"004";
    constant REG_DRIVE0   : std_logic_vector(11 downto 0) := x"008";
    constant REG_DRIVE1   : std_logic_vector(11 downto 0) := x"00C";
    constant REG_TRACKLEN : std_logic_vector(11 downto 0) := x"010";
    constant REG_BUFADDR  : std_logic_vector(11 downto 0) := x"014";
    constant REG_BUFDATA  : std_logic_vector(11 downto 0) := x"018";
    constant REG_RTC_CTRL : std_logic_vector(11 downto 0) := x"020";
    constant REG_RTC_CA1  : std_logic_vector(11 downto 0) := x"024";
    constant REG_RTC_CA2  : std_logic_vector(11 downto 0) := x"028";
    constant REG_RTC_CB1  : std_logic_vector(11 downto 0) := x"02C";
    constant REG_RTC_CB2  : std_logic_vector(11 downto 0) := x"030";
    constant REG_MON_LIVE : std_logic_vector(11 downto 0) := x"100";
    constant REG_MON_LAST : std_logic_vector(11 downto 0) := x"104";
    constant REG_MON_CNT  : std_logic_vector(11 downto 0) := x"108";
    constant REG_MON_IO   : std_logic_vector(11 downto 0) := x"110";
    constant REG_MON_ICNT : std_logic_vector(11 downto 0) := x"114";

    signal clk          : std_logic := '0';
    signal reset        : std_logic := '1';

    -- C1P bus pins
    signal t_a          : std_logic_vector(15 downto 0) := x"0000";
    signal t_d_in       : std_logic_vector(7 downto 0)  := x"00";
    signal t_d_out      : std_logic_vector(7 downto 0);
    signal t_d_oe       : std_logic_vector(7 downto 0);
    signal t_phi2       : std_logic := '0';
    signal t_rw         : std_logic := '1';
    signal t_dd         : std_logic;
    signal t_oe_n       : std_logic;

    -- Interconnects
    signal bus_active   : std_logic;
    signal phi2_rise    : std_logic;
    signal phi2_fall    : std_logic;
    signal io_wdata     : std_logic_vector(7 downto 0);
    signal floppy_en    : std_logic;
    signal irq_o        : std_logic;

    signal pia_rs       : std_logic_vector(1 downto 0);
    signal pia_rdata    : std_logic_vector(7 downto 0);
    signal pia_wr_stb   : std_logic;
    signal pia_rd_stb   : std_logic;
    signal pia_pa_in    : std_logic_vector(7 downto 0);
    signal pia_pa_out   : std_logic_vector(7 downto 0);
    signal pia_pa_ddr   : std_logic_vector(7 downto 0);
    signal pia_pb_out   : std_logic_vector(7 downto 0);
    signal pia_pb_ddr   : std_logic_vector(7 downto 0);
    signal pia_irqa_n   : std_logic;
    signal pia_irqb_n   : std_logic;
    signal pia_ca1      : std_logic;
    signal pia_ca2_in   : std_logic;
    signal pia_cb1      : std_logic;
    signal pia_cb2_in   : std_logic;

    signal timer_clr_stb  : std_logic;
    signal rtc_en         : std_logic;
    signal rtc_clk_real   : std_logic;
    signal rtc_irqa_mode  : std_logic_vector(1 downto 0);
    signal rtc_irqb_mode  : std_logic_vector(1 downto 0);
    signal rtc_ca1_reload : std_logic_vector(23 downto 0);
    signal rtc_ca2_reload : std_logic_vector(23 downto 0);
    signal rtc_cb1_reload : std_logic_vector(23 downto 0);
    signal rtc_cb2_reload : std_logic_vector(23 downto 0);
    signal rtc_outs       : std_logic_vector(3 downto 0);

    signal acia_rs      : std_logic;
    signal acia_rdata   : std_logic_vector(7 downto 0);
    signal acia_wr_stb  : std_logic;
    signal acia_rd_stb  : std_logic;
    signal acia_rx_ce   : std_logic;
    signal acia_rxd     : std_logic;
    signal acia_tx_ce   : std_logic;
    signal acia_txd     : std_logic;

    signal mbox_en      : std_logic;
    signal mbox_raddr   : std_logic_vector(7 downto 0);
    signal mbox_waddr   : std_logic_vector(7 downto 0);
    signal mbox_rdata   : std_logic_vector(7 downto 0);
    signal mbox_wr_stb  : std_logic;
    signal rom_raddr    : std_logic_vector(6 downto 0);
    signal rom_rdata    : std_logic_vector(7 downto 0);

    -- APB3 master signals
    signal apb_paddr    : std_logic_vector(11 downto 0) := (others => '0');
    signal apb_psel     : std_logic := '0';
    signal apb_penable  : std_logic := '0';
    signal apb_pwrite   : std_logic := '0';
    signal apb_pwdata   : std_logic_vector(31 downto 0) := (others => '0');
    signal apb_prdata   : std_logic_vector(31 downto 0);
    signal apb_pready   : std_logic;
    signal apb_pslverr  : std_logic;

    signal done         : boolean := false;

    type byte_arr_t is array (natural range <>) of std_logic_vector(7 downto 0);

    -- Build a bit stream word array containing 8E1 frames after an idle-mark gap
    type word_arr_t is array (0 to 63) of std_logic_vector(31 downto 0);

    function even_parity(b : std_logic_vector(7 downto 0)) return std_logic is
    begin
        return b(0) xor b(1) xor b(2) xor b(3) xor b(4) xor b(5) xor b(6) xor b(7);
    end function even_parity;

    function build_track(gap_bits : natural; bytes : byte_arr_t) return word_arr_t is
        variable mem   : word_arr_t := (others => (others => '1'));
        variable pos   : natural := gap_bits;
        variable frame : std_logic_vector(10 downto 0);
    begin
        for i in bytes'range loop
            -- 8E1: bit 0 = start ('0'), bits 1..8 = LSB..MSB, bit 9 = even parity, bit 10 = stop ('1')
            frame := '1' & even_parity(bytes(i)) & bytes(i) & '0';
            for b in 0 to 10 loop
                mem(pos / 32)(pos mod 32) := frame(b);
                pos := pos + 1;
            end loop;
        end loop;
        return mem;
    end function build_track;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    u_bus_if : entity work.c1p_bus_if
    generic map (
        ACTIVE_EDGES => 4,
        IDLE_CLKS    => 500
    )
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
        pia_en      => floppy_en,
        pia_rs      => pia_rs,
        pia_rdata   => pia_rdata,
        pia_wr_stb  => pia_wr_stb,
        pia_rd_stb  => pia_rd_stb,
        acia_en     => floppy_en,
        acia_rs     => acia_rs,
        acia_rdata  => acia_rdata,
        acia_wr_stb   => acia_wr_stb,
        acia_rd_stb   => acia_rd_stb,
        timer_en      => rtc_en,
        timer_clr_stb => timer_clr_stb,
        mbox_en       => mbox_en,
        mbox_raddr  => mbox_raddr,
        mbox_waddr  => mbox_waddr,
        mbox_rdata  => mbox_rdata,
        mbox_wr_stb => mbox_wr_stb,
        rom_raddr   => rom_raddr,
        rom_rdata   => rom_rdata
    );

    u_boot_rom : entity work.c1p_boot_rom
    port map (
        addr => rom_raddr,
        data => rom_rdata
    );

    u_timer : entity work.c1p_timer
    port map (
        clk        => clk,
        reset      => reset,
        en         => rtc_en,
        clock_real => rtc_clk_real,
        phi2_rise  => phi2_rise,
        clr_stb    => timer_clr_stb,
        ca1_reload => rtc_ca1_reload,
        ca2_reload => rtc_ca2_reload,
        cb1_reload => rtc_cb1_reload,
        cb2_reload => rtc_cb2_reload,
        outs       => rtc_outs,
        ca1        => pia_ca1,
        ca2_in     => pia_ca2_in,
        cb1        => pia_cb1,
        cb2_in     => pia_cb2_in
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
        pa_in   => pia_pa_in,
        pa_out  => pia_pa_out,
        pa_ddr  => pia_pa_ddr,
        pb_in   => (others => '1'),
        pb_out  => pia_pb_out,
        pb_ddr  => pia_pb_ddr,
        ca1     => pia_ca1,
        ca2_in  => pia_ca2_in,
        ca2_out => open,
        ca2_oe  => open,
        cb1     => pia_cb1,
        cb2_in  => pia_cb2_in,
        cb2_out => open,
        cb2_oe  => open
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
        irq_n  => open,
        rx_ce  => acia_rx_ce,
        rxd    => acia_rxd,
        tx_ce  => acia_tx_ce,
        txd    => acia_txd,
        dcd_n  => '0',
        cts_n  => '0',
        rts_n  => open
    );

    u_floppy_apb : entity work.c1p_floppy_apb
    generic map (
        INDEX_BITS => IDX_BITS,
        MAX_TRACK  => 79
    )
    port map (
        clk         => clk,
        reset       => reset,
        t_a         => t_a,
        t_d         => t_d_in,
        t_phi2      => t_phi2,
        t_rw        => t_rw,
        bus_active  => bus_active,
        phi2_fall   => phi2_fall,
        floppy_en   => floppy_en,
        mbox_en     => mbox_en,
        mbox_raddr  => mbox_raddr,
        mbox_waddr  => mbox_waddr,
        mbox_wdata  => io_wdata,
        mbox_rdata  => mbox_rdata,
        mbox_wr_stb => mbox_wr_stb,
        irq_o          => irq_o,
        rtc_en         => rtc_en,
        rtc_clk_real   => rtc_clk_real,
        rtc_irqa_mode  => rtc_irqa_mode,
        rtc_irqb_mode  => rtc_irqb_mode,
        rtc_ca1_reload => rtc_ca1_reload,
        rtc_ca2_reload => rtc_ca2_reload,
        rtc_cb1_reload => rtc_cb1_reload,
        rtc_cb2_reload => rtc_cb2_reload,
        rtc_outs       => rtc_outs,
        pia_irqa_n     => pia_irqa_n,
        pia_irqb_n     => pia_irqb_n,
        pa_in          => pia_pa_in,
        pa_out      => pia_pa_out,
        pa_ddr      => pia_pa_ddr,
        pb_out      => pia_pb_out,
        pb_ddr      => pia_pb_ddr,
        rx_ce       => acia_rx_ce,
        rxd         => acia_rxd,
        tx_ce       => acia_tx_ce,
        txd         => acia_txd,
        apb_paddr   => apb_paddr,
        apb_psel    => apb_psel,
        apb_penable => apb_penable,
        apb_pwrite  => apb_pwrite,
        apb_pwdata  => apb_pwdata,
        apb_prdata  => apb_prdata,
        apb_pready  => apb_pready,
        apb_pslverr => apb_pslverr
    );

    apb_check : process (clk)
    begin
        if rising_edge(clk) then
            assert apb_pready = '1' and apb_pslverr = '0'
                report "APB handshake must stay PREADY=1, PSLVERR=0" severity error;
        end if;
    end process apb_check;

    stim : process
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

        procedure cpu_write(addr : in std_logic_vector(15 downto 0);
                            data : in std_logic_vector(7 downto 0)) is
        begin
            t_a    <= addr;
            t_d_in <= data;
            t_rw   <= '0';
            t_phi2 <= '0';
            wait for PHI1_TIME;
            t_phi2 <= '1';
            wait for PHI2_TIME;
            t_phi2 <= '0';
            wait for 20 ns;
        end procedure cpu_write;

        procedure cpu_read(addr    : in std_logic_vector(15 downto 0);
                           val     : out std_logic_vector(7 downto 0);
                           dd_seen : out std_logic) is
        begin
            t_a    <= addr;
            t_rw   <= '1';
            t_phi2 <= '0';
            wait for PHI1_TIME;
            t_phi2 <= '1';
            wait for PHI2_TIME - 100 ns;
            dd_seen := t_dd;
            val     := t_d_out;
            wait for 100 ns;
            t_phi2 <= '0';
            wait for 20 ns;
        end procedure cpu_read;

        procedure cpu_idle_cycles(n : natural) is
            variable dummy : std_logic_vector(7 downto 0);
            variable dd_s  : std_logic;
        begin
            for i in 1 to n loop
                cpu_read(x"FE00", dummy, dd_s);
            end loop;
        end procedure cpu_idle_cycles;

        procedure cpu_wait_index_end is
            variable pa     : std_logic_vector(7 downto 0);
            variable dd_s   : std_logic;
            variable guard  : natural := 0;
        begin
            -- Wait for PA7 = 0 (index hole)
            loop
                cpu_read(x"C000", pa, dd_s);
                assert dd_s = '1' report "T_DD must be 1 on PIA read" severity error;
                exit when pa(7) = '0';
                guard := guard + 1;
                assert guard < 4000 report "Timeout waiting for index start" severity error;
            end loop;
            -- Wait for PA7 = 1 (end of index pulse)
            guard := 0;
            loop
                cpu_read(x"C000", pa, dd_s);
                exit when pa(7) = '1';
                guard := guard + 1;
                assert guard < 2000 report "Timeout waiting for index end" severity error;
            end loop;
        end procedure cpu_wait_index_end;

        procedure cpu_read_acia_byte(val : out std_logic_vector(7 downto 0)) is
            variable st    : std_logic_vector(7 downto 0);
            variable dd_s  : std_logic;
            variable guard : natural := 0;
        begin
            loop
                cpu_read(x"C010", st, dd_s);
                assert dd_s = '1' report "T_DD must be 1 on ACIA status read" severity error;
                exit when st(0) = '1';
                guard := guard + 1;
                assert guard < 1000 report "Timeout waiting for ACIA RDRF" severity error;
            end loop;
            assert st(6) = '0' and st(5) = '0' and st(4) = '0'
                report "ACIA RX error flags set: " & to_hstring(st) severity error;
            cpu_read(x"C011", val, dd_s);
            assert dd_s = '1' report "T_DD must be 1 on ACIA RDR read" severity error;
        end procedure cpu_read_acia_byte;

        procedure cpu_write_acia_byte(val : in std_logic_vector(7 downto 0)) is
            variable st    : std_logic_vector(7 downto 0);
            variable dd_s  : std_logic;
            variable guard : natural := 0;
        begin
            loop
                cpu_read(x"C010", st, dd_s);
                exit when st(1) = '1';
                guard := guard + 1;
                assert guard < 1000 report "Timeout waiting for ACIA TDRE" severity error;
            end loop;
            cpu_write(x"C011", val);
        end procedure cpu_write_acia_byte;

        constant BOOT_BYTES : byte_arr_t(0 to 7) := (
            x"03", x"00", x"01", x"A9", x"42", x"8D", x"00", x"D0"
        );
        constant WR_BYTES : byte_arr_t(0 to 3) := (
            x"43", x"57", x"01", x"58"
        );

        variable rdata    : std_logic_vector(31 downto 0);
        variable cpu_val  : std_logic_vector(7 downto 0);
        variable dd_seen  : std_logic;
        variable trk_mem  : word_arr_t;
    begin
        wait for 100 ns;
        reset <= '0';
        wait for 100 ns;

        ------------------------------------------------------------------------
        -- 1. APB register defaults, unmapped offsets, and TRACKLEN clamping
        ------------------------------------------------------------------------
        apb_read(REG_CTRL, rdata);
        assert rdata = x"00000000"
            report "CTRL reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_STATUS, rdata);
        assert rdata(7 downto 0) = x"00" and rdata(14) = '0' and irq_o = '0'
            report "STATUS reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_DRIVE0, rdata);
        assert rdata = x"00000002" -- WP=1 by default
            report "DRIVE0 reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_DRIVE1, rdata);
        assert rdata = x"00000002"
            report "DRIVE1 reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_TRACKLEN, rdata);
        assert rdata = std_logic_vector(to_unsigned(25000, 32))
            report "TRACKLEN reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_BUFADDR, rdata);
        assert rdata = x"00000000"
            report "BUFADDR reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(x"01C", rdata);
        assert rdata = x"00000000"
            report "Unmapped 0x01C non-zero" severity error;
        apb_read(REG_RTC_CTRL, rdata);
        assert rdata(25 downto 0) = (25 downto 0 => '0') and rdata(29 downto 26) = "1111"
            report "RTC_CTRL reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_RTC_CA1, rdata);
        assert rdata = x"00000000"
            report "RTC_CA1 reset mismatch: " & to_hstring(rdata) severity error;
        apb_read(x"200", rdata);
        assert rdata = x"00000000"
            report "Unmapped 0x200 non-zero" severity error;

        -- TRACKLEN clamping: 0 -> 1, 100000 -> 65536
        apb_write(REG_TRACKLEN, x"00000000");
        apb_read(REG_TRACKLEN, rdata);
        assert rdata = x"00000001"
            report "TRACKLEN=0 did not clamp to 1: " & to_hstring(rdata) severity error;
        apb_write(REG_TRACKLEN, std_logic_vector(to_unsigned(100000, 32)));
        apb_read(REG_TRACKLEN, rdata);
        assert rdata = std_logic_vector(to_unsigned(65536, 32))
            report "TRACKLEN>65536 did not clamp to 65536: " & to_hstring(rdata) severity error;

        ------------------------------------------------------------------------
        -- 2. BUFADDR / BUFDATA auto-increment & back-to-back zero-wait read
        ------------------------------------------------------------------------
        apb_write(REG_BUFADDR, std_logic_vector(to_unsigned(2046, 32)));
        apb_write(REG_BUFDATA, x"11223344");
        apb_write(REG_BUFDATA, x"55667788");
        apb_write(REG_BUFDATA, x"99AABBCC"); -- wraps to word 0
        apb_read(REG_BUFADDR, rdata);
        assert rdata = x"00000001"
            report "BUFADDR wrap mismatch: " & to_hstring(rdata) severity error;

        -- Back-to-back zero-gap APB reads of BUFDATA (words 2046, 2047, 0)
        apb_write(REG_BUFADDR, std_logic_vector(to_unsigned(2046, 32)));
        wait until rising_edge(clk);
        apb_paddr   <= REG_BUFDATA;
        apb_psel    <= '1';
        apb_penable <= '0';
        apb_pwrite  <= '0';
        wait until rising_edge(clk);
        apb_penable <= '1';
        wait until rising_edge(clk);
        assert apb_prdata = x"11223344"
            report "Back-to-back BUFDATA read 0 mismatch: " & to_hstring(apb_prdata) severity error;
        -- Immediately start read 1 on next cycle (no idle gap)
        apb_penable <= '0';
        wait until rising_edge(clk);
        apb_penable <= '1';
        wait until rising_edge(clk);
        assert apb_prdata = x"55667788"
            report "Back-to-back BUFDATA read 1 mismatch: " & to_hstring(apb_prdata) severity error;
        -- Immediately start read 2 (word 0)
        apb_penable <= '0';
        wait until rising_edge(clk);
        apb_penable <= '1';
        wait until rising_edge(clk);
        assert apb_prdata = x"99AABBCC"
            report "Back-to-back BUFDATA read 2 mismatch: " & to_hstring(apb_prdata) severity error;
        apb_psel    <= '0';
        apb_penable <= '0';

        ------------------------------------------------------------------------
        -- 3. Bring C1P PHI2 active; verify CTRL.EN=0 keeps T_DD low on $C000/$C010
        ------------------------------------------------------------------------
        cpu_idle_cycles(6);
        apb_read(REG_STATUS, rdata);
        assert rdata(15) = '1'
            report "STATUS.BUS_ACTIVE must be 1 after PHI2 edges" severity error;

        cpu_read(x"C000", cpu_val, dd_seen);
        assert dd_seen = '0'
            report "T_DD must stay 0 on $C000 when CTRL.EN=0" severity error;
        cpu_read(x"C010", cpu_val, dd_seen);
        assert dd_seen = '0'
            report "T_DD must stay 0 on $C010 when CTRL.EN=0" severity error;

        -- Verify c1p_bus_monitor at 0x100 captured those $C0xx cycles
        apb_read(REG_MON_CNT, rdata);
        assert unsigned(rdata) >= 8
            report "Monitor COUNT at 0x108 too low: " & to_hstring(rdata) severity error;
        apb_read(REG_MON_ICNT, rdata);
        assert rdata = x"00000002"
            report "Monitor IO_COUNT at 0x114 mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_MON_IO, rdata);
        assert rdata(15 downto 0) = x"C010" and rdata(24) = '1'
            report "Monitor LAST_IO at 0x110 mismatch: " & to_hstring(rdata) severity error;

        ------------------------------------------------------------------------
        -- 4. C1P Disk Bootstrap sequence in 5.25" mode (phi2/8)
        ------------------------------------------------------------------------
        -- Track length = 256 bits (8 words), index = bits 0..15, gap = bits 16..47,
        -- data = 8 bytes (88 bits) at bits 48..135, rest idle '1'
        trk_mem := build_track(48, BOOT_BYTES);
        apb_write(REG_TRACKLEN, std_logic_vector(to_unsigned(256, 32)));
        apb_write(REG_BUFADDR, x"00000000");
        for w in 0 to 7 loop
            apb_write(REG_BUFDATA, trk_mem(w));
        end loop;
        -- Mount DRIVE0 (WP=1, TRACK_VALID=1) and enable floppy interface (5.25")
        apb_write(REG_DRIVE0, x"00000007"); -- MOUNTED | WP | TRACK_VALID
        apb_write(REG_CTRL, x"00000001");   -- EN = 1, 5.25", single-sided
        cpu_idle_cycles(2);

        -- PIA init (exact c1p_disk_bootstrap.md sequence)
        cpu_write(x"C001", x"00"); -- CRA = 0 (select DDRA)
        cpu_write(x"C000", x"00"); -- DDRA = $00 (all inputs, PA6 counts as 1)
        cpu_write(x"C001", x"04"); -- CRA = 4 (select Port A)
        cpu_write(x"C003", x"00"); -- CRB = 0 (select DDRB)
        cpu_write(x"C002", x"FF"); -- DDRB = $FF (all outputs)
        cpu_write(x"C003", x"04"); -- CRB = 4 (select Port B)
        cpu_write(x"C002", x"FF"); -- ORB = $FF (PB5=1 drive on, PB7=1 head up)

        -- Step IN 1 track (PB2=0, pulse PB3 low)
        cpu_write(x"C002", x"FB");
        cpu_write(x"C002", x"F3"); -- step 1->0
        cpu_write(x"C002", x"FB");
        -- Firmware checks sticky EV_TRACK_CHANGED, HEAD_POS=1, TRACK_VALID=0
        apb_read(REG_STATUS, rdata);
        assert rdata(0) = '1' and rdata(14) = '0' and irq_o = '1'
            report "Step to track 1 did not set EV_TRACK_CHANGED / clear TRACK_VALID: "
                   & to_hstring(rdata) severity error;
        apb_read(REG_DRIVE0, rdata);
        assert unsigned(rdata(14 downto 8)) = 1 and rdata(2) = '0'
            report "DRIVE0 HEAD_POS/TRACK_VALID mismatch at track 1: "
                   & to_hstring(rdata) severity error;
        -- Clear sticky event (W1C)
        apb_write(REG_STATUS, x"00000001");
        apb_read(REG_STATUS, rdata);
        assert rdata(3 downto 0) = x"0" and irq_o = '0'
            report "W1C clear of EV_TRACK_CHANGED failed" severity error;

        -- 6502 checks PA1 (not track 0), steps OUT back to track 0
        cpu_read(x"C000", cpu_val, dd_seen);
        assert dd_seen = '1' and cpu_val(1) = '1'
            report "PA1 must be 1 on track 1: " & to_hstring(cpu_val) severity error;
        cpu_write(x"C002", x"FF");
        cpu_write(x"C002", x"F7"); -- step 1->0 toward track 0
        cpu_write(x"C002", x"FF");

        -- Firmware sees track 0, clears status, reloads/validates track 0
        apb_read(REG_STATUS, rdata);
        assert rdata(0) = '1'
            report "Step back to track 0 did not set EV_TRACK_CHANGED" severity error;
        apb_read(REG_DRIVE0, rdata);
        assert unsigned(rdata(14 downto 8)) = 0
            report "DRIVE0 HEAD_POS must be 0" severity error;
        apb_write(REG_STATUS, x"00000001");
        apb_write(REG_DRIVE0, x"00000007"); -- re-validate track 0

        -- 6502 checks PA1 = 0 (track 0), PA0 = 0 (drive 1 ready), PA5 = 0 (WP)
        cpu_read(x"C000", cpu_val, dd_seen);
        assert cpu_val(0) = '0' and cpu_val(1) = '0' and cpu_val(5) = '0' and cpu_val(6) = '1'
            report "PIA Port A status mismatch on track 0: " & to_hstring(cpu_val) severity error;

        -- Load head (PB7 = 0), wait for end of index, init ACIA ($03, $58), read 8 bytes
        cpu_write(x"C002", x"7F");
        cpu_wait_index_end;
        cpu_write(x"C010", x"03"); -- ACIA master reset
        cpu_write(x"C010", x"58"); -- /1, 8E1, IRQs off

        for i in BOOT_BYTES'range loop
            cpu_read_acia_byte(cpu_val);
            assert cpu_val = BOOT_BYTES(i)
                report "Boot byte " & integer'image(i) & " mismatch: got "
                       & to_hstring(cpu_val) & " expected " & to_hstring(BOOT_BYTES(i))
                severity error;
        end loop;

        -- Lift head
        cpu_write(x"C002", x"FF");

        ------------------------------------------------------------------------
        -- 5. 8" double-sided mode: switch to Side 1, 6502 writes 4 bytes via
        --    ACIA TX -> track_ram, then reads them back on next revolution
        ------------------------------------------------------------------------
        apb_write(REG_CTRL, x"00000007"); -- EN | DRIVE_8INCH | DOUBLE_SIDED
        apb_write(REG_TRACKLEN, std_logic_vector(to_unsigned(256, 32)));
        -- Fill track buffer with all 1s (erased/idle mark)
        apb_write(REG_BUFADDR, x"00000000");
        for w in 0 to 7 loop
            apb_write(REG_BUFDATA, x"FFFFFFFF");
        end loop;

        -- 6502 selects Side 1 (PB5=0 in double-sided mode) with head lifted
        cpu_write(x"C002", x"DF");
        wait for 120 ns; -- allow 3-stage bus sync + PIA + event latch
        apb_read(REG_STATUS, rdata);
        assert rdata(2) = '1' and rdata(9) = '1'
            report "Switch to side 1 did not set EV_SIDE_CHANGED/CUR_SIDE: "
                   & to_hstring(rdata) severity error;
        apb_read(REG_DRIVE0, rdata);
        assert rdata(4) = '1' and rdata(2) = '0'
            report "DRIVE0.SIDE/TRACK_VALID mismatch on side 1: "
                   & to_hstring(rdata) severity error;
        apb_write(REG_STATUS, x"0000000F"); -- clear all sticky events

        -- Mount DRIVE0 writable (WP=0) and validate Side 1 track buffer
        apb_write(REG_DRIVE0, x"00000005"); -- MOUNTED | TRACK_VALID (WP=0)

        -- 6502 loads head on Side 1 (PB7=0, PB5=0 => $5F), waits for index end,
        -- resets ACIA ($03/$58), enables write/erase (PB0=0, PB1=0 => $5C),
        -- waits a short gap, writes WR_BYTES, waits for TX flush, disables write.
        cpu_write(x"C002", x"5F");
        cpu_wait_index_end;
        cpu_write(x"C010", x"03");
        cpu_write(x"C010", x"58");
        cpu_write(x"C002", x"5C"); -- write + erase enable, head loaded, side 1
        cpu_idle_cycles(40);       -- 10 bit cells of idle-1 gap after index
        for i in WR_BYTES'range loop
            cpu_write_acia_byte(WR_BYTES(i));
        end loop;
        -- Wait for last byte (11 bits * 4 phi2 = 44 cycles) + margin to shift out
        cpu_idle_cycles(100);
        cpu_write(x"C002", x"5F"); -- disable write/erase, keep head loaded on side 1

        -- Verify EV_WRITTEN set in STATUS and clear it
        apb_read(REG_STATUS, rdata);
        assert rdata(3) = '1'
            report "6502 track write did not set EV_WRITTEN: " & to_hstring(rdata) severity error;
        apb_write(REG_STATUS, x"00000008");

        -- Wait for next index end and read back the 4 bytes the 6502 just wrote!
        cpu_wait_index_end;
        cpu_write(x"C010", x"03");
        cpu_write(x"C010", x"58");
        for i in WR_BYTES'range loop
            cpu_read_acia_byte(cpu_val);
            assert cpu_val = WR_BYTES(i)
                report "8-inch write/readback byte " & integer'image(i)
                       & " mismatch: got " & to_hstring(cpu_val)
                       & " expected " & to_hstring(WR_BYTES(i))
                severity error;
        end loop;

        ------------------------------------------------------------------------
        -- 6. Select Drive 2 (DRIVE1) via PA6 output = 0 and verify isolation
        ------------------------------------------------------------------------
        apb_write(REG_DRIVE1, x"00000003"); -- DRIVE1 MOUNTED=1, WP=1, TRACK_VALID=0
        -- Verify mounting DRIVE1 with TRACK_VALID=0 did NOT clobber DRIVE0's valid bit
        apb_read(REG_DRIVE0, rdata);
        assert rdata(2) = '1'
            report "Writing DRIVE1 with TRACK_VALID=0 clobbered DRIVE0" severity error;

        -- 6502 sets DDRA=$40, ORA=$00 (PA6=0 -> DRIVE1)
        cpu_write(x"C001", x"00");
        cpu_write(x"C000", x"40");
        cpu_write(x"C001", x"04");
        cpu_write(x"C000", x"00");
        wait for 120 ns; -- allow 3-stage bus sync + PIA + event latch

        apb_read(REG_STATUS, rdata);
        assert rdata(1) = '1' and rdata(8) = '1' and rdata(14) = '0'
            report "Selecting DRIVE1 did not set EV_DRIVE_CHANGED/CUR_DRIVE/clear TRACK_VALID: "
                   & to_hstring(rdata) severity error;

        -- Step DRIVE1 in 2 tracks and check DRIVE1.HEAD_POS=2 while DRIVE0 stays 0
        cpu_write(x"C002", x"FB");
        cpu_write(x"C002", x"F3");
        cpu_write(x"C002", x"FB");
        cpu_write(x"C002", x"F3");
        cpu_write(x"C002", x"FB");
        apb_read(REG_DRIVE1, rdata);
        assert unsigned(rdata(14 downto 8)) = 2
            report "DRIVE1 HEAD_POS mismatch: " & to_hstring(rdata) severity error;
        apb_read(REG_DRIVE0, rdata);
        assert unsigned(rdata(14 downto 8)) = 0
            report "DRIVE0 HEAD_POS modified by DRIVE1 step: " & to_hstring(rdata) severity error;

        ------------------------------------------------------------------------
        -- 7. RTC registers (0x020..0x030): reload clamping, independent IRQA/B
        ------------------------------------------------------------------------
        -- Reload=1 clamps to 2
        apb_write(REG_RTC_CA2, x"00000001");
        apb_read(REG_RTC_CA2, rdata);
        assert rdata = x"00000002"
            report "RTC_CA2=1 did not clamp to 2: " & to_hstring(rdata) severity error;
        apb_write(REG_RTC_CA2, x"00000000");

        -- Configure CA1=10 ticks, CB1=12 ticks, EN=1, CLK_REAL=0, IRQA=IRQ(01), IRQB=NMI(10)
        apb_write(REG_RTC_CA1, std_logic_vector(to_unsigned(10, 32)));
        apb_write(REG_RTC_CB1, std_logic_vector(to_unsigned(12, 32)));
        apb_write(REG_RTC_CTRL, x"00000025"); -- EN=1, IRQA=01 (bits 3:2), IRQB=10 (bits 5:4)
        apb_read(REG_RTC_CTRL, rdata);
        assert rdata(5 downto 0) = "100101"
            report "RTC_CTRL readback mismatch: " & to_hstring(rdata) severity error;
        assert rtc_irqa_mode = "01" and rtc_irqb_mode = "10" and rtc_clk_real = '0'
            report "RTC mode outputs mismatch" severity error;

        cpu_idle_cycles(1);
        -- Clear timer and enable PIA CA1 & CB1 falling-edge interrupts (CRA/CRB = $05)
        cpu_write(x"C020", x"00");
        cpu_write(x"C001", x"05");
        cpu_write(x"C003", x"05");
        -- Clear any pending flags by reading Port A and Port B
        cpu_read(x"C000", cpu_val, dd_seen);
        cpu_read(x"C002", cpu_val, dd_seen);
        wait for 100 ns;
        assert pia_irqa_n = '1' and pia_irqb_n = '1'
            report "PIA IRQA_N/IRQB_N not cleared before RTC test" severity error;
        -- Run enough PHI2 cycles for both CA1 (10) and CB1 (12) to wrap
        cpu_idle_cycles(16);
        assert pia_irqa_n = '0' and pia_irqb_n = '0'
            report "PIA IRQA_N/IRQB_N did not assert from programmable RTC" severity error;
        apb_read(REG_RTC_CTRL, rdata);
        assert rdata(24) = '1' and rdata(25) = '1'
            report "RTC_CTRL.IRQA_ACT/IRQB_ACT not set: " & to_hstring(rdata) severity error;

        report "tb_c1p_floppy_apb: done";
        done <= true;
        finish;
    end process stim;
end architecture sim;
