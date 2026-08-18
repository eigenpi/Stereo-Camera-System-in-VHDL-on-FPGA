-------------------------------------------------------------------------------
-- Disparity Calculation Technique 1: Sum of Absolute Difference (SAD)
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Explanation of the main generic parameters 
--
-- MAXOFFSET 
-- defines the largest horizontal disparity (d) that the algorithm will search;
-- d = MINOFFSET, MINOFFSET+1, ..., MAXOFFSET
-- for example, if MINOFFSET = 1 and MAXOFFSET = 31, we evaluate:
-- d = 1,2,3, ...,31 and choose the disparity d with the smallest SAD 
-- for pixel where currently the WINDOW is centered;
--
-- PAR_DISP <--- parameter to increase amount of parallelism if FPGA resources allow it!
--the disparity algorithm evaluates every possible disparity:
--d = MINOFFSET, MINOFFSET + 1, ..., MAXOFFSET
--For each disparity, it computes a SAD cost and keeps the smallest one.
--The simplest implementation looks like this:
--for d = MINOFFSET, ..., MAXOFFSET
--    compute SAD(d)
--    if SAD(d) < best
--        best = SAD(d)
--Only one disparity is evaluated per clock iteration.
--That corresponds to PAR_DISP = 1 <--- keeps the combinational cost low
-- if this fits comfortably in your FPGA device, try PAR_DISP = 2,3,4 next before changing anything else
--For PAR_DISP > 1
--Instead of evaluating one disparity each cycle, we evaluate several in parallel.
--For example, if say PAR_DISP = 4
--Then, in Cycle 1, we do calculations for four different values of d:
--d = 1,2,3,4
--followed then in Cycle 2 by calculations for next four different values of d:
--d = 5,6,7,8
--and so on. You get the idea.
--
--TEXTURE_THR <--- implements a Check #1; cheap 5-point texture threshold
--has nothing to do with disparity directly;
--Instead, it asks: "Is there enough texture around this pixel to make a reliable match?"
--This texture test is only a low-contrast rejection heuristic.
--It does not compare the best and second-best disparity costs and therefore
--is not a true uniqueness test. A textured repetitive pattern can still pass
--this test while producing an ambiguous disparity.
--We implement a very cheap 5-point texture test to keep the FPGA usage small;
--We examine:
-- center, left, right, top, bottom
--and compute texture = max(...) - min(...)
--then, if texture < TEXTURE_THR, we immediately declare "This region is too flat"
--and write Black instead of attempting disparity calculation;
--This trick helps us with situations like these:
-- Suppose you have a completely white wall.
-- Every disparity (distance value) produces almost the same SAD.
-- There is no unique answer.
-- So, instead of producing garbage disparities, we output Black.
--If TEXTURE_THR is too large: 
-- Many pixels become black.
-- Only strong edges survive.
-- Exactly the "edge detector" appearance.
--If TEXTURE_THR is too small
-- Almost everything gets matched.
-- You obtain: more filled objects, but, more noisy disparity
--
--BESTCOST_THR <--- implements a Check #2; simple best_sad threshold instead of uniqueness
--This parameter helps me to answer the question: "Is the best SAD small enough to be believable?"
-- BESTCOST_THR is an absolute matching-cost test. It answers whether the
-- smallest SAD is sufficiently small, but it does not determine whether that
-- SAD is significantly better than the second-smallest SAD.
--In our calculations we will use: best_sad 
--which is minimum SAD over all disparities within [d_MIN=MINOFFSET, d_MAX=MAXOFFSET] or d = {MINOFFSET, MINOFFSET+1, ..., MAXOFFSET}
--If best_sad > BESTCOST_THR
--we conclude "No disparity matches well enough" and output Black instead for thatcurrent pixel;
--So, BESTCOST_THR controls whether the resulting match is believable
--smaller BESTCOST_THR --> more pixels rejected --> Cleaner but more black
--Insights:
-- the maximum possible SAD is: 15 x 3 x 3=135
-- because each 4-bit absolute difference is at most 15 and our window is 3x3
-- the rule of thumb is that valaues for BESTCOST_THR (for the 3×3 window):
-- 30 is strict;
-- 60 is moderate;
-- 100 is permissive;
-- anything above 135 disables this check #2 and basically all pixels are permited
--
-- NOTE:
-- If the above two checks are too tough/restrictive, then 
-- we get a behaviour where: object interiors are black and edges colored;
-- That is because:
-- Edges and textured regions usually have distinctive neighborhoods, so
-- one disparity is more likely to produce a clearly better matching cost.
-- Flat or repetitive regions may produce similar costs for many disparities,
-- making the selected disparity unreliable ---> so they pass both checks
-- Object interiors often have: weak texture, repetitive intensity, 
-- ambiguous or repetitive local appearance ---> so they fail one of the 
-- two threshold-checks and become black.
--
-- If you play and change the values of these parameters, make sure that:
-- WINDOW_SIZE must be odd
-- WINDOW_SIZE <= HEIGHT
-- RADIUS + MAXOFFSET < WIDTH
-- PAR_DISP must be >= 1
--
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- OTHER NOTES:
-------------------------------------------------------------------------------
-- (1) BUFFER MEMORY INTERFACE ASSUMPTION
-------------------------------------------------------------------------------
-- The left and right frame buffers are assumed to have one CLK_MAIN
-- cycle of synchronous read latency:
--   cycle N:     this entity places an address on left_addr/right_addr
--   cycle N + 1: the corresponding pixel appears on left_in/right_in
--
-- Therefore, every address-generation state is followed by a capture state:
--   S_PRELOAD_ADDR ---> S_PRELOAD_CAP
--   S_REFILL_ADDR  ---> S_REFILL_CAP
--
-- If the frame-buffer latency changes, additional wait/capture states must be added.
--
-------------------------------------------------------------------------------
-- (2) VERTICAL SHIFT SIGN CONVENTION
-------------------------------------------------------------------------------
-- For a left-image pixel on row y, the corresponding right-image pixel
-- is fetched from:
--   right_row = clip(y + right_dy_shift, 0, HEIGHT - 1)
--
-- Thus:
--   positive right_dy_shift -> fetch a lower row from the right image
--   negative right_dy_shift -> fetch a higher row from the right image
--
-- Rows outside the image are replicated by clipping to row 0 or row HEIGHT - 1.
--
-------------------------------------------------------------------------------
-- (3) Circular row-cache organization, shown for WINDOW_SIZE = 3
-------------------------------------------------------------------------------
--
--                 column 0                         column WIDTH-1
--                    |                                   |
-- physical row y-1   |===================================|
-- physical row y     |===================================|  <- window center
-- physical row y+1   |===================================|
--
-- Each cached row contains WIDTH pixels.
--
-- The cache contains WINDOW_SIZE complete rows, not merely a 3x3 patch.
-- A 3x3 SAD patch is selected from these cached rows around cur_col.
--
-- Cache slot mapping:
--
--   cache_slot = physical_row mod WINDOW_SIZE
--
-- As processing moves downward, the newly required bottom row overwrites
-- the oldest row in the same modulo-selected cache slot.
-------------------------------------------------------------------------------


library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--NOTES:
--Reasonably good sets of params:
--WINDOW_SIZE =   3    5 <--- width of left side w/o output map 
--MAXOFFSET =    31   31,51
--PAR_DISP =      4    1
--TEXTURE_THR =   1    1
--BESTCOST_THR = 40  125 

entity disparity_calculator_SAD is
  generic (
    WINDOW_SIZE     : positive := 3; -- Patch size around "current" processed pixel;
    WIDTH           : positive := 320; -- Frame size from camera WIDTH x HEIGHT 
    HEIGHT          : positive := 240;
    MINOFFSET       : positive := 1;
    -- Largest horizontal disparity searched. Larger disparities generally
    -- correspond to closer objects, but increase computation and require
    -- a wider invalid border at the left side of the disparity image.
    -- A value of 31 is reasonable to not lose too much to the left of the resulting map.
    MAXOFFSET       : positive := 31; 
    -- Number of candidate disparities whose SAD costs are evaluated
    -- in parallel during one S_EVAL_GROUP iteration.
    -- 1 does only one SAD calculation in one cycle; 4 does four SAD calcs in parallel.
    PAR_DISP        : positive := 4; 
    -- Controls whether a pixel is worth matching;
    -- larger TEXTURE_THR --> many pixels become Black and the algorithm
    -- behaves more like an edge-detector (with edges color coded based 
    -- on distance from cameras); 
    TEXTURE_THR     : positive := 1; 
    -- Controls whether the resulting match is believable;
    -- smaller BESTCOST_THR --> more pixels rejected --> cleaner but more Black
    -- If you increase WINDOW_SIZE, max possible cost increases and BESTCOST_THR should be changed too.
    BESTCOST_THR    : positive := 40 
  );
  port (
    CLK_MAIN        : in std_logic;
    
    -- pixel data from buffers 1 and 2; images from the two cameras;
    left_in         : in std_logic_vector(3 downto 0);
    right_in        : in std_logic_vector(3 downto 0);
    
    -- signed runtime vertical shift for the right image;
    -- two's-complement;width 6 gives range about -32 .. +31;
    -- this number is generated manually by the user, via pressing
    -- push buttons KEY1 and KEY2 of DE1-SoC board; 
    right_dy_shift  : in  std_logic_vector(5 downto 0); -- generated by img_rectification_counter design entity;
    
    left_addr       : out std_logic_vector(16 downto 0);
    right_addr      : out std_logic_vector(16 downto 0);

    -- disparity; will be written to buffer 3;
    dOUT            : out std_logic_vector(11 downto 0);
    dOUT_addr       : out std_logic_vector(16 downto 0);
    wr_en           : out std_logic;
    -- average; will be written to buffer 4;
    avg_out         : out std_logic_vector(3 downto 0);
    avg_addr        : out std_logic_vector(16 downto 0);
    avg_wr_en       : out std_logic
  );
end disparity_calculator_SAD;

architecture rtl of disparity_calculator_SAD is

  -----------------------------------------------------------------------------
  -- Helper functions
  -----------------------------------------------------------------------------
  -- compute absolute difference
  function abs_diff_4b(
    a : std_logic_vector(3 downto 0);
    b : std_logic_vector(3 downto 0)
  ) return natural is
    variable ai : natural;
    variable bi : natural;
  begin
    ai := to_integer(unsigned(a));
    bi := to_integer(unsigned(b));
    if ai >= bi then
      return ai - bi;
    else
      return bi - ai;
    end if;
  end function;

  -- compute average
  function avg_4b(
    a : std_logic_vector(3 downto 0);
    b : std_logic_vector(3 downto 0)
  ) return std_logic_vector is
    variable sum_v : unsigned(4 downto 0);
  begin
    sum_v := ('0' & unsigned(a)) + ('0' & unsigned(b));
    return std_logic_vector(sum_v(4 downto 1));
  end function;

  -- convert disparity to RGB444 format
  function disp8_to_rgb444(disp : natural) return std_logic_vector is
    variable x : natural range 0 to 255;
    variable r, g, b : natural range 0 to 15;
  begin
    if disp > 255 then
      x := 255;
    else
      x := disp;
    end if;

    if x < 64 then
      r := 0; g := x / 4; b := 15;
    elsif x < 128 then
      r := 0; g := 15; b := 15 - ((x - 64) / 4);
    elsif x < 192 then
      r := (x - 128) / 4; g := 15; b := 0;
    else
      r := 15; g := 15 - ((x - 192) / 4); b := 0;
    end if;

    return std_logic_vector(to_unsigned(r, 4)) &
           std_logic_vector(to_unsigned(g, 4)) &
           std_logic_vector(to_unsigned(b, 4));
  end function;

  -- utility
  function clip_row(row_in : integer; height_in : integer) return integer is
  begin
    if row_in < 0 then
      return 0;
    elsif row_in > height_in - 1 then
      return height_in - 1;
    else
      return row_in;
    end if;
  end function;

  -----------------------------------------------------------------------------
  -- Constants, types, state, and internal signals
  -----------------------------------------------------------------------------
  constant RADIUS  : natural := WINDOW_SIZE / 2;
  constant SAD_MAX : natural := 15 * WINDOW_SIZE * WINDOW_SIZE;

  subtype pixel_t is std_logic_vector(3 downto 0);
  type line_t  is array (0 to WIDTH - 1) of pixel_t;
  type cache_t is array (0 to WINDOW_SIZE - 1) of line_t;
  signal left_cache  : cache_t; -- buffer cache of a number of rows from image from camera 1 equal to window/patch size
  signal right_cache : cache_t;

  type state_t is ( -- States of the main state machine
    S_PRELOAD_ADDR,
    S_PRELOAD_CAP,
    S_PREP_PIXEL,
    S_EVAL_GROUP,
    S_ADVANCE_PIXEL,
    S_REFILL_ADDR,
    S_REFILL_CAP
  );

  signal state : state_t := S_PRELOAD_ADDR;

  signal preload_row : integer range 0 to HEIGHT - 1 := 0;
  signal preload_col : integer range 0 to WIDTH - 1 := 0;

  signal cur_row : integer range 0 to HEIGHT - 1 := 0;
  signal cur_col : integer range 0 to WIDTH - 1 := 0;

  signal disp_group_start : integer range MINOFFSET to MAXOFFSET := MINOFFSET;
  signal best_disp        : integer range MINOFFSET to MAXOFFSET := MINOFFSET;
  signal best_sad         : integer range 0 to SAD_MAX := SAD_MAX; -- is the minimum SAD over all disparities;

  signal left_addr_r  : std_logic_vector(16 downto 0) := (others => '0');
  signal right_addr_r : std_logic_vector(16 downto 0) := (others => '0');

  signal dOUT_r      : std_logic_vector(11 downto 0) := (others => '0');
  signal dOUT_addr_r : std_logic_vector(16 downto 0) := (others => '0');
  signal wr_en_r     : std_logic := '0';

  signal avg_out_r   : std_logic_vector(3 downto 0) := (others => '0');
  signal avg_addr_r  : std_logic_vector(16 downto 0) := (others => '0');
  signal avg_wr_en_r : std_logic := '0';

begin

  left_addr  <= left_addr_r;
  right_addr <= right_addr_r;
  dOUT       <= dOUT_r;
  dOUT_addr  <= dOUT_addr_r;
  wr_en      <= wr_en_r;
  avg_out    <= avg_out_r;
  avg_addr   <= avg_addr_r;
  avg_wr_en  <= avg_wr_en_r;

  process(CLK_MAIN)
    type sad_arr_t is array (0 to PAR_DISP - 1) of integer range 0 to SAD_MAX;
    variable sad_v             : sad_arr_t;
    variable group_best_sad_v  : integer range 0 to SAD_MAX;
    variable group_best_disp_v : integer range MINOFFSET to MAXOFFSET;
    variable final_best_sad_v  : integer range 0 to SAD_MAX;
    variable final_best_disp_v : integer range MINOFFSET to MAXOFFSET;
    variable d                 : integer;
    variable wx                : integer;
    variable wy                : integer;
    variable lx                : integer;
    variable ly                : integer;
    variable rx                : integer;
    variable slot_idx          : integer;
    variable phys_row          : integer;
    variable disp_norm         : integer;
    variable center_v          : integer;
    variable left_v            : integer;
    variable right_v           : integer;
    variable top_v             : integer;
    variable bottom_v          : integer;
    variable tex_min           : integer;
    variable tex_max           : integer;
    variable right_fetch_row   : integer;
    variable right_dy_shift_i  : integer;
  begin
    if rising_edge(CLK_MAIN) then
      -- Default both frame-buffer write enables low. States that produce a valid
      -- output override the corresponding assignment below, creating a one-cycle
      -- write-enable pulse.
      wr_en_r     <= '0';
      avg_wr_en_r <= '0';
      right_dy_shift_i := to_integer(signed(right_dy_shift));

      case state is

        --Generate memory addresses to fill the row cache before disparity computation begins;
        --in this state, we:
        -- generate read addresses for the left frame buffer
        -- generate read addresses for the right frame buffer
        -- account for the current right_dy_shift
        -- request pixels from external memory
        when S_PRELOAD_ADDR =>
          left_addr_r <= std_logic_vector(to_unsigned(preload_row * WIDTH + preload_col, left_addr_r'length));
          right_fetch_row := clip_row(preload_row + right_dy_shift_i, HEIGHT);
          right_addr_r <= std_logic_vector(to_unsigned(right_fetch_row * WIDTH + preload_col, right_addr_r'length));

          state <= S_PRELOAD_CAP;

        --Capture the pixels returned from memory buffers into the row cache;
        --in this state, we:
        -- receives left pixel
        -- receives right pixel
        -- store them into the cache
        -- advance preload counters
        when S_PRELOAD_CAP =>
          left_cache(preload_row mod WINDOW_SIZE)(preload_col)  <= left_in;
          right_cache(preload_row mod WINDOW_SIZE)(preload_col) <= right_in;

          avg_out_r   <= avg_4b(left_in, right_in);
          avg_addr_r  <= std_logic_vector(to_unsigned(preload_row * WIDTH + preload_col, avg_addr_r'length));
          avg_wr_en_r <= '1';

          if preload_col = WIDTH - 1 then
            preload_col <= 0;
            if preload_row = WINDOW_SIZE - 1 then
              cur_row <= 0;
              cur_col <= 0;
              state   <= S_PREP_PIXEL; 
            else
              preload_row <= preload_row + 1;
              state <= S_PRELOAD_ADDR; -- go back to previous state to calc next address
            end if;
          else
            preload_col <= preload_col + 1;
            state <= S_PRELOAD_ADDR;
          end if;

        --Prepare everything needed to compute disparity for one output pixel;
        -- Prepare the current output pixel:
        --  set its output-buffer address;
        --  reject image-border pixels that cannot support a complete SAD window;
        --  calculate the cheap five-point texture range;
        --  reject low-texture pixels;
        --  initialize the disparity search state for accepted pixels.
        --When we perform the quick texture check:
        --If the texture is insufficient, texture < TEXTURE_THR
        --we skip directly toward producing a Black output pixel
        --Otherwise, we prepares to evaluate disparities.      
        when S_PREP_PIXEL =>
          dOUT_addr_r <= std_logic_vector(to_unsigned(cur_row * WIDTH + cur_col, dOUT_addr_r'length));

          -- The left invalid border is wider than the right invalid border because
          -- right-image samples are accessed at x - disparity. To support the largest
          -- disparity and the left side of the SAD window, cur_col must satisfy:
          --   cur_col >= MAXOFFSET + RADIUS
          -- The right side only requires enough room for the SAD-window radius:
          --   cur_col <= WIDTH - 1 - RADIUS
          if (cur_row < integer(RADIUS)) or
             (cur_row > integer(HEIGHT - 1 - RADIUS)) or
             (cur_col < integer(RADIUS + MAXOFFSET)) or
             (cur_col > integer(WIDTH - 1 - RADIUS)) then
            dOUT_r  <= (others => '0');
            wr_en_r <= '1';
            state   <= S_ADVANCE_PIXEL;
          else
            center_v := to_integer(unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col)));
            left_v   := to_integer(unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col - 1)));
            right_v  := to_integer(unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col + 1)));
            top_v    := to_integer(unsigned(left_cache((cur_row - 1) mod WINDOW_SIZE)(cur_col)));
            bottom_v := to_integer(unsigned(left_cache((cur_row + 1) mod WINDOW_SIZE)(cur_col)));

            tex_min := center_v;
            tex_max := center_v;

            if left_v < tex_min then tex_min := left_v; end if;
            if right_v < tex_min then tex_min := right_v; end if;
            if top_v < tex_min then tex_min := top_v; end if;
            if bottom_v < tex_min then tex_min := bottom_v; end if;

            if left_v > tex_max then tex_max := left_v; end if;
            if right_v > tex_max then tex_max := right_v; end if;
            if top_v > tex_max then tex_max := top_v; end if;
            if bottom_v > tex_max then tex_max := bottom_v; end if;

            if (tex_max - tex_min) < TEXTURE_THR then
              dOUT_r  <= (others => '0'); -- we write Black to this pixel as it does not have enough texture;
              wr_en_r <= '1';
              state   <= S_ADVANCE_PIXEL;
            else 
              -- otherwise, we will do the search among all disparities 
              -- within [d_MIN=MINOFFSET, d_MAX=MAXOFFSET] or d = {MINOFFSET, MINOFFSET+1, ..., MAXOFFSET}
              disp_group_start <= MINOFFSET;
              best_disp        <= MINOFFSET;
              best_sad         <= SAD_MAX;
              state            <= S_EVAL_GROUP;
            end if;
          end if;

        --Evaluate one group of disparities; this is the heart of the disparity calculation algorithm;
        --we evaluate PAR_DISP disparities simultaneously, for increased performance if FPGA resources allow it
        --For each disparity:
        -- compute the SAD over the window
        -- compare against current best SAD
        --Then update: best_sad, best_disp if needed.
        --This State loops back to itself if there are still more disparities to test.
        --Otherwise, all disparities have been searched.
        --Produce the final disparity value.
        --At this point we know: best disparity, best SAD
        --Now, decide whether the match is acceptable.
        --We do the check: 
        -- best_sad <= BESTCOST_THR
        --If pass, then: convert disparity to RGB444 color, write disparity into output frame buffer
        --Otherwise, output Black
        when S_EVAL_GROUP =>
          -- Clear SAD accumulators for this group of PAR_DISP disparities.
          for d in 0 to PAR_DISP - 1 loop
            sad_v(d) := 0;
          end loop;

          -- Compute SAD for every valid disparity in the current group.
          for wy in 0 to WINDOW_SIZE - 1 loop
            ly       := cur_row + wy - integer(RADIUS);
            slot_idx := ly mod WINDOW_SIZE;

            for wx in 0 to WINDOW_SIZE - 1 loop
              lx := cur_col + wx - integer(RADIUS);

              for d in 0 to PAR_DISP - 1 loop
                if (disp_group_start + d) <= MAXOFFSET then
                  rx := lx - (disp_group_start + d);

                  sad_v(d) := sad_v(d) +
                    abs_diff_4b(
                      left_cache(slot_idx)(lx),
                      right_cache(slot_idx)(rx)
                    );
                end if;
              end loop;
            end loop;
          end loop;

          -- Find the best disparity inside this group.
          group_best_sad_v  := SAD_MAX;
          group_best_disp_v := best_disp;

          for d in 0 to PAR_DISP - 1 loop
            if (disp_group_start + d) <= MAXOFFSET then
              if sad_v(d) < group_best_sad_v then
                group_best_sad_v  := sad_v(d);
                group_best_disp_v := disp_group_start + d;
              end if;
            end if;
          end loop;

          -- Combine the winner from previous disparity groups with the winner from
          -- the current group using variables. Variables take effect immediately
          -- within this process execution, unlike signal assignments, which update
          -- only after the process suspends. This ensures that a winning disparity
          -- from the final group participates in thresholding and color generation.
          final_best_sad_v  := best_sad;
          final_best_disp_v := best_disp;

          if group_best_sad_v < final_best_sad_v then
            final_best_sad_v  := group_best_sad_v;
            final_best_disp_v := group_best_disp_v;
          end if;

          best_sad  <= final_best_sad_v;
          best_disp <= final_best_disp_v;

          -- If this was the final disparity group, generate the result.
          if (disp_group_start + PAR_DISP) > MAXOFFSET then

            if final_best_sad_v > BESTCOST_THR then
              dOUT_r <= (others => '0');
            else
              if MAXOFFSET = MINOFFSET then
                disp_norm := 255;
              else
                disp_norm :=
                  ((final_best_disp_v - MINOFFSET) * 255) /
                  (MAXOFFSET - MINOFFSET);
              end if;

              if disp_norm < 0 then
                disp_norm := 0;
              elsif disp_norm > 255 then
                disp_norm := 255;
              end if;

              dOUT_r <= disp8_to_rgb444(disp_norm);
            end if;

            wr_en_r <= '1';
            state   <= S_ADVANCE_PIXEL;

          else
            disp_group_start <= disp_group_start + PAR_DISP;
            state            <= S_EVAL_GROUP;
          end if;        

        -- The preceding state generated dOUT_r, dOUT_addr_r, and the one-cycle
        -- wr_en_r pulse. This state advances the raster coordinates and decides
        -- whether to process another column, refill the row cache, or restart
        -- processing for the next frame.
        when S_ADVANCE_PIXEL =>
          if cur_col = WIDTH - 1 then
            cur_col <= 0;
            if cur_row = HEIGHT - 1 then
              preload_row <= 0;
              preload_col <= 0;
              state <= S_PRELOAD_ADDR;
            else
              cur_row <= cur_row + 1;

              -- cur_row still has the old value in this clock cycle.
              -- Refill only after the initially preloaded rows are no longer
              -- sufficient for the next output row.
              if (cur_row >= integer(RADIUS)) and
                 ((cur_row + integer(RADIUS) + 1) < HEIGHT) then
                preload_col <= 0;
                state <= S_REFILL_ADDR;
              else
                state <= S_PREP_PIXEL;
              end if;
            end if;
          else
            cur_col <= cur_col + 1;
            state <= S_PREP_PIXEL;
          end if;

        --Prepare the cache for the next image row.
        --After an entire output row has been processed, the cache must "slide" downward.
        --Instead of reloading everything, only one new row needs to be fetched.
        --Here, we compute addresses of the next image row; also, include the vertical correction
        when S_REFILL_ADDR =>
          -- cur_row has already advanced to the next output row.
          -- Load the new bottom row needed by its matching window.
          phys_row := cur_row + integer(RADIUS);
          left_addr_r <= std_logic_vector(to_unsigned(phys_row * WIDTH + preload_col, left_addr_r'length));

          right_fetch_row := clip_row(phys_row + right_dy_shift_i, HEIGHT);
          right_addr_r <= std_logic_vector(to_unsigned(right_fetch_row * WIDTH + preload_col, right_addr_r'length));

          state <= S_REFILL_CAP;

        -- Capture one returned left/right pixel into the circular row-cache
        -- slot selected by phys_row mod WINDOW_SIZE. 
        -- Also write the aligned left/right average pixel. 
        -- Continue until the complete new row has been loaded.
        when S_REFILL_CAP =>
          phys_row := cur_row + integer(RADIUS);
          left_cache(phys_row mod WINDOW_SIZE)(preload_col)  <= left_in;
          right_cache(phys_row mod WINDOW_SIZE)(preload_col) <= right_in;

          avg_out_r   <= avg_4b(left_in, right_in);
          avg_addr_r  <= std_logic_vector(to_unsigned(phys_row * WIDTH + preload_col, avg_addr_r'length));
          avg_wr_en_r <= '1';

          if preload_col = WIDTH - 1 then
            preload_col <= 0;
            state <= S_PREP_PIXEL;
          else
            preload_col <= preload_col + 1;
            state <= S_REFILL_ADDR;
          end if;

      end case;
    end if;
  end process;

end rtl;
