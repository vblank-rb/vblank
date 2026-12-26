# frozen_string_literal: true

require "test_helper"
require "play_text_game"
require VBlank.root.join("examples", "pong.rb").to_s
require VBlank.root.join("examples", "snake.rb").to_s
require VBlank.root.join("examples", "shmup.rb").to_s
require "fileutils"

# `assert_text` and `refute_text`: the words on the screen, read from the picture a player sees.
class TestPlayText < Minitest::Test
  include VBlank::Testing::Play

  def teardown
    FileUtils.rm_rf(Dir[VBlank.root.join("build/test/TestPlayText-#{name}*").to_s])
  end

  def test_painted_words_and_a_number_beside_its_label_are_found
    play PlayTextGame::PAINTED do
      wait frames: 2
      assert_text "YOU WIN"
      assert_text "you win"
      assert_text "SCORE 90"
      assert_text "PRESS START"
      assert_text "LIVES 3"
      refute_text "SCORE 9"
      press :a
      wait frames: 2
      assert_text "SCORE 100"
      refute_text "SCORE 90"
    end
  end

  def test_words_drawn_as_sprites_are_found
    play PlayTextGame::TILED do
      wait frames: 2
      assert_text "YOU WIN"
      assert_text "SCORE 90"
      assert_text "PRESS START"
      press :a
      wait frames: 2
      assert_text "SCORE 100"
    end
  end

  def test_words_in_the_background_colour_are_not_on_the_screen
    play PlayTextGame::COLOURED do
      wait frames: 2
      assert_text "PLAIN"
      refute_text "SECRET"
      assert_match(/The words "SECRET" are not on the screen/, failure_of { assert_text "SECRET" })
    end
  end

  def test_faded_and_tinted_words_are_found_until_the_screen_is_one_colour
    play PlayTextGame::COLOURED do
      press :up
      press :right
      wait frames: 2
      assert_text "PLAIN"
      press :down
      wait frames: 2
      refute_text "PLAIN"
      assert_match(/all one color\.$/, failure_of { assert_text "PLAIN" })
    end
  end

  def test_only_whole_words_are_found
    play PlayTextGame::WHOLE do
      wait frames: 2
      assert_text "WINNER"
      assert_text "TWIN"
      assert_text "SCORE"
      assert_text "YOU WON"
      assert_text "10"
      refute_text "WIN"
      refute_text "WINNE"
      refute_text "1"
      refute_text "PAUSED"
      refute_text "YOU WIN"
    end
  end

  def test_letters_a_gap_apart_read_as_one_word_and_say_so
    play PlayTextGame::WHOLE do
      wait frames: 2
      assert_text "GOAL"
      refute_text "GO"
      assert_match(/only part of a longer word, at \(8, 80\)/, failure_of { assert_text "GO" })
      assert_text "UP ON"
      refute_text "UPON"
    end
  end

  def test_words_show_on_any_colour_but_their_own
    play PlayTextGame::WHOLE do
      wait frames: 2
      assert_text "DARK"
      refute_text "GONE"
    end
  end

  def test_refuting_words_refuses_a_screen_in_blocks
    play PlayTextGame::BLOCKS do
      wait frames: 2
      assert_text "PAUSED"
      press :a
      wait frames: 2
      assert_match(/in blocks/, failure_of { refute_text "PAUSED" })
    end
  end

  def test_words_on_a_scrolled_layer_are_found_where_they_show
    play PlayTextGame::SCROLLED do
      wait frames: 2
      assert_text "NO"
      assert_text "HUD"
      hold :right, frames: 20
      wait frames: 2
      assert_text "NO"
      refute_text "NO HUD"
    end
  end

  def test_art_with_the_shape_of_a_letter_is_not_read_as_words
    play PlayTextGame::ART do
      wait frames: 2
      refute_text "I"
      refute_text "1"
      refute_text "O"
      refute_text "LL"
      message = failure_of { assert_text "START" }
      assert_match(/No words can be read on the screen/, message)
      refute_match(/ at \(/, message)
    end
  end

  def test_an_ask_that_a_drawing_can_make_is_refused
    play PlayTextGame::ART do
      wait frames: 1
      %w[- L l T .].each do |ask|
        error = assert_raises(ArgumentError) { refute_text ask }
        assert_match(/a drawing can make that shape|no letter or number/, error.message, ask)
      end
      assert_raises(ArgumentError) { assert_text "   " }
    end
  end

  def test_a_character_no_font_has_is_a_different_mistake
    play PlayTextGame::PAINTED do
      wait frames: 2
      error = assert_raises(ArgumentError) { assert_text "YOU WIN é" }
      assert_match(/No font of this game has "é"/, error.message)
      assert_match(/never show/, error.message)
    end
  end

  def test_words_on_two_rows_are_not_one_ask
    play PlayTextGame::ROWS do
      wait frames: 2
      assert_text "GAME"
      assert_text "OVER"
      assert_match(/on different rows/, failure_of { assert_text "GAME OVER" })
      refute_text "GAME OVER"
    end
  end

  def test_words_off_the_edge_are_partly_there
    play PlayTextGame::ROWS do
      wait frames: 2
      assert_match(/runs off the edge of the screen/, failure_of { assert_text "HALF GONE" })
    end
  end

  def test_words_a_camera_moved_are_found_where_they_are
    play PlayTextGame::MOVED do
      wait frames: 2
      assert_text "MOVED"
      press :right
      wait frames: 2
      assert_text "MOVED"
    end
  end

  def test_fonts_that_share_letters_and_fonts_with_no_gap
    play PlayTextGame::FONTS do
      wait frames: 2
      assert_text "HI"
      assert_text "ON"
      assert_text "42"
      refute_text "4"
    end
  end

  def test_words_under_a_sprite_or_a_line_are_partly_there
    play PlayTextGame::COVERED do
      wait frames: 2
      refute_text "HIDDEN"
      paused = failure_of { assert_text "PAUSED" }
      assert_match(/"PAUSED" is partly there, at \(40, 20\)/, paused)
      assert_match(/covered or changed/, paused)
      refuted = failure_of { refute_text "PAUSED" }
      assert_match(/"PAUSED" is partly on the screen at \(40, 20\)/, refuted)
      assert_match(/this does not pass/, refuted)
      assert_match(/partly there/, failure_of { assert_text "SCRATCH" })
    end
  end

  def test_words_in_a_font_of_pictures_are_found_through_a_fade
    play PlayTextGame::PICTURES do
      wait frames: 2
      assert_text "GO"
      press :up
      wait frames: 2
      assert_text "GO"
      press :down
      wait frames: 2
      refute_text "GO"
    end
  end

  def test_words_over_a_status_bar_are_found
    play PlayTextGame::BAR do
      wait frames: 2
      assert_text "LEVEL 2"
    end
  end

  def test_words_with_other_words_between_them_are_not_one_ask
    play PlayTextGame::BETWEEN do
      wait frames: 2
      assert_text "SCORE 0"
      assert_text "SCORE 0 LIVES 3"
      refute_text "SCORE 3"
      assert_match(/not one after the other/, failure_of { assert_text "SCORE 3" })
      refute_text "MAX 9"
      assert_text "MAX 4 9"
    end
  end

  def test_a_label_and_a_number_of_another_height_are_on_one_row
    play PlayTextGame::BETWEEN do
      wait frames: 2
      assert_text "TIME 7"
      assert_match(/"TIME 7" is on the screen/, failure_of { refute_text "TIME 7" })
    end
  end

  def test_letters_of_colors_of_their_own_say_so
    play PlayTextGame::BETWEEN do
      wait frames: 2
      assert_match(/"NOW" is partly there, at \(8, 70\): its letters are not all one color/,
                   failure_of { assert_text "NOW" })
      assert_match(/its letters are not all one color/, failure_of { refute_text "NOW" })
    end
  end

  def test_words_over_a_tiled_background_are_found
    play PlayTextGame::FIELD do
      wait frames: 2
      assert_text "SCORE 7"
      refute_text "SCORE 8"
      refute_text "PAUSED"
    end
  end

  def test_a_drawing_in_the_letters_of_a_font_the_game_does_not_write_with_is_not_read
    play PlayTextGame::DOTTED do
      wait frames: 2

      assert_text "HI"
      refute_text "42"
    end
  end

  def test_words_the_examples_do_not_show_are_not_found
    play PongGame::GAME do
      wait frames: 90
      assert_text "DIFFICULTY"
      ["ILL", "ONE", "HP:"].each { |word| refute_text word }
    end
    [Snake::GAME, Shmup::GAME].each do |game|
      play game do
        wait frames: 2
        press :start
        wait frames: 10
        assert_text "SCORE 0"
        refute_text "SCORE 800"
      end
    end
  end

  def test_a_failure_lists_the_words_on_the_screen
    play PlayTextGame::PAINTED do
      press :a
      wait frames: 2
      message = failure_of { assert_text "GAME OVER" }
      assert_match(/The words "GAME OVER" are not on the screen/, message)
      assert_match(/"SCORE 100" at \(8, 40\)/, message)
      assert_match(/"PRESS START" at \(8, 60\)/, message)
      assert_match(/"LIVES: 3" at \(8, 80\)/, message)
    end
  end

  def test_a_failure_in_a_play_has_the_report_of_the_play
    error = assert_raises(Minitest::Assertion) do
      play PlayTextGame::PAINTED do
        press :a
        assert_text "GAME OVER"
      end
    end
    assert_match(/The words on the screen:/, error.message)
    assert_match(/Steps {1,3}1 {2}press a/, error.message)
    assert_match(/Screen {2}build/, error.message)
  end

  def test_outside_a_play_it_is_refused
    error = assert_raises(ArgumentError) { assert_text "HI" }
    assert_match(/`assert_text` is a step of a play/, error.message)
  end

  # The words of the assertion that does not hold, in the block.
  private def failure_of
    yield
  rescue Minitest::Assertion => e
    e.message
  else
    flunk "The assertion was expected to fail."
  end
end
