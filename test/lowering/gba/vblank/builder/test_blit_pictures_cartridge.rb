# frozen_string_literal: true

require "test_helper"
require "differential"

# What a `blit` puts on the Advance's screen, read in the emulator and held pixel for pixel to the
# interpreter. The cartridge draws every picture of a kind with one routine (a DMA copy a row for a
# solid picture, a list of pixels for a see-through one), so these draw many kinds of picture, over
# every edge, in one game.
class TestBlitPicturesCartridge < Minitest::Test
  include Differential

  # Places a picture 5 wide and 4 tall is wholly on, across each edge and corner of, or wholly off
  # the screen, and the ends of what a number holds.
  PLACES = [[10, 10], [-2, 30], [237, 30], [40, -2], [40, 158], [-3, -2], [238, 158], [-20, 50], [240, 50],
            [50, -4], [50, 160], [2_147_483_600, 60], [-2_147_483_648, 60], [60, 2_147_483_600]].freeze

  # +pictures:+ declares :solid and :holed before the block's game.
  private def program_of(screen_options = {}, pictures: false, &body)
    b = Builder.new
    b.instance_eval do
      screen :bitmap, **screen_options
      clear_screen :gray
    end
    declare_pictures(b) if pictures
    b.instance_eval(&body)
    b.finalize_program
    b.program
  end

  # Five colors a row, so a wrong offset shows. The see-through one has holes at both ends of rows
  # and a whole row of them.
  private def declare_pictures(game)
    game.image :solid, width: 5, height: 4,
                       data: (0...20).map { |i| %i[red green blue white yellow][(i + (i / 5)) % 5] }
    holed = %i[_ red green blue _  white _ _ _ yellow  _ _ _ _ _  red _ blue _ green]
    game.image :holed, width: 5, height: 4, transparent: true,
                       data: holed.map { |color| color == :_ ? :transparent : color }
  end

  def test_a_solid_and_a_see_through_picture_over_every_edge
    program = program_of(pictures: true) do
      # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
      # which is the second one the builder is given.
      nudge = var :nudge, 0
      PLACES.each do |x, y|
        blit :solid, nudge + x, nudge + y
        blit :holed, nudge + x, nudge + y + 6
      end
    end
    assert_backends_agree(program, name: "BLITEDGE")
  end

  # Too tall for its drawn pixels to be listed, so it is read pixel by pixel even where it fits.
  def test_a_see_through_picture_as_tall_as_the_screen
    program = program_of do
      image :pole, width: 2, height: 150, transparent: true,
                   data: (0...300).map { |i| i % 3 == 0 ? :transparent : %i[red green blue][i % 7 % 3] }
      # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
      # which is the second one the builder is given.
      x = var :x, 30
      blit :pole, x, 4
      blit :pole, x + 10, -9
    end
    assert_backends_agree(program, name: "BLITTALL")
  end

  def test_a_blit_of_a_list_of_pictures
    program = program_of do
      %i[red green blue].each do |color|
        image color, width: 4, height: 4, data: [color, color, :white, color] * 4
        image :"holed_#{color}", width: 4, height: 4, transparent: true,
                                 data: [:transparent, :white, color, :transparent] * 4
      end
      5.times do |k|
        # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
        # which is the second one the builder is given.
        n = var :"n#{k}", k - 1
        x = var :"x#{k}", 10 + (k * 8)
        blit %i[red green blue], x, 10, showing: n
        blit %i[holed_red holed_green holed_blue], x, 20, showing: n
        blit %i[red holed_green blue], x, 30, showing: n
        blit %i[red green blue], x - 40, 40, showing: n
      end
    end
    assert_backends_agree(program, name: "BLITLIST")
  end

  def test_a_blit_in_a_routine_and_inside_an_area
    program = program_of(pictures: true) do
      # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
      # which is the second one the builder is given.
      x = var :x, 18
      func :stamp do
        blit :solid, x, 21
        blit :holed, x + 40, 21
      end
      call :stamp
      inside(100, 50, 9, 3) do
        blit :solid, x + 79, 49
        blit :holed, x + 86, 51
      end
      call :stamp
    end
    assert_backends_agree(program, name: "BLITAREA")
  end

  # The tear-free screen takes a column it can prove even and a picture an even number wide. An area
  # with odd edges leaves a single pixel at each end of a row.
  def test_the_tear_free_screen_over_every_edge_and_in_an_area_with_odd_edges
    program = program_of({ tear_free: true }) do
      image :band, width: 6, height: 3, data: %i[red green blue white yellow cyan] * 3
      image :other, width: 6, height: 3, data: %i[white yellow cyan red green blue] * 3
      # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
      # which is the second one the builder is given.
      n = var :n, 1
      half = var :half, 0
      clear_screen :gray
      [[10, 10], [-4, 30], [236, 30], [40, -2], [40, 158], [-10, 50], [240, 50], [2_147_483_600, 60]].each do |x, y|
        blit :band, (half * 2) + x, y
      end
      blit %i[band other], half * 2, 70, showing: n
      inside(101, 90, 9, 5) do
        blit :band, (half * 2) + 100, 89
        blit :band, (half * 2) + 106, 92
      end
      wait_vblank
    end
    assert_backends_agree(program, name: "BLITFLIP")
  end

  def test_big_pixels_over_every_edge
    program = program_of({ pixel_size: 2 }, pictures: true) do
      # `var`: a plain number needs a write in a loop, and a `game_loop` is refused in this block,
      # which is the second one the builder is given.
      nudge = var :nudge, 0
      [[5, 5], [-2, 20], [117, 20], [30, -2], [30, 78], [-3, -2], [-20, 50], [120, 50]].each do |x, y|
        blit :solid, nudge + x, nudge + y
        blit :holed, nudge + x, nudge + y + 6
      end
    end
    assert_backends_agree(program, name: "BLITBIG")
  end

  def test_a_background_of_tiles_with_holes
    program = program_of do
      image :brick, "#" => :red, "-" => :white do
        "####\n#--#\n#--#\n####"
      end
      image :ring, "#" => :blue, "." => :transparent do
        ".##.\n#..#\n#..#\n.##."
      end
      tiles :set, "B" => :brick, "o" => :ring
      background :board, tiles: :set, map: ["Bo o", "oB B", "BBoo"]
    end
    assert_backends_agree(program, name: "BLITTILE")
  end
end
