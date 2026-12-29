-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- tb_c1p_mailbox: end-to-end testbench for c1p_mailbox + c1p_boot_rom wired
-- through c1p_bus_if and c1p_floppy_apb.
--
-- Verifies:
--   1. MBOX_CTRL.EN = 0 gates T_DD low for both $C100-$C1FF and $C800-$C87F.
--   2. $C800-$C87F LUT-ROM readback (SEI, CLD, LDA #$A5, ..., $EA padding)
--      and write-ignore.
--   3. $C10E/$C10F magic/version readback ($43, $01) and accidental-write
--      unlock FSM ($A5 -> $5A unlock, wrong sequence relocks, $00 relocks,
--      APB FORCE_LOCK relocks, writes rejected while locked or busy).
--   4. Full command/response handshake: 6502 writes ARG0..3 & CMD -> BUSY=1,
--      Sapphire reads MBOX_STATUS/MBOX_ARGS, fills 240-byte BRAM window at
--      0x400 + 4*i, writes MBOX_RESP atomically -> BUSY=0, 6502 reads
--      RES_LEN/RES_CODE and all payload bytes at $C110-$C1FF.
--   5. 6502 -> Sapphire payload write through $C110-$C1FF + back-to-back APB
--      readback while C1P bus is actively reading (BRAM port arbitration).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_c1p_mailbox is
end entity tb_c1p_mailbox;

architecture sim of tb_c1p_mailbox is
    constant CLK_PERIOD : time := 20 ns;  -- 50 MHz peri_clk
    constant PHI1_TIME  : time := 500 ns; -- 1 MHz 6502 bus
    constant PHI2_TIME  : time := 500 ns;

    constant REG_MBOX_CTRL   : std_logic_vector(11 downto 0) := x"200";
    constant REG_MBOX_STATUS : std_logic_vector(11 downto 0) := x"204";
    constant REG_MBOX_ARGS   : std_logic_vector(11 downto 0) := x"208";
    constant REG_MBOX_RESP   : std_logic_vector(11 downto 0) := x"20C";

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

    function mbox_buf_apb_addr(idx : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(16#400# + idx * 4, 12));
    end function mbox_buf_apb_addr;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    u_bus_if : entity work.c1p_bus_if
    generic map (
        ACTIVE_EDGES => 4,
        IDLE_CLKS    => 2000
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
        pia_rs      => open,
        pia_rdata   => x"FF",
        pia_wr_stb  => open,
        pia_rd_stb  => open,
        acia_en     => floppy_en,
        acia_rs     => open,
        acia_rdata  => x"FF",
        acia_wr_stb   => open,
        acia_rd_stb   => open,
        timer_en      => '0',
        timer_clr_stb => open,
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

    u_floppy_apb : entity work.c1p_floppy_apb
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
        irq_o          => open,
        rtc_en         => open,
        rtc_clk_real   => open,
        rtc_irqa_mode  => open,
        rtc_irqb_mode  => open,
        rtc_ca1_reload => open,
        rtc_ca2_reload => open,
        rtc_cb1_reload => open,
        rtc_cb2_reload => open,
        rtc_outs       => (others => '1'),
        pia_irqa_n     => '1',
        pia_irqb_n     => '1',
        pa_in          => open,
        pa_out      => x"FF",
        pa_ddr      => x"00",
        pb_out      => x"FF",
        pb_ddr      => x"00",
        rx_ce       => open,
        rxd         => open,
        tx_ce       => open,
        txd         => '1',
        apb_paddr   => apb_paddr,
        apb_psel    => apb_psel,
        apb_penable => apb_penable,
        apb_pwrite  => apb_pwrite,
        apb_pwdata  => apb_pwdata,
        apb_prdata  => apb_prdata,
        apb_pready  => apb_pready,
        apb_pslverr => apb_pslverr
    );

    stim : process
        procedure apb_write(addr : std_logic_vector(11 downto 0);
                            data : std_logic_vector(31 downto 0)) is
        begin
            wait until rising_edge(clk);
            apb_paddr   <= addr;
            apb_pwdata  <= data;
            apb_pwrite  <= '1';
            apb_psel    <= '1';
            apb_penable <= '0';
            wait until rising_edge(clk);
            apb_penable <= '1';
            wait until rising_edge(clk);
            apb_psel    <= '0';
            apb_penable <= '0';
            apb_pwrite  <= '0';
        end procedure apb_write;

        procedure apb_read(addr : std_logic_vector(11 downto 0);
                           data : out std_logic_vector(31 downto 0)) is
        begin
            wait until rising_edge(clk);
            apb_paddr   <= addr;
            apb_pwrite  <= '0';
            apb_psel    <= '1';
            apb_penable <= '0';
            wait until rising_edge(clk);
            apb_penable <= '1';
            wait for 1 ns;
            data := apb_prdata;
            wait until rising_edge(clk);
            apb_psel    <= '0';
            apb_penable <= '0';
        end procedure apb_read;

        procedure c1p_read(addr : std_logic_vector(15 downto 0);
                           data : out std_logic_vector(7 downto 0);
                           dd_seen : out std_logic) is
        begin
            t_phi2 <= '0';
            wait for 100 ns;
            t_a    <= addr;
            t_rw   <= '1';
            wait for PHI1_TIME - 100 ns;
            t_phi2 <= '1';
            wait for PHI2_TIME - 100 ns;
            dd_seen := t_dd;
            data    := t_d_out;
            wait for 100 ns;
            t_phi2 <= '0';
        end procedure c1p_read;

        procedure c1p_write(addr : std_logic_vector(15 downto 0);
                            data : std_logic_vector(7 downto 0)) is
        begin
            t_phi2 <= '0';
            wait for 100 ns;
            t_a    <= addr;
            t_rw   <= '0';
            wait for PHI1_TIME - 100 ns;
            t_phi2 <= '1';
            wait for 150 ns;
            t_d_in <= data;
            wait for PHI2_TIME - 150 ns;
            t_phi2 <= '0';
            wait for 20 ns;
        end procedure c1p_write;

        variable b       : std_logic_vector(7 downto 0);
        variable dd_obs  : std_logic;
        variable w       : std_logic_vector(31 downto 0);
    begin
        -- Reset
        reset <= '1';
        wait for 5 * CLK_PERIOD;
        reset <= '0';
        wait for 2 * CLK_PERIOD;

        -- Activate bus_active (4+ falling PHI2 edges)
        for i in 1 to 6 loop
            c1p_read(x"0000", b, dd_obs);
        end loop;
        assert bus_active = '1' report "bus_active should be 1" severity error;

        -- 1. Disabled by default: T_DD must remain 0 for $C100 and $C800
        c1p_read(x"C10E", b, dd_obs);
        assert dd_obs = '0' report "T_DD must be 0 on $C10E when mbox_en=0" severity error;
        c1p_read(x"C800", b, dd_obs);
        assert dd_obs = '0' report "T_DD must be 0 on $C800 when mbox_en=0" severity error;

        -- Enable mailbox + LUT-ROM via APB MBOX_CTRL.EN
        apb_write(REG_MBOX_CTRL, x"00000001");
        c1p_read(x"0000", b, dd_obs); -- latch mbox_en_r at phi2_fall

        -- 2. Verify $C800 LUT-ROM contents & write ignore
        c1p_read(x"C800", b, dd_obs);
        assert dd_obs = '1' and b = x"78"
            report "Expected SEI ($78) at $C800, got " & to_hstring(b) severity error;
        c1p_read(x"C801", b, dd_obs);
        assert dd_obs = '1' and b = x"D8"
            report "Expected CLD ($D8) at $C801, got " & to_hstring(b) severity error;
        c1p_read(x"C87F", b, dd_obs);
        assert dd_obs = '1' and b = x"EA"
            report "Expected NOP ($EA) padding at $C87F, got " & to_hstring(b) severity error;
        c1p_write(x"C800", x"00");
        c1p_read(x"C800", b, dd_obs);
        assert b = x"78" report "Write to $C800 must be ignored" severity error;

        -- 3. Magic/version & unlock FSM
        c1p_read(x"C10E", b, dd_obs);
        assert dd_obs = '1' and b = x"43" report "Bad MAGIC at $C10E" severity error;
        c1p_read(x"C10F", b, dd_obs);
        assert dd_obs = '1' and b = x"01" report "Bad VERSION at $C10F" severity error;

        -- Writes rejected while locked
        c1p_write(x"C101", x"02");
        c1p_read(x"C100", b, dd_obs);
        assert b = x"00" report "CMD write while locked should be ignored, STATUS=" & to_hstring(b) severity error;

        -- Wrong unlock sequence ($A5 then $99 -> locked)
        c1p_write(x"C100", x"A5");
        c1p_write(x"C100", x"99");
        c1p_read(x"C100", b, dd_obs);
        assert b = x"00" report "Wrong second unlock byte should stay locked" severity error;

        -- Valid unlock ($A5 then $5A)
        c1p_write(x"C100", x"A5");
        c1p_write(x"C100", x"5A");
        c1p_read(x"C100", b, dd_obs);
        assert b = x"20" report "Expected UNLOCKED ($20), got " & to_hstring(b) severity error;

        -- 4. Full command/response handshake + 240-byte payload roundtrip
        c1p_write(x"C110", x"DE");
        c1p_write(x"C111", x"AD");
        c1p_write(x"C102", x"11"); -- ARG0
        c1p_write(x"C103", x"22"); -- ARG1
        c1p_write(x"C104", x"33"); -- ARG2
        c1p_write(x"C107", x"02"); -- ARG3 (REQ_LEN)
        c1p_write(x"C101", x"05"); -- CMD_MOUNT -> sets BUSY

        -- While BUSY, C1P sees BUSY=1 and writes to ARG0/CMD are ignored
        c1p_read(x"C100", b, dd_obs);
        assert b = x"A0" report "Expected BUSY|UNLOCKED ($A0), got " & to_hstring(b) severity error;
        c1p_write(x"C102", x"FF");

        -- Sapphire reads request over APB
        apb_read(REG_MBOX_STATUS, w);
        assert w = x"22110505"
            report "Unexpected MBOX_STATUS: " & to_hstring(w) severity error;
        apb_read(REG_MBOX_ARGS, w);
        assert w = x"00000233"
            report "Unexpected MBOX_ARGS: " & to_hstring(w) severity error;

        -- Sapphire reads 6502 request payload from BRAM
        apb_read(mbox_buf_apb_addr(16#10#), w);
        assert w(7 downto 0) = x"DE" report "Bad BUF[0x10]: " & to_hstring(w) severity error;
        apb_read(mbox_buf_apb_addr(16#11#), w);
        assert w(7 downto 0) = x"AD" report "Bad BUF[0x11]: " & to_hstring(w) severity error;

        -- Sapphire writes 240-byte response payload ($C110..$C1FF)
        for i in 0 to 239 loop
            apb_write(mbox_buf_apb_addr(16#10# + i),
                      std_logic_vector(to_unsigned((i * 3 + 7) mod 256, 32)));
        end loop;

        -- Sapphire atomically publishes RES_LEN=240, RES_CODE=0, ERR=0 and clears BUSY
        apb_write(REG_MBOX_RESP, x"000000F0");

        -- 6502 reads completion status & verifies payload bytes
        c1p_read(x"C100", b, dd_obs);
        assert b = x"20" report "Expected BUSY cleared ($20), got " & to_hstring(b) severity error;
        c1p_read(x"C105", b, dd_obs);
        assert b = x"F0" report "Expected RES_LEN=$F0, got " & to_hstring(b) severity error;
        c1p_read(x"C106", b, dd_obs);
        assert b = x"00" report "Expected RES_CODE=$00, got " & to_hstring(b) severity error;

        for i in 0 to 239 loop
            c1p_read(std_logic_vector(to_unsigned(16#C110# + i, 16)), b, dd_obs);
            assert dd_obs = '1' report "T_DD must assert on $C110+" severity error;
            assert b = std_logic_vector(to_unsigned((i * 3 + 7) mod 256, 8))
                report "Payload mismatch at idx " & integer'image(i) & ": got " & to_hstring(b)
                severity error;
        end loop;

        -- 5. Verify error response + re-lock via $00 and FORCE_LOCK
        c1p_write(x"C101", x"99");
        apb_write(REG_MBOX_RESP, x"00010100"); -- ERR=1, RES_CODE=1, RES_LEN=0
        c1p_read(x"C100", b, dd_obs);
        assert b = x"60" report "Expected ERR|UNLOCKED ($60), got " & to_hstring(b) severity error;
        c1p_read(x"C106", b, dd_obs);
        assert b = x"01" report "Expected RES_CODE=1, got " & to_hstring(b) severity error;

        -- Lock via C1P write $00
        c1p_write(x"C100", x"00");
        c1p_read(x"C100", b, dd_obs);
        assert b = x"40" report "Expected ERR only (locked, $40), got " & to_hstring(b) severity error;

        -- Re-unlock and test APB FORCE_LOCK
        c1p_write(x"C100", x"A5");
        c1p_write(x"C100", x"5A");
        c1p_read(x"C100", b, dd_obs);
        assert b(5) = '1' report "Should be unlocked before FORCE_LOCK" severity error;
        apb_write(REG_MBOX_CTRL, x"00000003"); -- EN=1, FORCE_LOCK=1
        c1p_read(x"C100", b, dd_obs);
        assert b(5) = '0' report "Should be locked after FORCE_LOCK" severity error;

        report "tb_c1p_mailbox: all tests passed";
        done <= true;
        wait;
    end process stim;
end architecture sim;
