# frozen_string_literal: true

require "test_helper"

# A `keep` of a number worked out from others is the author's mistake at one line.
class TestSaveDataKeepingAWorkedOutNumberNamesItsLine < Minitest::Test
  def test_the_error_names_the_game_file_and_line_of_the_keep
    error = assert_raises(ArgumentError) do
      VBlank.game("KEEPSUM", consoles: [game_console]) do
        screen :bitmap
        # var: two plain numbers add up to a plain 4 up here, a mistake told in other words.
        hearts = var :hearts, 3
        coins = var :coins, 1
        save_data(:game) do
          keep hearts + coins
        end
        game_loop { hearts += 1 }
      end.program(console: game_console)
    end

    assert_includes error.message, "worked out from other things"
    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 7}"
  end
end
