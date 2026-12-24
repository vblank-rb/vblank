# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# `draw_text` shows words read from a constant's row only where the game never writes into that
# constant: words the game puts there can be worked out from a number, and the line would show the
# number as it was.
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

  def test_words_set_in_a_field_are_refused
    assert_words_refused('BOARD.title = "S #{score}"', "BOARD.title")
  end

  def test_words_added_to_a_field_are_refused
    assert_words_refused('BOARD.title += "#{score}"', "BOARD.title")
  end

  def test_words_appended_to_a_string_in_a_row_are_refused
    assert_words_refused('BOARD.title << "#{score}"', "BOARD.title")
  end

  def test_a_row_put_in_a_hash_is_refused
    assert_words_refused('CUTS[:now] = Row.new("S #{score}")', "CUTS[:now].title")
  end

  def test_words_set_in_a_row_of_an_array_are_refused
    assert_words_refused('ROWS[0].title = "S #{score}"', "ROWS.first.title")
  end

  def test_a_row_stored_under_a_name_is_refused
    assert_words_refused('here = CUTS
      here[:now] = Row.new("S #{score}")', "here[:now].title")
  end

  def test_a_constant_the_game_only_reads_shows_its_words
    build_game('BOARD.title = "S #{score}"', "CUTS[:gba].title")
  end

  private def assert_words_refused(write, words)
    error = assert_raises(VBlank::BuildError) { build_game(write, words) }

    assert_match(/`draw_text` given words that setup works out/, error.message)
  end

  private def build_game(write, words)
    Dir.mktmpdir do |folder|
      file = File.join(folder, "words.rb")
      # A module for each test's game, so that no load declares a constant again.
      module_name = "WordsWrittenIn_#{name}"
      File.write(file, format(GAME_FILE, module_name: module_name, write: write, words: words))
      load file
      VBlank.game("WORDS", consoles: [game_console], &Object.const_get(module_name)::GAME).program(console: game_console)
    end
  end
end
