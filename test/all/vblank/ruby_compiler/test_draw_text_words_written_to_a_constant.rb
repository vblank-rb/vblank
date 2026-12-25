# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# `draw_text` draws words read from a constant's row as Ruby holds them: what setup put there before
# the line, a number in them as it was then.
class TestDrawTextWordsWrittenToAConstant < Minitest::Test
  # The game's constants must take a write, and a constant a test file declares is frozen for
  # Ractors. So each game is a file of its own, loaded by the test.
  runs_on_the_main_ractor!

  # The file of one game: its constants' module, the line that writes, and the words shown.
  GAME_FILE = <<~'RUBY'
    module %<module_name>s
      Row = Struct.new(:title)
      BOARD = Row.new(+"SCORE")
      CUTS = { gba: Row.new("SUPER") }
      ROWS = [Row.new("SUPER")]
      GAME = proc do
        screen :tiled
        score = 3
        %<write>s
        draw_text %<words>s, 8, 8, :white
        game_loop { score += 1 }
      end
    end
  RUBY

  def test_words_set_in_a_field_show_as_ruby_holds_them
    assert_words_shown("S 3", 'BOARD.title = "S #{score}"', "BOARD.title")
  end

  def test_words_added_to_a_field_show_as_ruby_holds_them
    assert_words_shown("SCORE3", 'BOARD.title += "#{score}"', "BOARD.title")
  end

  def test_words_appended_to_a_string_in_a_row_show_as_ruby_holds_them
    assert_words_shown("SCORE3", 'BOARD.title << "#{score}"', "BOARD.title")
  end

  def test_a_row_put_in_a_hash_shows_as_ruby_holds_it
    assert_words_shown("S 3", 'CUTS[:now] = Row.new("S #{score}")', "CUTS[:now].title")
  end

  def test_words_set_in_a_row_of_an_array_show_as_ruby_holds_them
    assert_words_shown("S 3", 'ROWS[0].title = "S #{score}"', "ROWS.first.title")
  end

  def test_a_row_stored_under_a_name_shows_as_ruby_holds_it
    assert_words_shown("S 3", 'here = CUTS
      here[:now] = Row.new("S #{score}")', "here[:now].title")
  end

  def test_a_row_setup_does_not_write_shows_its_words
    assert_words_shown("SUPER", 'BOARD.title = "S #{score}"', "CUTS[:gba].title")
  end

  private def assert_words_shown(words, write, read)
    shown = words_area(build_game(write, read))
    assert_equal words_area(build_game("", words.inspect)), shown, "must draw #{words}"
  end

  # What the words' part of the screen holds once a few passes have run.
  private def words_area(program)
    player = game_player.run(program, frames: 4)
    Array.new(8) { |row| Array.new(56) { |column| player.screen.pixel(8 + column, 8 + row) } }
  end

  private def build_game(write, words)
    Dir.mktmpdir do |folder|
      file = File.join(folder, "words.rb")
      # A module for each game, so that no load declares a constant again.
      module_name = "WordsWrittenIn_#{name}_#{@built = @built.to_i + 1}"
      File.write(file, format(GAME_FILE, module_name: module_name, write: write, words: words))
      load file
      VBlank.game("WORDS", consoles: [game_console], &Object.const_get(module_name)::GAME).program(console: game_console)
    end
  end
end
