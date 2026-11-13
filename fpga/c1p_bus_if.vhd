--------------------------------------------------------------------------------
-- c1p_bus_if: the board's slave interface on the C1P bus (J1).
--
-- Serves the 32 KB RAM extension at $2000-$9FFF (c1p_addr_decode, c1p_ram).
-- The PIA/ACIA selects are decoded but not connected yet, so reads there do not
-- assert T_DD.
--
-- Safe state (TODO.md, L6): T_OE_N high (U11 off), T_DD low and T_D released
-- until PHI2 has been seen toggling (ACTIVE_EDGES synchronized falling edges);
-- back to that state when no falling edge arrives for IDLE_CLKS clocks.
-- bus_active only changes right after a falling PHI2 edge (or on the timeout),
-- so it never rises inside a phi2-high phase.
--
-- Read: T_DD = bus_active and PHI2 and RW and board_read_sel(A), from the pins
-- without a clock, the 610's equation. A and RW are stable while PHI2 is high,
-- so it does not glitch. T_D is driven on the same net, i.e. exactly while U11
-- points FPGA -> C1P. The RAM is read every clock at the synchronized address,
-- about 3 clocks after the address pins change; the 6502 sets the address
-- during phi1, well before PHI2 rises.
--
-- Write: at the synchronized falling PHI2 edge, stage 4 holds A, D and RW
-- sampled 20-40 ns before PHI2 fell, well inside the 6502's write-data window
-- (as c1p_bus_monitor latches LAST).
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
        clk        : in  std_logic;
        reset      : in  std_logic;

        -- C1P bus, FPGA side of U6/U11
        t_a        : in  std_logic_vector(15 downto 0);
        t_d_in     : in  std_logic_vector(7 downto 0);
        t_d_out    : out std_logic_vector(7 downto 0);
        t_d_oe     : out std_logic_vector(7 downto 0);
        t_phi2     : in  std_logic;
        t_rw       : in  std_logic;
        t_dd       : out std_logic;
        t_oe_n     : out std_logic;

        bus_active : out std_logic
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

    signal phi2_fall  : std_logic;
    signal active     : std_logic;
    signal edge_count : natural range 0 to ACTIVE_EDGES - 1;
    signal idle_count : natural range 0 to IDLE_CLKS - 1;

    -- read: decode of the pins, combinational with PHI2 for T_DD;
    -- write: decode of stage 4, the same sample as the written address and data
    signal rd_sel_ram : std_logic;
    signal wr_sel_ram : std_logic;

    signal board_read_sel : std_logic;
    signal dd             : std_logic;
    signal ram_we         : std_logic;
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

    phi2_fall <= (not bus_s2.phi2) and bus_s3.phi2;

    activity : process (clk, reset)
    begin
        if reset = '1' then
            active     <= '0';
            edge_count <= 0;
            idle_count <= 0;
        elsif rising_edge(clk) then
            if phi2_fall = '1' then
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

    u_rd_decode : entity work.c1p_addr_decode
    port map (
        a         => t_a,
        sel_ram   => rd_sel_ram,
        sel_pia   => open,
        sel_acia  => open,
        sel_timer => open
    );

    u_wr_decode : entity work.c1p_addr_decode
    port map (
        a         => bus_s4.a,
        sel_ram   => wr_sel_ram,
        sel_pia   => open,
        sel_acia  => open,
        sel_timer => open
    );

    -- Everything this board answers on a read; PIA and ACIA join here later.
    board_read_sel <= rd_sel_ram;

    dd     <= active and t_phi2 and t_rw and board_read_sel;
    t_dd   <= dd;
    t_d_oe <= (others => dd);
    t_oe_n <= not active;

    ram_we <= phi2_fall and active and (not bus_s4.rw) and wr_sel_ram;

    u_ram : entity work.c1p_ram
    port map (
        clk   => clk,
        we    => ram_we,
        waddr => bus_s4.a(14 downto 0),
        wdata => bus_s4.d,
        raddr => bus_s2.a(14 downto 0),
        rdata => t_d_out
    );

    bus_active <= active;
end architecture rtl;
