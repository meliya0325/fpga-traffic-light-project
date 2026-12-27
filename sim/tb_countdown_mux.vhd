-- ============================================================================
-- 3) COUNTDOWN + 7-SEGMENT MUX TESTBENCH   (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: switch_led.vhd + sim_tick_generation.vhd + sim_stubs.vhd
--                    + bu dosya  (gercek tick/sensor/LCD dosyalarini EKLEMEYIN)
--
-- an = "0111": sol hane, mod (0 = gunduz, 1 = gece)
-- an = "1110": sag hane, geri sayim (SW2 = 0 iken)
-- Kontroller : her saniye dogru rakam, mux periyodu, SW2, gecersiz an/seg
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.sim_ctrl.all;

entity tb_countdown_mux is
end tb_countdown_mux;

architecture sim of tb_countdown_mux is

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
    constant MUX_PERIOD  : TIME := 262144 * CLK_PERIOD;   -- 2^18 clock = 2.62 ms

    type INT_ARRAY is array (NATURAL range <>) of INTEGER;
    constant DAY_SEQ   : INT_ARRAY :=
        (5,4,3,2,1,0, 2,1,0, 5,4,3,2,1,0, 2,1,0, 5);
    constant NIGHT_SEQ : INT_ARRAY :=
        (3,2,1,0, 2,1,0, 7,6,5,4,3,2,1,0, 2,1,0, 3);

    -- seg -> rakam; taninmayan desen = -1
    function seg_to_digit(s : STD_LOGIC_VECTOR(6 downto 0)) return INTEGER is
    begin
        case s is
            when "1000000" => return 0;
            when "1111001" => return 1;
            when "0100100" => return 2;
            when "0110000" => return 3;
            when "0011001" => return 4;
            when "0010010" => return 5;
            when "0000010" => return 6;
            when "1111000" => return 7;
            when "0000000" => return 8;
            when "0010000" => return 9;
            when others    => return -1;
        end case;
    end function;

    -- Goruntulenen rakamlar (dalga formunda bunlara bakin); -1 = hane sonuk
    signal shown_mode  : INTEGER := -1;
    signal shown_count : INTEGER := -1;
    signal clear_shown : BOOLEAN := false;
    signal bad_an      : INTEGER := 0;
    signal mux_period_meas : TIME := 0 ns;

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

    -- Ekrana bakan "goz"
    display_monitor : process(clk)
    begin
        if falling_edge(clk) and reset = '0' then
            if clear_shown then
                shown_mode  <= -1;
                shown_count <= -1;
            elsif an = "0111" then
                shown_mode  <= seg_to_digit(seg);
            elsif an = "1110" then
                shown_count <= seg_to_digit(seg);
            elsif an /= "1111" then
                bad_an <= bad_an + 1;            -- iki hane ayni anda yaniyor
            end if;
        end if;
    end process;

    period_monitor : process(an)
        variable t_last : TIME := 0 ns;
    begin
        if an'event and an = "0111" then
            mux_period_meas <= now - t_last;
            t_last := now;
        end if;
    end process;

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

        -- Tam bir mux periyodu bekleyip iki haneyi karsilastirir (-1 = sonuk)
        procedure expect_display(mode, cnt : INTEGER; msg : STRING) is
        begin
            wait until falling_edge(clk);
            clear_shown <= true;
            wait until falling_edge(clk);
            wait until falling_edge(clk);
            clear_shown <= false;
            wait for MUX_PERIOD + 10 us;
            check(shown_mode = mode and shown_count = cnt,
                  msg & ": expected mode/count " & INTEGER'image(mode) & "/"
                  & INTEGER'image(cnt) & ", got " & INTEGER'image(shown_mode)
                  & "/" & INTEGER'image(shown_count));
        end procedure;
    begin
        wait for 100 ns;
        wait until falling_edge(clk);
        reset <= '0';

        expect_display(0, 5, "no vehicle");
        tick;
        expect_display(0, 5, "countdown paused while no vehicle");

        echo_pin <= '1';
        wait for 100 ns;
        for i in DAY_SEQ'range loop
            expect_display(0, DAY_SEQ(i), "day second " & INTEGER'image(i));
            if i /= DAY_SEQ'right then
                tick;
            end if;
        end loop;

        press_btnc;
        for i in NIGHT_SEQ'range loop
            expect_display(1, NIGHT_SEQ(i), "night second " & INTEGER'image(i));
            if i /= NIGHT_SEQ'right then
                tick;
            end if;
        end loop;

        SW2 <= '1';
        expect_display(1, -1, "SW2 = 1, countdown digit blanked");
        tick;
        SW2 <= '0';
        expect_display(1, 2, "countdown continued in background while SW2 = 1");

        check(abs(mux_period_meas - MUX_PERIOD) <= CLK_PERIOD, "mux period "
              & INTEGER'image(mux_period_meas / 1 us) & " us");
        check(bad_an = 0, "no two digits were ever active simultaneously");

        if n_fail = 0 then
            report "===== COUNTDOWN MUX: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== COUNTDOWN MUX: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
