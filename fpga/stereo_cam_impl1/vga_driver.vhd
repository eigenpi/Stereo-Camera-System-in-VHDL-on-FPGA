-- VGA monitor driver highlights:
--  >>we generate all signals for the VGA monitor, including RGB pixel data
--  >>we generate signals for my application to ask pixel data from location (x,y)
--  which can be inside subwindow a or subwindow based
--  >>we introduce some tweeked delays to match perfectly the pixel data received
--  from the application with the pixel location on the VGA display!
--
-- NOTES:
-- we generate explicit local pixel coordinates (x,y) for each 320×240 subwindow
-- as we scan the 640x480 screen area and move between quadrants Q1,Q2,Q3,Q4.
-- as we do that, we convert (x,y) to BRAM address with: addr = y*320 + x
-- synchronizing/matching perfectly the pixel data with the timings of
-- the VGA display is very tricky; the pixel path delay:
--   coordinates -> combinational address -> BRAM -> extra output register / extra pipeline -> VGA
-- (in my case without the BRAM output being registered) may be such that artifacts
-- (e.g., columns of pixels from right being shown on left or the opposite) may occur;
-- based on observed behaviour and trial-an-error, I arrived at:
--   >Compute a fetch position 2 raster pixels ahead
--   >Pipeline req_a, req_b, req_c and video by 2 stages
--
-- 0,0           319 320           639
-- |--------------------------------|
-- |      "a"       |      "b"      |
-- |  cam a         |   cam b       |
-- |  buff 1        |   buff 2      |
-- |239             |               |
-- |----------------|---------------|
-- |240   "c"       |     "d"       |
-- |  disparity     |   average     |
-- |  buff 3        |   buff 4      |
-- |470             |               |
-- |----------------|---------------|
--                                 639,479

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity vga_driver is
  Port (
    CLK25  : in  STD_LOGIC;
    -- pixel data returned from the frame buffers
    Din_a  : in  STD_LOGIC_VECTOR (11 downto 0); -- camera a, from buffer 1
    Din_b  : in  STD_LOGIC_VECTOR (11 downto 0); -- camera b, from buffer 2
    Din_c  : in  STD_LOGIC_VECTOR (11 downto 0); -- disparity from buffer 3
    Din_d  : in  STD_LOGIC_VECTOR (11 downto 0); -- avg from buffer 4
    -- VGA signals
    Nsync  : out STD_LOGIC;
    Hsync  : out STD_LOGIC;
    Vsync  : out STD_LOGIC;
    Nblank : out STD_LOGIC;
    clkout : out STD_LOGIC;
    -- requests to the address generators, which will generate addresses for buffers BRAMs
    req_a  : out STD_LOGIC;
    req_b  : out STD_LOGIC;
    req_c  : out STD_LOGIC;
    req_d  : out STD_LOGIC;
    -- local coordinates inside each 320x240 subwindow
    x_a    : out STD_LOGIC_VECTOR(8 downto 0);  -- 0..319, camera a
    y_a    : out STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
    x_b    : out STD_LOGIC_VECTOR(8 downto 0);  -- 0..319, camera b
    y_b    : out STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
    x_c    : out STD_LOGIC_VECTOR(8 downto 0);  -- 0..319, disparity
    y_c    : out STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
    x_d    : out STD_LOGIC_VECTOR(8 downto 0);  -- 0..319, davg
    y_d    : out STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
    -- VGA RGB
    R      : out STD_LOGIC_VECTOR (7 downto 0);
    G      : out STD_LOGIC_VECTOR (7 downto 0);
    B      : out STD_LOGIC_VECTOR (7 downto 0)      
  );
end vga_driver;

architecture Behavioral of vga_driver is
  signal Hcnt    : unsigned(9 downto 0) := (others => '0');
  signal Vcnt    : unsigned(9 downto 0) := (others => '0');

  signal Hfetch1 : unsigned(9 downto 0);
  signal Vfetch1 : unsigned(9 downto 0);
  signal Hfetch2 : unsigned(9 downto 0);
  signal Vfetch2 : unsigned(9 downto 0);

  signal video   : std_logic;
  signal req_a_i : std_logic;
  signal req_b_i : std_logic;
  signal req_c_i : std_logic;
  signal req_d_i : std_logic;

  -- 2-cycle delayed control to match 2-cycle pixel-data latency;
  -- this is part of the tricky solution to the issue of a few pixels
  -- on the left side being displayed from the right side;
  signal video_d1, video_d2 : std_logic := '0';
  signal req_a_d1, req_a_d2 : std_logic := '0';
  signal req_b_d1, req_b_d2 : std_logic := '0';
  signal req_c_d1, req_c_d2 : std_logic := '0';
  signal req_d_d1, req_d_d2 : std_logic := '0';

  constant HM : integer := 799;
  constant HD : integer := 640;
  constant HF : integer := 16;
  constant HR : integer := 96;

  constant VM : integer := 524;
  constant VD : integer := 480;
  constant VF : integer := 10;
  constant VR : integer := 2;

begin

  clkout <= CLK25;
  Nsync  <= '1';

  -----------------------------------------------------------------------------
  -- current visible area
  -----------------------------------------------------------------------------
  video <= '1' when (Hcnt < to_unsigned(HD, Hcnt'length)) and
                    (Vcnt < to_unsigned(VD, Vcnt'length))
           else '0';

  -----------------------------------------------------------------------------
  -- one-pixel-ahead raster position
  -----------------------------------------------------------------------------
  process(Hcnt, Vcnt)
  begin
    if Hcnt = to_unsigned(HM, Hcnt'length) then
      Hfetch1 <= (others => '0');
      if Vcnt = to_unsigned(VM, Vcnt'length) then
        Vfetch1 <= (others => '0');
      else
        Vfetch1 <= Vcnt + 1;
      end if;
    else
      Hfetch1 <= Hcnt + 1;
      Vfetch1 <= Vcnt;
    end if;
  end process;

  -----------------------------------------------------------------------------
  -- two-pixels-ahead raster position
  -----------------------------------------------------------------------------
  process(Hfetch1, Vfetch1)
  begin
    if Hfetch1 = to_unsigned(HM, Hfetch1'length) then
      Hfetch2 <= (others => '0');
      if Vfetch1 = to_unsigned(VM, Vfetch1'length) then
        Vfetch2 <= (others => '0');
      else
        Vfetch2 <= Vfetch1 + 1;
      end if;
    else
      Hfetch2 <= Hfetch1 + 1;
      Vfetch2 <= Vfetch1;
    end if;
  end process;

  -----------------------------------------------------------------------------
  -- requests are based on pixel that will be displayed 2 clocks later
  ----------------------------------------------------------------------------- 
  req_a_i <= '1' when (Hfetch2 < to_unsigned(320, Hfetch2'length)) and
                      (Vfetch2 < to_unsigned(240, Vfetch2'length))
             else '0';

  req_b_i <= '1' when (Hfetch2 >= to_unsigned(320, Hfetch2'length)) and
                      (Hfetch2 <  to_unsigned(640, Hfetch2'length)) and
                      (Vfetch2 <  to_unsigned(240, Vfetch2'length))
             else '0';
  
  req_c_i <= '1' when (Hfetch2 <  to_unsigned(320, Hfetch2'length)) and
                      (Vfetch2 >= to_unsigned(240, Vfetch2'length)) and
                      (Vfetch2 <  to_unsigned(480, Vfetch2'length))
             else '0';
  req_d_i <= '1' when (Hfetch2 >= to_unsigned(320, Hfetch2'length)) and
                      (Hfetch2 <  to_unsigned(640, Hfetch2'length)) and
                      (Vfetch2 >= to_unsigned(240, Vfetch2'length)) and
                      (Vfetch2 <  to_unsigned(480, Vfetch2'length))
             else '0';
             
  req_a <= req_a_i;
  req_b <= req_b_i;
  req_c <= req_c_i;
  req_d <= req_d_i;

  -- coordinates for buffer 1 (with frame from camera A)
  x_a <= std_logic_vector(resize(Hfetch2, 9));
  y_a <= std_logic_vector(resize(Vfetch2, 8));

  -- coordinates for buffer 2 (with frame from camera B)
  x_b <= std_logic_vector(resize(Hfetch2 - to_unsigned(320, Hfetch2'length), 9));
  y_b <= std_logic_vector(resize(Vfetch2, 8));

  -- coordinates for buffer 3 (with frame of disparity calculations)
  x_c <= std_logic_vector(resize(Hfetch2, 9));
  y_c <= std_logic_vector(resize(Vfetch2 - to_unsigned(240, Vfetch2'length), 8));
  
  -- coordinates for buffer 4 (with frame of avg calculations)
  x_d <= std_logic_vector(resize(Hfetch2 - to_unsigned(320, Hfetch2'length), 9));
  y_d <= std_logic_vector(resize(Vfetch2 - to_unsigned(240, Vfetch2'length), 8));
  
  -----------------------------------------------------------------------------
  -- delay control by 2 clocks
  -----------------------------------------------------------------------------
  process(CLK25)
  begin
    if rising_edge(CLK25) then
      video_d1 <= video;
      video_d2 <= video_d1;

      req_a_d1 <= req_a_i;
      req_a_d2 <= req_a_d1;

      req_b_d1 <= req_b_i;
      req_b_d2 <= req_b_d1;
      
      req_c_d1 <= req_c_i;
      req_c_d2 <= req_c_d1;      
      
      req_d_d1 <= req_d_i;
      req_d_d2 <= req_d_d1; 
    end if;
  end process;

  -----------------------------------------------------------------------------
  -- display returned BRAM data
  -----------------------------------------------------------------------------
  process(req_a_d2,req_b_d2,req_c_d2,req_d_d2, Din_a,Din_b,Din_c,Din_d)
  begin
    if req_a_d2 = '1' then
      R <= Din_a(11 downto 8) & Din_a(11 downto 8);
      G <= Din_a(7 downto 4)  & Din_a(7 downto 4);
      B <= Din_a(3 downto 0)  & Din_a(3 downto 0);
    elsif req_b_d2 = '1' then
      R <= Din_b(11 downto 8) & Din_b(11 downto 8);
      G <= Din_b(7 downto 4)  & Din_b(7 downto 4);
      B <= Din_b(3 downto 0)  & Din_b(3 downto 0);
    elsif req_c_d2 = '1' then -- disparity
      R <= Din_c(11 downto 8) & Din_c(11 downto 8);
      G <= Din_c(7 downto 4)  & Din_c(7 downto 4);
      B <= Din_c(3 downto 0)  & Din_c(3 downto 0);
    elsif req_d_d2 = '1' then -- disparity
      R <= Din_d(11 downto 8) & Din_d(11 downto 8);
      G <= Din_d(7 downto 4)  & Din_d(7 downto 4);
      B <= Din_d(3 downto 0)  & Din_d(3 downto 0);
    else
      R <= (others => '0');
      G <= (others => '0');
      B <= (others => '0');
    end if;
  end process;

  Nblank <= video_d2;

  -----------------------------------------------------------------------------
  -- main counters: Hcnt, Vcnt
  -----------------------------------------------------------------------------
  process(CLK25)
  begin
    if rising_edge(CLK25) then
      if Hcnt = to_unsigned(HM, Hcnt'length) then
        Hcnt <= (others => '0');
        if Vcnt = to_unsigned(VM, Vcnt'length) then
          Vcnt <= (others => '0');
        else
          Vcnt <= Vcnt + 1;
        end if;
      else
        Hcnt <= Hcnt + 1;
      end if;
    end if;
  end process;

  -----------------------------------------------------------------------------
  -- Hsync
  -----------------------------------------------------------------------------
  process(CLK25)
  begin
    if rising_edge(CLK25) then
      if (to_integer(Hcnt) >= (HD + HF)) and (to_integer(Hcnt) <= (HD + HF + HR - 1)) then
        Hsync <= '0';
      else
        Hsync <= '1';
      end if;
    end if;
  end process;

  -----------------------------------------------------------------------------
  -- Vsync
  -----------------------------------------------------------------------------
  process(CLK25)
  begin
    if rising_edge(CLK25) then
      if (to_integer(Vcnt) >= (VD + VF)) and (to_integer(Vcnt) <= (VD + VF + VR - 1)) then
        Vsync <= '0';
      else
        Vsync <= '1';
      end if;
    end if;
  end process;

end Behavioral;
