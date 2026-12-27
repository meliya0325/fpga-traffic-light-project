-- ============================================================================
-- SADECE SIMULASYON ICINDIR (tb_fsm, tb_countdown_mux, tb_buzzer)
--
-- Sensor ve LCD'nin bos modelleri. Boylece switch_led tek basina test edilir
-- ve simulasyon hizli calisir.
--   hc_sr04_ctrl   : echo = '1' -> "arac var",  echo = '0' -> "arac yok"
--   lcd_controller : hicbir sey yapmaz
--
-- Gercek hc_sr04_ctrl.vhd / lcd_controller.vhd ile AYNI PROJEYE eklemeyin.
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity hc_sr04_ctrl is
    Port (
        clk         : in  STD_LOGIC;
        reset       : in  STD_LOGIC;
        echo        : in  STD_LOGIC;
        trig        : out STD_LOGIC;
        vehicle_det : out STD_LOGIC
    );
end hc_sr04_ctrl;

architecture sim_model of hc_sr04_ctrl is
begin
    trig        <= '0';
    vehicle_det <= echo when reset = '0' else '0';
end sim_model;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity lcd_controller is
    Port (
        clk      : in    STD_LOGIC;
        reset    : in    STD_LOGIC;
        phase_in : in    INTEGER range 0 to 2;
        enable   : in    STD_LOGIC := '1';
        ack_ok   : out   STD_LOGIC;
        SDA      : inout STD_LOGIC;
        SCL      : inout STD_LOGIC
    );
end lcd_controller;

architecture sim_model of lcd_controller is
begin
    ack_ok <= '0';
    SDA    <= 'Z';
    SCL    <= 'Z';
end sim_model;
