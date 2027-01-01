# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

# A ROW OF A BACKGROUND, THE TILES THAT ARE SOLID ONE AFTER ANOTHER (Runtime::Scenery#emit_map_row),
# in DOSBox's cycles.
#
# The card has no backgrounds, so there is no console's game doing the same job: the budget is what
# the processor must do for a tile of eight solid pixels, which is read which tile it is, ask
# whether it is solid, copy two words and go to the next cell, with room to see the row's end.
class TestDOSWholeTiles < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # The tiles of a screen 320 by 200 in squares of eight, a row of the picture at a time.
  TILE_ROWS = 200 * 40

  CYCLES_A_TILE_ROW = 17

  def test_a_solid_tile_of_a_row_costs_under_its_count
    profile = solid.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
                   .profile(out: StringIO.new, settle: 10, frames: 30)
    assert_equal({ 1 => 30 }, profile.passes_by_frames, "every pass takes one frame")
    share = (profile.runtime + profile.game).select { |time| time.routine.start_with?("rt_scenery_map_row") }.sum(&:share)
    cycles = share * DOSFrameCycles::PLAIN_SCREEN / TILE_ROWS

    assert_operator cycles, :>, 0, "no time was found in the rows' routine"
    assert_operator cycles, :<, CYCLES_A_TILE_ROW, "a row of a tile costs #{cycles.round(1)} cycles"
  end

  # Runs of solid tiles broken by see-through ones and by empty cells, in tiles eight and sixteen
  # pixels wide, on two maps that come round, one over the other, scrolled to every
  # column of a tile, and drawn from another list of colours. A 16-bit program finds a tile's pixels
  # in a way of its own.
  def test_rows_of_tiles_show_what_the_interpreter_shows
    [8, 16].product(%i[none sixteen_bit]).each do |side, variant|
      DOS::CheckedRun.new.run(mixed_rows(side, variant).program(console: :dos), frames: 40)
    end
  end

  private

  def solid
    VBlank.game("SOLIDROWS", consoles: %i[dos]) do
      screen :tiled
      image(:stripe, "#" => :blue, "." => :cyan) { "#.#.#.#.\n" * 8 }
      tiles :stripes, "#" => :stripe
      back = background :back, tiles: :stripes, map: ["#" * 64] * 32
      x = 0
      game_loop do
        x += 1
        back.scroll_to x, x / 3
      end
    end
  end

  def mixed_rows(side, variant)
    VBlank.game("ROWS #{side}", consoles: %i[dos], variants: { dos: variant }) do
      screen :tiled, backdrop: :gray
      colors :plain, %i[transparent red green]
      colors :other, %i[transparent blue yellow]
      places = Array.new(side * side) { |i| 1 + ((i / 3) & 1) }
      holed = places.each_with_index.map { |place, i| (i % 5) == 0 ? 0 : place }
      image :whole, width: side, height: side, colors: :plain, places: places
      image :holed, width: side, height: side, colors: :plain, places: holed
      image :nothing, width: side, height: side, colors: :plain, places: Array.new(side * side, 0)
      tiles :kinds, "W" => :whole, "H" => :holed, "." => :nothing
      wide = Array.new(32) { |r| Array.new(64) { |c| "WWWWH.WW"[(c + (r * 3)) % (8 - (r % 3))] }.join }
      short = Array.new(9) { |r| "WWWWWWWHWW"[r % 4..] + ("." * (r % 4)) }
      behind = background :behind, tiles: :kinds, map: wide
      before = background :before, tiles: :kinds, map: short
      x = 0
      game_loop do
        x += 1
        behind.scroll_to x * 5, x
        before.scroll_to 30 - (x * 7), 20 - x
        behind.draw_with :other if x == 20
      end
    end
  end
end
