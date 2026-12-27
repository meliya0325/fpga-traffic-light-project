----------------------------------------------------------------------------------
-- Company: 
-- Engineer: 
-- 
-- Create Date: 29.11.2026 11:12:06
-- Design Name: 
-- Module Name: tick_generation - Behavioral
-- Project Name: 
-- Target Devices: 
-- Tool Versions: 
-- Description: 
-- 
-- Dependencies: 
-- 
-- Revision:
-- Revision 0.01 - File Created
-- Additional Comments:
-- 
----------------------------------------------------------------------------------


library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

-- Uncomment the following library declaration if using
-- arithmetic functions with Signed or Unsigned values
--use IEEE.NUMERIC_STD.ALL;

-- Uncomment the following library declaration if instantiating
-- any Xilinx leaf cells in this code.
--library UNISIM;
--use UNISIM.VComponents.all;
    
entity tick_generation is
    Generic (clk_frenq : integer := 100_000_000 ); --100_000_000
    Port ( clk : in STD_LOGIC;
           reset : in STD_LOGIC;
           clk_1hz : out STD_LOGIC);
end tick_generation;

architecture Behavioral of tick_generation is
signal cnt : integer range 0 to clk_frenq -1 :=0;

begin

process(clk)
begin  
    if rising_edge(clk) then
    
        if (reset = '1') then 
        cnt <= 0;
        clk_1hz <= '0';
        
        
        elsif (cnt = clk_frenq - 1) then 
        cnt <= 0; 
        clk_1hz <= '1';
        
        else 
            cnt <= cnt + 1; 
            clk_1hz <= '0';
        end if;  
     end if;
 end process;

end Behavioral;
