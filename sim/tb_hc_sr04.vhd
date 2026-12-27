-- ============================================================================
-- 1) HC-SR04 TESTBENCH            (Vivado Tcl Console: run all)
--
-- Gereken dosyalar: hc_sr04_ctrl.vhd (sizin dosyaniz) + bu dosya
--
-- Sensor modeli: trig darbesinden sonra mesafe * 58 us uzunlugunda echo uretir.
-- Kontroller   : trig >= 10 us, esigin alti/ustu mesafeler, ornekleme periyodu,
--                echo hic gelmezse yeni trig uretiliyor mu, reset
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_hc_sr04 is
end tb_hc_sr04;

architecture sim of tb_hc_sr04 is

    constant CLK_PERIOD    : TIME    := 10 ns;   -- 100 MHz
    constant THRESHOLD_CM  : INTEGER := 10;      -- modulunuzun algilama esigi
    constant MARGIN_CM     : INTEGER := 2;       -- esigin iki yanindaki test payi
    constant MEAS_PER_STEP : INTEGER := 2;       -- her mesafede olcum sayisi
    constant TRIG_TIMEOUT  : TIME    := 300 ms;

    signal clk         : STD_LOGIC := '0';
    signal reset       : STD_LOGIC := '1';
    signal echo        : STD_LOGIC := '0';
    signal trig        : STD_LOGIC;
    signal vehicle_det : STD_LOGIC;

    signal distance_cm : INTEGER := 50;
    signal sensor_on   : BOOLEAN := true;        -- false = echo hic gelmez
    signal echo_count  : INTEGER := 0;
    signal trig_count  : INTEGER := 0;
    signal trig_width  : TIME := 0 ns;
    signal trig_period : TIME := 0 ns;
    signal sim_done    : BOOLEAN := false;

begin

    clk <= not clk after CLK_PERIOD / 2 when not sim_done else '0';

    dut : entity work.hc_sr04_ctrl
        port map (
            clk         => clk,
            reset       => reset,
            echo        => echo,
            trig        => trig,
            vehicle_det => vehicle_det
        );

    ----------------------------------------------------------------------------
    -- HC-SR04 sensor modeli
    ----------------------------------------------------------------------------
    sensor : process
    begin
        echo <= '0';
        wait until falling_edge(trig);
        if sensor_on and trig_width >= 10 us then
            wait for 450 us;                     -- 8 x 40 kHz ses paketi + gecikme
            echo <= '1';
            wait for distance_cm * 58 us;
            echo <= '0';
            echo_count <= echo_count + 1;
        end if;
    end process;

    trig_monitor : process(trig)
        variable t_rise : TIME := 0 ns;
    begin
        if rising_edge(trig) then
            if trig_count > 0 then
                trig_period <= now - t_rise;
            end if;
            t_rise := now;
            trig_count <= trig_count + 1;
        elsif falling_edge(trig) then
            trig_width <= now - t_rise;
        end if;
    end process;

    ----------------------------------------------------------------------------
    -- Test senaryosu
    ----------------------------------------------------------------------------
    stim : process
        variable n_test, n_fail : INTEGER := 0;
        variable start_count    : INTEGER;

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

        procedure test_distance(cm : INTEGER; expected : STD_LOGIC) is
            variable first : INTEGER;
        begin
            distance_cm <= cm;
            first := echo_count;
            wait until echo_count >= first + MEAS_PER_STEP for MEAS_PER_STEP * TRIG_TIMEOUT;
            if echo_count < first + MEAS_PER_STEP then
                check(false, INTEGER'image(cm) & " cm: module did not start a new measurement");
            else
                wait for 100 us;                 -- allow module to process result
                check(vehicle_det = expected,
                      INTEGER'image(cm) & " cm -> vehicle_det expected "
                      & STD_LOGIC'image(expected) & ", got "
                      & STD_LOGIC'image(vehicle_det));
            end if;
        end procedure;
    begin
        wait for 200 ns;
        check(vehicle_det = '0', "vehicle_det = 0 during reset");
        wait until falling_edge(clk);
        reset <= '0';

        wait until trig_count >= 1 and trig = '0' for TRIG_TIMEOUT;
        wait for 1 us;
        check(trig_width >= 10 us, "trig pulse at least 10 us, measured "
              & INTEGER'image(trig_width / 1 ns) & " ns");

        test_distance(THRESHOLD_CM + 40, '0');               -- far
        test_distance(THRESHOLD_CM - 5, '1');                -- near
        test_distance(THRESHOLD_CM + MARGIN_CM, '0');        -- just above threshold
        test_distance(THRESHOLD_CM - MARGIN_CM, '1');        -- just below threshold

        check(trig_period >= 10 ms, "trigger period "
              & INTEGER'image(trig_period / 1 us) & " us (recommended >= 60000 us)");

        -- Sensor disconnected: module must not lock up and must keep pulsing trig
        sensor_on   <= false;
        start_count := trig_count;
        wait until trig_count >= start_count + 2 for 2 * TRIG_TIMEOUT;
        check(trig_count >= start_count + 2, "trig continues even without echo");
        report "INFO: vehicle_det while echo missing = " & STD_LOGIC'image(vehicle_det);

        -- Sensor reconnected: should recover cleanly
        sensor_on <= true;
        test_distance(THRESHOLD_CM - 5, '1');

        wait until falling_edge(clk);
        reset <= '1';
        wait for 100 ns;
        check(vehicle_det = '0', "reset while vehicle present -> vehicle_det = 0");

        if n_fail = 0 then
            report "===== HC-SR04: ALL TESTS PASSED (" & INTEGER'image(n_test) & " checks) =====" severity note;
        else
            report "===== HC-SR04: " & INTEGER'image(n_fail) & " / " & INTEGER'image(n_test) & " CHECKS FAILED =====" severity error;
        end if;
        sim_done <= true;   -- stop clock so simulation ends cleanly
        wait;
    end process;

end sim;
