-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- acia6850: Motorola MC6850 Asynchronous Communications Interface Adapter
-- (ACIA) in a single clock domain (peri_clk, 50 MHz).
--
-- Implements the MC6850 register set, bit-serial RX/TX shift registers with
-- double buffering, all 8 word formats (7/8 data bits, even/odd/no parity,
-- 1/2 stop bits), divide-by-1/16/64 clock modes (with half-bit false start
-- bit rejection in /16 and /64), master reset, break, modem signals
-- (DCD_N, CTS_N, RTS_N), FE/OVRN/PE flags, and IRQ generation
-- (docs/osi/MC6850.pdf):
--
--   RS  Read              Write
--    0  Status register   Control register
--    1  Receive data      Transmit data
--
-- Bus timing: rdata is driven combinationally from rs (no side effects).
-- wr_stb and rd_stb are single-cycle strobes pulsed at the synchronized falling
-- edge of E (PHI2) to commit writes and apply read side effects.
--
-- Serial timing: rx_ce and tx_ce are single-cycle clock-enable pulses in the
-- clk domain representing RxCLK rising edges (sample rxd) and TxCLK falling
-- edges (advance transmitter / update txd).
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity acia6850 is
    port (
        clk      : in  std_logic;
        reset    : in  std_logic;

        -- Bus interface (single clk domain)
        rs       : in  std_logic;                    -- 0 = status/control, 1 = RDR/TDR
        wdata    : in  std_logic_vector(7 downto 0);
        rdata    : out std_logic_vector(7 downto 0);
        wr_stb   : in  std_logic;
        rd_stb   : in  std_logic;

        -- Interrupt output (active low)
        irq_n    : out std_logic;

        -- Serial interface (single-cycle clock-enable ticks in clk domain)
        rx_ce    : in  std_logic;
        rxd      : in  std_logic;
        tx_ce    : in  std_logic;
        txd      : out std_logic;

        -- Modem control (active low)
        dcd_n    : in  std_logic;
        cts_n    : in  std_logic;
        rts_n    : out std_logic
    );
end entity acia6850;

architecture rtl of acia6850 is
    type tx_state_t is (TX_IDLE, TX_START, TX_DATA, TX_PARITY, TX_STOP1, TX_STOP2);
    type rx_state_t is (RX_IDLE, RX_START, RX_DATA, RX_PARITY, RX_STOP);

    -- Control register
    signal cr            : std_logic_vector(7 downto 0);

    -- Decoded control fields
    signal master_reset  : std_logic;
    signal word_8bit     : std_logic;
    signal parity_en     : std_logic;
    signal parity_odd    : std_logic;
    signal two_stop      : std_logic;
    signal div_max       : natural range 0 to 63;
    signal half_div_max  : natural range 0 to 31;

    -- Transmitter state
    signal tx_state      : tx_state_t;
    signal tdr           : std_logic_vector(7 downto 0);
    signal tdr_empty     : std_logic;
    signal tx_shift      : std_logic_vector(7 downto 0);
    signal tx_par_bit    : std_logic;
    signal tx_bit_cnt    : natural range 0 to 7;
    signal tx_div_cnt    : natural range 0 to 63;
    signal tx_out        : std_logic;

    -- Receiver state
    signal rx_state      : rx_state_t;
    signal rdr           : std_logic_vector(7 downto 0);
    signal rdrf          : std_logic;
    signal fe            : std_logic;
    signal pe            : std_logic;
    signal ovrn          : std_logic;
    signal ovrn_pend     : std_logic;
    signal ovrn_data     : std_logic_vector(7 downto 0);
    signal ovrn_fe       : std_logic;
    signal ovrn_pe       : std_logic;
    signal rx_shift      : std_logic_vector(7 downto 0);
    signal rx_parity_acc : std_logic;
    signal rx_pe_cur     : std_logic;
    signal rx_bit_cnt    : natural range 0 to 7;
    signal rx_div_cnt    : natural range 0 to 63;

    -- DCD loss-of-carrier latch and two-step clear (read SR then read RDR)
    signal dcd_prev      : std_logic;
    signal dcd_latched   : std_logic;
    signal dcd_sr_read   : std_logic;

    -- Status register and IRQ
    signal tdre_stat     : std_logic;
    signal dcd_stat      : std_logic;
    signal tx_irq        : std_logic;
    signal rx_irq        : std_logic;
    signal irq           : std_logic;
    signal status        : std_logic_vector(7 downto 0);

    function calc_parity(data      : std_logic_vector(7 downto 0);
                         is_8bit   : std_logic;
                         is_odd    : std_logic) return std_logic is
        variable p : std_logic;
    begin
        p := data(0) xor data(1) xor data(2) xor data(3) xor
             data(4) xor data(5) xor data(6);
        if is_8bit = '1' then
            p := p xor data(7);
        end if;
        return p xor is_odd;
    end function calc_parity;
begin
    -- Decode Control Register fields (MC6850 datasheet Table, p. 8)
    master_reset <= '1' when cr(1 downto 0) = "11" else '0';
    word_8bit    <= cr(4);
    parity_en    <= '0' when cr(4 downto 3) = "10" else '1';
    parity_odd   <= cr(2);
    two_stop     <= '1' when cr(4 downto 2) = "000" or
                             cr(4 downto 2) = "001" or
                             cr(4 downto 2) = "100" else '0';

    with cr(1 downto 0) select div_max <=
        0  when "00",
        15 when "01",
        63 when "10",
        0  when others;

    with cr(1 downto 0) select half_div_max <=
        0  when "00",
        7  when "01",
        31 when "10",
        0  when others;

    main : process (clk, reset)
        variable wr_cr         : std_logic;
        variable wr_tdr        : std_logic;
        variable rd_sr         : std_logic;
        variable rd_rdr        : std_logic;
        variable in_mreset     : std_logic;
        variable last_bit      : natural range 6 to 7;
        variable next_rx_shift : std_logic_vector(7 downto 0);
        variable rx_done       : std_logic;
        variable rx_done_data  : std_logic_vector(7 downto 0);
        variable rx_done_fe    : std_logic;
        variable rx_done_pe    : std_logic;
        variable v_rdr         : std_logic_vector(7 downto 0);
        variable v_rdrf        : std_logic;
        variable v_fe          : std_logic;
        variable v_pe          : std_logic;
        variable v_ovrn        : std_logic;
        variable v_ovrn_pend   : std_logic;
    begin
        if reset = '1' then
            -- Hold ACIA in master reset with RTS_N high until software writes CR
            cr            <= "01000011";

            tx_state      <= TX_IDLE;
            tdr           <= (others => '0');
            tdr_empty     <= '1';
            tx_shift      <= (others => '0');
            tx_par_bit    <= '0';
            tx_bit_cnt    <= 0;
            tx_div_cnt    <= 0;
            tx_out        <= '1';

            rx_state      <= RX_IDLE;
            rdr           <= (others => '0');
            rdrf          <= '0';
            fe            <= '0';
            pe            <= '0';
            ovrn          <= '0';
            ovrn_pend     <= '0';
            ovrn_data     <= (others => '0');
            ovrn_fe       <= '0';
            ovrn_pe       <= '0';
            rx_shift      <= (others => '0');
            rx_parity_acc <= '0';
            rx_pe_cur     <= '0';
            rx_bit_cnt    <= 0;
            rx_div_cnt    <= 0;

            dcd_prev      <= '0';
            dcd_latched   <= '0';
            dcd_sr_read   <= '0';
        elsif rising_edge(clk) then
            wr_cr  := wr_stb and (not rs);
            wr_tdr := wr_stb and rs;
            rd_sr  := rd_stb and (not rs);
            rd_rdr := rd_stb and rs;

            if wr_cr = '1' then
                cr <= wdata;
            end if;

            -- Hold in reset both when already in master reset (so the new CR
            -- fields take effect on the following clock) and immediately when
            -- entering master reset (CDS = "11").
            if master_reset = '1' or (wr_cr = '1' and wdata(1 downto 0) = "11") then
                in_mreset := '1';
            else
                in_mreset := '0';
            end if;

            dcd_prev <= dcd_n;

            if in_mreset = '1' then
                tx_state      <= TX_IDLE;
                tdr_empty     <= '1';
                tx_div_cnt    <= 0;
                tx_bit_cnt    <= 0;
                tx_out        <= '1';

                rx_state      <= RX_IDLE;
                rdrf          <= '0';
                fe            <= '0';
                pe            <= '0';
                ovrn          <= '0';
                ovrn_pend     <= '0';
                rx_div_cnt    <= 0;
                rx_bit_cnt    <= 0;

                dcd_latched   <= '0';
                dcd_sr_read   <= '0';
            else
                if word_8bit = '1' then
                    last_bit := 7;
                else
                    last_bit := 6;
                end if;

                ----------------------------------------------------------------
                -- DCD low-to-high transition latch and SR -> RDR clear sequence
                ----------------------------------------------------------------
                if dcd_n = '1' and dcd_prev = '0' then
                    dcd_latched <= '1';
                    dcd_sr_read <= '0';
                elsif rd_sr = '1' and dcd_latched = '1' then
                    dcd_sr_read <= '1';
                elsif rd_rdr = '1' and dcd_sr_read = '1' then
                    dcd_latched <= '0';
                    dcd_sr_read <= '0';
                end if;

                ----------------------------------------------------------------
                -- Transmitter
                ----------------------------------------------------------------
                if tx_ce = '1' then
                    if tx_state = TX_IDLE then
                        if tdr_empty = '0' then
                            tx_shift   <= tdr;
                            tx_par_bit <= calc_parity(tdr, word_8bit, parity_odd);
                            tdr_empty  <= '1';
                            tx_out     <= '0'; -- start bit
                            tx_div_cnt <= 0;
                            tx_bit_cnt <= 0;
                            tx_state   <= TX_START;
                        else
                            tx_out <= '1';
                        end if;
                    elsif tx_div_cnt < div_max then
                        tx_div_cnt <= tx_div_cnt + 1;
                    else
                        tx_div_cnt <= 0;
                        case tx_state is
                            when TX_START =>
                                tx_out     <= tx_shift(0);
                                tx_shift   <= '0' & tx_shift(7 downto 1);
                                tx_bit_cnt <= 0;
                                tx_state   <= TX_DATA;

                            when TX_DATA =>
                                if tx_bit_cnt < last_bit then
                                    tx_out     <= tx_shift(0);
                                    tx_shift   <= '0' & tx_shift(7 downto 1);
                                    tx_bit_cnt <= tx_bit_cnt + 1;
                                elsif parity_en = '1' then
                                    tx_out   <= tx_par_bit;
                                    tx_state <= TX_PARITY;
                                else
                                    tx_out   <= '1'; -- stop bit 1
                                    tx_state <= TX_STOP1;
                                end if;

                            when TX_PARITY =>
                                tx_out   <= '1'; -- stop bit 1
                                tx_state <= TX_STOP1;

                            when TX_STOP1 =>
                                if two_stop = '1' then
                                    tx_out   <= '1'; -- stop bit 2
                                    tx_state <= TX_STOP2;
                                elsif tdr_empty = '0' then
                                    tx_shift   <= tdr;
                                    tx_par_bit <= calc_parity(tdr, word_8bit, parity_odd);
                                    tdr_empty  <= '1';
                                    tx_out     <= '0'; -- back-to-back start bit
                                    tx_bit_cnt <= 0;
                                    tx_state   <= TX_START;
                                else
                                    tx_out   <= '1';
                                    tx_state <= TX_IDLE;
                                end if;

                            when TX_STOP2 =>
                                if tdr_empty = '0' then
                                    tx_shift   <= tdr;
                                    tx_par_bit <= calc_parity(tdr, word_8bit, parity_odd);
                                    tdr_empty  <= '1';
                                    tx_out     <= '0'; -- back-to-back start bit
                                    tx_bit_cnt <= 0;
                                    tx_state   <= TX_START;
                                else
                                    tx_out   <= '1';
                                    tx_state <= TX_IDLE;
                                end if;

                            when TX_IDLE =>
                                tx_out <= '1';
                        end case;
                    end if;
                end if;

                if wr_tdr = '1' then
                    tdr       <= wdata;
                    tdr_empty <= '0';
                end if;

                ----------------------------------------------------------------
                -- Receiver (inhibited and initialized while DCD_N = '1')
                ----------------------------------------------------------------
                rx_done      := '0';
                rx_done_data := (others => '0');
                rx_done_fe   := '0';
                rx_done_pe   := '0';

                if dcd_n = '1' then
                    rx_state   <= RX_IDLE;
                    rx_div_cnt <= 0;
                    rx_bit_cnt <= 0;
                    rdrf       <= '0';
                    fe         <= '0';
                    pe         <= '0';
                    ovrn       <= '0';
                    ovrn_pend  <= '0';
                else
                    if rx_ce = '1' then
                        case rx_state is
                            when RX_IDLE =>
                                if rxd = '0' then
                                    rx_shift      <= (others => '0');
                                    rx_parity_acc <= '0';
                                    rx_pe_cur     <= '0';
                                    rx_bit_cnt    <= 0;
                                    if cr(1 downto 0) = "00" then
                                        -- /1 mode: start bit sampled now, bit 0 on next rx_ce
                                        rx_div_cnt <= 0;
                                        rx_state   <= RX_DATA;
                                    else
                                        -- /16 or /64: first low sample counted; confirm half-bit
                                        rx_div_cnt <= 1;
                                        rx_state   <= RX_START;
                                    end if;
                                end if;

                            when RX_START =>
                                if rxd = '1' then
                                    -- False start bit rejected
                                    rx_div_cnt <= 0;
                                    rx_state   <= RX_IDLE;
                                elsif rx_div_cnt >= half_div_max then
                                    -- 8th (/16) or 32nd (/64) consecutive low sample = midpoint
                                    rx_div_cnt <= 0;
                                    rx_state   <= RX_DATA;
                                else
                                    rx_div_cnt <= rx_div_cnt + 1;
                                end if;

                            when RX_DATA =>
                                if rx_div_cnt < div_max then
                                    rx_div_cnt <= rx_div_cnt + 1;
                                else
                                    rx_div_cnt    <= 0;
                                    next_rx_shift := rxd & rx_shift(7 downto 1);
                                    rx_shift      <= next_rx_shift;
                                    rx_parity_acc <= rx_parity_acc xor rxd;
                                    if rx_bit_cnt < last_bit then
                                        rx_bit_cnt <= rx_bit_cnt + 1;
                                    elsif parity_en = '1' then
                                        rx_state <= RX_PARITY;
                                    else
                                        rx_state <= RX_STOP;
                                    end if;
                                end if;

                            when RX_PARITY =>
                                if rx_div_cnt < div_max then
                                    rx_div_cnt <= rx_div_cnt + 1;
                                else
                                    rx_div_cnt <= 0;
                                    if rxd /= (rx_parity_acc xor parity_odd) then
                                        rx_pe_cur <= '1';
                                    else
                                        rx_pe_cur <= '0';
                                    end if;
                                    rx_state <= RX_STOP;
                                end if;

                            when RX_STOP =>
                                if rx_div_cnt < div_max then
                                    rx_div_cnt <= rx_div_cnt + 1;
                                else
                                    rx_div_cnt <= 0;
                                    rx_done    := '1';
                                    if word_8bit = '1' then
                                        rx_done_data := rx_shift;
                                    else
                                        -- 7-bit mode: bit 7 stripped to '0'
                                        rx_done_data := '0' & rx_shift(7 downto 1);
                                    end if;
                                    rx_done_fe := not rxd;
                                    if parity_en = '1' then
                                        rx_done_pe := rx_pe_cur;
                                    else
                                        rx_done_pe := '0';
                                    end if;
                                    rx_state <= RX_IDLE;
                                end if;
                        end case;
                    end if;

                    -- RDR read side effects and RDR transfer / deferred OVRN
                    v_rdr       := rdr;
                    v_rdrf      := rdrf;
                    v_fe        := fe;
                    v_pe        := pe;
                    v_ovrn      := ovrn;
                    v_ovrn_pend := ovrn_pend;

                    if rd_rdr = '1' then
                        if v_ovrn_pend = '1' then
                            -- Valid prior byte was just read; expose overrun now
                            v_rdr       := ovrn_data;
                            v_fe        := ovrn_fe;
                            v_pe        := ovrn_pe;
                            v_ovrn      := '1';
                            v_ovrn_pend := '0';
                            v_rdrf      := '1';
                        else
                            v_rdrf := '0';
                            v_ovrn := '0';
                            v_pe   := '0';
                        end if;
                    end if;

                    if rx_done = '1' then
                        if v_rdrf = '0' then
                            v_rdr  := rx_done_data;
                            v_fe   := rx_done_fe;
                            v_pe   := rx_done_pe;
                            v_rdrf := '1';
                        else
                            -- Keep unread byte in RDR; defer OVRN until RDR is read
                            v_ovrn_pend := '1';
                            ovrn_data   <= rx_done_data;
                            ovrn_fe     <= rx_done_fe;
                            ovrn_pe     <= rx_done_pe;
                        end if;
                    end if;

                    rdr       <= v_rdr;
                    rdrf      <= v_rdrf;
                    fe        <= v_fe;
                    pe        <= v_pe;
                    ovrn      <= v_ovrn;
                    ovrn_pend <= v_ovrn_pend;
                end if;
            end if;
        end if;
    end process main;

    -- Status register (MC6850 datasheet Table 1, p. 7-9)
    tdre_stat <= tdr_empty and (not cts_n) and (not master_reset);
    dcd_stat  <= dcd_n or dcd_latched;

    tx_irq <= tdre_stat when (master_reset = '0' and cr(6 downto 5) = "01") else '0';
    rx_irq <= (rdrf or ovrn or dcd_latched) when (master_reset = '0' and cr(7) = '1') else '0';
    irq    <= tx_irq or rx_irq;

    status <= irq & pe & ovrn & fe & cts_n & dcd_stat & tdre_stat & rdrf;

    -- Combinational read mux (no side effects)
    rdata <= rdr when rs = '1' else status;

    -- Outputs
    irq_n <= not irq;
    rts_n <= '1' when cr(6 downto 5) = "10" else '0';
    txd   <= '0' when (master_reset = '0' and cr(6 downto 5) = "11") else tx_out;
end architecture rtl;
