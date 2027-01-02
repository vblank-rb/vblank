# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

# The backdrop is not filled under a background that covers the screen (DOS::Runtime::ViewCover).
#
# The card has no backgrounds, so there is no console's game doing the same job to measure against:
# the cost test holds a covered view to most of a screen's fill less than one with a hole in it.
class TestDOSViewFill < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  STRIPE = (["#.#.#.#.", ".#.#.#.#"] * 4).join("\n").freeze
  SEE_THROUGH = (["##..##..", "..##..##"] * 4).join("\n").freeze
  BLOCK = Array.new(16) { |row| ("####...." * 4)[row % 8, 16] }.join("\n").freeze

  # A screen filled with the backdrop is 16,000 double words, one instruction each.
  MOST_OF_A_FILL = 12_000

  def test_a_solid_background_over_the_screen_saves_the_fill
    solid = cycles_a_pass(["c" * 64] * 32)
    holed = cycles_a_pass((["c" * 64] * 31) + [("c" * 63) + "e"])

    assert_operator holed - solid, :>, MOST_OF_A_FILL, "solid #{solid}, holed #{holed}"
  end

  # The sky covers the screen, then stops covering it: a map with a hole, a see-through tile set, a
  # hide, a box. The backdrop is red, so a fill left out where it is needed shows.
  def test_the_backdrop_comes_back_where_the_cover_is_lost
    [VBlank::Console::NO_VARIANT, :sixteen_bit].each do |variant|
      DOS::CheckedRun.new.run(cover_lost_program(variant), frames: 20)
    end
  end

  # A background covers only while it is the one up: here its scene gives way to one whose own
  # background has holes, which show the last picture where the backdrop is not filled.
  def test_the_backdrop_comes_back_in_a_scene_without_the_cover
    DOS::CheckedRun.new.run(program_of_two_scenes, frames: 12)
  end

  private

  def program_of_two_scenes
    VBlank.game("SKYSCENE", consoles: %i[dos]) do
      screen :tiled, backdrop: :red
      image(:stripe, "#" => :blue, "." => :cyan) { STRIPE }
      tiles :sky_tiles, "c" => :stripe
      step = 0
      mode = 0
      scene(:covered) { background :sky, tiles: :sky_tiles, map: ["c" * 64] * 32 }
      scene(:open) do
        holes = background :holes, tiles: :sky_tiles, map: ["c  c" * 16] * 32
        holes.scroll_to step * 3, step
      end
      game_loop do
        step += 1
        case mode
        when 0 then call :covered
        when 1 then call :open
        end
        mode = 1 if step == 5
      end
    end.program(console: :dos, variant: VBlank::Console::NO_VARIANT)
  end

  def cycles_a_pass(map)
    rom = game_with(map).build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    profile = rom.profile(out: StringIO.new, settle: 10, frames: 30)
    assert_equal({ 1 => 30 }, profile.passes_by_frames, "every pass takes one frame")
    ((1 - profile.idle_share) * DOSFrameCycles::PLAIN_SCREEN).round
  end

  def game_with(map)
    VBlank.game("SKYFILL", consoles: %i[dos]) do
      screen :tiled, backdrop: :red
      image(:stripe, "#" => :blue, "." => :cyan) { STRIPE }
      image(:edge, "#" => :green, "." => :transparent) { SEE_THROUGH }
      tiles :sky_tiles, "c" => :stripe, "e" => :edge
      sky = background :sky, tiles: :sky_tiles, map: map
      step = 0
      game_loop do
        step += 1
        sky.scroll_to step & 15, 0
      end
    end
  end

  def cover_lost_program(variant)
    far_cells = variant != :sixteen_bit
    VBlank.game("SKYLOST", consoles: %i[dos]) do
      screen :tiled, backdrop: :red
      image(:stripe, "#" => :blue, "." => :cyan) { STRIPE }
      image(:edge, "#" => :green, "." => :transparent) { SEE_THROUGH }
      image(:block, "#" => :white, "." => :transparent) { BLOCK }
      image(:nothing, "." => :transparent) { (["........"] * 8).join("\n") }
      tiles :sky_tiles, "c" => :stripe, "e" => :edge, "n" => :nothing
      one = ["c" * 64] * 32
      holed = Array.new(32) { |r| r % 4 == 1 ? "c" * 10 + " " + "c" * 53 : "c" * 64 }
      sky = background :sky, tiles: :sky_tiles, map: { one: one, two: one.reverse, holed: holed }
      # A map past the first 64K of the art, which a 16-bit program cannot hold: over the sky and
      # showing nothing.
      background :far, tiles: :sky_tiles, map: [" " * 190] * 190 if far_cells
      sprite :block, at: [90, 60]
      step = 0
      game_loop do
        step += 1
        sky.scroll_to step * 3, step
        sky.show_map :holed if step == 2
        sky.show_map :one if step == 3
        sky.set_tile 6, 3, "e" if step == 4
        sky.hide if step == 6
        sky.show if step == 8
        sky.show_map :two if step == 10
        sky.show_only_inside 30, 20, 200, 100 if step == 12
        sky.show_everywhere if step == 14
        pixelate 4 if step == 16
        pixelate 1 if step == 17
        sky.set_tile 20, 4, "n" if step == 18
      end
    end.program(console: :dos, variant: variant)
  end
end
