-- cristinel ababei; Feb.22.2026;
--  
-- Project Title: Stereo camera system on DE1-SoC FPGA board
--
-- Summary Description:
-- ====================
-- KEY0 is global manual reset
-- KEY1 and KEY2 are used to control a counter to count between [-31,31]; this number
--   is added as a vertical offset to the image captured by the right camera (camera B)
-- KEY3 to reprogram registers of cameras left (A) and right (B);
-- 
-- VGA screen of 640x480 pixels is split into four quadrants (320x240 pixels each):
--  Q1 | Q2
--  -------
--  Q3 | Q4
--
-- Two modes of operation - switch between them with both Slide Switches SW0, SW2 (01 or 10):
--   1st mode of operation: display frames from cameras, grayscale 
--                          in quadrants Q1, Q2, from buffers 1,2
--   2nd mode of operation: display disparity calculation and average image
--                          in quadrants Q3, Q4, from buffers 3,4
-- 
-- This project can use one of two different disparity calculation algorithms SAD or Census
-- To select one or the other you must comment/uncomment the following two lines 
-- of code inside this file below, so that one is only selected:
--   Inst_disparity_calc: disparity_calculator_SAD PORT MAP(
--   Inst_disparity_calc: disparity_calculator_CENSUS PORT MAP(
-- Then, redo synthesis, placement, routing, and bitstream generation using 
-- Intel Altera Quartus II tool.
--
-- NOTES ON OV7670 CAMERA:
-- =======================
-- Datasheet of the OV7670 sensor says clock should be 24 MHz;
-- If you think of using a higher freq., say 50 MHz, to clock the camera, you should 
-- use really short jumper wires to connect to it; otherwise you will have frame 
-- synchronization issues;
--  
-- NOTES ON IP INSTANTIATION WITH MEGAWIZARD IN QUARTUS II (INTEL ALTERA) TOOL:
-- ============================================================================
-- on clocks generation:
-- DE1-SoC board has an Altera Cyclone V, which has ALTPLLs;
-- we use two to generate four clocks, starting from the 50 MHz clock from the
-- on board oscillator; use the MegaWizard to generate ALTPLL modules; 
-- generate 4 clocks, as follows: 
--   my_altpll_1 to generate:
-- clk0 @ 24 MHz and  
-- clk1 @ 25 MHz 
-- needed for working with the camera modules and with the VGA monitor;
--   my_altpll_2 to generate:
-- clk0 @ 100 MHz
-- clk1 @ 100 MHz with a phase adjustment of -3ns (or -3000ps)
-- needed for working with SDRAM chip;
-- 
-- MORE NOTES:
-- ===========
-- On Buffers created using RAM: 2-PORT IPs:
-- each of these frame buffers are created using two identical
-- "IP->Basic Functions->On Chip Memory->RAM: 2-PORT" stacked together;
-- these IPs are created with Megawizard, and when I create,
-- that IP (which I named "my_frame_buffer_15to0") I use options:
-- >"With one read port and one write port"
-- >"As number of words" 
-- >"Dual clock: use separate read and write clocks"
-- >Uncheck "Read output port(s)" so that output is not Latched 
-- >"Leave memory blank" (could be initialized if you want!)
-- >do not use latched/registered output; uncheck that!
-- see more details about the sizing of these memories inside frame_buffer.vhd
--
-- On frames from camera having the artifact of a few columns from the right
-- being displayed on the left:
-- Pixel path may still have more latency than the address/request path assumes
-- If the total latency is L clocks, then the image must be prefetched L clocks 
-- before the visible subwindow starts, and the visible-window gating must be 
-- delayed by L clocks too. Suppose total latency is L=3 clocks.
-- At the start of a row: VGA enters column 0 of the subwindow, but the pixel 
-- arriving now still belongs to the last 3 addresses from the previous row;
-- so those right-edge pixels show up on the left; that creates a wraparound artifact.
-- It is now fixed.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity stereo_cam_impl1 is
  Port ( 
    clk_50 : in STD_LOGIC;                -- external oscillator
    btn_RESET: in STD_LOGIC;              -- KEY0 - manual reset;
    btn_up_delta_y : in STD_LOGIC;        -- KEY1
    btn_down_delta_y : in STD_LOGIC;      -- KEY2
    btn_resend_reg_values : in STD_LOGIC; -- KEY2 - rewrite both OV7670 cameras' registers;

    sw_mode_default   : in STD_LOGIC; -- switch 0, select default mode of operation: show grayscale images from cameras A,B
    sw_mode_disparity : in STD_LOGIC; -- switch 1, select disparity calculation and avg. calculation

    -- I show using LEDs a couple of things;
    LED_reset : out STD_LOGIC;              -- LEDR 0
    LED_cam_config_done_a  : out STD_LOGIC; -- LEDR 1 indicates camera A (left) registers are now written;
    LED_cam_config_done_b  : out STD_LOGIC; -- LEDR 2 indicates camera B (right) registers are now written;
    
    -- 7 segment displays used to show deltaY used for manual image rectification;
    delta_y_digit0 : out STD_LOGIC_vector(6 downto 0); -- HEX0
    delta_y_digit1 : out STD_LOGIC_vector(6 downto 0); -- HEX1
    HEX2 : out STD_LOGIC_vector(6 downto 0); -- HEX2 used to display "-" for negative numbers only
    HEX3 : out STD_LOGIC_vector(6 downto 0); -- always off
    HEX4 : out STD_LOGIC_vector(6 downto 0); -- always off
    HEX5 : out STD_LOGIC_vector(6 downto 0); -- always off
   
    -- VGA monitor related signals;
    vga_hsync : out STD_LOGIC;
    vga_vsync : out STD_LOGIC;
    vga_r     : out STD_LOGIC_vector(7 downto 0);
    vga_g     : out STD_LOGIC_vector(7 downto 0);
    vga_b     : out STD_LOGIC_vector(7 downto 0);
    vga_blank_N : out STD_LOGIC;
    vga_sync_N  : out STD_LOGIC;
    vga_CLK     : out STD_LOGIC;
    
    -- two OV7670 cameras;
    ov7670_pclk_a  : in  STD_LOGIC;
    ov7670_xclk_a  : out STD_LOGIC;
    ov7670_vsync_a : in  STD_LOGIC;
    ov7670_href_a  : in  STD_LOGIC;
    ov7670_data_a  : in  STD_LOGIC_vector(7 downto 0);
    ov7670_sioc_a  : out STD_LOGIC;
    ov7670_siod_a  : inout STD_LOGIC;
    ov7670_pwdn_a  : out STD_LOGIC;
    ov7670_reset_a : out STD_LOGIC;
   
    ov7670_pclk_b  : in  STD_LOGIC;
    ov7670_xclk_b  : out STD_LOGIC;
    ov7670_vsync_b : in  STD_LOGIC;
    ov7670_href_b  : in  STD_LOGIC;
    ov7670_data_b  : in  STD_LOGIC_vector(7 downto 0);
    ov7670_sioc_b  : out STD_LOGIC;
    ov7670_siod_b  : inout STD_LOGIC;
    ov7670_pwdn_b  : out STD_LOGIC;
    ov7670_reset_b : out STD_LOGIC
    
    -- NOTE: SDRAM functionality currently commented out;
    -- SDRAM related signals - connections to only SDRAM chip on board;
    -- see page 39 of user manual of DE1-SoC board;
    --    DRAM_ADDR  : out STD_LOGIC_vector(12 downto 0);
    --    DRAM_DQ    : inout STD_LOGIC_vector(15 downto 0);
    --    DRAM_BA_0  : out STD_LOGIC;
    --    DRAM_BA_1  : out STD_LOGIC;
    --    DRAM_CAS_N : out STD_LOGIC;
    --    DRAM_CKE   : out STD_LOGIC;
    --    DRAM_CLK   : out STD_LOGIC;
    --    DRAM_CS_N  : out STD_LOGIC;
    --    DRAM_LDQM  : out STD_LOGIC; 
    --    DRAM_UDQM  : out STD_LOGIC;
    --    DRAM_RAS_N : out STD_LOGIC;
    --    DRAM_WE_N  : out STD_LOGIC 
  );
end stereo_cam_impl1;


architecture my_structural of stereo_cam_impl1 is

  -- NOTES: In current implementation SDRAM chip is not used.
  -- That is why these are commented out; but, they work just fine.
  -- I tested them for saving a frame into SDRAM and then retrieve it
  -- write into another buffer and then display on VGA monitor.
  --
  --  COMPONENT sdram_rw 
  --    Port ( 
  --      -- connections to sdram controller;
  --      clk_i : in STD_LOGIC;
  --      rst_i : in STD_LOGIC;
  --      addr_i : out STD_LOGIC_vector(24 downto 0); 
  --      dat_i : out STD_LOGIC_vector(31 downto 0);
  --      dat_o : in STD_LOGIC_vector(31 downto 0);
  --      we_i : out STD_LOGIC;
  --      ack_o : in STD_LOGIC;
  --      stb_i : out STD_LOGIC;
  --      cyc_i : out STD_LOGIC;
  --      -- connections to frame buffer 2 for which we need to
  --      -- generate addresses and pass image data from SDRAM;
  --      addr_buf2 : OUT STD_LOGIC_VECTOR (16 downto 0);
  --      dout_buf2 : OUT std_logic_vector(11 downto 0);
  --      we_buf2 : OUT std_logic;
  --      -- connections from frame buffer 1 from where we 
  --      -- take snapshot; we of buf 1 is controlled by ov7670_capture
  --      -- here we only read from buffer 1;
  --      addr_buf1 : OUT STD_LOGIC_VECTOR (16 downto 0);
  --      din_buf1 : IN std_logic_vector(11 downto 0);
  --      -- rw controls
  --      take_snapshot : in STD_LOGIC; -- store to SDRAM;
  --      display_snapshot : in STD_LOGIC; -- read/fetch from SDRAM;
  --      led_done : out STD_LOGIC
  --    );
  --  end COMPONENT;

  --  COMPONENT sdram_controller 
  --    Port (
  --      clk_i: in STD_LOGIC;      -- must be 100 MHz
  --      dram_clk_i: in STD_LOGIC; -- must be 100 MHz, -3ns
  --      rst_i: in STD_LOGIC;
  --      dll_locked: in STD_LOGIC;
  --      -- all ddr signals
  --      dram_addr: out STD_LOGIC_vector(12 downto 0); 
  --      dram_bank: out STD_LOGIC_vector(1 downto 0);
  --      dram_cas_n: out STD_LOGIC;
  --      dram_cke: out STD_LOGIC;
  --      dram_clk: out STD_LOGIC;
  --      dram_cs_n: out STD_LOGIC;
  --      dram_dq: inout STD_LOGIC_vector(15 downto 0);
  --      dram_ldqm: out STD_LOGIC;
  --      dram_udqm: out STD_LOGIC;
  --      dram_ras_n: out STD_LOGIC;
  --      dram_we_n: out STD_LOGIC;
  --      -- wishbone bus
  --      addr_i: in STD_LOGIC_vector(24 downto 0); 
  --      dat_i: in STD_LOGIC_vector(31 downto 0);
  --      dat_o: out STD_LOGIC_vector(31 downto 0);
  --      we_i: in STD_LOGIC;
  --      ack_o: out STD_LOGIC;
  --      stb_i: in STD_LOGIC;
  --      cyc_i: in STD_LOGIC
  --    );
  --  end COMPONENT;

  COMPONENT ov7670_configuration
  PORT(
    clk : IN std_logic;
    resend : IN std_logic;    
    siod : INOUT std_logic;      
    config_finished : OUT std_logic;
    sioc : OUT std_logic;
    reset : OUT std_logic;
    pwdn : OUT std_logic;
    xclk : OUT std_logic
    );
  END COMPONENT;
  
  COMPONENT ov7670_capture
  PORT(
    reset : in   std_logic;
    pclk  : in   STD_LOGIC;
    vsync : in   STD_LOGIC;
    href  : in   STD_LOGIC;
    d     : in   STD_LOGIC_VECTOR (7 downto 0);
    addr  : out  STD_LOGIC_VECTOR (16 downto 0);
    dout  : out  STD_LOGIC_VECTOR (11 downto 0);
    we    : out  STD_LOGIC;
    end_of_frame : out STD_LOGIC
    );
  END COMPONENT;

  COMPONENT vga_driver
    PORT ( 
    CLK25  : in  STD_LOGIC;
    -- pixel data returned from the two frame buffers
    Din_a  : in  STD_LOGIC_VECTOR (11 downto 0); -- camera a, from buffer 1
    Din_b  : in  STD_LOGIC_VECTOR (11 downto 0); -- camera b, from buffer 2
    Din_c  : in  STD_LOGIC_VECTOR (11 downto 0); -- disparity from buffer 3
    Din_d  : in  STD_LOGIC_VECTOR (11 downto 0); -- avg from buffer 4
    -- VGA / ADV7123 signals
    Nsync  : out STD_LOGIC;
    Hsync  : out STD_LOGIC;
    Vsync  : out STD_LOGIC;
    Nblank : out STD_LOGIC;
    clkout : out STD_LOGIC;
    -- requests to the two address generators / BRAMs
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
  end COMPONENT;

  COMPONENT address_generator
  PORT(
    x_i     : in  STD_LOGIC_VECTOR(8 downto 0); -- 0..319
    y_i     : in  STD_LOGIC_VECTOR(7 downto 0); -- 0..239
    address : out STD_LOGIC_VECTOR(16 downto 0)
    );
  END COMPONENT;

  COMPONENT debounce
  port(
    clk, reset: in std_logic;
    sw: in std_logic;
    db: out std_logic
   );
  end COMPONENT;

  COMPONENT converter_grayscale
    Port ( 
      din_rgb : in std_logic_vector(11 downto 0);
      dout_grayscale : out std_logic_vector(11 downto 0)
    );
  END COMPONENT;

  COMPONENT disparity_calculator_SAD
  PORT (
    CLK_MAIN     : in  STD_LOGIC;
    left_in      : in  STD_LOGIC_vector(3 downto 0);
    right_in     : in  STD_LOGIC_vector(3 downto 0);
    right_dy_shift  : in  std_logic_vector(5 downto 0);
    left_addr    : out std_logic_vector(16 downto 0);
    right_addr   : out std_logic_vector(16 downto 0);
    dOUT         : out STD_LOGIC_vector(11 downto 0);
    dOUT_addr    : out STD_LOGIC_vector(16 downto 0);
    wr_en        : out  STD_LOGIC;
    avg_out      : out std_logic_vector(3 downto 0);
    avg_addr     : out std_logic_vector(16 downto 0);
    avg_wr_en    : out std_logic
    );
  END COMPONENT;

  COMPONENT disparity_calculator_CENSUS
  PORT (
    CLK_MAIN     : in  STD_LOGIC;
    left_in      : in  STD_LOGIC_vector(3 downto 0);
    right_in     : in  STD_LOGIC_vector(3 downto 0);
    right_dy_shift  : in  std_logic_vector(5 downto 0);
    left_addr    : out std_logic_vector(16 downto 0);
    right_addr   : out std_logic_vector(16 downto 0);
    dOUT         : out STD_LOGIC_vector(11 downto 0);
    dOUT_addr    : out STD_LOGIC_vector(16 downto 0);
    wr_en        : out  STD_LOGIC;
    avg_out      : out std_logic_vector(3 downto 0);
    avg_addr     : out std_logic_vector(16 downto 0);
    avg_wr_en    : out std_logic
    );
  END COMPONENT;
  
  COMPONENT img_rectification_counter -- manual up/down counter
  PORT (
    clk : in STD_LOGIC;        -- 25 MHz from instantiating host
    reset : in STD_LOGIC;      -- global reset
    count_up : in STD_LOGIC;   -- from KEY1, already inverted
    count_down : in STD_LOGIC; -- from KEY2, already inverted
    count_signed : out std_logic_vector(5 downto 0);
    seven_seg_count0 : out STD_LOGIC_vector(6 downto 0); -- HEX0
    seven_seg_count1 : out STD_LOGIC_vector(6 downto 0); -- HEX1
    HEX2 : out STD_LOGIC_vector(6 downto 0); -- HEX2 used to display "-" for negative numbers only
    HEX3 : out STD_LOGIC_vector(6 downto 0); -- always off
    HEX4 : out STD_LOGIC_vector(6 downto 0); -- always off
    HEX5 : out STD_LOGIC_vector(6 downto 0)  -- always off
  );
  END COMPONENT;

  COMPONENT frame_buffer_4bits
  PORT(
    data      : IN std_logic_vector(3 downto 0);
    rdaddress : IN std_logic_vector(16 downto 0);
    rdclock   : IN std_logic;
    wraddress : IN std_logic_vector(16 downto 0); -- 2^17 = 131072 > 76800 addresses
    wrclock   : IN std_logic;
    wren      : IN std_logic;          
    q         : OUT std_logic_vector(3 downto 0)
    );
  END COMPONENT;

  -- NOTE: Currently not used;
  --  COMPONENT frame_buffer_8bits
  --  PORT(
  --    data      : IN std_logic_vector(7 downto 0);
  --    rdaddress : IN std_logic_vector(16 downto 0);
  --    rdclock   : IN std_logic;
  --    wraddress : IN std_logic_vector(16 downto 0); -- 2^17 = 131072 > 76800 addresses
  --    wrclock   : IN std_logic;
  --    wren      : IN std_logic;          
  --    q         : OUT std_logic_vector(7 downto 0)
  --    );
  --  END COMPONENT;
  
  COMPONENT frame_buffer_12bits
  PORT(
    data      : IN std_logic_vector(11 downto 0);
    rdaddress : IN std_logic_vector(16 downto 0);
    rdclock   : IN std_logic;
    wraddress : IN std_logic_vector(16 downto 0); -- 2^17 = 131072 > 76800 addresses
    wrclock   : IN std_logic;
    wren      : IN std_logic;          
    q         : OUT std_logic_vector(11 downto 0)
    );
  END COMPONENT;

  component my_altpll_1 
    port (
      refclk   : in  std_logic := '0'; -- refclk.clk
      rst      : in  std_logic := '0'; -- reset.reset
      outclk_0 : out std_logic;        -- outclk0.clk
      outclk_1 : out std_logic         -- outclk1.clk
    );
  end component;

  component my_altpll_2
    port (
      refclk   : in  std_logic := '0'; -- refclk.clk
      rst      : in  std_logic := '0'; -- reset.reset
      outclk_0 : out std_logic;        -- outclk0.clk
      outclk_1 : out std_logic;        -- outclk1.clk
      locked   : out std_logic         -- locked.export
    );
  end component;

  -- NOTE: signals below commented are related to SDRAM functionality, which
  -- currently is not used;
  
  -- user controls;
  signal reset_manual : std_logic; 
  signal reset_automatic : std_logic;
  signal reset_global : std_logic;
  --signal reset_sdram_interface : std_logic := '0';
  signal resend_reg_values : std_logic;
  
  signal up_delta_y : std_logic := '0';
  signal down_delta_y : std_logic := '0';
  --signal take_snapshot : std_logic; -- and save to SDRAM;
  --signal take_snapshot_synchronized : std_logic := '0';
  --signal display_snapshot : std_logic;
  --signal display_snapshot_synchronized : std_logic := '0';
  --signal dll_locked : std_logic;
  --signal snapshot_done : std_logic;
  
  -- modes of operation:
  -- Slide Switch SW0 - default: display frames from cameras, grayscale
  -- Slide Switch SW1 - display disparity calculation and average image
  signal mode_default : std_logic;
  signal mode_disparity : std_logic;

  -- clocks
  signal clk_24_camera : std_logic; -- clk0: 24 MHz 
  signal clk_25_vga : std_logic;    -- clk1: 25 MHz
  --signal clk_100 : std_logic;       -- clk0: 100 MHz
  --signal clk_100_3ns : std_logic;   -- clk1: 100 MHz with phase adjustment of -3ns

  -- signals generated by "ov7670_capture" attached to cameras A, B;
  signal wren_from_cam_a : std_logic;
  signal wraddress_from_cam_a : std_logic_vector(16 downto 0); -- 17 bits, full frame 320x240
  signal wrdata_from_cam_a : std_logic_vector(11 downto 0);
  signal wrdata_from_cam_a_grayscale : std_logic_vector(11 downto 0);
  
  signal wren_from_cam_b : std_logic;
  signal wraddress_from_cam_b : std_logic_vector(16 downto 0); -- 17 bits, full frame 320x240
  signal wrdata_from_cam_b : std_logic_vector(11 downto 0);
  signal wrdata_from_cam_b_grayscale : std_logic_vector(11 downto 0);
   
  -- frame buffers
  -- buffer 1
  signal wrdata_buf_1 : std_logic_vector(11 downto 0); 
  signal rddata_buf_1_4bits : std_logic_vector(3 downto 0); -- buffer 1 stores 4 bits entries from camera A (left)
  signal rddata_buf_1 : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits
  signal vga_quadrant_1_data : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits
  -- buffer 2
  signal wrdata_buf_2 : std_logic_vector(11 downto 0);
  signal rddata_buf_2_4bits : std_logic_vector(3 downto 0); -- buffer 2 stores 4 bits entries from camera B (right)
  signal rddata_buf_2 : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits
  signal vga_quadrant_2_data : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits
  -- buffer 3
  signal wren_buf_3_from_disp_calc : std_logic;
  signal wraddress_buf_3_from_disp_calc : std_logic_vector(16 downto 0); -- 17 bits, full frame 320x240
  signal wrdata_buf_3_from_disp_calc : std_logic_vector(11 downto 0);
  signal rddata_buf_3_12bits : std_logic_vector(11 downto 0);
  signal rddata_buf_3_8bits : std_logic_vector(7 downto 0);
  signal rddata_buf_3 : std_logic_vector(11 downto 0);
  signal vga_quadrant_3_data : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits
  -- buffer 4: stores 4bits pixel data for avg calculations (done inside disparity calculator too)
  signal wren_buf_4_from_disp_calc : std_logic;
  signal wraddress_buf_4_from_disp_calc : std_logic_vector(16 downto 0); -- 17 bits, full frame 320x240
  signal wrdata_buf_4_from_disp_calc : std_logic_vector(3 downto 0);
  signal rddata_buf_4_4bits : std_logic_vector(3 downto 0);
  signal rddata_buf_4 : std_logic_vector(11 downto 0);
  signal vga_quadrant_4_data : std_logic_vector(11 downto 0); -- data sent to vga is 12 bits   

  -- when in video mode, rd address comes from address_generator and rd clock is 25 MHz
  -- when take snapshot mode, rd address comes from sdram_rw and rd clock is 25 MHz;
  
  signal rdaddress_buf_1 : std_logic_vector(16 downto 0);
  signal rdaddress_buf_2 : std_logic_vector(16 downto 0);
  signal rdaddress_buf_3 : std_logic_vector(16 downto 0);
  signal rdaddress_buf_4 : std_logic_vector(16 downto 0);
  signal rdaddress_from_sdram_rw : std_logic_vector(16 downto 0);
  signal rdaddress_from_addr_gen : std_logic_vector(16 downto 0);
  
  signal rdaddress_from_addr_gen_a : std_logic_vector(16 downto 0); -- camera A, in buffer 1
  signal rdaddress_from_addr_gen_b : std_logic_vector(16 downto 0); -- camera B, in buffer 2
  signal rdaddress_from_addr_gen_c : std_logic_vector(16 downto 0); -- disparity, in buffer 3
  signal rdaddress_from_addr_gen_d : std_logic_vector(16 downto 0); -- avg, in buffer 4

  -- address generators enable signals;
  signal enable_addr_gen_a : std_logic; -- generated by vga_driver, allows address generation to read from buffer 1
  signal enable_addr_gen_b : std_logic; -- generated by vga_driver, allows address generation to read from buffer 2
  signal enable_addr_gen_c : std_logic; -- generated by vga_driver, allows address generation to read from buffer 3
  signal enable_addr_gen_d : std_logic; -- generated by vga_driver, allows address generation to read from buffer 4

  signal pixel_x_a : STD_LOGIC_VECTOR(8 downto 0);  -- 0..319; camera A pixels, in buffer 1
  signal pixel_y_a : STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
  signal pixel_x_b : STD_LOGIC_VECTOR(8 downto 0);  -- 0..319; camera B pixels, in buffer 2
  signal pixel_y_b : STD_LOGIC_VECTOR(7 downto 0);  -- 0..239
  signal pixel_x_c : STD_LOGIC_VECTOR(8 downto 0);  -- 0..319; disparity calculation pixels, in buffer 3
  signal pixel_y_c : STD_LOGIC_VECTOR(7 downto 0);  -- 0..239      
  signal pixel_x_d : STD_LOGIC_VECTOR(8 downto 0);  -- 0..319; avg calculation pixels, in buffer 4
  signal pixel_y_d : STD_LOGIC_VECTOR(7 downto 0);  -- 0..239 
  
  -- disparity calculator related;
  signal left_addr : std_logic_vector(16 downto 0);
  signal right_addr : std_logic_vector(16 downto 0);
  signal delta_y_image_rectification : std_logic_vector(5 downto 0);
   
  -- VGA related;
  signal vsync : std_logic; -- intermediate; will be sent to VGA monitor via vga_vsync;
  
  -- some helpful signals;
  signal done_capture_new_frame_a : std_logic;
  signal done_capture_new_frame_b : std_logic;

  -- NOTE: Currently not used;
  -- SDRAM related signals;
  -- signal dram_bank: std_logic_vector(1 downto 0);
  -- signal addr_i: std_logic_vector(24 downto 0);
  -- signal dat_i: std_logic_vector(31 downto 0);
  -- signal dat_o: std_logic_vector(31 downto 0);
  -- signal we_i: std_logic;
  -- signal ack_o: std_logic;
  -- signal stb_i: std_logic;
  -- signal cyc_i: std_logic;

begin

  -----------------------------------------------------------------------------
  -- buttons, switches, LEDs
  -----------------------------------------------------------------------------
  
  -- take the inverted push button; because KEY# buttons generate
  -- a signal 111000111; with 1 with not pressed and 0 when pressed/pushed;
  reset_manual <= not btn_RESET; -- KEY0
  -- first thing when the system is powered on, I should automatically
  -- reset everything for a few clock cycles;
  reset_automatic <= '0'; -- TODO: make it 1 for 2 clock cycles, then permanently to 0;
  reset_global <= (reset_manual or reset_automatic);
  up_delta_y   <= not btn_up_delta_y;             -- KEY1
  down_delta_y <= not btn_down_delta_y;           -- KEY2
  resend_reg_values <= not btn_resend_reg_values; -- KEY3
  
  -- debounce slide switches;
  Inst_debounce_SW0: debounce PORT MAP( -- SW0 selects default mode of operation
    clk => clk_25_vga, 
    reset => reset_global,
    sw => sw_mode_default,
    db => mode_default
  );
  Inst_debounce_SW1: debounce PORT MAP( -- SW1 selects disparity calculation to be done and displayed 
    clk => clk_25_vga, 
    reset => reset_global,
    sw => sw_mode_disparity,
    db => mode_disparity
  );  
  
  -- generate pulse signals only when vsync is '0' to take frame
  -- synchronized with the beginning of it; otherwise, pixels may be picked-up 
  -- from different frames;
  --take_snapshot_synchronized <= take_snapshot and (not vsync);
  --display_snapshot_synchronized <= display_snapshot and (not vsync);   
  
  -- LEDs
  LED_reset <= reset_global;
    
  -- CLOCK generation;
  -- clk0 @ 24 MHz
  -- clk1 @ 25 MHz 
  Inst_clk_cam_and_vga: my_altpll_1 PORT MAP(
    refclk => clk_50,
    rst => '0',
    outclk_0 => clk_24_camera, 
    outclk_1 => clk_25_vga 
  ); 
  -- SDRAM related; not used currently;
  -- clk0 @ 100 MHz
  -- clk1 @ 100 MHz with a phase adjustment of -3ns  
  --  Inst_clk_sdram: my_altpll_2 PORT MAP(
  --    refclk => clk_50,
  --    rst => '0',
  --    outclk_0 => clk_100,
  --    outclk_1 => clk_100_3ns,
  --    locked => dll_locked -- to SDRAM controller;
  --  );


  -----------------------------------------------------------------------------
  -- more controls
  -----------------------------------------------------------------------------
  
  -- SDRAM related; currently not used;
  -- process resposible with generating reset pulse on falling edge of take_snapshot
  -- or display_snapshot; 
  --  process (clk_100) 
  --  begin
  --    if rising_edge (clk_100) then
  --      if (reset_global = '1') then
  --        reset_sdram_interface <= '1';
  --      elsif (take_snapshot = '0' and display_snapshot = '0' and snapshot_done = '1') then
  --        reset_sdram_interface <= '1';
  --      else
  --        reset_sdram_interface <= '0';
  --      end if;
  --    end if;
  --  end process;
 
  -- muxing for controls for reading/writing from/in frame buffers;             
  rdaddress_buf_1 <= rdaddress_from_addr_gen_a when (mode_default='1' and mode_disparity='0') else
                     left_addr                 when (mode_default='0' and mode_disparity='1') else
                     rdaddress_from_addr_gen_a; -- all other cases;
                     
  rdaddress_buf_2 <= rdaddress_from_addr_gen_b when (mode_default='1' and mode_disparity='0') else
                     right_addr                when (mode_default='0' and mode_disparity='1') else
                     rdaddress_from_addr_gen_b; -- all other cases;
  
  rdaddress_buf_3 <= rdaddress_from_addr_gen_c;
  rdaddress_buf_4 <= rdaddress_from_addr_gen_d;
  
  -- pixel data that we show in quadrant 1 of VGA monitor is
  -- buffer 1 (camera A) if in defaut mode; otherwise, hard code to green color;
  vga_quadrant_1_data <= rddata_buf_1   when (mode_default='1' and mode_disparity='0') else 
                         "000000000000" when (mode_default='0' and mode_disparity='1') else 
                         "000000000000";
  -- pixel data that we show in quadrant 2 of VGA monitor is
  -- buffer 2 (camera B) if in defaut mode; otherwise, hard code to blue color;
  vga_quadrant_2_data <= rddata_buf_2   when (mode_default='1' and mode_disparity='0') else 
                         "000000000000" when (mode_default='0' and mode_disparity='1') else 
                         "000000000000";                 
  -- pixel data that we show in quadrant 3 of VGA monitor is
  -- buffer 3 (disparity calculator) if in mode disparity; otherwise, hard code to red color;
  vga_quadrant_3_data <= "000000000000" when (mode_default='1' and mode_disparity='0') else 
                         rddata_buf_3   when (mode_default='0' and mode_disparity='1') else 
                         "000000000000"; 
  -- pixel data that we show in quadrant 4 of VGA monitor is
  -- buffer 4 (avg calculations) if in mode disparity; otherwise, hard code to red color;
  vga_quadrant_4_data <= "000000000000" when (mode_default='1' and mode_disparity='0') else 
                         rddata_buf_4   when (mode_default='0' and mode_disparity='1') else 
                         "000000000000"; 
                         
  -----------------------------------------------------------------------------
  -- RAM frame buffers 
  -----------------------------------------------------------------------------
  
  -- buffer 1 stores full frame 320x240 from camera A; only 4 bits per pixel, grayscale
  Inst_Buffer_1: frame_buffer_4bits PORT MAP(
    --reading
    rdaddress => rdaddress_buf_1,    -- generated by multiple sources muxed to here; 
    rdclock   => clk_25_vga,         -- reading at 25 MHz
    q         => rddata_buf_1_4bits, -- data on 4 bits goes to VGA monitor (conv to 12 bits) or disparity calculator; 
    --writing
    wrclock   => ov7670_pclk_a,        -- generated by "ov7670_capture" entity; 24 MHz?
    wraddress => wraddress_from_cam_a, -- writing to address provided by "ov7670_capture" entity
    data      => wrdata_from_cam_a_grayscale(3 downto 0), -- save only 4 bits that are enough to capture grayscale format   
    wren      => wren_from_cam_a       
  );
  rddata_buf_1 <= rddata_buf_1_4bits & rddata_buf_1_4bits & rddata_buf_1_4bits; -- conv to 12 bits
  
  -- buffer 2 stores full frame 320x240 from camera B; only 4 bits per pixel, grayscale
  Inst_Buffer_2: frame_buffer_4bits PORT MAP(
    --reading
    rdaddress => rdaddress_buf_2,
    rdclock   => clk_25_vga,
    q         => rddata_buf_2_4bits,
    --writing
    wrclock   => ov7670_pclk_b, -- 24 MHz?
    wraddress => wraddress_from_cam_b, 
    data      => wrdata_from_cam_b_grayscale(3 downto 0),    
    wren      => wren_from_cam_b       
  );
  rddata_buf_2 <= rddata_buf_2_4bits & rddata_buf_2_4bits & rddata_buf_2_4bits;
  
  -- buffer 3 stores full frame with disparity pixels;
  -- calculated based on data in buffers 1,2;
  Inst_Buffer_3: frame_buffer_12bits PORT MAP(
    --reading
    rdaddress => rdaddress_buf_3,                -- 3rd address generator
    rdclock   => clk_25_vga,                     -- reading at 25 MHz 
    q         => rddata_buf_3_12bits,            -- what we read from goes to be shown on monitor
    --writing
    wrclock   => clk_25_vga,                     -- clk_24_camera provided by entity that writes into this buffer
    wraddress => wraddress_buf_3_from_disp_calc, -- from "disparity_calculator" entity
    data      => wrdata_buf_3_from_disp_calc,
    wren      => wren_buf_3_from_disp_calc
  );
  rddata_buf_3 <= rddata_buf_3_12bits;

  -- buffer 4 stores full frame with avg pixels;
  -- calculated based on data in buffers 1,2; 
  -- calculations done inside disparity_calculator to benefit from frames already read;
  Inst_Buffer_4: frame_buffer_4bits PORT MAP(
    --reading
    rdaddress => rdaddress_buf_4,                -- 4th address generator
    rdclock   => clk_25_vga,                     -- reading at 25 MHz 
    q         => rddata_buf_4_4bits,             -- what we read from goes to be shown on monitor
    --writing
    wrclock   => clk_25_vga,                     -- clk_24_camera provided by entity that writes into this buffer
    wraddress => wraddress_buf_4_from_disp_calc, -- from "disparity_calculator" entity
    data      => wrdata_buf_4_from_disp_calc,
    wren      => wren_buf_4_from_disp_calc
  );
  rddata_buf_4 <= rddata_buf_4_4bits & rddata_buf_4_4bits & rddata_buf_4_4bits;  
  
  -----------------------------------------------------------------------------
  -- disparity calculator;
  ----------------------------------------------------------------------------- 
 
  --choose one by commenting-out the other:
  Inst_disparity_calc: disparity_calculator_SAD PORT MAP(
  --Inst_disparity_calc: disparity_calculator_CENSUS PORT MAP(
    CLK_MAIN     => clk_25_vga,
    left_in      => rddata_buf_1_4bits,
    right_in     => rddata_buf_2_4bits,
    right_dy_shift => delta_y_image_rectification, -- from manual image rectification, within [-31,31]
    left_addr    => left_addr,
    right_addr   => right_addr,
    dOUT_addr    => wraddress_buf_3_from_disp_calc,
    dOUT         => wrdata_buf_3_from_disp_calc,
    wr_en        => wren_buf_3_from_disp_calc,
    avg_addr     => wraddress_buf_4_from_disp_calc,
    avg_out      => wrdata_buf_4_from_disp_calc,
    avg_wr_en    => wren_buf_4_from_disp_calc
  );
  
  Inst_img_rectification: img_rectification_counter PORT MAP(
    clk          => clk_25_vga,
    reset        => reset_global,
    count_up     => up_delta_y,   -- from KEY1, already inverted
    count_down   => down_delta_y, -- from KEY2, already inverted
    count_signed => delta_y_image_rectification, -- delta_y (dy) within [-31,31]
    seven_seg_count0 => delta_y_digit0, -- HEX0
    seven_seg_count1 => delta_y_digit1, -- HEX1
    HEX2 => HEX2,  -- HEX2 used to display "-" for negative numbers only
    HEX3 => HEX3,  -- always off
    HEX4 => HEX4,  -- always off
    HEX5 => HEX5   -- always off
  );

  -----------------------------------------------------------------------------
  -- camera modules;
  -----------------------------------------------------------------------------
  
  -- camera A configuration controller = ov7670_registers + i2c_sender
  Inst_ov7670_configuration_a: ov7670_configuration PORT MAP(
    clk             => clk_24_camera, -- datasheet says 24 MHz
    resend          => resend_reg_values, 
    config_finished => LED_cam_config_done_a, -- to LEDR 1 on board
    sioc            => ov7670_sioc_a,
    siod            => ov7670_siod_a,
    reset           => ov7670_reset_a,
    pwdn            => ov7670_pwdn_a,
    xclk            => ov7670_xclk_a
  );
  Inst_ov7670_capture_a: ov7670_capture PORT MAP(
    reset => reset_global,
    pclk  => ov7670_pclk_a, 
    vsync => ov7670_vsync_a,
    href  => ov7670_href_a,
    d     => ov7670_data_a,        -- pixel data RGB444 received from camera module
    -- signals created to use inside my application here;
    addr  => wraddress_from_cam_a, -- goes to wraddress of buffer 1
    dout  => wrdata_from_cam_a,    -- data in RGB444 format goes to converter_grayscale
    we    => wren_from_cam_a,      -- write enable goes to wren_buf_1 of buffer 1
    end_of_frame => done_capture_new_frame_a
  );
  Inst_grayscale_a: converter_grayscale PORT MAP(
    din_rgb => wrdata_from_cam_a, -- rgb format
    dout_grayscale => wrdata_from_cam_a_grayscale -- grayscale; goes to wrdata of buffer 1
  );

  -- camera B configuration controller = ov7670_registers + i2c_sender
  Inst_ov7670_configuration_b: ov7670_configuration PORT MAP(
    clk             => clk_24_camera,
    resend          => resend_reg_values, 
    config_finished => LED_cam_config_done_b, 
    sioc            => ov7670_sioc_b,
    siod            => ov7670_siod_b,
    reset           => ov7670_reset_b,
    pwdn            => ov7670_pwdn_b,
    xclk            => ov7670_xclk_b
  ); 
  Inst_ov7670_capture_b: ov7670_capture PORT MAP(
    reset => reset_global,
    pclk  => ov7670_pclk_b,
    vsync => ov7670_vsync_b,
    href  => ov7670_href_b,
    d     => ov7670_data_b,
    addr  => wraddress_from_cam_b,
    dout  => wrdata_from_cam_b,
    we    => wren_from_cam_b,
    end_of_frame => done_capture_new_frame_b
  );  
  Inst_grayscale_b: converter_grayscale PORT MAP(
    din_rgb => wrdata_from_cam_b, -- rgb format
    dout_grayscale => wrdata_from_cam_b_grayscale -- grayscale; goes to wrdata of buffer 2
  );
  
  -----------------------------------------------------------------------------
  -- VGA monitor;
  -----------------------------------------------------------------------------
  
  Inst_VGA_Driver: vga_driver PORT MAP(
    CLK25  => clk_25_vga,
    -- pixel data [11:0] from camera (stored in frame buffers or dram)
    Din_a  => vga_quadrant_1_data, -- grayscale data from buffer 1, concatenated as 12 bits
    Din_b  => vga_quadrant_2_data, -- grayscale data from buffer 2, concatenated as 12 bits
    Din_c  => vga_quadrant_3_data, -- disparity calculation, from buffer 3
    Din_d  => vga_quadrant_4_data, -- avg calculation, from buffer 4
    -- signals to command the converter N/A ADV7123
    Nsync  => vga_sync_N,  -- to VGA monitor
    Hsync  => vga_hsync,   -- to VGA monitor 
    Vsync  => vsync,       -- to VGA monitor via vga_vsync
    Nblank => vga_blank_N, -- to VGA monitor
    clkout => vga_CLK,     -- to VGA monitor
    req_a  => enable_addr_gen_a,
    req_b  => enable_addr_gen_b,
    req_c  => enable_addr_gen_c, -- disparity
    req_d  => enable_addr_gen_d, -- avg
    -- local coordinates inside each 320x240 subwindow
    x_a    => pixel_x_a, -- camera A
    y_a    => pixel_y_a,
    x_b    => pixel_x_b, -- camera B
    y_b    => pixel_y_b,
    x_c    => pixel_x_c, -- disparity pixel, at this coordinates (x_c,y_c) is being requested and displayed;
    y_c    => pixel_y_c,
    x_d    => pixel_x_d, -- avg pixel, at this coordinates (x_c,y_c) is being requested and displayed;
    y_d    => pixel_y_d,
    -- pixel data for each color on 8 bits; sent to VGA monitor;
    R => vga_r, -- to VGA monitor [7:0]
    G => vga_g, -- to VGA monitor [7:0]
    B => vga_b  -- to VGA monitor [7:0]
  );
  
  vga_vsync <= vsync; -- I need it to do some synchronization too; that is not sent directly to out
  
  -----------------------------------------------------------------------------
  -- address generators
  -----------------------------------------------------------------------------
  -- NOTES:
  -- clock must be 25 MHz to synchronize with VGA display;
  -- if you use say faster clock 100 MHz, you get four small frames next to each other 
  -- if you use slower clock say 24 MHz, you get pixels delayed, image distorted diagonally

  -- generate address to read from buffer 1 (camera A);
  Inst_Addr_Gen_Buf_1: address_generator PORT MAP(
    x_i     => pixel_x_a, -- from vga_driver;
    y_i     => pixel_y_a, -- from vga_driver;
    address => rdaddress_from_addr_gen_a -- addreses generated of requested pixel;
  );

  -- generate address to read from buffer 2 (camera B);
  Inst_Addr_Gen_Buf_2: address_generator PORT MAP(
    x_i     => pixel_x_b, -- from vga_driver;
    y_i     => pixel_y_b, -- from vga_driver;
    address => rdaddress_from_addr_gen_b -- addreses generated of requested pixel;
  );

  -- generate address to read from buffer 3 (disparity pixels); 
  -- as requested by vga_driver at this pixel location (pixel_x_c,pixel_y_c)
  Inst_Addr_Gen_Buf_3: address_generator PORT MAP(
    x_i     => pixel_x_c, -- from vga_driver;
    y_i     => pixel_y_c, -- from vga_driver;
    address => rdaddress_from_addr_gen_c -- addreses generated of requested pixel;
  );

  -- generate address to read from buffer 4 (avg pixels); 
  -- as requested by vga_driver at this pixel location (pixel_x_d,pixel_y_d)
  Inst_Addr_Gen_Buf_4: address_generator PORT MAP(
    x_i     => pixel_x_d, -- from vga_driver;
    y_i     => pixel_y_d, -- from vga_driver;
    address => rdaddress_from_addr_gen_d -- addreses generated of requested pixel;
  );
  
  -----------------------------------------------------------------------------  
  -- SDRAM related;
  -----------------------------------------------------------------------------
  -- NOTES:
  -- Currently, I have commented out anything related to working with the SDRAM chip.
  -- What is does now is: saves snapshot from buffer 1 to SDRAM, then, it can retrieve
  -- that snapshot from SDRAM and bring it to another buffer, say buffer 2. That is all,
  -- and it works just fine.
  -- The bigger long-term goal is to use the SDRAM as the storage of larger frames 640x480
  -- because without that I am restricted to use only the embedded memory inside the FPGA
  -- device, which is limited and forces me to work with frame size of 320x240. Moreover,
  -- I work with data represented on 4bits for buffer 1,2,4 and on 12 bits for buffer 3.
  --
  --                             25 MHz              100MHz
  --                          ------------     --------------------
  -- Application: buf 1,2<--->| sdram_rw |<--->| sdram_controller |<--------> SDRAM Chip
  --                          ------------     --------------------
  --
  -- "sdram_rw" entity is the interface between my application (with the two buffers)
  -- and the SDRAM chip, which is talked to via "sdram_controller" entity;
  --
  -- NOTE: here I use take_snapshot_synchronized and display_snapshot_synchronized
  -- so that taking or displaying snapshot is done once only for a press of the push buttons,
  -- no matter how long by the user;
  -- however, once the user released the pushbutton, the system should be ready to take 
  -- another shot again; to achieve that, I apply an automatic reset pulse,
  -- once take_snapshot and display_snapshot are released, i.e., they go back to '0';
--  Inst_sdram_rw: sdram_rw PORT MAP (
--    -- connections to sdram controller;
--    clk_i => clk_25_vga,  
--    rst_i => reset_sdram_interface,
--    addr_i => addr_i,
--    dat_i => dat_i,
--    dat_o => dat_o,
--    we_i => we_i,
--    ack_o => ack_o,
--    stb_i => stb_i,
--    cyc_i => cyc_i,
--    -- connections to frame buffer 2 
--    addr_buf2 => wraddress_buf_3,
--    dout_buf2 => wrdata_buf_3,
--    we_buf2 => wren_buf_3,
--    -- connections from frame buffer 1
--    addr_buf1 => rdaddress_from_sdram_rw,
--    din_buf1 => rddata_buf_1,
--    -- rw controls
--    take_snapshot => take_snapshot_synchronized,
--    display_snapshot => display_snapshot_synchronized,
--    led_done => snapshot_done -- retriving image from/to SDRAM is done;
--  );
--  
  -- SDRAM chip on board is talked to thru this controller!
  -- so, this is the middle-man between the "sdram_rw" entity 
  -- and actual SDRAM chip
--  DRAM_BA_1 <= dram_bank(1);
--  DRAM_BA_0 <= dram_bank(0);
--  
--  Inst_sdram_controller: sdram_controller PORT MAP (
--    clk_i => clk_100,               -- must be 100 MHz
--    dram_clk_i => clk_100_3ns,      -- must be 100 MHz, -3ns
--    rst_i => reset_sdram_interface, -- specially created signal
--    dll_locked => dll_locked,       -- comes from PLL clock generator
--    -- SDRAM chip signals
--    dram_addr => DRAM_ADDR,
--    dram_bank => dram_bank,
--    dram_cas_n => DRAM_CAS_N,
--    dram_cke => DRAM_CKE,
--    dram_clk => DRAM_CLK,
--    dram_cs_n => DRAM_CS_N,
--    dram_dq => DRAM_DQ,
--    dram_ldqm => DRAM_LDQM,
--    dram_udqm => DRAM_UDQM,
--    dram_ras_n => DRAM_RAS_N,
--    dram_we_n => DRAM_WE_N,
--    -- wishbone bus;
--    addr_i => addr_i,
--    dat_i => dat_i,
--    dat_o => dat_o,
--    we_i => we_i,
--    ack_o => ack_o,
--    stb_i => stb_i,
--    cyc_i => cyc_i
--  );

end my_structural;
