-- ============================================================================
-- 6) FULL SYSTEM TESTBENCH        (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: switch_led.vhd + lcd_controller.vhd + hc_sr04_ctrl.vhd
--                   + sim_tick_generation.vhd + sim_lcd_i2c_model.vhd + bu dosya
--                   (gercek tick_generation.vhd'yi EKLEMEYIN)
--
-- Gercek sensor denetleyicisi, FSM, ekran, buzzer ve LCD birlikte calisir:
--   arac gelir -> KIRMIZI/STOP! -> SARI/PREPARE! -> YESIL/GO! -> BTNC (gece)
--   -> arac gider -> hersey soner
--
-- LCD yazilari icin lcd_controller.vhd'de TEST_LAYOUTS := false olmalidir;
-- true ise bu test bunu FAIL olarak bildirir ve kalan kontrollere devam eder.
-- Yaklasik 0.8 s simule edilir; en uzun suren test budur.
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.sim_ctrl.all;

entity tb_full_system is
end tb_full_system;

architecture sim of tb_full_system is

    constant CLK_PERIOD : TIME := 10 ns;         -- 100 MHz

    signal clk      : STD_LOGIC := '0';
    signal reset    : STD_LOGIC := '1';
    signal SW2      : STD_LOGIC := '0';
    signal BTNC     : STD_LOGIC := '0';
    signal echo_pin : STD_LOGIC := '0';
    signal trig_pin : STD_LOGIC;
    signal SDA, SCL : STD_LOGIC;
    signal LD       : STD_LOGIC_VECTOR(15 downto 0);
    signal seg      : STD_LOGIC_VECTOR(6 downto 0);
    signal an       : STD_LOGIC_VECTOR(3 downto 0);
    signal pinled   : STD_LOGIC_VECTOR(10 downto 0);
    signal sim_done : BOOLEAN := false;

    -- Gercekte 1 s; burada 70 ms (bir sensor olcum periyodundan uzun olmali)
    constant HOLD_CYCLES : POSITIVE := 7000000;

    type LAMP_TYPE is (OFF, RED, YELLOW, GREEN, INVALID);
    signal lamp : LAMP_TYPE;

    signal distance_cm  : INTEGER := 5;          -- aracin sensore uzakligi
    signal buzz_count   : INTEGER := 0;
    signal shown_mode   : STD_LOGIC_VECTOR(6 downto 0) := (others => '1');
    signal shown_count  : STD_LOGIC_VECTOR(6 downto 0) := (others => '1');

    signal line1, line2 : STRING(1 to 16);       -- LCD'de gorunen yazi
    signal backlight    : STD_LOGIC;
    signal disp_on      : STD_LOGIC;
    signal i2c_bytes    : INTEGER;
    signal cmd_count    : INTEGER;
    signal cmd_value    : STD_LOGIC_VECTOR(7 downto 0);
    signal model_errors : INTEGER;

begin

    clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';
    SDA <= 'H';                                  -- pull-up direncleri
    SCL <= 'H';

    dut : entity work.switch_led
        generic map (
            HOLD_CYCLES => HOLD_CYCLES
        )
        port map (
            SDA      => SDA,
            SCL      => SCL,
            clk      => clk,
            reset    => reset,
            SW2      => SW2,
            LD       => LD,
            seg      => seg,
            BTNC     => BTNC,
            an       => an,
            pinled   => pinled,
            trig_pin => trig_pin,
            echo_pin => echo_pin
        );

    -- Readable traffic light state name for the waveform viewer
    lamp <= RED     when pinled(9 downto 0) = "1000001000" else
            YELLOW  when pinled(9 downto 0) = "0100000100" else
            GREEN   when pinled(9 downto 0) = "0010000010" else
            OFF     when pinled(9 downto 0) = "0000000000" else
            INVALID;

    lcd : entity work.sim_lcd_i2c_model
        port map (
            SDA       => SDA,
            SCL       => SCL,
            present   => '1',
            line1     => line1,
            line2     => line2,
            backlight => backlight,
            disp_on   => disp_on,
            i2c_bytes => i2c_bytes,
            cmd_count => cmd_count,
            cmd_value => cmd_value,
            err_count => model_errors
        );

    -- HC-SR04 sensor modeli
    sensor : process
    begin
        echo_pin <= '0';
        wait until falling_edge(trig_pin);
        wait for 450 us;
        echo_pin <= '1';
        wait for distance_cm * 58 us;
        echo_pin <= '0';
    end process;

    buzzer_monitor : process(pinled(10))
    begin
        if rising_edge(pinled(10)) then
            buzz_count <= buzz_count + 1;
        end if;
    end process;

    display_monitor : process(clk)
    begin
        if falling_edge(clk) then
            if an = "0111" then
                shown_mode <= seg;
            elsif an = "1110" then
                shown_count <= seg;
            end if;
        end if;
    end process;

    stim : process
        variable n_test, n_fail : INTEGER := 0;
        variable layout_test    : BOOLEAN := false;
        variable b0             : INTEGER;

        -- Her kontrol PASS/FAIL olarak konsola yazilir
        procedure check(ok : BOOLEAN; msg : STRING) is
        begin
            n_test := n_test + 1;
            if ok then
                report "PASS: " & msg severity note;
            else
                n_fail := n_fail + 1;
                report "FAIL: " & msg severity error;
            end if;
        end procedure;

        -- "1 saniye gecti"
        procedure tick is
        begin
            wait until falling_edge(clk);
            sim_tick <= '1';
            wait until falling_edge(clk);
            sim_tick <= '0';
            wait for 10 * CLK_PERIOD;
        end procedure;

        procedure press_btnc is
        begin
            wait until falling_edge(clk);
            BTNC <= '1';
            wait for 50 * CLK_PERIOD;            -- basili tutmak tek basis sayilmali
            BTNC <= '0';
            wait for 10 * CLK_PERIOD;
        end procedure;

        procedure ticks(n : INTEGER) is
        begin
            for i in 1 to n loop
                tick;
            end loop;
        end procedure;

        procedure expect_lcd(l1, l2 : STRING(1 to 16)) is
        begin
            if layout_test then
                return;                          -- FAIL zaten bildirildi
            end if;
            if line1 /= l1 or line2 /= l2 then
                wait until (line1 = l1 and line2 = l2)
                        or line1(1 to 6) = "LAYOUT" for 500 ms;
            end if;
            if line1(1 to 6) = "LAYOUT" then
                layout_test := true;
                check(false, "LCD shows LAYOUT test text instead of traffic message: "
                      & "set TEST_LAYOUTS := false in lcd_controller.vhd");
            else
                check(line1 = l1 and line2 = l2,
                      "LCD: [" & line1 & "] [" & line2 & "]");
            end if;
        end procedure;
    begin
        wait for 200 ns;
        check(lamp = OFF and pinled(10) = '0', "reset: lights and buzzer OFF");
        wait until falling_edge(clk);
        reset <= '0';

        ------------------------------------------------------------------ Vehicle arrived
        wait until LD(0) = '1' for 400 ms;
        wait for 1 us;
        check(LD(0) = '1', "sensor detected vehicle at 5 cm");
        check(lamp = RED, "RED light ON");
        expect_lcd("TRAFFIC LIGHT   ", "STOP!           ");
        check(LD(4) = '1', "LD4: LCD ACK received");
        wait for 3 ms;
        check(shown_mode = "1000000" and shown_count = "0010010",
              "7-segment: mode 0, count 5");
        check(buzz_count = 0, "buzzer silent during RED");

        ------------------------------------------------------------------ YELLOW
        ticks(5);
        check(lamp = RED, "still RED after 5 s");
        tick;
        check(lamp = YELLOW, "YELLOW after 6 s");
        expect_lcd("TRAFFIC LIGHT   ", "PREPARE!        ");

        ------------------------------------------------------------------ GREEN
        ticks(3);
        check(lamp = GREEN, "GREEN after 3 s");
        wait for 1 ms;
        b0 := buzz_count;
        wait for 5 ms;
        check(buzz_count - b0 >= 9 and buzz_count - b0 <= 11,
              "GREEN: 2 kHz buzzer, "
              & INTEGER'image(buzz_count - b0) & " pulses in 5 ms");
        expect_lcd("TRAFFIC LIGHT   ", "GO!             ");

        ------------------------------------------------------------------ Night mode
        press_btnc;
        check(lamp = RED, "BTNC -> RED");
        wait for 3 ms;
        check(shown_mode = "1111001" and shown_count = "0110000",
              "7-segment: mode 1 (night), count 3");
        expect_lcd("TRAFFIC LIGHT   ", "STOP!           ");

        ------------------------------------------------------------------ Vehicle left
        distance_cm <= 50;
        wait until LD(0) = '0' for 400 ms;
        wait for 1 us;
        check(LD(0) = '0', "sensor detected vehicle departure");
        check(lamp = RED, "lights remain ON before HOLD duration expires");
        wait until lamp = OFF for 100 ms;
        check(lamp = OFF, "lights turned OFF after HOLD duration");
        expect_lcd("                ", "                ");

        check(model_errors = 0, "I2C and LCD timing error count: "
              & INTEGER'image(model_errors));

        if n_fail = 0 then
            report "===== FULL SYSTEM: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== FULL SYSTEM: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
