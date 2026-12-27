library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

-- HC-SR04 trigger generator + echo width measurement + distance comparator
-- + confirmation counter. Output vehicle_det = '1' when an object is
-- closer than THRESH_CM for CONFIRM_N consecutive measurements.
entity hc_sr04_ctrl is
    generic (
        CLK_FREQ_HZ    : integer := 100_000_000; -- Basys 3 clock (use 1_000_000 in sim)
        MEAS_PERIOD_MS : integer := 60;          -- time between two triggers
        THRESH_CM      : integer := 10;          -- detection distance
        CONFIRM_N      : integer := 3            -- consecutive "near" results needed
    );
    port (
        clk         : in  std_logic;
        reset         : in  std_logic;             -- synchronous, active high
        echo        : in  std_logic;             -- from HC-SR04 (after 5V->3.3V divider)
        trig        : out std_logic;             -- to HC-SR04
        vehicle_det : out std_logic              -- to FSM
    );
end hc_sr04_ctrl;

architecture rtl of hc_sr04_ctrl is
    constant CYC_PER_US : integer := CLK_FREQ_HZ / 1_000_000;
    constant PERIOD_CYC : integer := MEAS_PERIOD_MS * 1000 * CYC_PER_US;
    constant TRIG_CYC   : integer := 10 * CYC_PER_US;            -- 10 us pulse
    constant THRESH_CYC : integer := THRESH_CM * 58 * CYC_PER_US; -- 58 us per cm
    constant ECHO_MAX   : integer := 40_000 * CYC_PER_US;        -- 40 ms saturation

    signal period_cnt : integer range 0 to PERIOD_CYC - 1 := 0;
    signal echo_cnt   : integer range 0 to ECHO_MAX := 0;
    signal conf_cnt   : integer range 0 to CONFIRM_N := 0;
    signal echo_s1, echo_s2, echo_prev : std_logic := '0';
begin
    process (clk)
        variable near : boolean;
    begin
        if rising_edge(clk) then
            if reset = '1' then
                period_cnt  <= 0;
                echo_cnt    <= 0;
                conf_cnt    <= 0;
                echo_s1     <= '0';
                echo_s2     <= '0';
                echo_prev   <= '0';
                trig        <= '0';
                vehicle_det <= '0';
            else
                -- 2-FF synchronizer for the asynchronous echo input
                echo_s1   <= echo;
                echo_s2   <= echo_s1;
                echo_prev <= echo_s2;

                -- trigger generator: 10 us pulse every MEAS_PERIOD_MS
                if period_cnt = PERIOD_CYC - 1 then
                    period_cnt <= 0;
                else
                    period_cnt <= period_cnt + 1;
                end if;

                if period_cnt < TRIG_CYC then
                    trig <= '1';
                else
                    trig <= '0';
                end if;

                -- echo pulse width counter
                if echo_s2 = '1' then
                    if echo_cnt < ECHO_MAX then
                        echo_cnt <= echo_cnt + 1;
                    end if;
                elsif echo_prev = '1' then
                    -- falling edge: measurement finished -> comparator
                    near := (echo_cnt > 0) and (echo_cnt <= THRESH_CYC);
                    echo_cnt <= 0;

                    -- confirmation (debounce) counter
                    if near then
                        if conf_cnt < CONFIRM_N then
                            conf_cnt <= conf_cnt + 1;
                        end if;
                        if conf_cnt + 1 >= CONFIRM_N then
                            vehicle_det <= '1';
                        end if;
                    else
                        conf_cnt    <= 0;
                        vehicle_det <= '0';
                    end if;
                else
                    echo_cnt <= 0;
                end if;
            end if;
        end if;
    end process;
end rtl;