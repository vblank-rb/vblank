# frozen_string_literal: true

require "test_helper"

# A number read from a table as the game runs has no place of its own to save. The error says
# so, names the line, and gives the fix: set a `var` from the table and keep that.
class TestSaveDataKeepingATableReadSaysWhatToWrite < Minitest::Test
  def test_the_error_says_a_table_read_and_names_the_line
    error = assert_raises(ArgumentError) do
      VBlank.game("KEEPTAB", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        totals = table :totals, [4, 9, 2]
        floor = var :floor, 1
        save_data(:game) do
          keep totals[floor]
        end
        game_loop { floor += 1 }
      end.program(console: game_console)
    end

    assert_includes error.message, "read from a table"
    assert_includes error.message, "var"
    assert_includes error.message, "#{File.basename(__FILE__)}:#{__LINE__ - 8}"
  end

  # A word with "table" in it is no table read: the advice stays the plain one.
  def test_a_symbol_with_table_in_it_gets_the_plain_advice
    error = assert_raises(ArgumentError) do
      VBlank.game("KEEPSYM", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        hearts = 3
        save_data(:game) { keep :stable }
        game_loop { hearts += 1 }
      end.program(console: game_console)
    end

    assert_includes error.message, "give it one of those"
    refute_includes error.message, "from the table"
  end
end
