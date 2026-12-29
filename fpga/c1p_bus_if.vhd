-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_bus_if: the board's slave interface on the C1P bus (J1).
--
-- Serves the 32 KB RAM extension at $2000-$9FFF (c1p_addr_decode, c1p_ram) and
-- exposes single-clock-domain bus interfaces for the 610 floppy 6820 PIA
-- ($C000-$C00F, mirrored at $C040/$C080/$C0C0) and 6850 ACIA ($C010-$C01F,
-- mirrored at $C050/$C090/$C0D0), each gated by its enable input (pia_en /
-- acia_en).
--
-- Safe state: T_OE_N high (U11 off), T_DD low and T_D released
-- until PHI2 has been seen toggling (ACTIVE_EDGES synchronized falling edges);
-- back to that state when no falling edge arrives for IDLE_CLKS clocks.
-- bus_active and the latched peripheral enables only change right after a
-- falling PHI2 edge (or while inactive), so T_DD never glitches inside a
-- phi2-high phase.
--
-- Read: T_DD = bus_active and PHI2 and RW and board_read_sel(A), from the pins
-- without a clock, the 610's equation. A and RW are stable while PHI2 is high,
-- so it does not glitch. T_D is driven on the same net, i.e. exactly while U11
-- points FPGA -> C1P. t_d_out is muxed from the RAM and peripheral rdata ports
-- using the stage-4 synchronized address (4 clocks = 80 ns latency, well before
-- the 6502's read setup window).
--
-- Write & read side effects: at the synchronized falling PHI2 edge, stage 4
-- holds A, D and RW sampled 20-40 ns before PHI2 fell, well inside the 6502's
-- write-data window (as c1p_bus_monitor latches LAST). Peripheral wr_stb and
-- rd_stb pulse for one clk cycle on that edge, so read side effects (clearing
-- ACIA RDRF or PIA IRQx flags) take place only after the 6502 has latched the
-- read data.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_bus_if is
    generic (
        ACTIVE_EDGES : positive := 16;   -- PHI2 falling edges before driving
        IDLE_CLKS    : positive := 500   -- clocks without one = PHI2 stopped (10 us)
    );
    port (
        clk         : in  std_logic;
        reset       : in  std_logic;

        -- C1P bus, FPGA side of U6/U11
        t_a         : in  std_logic_vector(15 downto 0);
        t_d_in      : in  std_logic_vector(7 downto 0);
        t_d_out     : out std_logic_vector(7 downto 0);
        t_d_oe      : out std_logic_vector(7 downto 0);
        t_phi2      : in  std_logic;
        t_rw        : in  std_logic;
        t_dd        : out std_logic;
        t_oe_n      : out std_logic;

        -- Synchronized PHI2 status and edge strobes (gated by bus_active)
        bus_active  : out std_logic;
        phi2_rise   : out std_logic;
        phi2_fall   : out std_logic;

        -- Shared peripheral write data (stage 4, valid with *_wr_stb)
        io_wdata    : out std_logic_vector(7 downto 0);

        -- 6820 PIA ($C000-$C00F, mirrored at $C040/$C080/$C0C0)
        pia_en      : in  std_logic;
        pia_rs      : out std_logic_vector(1 downto 0);
        pia_rdata   : in  std_logic_vector(7 downto 0);
        pia_wr_stb  : out std_logic;
        pia_rd_stb  : out std_logic;

        -- 6850 ACIA ($C010-$C01F, mirrored at $C050/$C090/$C0D0)
        acia_en     : in  std_logic;
        acia_rs     : out std_logic;
        acia_rdata  : in  std_logic_vector(7 downto 0);
        acia_wr_stb : out std_logic;
        acia_rd_stb : out std_logic;

        -- 610 interval timer clear ($C020-$C03F, mirrored at $C060/$C0A0/$C0E0)
        timer_en      : in  std_logic;
        timer_clr_stb : out std_logic;

        -- Host mailbox ($C100-$C1FF) & LUT-ROM stub ($C800-$C87F)
        mbox_en     : in  std_logic;
        mbox_raddr  : out std_logic_vector(7 downto 0);
        mbox_waddr  : out std_logic_vector(7 downto 0);
        mbox_rdata  : in  std_logic_vector(7 downto 0);
        mbox_wr_stb : out std_logic;
        rom_raddr   : out std_logic_vector(6 downto 0);
        rom_rdata   : in  std_logic_vector(7 downto 0)
    );
end entity c1p_bus_if;

architecture rtl of c1p_bus_if is
    type bus_sample_t is record
        a    : std_logic_vector(15 downto 0);
        d    : std_logic_vector(7 downto 0);
        rw   : std_logic;
        phi2 : std_logic;
    end record bus_sample_t;
    constant BUS_SAMPLE_ZERO : bus_sample_t :=
        (a => (others => '0'), d => (others => '0'), rw => '0', phi2 => '0');

    signal bus_s1 : bus_sample_t;
    signal bus_s2 : bus_sample_t;
    signal bus_s3 : bus_sample_t;
    signal bus_s4 : bus_sample_t;

    attribute async_reg : boolean;
    attribute async_reg of bus_s1 : signal is true;
    attribute async_reg of bus_s2 : signal is true;

    signal phi2_rise_i : std_logic;
    signal phi2_fall_i : std_logic;
    signal active      : std_logic;
    signal edge_count  : natural range 0 to ACTIVE_EDGES - 1;
    signal idle_count  : natural range 0 to IDLE_CLKS - 1;

    -- Peripheral enables latched outside phi2-high so T_DD never glitches
    signal pia_en_r    : std_logic;
    signal acia_en_r   : std_logic;
    signal timer_en_r  : std_logic;
    signal mbox_en_r   : std_logic;

    -- read: decode of the pins, combinational with PHI2 for T_DD;
    -- sync: decode of stage 4, matching read data mux, writes, and read side effects
    signal rd_sel_ram    : std_logic;
    signal rd_sel_pia    : std_logic;
    signal rd_sel_acia   : std_logic;
    signal rd_sel_mbox   : std_logic;
    signal rd_sel_rom    : std_logic;
    signal sync_sel_ram   : std_logic;
    signal sync_sel_pia   : std_logic;
    signal sync_sel_acia  : std_logic;
    signal sync_sel_timer : std_logic;
    signal sync_sel_mbox  : std_logic;
    signal sync_sel_rom   : std_logic;

    signal board_read_sel : std_logic;
    signal dd             : std_logic;
    signal ram_we         : std_logic;
    signal ram_rdata      : std_logic_vector(7 downto 0);
begin
    sample : process (clk, reset)
    begin
        if reset = '1' then
            bus_s1 <= BUS_SAMPLE_ZERO;
            bus_s2 <= BUS_SAMPLE_ZERO;
            bus_s3 <= BUS_SAMPLE_ZERO;
            bus_s4 <= BUS_SAMPLE_ZERO;
        elsif rising_edge(clk) then
            bus_s1 <= (a => t_a, d => t_d_in, rw => t_rw, phi2 => t_phi2);
            bus_s2 <= bus_s1;
            bus_s3 <= bus_s2;
            bus_s4 <= bus_s3;
        end if;
    end process sample;

    phi2_rise_i <= bus_s2.phi2 and (not bus_s3.phi2);
    phi2_fall_i <= (not bus_s2.phi2) and bus_s3.phi2;

    activity : process (clk, reset)
    begin
        if reset = '1' then
            active     <= '0';
            edge_count <= 0;
            idle_count <= 0;
        elsif rising_edge(clk) then
            if phi2_fall_i = '1' then
                idle_count <= 0;
                if edge_count = ACTIVE_EDGES - 1 then
                    active <= '1';
                else
                    edge_count <= edge_count + 1;
                end if;
            elsif idle_count = IDLE_CLKS - 1 then
                active     <= '0';
                edge_count <= 0;
            else
                idle_count <= idle_count + 1;
            end if;
        end if;
    end process activity;

    en_latch : process (clk, reset)
    begin
        if reset = '1' then
            pia_en_r   <= '0';
            acia_en_r  <= '0';
            timer_en_r <= '0';
            mbox_en_r  <= '0';
        elsif rising_edge(clk) then
            if active = '0' or phi2_fall_i = '1' then
                pia_en_r   <= pia_en;
                acia_en_r  <= acia_en;
                timer_en_r <= timer_en;
                mbox_en_r  <= mbox_en;
            end if;
        end if;
    end process en_latch;

    u_rd_decode : entity work.c1p_addr_decode
    port map (
        a         => t_a,
        sel_ram   => rd_sel_ram,
        sel_pia   => rd_sel_pia,
        sel_acia  => rd_sel_acia,
        sel_timer => open,
        sel_mbox  => rd_sel_mbox,
        sel_rom   => rd_sel_rom
    );

    u_sync_decode : entity work.c1p_addr_decode
    port map (
        a         => bus_s4.a,
        sel_ram   => sync_sel_ram,
        sel_pia   => sync_sel_pia,
        sel_acia  => sync_sel_acia,
        sel_timer => sync_sel_timer,
        sel_mbox  => sync_sel_mbox,
        sel_rom   => sync_sel_rom
    );

    board_read_sel <= rd_sel_ram
                      or (pia_en_r  and rd_sel_pia)
                      or (acia_en_r and rd_sel_acia)
                      or (mbox_en_r and (rd_sel_mbox or rd_sel_rom));

    dd     <= active and t_phi2 and t_rw and board_read_sel;
    t_dd   <= dd;
    t_d_oe <= (others => dd);
    t_oe_n <= not active;

    -- Writes and read side effects fire for one clk cycle at synchronized falling PHI2
    ram_we      <= phi2_fall_i and active and (not bus_s4.rw) and sync_sel_ram;
    pia_wr_stb  <= phi2_fall_i and active and pia_en_r  and (not bus_s4.rw) and sync_sel_pia;
    pia_rd_stb  <= phi2_fall_i and active and pia_en_r  and bus_s4.rw       and sync_sel_pia;
    acia_wr_stb   <= phi2_fall_i and active and acia_en_r  and (not bus_s4.rw) and sync_sel_acia;
    acia_rd_stb   <= phi2_fall_i and active and acia_en_r  and bus_s4.rw       and sync_sel_acia;
    timer_clr_stb <= phi2_fall_i and active and timer_en_r and (not bus_s4.rw) and sync_sel_timer;
    mbox_wr_stb   <= phi2_fall_i and active and mbox_en_r  and (not bus_s4.rw) and sync_sel_mbox;

    io_wdata   <= bus_s4.d;
    pia_rs     <= bus_s4.a(1 downto 0);
    acia_rs    <= bus_s4.a(0);
    mbox_raddr <= bus_s2.a(7 downto 0);
    mbox_waddr <= bus_s4.a(7 downto 0);
    rom_raddr  <= bus_s4.a(6 downto 0);

    u_ram : entity work.c1p_ram
    port map (
        clk   => clk,
        we    => ram_we,
        waddr => bus_s4.a(14 downto 0),
        wdata => bus_s4.d,
        raddr => bus_s2.a(14 downto 0),
        rdata => ram_rdata
    );

    t_d_out <= pia_rdata  when (pia_en_r = '1'  and sync_sel_pia = '1')  else
               acia_rdata when (acia_en_r = '1' and sync_sel_acia = '1') else
               mbox_rdata when (mbox_en_r = '1' and sync_sel_mbox = '1') else
               rom_rdata  when (mbox_en_r = '1' and sync_sel_rom = '1')  else
               ram_rdata;

    bus_active <= active;
    phi2_rise  <= active and phi2_rise_i;
    phi2_fall  <= active and phi2_fall_i;
end architecture rtl;
