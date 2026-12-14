# frozen_string_literal: true

require "test_helper"

# A row's `showing:` given a number is a mistake the author made at one line, so the error names it.
class TestMenuShowingANumberNamesItsLine < Minitest::Test
  def test_the_error_names_the_game_file_and_line_of_the_row
    error = assert_raises(ArgumentError) do
      VBlank.game("SHOWN", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        game_loop do
          menu(:pause, at: [8, 8]) do |m|
            m.item(["OFF", "ON"], showing: 1) { nil }
          end
        end
      end.program(console: game_console)
    end

    assert_includes error.message, "takes the variable"
    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 7}"
  end
end
