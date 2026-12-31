# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "differential"
require "white_room_light_games"

# A light worked out from `frames_since_power_on`, which the screen moves on and no line of the game
# writes: the light every backend draws is the interpreter's, on each frame. Where its edge must be
# is given in numbers in
# test/interpreter/vblank/builder/test_light_reads_frame_count_interpreter.rb, and here beside the
# count the game reads.
class TestLightReadsFrameCountOnTheAdvance < Minitest::Test
  include CompiledProgram
  include Differential
  include WhiteRoomLightGames

  private def lit_room(&rest) = compiled_program(&lit_room_block(&rest))

  private def shape_on_the_count
    lit_room do |light|
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      game_loop {}
    end
  end

  # A watcher is shown each frame before the gap that works the light out for the next, so the
  # picture there is lit for the count the game's pass read.
  def test_the_edge_is_the_count_on_every_frame
    program = lit_room do |light|
      light.shape { |_row| [80, 100 + (frames_since_power_on & 63)] }
      now = 0
      game_loop { now = frames_since_power_on }
    end
    seen = []
    run = game_player
    run.each_vblank { seen << [run[:now], right_edge(run.screen)] }
    run.run(program, frames: 14)

    counts, edges = seen.drop(2).transpose
    assert_equal (counts.first..(counts.first + 11)).to_a, counts
    assert_equal counts.map { |count| 100 + count }, edges
  end

  # The first column past the lit part of line 80.
  private def right_edge(screen) = (0...240).select { |x| screen.pixel(x, 80) == Color.resolve(:white) }.max + 1

  def test_a_shape_that_reads_the_count_is_the_same_light_on_every_frame
    assert_backends_agree(shape_on_the_count, frames: 1..12)
  end

  # Read into a number of the shape's own, read by the game too, and shown at once by a pass.
  def test_other_ways_a_shape_reads_the_count
    games = {
      OWNVAR: lit_room do |light|
        light.shape do |row|
          reach = frames_since_power_on & 31
          reach + 20 - ((row - light.y).abs >> 2)
        end
        game_loop {}
      end,
      LOOPTOO: lit_room do |light|
        light.shape { |_row| 20 + (frames_since_power_on & 31) }
        now = 0
        game_loop { now = frames_since_power_on }
      end,
      SHOWNOW: lit_room do |light|
        light.shape { |_row| 20 + (frames_since_power_on & 31) }
        game_loop { light.show_now }
      end,
    }

    games.each { |name, game| assert_backends_agree(game, frames: 3..7, name: name.to_s) }
  end

  # The light's place, its radius and its darkness, given the count by the game.
  def test_a_light_given_the_count_moves_grows_and_darkens
    games = {
      PLACE: lit_room { |light| game_loop { light.move_to 60 + (frames_since_power_on & 63), 80 } },
      RADIUS: lit_room { |light| game_loop { light.radius = 20 + (frames_since_power_on & 63) } },
      DARK: lit_room { |light| game_loop { light.dark = (frames_since_power_on * 7) & 63 } },
    }

    games.each { |name, game| assert_backends_agree(game, frames: 3..7, name: name.to_s) }
  end

  # A bend's rows read the count the same way.
  def test_rows_bent_by_the_count
    program = compiled_program do
      screen :tiled
      image(:stripe, "#" => :white, "." => :blue) { (["#......."] * 8).join("\n") }
      tiles :set, "#" => :stripe
      background(:room, tiles: :set, map: ["#" * 32] * 32).scroll_each_row { |row| (row + frames_since_power_on) & 7 }
      game_loop {}
    end

    assert_backends_agree(program, frames: 3..7)
  end
end
