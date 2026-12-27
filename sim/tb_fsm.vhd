-- ============================================================================
-- 2) FSM TESTBENCH                (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: switch_led.vhd + sim_tick_generation.vhd + sim_stubs.vhd
--                    + bu dosya  (gercek tick/sensor/LCD dosyalarini EKLEMEYIN)
--
-- Isiklarin sirasi ve sureleri (1 tick = 1 saniye):
--   Gunduz: KIRMIZI 6 - SARI 3 - YESIL 6 - SARI 3 - KIRMIZI
--   Gece  : KIRMIZI 4 - SARI 3 - YESIL 8 - SARI 3 - KIRMIZI
-- Ayrica: arac yok, kisa/uzun algilama kesintisi, BTNC, reset
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.sim_ctrl.all;

entity tb_fsm is
end tb_fsm;

architecture sim of tb_fsm is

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

    constant HOLD_CYCLES : POSITIVE := 1000;     -- 1 s yerine 10 us

    type LAMP_TYPE is (OFF, RED, YELLOW, GREEN, INVALID);
    signal lamp : LAMP_TYPE;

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

    stim : process
        variable n_test, n_fail : INTEGER := 0;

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

        -- Light must stay active for exactly "seconds" ticks
        procedure expect_phase(l : LAMP_TYPE; seconds : INTEGER) is
            variable ok : BOOLEAN := true;
        begin
            for i in 1 to seconds loop
                if lamp /= l then
                    ok := false;
                end if;
                tick;
            end loop;
            check(ok and lamp /= l, LAMP_TYPE'image(l) & " stayed ON for exactly "
                  & INTEGER'image(seconds) & " s");
        end procedure;
    begin
        wait for 100 ns;
        wait until falling_edge(clk);
        reset <= '0';
        wait for 100 ns;

        ------------------------------------------------------------------ No vehicle
        check(lamp = OFF, "lights OFF when no vehicle is present");
        for i in 1 to 8 loop
            tick;
        end loop;
        check(lamp = OFF, "lights remain OFF after 8 s with no vehicle");

        ------------------------------------------------------------------ Day mode
        echo_pin <= '1';
        wait for 100 ns;
        check(lamp = RED, "starts at RED when vehicle arrives");
        expect_phase(RED, 6);
        expect_phase(YELLOW, 3);
        expect_phase(GREEN, 6);
        expect_phase(YELLOW, 3);
        check(lamp = RED, "day cycle returned to RED");
        expect_phase(RED, 6);
        check(lamp = YELLOW, "second cycle started");

        ------------------------------------------------------------------ Dropout
        echo_pin <= '0';
        wait for (HOLD_CYCLES / 2) * CLK_PERIOD;
        echo_pin <= '1';
        wait for 100 ns;
        check(lamp = YELLOW, "short detection dropout ignored");

        echo_pin <= '0';
        wait for (HOLD_CYCLES - 10) * CLK_PERIOD;
        check(lamp = YELLOW, "lights stay ON before HOLD_CYCLES expires");
        wait for 20 * CLK_PERIOD;
        check(lamp = OFF, "lights turn OFF after HOLD_CYCLES expires");

        echo_pin <= '1';
        wait for 100 ns;
        expect_phase(RED, 6);                    -- duration restarts from beginning

        ------------------------------------------------------------------ Night mode
        expect_phase(YELLOW, 3);
        check(lamp = GREEN, "GREEN before BTNC press");
        press_btnc;
        check(lamp = RED, "BTNC -> night mode, RED");
        expect_phase(RED, 4);
        expect_phase(YELLOW, 3);
        expect_phase(GREEN, 8);
        expect_phase(YELLOW, 3);
        check(lamp = RED, "night cycle returned to RED");

        ------------------------------------------------------------------ BTNC while idle
        echo_pin <= '0';
        wait for (HOLD_CYCLES + 10) * CLK_PERIOD;
        press_btnc;                              -- night -> day
        check(lamp = OFF, "BTNC does not turn lights ON when no vehicle");
        echo_pin <= '1';
        wait for 100 ns;
        expect_phase(RED, 6);

        ------------------------------------------------------------------ Reset
        press_btnc;                              -- switch to night mode
        expect_phase(RED, 4);
        wait until falling_edge(clk);
        reset <= '1';
        wait for 100 ns;
        check(lamp = OFF, "lights OFF during reset");
        wait until falling_edge(clk);
        reset <= '0';
        wait for 100 ns;
        expect_phase(RED, 6);                    -- reset returns to day mode

        if n_fail = 0 then
            report "===== FSM: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== FSM: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
