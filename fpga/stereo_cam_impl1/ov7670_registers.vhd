-- this is essentially register values to send to the camera OV7670 module
-- to configure it; we do that at the beginning so that we get from the
-- camera RGB565 (i.e., 640x480), but, which we will actually downsample 
-- inside capture entity to get 320x240 frames;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity ov7670_registers is
  Port ( 
    clk      : in  STD_LOGIC;
    resend   : in  STD_LOGIC;
    advance  : in  STD_LOGIC;
    command  : out  std_logic_vector(15 downto 0);
    finished : out  STD_LOGIC
  );
end ov7670_registers;

-- NOTE: 
-- Currently I use arch Behavioral_v2
-- If you want to change to use Behavioral_v1, see comments inside ov7670_configuration.vhd

-------------------------------------------------------------------------------
-- Architecture 1
-- configuring registers of the OV7670 camera module is very tricky;
-- it seems that the register values here get it right; thanks to the guys
-- who managed to dig this up: Mike Field, Christopher Wilson, and Angelo Jacobo;
-- register settings for the OV7670 camera (partially from OV7670.c in the Linux Kernel)
-- https://github.com/xillybus/xillinux-kernel/blob/master/drivers/media/i2c/ov7670.c
-- https://www.haoyuelectronics.com/Attachment/OV7670-Module-A/OV7670_DS_(1_4).pdf
-------------------------------------------------------------------------------

architecture Behavioral_v1 of ov7670_registers is

  signal sreg : std_logic_vector(15 downto 0);
  signal counter : std_logic_vector(7 downto 0) := (others => '0');

begin

  -- command is sent as Address of camera register 8 bits + value to write into
  -- that register also 8 bits; for example, the first command sent is 
  -- x"1280" i.e., register Address "12" whose name is COM7 will be written "80"
  -- see Datasheet of OV7670 on page 13 to see that "80"="1000 0000"
  -- Bit[7]=1 means SCCB Register Reset
  command <= sreg;
  -- when done sending all commands, we stop and indicate that by setting "finished";
  with sreg select finished  <= '1' when x"FFFF", '0' when others;

  process(clk)
    begin
      if rising_edge(clk) then
      
        if resend = '1' then 
          counter <= (others => '0');
        elsif advance = '1' then
          counter <= std_logic_vector(unsigned(counter)+1);
        end if;

        -- note that counter is used to simply iterate a number of times to
        -- send commands as pairs of 8+8 bits as RegisterAddress + Value to
        -- the camera module; it is very important to read the datasheet of 
        -- the camera to understand what each of these values mean:
        -- https://www.haoyuelectronics.com/Attachment/OV7670-Module-A/OV7670_DS_(1_4).pdf
        case counter is
          when x"00" => sreg <= x"1280"; -- COM7   Reset
          when x"01" => sreg <= x"1280"; -- COM7   Reset
          when x"02" => sreg <= x"1204"; -- COM7   Size & RGB output
          when x"03" => sreg <= x"1100"; -- CLKRC  Prescaler - Fin/(1+1)
          when x"04" => sreg <= x"0C00"; -- COM3   Lots of stuff, enable scaling, all others off
          when x"05" => sreg <= x"3E00"; -- COM14  PCLK scaling off
          when x"06" => sreg <= x"8C00"; -- RGB444 Set RGB format; Bit[1]=0 Disable; pp.24 datasheet
          when x"07" => sreg <= x"0400"; -- COM1   no CCIR601
          when x"08" => sreg <= x"4010"; -- COM15  Full 0-255 output, RGB565; Bit[5:4]=01 RGB 565, effective only when RGB444[1] is low (which is, see above); pp.18 datasheet
          when x"09" => sreg <= x"3a04"; -- TSLB   Set UV ordering,  do not auto-reset window
          when x"0A" => sreg <= x"1438"; -- COM9  - AGC Celling
          when x"0B" => sreg <= x"4f40"; --x"4fb3"; -- MTX1  - colour conversion matrix
          when x"0C" => sreg <= x"5034"; --x"50b3"; -- MTX2  - colour conversion matrix
          when x"0D" => sreg <= x"510C"; --x"5100"; -- MTX3  - colour conversion matrix
          when x"0E" => sreg <= x"5217"; --x"523d"; -- MTX4  - colour conversion matrix
          when x"0F" => sreg <= x"5329"; --x"53a7"; -- MTX5  - colour conversion matrix
          when x"10" => sreg <= x"5440"; --x"54e4"; -- MTX6  - colour conversion matrix
          when x"11" => sreg <= x"581e"; --x"589e"; -- MTXS  - Matrix sign and auto contrast
          when x"12" => sreg <= x"3dc0"; -- COM13 - Turn on GAMMA and UV Auto adjust
          when x"13" => sreg <= x"1100"; -- CLKRC  Prescaler - Fin/(1+1)
          when x"14" => sreg <= x"1711"; -- HSTART HREF start (high 8 bits)
          when x"15" => sreg <= x"1861"; -- HSTOP  HREF stop (high 8 bits)
          when x"16" => sreg <= x"32A4"; -- HREF   Edge offset and low 3 bits of HSTART and HSTOP
          when x"17" => sreg <= x"1903"; -- VSTART VSYNC start (high 8 bits)
          when x"18" => sreg <= x"1A7b"; -- VSTOP  VSYNC stop (high 8 bits) 
          when x"19" => sreg <= x"030a"; -- VREF   VSYNC low two bits
          when x"1A" => sreg <= x"0e61"; -- COM5(0x0E) 0x61
          when x"1B" => sreg <= x"0f4b"; -- COM6(0x0F) 0x4B 
          when x"1C" => sreg <= x"1602"; --
          when x"1D" => sreg <= x"1e37"; -- MVFP (0x1E) 0x07  -- FLIP AND MIRROR IMAGE 0x3x
          when x"1E" => sreg <= x"2102";
          when x"1F" => sreg <= x"2291";
          when x"20" => sreg <= x"2907";
          when x"21" => sreg <= x"330b";
          when x"22" => sreg <= x"350b";
          when x"23" => sreg <= x"371d";
          when x"24" => sreg <= x"3871";
          when x"25" => sreg <= x"392a";
          when x"26" => sreg <= x"3c78"; -- COM12 (0x3C) 0x78
          when x"27" => sreg <= x"4d40"; 
          when x"28" => sreg <= x"4e20";
          when x"29" => sreg <= x"6900"; -- GFIX (0x69) 0x00
          when x"2A" => sreg <= x"6b4a";
          when x"2B" => sreg <= x"7410";
          when x"2C" => sreg <= x"8d4f";
          when x"2D" => sreg <= x"8e00";
          when x"2E" => sreg <= x"8f00";
          when x"2F" => sreg <= x"9000";
          when x"30" => sreg <= x"9100";
          when x"31" => sreg <= x"9600";
          when x"32" => sreg <= x"9a00";
          when x"33" => sreg <= x"b084";
          when x"34" => sreg <= x"b10c";
          when x"35" => sreg <= x"b20e";
          when x"36" => sreg <= x"b382";
          when x"37" => sreg <= x"b80a";
          -- I added a few more register values to address issues related 
          -- to hues of blue or red in the frames;
          --when x"38" => sreg <= x"1300"; -- COM8 Bit[1]=1 AWB Enable; Auto White Balance (AWB)
          when others => sreg <= x"ffff";
        end case;
        
      end if;   
    end process;
    
end Behavioral_v1;

-------------------------------------------------------------------------------
-- Architecture 2 <--- used currently
-- pretty much like Arch 1, just updated so that I can easily insert register 
-- values anywhere; most these register values are based on the info here:
-- https://github.com/vogma/OV7670_ArtyA7/blob/main/OV7670_ArtyA7_srcs/rtl/common/common_pkg.vhd
-------------------------------------------------------------------------------

architecture Behavioral_v2 of ov7670_registers is

  type ROM_ARRAY_REGS_VALUES is array(0 to 128) of std_logic_vector(15 downto 0); 
  -- store register values in a signal of the above type;
  -- each entry is RegAddr + Value; 16 bits
  constant REGISTER_CONFIG_ROM : ROM_ARRAY_REGS_VALUES := (
    x"12_80", -- COM7   Reset
    x"12_80", -- COM7   Reset
    x"12_04", -- COM7   Size & RGB output
    --x"15_20", -- pclk will not toggle during horizontal blank
    x"40_10", -- x"40_d0", -- COM15 RGB565 Enabled
    x"8C_00", -- x"8C_02", -- RGB444 Disabled
    x"6b_4A", -- PLL control input clock x4
    x"3E_00", -- x"3E_12", --PCLK divider by 4
    x"11_00", -- x"11_01", x"11_80", --CLKRC internal PLL matches input clock
    x"6B_4A",
    x"0C_00", --COM3,      default settings
    x"3E_00", --COM14,     no scaling, normal pclock
    x"04_00", --COM1,      disable CCIR656
    x"3a_04", --TSLB       set correct output data sequence (magic)
    x"14_18", --COM9       MAX AGC value x4 0001_1000
    x"4F_B3", --MTX1       all of these are magical matrix coefficients
    x"50_B3", --MTX2
    x"51_00", --MTX3
    x"52_3d", --MTX4
    x"53_A7", --MTX5
    x"54_E4", --MTX6
    x"58_9E", --MTXS
    x"3D_C0", --COM13      sets gamma enable, does not preserve reserved bits, may be wrong?
    x"17_14", --HSTART     start high 8 bits
    x"18_02", --HSTOP      stop high 8 bits --these kill the odd colored line
    x"32_80", --HREF       edge offset
    x"19_03", --VSTART     start high 8 bits
    x"1A_7B", --VSTOP      stop high 8 bits
    x"03_0A", --VREF       vsync edge offset
    x"0F_4B", --x"0F_41", --COM6       reset timings
    x"1E_37", --x"1E_00", --MVFP       disable mirror / flip --might have magic value of 03
    x"33_0B", --CHLF       magic value from the internet
    x"3C_78", --COM12      no HREF when VSYNC low
    x"69_00", --GFIX       fix gain control
    x"74_00", --REG74      Digital gain control
    x"B0_84", --RSVD       magic value from the internet *required* for good color
    x"B1_0c", --ABLC1
    x"B2_0e", --RSVD       more magic internet values
    x"B3_80", --THL_ST     begin mystery scaling numbers
    x"70_3a",
    x"71_35",
    x"72_11",
    x"73_f0",
    x"a2_02", --gamma curve values
    x"7a_20",
    x"7b_10",
    x"7c_1e",
    x"7d_35",
    x"7e_5a",
    x"7f_69",
    x"80_76",
    x"81_80",
    x"82_88",
    x"83_8f",
    x"84_96",
    x"85_a3",
    x"86_af",
    x"87_c4",
    x"88_d7",
    x"89_e8", --AGC and AEC
    x"13_e0", --COM8, disable AGC / AEC
    x"00_00", --set gain reg to 0 for AGC
    x"10_00", --set ARCJ reg to 0
    x"0d_40", --magic reserved bit for COM4
    x"14_18", --COM9, 4x gain + magic bit
    x"a5_05", --BD50MAX
    x"ab_07", --DB60MAX
    x"24_95", --AGC upper limit
    x"25_33", --AGC lower limit
    x"26_e3", --AGC/AEC fast mode op region
    x"9f_78", --HAECC1
    x"a0_68", --HAECC2
    x"a1_03", --magic
    x"a6_d8", --HAECC3
    x"a7_d8", --HAECC4
    x"a8_f0", --HAECC5
    x"a9_90", --HAECC6
    x"aa_94", --HAECC7
    x"13_e5", --COM8, enable AGC / AEC
    x"69_06", --gain of RGB(manually adjusted)
    --x"1E_23", --Mirror Image
    --x"71_B5", --test pattern
    others => x"FFFF"
  );

  --signal counter : std_logic_vector(7 downto 0) := (others => '0');
  signal rom_index     : integer range 0 to 128 := 0;
  signal sreg          : std_logic_vector(15 downto 0);
  signal done          : std_logic := '0';
  
begin

  command  <= sreg;
  finished <= done;

  process(clk)
  begin
    if rising_edge(clk) then
    
      if resend = '1' then 
        rom_index <= REGISTER_CONFIG_ROM'low;
      elsif advance = '1' then
        if rom_index < REGISTER_CONFIG_ROM'high then
          rom_index <= rom_index + 1;
        end if;
      end if;
      
      if REGISTER_CONFIG_ROM(rom_index) = x"FFFF" then
        sreg <= x"FFFF";
        done <= '1';
      else 
        sreg <= REGISTER_CONFIG_ROM(rom_index);
        done <= '0';
      end if;

    end if;
  end process;
    
end Behavioral_v2;
