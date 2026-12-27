-- ============================================================================
-- 5) I2C / LCD TESTBENCH          (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: lcd_controller.vhd + sim_lcd_i2c_model.vhd + bu dosya
--
-- Kontroller: LCD acilis komutlari, I2C adresi/ACK, I2C zamanlamasi, ekrandaki
-- yazilar (STOP! / PREPARE! / GO! / bos), bosta trafik olmamasi, LCD cikarilmasi
--
-- TEST_LAYOUTS burada generic ile false yapilir; tasarim dosyasina dokunmaz.
-- Yaklasik 0.5 s simule edilir (en uzun ikinci test).
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_i2c_lcd is
end tb_i2c_lcd;

architecture sim of tb_i2c_lcd is

    constant CLK_PERIOD : TIME := 10 ns;         -- 100 MHz

    signal clk      : STD_LOGIC := '0';
    signal reset    : STD_LOGIC := '1';
    signal phase    : INTEGER range 0 to 2 := 0;
    signal enable   : STD_LOGIC := '1';
    signal ack_ok   : STD_LOGIC;
    signal SDA, SCL : STD_LOGIC;
    signal sim_done : BOOLEAN := false;

    signal lcd_present  : STD_LOGIC := '1';
    signal line1, line2 : STRING(1 to 16);       -- LCD'de gorunen yazi
    signal backlight    : STD_LOGIC;
    signal disp_on      : STD_LOGIC;
    signal i2c_bytes    : INTEGER;
    signal cmd_count    : INTEGER;
    signal cmd_value    : STD_LOGIC_VECTOR(7 downto 0);
    signal model_errors : INTEGER;

    type BYTE_ARRAY is array (1 to 8) of STD_LOGIC_VECTOR(7 downto 0);
    constant INIT_EXPECTED : BYTE_ARRAY :=
        (x"30", x"30", x"30", x"20", x"28", x"0C", x"06", x"01");
    signal init_log : BYTE_ARRAY := (others => x"00");

    signal scl_period : TIME := 0 ns;

begin

    clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';
    SDA <= 'H';                                  -- pull-up direncleri
    SCL <= 'H';

    dut : entity work.lcd_controller
        generic map (
            LAYOUT       => 0,
            TEST_LAYOUTS => false
        )
        port map (
            clk      => clk,
            reset    => reset,
            phase_in => phase,
            enable   => enable,
            ack_ok   => ack_ok,
            SDA      => SDA,
            SCL      => SCL
        );

    lcd : entity work.sim_lcd_i2c_model
        port map (
            SDA       => SDA,
            SCL       => SCL,
            present   => lcd_present,
            line1     => line1,
            line2     => line2,
            backlight => backlight,
            disp_on   => disp_on,
            i2c_bytes => i2c_bytes,
            cmd_count => cmd_count,
            cmd_value => cmd_value,
            err_count => model_errors
        );

    -- Ilk 8 komutu kaydet
    cmd_logger : process(cmd_count)
    begin
        if cmd_count >= 1 and cmd_count <= 8 then
            init_log(cmd_count) <= cmd_value;
        end if;
    end process;

    scl_monitor : process(SCL)
        variable t_last : TIME := 0 ns;
    begin
        if SCL'event and SCL = '0' then
            -- islemler arasindaki bosluklari sayma
            if now - t_last < 25 us then
                scl_period <= now - t_last;
            end if;
            t_last := now;
        end if;
    end process;

    stim : process
        variable n_test, n_fail : INTEGER := 0;
        variable n0             : INTEGER;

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

        procedure expect_text(l1, l2 : STRING(1 to 16); timeout : TIME; msg : STRING) is
        begin
            if line1 /= l1 or line2 /= l2 then
                wait until line1 = l1 and line2 = l2 for timeout;
            end if;
            check(line1 = l1 and line2 = l2,
                  msg & " -> LCD: [" & line1 & "] [" & line2 & "]");
            wait for 45 ms;                      -- satir sonu bosluklari da bitsin
        end procedure;
    begin
        wait for 200 ns;
        check(SDA = 'H' and SCL = 'H', "lines idle (high) during reset");
        wait until falling_edge(clk);
        reset <= '0';

        ------------------------------------------------------------------ Init
        wait until SDA = '0' for 100 ms;
        check(now >= 40 ms and now < 100 ms, "waited >= 40 ms for LCD power-up");

        wait until cmd_count = 8 for 100 ms;
        wait for 1 us;
        for i in INIT_EXPECTED'range loop
            check(init_log(i) = INIT_EXPECTED(i), "init command "
                  & INTEGER'image(i) & ": expected "
                  & INTEGER'image(TO_INTEGER(UNSIGNED(INIT_EXPECTED(i)))) & ", got "
                  & INTEGER'image(TO_INTEGER(UNSIGNED(init_log(i)))) & " (decimal)");
        end loop;
        check(ack_ok = '1', "LCD ACK received, ack_ok = 1");
        check(scl_period = 20 us, "SCL period "
              & INTEGER'image(scl_period / 1 ns) & " ns (50 kHz)");

        ------------------------------------------------------------------ Messages
        expect_text("TRAFFIC LIGHT   ", "STOP!           ", 200 ms, "phase 0");
        check(backlight = '1' and disp_on = '1', "backlight and display ON");

        n0 := i2c_bytes;
        wait for 5 ms;
        check(i2c_bytes = n0, "no I2C traffic when phase unchanged");

        phase <= 1;
        expect_text("TRAFFIC LIGHT   ", "PREPARE!        ", 200 ms, "phase 1");
        phase <= 2;
        expect_text("TRAFFIC LIGHT   ", "GO!             ", 200 ms, "phase 2");

        ------------------------------------------------------------------ Blank display
        enable <= '0';
        expect_text("                ", "                ", 200 ms, "enable 0");

        ------------------------------------------------------------------ LCD disconnected
        check(ack_ok = '1', "ack_ok = 1 before LCD disconnect");
        lcd_present <= '0';
        enable      <= '1';                      -- triggers new init sequence
        wait until SDA = '0' for 100 ms;
        wait for 1 ms;
        check(ack_ok = '0', "ack_ok = 0 when LCD absent");

        check(model_errors = 0, "I2C and LCD timing error count: "
              & INTEGER'image(model_errors));

        if n_fail = 0 then
            report "===== I2C / LCD: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== I2C / LCD: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
