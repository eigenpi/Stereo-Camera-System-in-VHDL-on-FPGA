-- a buffer to store pixels data for a frame of 320x240 = 76800 pixels;
-- each pixel data is on 4 bits;
--
-- this buffer will be used to store grayscale images, for which
-- the same 4 bits would be replicated and concatenated to form 12 bits;
-- so, we can get away with just storing the unique 4 bits; but, 
-- change how the vga driver uses that insight; that is all;
--
-- address (for both Write and Read) must use 17 bits to represent at least 
-- that many different values: 76800; because: 2^17 = 131072 > 76800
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
-- an amount of embedded RAM that is not available on the Cyclone V FPGA;

LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY frame_buffer_4bits IS
  PORT (
    data      : IN STD_LOGIC_VECTOR (3 DOWNTO 0);
    rdaddress : IN STD_LOGIC_VECTOR (16 DOWNTO 0);
    rdclock   : IN STD_LOGIC;
    wraddress : IN STD_LOGIC_VECTOR (16 DOWNTO 0); -- 2^17 = 131072 > 76800 addresses
    wrclock   : IN STD_LOGIC;
    wren      : IN STD_LOGIC;
    q         : OUT STD_LOGIC_VECTOR (3 DOWNTO 0)
  );
END frame_buffer_4bits;

ARCHITECTURE Structural OF frame_buffer_4bits IS
  
  COMPONENT my_frame_buffer_15to0_4bits IS
  PORT
  (
    data      : IN STD_LOGIC_VECTOR (3 DOWNTO 0);
    rdaddress : IN STD_LOGIC_VECTOR (15 DOWNTO 0);
    rdclock   : IN STD_LOGIC ;
    wraddress : IN STD_LOGIC_VECTOR (15 DOWNTO 0); -- 2^16 = 65536 addresses
    wrclock   : IN STD_LOGIC  := '1';
    wren      : IN STD_LOGIC  := '0';
    q         : OUT STD_LOGIC_VECTOR (3 DOWNTO 0)
  );
  END COMPONENT;

  -- write signals
  signal wren_top : STD_LOGIC;
  signal wren_bottom : STD_LOGIC;
    -- read signals
  signal q_top : STD_LOGIC_VECTOR (3 DOWNTO 0);
  signal q_bottom : STD_LOGIC_VECTOR (3 DOWNTO 0);
  
BEGIN

  wren_top    <= wren when (wraddress(16) = '0') else '0';
  wren_bottom <= wren when (wraddress(16) = '1') else '0';
  
  q <= q_top    when (rdaddress(16) = '0') else 
       q_bottom when (rdaddress(16) = '1') else 
       "0000";
  
  -- top BRAM, selected when MSB, Bit[16]='0' of "address"
  Inst_buffer_top : my_frame_buffer_15to0_4bits
    PORT MAP (
      data => data,
      rdaddress => rdaddress(15 downto 0),
      rdclock => rdclock,
      wraddress => wraddress(15 downto 0),
      wrclock => wrclock,
      wren => wren_top,
      q => q_top
    );

  -- bottom BRAM, selected when MSB, Bit[16]='1' of "address"
  -- NOTE: this BRAM will not actually be fully filled!
  Inst_buffer_bottom : my_frame_buffer_15to0_4bits
    PORT MAP (
      data => data,
      rdaddress => rdaddress(15 downto 0),
      rdclock => rdclock,
      wraddress => wraddress(15 downto 0),
      wrclock => wrclock,
      wren => wren_bottom,
      q => q_bottom
    );

END Structural;
