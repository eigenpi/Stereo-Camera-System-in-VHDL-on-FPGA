-- NOTE: valid address range is 0 .. 76799
-- This takes explicit (x,y) coordinates and computes:
--   address=y×320+x
-- to avoid a multiplier, we use the following elegant trick
-- which replaces multiplication with shifting and addition:
--   y×320=y×256+y×64
-- hence:
--   addr=(y<<8)+(y<<6)+x

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity address_generator is
  Port (
    x_i     : in  STD_LOGIC_VECTOR(8 downto 0); -- 0..319
    y_i     : in  STD_LOGIC_VECTOR(7 downto 0); -- 0..239
    address : out STD_LOGIC_VECTOR(16 downto 0)
  );
end address_generator;

architecture Behavioral of address_generator is
begin
  process(x_i, y_i)
    variable x_u   : unsigned(8 downto 0);
    variable y_u   : unsigned(7 downto 0);
    variable sum17 : unsigned(16 downto 0);
  begin
    x_u := unsigned(x_i);
    y_u := unsigned(y_i);

    -- addr = y*320 + x = y*256 + y*64 + x
    sum17 :=
      shift_left(resize(y_u, 17), 8) +
      shift_left(resize(y_u, 17), 6) +
      resize(x_u, 17);

    address <= std_logic_vector(sum17);
  end process;
end Behavioral;
