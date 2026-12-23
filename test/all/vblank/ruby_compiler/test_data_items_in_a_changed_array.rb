# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A `Data` thing cannot change its fields, and an Array that game code adds to can still hold
# them: each is made as the game plays, and read where the game draws it.
class TestDataItemsInAChangedArray < Minitest::Test
  include CompiledProgram

  # A Struct or Data a game names sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  DataSpot = Data.define(:x, :y)

  def test_data_things_added_in_play_are_drawn_where_they_say
    program = compiled_program do
      screen :bitmap
      spots = Array.new(capacity: 8)
      passes = 0
      game_loop do
        passes += 1
        spots << DataSpot.new(10 * passes, 20) if spots.size < 3
        clear_screen :black
        spots.each { |s| draw_rect_at s.x, s.y, 2, 2, :red }
      end
    end
    played = game_player.run(program, frames: 6)

    red = VBlank::Graphics::Color.resolve(:red)
    [10, 20, 30].each { |x| assert_equal red, played.screen.pixel(x, 20), "a spot at #{x}" }
  end
end
