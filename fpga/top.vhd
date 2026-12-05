--------------------------------------------------------------------------------
-- c1p_floppy: top level for the T20Q100F3 on the c1p_floppy board.
--
-- Minimal design: the Sapphire SoC runs from PLL_BR0 (12 MHz T_CLK12M ->
-- 75 MHz system, 50 MHz peripheral clock) and sees the C1P bus (J1) through
-- c1p_bus_monitor on APB slave 0. c1p_bus_if serves the 32 KB RAM extension
-- at $2000-$9FFF on the C1P bus.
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
    signal spi0_sclk       : std_logic;
    signal spi1_sclk       : std_logic;
    signal spi0_miso_lat   : std_logic;
    signal spi1_miso_lat   : std_logic;

begin

    pll_rstn    <= '1';
    async_reset <= not pll_locked;

    -- C1P bus: c1p_bus_if drives T_DD, T_OE_N and T_D (RAM extension). No
    -- interrupts yet.
    t_irq   <= '0';
    t_nmi   <= '0';

    u_bus_if : entity work.c1p_bus_if
    port map (
        clk        => peri_clk,
        reset      => peri_reset,
        t_a        => t_a,
        t_d_in     => t_d_in,
        t_d_out    => t_d_out,
        t_d_oe     => t_d_oe,
        t_phi2     => t_phi2,
        t_rw       => t_rw,
        t_dd       => t_dd,
        t_oe_n     => t_oe_n,
        bus_active => open
    );

    -- SPI0 on the internal flash, single data line: the bootloader
    -- (fpga/firmware/bootloader) loads the application from it. WP_N and
    -- HOLD_N stay inactive.
    spi_flash_sclk   <= spi0_sclk;
    spi_flash_cs_n   <= spi0_ss(0);
    spi_flash_wp_n   <= '1';
    spi_flash_hold_n <= '1';

    -- SPI1 on the microSD card in SPI mode: CMD = MOSI, DAT0 = MISO, DAT3 = CS.
    t_sd_sclk <= spi1_sclk;
    t_sd_cs   <= spi1_ss(0);

    -- Sapphire's SpiXdrMasterCtrl hardcodes lateSampling = 1 with a 2-cycle
    -- peri_clk read pipeline (40 ns after SCLK falls in Mode 0), expecting
    -- registered SPI IOs. Because SPI0 and SPI1 pins are unregistered, the
    -- slave shifts out the next bit before inputPhy_readFill samples MISO.
    -- Capture MISO while SCLK is high so each bit stays held across the
    -- falling edge until Sapphire samples it.
    process (peri_clk, peri_reset)
    begin
        if peri_reset = '1' then
            spi0_miso_lat <= '1';
            spi1_miso_lat <= '1';
        elsif rising_edge(peri_clk) then
            if spi0_sclk = '1' then
                spi0_miso_lat <= spi_flash_miso;
            end if;
            if spi1_sclk = '1' then
                spi1_miso_lat <= t_sd_d0;
            end if;
        end if;
    end process;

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

        system_spi_0_io_sclk_write => spi0_sclk,
        system_spi_0_io_ss => spi0_ss,
        system_spi_0_io_data_0_write => spi_flash_mosi,
        system_spi_0_io_data_0_writeEnable => open,
        system_spi_0_io_data_0_read => '0',
        system_spi_0_io_data_1_write => open,
        system_spi_0_io_data_1_writeEnable => open,
        system_spi_0_io_data_1_read => spi0_miso_lat,
        system_spi_0_io_data_2_write => open,
        system_spi_0_io_data_2_writeEnable => open,
        system_spi_0_io_data_2_read => '0',
        system_spi_0_io_data_3_write => open,
        system_spi_0_io_data_3_writeEnable => open,
        system_spi_0_io_data_3_read => '0',

        system_spi_1_io_sclk_write => spi1_sclk,
        system_spi_1_io_ss => spi1_ss,
        system_spi_1_io_data_0_write => t_sd_di,
        system_spi_1_io_data_0_writeEnable => open,
        system_spi_1_io_data_0_read => '0',
        system_spi_1_io_data_1_write => open,
        system_spi_1_io_data_1_writeEnable => open,
        system_spi_1_io_data_1_read => spi1_miso_lat,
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

    u_bus_monitor : entity work.c1p_bus_monitor
    port map (
        clk         => peri_clk,
        reset       => peri_reset,
        t_a         => t_a,
        t_d         => t_d_in,
        t_phi2      => t_phi2,
        t_rw        => t_rw,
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
