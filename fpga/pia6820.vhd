-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- pia6820: Motorola MC6820 Peripheral Interface Adapter (PIA) in a single
-- clock domain (peri_clk, 50 MHz).
--
-- Implements the full MC6820 register set, interrupt flags/masking, Port A vs.
-- Port B readback semantics, and all CA1/CA2/CB1/CB2 input, handshake, pulse,
-- and manual output modes (docs/osi/MC6820.pdf):
--
--   RS1 RS0  CRx(2)=0   CRx(2)=1
--    0   0   DDRA       Port A (read: pin levels pa_in; write: ORA)
--    0   1   CRA        CRA    (bits 7:6 read-only IRQA1/IRQA2; 5:0 R/W)
--    1   0   DDRB       Port B (read: ORB on outputs, pb_in on inputs; write: ORB)
--    1   1   CRB        CRB    (bits 7:6 read-only IRQB1/IRQB2; 5:0 R/W)
--
-- Bus timing: rdata is driven combinationally from rs (no side effects).
-- wr_stb and rd_stb are single-cycle strobes pulsed at the synchronized falling
-- edge of E (PHI2) to commit writes and apply read side effects (clearing
-- IRQx1/IRQx2 and triggering CA2/CB2 handshake/pulse logic). e_rise and e_fall
-- are single-cycle strobes for the synchronized rising and falling edges of E,
-- used by CA2/CB2 handshake and E-restore pulse modes.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity pia6820 is
    port (
        clk      : in  std_logic;
        reset    : in  std_logic;

        -- Bus interface (single clk domain)
        rs       : in  std_logic_vector(1 downto 0); -- RS1 & RS0 (A1 & A0)
        wdata    : in  std_logic_vector(7 downto 0);
        rdata    : out std_logic_vector(7 downto 0);
        wr_stb   : in  std_logic;
        rd_stb   : in  std_logic;
        e_rise   : in  std_logic;
        e_fall   : in  std_logic;

        -- Interrupt outputs (active low)
        irqa_n   : out std_logic;
        irqb_n   : out std_logic;

        -- Port A (reading Port A returns pa_in directly, per MC6820 datasheet)
        pa_in    : in  std_logic_vector(7 downto 0);
        pa_out   : out std_logic_vector(7 downto 0);
        pa_ddr   : out std_logic_vector(7 downto 0); -- 1 = output, 0 = input

        -- Port B (reading Port B returns ORB on output bits, pb_in on inputs)
        pb_in    : in  std_logic_vector(7 downto 0);
        pb_out   : out std_logic_vector(7 downto 0);
        pb_ddr   : out std_logic_vector(7 downto 0); -- 1 = output, 0 = input

        -- Peripheral control lines CA1/CA2, CB1/CB2
        ca1      : in  std_logic;
        ca2_in   : in  std_logic;
        ca2_out  : out std_logic;
        ca2_oe   : out std_logic;

        cb1      : in  std_logic;
        cb2_in   : in  std_logic;
        cb2_out  : out std_logic;
        cb2_oe   : out std_logic
    );
end entity pia6820;

architecture rtl of pia6820 is
    signal ddra        : std_logic_vector(7 downto 0);
    signal ora         : std_logic_vector(7 downto 0);
    signal cra         : std_logic_vector(5 downto 0);
    signal irqa1       : std_logic;
    signal irqa2       : std_logic;

    signal ddrb        : std_logic_vector(7 downto 0);
    signal orb         : std_logic_vector(7 downto 0);
    signal crb         : std_logic_vector(5 downto 0);
    signal irqb1       : std_logic;
    signal irqb2       : std_logic;

    signal ca1_prev    : std_logic;
    signal ca2_prev    : std_logic;
    signal cb1_prev    : std_logic;
    signal cb2_prev    : std_logic;

    signal ca2_hs      : std_logic;
    signal cb2_hs      : std_logic;
    signal cb2_wr_pend : std_logic;

    signal ca1_active  : std_logic;
    signal ca2_active  : std_logic;
    signal cb1_active  : std_logic;
    signal cb2_active  : std_logic;

    signal pb_read     : std_logic_vector(7 downto 0);
    signal pa_reg_read : std_logic_vector(7 downto 0);
    signal pb_reg_read : std_logic_vector(7 downto 0);
begin
    -- Active transition detectors for CA1/CA2/CB1/CB2:
    -- CRx(1)=0: falling edge on Cx1; CRx(1)=1: rising edge on Cx1.
    -- CRx(5)=0 and CRx(4)=0: falling edge on Cx2; CRx(4)=1: rising edge on Cx2.
    ca1_active <= (ca1 and not ca1_prev) when cra(1) = '1' else
                  (not ca1 and ca1_prev);
    ca2_active <= '0' when cra(5) = '1' else
                  (ca2_in and not ca2_prev) when cra(4) = '1' else
                  (not ca2_in and ca2_prev);

    cb1_active <= (cb1 and not cb1_prev) when crb(1) = '1' else
                  (not cb1 and cb1_prev);
    cb2_active <= '0' when crb(5) = '1' else
                  (cb2_in and not cb2_prev) when crb(4) = '1' else
                  (not cb2_in and cb2_prev);

    regs : process (clk, reset)
        variable rd_pa : std_logic;
        variable rd_pb : std_logic;
        variable wr_pb : std_logic;
    begin
        if reset = '1' then
            ddra        <= (others => '0');
            ora         <= (others => '0');
            cra         <= (others => '0');
            irqa1       <= '0';
            irqa2       <= '0';

            ddrb        <= (others => '0');
            orb         <= (others => '0');
            crb         <= (others => '0');
            irqb1       <= '0';
            irqb2       <= '0';

            -- Reset previous samples to '0': after reset CRx(1)=0 and CRx(4)=0
            -- (falling-edge sensitive), so neither idle-'0' nor idle-'1' inputs
            -- cause a false interrupt right after reset deasserts.
            ca1_prev    <= '0';
            ca2_prev    <= '0';
            cb1_prev    <= '0';
            cb2_prev    <= '0';

            ca2_hs      <= '1';
            cb2_hs      <= '1';
            cb2_wr_pend <= '0';
        elsif rising_edge(clk) then
            ca1_prev <= ca1;
            ca2_prev <= ca2_in;
            cb1_prev <= cb1;
            cb2_prev <= cb2_in;

            rd_pa := '0';
            rd_pb := '0';
            wr_pb := '0';

            if rd_stb = '1' then
                if rs = "00" and cra(2) = '1' then
                    rd_pa := '1';
                elsif rs = "10" and crb(2) = '1' then
                    rd_pb := '1';
                end if;
            end if;

            -- Register writes
            if wr_stb = '1' then
                case rs is
                    when "00" =>
                        if cra(2) = '0' then
                            ddra <= wdata;
                        else
                            ora <= wdata;
                        end if;
                    when "01" =>
                        cra <= wdata(5 downto 0);
                        if wdata(5) = '1' then
                            irqa2 <= '0';
                        end if;
                        if wdata(5 downto 4) /= "10" then
                            ca2_hs <= '1';
                        end if;
                    when "10" =>
                        if crb(2) = '0' then
                            ddrb <= wdata;
                        else
                            orb   <= wdata;
                            wr_pb := '1';
                        end if;
                    when others => -- "11"
                        crb <= wdata(5 downto 0);
                        if wdata(5) = '1' then
                            irqb2 <= '0';
                        end if;
                        if wdata(5 downto 4) /= "10" then
                            cb2_hs      <= '1';
                            cb2_wr_pend <= '0';
                        end if;
                end case;
            end if;

            -- Interrupt flags (side A): set on active edge, cleared on Port A read.
            if ca1_active = '1' then
                irqa1 <= '1';
            elsif rd_pa = '1' then
                irqa1 <= '0';
            end if;

            if cra(5) = '0' and not (wr_stb = '1' and rs = "01" and wdata(5) = '1') then
                if ca2_active = '1' then
                    irqa2 <= '1';
                elsif rd_pa = '1' then
                    irqa2 <= '0';
                end if;
            end if;

            -- Interrupt flags (side B): set on active edge, cleared on Port B read.
            if cb1_active = '1' then
                irqb1 <= '1';
            elsif rd_pb = '1' then
                irqb1 <= '0';
            end if;

            if crb(5) = '0' and not (wr_stb = '1' and rs = "11" and wdata(5) = '1') then
                if cb2_active = '1' then
                    irqb2 <= '1';
                elsif rd_pb = '1' then
                    irqb2 <= '0';
                end if;
            end if;

            -- CA2 handshake (100) and E-restore pulse (101) modes:
            -- Goes low on Port A read (negative edge of E).
            --   100: restored high by active CA1 transition.
            --   101: restored high by the next negative edge of E.
            if cra(5 downto 3) = "100" then
                if rd_pa = '1' then
                    ca2_hs <= '0';
                elsif ca1_active = '1' then
                    ca2_hs <= '1';
                end if;
            elsif cra(5 downto 3) = "101" then
                if rd_pa = '1' then
                    ca2_hs <= '0';
                elsif e_fall = '1' then
                    ca2_hs <= '1';
                end if;
            end if;

            -- CB2 handshake (100) and E-restore pulse (101) modes:
            -- Goes low on the first positive edge of E after a Port B write.
            --   100: restored high by active CB1 transition.
            --   101: restored high by the next positive edge of E.
            if crb(5 downto 3) = "100" then
                if wr_pb = '1' then
                    cb2_wr_pend <= '1';
                elsif e_rise = '1' and cb2_wr_pend = '1' then
                    cb2_hs      <= '0';
                    cb2_wr_pend <= '0';
                end if;
                if cb1_active = '1' then
                    cb2_hs <= '1';
                end if;
            elsif crb(5 downto 3) = "101" then
                if wr_pb = '1' then
                    cb2_wr_pend <= '1';
                elsif e_rise = '1' then
                    if cb2_wr_pend = '1' then
                        cb2_hs      <= '0';
                        cb2_wr_pend <= '0';
                    else
                        cb2_hs <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process regs;

    -- Port B readback: output register for output bits, pin level for input bits.
    pb_read     <= (orb and ddrb) or (pb_in and not ddrb);
    pa_reg_read <= pa_in   when cra(2) = '1' else ddra;
    pb_reg_read <= pb_read when crb(2) = '1' else ddrb;

    -- Combinational read mux (no side effects)
    with rs select rdata <=
        pa_reg_read                          when "00",
        irqa1 & (irqa2 and not cra(5)) & cra when "01",
        pb_reg_read                          when "10",
        irqb1 & (irqb2 and not crb(5)) & crb when others;

    -- Port outputs and directions
    pa_out <= ora;
    pa_ddr <= ddra;
    pb_out <= orb;
    pb_ddr <= ddrb;

    -- CA2 / CB2 output mux
    ca2_oe <= cra(5);
    with cra(5 downto 3) select ca2_out <=
        ca2_hs when "100" | "101",
        '0'    when "110",
        '1'    when others;

    cb2_oe <= crb(5);
    with crb(5 downto 3) select cb2_out <=
        cb2_hs when "100" | "101",
        '0'    when "110",
        '1'    when others;

    -- Active-low interrupt requests
    irqa_n <= not ((irqa1 and cra(0)) or (irqa2 and (not cra(5)) and cra(3)));
    irqb_n <= not ((irqb1 and crb(0)) or (irqb2 and (not crb(5)) and crb(3)));
end architecture rtl;
