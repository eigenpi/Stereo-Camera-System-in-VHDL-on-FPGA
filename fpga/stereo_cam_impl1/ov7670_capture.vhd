-- this code assumes the camera is sending RGB565 VGA (i.e., 640x480);
-- and, here we are doing downsampling to 320×240 by dropping alternate 
-- pixels and alternate lines;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity ov7670_capture is
  Port (
    reset        : in  std_logic;
    -- from camera
    pclk         : in  std_logic;
    vsync        : in  std_logic;
    href         : in  std_logic;
    d            : in  std_logic_vector(7 downto 0);
    -- to frame buffer / application
    addr         : out std_logic_vector(16 downto 0); -- 0 .. 320*240-1
    dout         : out std_logic_vector(11 downto 0); -- RGB444
    we           : out std_logic;                     -- 1 pclk pulse per stored pixel
    end_of_frame : out std_logic                      -- 1 pclk pulse at frame boundary
  );
end ov7670_capture;


architecture Behavioral of ov7670_capture is

  signal address_reg       : std_logic_vector(16 downto 0) := (others => '0');
  signal d_latch           : std_logic_vector(15 downto 0) := (others => '0');

  signal we_reg            : std_logic := '0';
  signal end_of_frame_reg  : std_logic := '0';

  signal vsync_d           : std_logic := '0';
  signal href_d            : std_logic := '0';

  signal byte_phase        : std_logic := '0';  -- 0=expect first byte, 1=expect second byte
  signal byte_hi           : std_logic_vector(7 downto 0) := (others => '0');

  signal line_odd          : std_logic := '0';  -- toggles each input line
  signal pixel_odd         : std_logic := '0';  -- toggles each input pixel within a line

begin

  addr         <= address_reg;
  we           <= we_reg;
  end_of_frame <= end_of_frame_reg;

  -- RGB565 -> RGB444
  -- d_latch(15:11)=R5, d_latch(10:5)=G6, d_latch(4:0)=B5
  dout <= d_latch(15 downto 12) & d_latch(10 downto 7) & d_latch(4 downto 1);

  process(pclk, reset)
  begin
    if reset = '1' then
      address_reg      <= (others => '0');
      d_latch          <= (others => '0');
      we_reg           <= '0';
      end_of_frame_reg <= '0';
      vsync_d          <= '0';
      href_d           <= '0';
      byte_phase       <= '0';
      byte_hi          <= (others => '0');
      line_odd         <= '0';
      pixel_odd        <= '0';

    elsif rising_edge(pclk) then
      -- default pulse outputs
      we_reg           <= '0';
      end_of_frame_reg <= '0';

      -- frame boundary: pulse end_of_frame and restart addressing
      if (vsync_d = '0' and vsync = '1') then
        end_of_frame_reg <= '1';
        address_reg      <= (others => '0');
        byte_phase       <= '0';
        line_odd         <= '0';
        pixel_odd        <= '0';

      else
        -- line start: toggle vertical decimation selector
        if (href_d = '0' and href = '1') then
          line_odd   <= not line_odd;
          pixel_odd  <= '0';   -- restart horizontal decimation each line
          byte_phase <= '0';   -- realign byte assembly at each line start
        end if;

        if href = '1' then
          -- RGB565 pixel assembly: 2 bytes per pixel
          if byte_phase = '0' then
            byte_hi    <= d;
            byte_phase <= '1';
          else
            d_latch    <= byte_hi & d;
            byte_phase <= '0';

            -- one full input pixel has been assembled; toggle horizontal selector
            pixel_odd <= not pixel_odd;

            -- VGA -> QVGA decimation:
            -- keep every other line and every other pixel
            if (line_odd = '1' and pixel_odd = '1') then
              we_reg  <= '1';
              address_reg <= std_logic_vector(unsigned(address_reg) + 1);
            end if;
          end if;
        else
          -- outside active line
          byte_phase <= '0';
        end if;
      end if;

      -- delayed copies for edge detection
      vsync_d <= vsync;
      href_d  <= href;
    end if;
  end process;

end Behavioral;