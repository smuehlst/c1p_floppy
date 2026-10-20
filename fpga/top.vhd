--------------------------------------------------------------------------------
-- c1p_floppy: top level for the T20Q100F3 on the c1p_floppy board.
--
-- Minimal design: the Sapphire SoC runs from PLL_BR0 (12 MHz T_CLK12M ->
-- 20 MHz system, 50 MHz peripheral clock) and sees the C1P bus (J1) through
-- c1p_bus_monitor on APB slave 0. The board never drives the C1P bus yet.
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

        -- user LEDs D5/D6 (high = on) and button SW2 (low = pressed)
        t_user_led_1         : out std_logic;
        t_user_led_2         : out std_logic;
        btn_usr1_n           : in  std_logic
    );
end entity c1p_floppy;

architecture top of c1p_floppy is

    -- From ip/sapphire/sapphire_tmpl.vhd (SOFT_TAP = 1)
    component sapphire is
    port (
        io_systemClk : in std_logic;
        io_peripheralClk : in std_logic;
        io_peripheralReset : out std_logic;
        io_ddrA_w_payload_strb : out std_logic_vector(15 downto 0);
        io_ddrA_w_payload_data : out std_logic_vector(127 downto 0);
        io_jtag_tms : in std_logic;
        io_jtag_tdi : in std_logic;
        io_jtag_tdo : out std_logic;
        io_jtag_tck : in std_logic;
        io_ddrA_w_payload_id : out std_logic_vector(7 downto 0);
        io_ddrA_r_payload_last : in std_logic;
        io_ddrA_r_payload_resp : in std_logic_vector(1 downto 0);
        io_ddrA_r_payload_id : in std_logic_vector(7 downto 0);
        io_ddrA_r_payload_data : in std_logic_vector(127 downto 0);
        io_ddrA_r_ready : out std_logic;
        io_ddrA_r_valid : in std_logic;
        io_ddrA_b_payload_resp : in std_logic_vector(1 downto 0);
        io_ddrA_b_payload_id : in std_logic_vector(7 downto 0);
        io_ddrA_b_ready : out std_logic;
        io_ddrA_b_valid : in std_logic;
        io_ddrA_w_payload_last : out std_logic;
        io_ddrA_w_ready : in std_logic;
        io_ddrA_w_valid : out std_logic;
        io_ddrA_arw_payload_write : out std_logic;
        io_ddrA_arw_payload_prot : out std_logic_vector(2 downto 0);
        io_ddrA_arw_payload_qos : out std_logic_vector(3 downto 0);
        io_ddrA_arw_payload_cache : out std_logic_vector(3 downto 0);
        io_ddrA_arw_payload_lock : out std_logic;
        io_ddrA_arw_payload_burst : out std_logic_vector(1 downto 0);
        io_ddrA_arw_payload_size : out std_logic_vector(2 downto 0);
        io_ddrA_arw_payload_len : out std_logic_vector(7 downto 0);
        io_ddrA_arw_payload_region : out std_logic_vector(3 downto 0);
        io_ddrA_arw_payload_id : out std_logic_vector(7 downto 0);
        io_ddrA_arw_payload_addr : out std_logic_vector(31 downto 0);
        io_ddrA_arw_ready : in std_logic;
        io_ddrA_arw_valid : out std_logic;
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
        io_apbSlave_0_PADDR : out std_logic_vector(11 downto 0);
        io_apbSlave_0_PENABLE : out std_logic;
        io_apbSlave_0_PRDATA : in std_logic_vector(31 downto 0);
        io_apbSlave_0_PREADY : in std_logic;
        io_apbSlave_0_PSEL : out std_logic;
        io_apbSlave_0_PSLVERROR : in std_logic;
        io_apbSlave_0_PWDATA : out std_logic_vector(31 downto 0);
        io_apbSlave_0_PWRITE : out std_logic;
        io_asyncReset : in std_logic;
        io_memoryClk : in std_logic;
        io_systemReset : out std_logic;
        system_uart_0_io_txd : out std_logic;
        io_memoryReset : out std_logic;
        system_uart_0_io_rxd : in std_logic;
        system_gpio_0_io_writeEnable : out std_logic_vector(3 downto 0);
        io_ddrMasters_0_reset : out std_logic;
        io_ddrMasters_0_clk : in std_logic;
        io_ddrMasters_0_r_payload_last : out std_logic;
        io_ddrMasters_0_r_payload_resp : out std_logic_vector(1 downto 0);
        io_ddrMasters_0_r_payload_id : out std_logic_vector(3 downto 0);
        io_ddrMasters_0_r_payload_data : out std_logic_vector(31 downto 0);
        io_ddrMasters_0_r_ready : in std_logic;
        io_ddrMasters_0_r_valid : out std_logic;
        io_ddrMasters_0_ar_payload_prot : in std_logic_vector(2 downto 0);
        io_ddrMasters_0_ar_payload_qos : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_ar_payload_cache : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_ar_payload_lock : in std_logic;
        io_ddrMasters_0_ar_payload_burst : in std_logic_vector(1 downto 0);
        io_ddrMasters_0_ar_payload_size : in std_logic_vector(2 downto 0);
        io_ddrMasters_0_ar_payload_len : in std_logic_vector(7 downto 0);
        io_ddrMasters_0_ar_payload_region : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_ar_payload_id : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_ar_payload_addr : in std_logic_vector(31 downto 0);
        io_ddrMasters_0_ar_ready : out std_logic;
        io_ddrMasters_0_ar_valid : in std_logic;
        io_ddrMasters_0_b_payload_resp : out std_logic_vector(1 downto 0);
        io_ddrMasters_0_b_payload_id : out std_logic_vector(3 downto 0);
        io_ddrMasters_0_b_ready : in std_logic;
        io_ddrMasters_0_b_valid : out std_logic;
        io_ddrMasters_0_w_payload_last : in std_logic;
        io_ddrMasters_0_w_payload_strb : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_w_payload_data : in std_logic_vector(31 downto 0);
        io_ddrMasters_0_w_ready : out std_logic;
        io_ddrMasters_0_w_valid : in std_logic;
        io_ddrMasters_0_aw_payload_prot : in std_logic_vector(2 downto 0);
        io_ddrMasters_0_aw_payload_qos : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_aw_payload_cache : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_aw_payload_lock : in std_logic;
        io_ddrMasters_0_aw_payload_burst : in std_logic_vector(1 downto 0);
        io_ddrMasters_0_aw_payload_size : in std_logic_vector(2 downto 0);
        io_ddrMasters_0_aw_payload_len : in std_logic_vector(7 downto 0);
        io_ddrMasters_0_aw_payload_region : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_aw_payload_id : in std_logic_vector(3 downto 0);
        io_ddrMasters_0_aw_payload_addr : in std_logic_vector(31 downto 0);
        io_ddrMasters_0_aw_ready : out std_logic;
        io_ddrMasters_0_aw_valid : in std_logic;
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
    signal spi_ss          : std_logic_vector(0 to 0);

begin

    pll_rstn    <= '1';
    async_reset <= not pll_locked;

    -- C1P bus: never drive it yet. T_DD low keeps Q1 off (C1P_DD_N released) and
    -- U11 pointing C1P -> FPGA, so T_OE_N low only lets the data bus in.
    -- Later: t_dd <= t_phi2 and t_rw and board_selected (see TODO.md, L6).
    t_dd    <= '0';
    t_oe_n  <= '0';
    t_irq   <= '0';
    t_nmi   <= '0';
    t_d_out <= (others => '0');
    t_d_oe  <= (others => '0');

    -- SPI0 on the microSD card in SPI mode: CMD = MOSI, DAT0 = MISO, DAT3 = CS.
    t_sd_cs <= spi_ss(0);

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

        system_spi_0_io_sclk_write => t_sd_sclk,
        system_spi_0_io_ss => spi_ss,
        system_spi_0_io_data_0_write => t_sd_di,
        system_spi_0_io_data_0_writeEnable => open,
        system_spi_0_io_data_0_read => '0',
        system_spi_0_io_data_1_write => open,
        system_spi_0_io_data_1_writeEnable => open,
        system_spi_0_io_data_1_read => t_sd_d0,
        system_spi_0_io_data_2_write => open,
        system_spi_0_io_data_2_writeEnable => open,
        system_spi_0_io_data_2_read => '0',
        system_spi_0_io_data_3_write => open,
        system_spi_0_io_data_3_writeEnable => open,
        system_spi_0_io_data_3_read => '0',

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
        io_apbSlave_0_PSLVERROR => apb_pslverr,

        -- External memory (DDR) and AXI ports: the T20 has neither, so tie them off.
        io_memoryClk => sys_clk,
        io_memoryReset => open,
        io_ddrA_arw_valid => open,
        io_ddrA_arw_ready => '0',
        io_ddrA_arw_payload_addr => open,
        io_ddrA_arw_payload_id => open,
        io_ddrA_arw_payload_region => open,
        io_ddrA_arw_payload_len => open,
        io_ddrA_arw_payload_size => open,
        io_ddrA_arw_payload_burst => open,
        io_ddrA_arw_payload_lock => open,
        io_ddrA_arw_payload_cache => open,
        io_ddrA_arw_payload_qos => open,
        io_ddrA_arw_payload_prot => open,
        io_ddrA_arw_payload_write => open,
        io_ddrA_w_valid => open,
        io_ddrA_w_ready => '0',
        io_ddrA_w_payload_data => open,
        io_ddrA_w_payload_strb => open,
        io_ddrA_w_payload_last => open,
        io_ddrA_w_payload_id => open,
        io_ddrA_b_valid => '0',
        io_ddrA_b_ready => open,
        io_ddrA_b_payload_id => (others => '0'),
        io_ddrA_b_payload_resp => (others => '0'),
        io_ddrA_r_valid => '0',
        io_ddrA_r_ready => open,
        io_ddrA_r_payload_data => (others => '0'),
        io_ddrA_r_payload_id => (others => '0'),
        io_ddrA_r_payload_resp => (others => '0'),
        io_ddrA_r_payload_last => '0',

        io_ddrMasters_0_clk => sys_clk,
        io_ddrMasters_0_reset => open,
        io_ddrMasters_0_aw_valid => '0',
        io_ddrMasters_0_aw_ready => open,
        io_ddrMasters_0_aw_payload_addr => (others => '0'),
        io_ddrMasters_0_aw_payload_id => (others => '0'),
        io_ddrMasters_0_aw_payload_region => (others => '0'),
        io_ddrMasters_0_aw_payload_len => (others => '0'),
        io_ddrMasters_0_aw_payload_size => (others => '0'),
        io_ddrMasters_0_aw_payload_burst => (others => '0'),
        io_ddrMasters_0_aw_payload_lock => '0',
        io_ddrMasters_0_aw_payload_cache => (others => '0'),
        io_ddrMasters_0_aw_payload_qos => (others => '0'),
        io_ddrMasters_0_aw_payload_prot => (others => '0'),
        io_ddrMasters_0_w_valid => '0',
        io_ddrMasters_0_w_ready => open,
        io_ddrMasters_0_w_payload_data => (others => '0'),
        io_ddrMasters_0_w_payload_strb => (others => '0'),
        io_ddrMasters_0_w_payload_last => '0',
        io_ddrMasters_0_b_valid => open,
        io_ddrMasters_0_b_ready => '0',
        io_ddrMasters_0_b_payload_id => open,
        io_ddrMasters_0_b_payload_resp => open,
        io_ddrMasters_0_ar_valid => '0',
        io_ddrMasters_0_ar_ready => open,
        io_ddrMasters_0_ar_payload_addr => (others => '0'),
        io_ddrMasters_0_ar_payload_id => (others => '0'),
        io_ddrMasters_0_ar_payload_region => (others => '0'),
        io_ddrMasters_0_ar_payload_len => (others => '0'),
        io_ddrMasters_0_ar_payload_size => (others => '0'),
        io_ddrMasters_0_ar_payload_burst => (others => '0'),
        io_ddrMasters_0_ar_payload_lock => '0',
        io_ddrMasters_0_ar_payload_cache => (others => '0'),
        io_ddrMasters_0_ar_payload_qos => (others => '0'),
        io_ddrMasters_0_ar_payload_prot => (others => '0'),
        io_ddrMasters_0_r_valid => open,
        io_ddrMasters_0_r_ready => '0',
        io_ddrMasters_0_r_payload_data => open,
        io_ddrMasters_0_r_payload_id => open,
        io_ddrMasters_0_r_payload_resp => open,
        io_ddrMasters_0_r_payload_last => open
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
