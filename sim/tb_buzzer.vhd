-- ============================================================================
-- 4) BUZZER TESTBENCH             (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: switch_led.vhd + sim_tick_generation.vhd + sim_stubs.vhd
--                    + bu dosya  (gercek tick/sensor/LCD dosyalarini EKLEMEYIN)
--
-- Buzzer = pinled(10)
--   Arac yok           : sessiz
--   KIRMIZI            : surekli 2 kHz ton
--   SARI               : 125 ms sessiz, 125 ms 2 kHz ton (kesik kesik)
--   YESIL              : sessiz
-- Yaklasik 0.41 s simule edilir.
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.sim_ctrl.all;

entity tb_buzzer is
end tb_buzzer;

architecture sim of tb_buzzer is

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

    constant HOLD_CYCLES : POSITIVE := 1000;

    type LAMP_TYPE is (OFF, RED, YELLOW, GREEN, INVALID);
    signal lamp : LAMP_TYPE;

    signal buzzer      : STD_LOGIC;
    signal pulse_count : INTEGER := 0;
    signal tone_period : TIME := 0 ns;
    signal tone_high   : TIME := 0 ns;

begin

    clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';
    SDA <= 'H';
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

    buzzer <= pinled(10);

    tone_monitor : process(buzzer)
        variable t_rise : TIME := 0 ns;
    begin
        if rising_edge(buzzer) then
            tone_period <= now - t_rise;
            t_rise      := now;
            pulse_count <= pulse_count + 1;
        elsif falling_edge(buzzer) then
            tone_high <= now - t_rise;
        end if;
    end process;

    stim : process
        variable n_test, n_fail : INTEGER := 0;
        variable p0             : INTEGER;
        variable t_reset        : TIME;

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

        procedure tick is
        begin
            wait until falling_edge(clk);
            sim_tick <= '1';
            wait until falling_edge(clk);
            sim_tick <= '0';
            wait for 10 * CLK_PERIOD;
        end procedure;

        procedure expect_silence(d : TIME; msg : STRING) is
            variable first : INTEGER;
        begin
            first := pulse_count;
            wait for d;
            check(pulse_count = first and buzzer = '0', msg);
        end procedure;

        -- Continuous 2 kHz tone: ~20 pulses in 10 ms, 50% duty cycle
        procedure expect_tone(name : STRING) is
            variable first : INTEGER;
        begin
            wait for 1100 us;
            first := pulse_count;
            wait for 10 ms;
            check(pulse_count - first >= 19 and pulse_count - first <= 21,
                  name & ": " & INTEGER'image(pulse_count - first)
                  & " pulses in 10 ms (expected ~20)");
            check(tone_period = 500 us, name & ": tone period "
                  & INTEGER'image(tone_period / 1 us) & " us (2 kHz)");
            check(tone_high = 250 us, name & ": 50% duty cycle");
        end procedure;
    begin
        wait for 100 ns;
        wait until falling_edge(clk);
        reset   <= '0';
        t_reset := now;

        expect_silence(2 ms, "silent when no vehicle");

        ------------------------------------------------------------------ RED
        echo_pin <= '1';
        wait for 100 ns;
        check(lamp = RED, "RED light ON");
        expect_tone("RED");

        ------------------------------------------------------------------ YELLOW
        for i in 1 to 6 loop
            tick;
        end loop;
        check(lamp = YELLOW, "YELLOW light ON");
        expect_silence(t_reset + 124 ms - now, "YELLOW: first 125 ms silent");

        p0 := pulse_count;
        wait until rising_edge(buzzer) for 3 ms;
        check(abs(now - t_reset - 125 ms) <= 600 us, "YELLOW: beep started at 125 ms");
        wait for 2100 us;
        check(tone_period = 500 us, "YELLOW: tone period "
              & INTEGER'image(tone_period / 1 us) & " us (2 kHz)");

        wait for t_reset + 251 ms - now;
        check(pulse_count - p0 >= 249 and pulse_count - p0 <= 251,
              "YELLOW: beep lasted 125 ms, pulse count "
              & INTEGER'image(pulse_count - p0) & " (expected ~250)");
        expect_silence(5 ms, "YELLOW: silent again after beep");

        ------------------------------------------------------------------ GREEN
        for i in 1 to 3 loop
            tick;
        end loop;
        check(lamp = GREEN, "GREEN light ON");
        -- 250-375 ms is the silent half of the beep, 375-500 ms is the tone half.
        -- Listen until 390 ms so that a beeping GREEN is also caught.
        expect_silence(t_reset + 390 ms - now, "GREEN: silent (beep half included)");

        ------------------------------------------------------------------ RED again
        for i in 1 to 100 loop
            exit when lamp = RED;
            tick;
        end loop;
        check(lamp = RED, "RED light ON again after GREEN");
        expect_tone("RED (2nd cycle)");

        ------------------------------------------------------------------ Vehicle left
        echo_pin <= '0';
        wait for (HOLD_CYCLES + 10) * CLK_PERIOD;
        expect_silence(2 ms, "muted when vehicle left during RED");

        if n_fail = 0 then
            report "===== BUZZER: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== BUZZER: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
