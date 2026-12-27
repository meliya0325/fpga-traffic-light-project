library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity switch_led is
    Generic (
        -- Detection must be lost this long before the lights go off (1 s at 100 MHz)
        HOLD_CYCLES : positive := 100_000_000
    );
    Port (
        SDA      : inout STD_LOGIC;
        SCL      : inout STD_LOGIC;
        clk      : in    std_logic;
        reset    : in    std_logic;
        SW2      : in    STD_LOGIC;
        LD       : out   STD_LOGIC_VECTOR(15 downto 0);
        seg      : out   STD_LOGIC_VECTOR(6 downto 0);
        BTNC     : in    std_logic;
        an       : out   std_logic_vector(3 downto 0);
        pinled   : out   std_logic_vector(10 downto 0);
        trig_pin : out   std_logic;
        echo_pin : in    std_logic
    );
end switch_led;

architecture Behavioral of switch_led is
    signal dir            : std_logic := '0';
    signal btnc_prev      : std_logic := '0';
    signal s_clk_1hz      : STD_LOGIC;
    signal LED3_S         : std_logic := '0';
    signal DAY_NIGHT      : std_logic := '0';
    signal count          : integer range 0 to 9 := 5;
    signal phase          : integer range 0 to 2 := 0;
    signal refresh_cnt    : unsigned(17 downto 0) := (others => '0');
    signal active_digit   : integer range 0 to 9 := 0;
    signal tone_cnt       : integer range 0 to 24_999 := 0;
    signal tone_2khz      : std_logic := '0';
    signal beep_1_8s      : std_logic := '0';
    signal beep_cnt       : integer range 0 to 12_499_999 := 0;
    signal vehicle_detect : std_logic := '0';
    -- vehicle_detect with dropouts shorter than HOLD_CYCLES ignored
    signal vehicle_present : std_logic := '0';
    signal hold_cnt       : integer range 0 to HOLD_CYCLES - 1 := 0;
    signal lcd_ack        : std_logic;
begin

    u_LCD_I2C: entity work.lcd_controller
        port map (
            clk      => clk,
            reset    => reset,
            phase_in => phase,
            enable   => vehicle_present,
            ack_ok   => lcd_ack,
            SDA      => SDA,
            SCL      => SCL
        );

    u_tick: entity work.tick_generation
        port map (
            clk     => clk,
            reset   => reset,
            clk_1hz => s_clk_1hz
        );

    u_ultrasonic_sensor: entity work.hc_sr04_ctrl
        port map (
            clk         => clk,
            reset       => reset,
            echo        => echo_pin,
            trig        => trig_pin,
            vehicle_det => vehicle_detect
        );

    -- 7-segment multiplexing ve durum/teşhis LED'leri (tek sürücü)
    process(SW2, count, DAY_NIGHT, refresh_cnt, LED3_S, vehicle_detect, echo_pin, lcd_ack)
    begin
        LD           <= (others => '0');
        LD(0)        <= vehicle_detect; -- U16: 10 cm içinde algılama var mı?
        LD(1)        <= echo_pin;       -- E19: Sensörden echo darbesi geliyor mu?
        LD(2)        <= '0';
        LD(3)        <= LED3_S;
        LD(4)        <= lcd_ack;        -- LCD answered at I2C address 0x27
        an           <= "1111";
        active_digit <= 0;

        if refresh_cnt(17) = '0' then
            an <= "0111";
            if DAY_NIGHT = '0' then
                active_digit <= 0;
            else
                active_digit <= 1;
            end if;
        else
            if SW2 = '0' then
                LD(2)        <= '1';
                an           <= "1110";
                active_digit <= count;
            else
                LD(2) <= '0';
                an    <= "1111";
            end if;
        end if;
    end process;

    process(clk)
    begin
        if rising_edge(clk) then
            if reset = '1' then
                LED3_S      <= '0';
                DAY_NIGHT   <= '0';
                btnc_prev   <= '0';
                phase       <= 0;
                dir         <= '0';
                count       <= 5;
                refresh_cnt <= (others => '0');
                tone_cnt    <= 0;
                tone_2khz   <= '0';
                beep_cnt    <= 0;
                beep_1_8s   <= '0';
                vehicle_present <= '0';
                hold_cnt    <= 0;
            else
                refresh_cnt <= refresh_cnt + 1;

                if tone_cnt = 24_999 then
                    tone_cnt  <= 0;
                    tone_2khz <= not tone_2khz;
                else
                    tone_cnt <= tone_cnt + 1;
                end if;

                if beep_cnt = 12_499_999 then
                    beep_cnt  <= 0;
                    beep_1_8s <= not beep_1_8s;
                else
                    beep_cnt <= beep_cnt + 1;
                end if;

                if vehicle_detect = '1' then
                    vehicle_present <= '1';
                    hold_cnt        <= 0;
                elsif vehicle_present = '1' then
                    if hold_cnt = HOLD_CYCLES - 1 then
                        vehicle_present <= '0';
                        hold_cnt        <= 0;
                    else
                        hold_cnt <= hold_cnt + 1;
                    end if;
                end if;

                if vehicle_present = '0' then
                    -- No vehicle: wait at the start of red
                    phase <= 0;
                    dir   <= '0';
                    if BTNC = '1' and btnc_prev = '0' then
                        DAY_NIGHT <= not DAY_NIGHT;
                    end if;
                    if DAY_NIGHT = '0' then
                        count <= 5;
                    else
                        count <= 3;
                    end if;
                elsif BTNC = '1' and btnc_prev = '0' then
                    if DAY_NIGHT = '0' then
                        DAY_NIGHT <= '1';
                        phase     <= 0;
                        dir       <= '0';
                        count     <= 3;
                    else
                        DAY_NIGHT <= '0';
                        phase     <= 0;
                        dir       <= '0';
                        count     <= 5;
                    end if;
                elsif s_clk_1hz = '1' then
                    LED3_S <= not LED3_S;
                    if count = 0 then
                        if DAY_NIGHT = '0' then
                            case phase is
                                when 0 =>
                                    phase <= 1;
                                    dir   <= '0';
                                    count <= 2;
                                when 1 =>
                                    if dir = '0' then
                                        phase <= 2;
                                        count <= 5;
                                    else
                                        phase <= 0;
                                        count <= 5;
                                    end if;
                                when 2 =>
                                    phase <= 1;
                                    dir   <= '1';
                                    count <= 2;
                                when others =>
                                    phase <= 0;
                                    dir   <= '0';
                                    count <= 5;
                            end case;
                        else
                            case phase is
                                when 0 =>
                                    phase <= 1;
                                    dir   <= '0';
                                    count <= 2;
                                when 1 =>
                                    if dir = '0' then
                                        phase <= 2;
                                        count <= 7;
                                    else
                                        phase <= 0;
                                        count <= 3;
                                    end if;
                                when 2 =>
                                    phase <= 1;
                                    dir   <= '1';
                                    count <= 2;
                                when others =>
                                    phase <= 0;
                                    dir   <= '0';
                                    count <= 3;
                            end case;
                        end if;
                    else
                        count <= count - 1;
                    end if;
                end if;

                btnc_prev <= BTNC;
            end if;
        end if;
    end process;

    process(active_digit)
    begin
        case active_digit is
            when 0 => seg <= "1000000";
            when 1 => seg <= "1111001";
            when 2 => seg <= "0100100";
            when 3 => seg <= "0110000";
            when 4 => seg <= "0011001";
            when 5 => seg <= "0010010";
            when 6 => seg <= "0000010";
            when 7 => seg <= "1111000";
            when 8 => seg <= "0000000";
            when 9 => seg <= "0010000";
            when others => seg <= "1111111";
        end case;
    end process;

    process(phase, tone_2khz, vehicle_present, beep_1_8s)
    begin
        pinled <= (others => '0');
        if vehicle_present = '1' then
            case phase is
                when 0 =>
                    pinled(3)  <= '1';
                    pinled(9)  <= '1';
                    pinled(10) <= '0';
                when 1 =>
                    pinled(2) <= '1';
                    pinled(8) <= '1';
                    if beep_1_8s = '1' then
                        pinled(10) <= tone_2khz;
                    else
                        pinled(10) <= '0';
                    end if;
                when 2 =>
                    pinled(1)  <= '1';
                    pinled(7)  <= '1';
                    pinled(10) <= tone_2khz;
                when others =>
                    null;
            end case;
        end if;
    end process;

end Behavioral;
