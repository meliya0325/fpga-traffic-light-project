library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity lcd_controller is
    Generic (
        -- How the LCD's I2C board connects its chip (P0..P7) to the LCD:
        --   0: RS=P0 RW=P1 EN=P2 backlight=P3 data=P4..P7
        --   1: RS=P6 RW=P5 EN=P4 backlight=P7 data=P0..P3
        --   2: RS=P4 RW=P5 EN=P6 backlight=P7 data=P0..P3
        LAYOUT       : INTEGER range 0 to 2 := 0;

        -- true  = layout test: shows "LAYOUT n" for each layout in turn, 4 s each
        -- false = normal traffic light messages
        TEST_LAYOUTS : BOOLEAN := true
    );
    Port (
        clk       : in    STD_LOGIC;
        reset     : in    STD_LOGIC;
        phase_in  : in    INTEGER range 0 to 2;
        enable    : in    STD_LOGIC := '1'; -- '0' = blank display
        ack_ok    : out   STD_LOGIC;        -- '1' = LCD answered the last transfer
        SDA       : inout STD_LOGIC;
        SCL       : inout STD_LOGIC
    );
end lcd_controller;

architecture Behavioral of lcd_controller is

    -- PCF8574 address: 0x27
    constant I2C_ADDRESS : STD_LOGIC_VECTOR(7 downto 0) := x"4E";

    -- Open drain signals
    signal sda_low : STD_LOGIC := '0';
    signal scl_low : STD_LOGIC := '0';

    -- I2C signals
    signal tx_start : STD_LOGIC := '0';
    signal tx_done  : STD_LOGIC := '0';
    signal tx_data  : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');

    signal data_reg  : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');
    signal shift_reg : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');

    signal bit_index : INTEGER range 0 to 7 := 7;
    signal byte_sel  : STD_LOGIC := '0';

    -- 10 us per step = 50 kHz SCL
    signal div_cnt : INTEGER range 0 to 999 := 0;
    signal ack_received : STD_LOGIC := '0';

    -- '1' if SDA and SCL were both high before START. Without this check,
    -- a line stuck low would look like an ACK.
    signal bus_free : STD_LOGIC := '0';

    -- SDA output, 1 us (100 clocks) behind sda_low, so that SDA never
    -- changes at the same moment SCL falls (I2C data hold time).
    constant SDA_HOLD : INTEGER := 100;
    signal sda_out  : STD_LOGIC := '0';
    signal hold_cnt : INTEGER range 0 to SDA_HOLD - 1 := 0;

    type I2C_TYPE is (
        I_IDLE,
        I_START1,
        I_START2,
        I_BIT_LOW,
        I_BIT_HIGH,
        I_ACK_LOW,
        I_ACK_HIGH,
        I_ACK_END,
        I_STOP1,
        I_STOP2,
        I_STOP3
    );

    signal i2c_state : I2C_TYPE := I_IDLE;

    -- LCD states
    type LCD_TYPE is (
        POWER_WAIT,

        INIT_NIBBLE_LOAD,
        CMD_LOAD,

        SEND_PCF,
        WAIT_PCF,
        NEXT_PCF,

        WAIT_DELAY,
        INIT_ADVANCE,
        CMD_ADVANCE,
        DISPLAY_LOAD,
        DISPLAY_ADVANCE,

        WAIT_CHANGE
    );

    signal lcd_state : LCD_TYPE := POWER_WAIT;

    signal delay_cnt : INTEGER range 0 to 5000000 := 0;
    signal delay_target : INTEGER range 0 to 5000000 := 0;

    signal init_index : INTEGER range 0 to 3 := 0;
    signal cmd_index : INTEGER range 0 to 3 := 0;

    signal display_index : INTEGER range 0 to 33 := 0;

    signal pcf_step : INTEGER range 0 to 5 := 0;

    signal lcd_byte : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');
    signal lcd_rs : STD_LOGIC := '0';

    signal raw_init : STD_LOGIC := '0';
    signal init_finished : STD_LOGIC := '0';

    -- 0 to 2 = traffic light phase, 3 = blank
    signal wanted          : INTEGER range 0 to 3 := 3;
    signal displayed_phase : INTEGER range 0 to 3 := 3;

    signal active_layout : INTEGER range 0 to 2 := LAYOUT;
    signal test_cnt      : INTEGER range 0 to 399999999 := 0;

    -- ASCII conversion
    function ASCII_CODE(c : CHARACTER)
        return STD_LOGIC_VECTOR is
    begin
        return STD_LOGIC_VECTOR(
            TO_UNSIGNED(CHARACTER'POS(c), 8)
        );
    end function;

    -- First LCD line
    function HEADER_CHAR(
        index : INTEGER;
        phase_value : INTEGER
    ) return CHARACTER is

        constant header : STRING(1 to 16) :=
            "TRAFFIC LIGHT   ";

    begin

        if phase_value = 3 then
            return ' ';
        end if;

        return header(index + 1);

    end function;

    -- Second LCD line
    function MESSAGE_CHAR(
        index : INTEGER;
        phase_value : INTEGER
    ) return CHARACTER is

        variable message : STRING(1 to 16);

    begin

        case phase_value is

            when 0 =>
                message := "STOP!           ";

            when 1 =>
                message := "PREPARE!        ";

            when 2 =>
                message := "GO!             ";

            when others =>
                message := "                ";

        end case;

        return message(index + 1);

    end function;

    -- Text for the layout test
    function TEST_CHAR(
        index : INTEGER;
        layout_value : INTEGER
    ) return CHARACTER is

        variable message : STRING(1 to 16);

    begin

        case layout_value is

            when 0 =>
                message := "LAYOUT 0        ";

            when 1 =>
                message := "LAYOUT 1        ";

            when others =>
                message := "LAYOUT 2        ";

        end case;

        return message(index + 1);

    end function;

    -- Convert LCD data into PCF8574 data
    function PCF_BYTE(
        lcd_value : STD_LOGIC_VECTOR(7 downto 0);
        rs_value  : STD_LOGIC;
        step      : INTEGER;
        raw_mode  : STD_LOGIC;
        layout_value : INTEGER
    ) return STD_LOGIC_VECTOR is

        variable result : STD_LOGIC_VECTOR(7 downto 0);
        variable nibble : STD_LOGIC_VECTOR(3 downto 0);
        variable en     : STD_LOGIC;

    begin

        -- Initialization sends only one nibble
        if raw_mode = '1' then

            nibble := lcd_value(7 downto 4);

        else

            if step < 3 then
                nibble := lcd_value(7 downto 4);
            else
                nibble := lcd_value(3 downto 0);
            end if;

        end if;

        -- Enable pulse
        en := '0';

        if raw_mode = '1' then

            if step = 1 then
                en := '1';
            end if;

        else

            if (step mod 3) = 1 then
                en := '1';
            end if;

        end if;

        -- RW is always '0' (write). The backlight is always on.
        case layout_value is

            when 1 =>
                result(7) := '0'; -- Backlight (on = 0)
                result(6) := rs_value;
                result(5) := '0'; -- RW
                result(4) := en;
                result(3 downto 0) := nibble;

            when 2 =>
                result(7) := '0'; -- Backlight (on = 0)
                result(6) := en;
                result(5) := '0'; -- RW
                result(4) := rs_value;
                result(3 downto 0) := nibble;

            when others =>
                result(7 downto 4) := nibble;
                result(3) := '1'; -- Backlight (on = 1)
                result(2) := en;
                result(1) := '0'; -- RW
                result(0) := rs_value;

        end case;

        return result;

    end function;

begin

    -- I2C open drain
    SDA <= '0' when sda_out = '1' else 'Z';
    SCL <= '0' when scl_low = '1' else 'Z';

    wanted <= phase_in when enable = '1' else 3;


    --------------------------------------------------
    -- SDA HOLD TIME
    --------------------------------------------------

    process(clk)

    begin

        if rising_edge(clk) then

            if reset = '1' then

                sda_out <= '0';
                hold_cnt <= 0;

            elsif sda_out = sda_low then

                hold_cnt <= 0;

            elsif hold_cnt = SDA_HOLD - 1 then

                sda_out <= sda_low;
                hold_cnt <= 0;

            else

                hold_cnt <= hold_cnt + 1;

            end if;

        end if;

    end process;


    --------------------------------------------------
    -- I2C MASTER
    --------------------------------------------------

    process(clk)

    begin

        if rising_edge(clk) then

            if reset = '1' then

                i2c_state <= I_IDLE;

                div_cnt <= 0;

                sda_low <= '0';
                scl_low <= '0';

                tx_done <= '0';

                bit_index <= 7;
                byte_sel <= '0';

                shift_reg <= (others => '0');
                data_reg <= (others => '0');

                ack_received <= '0';
                ack_ok <= '0';
                bus_free <= '0';

            else

                tx_done <= '0';

                if i2c_state = I_IDLE then

                    div_cnt <= 0;

                    sda_low <= '0';
                    scl_low <= '0';

                    if tx_start = '1' then

                        shift_reg <= I2C_ADDRESS;
                        data_reg <= tx_data;

                        bit_index <= 7;
                        byte_sel <= '0';

                        i2c_state <= I_START1;

                    end if;

                else

                    if div_cnt = 999 then

                        div_cnt <= 0;

                        case i2c_state is

                            when I_START1 =>

                                if SDA = '0' or SCL = '0' then
                                    bus_free <= '0';
                                else
                                    bus_free <= '1';
                                end if;

                                scl_low <= '0';
                                sda_low <= '1';

                                i2c_state <= I_START2;

                            when I_START2 =>

                                scl_low <= '1';
                                sda_low <= '1';

                                i2c_state <= I_BIT_LOW;

                            when I_BIT_LOW =>

                                scl_low <= '1';

                                if shift_reg(bit_index) = '0' then
                                    sda_low <= '1';
                                else
                                    sda_low <= '0';
                                end if;

                                i2c_state <= I_BIT_HIGH;

                            when I_BIT_HIGH =>

                                scl_low <= '0';

                                if bit_index = 0 then

                                    i2c_state <= I_ACK_LOW;

                                else

                                    bit_index <= bit_index - 1;
                                    i2c_state <= I_BIT_LOW;

                                end if;

                            when I_ACK_LOW =>

                                scl_low <= '1';
                                sda_low <= '0';

                                i2c_state <= I_ACK_HIGH;

                            when I_ACK_HIGH =>

                                scl_low <= '0';

                                i2c_state <= I_ACK_END;

                            when I_ACK_END =>

                                -- Read slave ACK
                                if SDA = '0' then
                                    ack_received <= '1';
                                else
                                    ack_received <= '0';
                                end if;

                                scl_low <= '1';

                                if byte_sel = '0' then

                                    byte_sel <= '1';

                                    shift_reg <= data_reg;

                                    bit_index <= 7;

                                    i2c_state <= I_BIT_LOW;

                                else

                                    -- Address and data must both be acknowledged
                                    if SDA = '0' and ack_received = '1' and bus_free = '1' then
                                        ack_ok <= '1';
                                    else
                                        ack_ok <= '0';
                                    end if;

                                    i2c_state <= I_STOP1;

                                end if;

                            when I_STOP1 =>

                                scl_low <= '1';
                                sda_low <= '1';

                                i2c_state <= I_STOP2;

                            when I_STOP2 =>

                                scl_low <= '0';
                                sda_low <= '1';

                                i2c_state <= I_STOP3;

                            when I_STOP3 =>

                                scl_low <= '0';
                                sda_low <= '0';

                                tx_done <= '1';

                                i2c_state <= I_IDLE;

                            when others =>

                                i2c_state <= I_IDLE;

                        end case;

                    else

                        div_cnt <= div_cnt + 1;

                    end if;

                end if;

            end if;

        end if;

    end process;


    --------------------------------------------------
    -- LCD CONTROLLER
    --------------------------------------------------

    process(clk)

    begin

        if rising_edge(clk) then

            if reset = '1' then

                lcd_state <= POWER_WAIT;

                delay_cnt <= 0;
                delay_target <= 0;

                init_index <= 0;
                cmd_index <= 0;
                display_index <= 0;

                pcf_step <= 0;

                lcd_byte <= (others => '0');
                lcd_rs <= '0';

                raw_init <= '0';

                tx_start <= '0';
                tx_data <= (others => '0');

                init_finished <= '0';

                displayed_phase <= 3;

                active_layout <= LAYOUT;
                test_cnt <= 0;

            else

                tx_start <= '0';

                case lcd_state is


                    --------------------------------------------------
                    -- Wait 50 ms after power-up
                    --------------------------------------------------

                    when POWER_WAIT =>

                        if delay_cnt < 5000000 then

                            delay_cnt <= delay_cnt + 1;

                        else

                            delay_cnt <= 0;

                            init_index <= 0;

                            lcd_state <= INIT_NIBBLE_LOAD;

                        end if;


                    --------------------------------------------------
                    -- 4-bit initialization
                    --------------------------------------------------

                    when INIT_NIBBLE_LOAD =>

                        lcd_rs <= '0';

                        raw_init <= '1';

                        if init_index < 3 then

                            lcd_byte <= x"30";

                        else

                            lcd_byte <= x"20";

                        end if;

                        pcf_step <= 0;

                        lcd_state <= SEND_PCF;


                    --------------------------------------------------
                    -- LCD commands
                    --------------------------------------------------

                    when CMD_LOAD =>

                        lcd_rs <= '0';

                        raw_init <= '0';

                        case cmd_index is

                            when 0 =>
                                lcd_byte <= x"28";

                            when 1 =>
                                lcd_byte <= x"0C";

                            when 2 =>
                                lcd_byte <= x"06";

                            when 3 =>
                                lcd_byte <= x"01";

                            when others =>
                                lcd_byte <= x"01";

                        end case;

                        pcf_step <= 0;

                        lcd_state <= SEND_PCF;


                    --------------------------------------------------
                    -- Send PCF8574 data
                    --------------------------------------------------

                    when SEND_PCF =>

                        tx_data <= PCF_BYTE(
                            lcd_byte,
                            lcd_rs,
                            pcf_step,
                            raw_init,
                            active_layout
                        );

                        tx_start <= '1';

                        lcd_state <= WAIT_PCF;


                    --------------------------------------------------
                    -- Wait for I2C transaction
                    --------------------------------------------------

                    when WAIT_PCF =>

                        if tx_done = '1' then

                            lcd_state <= NEXT_PCF;

                        end if;


                    --------------------------------------------------
                    -- Send all required nibbles
                    --------------------------------------------------

                    when NEXT_PCF =>

                        if raw_init = '1' then

                            if pcf_step < 2 then

                                pcf_step <= pcf_step + 1;

                                lcd_state <= SEND_PCF;

                            else

                                delay_cnt <= 0;

                                delay_target <= 500000; -- 5 ms

                                lcd_state <= WAIT_DELAY;

                            end if;

                        else

                            if pcf_step < 5 then

                                pcf_step <= pcf_step + 1;

                                lcd_state <= SEND_PCF;

                            else

                                delay_cnt <= 0;

                                if lcd_byte = x"01" then

                                    delay_target <= 500000; -- 5 ms

                                else

                                    delay_target <= 10000; -- 100 us

                                end if;

                                lcd_state <= WAIT_DELAY;

                            end if;

                        end if;


                    --------------------------------------------------
                    -- Wait between LCD operations
                    --------------------------------------------------

                    when WAIT_DELAY =>

                        if delay_cnt < delay_target then

                            delay_cnt <= delay_cnt + 1;

                        else

                            delay_cnt <= 0;

                            if raw_init = '1' then

                                lcd_state <= INIT_ADVANCE;

                            elsif init_finished = '0' then

                                lcd_state <= CMD_ADVANCE;

                            else

                                lcd_state <= DISPLAY_ADVANCE;

                            end if;

                        end if;


                    --------------------------------------------------
                    -- Advance initialization
                    --------------------------------------------------

                    when INIT_ADVANCE =>

                        if init_index < 3 then

                            init_index <= init_index + 1;

                            lcd_state <= INIT_NIBBLE_LOAD;

                        else

                            raw_init <= '0';

                            cmd_index <= 0;

                            lcd_state <= CMD_LOAD;

                        end if;


                    --------------------------------------------------
                    -- Advance LCD commands
                    --------------------------------------------------

                    when CMD_ADVANCE =>

                        if cmd_index < 3 then

                            cmd_index <= cmd_index + 1;

                            lcd_state <= CMD_LOAD;

                        else

                            init_finished <= '1';

                            display_index <= 0;

                            lcd_state <= DISPLAY_LOAD;

                        end if;


                    --------------------------------------------------
                    -- Load display characters
                    --------------------------------------------------

                    when DISPLAY_LOAD =>

                        lcd_rs <= '0';

                        raw_init <= '0';

                        if display_index = 0 then

                            -- Keep one phase for the whole write, so the text
                            -- cannot mix two messages
                            displayed_phase <= wanted;

                            lcd_byte <= x"80";

                        elsif display_index <= 16 then

                            if TEST_LAYOUTS then

                                lcd_byte <= ASCII_CODE(
                                    TEST_CHAR(
                                        display_index - 1,
                                        active_layout
                                    )
                                );

                            else

                                lcd_byte <= ASCII_CODE(
                                    HEADER_CHAR(
                                        display_index - 1,
                                        displayed_phase
                                    )
                                );

                            end if;

                            lcd_rs <= '1';

                        elsif display_index = 17 then

                            lcd_byte <= x"C0";

                        else

                            if TEST_LAYOUTS then

                                lcd_byte <= ASCII_CODE(
                                    TEST_CHAR(
                                        display_index - 18,
                                        active_layout
                                    )
                                );

                            else

                                lcd_byte <= ASCII_CODE(
                                    MESSAGE_CHAR(
                                        display_index - 18,
                                        displayed_phase
                                    )
                                );

                            end if;

                            lcd_rs <= '1';

                        end if;

                        pcf_step <= 0;

                        lcd_state <= SEND_PCF;


                    --------------------------------------------------
                    -- Advance display
                    --------------------------------------------------

                    when DISPLAY_ADVANCE =>

                        if display_index < 33 then

                            display_index <= display_index + 1;

                            lcd_state <= DISPLAY_LOAD;

                        else

                            lcd_state <= WAIT_CHANGE;

                        end if;


                    --------------------------------------------------
                    -- Wait for traffic light phase change
                    --------------------------------------------------

                    when WAIT_CHANGE =>

                        if TEST_LAYOUTS then

                            -- Next layout after 4 s
                            if test_cnt < 399999999 then

                                test_cnt <= test_cnt + 1;

                            else

                                test_cnt <= 0;

                                if active_layout = 2 then
                                    active_layout <= 0;
                                else
                                    active_layout <= active_layout + 1;
                                end if;

                                init_finished <= '0';

                                lcd_state <= POWER_WAIT;

                            end if;

                        elsif wanted /= displayed_phase then

                            if displayed_phase = 3 then

                                -- A vehicle arrived: initialise again, in case
                                -- the LCD lost power or was switched on late
                                init_finished <= '0';

                                lcd_state <= POWER_WAIT;

                            else

                                display_index <= 0;

                                lcd_state <= DISPLAY_LOAD;

                            end if;

                        end if;


                    when others =>

                        lcd_state <= POWER_WAIT;

                end case;

            end if;

        end if;

    end process;

end Behavioral;
