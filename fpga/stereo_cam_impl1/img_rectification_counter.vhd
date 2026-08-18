-- design entity: simple Signed Counter;
-- can count up and down, driven by push buttons KEY1 and KEY2 of DE1-SoC board;
-- currently hard coded to count within [-31,31];
-- this number selected by user manually will be added as vertical offset to the frame
-- from camera B (right);
-- prototyped on Terasic's DE1SoC FPGA board;
-- uses 7-segment displays of board to display current counting number;
-- I am re-using code from P. Chu's book;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity img_rectification_counter is
  Port ( 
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
end img_rectification_counter;

architecture my_structural of img_rectification_counter is

  COMPONENT edge_detect
    PORT(
      clk, reset: in std_logic;
      level: in std_logic;
      tick: out std_logic
    );
  END COMPONENT;

  COMPONENT bin2bcd 
    PORT (
      clk: in std_logic;
      reset: in std_logic;
      start: in std_logic;
      bin: in std_logic_vector(5 downto 0);
      ready, done_tick: out std_logic;
      bcd1, bcd0: out std_logic_vector(3 downto 0)
    );
  END COMPONENT;
  
  COMPONENT hex_to_sseg
    PORT (
      hex: in std_logic_vector(3 downto 0);
      sseg: out std_logic_vector(6 downto 0)
     );
  END COMPONENT;

  -- user controls;
  signal count_up_tick, count_down_tick : std_logic;  
  -- other internal signals; bin2bcd is referred to as b2b;
  signal b2b_ready, b2b_start, b2b_done : std_logic;
  signal count_bcd1, count_bcd0 : std_logic_vector(3 downto 0);
  
  signal count_reg : signed(5 downto 0) := (others => '0');
  signal count_next : signed(5 downto 0) := (others => '0');
  signal count_changed_reg : std_logic;
  signal count_changed_next: std_logic;
 
begin

  ----------------------------------------------------------------------------- 
  -- HEX3, HEX4, HEX5 are always off;
  -----------------------------------------------------------------------------
  HEX3 <= "1111111";
  HEX4 <= "1111111";
  HEX5 <= "1111111";
  
  -- edge detection circuit instances, which detect rising edges on signals
  -- from up and down push buttons; 
  Inst_edge_detect_up: edge_detect PORT MAP(
    clk => clk, 
    reset => reset, 
    level => count_up,
    tick => count_up_tick
  );  
  Inst_edge_detect_down: edge_detect PORT MAP(
    clk => clk,
    reset => reset, 
    level => count_down,
    tick => count_down_tick
  );
  
  ----------------------------------------------------------------------------- 
  -- registers and next state logic;
  -----------------------------------------------------------------------------
  process (reset, clk)
  begin
    if (reset = '1') then
      count_reg <= (others=>'0'); 
      count_changed_reg <= '1';
    elsif (clk'event and clk = '1') then
      count_reg <= count_next;
      count_changed_reg <= count_changed_next;
    end if;
  end process;
  -- next-state logic;
  process (count_reg, count_up_tick, count_down_tick)
  begin
    count_next <= count_reg;
    count_changed_next <= '0';
    
    if (count_up_tick = '1') then 
      if (count_reg < 31) then 
        count_next <= count_reg + 1;
        count_changed_next <= '1';
      end if;
    end if;
    if (count_down_tick = '1') then 
      if (count_reg > -31) then 
        count_next <= count_reg - 1;
        count_changed_next <= '1';
      end if;
    end if;
    -- if negative, show the "minus" sign on 7 seg display HEX2
    if (count_reg < 0) then
      HEX2 <= "0111111";
    else 
      HEX2 <= "1111111";
    end if;
  end process;

  count_signed <= std_logic_vector(count_reg); -- primary out pin of this entity;
  b2b_start    <= count_changed_reg; -- triggers a new BCD conversion;

  ----------------------------------------------------------------------------- 
  -- convert the binary value of count into two BCD digits, which in this case can simply
  -- be converted into 7-segment driving data by interpreting the BCD as hexadecimal;
  -----------------------------------------------------------------------------
  Inst_bin2bcd: bin2bcd PORT MAP(
    clk => clk,
    reset => reset,
    start => b2b_start,    -- set to 1 whenever conversion is needed again to reflect changes in counter value
    bin => std_logic_vector(unsigned(abs(count_reg))), -- unsigned binary value, 6 bits, to convert;
    ready => b2b_ready,    -- converter ready (not used)
    done_tick => b2b_done, -- conversion done (not used) 
    bcd1 => count_bcd1,
    bcd0 => count_bcd0
  );

  -----------------------------------------------------------------------------
  -- decode the two BCD count digits into signals needed to drive the 7 segment 
  -- LED displays;
  -----------------------------------------------------------------------------
  Inst_hex_to_sseg_count1: hex_to_sseg PORT MAP(
    hex => count_bcd1,
    sseg => seven_seg_count1
  );
  Inst_hex_to_sseg_count0: hex_to_sseg PORT MAP(
    hex => count_bcd0,
    sseg => seven_seg_count0
  );  
 
end my_structural;
