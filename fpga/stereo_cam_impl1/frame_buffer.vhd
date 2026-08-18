-- a buffer to store pixels data for a frame of 320x240 = 76800 pixels;
-- each pixel data is on 12 bits;
-- address (for both Write and Read) must use 17 bits to represent at least 
-- that many different values; because: 2^17 = 131072 > 76800
-- data for each pixel is 12 bits, to represet RGB444
-- to create the buffer with 76800 entries, we are stacking-up two blocks
-- of 2^16 = 65536 addresses;
--                                   -------------
--                              '0' | BRAM TOP    |
--                       |----------| enable      | 
--                       |   |------| address     | Fully filled
--  address[16]          |   |       -------------
--  ----------------------   |
--  address[15:0]  16    |   |
--  ---------------/----------
--                       |   |       -------------
--                       |   |  '1' | BRAM Bottom |
--                       |----------| enable      |
--                           |------| address     | Filled with data at addresses from 
--                                   -------------  65536 to 76800; rest is wasted
-- 
-- NOTE:
-- if we wanted to work with 640x480 pixels, that would require
-- an amount of embedded RAM that is not available on the Cyclone IV or V FPGAs;

LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY frame_buffer_12bits IS
  PORT (
    data      : IN STD_LOGIC_VECTOR (11 DOWNTO 0);
    rdaddress : IN STD_LOGIC_VECTOR (16 DOWNTO 0);
    rdclock   : IN STD_LOGIC;
    wraddress : IN STD_LOGIC_VECTOR (16 DOWNTO 0); -- 2^17 = 131072 > 76800 addresses
    wrclock   : IN STD_LOGIC;
    wren      : IN STD_LOGIC;
    q         : OUT STD_LOGIC_VECTOR (11 DOWNTO 0)
  );
END frame_buffer_12bits;

ARCHITECTURE Structural OF frame_buffer_12bits IS
  
  COMPONENT my_frame_buffer_15to0 IS
  PORT
  (
    data      : IN STD_LOGIC_VECTOR (11 DOWNTO 0);
    rdaddress : IN STD_LOGIC_VECTOR (15 DOWNTO 0);
    rdclock   : IN STD_LOGIC ;
    wraddress : IN STD_LOGIC_VECTOR (15 DOWNTO 0); -- 2^16 = 65536 addresses
    wrclock   : IN STD_LOGIC  := '1';
    wren      : IN STD_LOGIC  := '0';
    q         : OUT STD_LOGIC_VECTOR (11 DOWNTO 0)
  );
  END COMPONENT;
  
  -- write signals
  signal wren_top : STD_LOGIC;
  signal wren_bottom : STD_LOGIC;
    -- read signals
  signal q_top : STD_LOGIC_VECTOR (11 DOWNTO 0);
  signal q_bottom : STD_LOGIC_VECTOR (11 DOWNTO 0);
  
BEGIN

  wren_top    <= wren when (wraddress(16) = '0') else '0';
  wren_bottom <= wren when (wraddress(16) = '1') else '0';
  
  q <= q_top    when (rdaddress(16) = '0') else 
       q_bottom when (rdaddress(16) = '1') else 
       "000000000000";
  
  -- top BRAM, selected when MSB, Bit[16]='0' of "address"
  Inst_buffer_top : my_frame_buffer_15to0
    PORT MAP (
      data => data(11 downto 0),
      rdaddress => rdaddress(15 downto 0),
      rdclock => rdclock,
      wraddress => wraddress(15 downto 0),
      wrclock => wrclock,
      wren => wren_top,
      q => q_top
    );

  -- bottom BRAM, selected when MSB, Bit[16]='1' of "address"
  -- NOTE: this BRAM will not actually be fully filled!
  Inst_buffer_bottom : my_frame_buffer_15to0
    PORT MAP (
      data => data(11 downto 0),
      rdaddress => rdaddress(15 downto 0),
      rdclock => rdclock,
      wraddress => wraddress(15 downto 0),
      wrclock => wrclock,
      wren => wren_bottom,
      q => q_bottom
    );

END Structural;
