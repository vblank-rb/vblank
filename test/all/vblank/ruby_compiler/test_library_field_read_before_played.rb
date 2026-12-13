# frozen_string_literal: true

require "test_helper"

# A field of an object of the library (a handle `redraw_on_change` makes) that setup reads, and that
# played code changes, as the compiler left the search for a path out of the read
# (RubyCompiler::Places#read_library_field): the game builds and plays as it did when each read
# searched.
class TestLibraryFieldReadBeforePlayed < Minitest::Test
  def test_a_handle_only_a_block_below_reaches_plays_as_one_a_local_reaches
    assert_equal [1, 1], [played_y(through_block_local: false), played_y(through_block_local: true)]
  end

  private

  # The number the game ends on: its banner is drawn, and changed, from a local of the loop's block
  # or of setup.
  def played_y(through_block_local:)
    game = VBlank.game("LIBFIELD", consoles: [:gba], plain_ruby: :compiled) do
      screen :bitmap
      y = 0
      banner = redraw_on_change(:b) { y += 1 }
      holder = [banner]
      if through_block_local
        game_loop { shown = holder[0]; shown.draw; shown.changed if y == 0 }
      else
        game_loop { banner.draw; banner.changed if y == 0 }
      end
    end
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.run(game.program(console: :gba), frames: 4)
    interpreter[:y]
  end
end
