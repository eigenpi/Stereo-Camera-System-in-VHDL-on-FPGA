-- covert RGB format pixel into Gray format;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use ieee.std_logic_unsigned.all;

entity converter_grayscale is
  Port ( 
    din_rgb : in std_logic_vector(11 downto 0);
    dout_grayscale : out std_logic_vector(11 downto 0)
  );
end converter_grayscale;

architecture my_behavioral of converter_grayscale is 
  -- used in (R + G + B) / 3
  constant CONSTANT_THREE : std_logic_vector(7 downto 0) := "00000011"; 
  signal quotient, remainder : std_logic_vector(7 downto 0);
  signal r_plus_g_plus_b : std_logic_vector(7 downto 0);
  signal red, green, blue : std_logic_vector(7 downto 0);
  signal gray_r, gray_g, gray_b : std_logic_vector(7 downto 0);
  
begin
  -- convert pixel color to grayscale - using the "average method",
  -- which simply averages the values: (R + G + B) / 3;
  red   <= "0000" & din_rgb(11 downto 8);
  green <= "0000" & din_rgb(7 downto 4);
  blue  <= "0000" & din_rgb(3 downto 0);
  r_plus_g_plus_b <= (red + green + blue);
  
  -- divide by 3;
  quotient <= std_logic_vector( unsigned(r_plus_g_plus_b) / unsigned(CONSTANT_THREE));
  remainder <= std_logic_vector( unsigned(r_plus_g_plus_b) rem unsigned(CONSTANT_THREE)); -- not used;
  
  gray_r <= quotient;
  gray_g <= quotient;
  gray_b <= quotient;
  dout_grayscale <= gray_r(3 downto 0) & gray_g(3 downto 0) & gray_b(3 downto 0);

end my_behavioral;