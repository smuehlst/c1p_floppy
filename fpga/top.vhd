-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_floppy: top level for the T20Q100F3 on the c1p_floppy board.
--
-- The Sapphire SoC runs from PLL_BR0 (12 MHz T_CLK12M -> 75 MHz system, 50 MHz
-- peripheral clock) and controls the floppy drive model + C1P bus monitor
-- (c1p_floppy_apb) on APB slave 0. c1p_bus_if serves the 32 KB RAM extension
-- at $2000-$9FFF and, when enabled via CTRL.EN, the 6820 PIA ($C000-$C00F) and
-- 6850 ACIA ($C010-$C01F) on the C1P bus.
-- SPI0 reaches the internal flash, SPI1 the microSD card.
--
-- Port names match the Interface Designer file c1p_floppy.peri.xml; the pin
-- assignment there follows the schematic (pcb/c1p_floppy.kicad_sch).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity c1p_floppy is
    port (
        -- PLL_BR0
        sys_clk              : in  std_logic;
        peri_clk             : in  std_logic;
        pll_locked           : in  std_logic;
        pll_rstn             : out std_logic;

        -- C1P bus (J1), FPGA side of U6/U11 and Q1-Q3
        t_a                  : in  std_logic_vector(15 downto 0);
        t_d_in               : in  std_logic_vector(7 downto 0);
        t_d_out              : out std_logic_vector(7 downto 0);
        t_d_oe               : out std_logic_vector(7 downto 0);
        t_phi2               : in  std_logic;
        t_rw                 : in  std_logic;
        t_dd                 : out std_logic;
        t_oe_n               : out std_logic;
        t_irq                : out std_logic;
        t_nmi                : out std_logic;

        -- FT4232H channel C (UART) and channel A (RISC-V JTAG)
        system_uart_0_io_rxd : in  std_logic;
        system_uart_0_io_txd : out std_logic;
        t_rv_jtag_tck        : in  std_logic;
        t_rv_jtag_tms        : in  std_logic;
        t_rv_jtag_tdi        : in  std_logic;
        t_rv_jtag_tdo        : out std_logic;

        -- microSD (J3), SPI mode
        t_sd_sclk            : out std_logic;
        t_sd_di              : out std_logic;
        t_sd_cs              : out std_logic;
        t_sd_d0              : in  std_logic;
        t_sd_det_n           : in  std_logic;

        -- internal SPI flash (SPI_FLASH0, x1), shared with the configuration
        spi_flash_sclk       : out std_logic;
        spi_flash_cs_n       : out std_logic;
        spi_flash_mosi       : out std_logic;
        spi_flash_miso       : in  std_logic;
        spi_flash_wp_n       : out std_logic;
        spi_flash_hold_n     : out std_logic;

        -- user LEDs D5/D6 (high = on) and button SW2 (low = pressed)
        t_user_led_1         : out std_logic;
        t_user_led_2         : out std_logic;
        btn_usr1_n           : in  std_logic
    );
end entity c1p_floppy;

architecture top of c1p_floppy is

    -- From ip/sapphire/sapphire_tmpl.vhd (SOFT_TAP = 1, no external memory)
    component sapphire is
    port (
        io_systemClk : in std_logic;
        io_peripheralClk : in std_logic;
        io_peripheralReset : out std_logic;
        io_jtag_tms : in std_logic;
        io_jtag_tdi : in std_logic;
        io_jtag_tdo : out std_logic;
        io_jtag_tck : in std_logic;
        system_spi_0_io_data_0_read : in std_logic;
        system_spi_0_io_data_0_write : out std_logic;
        system_spi_0_io_data_0_writeEnable : out std_logic;
        system_spi_0_io_data_1_read : in std_logic;
        system_spi_0_io_data_1_write : out std_logic;
        system_spi_0_io_data_1_writeEnable : out std_logic;
        system_spi_0_io_data_2_read : in std_logic;
        system_spi_0_io_data_2_write : out std_logic;
        system_spi_0_io_data_2_writeEnable : out std_logic;
        system_spi_0_io_data_3_read : in std_logic;
        system_spi_0_io_data_3_write : out std_logic;
        system_spi_0_io_data_3_writeEnable : out std_logic;
        system_spi_0_io_sclk_write : out std_logic;
        system_spi_1_io_data_0_read : in std_logic;
        system_spi_1_io_data_0_write : out std_logic;
        system_spi_1_io_data_0_writeEnable : out std_logic;
        system_spi_1_io_data_1_read : in std_logic;
        system_spi_1_io_data_1_write : out std_logic;
        system_spi_1_io_data_1_writeEnable : out std_logic;
        system_spi_1_io_data_2_read : in std_logic;
        system_spi_1_io_data_2_write : out std_logic;
        system_spi_1_io_data_2_writeEnable : out std_logic;
        system_spi_1_io_data_3_read : in std_logic;
        system_spi_1_io_data_3_write : out std_logic;
        system_spi_1_io_data_3_writeEnable : out std_logic;
        system_spi_1_io_sclk_write : out std_logic;
        system_spi_1_io_ss : out std_logic_vector(0 to 0);
        io_apbSlave_0_PADDR : out std_logic_vector(11 downto 0);
        io_apbSlave_0_PENABLE : out std_logic;
        io_apbSlave_0_PRDATA : in std_logic_vector(31 downto 0);
        io_apbSlave_0_PREADY : in std_logic;
        io_apbSlave_0_PSEL : out std_logic;
        io_apbSlave_0_PSLVERROR : in std_logic;
        io_apbSlave_0_PWDATA : out std_logic_vector(31 downto 0);
        io_apbSlave_0_PWRITE : out std_logic;
        io_asyncReset : in std_logic;
        io_systemReset : out std_logic;
        system_uart_0_io_txd : out std_logic;
        system_uart_0_io_rxd : in std_logic;
        system_gpio_0_io_writeEnable : out std_logic_vector(3 downto 0);
        system_gpio_0_io_write : out std_logic_vector(3 downto 0);
        system_gpio_0_io_read : in std_logic_vector(3 downto 0);
        system_spi_0_io_ss : out std_logic_vector(0 to 0)
    );
    end component sapphire;

    signal async_reset     : std_logic;
    signal peri_reset      : std_logic;

    signal apb_paddr       : std_logic_vector(11 downto 0);
    signal apb_psel        : std_logic;
    signal apb_penable     : std_logic;
    signal apb_pwrite      : std_logic;
    signal apb_pwdata      : std_logic_vector(31 downto 0);
    signal apb_prdata      : std_logic_vector(31 downto 0);
    signal apb_pready      : std_logic;
    signal apb_pslverr     : std_logic;

    signal gpio_write      : std_logic_vector(3 downto 0);
    signal gpio_read       : std_logic_vector(3 downto 0);
    signal spi0_ss         : std_logic_vector(0 to 0);
    signal spi1_ss         : std_logic_vector(0 to 0);

    signal bus_active      : std_logic;
    signal phi2_rise       : std_logic;
    signal phi2_fall       : std_logic;
    signal io_wdata        : std_logic_vector(7 downto 0);
    signal floppy_en       : std_logic;

    signal pia_rs          : std_logic_vector(1 downto 0);
    signal pia_rdata       : std_logic_vector(7 downto 0);
    signal pia_wr_stb      : std_logic;
    signal pia_rd_stb      : std_logic;
    signal pia_pa_in       : std_logic_vector(7 downto 0);
    signal pia_pa_out      : std_logic_vector(7 downto 0);
    signal pia_pa_ddr      : std_logic_vector(7 downto 0);
    signal pia_pb_out      : std_logic_vector(7 downto 0);
    signal pia_pb_ddr      : std_logic_vector(7 downto 0);
    signal pia_irqa_n      : std_logic;
    signal pia_irqb_n      : std_logic;
    signal irqa_active     : std_logic;
    signal irqb_active     : std_logic;
    signal pia_ca1         : std_logic;
    signal pia_ca2_in      : std_logic;
    signal pia_cb1         : std_logic;
    signal pia_cb2_in      : std_logic;

    signal timer_clr_stb   : std_logic;
    signal rtc_en          : std_logic;
    signal rtc_clk_real    : std_logic;
    signal rtc_irqa_mode   : std_logic_vector(1 downto 0);
    signal rtc_irqb_mode   : std_logic_vector(1 downto 0);
    signal rtc_ca1_reload  : std_logic_vector(23 downto 0);
    signal rtc_ca2_reload  : std_logic_vector(23 downto 0);
    signal rtc_cb1_reload  : std_logic_vector(23 downto 0);
    signal rtc_cb2_reload  : std_logic_vector(23 downto 0);
    signal rtc_outs        : std_logic_vector(3 downto 0);

    signal acia_rs         : std_logic;
    signal acia_rdata      : std_logic_vector(7 downto 0);
    signal acia_wr_stb     : std_logic;
    signal acia_rd_stb     : std_logic;
    signal acia_rx_ce      : std_logic;
    signal acia_rxd        : std_logic;
    signal acia_tx_ce      : std_logic;
    signal acia_txd        : std_logic;

    signal mbox_en         : std_logic;
    signal mbox_raddr      : std_logic_vector(7 downto 0);
    signal mbox_waddr      : std_logic_vector(7 downto 0);
    signal mbox_rdata      : std_logic_vector(7 downto 0);
    signal mbox_wr_stb     : std_logic;
    signal rom_raddr       : std_logic_vector(6 downto 0);
    signal rom_rdata       : std_logic_vector(7 downto 0);

begin

    pll_rstn    <= '1';
    async_reset <= not pll_locked;

    -- C1P bus: c1p_bus_if drives T_DD, T_OE_N and T_D (RAM extension + PIA/ACIA).
    -- Q2/Q3 invert active-high T_NMI/T_IRQ to active-low C1P_NMI_N/C1P_IRQ_N.
    irqa_active <= not pia_irqa_n;
    irqb_active <= not pia_irqb_n;
    t_irq       <= bus_active and rtc_en and (
                       (rtc_irqa_mode(0) and irqa_active) or
                       (rtc_irqb_mode(0) and irqb_active)
                   );
    t_nmi       <= bus_active and rtc_en and (
                       (rtc_irqa_mode(1) and irqa_active) or
                       (rtc_irqb_mode(1) and irqb_active)
                   );

    u_bus_if : entity work.c1p_bus_if
    port map (
        clk         => peri_clk,
        reset       => peri_reset,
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

    -- Combinational 128-byte LUT-ROM loader stub at $C800-$C87F (0 BRAM)
    u_boot_rom : entity work.c1p_boot_rom
    port map (
        addr => rom_raddr,
        data => rom_rdata
    );

    -- 610 programmable interval timer / Real Time Clock.
    u_timer : entity work.c1p_timer
    port map (
        clk        => peri_clk,
        reset      => peri_reset,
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

    -- 6820 PIA ($C000-$C00F, mirrored at $C040/$C080/$C0C0).
    -- Port A/B connect internally to floppy_drive inside c1p_floppy_apb.
    -- CA1/CA2/CB1/CB2 come from c1p_timer (idle high when disconnected).
    u_pia : entity work.pia6820
    port map (
        clk     => peri_clk,
        reset   => peri_reset,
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

    -- 6850 ACIA ($C010-$C01F, mirrored at $C050/$C090/$C0D0).
    -- DCD_N and CTS_N are tied low (asserted) as on the 610 sheet 8.
    u_acia : entity work.acia6850
    port map (
        clk    => peri_clk,
        reset  => peri_reset,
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

    -- SPI0 on the internal flash, single data line: the bootloader
    -- (fpga/firmware/bootloader) loads the application from it. WP_N and
    -- HOLD_N stay inactive.
    spi_flash_cs_n   <= spi0_ss(0);
    spi_flash_wp_n   <= '1';
    spi_flash_hold_n <= '1';

    -- SPI1 on the microSD card in SPI mode: CMD = MOSI, DAT0 = MISO, DAT3 = CS.
    t_sd_cs <= spi1_ss(0);

    -- GPIO0: [0] LED1, [1] LED2 (outputs); [2] button, [3] card detect (inputs).
    t_user_led_1 <= gpio_write(0);
    t_user_led_2 <= gpio_write(1);
    gpio_read    <= t_sd_det_n & btn_usr1_n & gpio_write(1 downto 0);

    u_sapphire : sapphire
    port map (
        io_systemClk => sys_clk,
        io_peripheralClk => peri_clk,
        io_peripheralReset => peri_reset,
        io_asyncReset => async_reset,
        io_systemReset => open,

        io_jtag_tck => t_rv_jtag_tck,
        io_jtag_tms => t_rv_jtag_tms,
        io_jtag_tdi => t_rv_jtag_tdi,
        io_jtag_tdo => t_rv_jtag_tdo,

        system_uart_0_io_txd => system_uart_0_io_txd,
        system_uart_0_io_rxd => system_uart_0_io_rxd,

        system_spi_0_io_sclk_write => spi_flash_sclk,
        system_spi_0_io_ss => spi0_ss,
        system_spi_0_io_data_0_write => spi_flash_mosi,
        system_spi_0_io_data_0_writeEnable => open,
        system_spi_0_io_data_0_read => '0',
        system_spi_0_io_data_1_write => open,
        system_spi_0_io_data_1_writeEnable => open,
        system_spi_0_io_data_1_read => spi_flash_miso,
        system_spi_0_io_data_2_write => open,
        system_spi_0_io_data_2_writeEnable => open,
        system_spi_0_io_data_2_read => '0',
        system_spi_0_io_data_3_write => open,
        system_spi_0_io_data_3_writeEnable => open,
        system_spi_0_io_data_3_read => '0',

        system_spi_1_io_sclk_write => t_sd_sclk,
        system_spi_1_io_ss => spi1_ss,
        system_spi_1_io_data_0_write => t_sd_di,
        system_spi_1_io_data_0_writeEnable => open,
        system_spi_1_io_data_0_read => '0',
        system_spi_1_io_data_1_write => open,
        system_spi_1_io_data_1_writeEnable => open,
        system_spi_1_io_data_1_read => t_sd_d0,
        system_spi_1_io_data_2_write => open,
        system_spi_1_io_data_2_writeEnable => open,
        system_spi_1_io_data_2_read => '0',
        system_spi_1_io_data_3_write => open,
        system_spi_1_io_data_3_writeEnable => open,
        system_spi_1_io_data_3_read => '0',

        system_gpio_0_io_write => gpio_write,
        system_gpio_0_io_writeEnable => open,
        system_gpio_0_io_read => gpio_read,

        io_apbSlave_0_PADDR => apb_paddr,
        io_apbSlave_0_PSEL => apb_psel,
        io_apbSlave_0_PENABLE => apb_penable,
        io_apbSlave_0_PWRITE => apb_pwrite,
        io_apbSlave_0_PWDATA => apb_pwdata,
        io_apbSlave_0_PRDATA => apb_prdata,
        io_apbSlave_0_PREADY => apb_pready,
        io_apbSlave_0_PSLVERROR => apb_pslverr
    );

    u_floppy_apb : entity work.c1p_floppy_apb
    port map (
        clk         => peri_clk,
        reset       => peri_reset,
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

end architecture top;
