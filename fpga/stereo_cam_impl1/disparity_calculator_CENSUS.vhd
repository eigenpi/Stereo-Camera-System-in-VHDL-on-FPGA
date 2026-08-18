-------------------------------------------------------------------------------
-- Disparity Calculation Technique 2: Census
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Disparity calculator using the Census transform and Hamming distance
--
-- It is designed to be used as a drop-in interface replacement for 
-- the other entity: disparity_calculator_SAD.
--
-- The interpretation of BESTCOST_THR is different:
--   > SAD version:    BESTCOST_THR = maximum accepted SAD value
--   > Census version: BESTCOST_THR = maximum accepted Hamming distance
--
-- For WINDOW_SIZE = 3, the Census descriptor contains 8 bits, so the
-- Hamming cost is in the range 0 .. 8. A practical starting value is 2..4.
--
-- The design retains the same efficient architecture as the SAD architecture:
--   > WINDOW_SIZE complete rows are held in circular left/right caches;
--   > PAR_DISP candidate disparities are evaluated in parallel;
--   > only one new source row is fetched when the matching window advances;
--   > external frame buffers are assumed to have one CLK_MAIN cycle of synchronous read latency.
--
-- Census descriptor convention
-- ----------------------------
-- For every neighbor in the WINDOW_SIZE x WINDOW_SIZE patch, except the
-- center pixel, one descriptor bit is formed:
--
--   bit = '1' when neighbor < center, otherwise bit = '0'
--
-- The matching cost for disparity d is the Hamming distance between the
-- left and right Census descriptors: the number of descriptor bits that
-- differ. The code computes this distance directly, without explicitly
-- storing the descriptors.
--
-- Vertical-shift convention
-- -------------------------
-- For left-image row y, the right-image row fetched into the aligned cache is:
--
--   right_row = clip(y + right_dy_shift, 0, HEIGHT - 1)
--
-- A positive shift therefore fetches a lower row from the right image.
-------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--NOTES:
--Reasonably good sets of params:
--WINDOW_SIZE =   3    5 <--- width of left side w/o output map 
--MAXOFFSET =    31   31
--PAR_DISP =      4    1
--TEXTURE_THR =   1    1
--BESTCOST_THR =  2   12 

entity disparity_calculator_CENSUS is
  generic (
    WINDOW_SIZE     : positive := 3;
    WIDTH           : positive := 320;
    HEIGHT          : positive := 240;
    MINOFFSET       : positive := 1;
    MAXOFFSET       : positive := 31;
    PAR_DISP        : positive := 4;
    TEXTURE_THR     : positive := 1;
    -- Maximum accepted Census/Hamming cost. For WINDOW_SIZE=3 the cost
    -- range is 0..8; 3 is a reasonable initial value.
    BESTCOST_THR    : positive := 2
  );
  port (
    CLK_MAIN        : in  std_logic;

    -- Pixel data returned by left and right frame buffers.
    left_in         : in  std_logic_vector(3 downto 0);
    right_in        : in  std_logic_vector(3 downto 0);

    -- Signed two's-complement vertical correction for the right image.
    right_dy_shift  : in  std_logic_vector(5 downto 0);

    -- Read addresses for left and right frame buffers.
    left_addr       : out std_logic_vector(16 downto 0);
    right_addr      : out std_logic_vector(16 downto 0);

    -- RGB444 disparity output written to frame buffer 3.
    dOUT            : out std_logic_vector(11 downto 0);
    dOUT_addr       : out std_logic_vector(16 downto 0);
    wr_en           : out std_logic;

    -- Four-bit aligned left/right average written to frame buffer 4.
    avg_out         : out std_logic_vector(3 downto 0);
    avg_addr        : out std_logic_vector(16 downto 0);
    avg_wr_en       : out std_logic
  );
end disparity_calculator_CENSUS;

architecture rtl of disparity_calculator_CENSUS is

  -----------------------------------------------------------------------------
  -- Helper functions
  -----------------------------------------------------------------------------

  function avg_4b(
    a : std_logic_vector(3 downto 0);
    b : std_logic_vector(3 downto 0)
  ) return std_logic_vector is
    variable sum_v : unsigned(4 downto 0);
  begin
    sum_v := ('0' & unsigned(a)) + ('0' & unsigned(b));
    return std_logic_vector(sum_v(4 downto 1));
  end function;

  function disp8_to_rgb444(disp : natural) return std_logic_vector is
    variable x       : natural;
    variable r, g, b : natural range 0 to 15;
  begin
    if disp > 255 then
      x := 255;
    else
      x := disp;
    end if;

    if x < 64 then
      r := 0;
      g := x / 4;
      b := 15;
    elsif x < 128 then
      r := 0;
      g := 15;
      b := 15 - ((x - 64) / 4);
    elsif x < 192 then
      r := (x - 128) / 4;
      g := 15;
      b := 0;
    else
      r := 15;
      g := 15 - ((x - 192) / 4);
      b := 0;
    end if;

    return std_logic_vector(to_unsigned(r, 4)) &
           std_logic_vector(to_unsigned(g, 4)) &
           std_logic_vector(to_unsigned(b, 4));
  end function;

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
  -- Constants, cache types, state, and internal signals
  -----------------------------------------------------------------------------

  constant RADIUS      : natural := WINDOW_SIZE / 2;
  constant CENSUS_BITS : natural := WINDOW_SIZE * WINDOW_SIZE - 1;
  constant COST_MAX    : natural := CENSUS_BITS;

  subtype pixel_t is std_logic_vector(3 downto 0);
  type line_t  is array (0 to WIDTH - 1) of pixel_t;
  type cache_t is array (0 to WINDOW_SIZE - 1) of line_t;

  signal left_cache  : cache_t;
  signal right_cache : cache_t;

  type state_t is (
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
  signal best_cost        : integer range 0 to COST_MAX := COST_MAX;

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

  dOUT      <= dOUT_r;
  dOUT_addr <= dOUT_addr_r;
  wr_en     <= wr_en_r;

  avg_out   <= avg_out_r;
  avg_addr  <= avg_addr_r;
  avg_wr_en <= avg_wr_en_r;

  process(CLK_MAIN)
    type cost_arr_t is array (0 to PAR_DISP - 1)
      of integer range 0 to COST_MAX;
    type pixel_int_arr_t is array (0 to PAR_DISP - 1)
      of integer range 0 to 15;

    variable cost_v             : cost_arr_t;
    variable right_center_v     : pixel_int_arr_t;
    variable group_best_cost_v  : integer range 0 to COST_MAX;
    variable group_best_disp_v  : integer range MINOFFSET to MAXOFFSET;
    variable final_best_cost_v  : integer range 0 to COST_MAX;
    variable final_best_disp_v  : integer range MINOFFSET to MAXOFFSET;

    variable d                  : integer;
    variable wx                 : integer;
    variable wy                 : integer;
    variable lx                 : integer;
    variable ly                 : integer;
    variable rx                 : integer;
    variable slot_idx           : integer;
    variable phys_row           : integer;
    variable disp_norm          : integer;

    variable left_center_v      : integer range 0 to 15;
    variable left_neighbor_v    : integer range 0 to 15;
    variable right_neighbor_v   : integer range 0 to 15;
    variable left_census_bit_v  : boolean;
    variable right_census_bit_v : boolean;

    variable center_v           : integer;
    variable left_v             : integer;
    variable right_v            : integer;
    variable top_v              : integer;
    variable bottom_v           : integer;
    variable tex_min            : integer;
    variable tex_max            : integer;

    variable right_fetch_row    : integer;
    variable right_dy_shift_i   : integer;
  begin
    if rising_edge(CLK_MAIN) then
      -- Defaults create one-cycle write-enable pulses when states below
      -- override them with '1'.
      wr_en_r     <= '0';
      avg_wr_en_r <= '0';

      right_dy_shift_i := to_integer(signed(right_dy_shift));

      case state is

        -----------------------------------------------------------------------
        -- S_PRELOAD_ADDR: issue addresses for initial row-cache loading
        --
        -- Before disparity processing can begin, the design must load
        -- WINDOW_SIZE complete rows from both input frame buffers into the
        -- left and right circular row caches.
        -----------------------------------------------------------------------
        when S_PRELOAD_ADDR =>
          left_addr_r <= std_logic_vector(
            to_unsigned(
              preload_row * WIDTH + preload_col,
              left_addr_r'length
            )
          );

          right_fetch_row := clip_row(
            preload_row + right_dy_shift_i,
            HEIGHT
          );

          right_addr_r <= std_logic_vector(
            to_unsigned(
              right_fetch_row * WIDTH + preload_col,
              right_addr_r'length
            )
          );

          state <= S_PRELOAD_CAP;

        -----------------------------------------------------------------------
        -- S_PRELOAD_CAP: capture one pixel of the initial cache contents
        --
        -- This state captures the left and right pixels requested during the
        -- preceding S_PRELOAD_ADDR state.
        -----------------------------------------------------------------------
        when S_PRELOAD_CAP =>
          left_cache(preload_row mod WINDOW_SIZE)(preload_col) <= left_in;
          right_cache(preload_row mod WINDOW_SIZE)(preload_col) <= right_in;

          avg_out_r   <= avg_4b(left_in, right_in);
          avg_addr_r  <= std_logic_vector(
            to_unsigned(
              preload_row * WIDTH + preload_col,
              avg_addr_r'length
            )
          );
          avg_wr_en_r <= '1';

          if preload_col = WIDTH - 1 then
            preload_col <= 0;

            if preload_row = WINDOW_SIZE - 1 then
              cur_row <= 0;
              cur_col <= 0;
              state   <= S_PREP_PIXEL;
            else
              preload_row <= preload_row + 1;
              state       <= S_PRELOAD_ADDR;
            end if;
          else
            preload_col <= preload_col + 1;
            state       <= S_PRELOAD_ADDR;
          end if;

        -----------------------------------------------------------------------
        -- S_PREP_PIXEL: prepare and validate one output pixel
        -----------------------------------------------------------------------
        when S_PREP_PIXEL =>
          dOUT_addr_r <= std_logic_vector(
            to_unsigned(
              cur_row * WIDTH + cur_col,
              dOUT_addr_r'length
            )
          );

          -- The left border must accommodate both MAXOFFSET and the patch
          -- radius because right-image samples use x - disparity.
          if (cur_row < integer(RADIUS)) or
             (cur_row > integer(HEIGHT - 1 - RADIUS)) or
             (cur_col < integer(RADIUS + MAXOFFSET)) or
             (cur_col > integer(WIDTH - 1 - RADIUS)) then
            dOUT_r  <= (others => '0');
            wr_en_r <= '1';
            state   <= S_ADVANCE_PIXEL;
          else
            -- Cheap five-point texture range computed from the left image.
            center_v := to_integer(
              unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col))
            );
            left_v := to_integer(
              unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col - 1))
            );
            right_v := to_integer(
              unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col + 1))
            );
            top_v := to_integer(
              unsigned(left_cache((cur_row - 1) mod WINDOW_SIZE)(cur_col))
            );
            bottom_v := to_integer(
              unsigned(left_cache((cur_row + 1) mod WINDOW_SIZE)(cur_col))
            );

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
              dOUT_r  <= (others => '0');
              wr_en_r <= '1';
              state   <= S_ADVANCE_PIXEL;
            else
              disp_group_start <= MINOFFSET;
              best_disp        <= MINOFFSET;
              best_cost        <= COST_MAX;
              state            <= S_EVAL_GROUP;
            end if;
          end if;

        -----------------------------------------------------------------------
        -- S_EVAL_GROUP: evaluate one parallel group of Census disparities
        -----------------------------------------------------------------------
        when S_EVAL_GROUP =>
          left_center_v := to_integer(
            unsigned(left_cache(cur_row mod WINDOW_SIZE)(cur_col))
          );

          -- Initialize this group's costs and right-image center values.
          for d in 0 to PAR_DISP - 1 loop
            cost_v(d)         := 0;
            right_center_v(d) := 0;

            if (disp_group_start + d) <= MAXOFFSET then
              right_center_v(d) := to_integer(
                unsigned(
                  right_cache(cur_row mod WINDOW_SIZE)
                             (cur_col - (disp_group_start + d))
                )
              );
            end if;
          end loop;

          -- Directly accumulate Hamming distances; no descriptor registers
          -- are required.
          for wy in 0 to WINDOW_SIZE - 1 loop
            ly       := cur_row + wy - integer(RADIUS);
            slot_idx := ly mod WINDOW_SIZE;

            for wx in 0 to WINDOW_SIZE - 1 loop
              -- Exclude the center pixel from the Census descriptor.
              if not ((wy = integer(RADIUS)) and
                      (wx = integer(RADIUS))) then
                lx := cur_col + wx - integer(RADIUS);

                left_neighbor_v := to_integer(
                  unsigned(left_cache(slot_idx)(lx))
                );
                left_census_bit_v := left_neighbor_v < left_center_v;

                for d in 0 to PAR_DISP - 1 loop
                  if (disp_group_start + d) <= MAXOFFSET then
                    rx := lx - (disp_group_start + d);

                    right_neighbor_v := to_integer(
                      unsigned(right_cache(slot_idx)(rx))
                    );
                    right_census_bit_v :=
                      right_neighbor_v < right_center_v(d);

                    if left_census_bit_v /= right_census_bit_v then
                      cost_v(d) := cost_v(d) + 1;
                    end if;
                  end if;
                end loop;
              end if;
            end loop;
          end loop;

          -- Find the best candidate inside the current parallel group.
          group_best_cost_v := COST_MAX;
          group_best_disp_v := best_disp;

          for d in 0 to PAR_DISP - 1 loop
            if (disp_group_start + d) <= MAXOFFSET then
              if cost_v(d) < group_best_cost_v then
                group_best_cost_v := cost_v(d);
                group_best_disp_v := disp_group_start + d;
              end if;
            end if;
          end loop;

          -- Merge this group's winner with the winner from previous groups.
          -- Variables are used so a winner in the final group is immediately
          -- available for thresholding and color generation in this cycle.
          final_best_cost_v := best_cost;
          final_best_disp_v := best_disp;

          if group_best_cost_v < final_best_cost_v then
            final_best_cost_v := group_best_cost_v;
            final_best_disp_v := group_best_disp_v;
          end if;

          best_cost <= final_best_cost_v;
          best_disp <= final_best_disp_v;

          if (disp_group_start + PAR_DISP) > MAXOFFSET then
            -- Absolute Hamming-cost rejection. This is not a uniqueness test;
            -- it does not compare the best and second-best candidates.
            if final_best_cost_v > BESTCOST_THR then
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

        -----------------------------------------------------------------------
        -- S_ADVANCE_PIXEL: advance the output raster scan
        --
        -- The preceding S_PREP_PIXEL or S_EVAL_GROUP state has already:
        --   o assigned the output pixel value to dOUT_r;
        --   o assigned its frame-buffer address to dOUT_addr_r;
        --   o generated the one-clock wr_en_r pulse.
        -- This state does not calculate or write another disparity value.
        -- Its role is to advance the processing coordinates and determine
        -- which operation must occur next.
        -----------------------------------------------------------------------
        when S_ADVANCE_PIXEL =>
          if cur_col = WIDTH - 1 then
            cur_col <= 0;

            if cur_row = HEIGHT - 1 then
              -- Restart by reloading the first WINDOW_SIZE rows. This also
              -- refreshes the caches from the newest camera-frame contents.
              preload_row <= 0;
              preload_col <= 0;
              state       <= S_PRELOAD_ADDR;
            else
              cur_row <= cur_row + 1;

              -- cur_row still contains the old value during this process
              -- execution. Refill only when the next output row requires a
              -- new bottom source row.
              if (cur_row >= integer(RADIUS)) and
                 ((cur_row + integer(RADIUS) + 1) < HEIGHT) then
                preload_col <= 0;
                state       <= S_REFILL_ADDR;
              else
                state <= S_PREP_PIXEL;
              end if;
            end if;
          else
            cur_col <= cur_col + 1;
            state   <= S_PREP_PIXEL;
          end if;

        -----------------------------------------------------------------------
        -- S_REFILL_ADDR: request one new bottom row for the circular caches
        -----------------------------------------------------------------------
        when S_REFILL_ADDR =>
          -- cur_row has already advanced to the next output row.
          phys_row := cur_row + integer(RADIUS);

          left_addr_r <= std_logic_vector(
            to_unsigned(
              phys_row * WIDTH + preload_col,
              left_addr_r'length
            )
          );

          right_fetch_row := clip_row(
            phys_row + right_dy_shift_i,
            HEIGHT
          );

          right_addr_r <= std_logic_vector(
            to_unsigned(
              right_fetch_row * WIDTH + preload_col,
              right_addr_r'length
            )
          );

          state <= S_REFILL_CAP;

        -----------------------------------------------------------------------
        -- S_REFILL_CAP: capture one pixel of the new cache row
        --
        -- This state captures the pixels requested during the preceding
        -- S_REFILL_ADDR state.
        -----------------------------------------------------------------------
        when S_REFILL_CAP =>
          phys_row := cur_row + integer(RADIUS);

          left_cache(phys_row mod WINDOW_SIZE)(preload_col) <= left_in;
          right_cache(phys_row mod WINDOW_SIZE)(preload_col) <= right_in;

          avg_out_r   <= avg_4b(left_in, right_in);
          avg_addr_r  <= std_logic_vector(
            to_unsigned(
              phys_row * WIDTH + preload_col,
              avg_addr_r'length
            )
          );
          avg_wr_en_r <= '1';

          if preload_col = WIDTH - 1 then
            preload_col <= 0;
            state       <= S_PREP_PIXEL;
          else
            preload_col <= preload_col + 1;
            state       <= S_REFILL_ADDR;
          end if;

      end case;
    end if;
  end process;

end rtl;
