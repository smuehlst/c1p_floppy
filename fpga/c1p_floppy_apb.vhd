-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_floppy_apb: APB3 slave 0 wrapper combining floppy_drive (with its 8 KB
-- track buffer) and c1p_bus_monitor (moved to offset 0x100).
--
-- Window: 4 KB at Sapphire APB slave 0 (0xF8100000, IO_APB_SLAVE_0_INPUT).
-- Zero wait states (PREADY = '1' always), PSLVERR = '0'.
--
-- Register map (word-aligned byte offsets):
--   0x000 CTRL      R/W  [0]     EN           C1P floppy PIA/ACIA bus enable
--                        [1]     DRIVE_8INCH  0 = 5.25" (phi2/8), 1 = 8" (phi2/4)
--                        [2]     DOUBLE_SIDED 0 = single-sided, 1 = PB5 side select
--   0x004 STATUS    R/W1C [0]    EV_TRACK_CHANGED  (write 1 to clear)
--                        [1]     EV_DRIVE_CHANGED  (write 1 to clear)
--                        [2]     EV_SIDE_CHANGED   (write 1 to clear)
--                        [3]     EV_WRITTEN        (write 1 to clear)
--                   RO   [8]     CUR_DRIVE    0 = DRIVE0 (OSI 1), 1 = DRIVE1 (OSI 2)
--                        [9]     CUR_SIDE     0 or 1
--                        [10]    DRIVE_EN     1 = drive selected
--                        [11]    HEAD_LOAD    1 = PB7 low (head on disk)
--                        [12]    WRITE_EN     1 = PB0 low (writing)
--                        [13]    INDEX        1 = over index hole
--                        [14]    TRACK_VALID  1 = shared track buffer valid
--                        [15]    BUS_ACTIVE   1 = C1P PHI2 active
--                        [31:16] BIT_POS      current bit cell index (0..65535)
--   0x008 DRIVE0    R/W  [0]     MOUNTED      1 = mounted / ready (PA0 = 0)
--                        [1]     WP           1 = write protected (PA5 = 0; reset 1)
--                        [2]     TRACK_VALID  1 = track buffer valid for DRIVE0
--                   RO   [3]     FAULT        1 = write-protect fault latched
--                        [4]     SIDE         last selected side (0 or 1)
--                        [14:8]  HEAD_POS     current track (0..79)
--   0x00C DRIVE1    same layout as DRIVE0 for drive 1 (OSI 2, PA4 ready)
--   0x010 TRACKLEN  R/W  [16:0]  bits per track (1..65536; reset 25000)
--   0x014 BUFADDR   R/W  [10:0]  32-bit word index (0..2047), auto-increments
--   0x018 BUFDATA   R/W  [31:0]  32 bit cells at BUFADDR (bit 0 = earliest)
--   0x020 RTC_CTRL  R/W  [0]     EN           610 interval timer master enable
--                        [1]     CLK_REAL     0 = PHI2, 1 = real 1.000 MHz
--                        [3:2]   IRQA_MODE    00=off, 01=IRQ, 10=NMI, 11=both
--                        [5:4]   IRQB_MODE    00=off, 01=IRQ, 10=NMI, 11=both
--                   RO   [24]    IRQA_ACT     live not pia_irqa_n
--                        [25]    IRQB_ACT     live not pia_irqb_n
--                        [29:26] OUTS         live CB2/CB1/CA2/CA1 outputs
--   0x024 RTC_CA1   R/W  [23:0]  CA1 reload ticks (0=off, 2..16777215; 1->2)
--   0x028 RTC_CA2   R/W  [23:0]  CA2 reload ticks
--   0x02C RTC_CB1   R/W  [23:0]  CB1 reload ticks
--   0x030 RTC_CB2   R/W  [23:0]  CB2 reload ticks
--   0x100 MONITOR   RO   0x100 LIVE, 0x104 LAST, 0x108 COUNT,
--                        0x110 LAST_IO, 0x114 IO_COUNT (c1p_bus_monitor)
--   0x200 MBOX      R/W  0x200 CTRL, 0x204 STATUS, 0x208 ARGS, 0x20C RESP,
--                        0x400..0x7FC BUF[0..255] (c1p_mailbox)
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_floppy_apb is
    generic (
        INDEX_BITS : positive := 500;
        MAX_TRACK  : positive := 79
    );
    port (
        clk         : in  std_logic;
        reset       : in  std_logic;

        -- C1P bus pins for c1p_bus_monitor
        t_a         : in  std_logic_vector(15 downto 0);
        t_d         : in  std_logic_vector(7 downto 0);
        t_phi2      : in  std_logic;
        t_rw        : in  std_logic;

        -- Synchronized bus status & timing from c1p_bus_if
        bus_active  : in  std_logic;
        phi2_fall   : in  std_logic;

        -- Floppy interface enable to c1p_bus_if (pia_en / acia_en)
        floppy_en   : out std_logic;

        -- Host mailbox interface to c1p_bus_if ($C100-$C1FF & $C800-$C87F)
        mbox_en     : out std_logic;
        mbox_raddr  : in  std_logic_vector(7 downto 0);
        mbox_waddr  : in  std_logic_vector(7 downto 0);
        mbox_wdata  : in  std_logic_vector(7 downto 0);
        mbox_rdata  : out std_logic_vector(7 downto 0);
        mbox_wr_stb : in  std_logic;

        -- Optional interrupt output (active high when any sticky STATUS event is set)
        irq_o       : out std_logic;

        -- 610 interval timer / RTC control and live status
        rtc_en         : out std_logic;
        rtc_clk_real   : out std_logic;
        rtc_irqa_mode  : out std_logic_vector(1 downto 0);
        rtc_irqb_mode  : out std_logic_vector(1 downto 0);
        rtc_ca1_reload : out std_logic_vector(23 downto 0);
        rtc_ca2_reload : out std_logic_vector(23 downto 0);
        rtc_cb1_reload : out std_logic_vector(23 downto 0);
        rtc_cb2_reload : out std_logic_vector(23 downto 0);
        rtc_outs       : in  std_logic_vector(3 downto 0);
        pia_irqa_n     : in  std_logic;
        pia_irqb_n     : in  std_logic;

        -- 6820 PIA ports
        pa_in       : out std_logic_vector(7 downto 0);
        pa_out      : in  std_logic_vector(7 downto 0);
        pa_ddr      : in  std_logic_vector(7 downto 0);
        pb_out      : in  std_logic_vector(7 downto 0);
        pb_ddr      : in  std_logic_vector(7 downto 0);

        -- 6850 ACIA serial interface
        rx_ce       : out std_logic;
        rxd         : out std_logic;
        tx_ce       : out std_logic;
        txd         : in  std_logic;

        -- APB3 slave 0
        apb_paddr   : in  std_logic_vector(11 downto 0);
        apb_psel    : in  std_logic;
        apb_penable : in  std_logic;
        apb_pwrite  : in  std_logic;
        apb_pwdata  : in  std_logic_vector(31 downto 0);
        apb_prdata  : out std_logic_vector(31 downto 0);
        apb_pready  : out std_logic;
        apb_pslverr : out std_logic
    );
end entity c1p_floppy_apb;

architecture rtl of c1p_floppy_apb is
    constant DEFAULT_TRACKLEN : unsigned(16 downto 0) := to_unsigned(25000, 17);
    constant MAX_TRACKLEN     : unsigned(16 downto 0) := to_unsigned(65536, 17);

    -- APB address decode
    signal floppy_sel     : std_logic;
    signal rtc_sel        : std_logic;
    signal mon_sel        : std_logic;
    signal mbox_reg_sel   : std_logic;
    signal mbox_buf_sel   : std_logic;
    signal apb_wr         : std_logic;
    signal apb_rd         : std_logic;
    signal rtc_wr         : std_logic;
    signal buf_rd_setup   : std_logic;
    signal buf_wr_en      : std_logic;

    -- APB-writable control/config registers
    signal ctrl_en        : std_logic;
    signal ctrl_8inch     : std_logic;
    signal ctrl_ds        : std_logic;
    signal rtc_en_r       : std_logic;
    signal rtc_clk_real_r : std_logic;
    signal rtc_irqa_r     : std_logic_vector(1 downto 0);
    signal rtc_irqb_r     : std_logic_vector(1 downto 0);
    signal rtc_ca1_r      : std_logic_vector(23 downto 0);
    signal rtc_ca2_r      : std_logic_vector(23 downto 0);
    signal rtc_cb1_r      : std_logic_vector(23 downto 0);
    signal rtc_cb2_r      : std_logic_vector(23 downto 0);
    signal mounted_r      : std_logic_vector(1 downto 0);
    signal wp_r           : std_logic_vector(1 downto 0);
    signal track_len_r    : unsigned(16 downto 0);
    signal buf_addr_r     : unsigned(10 downto 0);
    signal ev_status      : std_logic_vector(3 downto 0);

    -- Drive model handshakes & status
    signal track_valid_wr : std_logic_vector(1 downto 0);
    signal track_valid_in : std_logic;
    signal buf_rdata      : std_logic_vector(31 downto 0);
    signal ev_track_chg   : std_logic;
    signal ev_drive_chg   : std_logic;
    signal ev_side_chg    : std_logic;
    signal ev_written     : std_logic;

    signal cur_drive      : std_logic;
    signal cur_side       : std_logic;
    signal drive_en       : std_logic;
    signal head_load      : std_logic;
    signal write_en       : std_logic;
    signal index_pulse    : std_logic;
    signal track_valid    : std_logic;
    signal buf_drive      : std_logic;
    signal bit_pos        : std_logic_vector(15 downto 0);
    signal head_pos_0     : std_logic_vector(6 downto 0);
    signal head_pos_1     : std_logic_vector(6 downto 0);
    signal drive_side     : std_logic_vector(1 downto 0);
    signal fault          : std_logic_vector(1 downto 0);

    -- Bus monitor sub-block (at 0x100) and mailbox sub-block (at 0x200/0x400)
    signal mon_paddr      : std_logic_vector(11 downto 0);
    signal mon_psel       : std_logic;
    signal mon_prdata     : std_logic_vector(31 downto 0);
    signal mbox_prdata    : std_logic_vector(31 downto 0);

    -- Readback words
    signal ctrl_word      : std_logic_vector(31 downto 0);
    signal status_word    : std_logic_vector(31 downto 0);
    signal drive0_word    : std_logic_vector(31 downto 0);
    signal drive1_word    : std_logic_vector(31 downto 0);
    signal tracklen_word  : std_logic_vector(31 downto 0);
    signal bufaddr_word   : std_logic_vector(31 downto 0);
    signal rtc_ctrl_word  : std_logic_vector(31 downto 0);
    signal rtc_prdata     : std_logic_vector(31 downto 0);
    signal floppy_prdata  : std_logic_vector(31 downto 0);

    function clamp_reload(w : std_logic_vector(23 downto 0)) return std_logic_vector is
    begin
        if unsigned(w) = 1 then
            return std_logic_vector(to_unsigned(2, 24));
        else
            return w;
        end if;
    end function clamp_reload;
begin
    -- Address decode:
    --   0x000-0x01F = floppy registers
    --   0x020-0x03F = RTC / interval timer registers
    --   0x100-0x11F = bus monitor
    --   0x200-0x21F = mailbox control/status registers
    --   0x400-0x7FF = mailbox 256-byte shared buffer (word-spaced)
    floppy_sel   <= '1' when apb_paddr(11 downto 5) = "0000000" else '0';
    rtc_sel      <= '1' when apb_paddr(11 downto 5) = "0000001" else '0';
    mon_sel      <= '1' when apb_paddr(11 downto 5) = "0001000" else '0';
    mbox_reg_sel <= '1' when apb_paddr(11 downto 5) = "0010000" else '0';
    mbox_buf_sel <= '1' when apb_paddr(11 downto 10) = "01"     else '0';

    apb_wr <= apb_psel and apb_penable and apb_pwrite and floppy_sel;
    apb_rd <= apb_psel and apb_penable and (not apb_pwrite) and floppy_sel;
    rtc_wr <= apb_psel and apb_penable and apb_pwrite and rtc_sel;

    -- BUFDATA (0x018, word offset "110") BRAM control strobes
    buf_rd_setup <= '1' when (apb_psel = '1' and apb_penable = '0'
                              and apb_pwrite = '0' and floppy_sel = '1'
                              and apb_paddr(4 downto 2) = "110") else '0';
    buf_wr_en    <= '1' when (apb_wr = '1' and apb_paddr(4 downto 2) = "110") else '0';

    -- DRIVE0 / DRIVE1 TRACK_VALID write strobes (only allow setting valid when mounted = 1)
    track_valid_wr(0) <= '1' when (apb_wr = '1' and apb_paddr(4 downto 2) = "010") else '0';
    track_valid_wr(1) <= '1' when (apb_wr = '1' and apb_paddr(4 downto 2) = "011") else '0';
    track_valid_in    <= apb_pwdata(2) and apb_pwdata(0);

    regs : process (clk, reset)
        variable w1c_mask : std_logic_vector(3 downto 0);
    begin
        if reset = '1' then
            ctrl_en        <= '0';
            ctrl_8inch     <= '0';
            ctrl_ds        <= '0';
            rtc_en_r       <= '0';
            rtc_clk_real_r <= '0';
            rtc_irqa_r     <= (others => '0');
            rtc_irqb_r     <= (others => '0');
            rtc_ca1_r      <= (others => '0');
            rtc_ca2_r      <= (others => '0');
            rtc_cb1_r      <= (others => '0');
            rtc_cb2_r      <= (others => '0');
            mounted_r      <= "00";
            wp_r        <= "11"; -- write-protected by default
            track_len_r <= DEFAULT_TRACKLEN;
            buf_addr_r  <= (others => '0');
            ev_status   <= (others => '0');
        elsif rising_edge(clk) then
            w1c_mask := (others => '0');

            if apb_wr = '1' then
                case apb_paddr(4 downto 2) is
                    when "000" => -- CTRL
                        ctrl_en    <= apb_pwdata(0);
                        ctrl_8inch <= apb_pwdata(1);
                        ctrl_ds    <= apb_pwdata(2);

                    when "001" => -- STATUS (W1C)
                        w1c_mask := apb_pwdata(3 downto 0);

                    when "010" => -- DRIVE0
                        mounted_r(0) <= apb_pwdata(0);
                        wp_r(0)      <= apb_pwdata(1);

                    when "011" => -- DRIVE1
                        mounted_r(1) <= apb_pwdata(0);
                        wp_r(1)      <= apb_pwdata(1);

                    when "100" => -- TRACKLEN (clamped to 1..65536)
                        if unsigned(apb_pwdata) = 0 then
                            track_len_r <= to_unsigned(1, 17);
                        elsif unsigned(apb_pwdata) > resize(MAX_TRACKLEN, 32) then
                            track_len_r <= MAX_TRACKLEN;
                        else
                            track_len_r <= unsigned(apb_pwdata(16 downto 0));
                        end if;

                    when "101" => -- BUFADDR
                        buf_addr_r <= unsigned(apb_pwdata(10 downto 0));

                    when "110" => -- BUFDATA write: auto-increment BUFADDR
                        buf_addr_r <= buf_addr_r + 1;

                    when others =>
                        null;
                end case;
            elsif apb_rd = '1' and apb_paddr(4 downto 2) = "110" then
                -- BUFDATA read: auto-increment BUFADDR
                buf_addr_r <= buf_addr_r + 1;
            elsif rtc_wr = '1' then
                case apb_paddr(4 downto 2) is
                    when "000" => -- RTC_CTRL (0x020)
                        rtc_en_r       <= apb_pwdata(0);
                        rtc_clk_real_r <= apb_pwdata(1);
                        rtc_irqa_r     <= apb_pwdata(3 downto 2);
                        rtc_irqb_r     <= apb_pwdata(5 downto 4);

                    when "001" => -- RTC_CA1 (0x024)
                        rtc_ca1_r <= clamp_reload(apb_pwdata(23 downto 0));

                    when "010" => -- RTC_CA2 (0x028)
                        rtc_ca2_r <= clamp_reload(apb_pwdata(23 downto 0));

                    when "011" => -- RTC_CB1 (0x02C)
                        rtc_cb1_r <= clamp_reload(apb_pwdata(23 downto 0));

                    when "100" => -- RTC_CB2 (0x030)
                        rtc_cb2_r <= clamp_reload(apb_pwdata(23 downto 0));

                    when others =>
                        null;
                end case;
            end if;

            -- Sticky event flags: HW event set has priority over simultaneous W1C
            ev_status(0) <= (ev_status(0) and not w1c_mask(0)) or ev_track_chg;
            ev_status(1) <= (ev_status(1) and not w1c_mask(1)) or ev_drive_chg;
            ev_status(2) <= (ev_status(2) and not w1c_mask(2)) or ev_side_chg;
            ev_status(3) <= (ev_status(3) and not w1c_mask(3)) or ev_written;
        end if;
    end process regs;

    u_drive : entity work.floppy_drive
    generic map (
        INDEX_BITS => INDEX_BITS,
        MAX_TRACK  => MAX_TRACK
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
        drive_8inch    => ctrl_8inch,
        double_sided   => ctrl_ds,
        track_len      => track_len_r,
        mounted        => mounted_r,
        wp             => wp_r,
        track_valid_wr => track_valid_wr,
        track_valid_in => track_valid_in,
        buf_rd_setup   => buf_rd_setup,
        buf_wr_en      => buf_wr_en,
        buf_addr       => std_logic_vector(buf_addr_r),
        buf_wdata      => apb_pwdata,
        buf_rdata      => buf_rdata,
        ev_track_chg   => ev_track_chg,
        ev_drive_chg   => ev_drive_chg,
        ev_side_chg    => ev_side_chg,
        ev_written     => ev_written,
        cur_drive_o    => cur_drive,
        cur_side_o     => cur_side,
        drive_en_o     => drive_en,
        head_load_o    => head_load,
        write_en_o     => write_en,
        index_o        => index_pulse,
        track_valid_o  => track_valid,
        buf_drive_o    => buf_drive,
        bit_pos_o      => bit_pos,
        head_pos_0_o   => head_pos_0,
        head_pos_1_o   => head_pos_1,
        drive_side_o   => drive_side,
        fault_o        => fault
    );

    -- c1p_bus_monitor at 0x100-0x114
    mon_paddr <= "0000000" & apb_paddr(4 downto 0);
    mon_psel  <= apb_psel and mon_sel;

    u_bus_monitor : entity work.c1p_bus_monitor
    port map (
        clk         => clk,
        reset       => reset,
        t_a         => t_a,
        t_d         => t_d,
        t_phi2      => t_phi2,
        t_rw        => t_rw,
        apb_paddr   => mon_paddr,
        apb_psel    => mon_psel,
        apb_penable => apb_penable,
        apb_pwrite  => apb_pwrite,
        apb_pwdata  => apb_pwdata,
        apb_prdata  => mon_prdata,
        apb_pready  => open,
        apb_pslverr => open
    );

    u_mailbox : entity work.c1p_mailbox
    port map (
        clk         => clk,
        reset       => reset,
        mbox_en     => mbox_en,
        c1p_raddr   => mbox_raddr,
        c1p_waddr   => mbox_waddr,
        c1p_wdata   => mbox_wdata,
        c1p_rdata   => mbox_rdata,
        c1p_wr_stb  => mbox_wr_stb,
        apb_paddr   => apb_paddr,
        apb_psel    => apb_psel,
        apb_penable => apb_penable,
        apb_pwrite  => apb_pwrite,
        apb_pwdata  => apb_pwdata,
        apb_reg_sel => mbox_reg_sel,
        apb_buf_sel => mbox_buf_sel,
        apb_prdata  => mbox_prdata
    );

    -- Assemble readback registers
    ctrl_word     <= (31 downto 3 => '0') & ctrl_ds & ctrl_8inch & ctrl_en;
    status_word   <= bit_pos & bus_active & track_valid & index_pulse & write_en
                     & head_load & drive_en & cur_side & cur_drive
                     & "0000" & ev_status;
    drive0_word   <= (31 downto 15 => '0') & head_pos_0 & "000" & drive_side(0)
                     & fault(0) & (track_valid and not buf_drive) & wp_r(0) & mounted_r(0);
    drive1_word   <= (31 downto 15 => '0') & head_pos_1 & "000" & drive_side(1)
                     & fault(1) & (track_valid and buf_drive) & wp_r(1) & mounted_r(1);
    tracklen_word <= (31 downto 17 => '0') & std_logic_vector(track_len_r);
    bufaddr_word  <= (31 downto 11 => '0') & std_logic_vector(buf_addr_r);
    rtc_ctrl_word <= "00" & rtc_outs & (not pia_irqb_n) & (not pia_irqa_n)
                     & (23 downto 6 => '0')
                     & rtc_irqb_r & rtc_irqa_r & rtc_clk_real_r & rtc_en_r;

    with apb_paddr(4 downto 2) select floppy_prdata <=
        ctrl_word       when "000",
        status_word     when "001",
        drive0_word     when "010",
        drive1_word     when "011",
        tracklen_word   when "100",
        bufaddr_word    when "101",
        buf_rdata       when "110",
        (others => '0') when others;

    with apb_paddr(4 downto 2) select rtc_prdata <=
        rtc_ctrl_word             when "000",
        x"00" & rtc_ca1_r         when "001",
        x"00" & rtc_ca2_r         when "010",
        x"00" & rtc_cb1_r         when "011",
        x"00" & rtc_cb2_r         when "100",
        (others => '0')           when others;

    apb_prdata  <= floppy_prdata when floppy_sel = '1'                          else
                   rtc_prdata    when rtc_sel = '1'                             else
                   mon_prdata    when mon_sel = '1'                             else
                   mbox_prdata   when (mbox_reg_sel = '1' or mbox_buf_sel = '1') else
                   (others => '0');
    apb_pready  <= '1';
    apb_pslverr <= '0';

    floppy_en      <= ctrl_en;
    rtc_en         <= rtc_en_r;
    rtc_clk_real   <= rtc_clk_real_r;
    rtc_irqa_mode  <= rtc_irqa_r;
    rtc_irqb_mode  <= rtc_irqb_r;
    rtc_ca1_reload <= rtc_ca1_r;
    rtc_ca2_reload <= rtc_ca2_r;
    rtc_cb1_reload <= rtc_cb1_r;
    rtc_cb2_reload <= rtc_cb2_r;
    irq_o          <= ev_status(0) or ev_status(1) or ev_status(2) or ev_status(3);
end architecture rtl;
