-- ============================================================================
-- SADECE SIMULASYON ICINDIR - KARTA YUKLEMEYIN / SENTEZLEMEYIN
--
-- Gercek tick_generation 1 saniyede (100 milyon clock) bir darbe uretir; bunu
-- simulasyonda beklemek pratik degildir. Bu dosya ayni isimli bir model verir:
-- "1 saniye gecti" darbesini testbench, sim_tick sinyaliyle kendisi uretir.
--
-- Gercek tick_generation.vhd ile AYNI PROJEYE eklemeyin (isimler cakisir).
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

package sim_ctrl is
    signal sim_tick : STD_LOGIC := '0';
end package sim_ctrl;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use work.sim_ctrl.all;

entity tick_generation is
    Port (
        clk     : in  STD_LOGIC;
        reset   : in  STD_LOGIC;
        clk_1hz : out STD_LOGIC
    );
end tick_generation;

architecture sim_model of tick_generation is
begin
    clk_1hz <= sim_tick when reset = '0' else '0';
end sim_model;
