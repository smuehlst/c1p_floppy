-- SPDX-FileCopyrightText: 2026 Stephan Mühlstrasser
-- SPDX-License-Identifier: MIT

--------------------------------------------------------------------------------
-- c1p_mailbox: Asynchronous command/data mailbox between the Challenger 1P
-- 6502 bus ($C100-$C1FF) and Sapphire RISC-V APB3 (offsets 0x200..0x20C and
-- 0x400..0x7FC inside c1p_floppy_apb).
--
-- Runs entirely in peri_clk (50 MHz). Uses 1 RAM5K simple dual-port BRAM
-- block (256 x 8) for the shared $C110-$C1FF (240-byte) data window.
--
-- C1P 6502 register map ($C100-$C1FF):
--   $C100  STATUS (R): [7] BUSY, [6] ERR, [5] UNLOCKED, [4:0] 0
--          UNLOCK (W): $A5 then $5A unlocks; any other write returns to LOCKED
--   $C101  CMD      (R/W; write when UNLOCKED & !BUSY latches CMD and sets BUSY)
--   $C102  ARG0     (R/W; write gated by UNLOCKED & !BUSY)
--   $C103  ARG1     (R/W; write gated by UNLOCKED & !BUSY)
--   $C104  ARG2     (R/W; write gated by UNLOCKED & !BUSY)
--   $C105  RES_LEN  (RO; 0..240)
--   $C106  RES_CODE (RO; 0 = OK, non-zero = error code)
--   $C107  ARG3     (R/W; write gated by UNLOCKED & !BUSY)
--   $C10E  MAGIC    (RO; $43 = 'C')
--   $C10F  VERSION  (RO; $01)
--   $C110-$C1FF BUF (R/W; 240-byte window in BRAM; writes gated by UNLOCKED & !BUSY)
--
-- APB3 register map (inside c1p_floppy_apb):
--   0x200  MBOX_CTRL   R/W  [0] EN (gates $C1xx & $C8xx on C1P bus, reset 0)
--                      WO   [1] FORCE_LOCK (pulse: resets unlock FSM to LOCKED)
--   0x204  MBOX_STATUS RO   [0] BUSY, [1] ERR, [2] UNLOCKED,
--                           [15:8] CMD, [23:16] ARG0, [31:24] ARG1
--   0x208  MBOX_ARGS   RO   [7:0] ARG2, [15:8] ARG3
--   0x20C  MBOX_RESP   R/W  [7:0] RES_LEN, [15:8] RES_CODE, [16] ERR
--                           (writing publishes response and clears BUSY)
--   0x400..0x7FC MBOX_BUF[0..255] R/W (byte i at 0x400 + 4*i in [7:0], 0 WS)
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity c1p_mailbox is
    port (
        clk          : in  std_logic;
        reset        : in  std_logic;

        -- Enable output to c1p_bus_if (gates $C100-$C1FF and $C800-$C87F)
        mbox_en      : out std_logic;

        -- C1P 6502 bus interface (peri_clk domain, from c1p_bus_if)
        c1p_raddr    : in  std_logic_vector(7 downto 0);  -- bus_s2.a(7 downto 0)
        c1p_waddr    : in  std_logic_vector(7 downto 0);  -- bus_s4.a(7 downto 0)
        c1p_wdata    : in  std_logic_vector(7 downto 0);
        c1p_rdata    : out std_logic_vector(7 downto 0);
        c1p_wr_stb   : in  std_logic;

        -- APB3 interface (gated by parent's reg_sel / buf_sel)
        apb_paddr    : in  std_logic_vector(11 downto 0);
        apb_psel     : in  std_logic;
        apb_penable  : in  std_logic;
        apb_pwrite   : in  std_logic;
        apb_pwdata   : in  std_logic_vector(31 downto 0);
        apb_reg_sel  : in  std_logic;  -- 0x200..0x21F
        apb_buf_sel  : in  std_logic;  -- 0x400..0x7FF
        apb_prdata   : out std_logic_vector(31 downto 0)
    );
end entity c1p_mailbox;

architecture rtl of c1p_mailbox is
    type unlock_state_t is (ST_LOCKED, ST_ARMED, ST_UNLOCKED);
    type ram_t is array (0 to 255) of std_logic_vector(7 downto 0);

    constant UNLOCK_KEY1 : std_logic_vector(7 downto 0) := x"A5";
    constant UNLOCK_KEY2 : std_logic_vector(7 downto 0) := x"5A";
    constant MAGIC_BYTE  : std_logic_vector(7 downto 0) := x"43"; -- 'C'
    constant PROTO_VER   : std_logic_vector(7 downto 0) := x"01";

    -- 256 x 8 simple dual-port BRAM (no reset, infers 1 RAM5K block on T20)
    signal ram               : ram_t;
    signal ram_we            : std_logic;
    signal ram_waddr         : std_logic_vector(7 downto 0);
    signal ram_wdata         : std_logic_vector(7 downto 0);
    signal ram_raddr         : std_logic_vector(7 downto 0);
    signal ram_rdata         : std_logic_vector(7 downto 0);

    -- Arbitration state
    signal apb_reg_wr        : std_logic;
    signal apb_buf_wr        : std_logic;
    signal apb_buf_rd_setup  : std_logic;
    signal c1p_buf_wr        : std_logic;
    signal rd_owner_apb      : std_logic;
    signal c1p_buf_rdata_r   : std_logic_vector(7 downto 0);
    signal c1p_wr_pend       : std_logic;
    signal c1p_wr_pend_addr  : std_logic_vector(7 downto 0);
    signal c1p_wr_pend_data  : std_logic_vector(7 downto 0);

    -- Control & protocol registers
    signal en_r              : std_logic;
    signal unlock_st         : unlock_state_t;
    signal unlocked          : std_logic;
    signal busy_r            : std_logic;
    signal err_r             : std_logic;
    signal cmd_r             : std_logic_vector(7 downto 0);
    signal arg0_r            : std_logic_vector(7 downto 0);
    signal arg1_r            : std_logic_vector(7 downto 0);
    signal arg2_r            : std_logic_vector(7 downto 0);
    signal arg3_r            : std_logic_vector(7 downto 0);
    signal res_len_r         : std_logic_vector(7 downto 0);
    signal res_code_r        : std_logic_vector(7 downto 0);

    -- Readback muxes
    signal c1p_reg_rdata     : std_logic_vector(7 downto 0);
    signal apb_reg_rdata     : std_logic_vector(31 downto 0);
begin
    unlocked <= '1' when unlock_st = ST_UNLOCKED else '0';

    apb_reg_wr       <= apb_psel and apb_penable and apb_pwrite and apb_reg_sel;
    apb_buf_wr       <= apb_psel and apb_penable and apb_pwrite and apb_buf_sel;
    apb_buf_rd_setup <= '1' when (apb_psel = '1' and apb_penable = '0'
                                  and apb_pwrite = '0' and apb_buf_sel = '1') else '0';

    c1p_buf_wr <= '1' when (c1p_wr_stb = '1' and unlocked = '1' and busy_r = '0'
                            and unsigned(c1p_waddr) >= 16) else '0';

    -- BRAM read port arbitration: APB setup cycle gets priority (0 wait states);
    -- all other cycles refresh c1p_buf_rdata_r from c1p_raddr.
    ram_raddr <= apb_paddr(9 downto 2) when apb_buf_rd_setup = '1' else c1p_raddr;

    -- BRAM write port arbitration: APB write gets priority; simultaneous C1P
    -- write is latched in c1p_wr_pend and committed on the next free cycle.
    ram_we    <= apb_buf_wr or c1p_wr_pend or c1p_buf_wr;
    ram_waddr <= apb_paddr(9 downto 2) when apb_buf_wr = '1' else
                 c1p_wr_pend_addr      when c1p_wr_pend = '1' else
                 c1p_waddr;
    ram_wdata <= apb_pwdata(7 downto 0) when apb_buf_wr = '1' else
                 c1p_wr_pend_data       when c1p_wr_pend = '1' else
                 c1p_wdata;

    bram_proc : process (clk)
    begin
        if rising_edge(clk) then
            if ram_we = '1' then
                ram(to_integer(unsigned(ram_waddr))) <= ram_wdata;
            end if;
            ram_rdata <= ram(to_integer(unsigned(ram_raddr)));
        end if;
    end process bram_proc;

    regs : process (clk, reset)
    begin
        if reset = '1' then
            en_r             <= '0';
            unlock_st        <= ST_LOCKED;
            busy_r           <= '0';
            err_r            <= '0';
            cmd_r            <= (others => '0');
            arg0_r           <= (others => '0');
            arg1_r           <= (others => '0');
            arg2_r           <= (others => '0');
            arg3_r           <= (others => '0');
            res_len_r        <= (others => '0');
            res_code_r       <= (others => '0');
            rd_owner_apb     <= '0';
            c1p_buf_rdata_r  <= (others => '0');
            c1p_wr_pend      <= '0';
            c1p_wr_pend_addr <= (others => '0');
            c1p_wr_pend_data <= (others => '0');
        elsif rising_edge(clk) then
            -- Capture C1P BRAM read data whenever previous cycle was not an APB read
            rd_owner_apb <= apb_buf_rd_setup;
            if rd_owner_apb = '0' then
                c1p_buf_rdata_r <= ram_rdata;
            end if;

            -- Pending C1P buffer write latch when APB write used the write port
            if apb_buf_wr = '1' then
                if c1p_buf_wr = '1' then
                    c1p_wr_pend      <= '1';
                    c1p_wr_pend_addr <= c1p_waddr;
                    c1p_wr_pend_data <= c1p_wdata;
                end if;
            elsif c1p_wr_pend = '1' then
                if c1p_buf_wr = '1' then
                    c1p_wr_pend      <= '1';
                    c1p_wr_pend_addr <= c1p_waddr;
                    c1p_wr_pend_data <= c1p_wdata;
                else
                    c1p_wr_pend <= '0';
                end if;
            end if;

            -- C1P 6502 writes ($C100-$C107)
            if c1p_wr_stb = '1' then
                if c1p_waddr = x"00" then
                    if c1p_wdata = UNLOCK_KEY1 then
                        unlock_st <= ST_ARMED;
                    elsif c1p_wdata = UNLOCK_KEY2 and unlock_st = ST_ARMED then
                        unlock_st <= ST_UNLOCKED;
                    else
                        unlock_st <= ST_LOCKED;
                    end if;
                elsif unlocked = '1' and busy_r = '0' then
                    case c1p_waddr is
                        when x"01" =>
                            cmd_r  <= c1p_wdata;
                            busy_r <= '1';
                        when x"02" =>
                            arg0_r <= c1p_wdata;
                        when x"03" =>
                            arg1_r <= c1p_wdata;
                        when x"04" =>
                            arg2_r <= c1p_wdata;
                        when x"07" =>
                            arg3_r <= c1p_wdata;
                        when others =>
                            null;
                    end case;
                end if;
            end if;

            -- APB3 register writes (take priority over C1P on simultaneous access)
            if apb_reg_wr = '1' then
                case apb_paddr(4 downto 2) is
                    when "000" => -- 0x200 MBOX_CTRL
                        en_r <= apb_pwdata(0);
                        if apb_pwdata(1) = '1' then
                            unlock_st <= ST_LOCKED;
                        end if;

                    when "011" => -- 0x20C MBOX_RESP (atomically clears BUSY)
                        res_len_r  <= apb_pwdata(7 downto 0);
                        res_code_r <= apb_pwdata(15 downto 8);
                        err_r      <= apb_pwdata(16);
                        busy_r     <= '0';

                    when others =>
                        null;
                end case;
            end if;
        end if;
    end process regs;

    -- C1P 6502 readback ($C100-$C10F registers, $C110-$C1FF BRAM window)
    with c1p_waddr(3 downto 0) select c1p_reg_rdata <=
        (busy_r & err_r & unlocked & "00000") when x"0",
        cmd_r                                 when x"1",
        arg0_r                                when x"2",
        arg1_r                                when x"3",
        arg2_r                                when x"4",
        res_len_r                             when x"5",
        res_code_r                            when x"6",
        arg3_r                                when x"7",
        MAGIC_BYTE                            when x"E",
        PROTO_VER                             when x"F",
        (others => '0')                       when others;

    c1p_rdata <= c1p_reg_rdata when c1p_waddr(7 downto 4) = x"0" else
                 c1p_buf_rdata_r;

    -- APB3 readback
    with apb_paddr(4 downto 2) select apb_reg_rdata <=
        ((31 downto 1 => '0') & en_r)                                       when "000",
        (arg1_r & arg0_r & cmd_r & "00000" & unlocked & err_r & busy_r)     when "001",
        ((31 downto 16 => '0') & arg3_r & arg2_r)                           when "010",
        ((31 downto 17 => '0') & err_r & res_code_r & res_len_r)            when "011",
        (others => '0')                                                     when others;

    apb_prdata <= ((31 downto 8 => '0') & ram_rdata) when apb_buf_sel = '1' else
                  apb_reg_rdata                      when apb_reg_sel = '1' else
                  (others => '0');

    mbox_en <= en_r;
end architecture rtl;
