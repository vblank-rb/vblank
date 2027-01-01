# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

# What one run of a tile costs in a scrolled view on the 32-bit flat build, against the 16-bit one,
# in DOSBox's cycles (one for each instruction, as Diagnostics::DOSProfiler counts them).
#
# A run is the part of one tile a row shows: the routine that draws a row (Runtime::Scenery#emit_map_row) works out
# where the tile is and copies its pixels, once for each run, and a scrolled view does that for every row of the
# screen, so this is the hot path. The flat build works the place out in 32 bits: it widens the cell, adds the
# colours' offset, shifts a unit to bytes, and adds the row's offset and where the tiles start. Those are a few
# instructions a run more than the 16-bit build's, and the second test bounds them. The budgets are
# ours: each a tenth above what it costs now, which is room enough since DOSBox counts the same
# every time.
#
# What is counted is the work of a pass, not of a frame: a scrolled view here can take more than a
# frame a pass, and a frame's share of the time then says nothing about a run.
#
# DOSBox cannot see the 66h and 67h prefixes the extra instructions carry, or what a 486 spends on the string
# instructions' wide address, so the budgets below are DOSBox cycles only.
class TestDOSFlatSceneryRunCost < Minitest::Test
  FRAME_CYCLES = DOSFrameCycles::PLAIN_SCREEN

  # The runs a pass draws: 41 across (a tile is 8 pixels, and an offset of the scroll shows part of one more) for 200 rows.
  RUNS_A_PASS = 41 * 200

  SOLID_BOUNDS = { sixteen_bit: 20, flat: 21 }.freeze
  SEE_THROUGH_BOUNDS = { sixteen_bit: 44, flat: 50 }.freeze

  # What the flat run may cost over the 16-bit one, for the instructions that work out the place in
  # 32 bits.
  MOST_OVER_SIXTEEN_BIT = 6

  SOLID_BOUNDS.each do |memory, bound|
    define_method(:"test_a_run_of_a_solid_tile_on_the_#{memory}_build_costs_under_#{bound}_cycles") do
      cost = cycles_a_run(memory, see_through: false)

      assert_operator cost, :<, bound, "a solid run on the #{memory} build costs #{cost.round(1)} cycles"
    end
  end

  SEE_THROUGH_BOUNDS.each do |memory, bound|
    define_method(:"test_a_run_of_a_see_through_tile_on_the_#{memory}_build_costs_under_#{bound}_cycles") do
      cost = cycles_a_run(memory, see_through: true)

      assert_operator cost, :<, bound, "a see-through run on the #{memory} build costs #{cost.round(1)} cycles"
    end
  end

  def test_a_flat_run_costs_little_more_than_a_16_bit_one
    [false, true].each do |see_through|
      over = cycles_a_run(:flat, see_through: see_through) - cycles_a_run(:sixteen_bit, see_through: see_through)

      assert_operator over, :<, MOST_OVER_SIXTEEN_BIT, "a flat run costs #{over.round(1)} cycles over the 16-bit one (see-through: #{see_through})"
    end
  end

  private

  def cycles_a_run(memory, see_through:)
    (cycles_a_pass(memory, see_through, true) - cycles_a_pass(memory, see_through, false)) / RUNS_A_PASS
  end

  # +scrolling+ builds the view again every pass; the same game that holds still builds it once.
  def cycles_a_pass(memory, see_through, scrolling)
    variant = memory == :flat ? VBlank::Console::NO_VARIANT : :sixteen_bit
    profile = game(see_through, scrolling).build_rom(console: :dos, variant: variant, out: StringIO.new, err: StringIO.new, profile: false)
                                          .profile(out: StringIO.new, settle: 10, frames: 30)
    (1 - profile.idle_share) * profile.frames * FRAME_CYCLES / profile.passes
  end

  def game(see_through, scrolling)
    ink = see_through ? :transparent : :blue
    VBlank.game("RUNCOST", consoles: %i[dos]) do
      screen :tiled, backdrop: :black
      image(:stripe, "#" => :red, "." => ink) { (["#.#.#.#."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      field = background :field, tiles: :ground, map: ["#" * 64] * 32
      step = 0
      game_loop do
        step += 1
        field.scroll_to step, 0 if scrolling
      end
    end
  end
end
