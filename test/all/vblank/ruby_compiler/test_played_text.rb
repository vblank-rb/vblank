# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_reading_verbs"

# Words with a number the game changes in them (`"HP #{hp}"`, `"HP " + hp.to_s`), on the compiler. This first piece draws them
# as today's front end does (DSL::TextWithNumbers: the words as written and each number in the room `digits:` gives it), so
# the answer key is what today's front end shows pass by pass. What a String does with its letters (`size`, `==`, `upcase`)
# is refused: the letters are not known while the game is built.
class TestPlayedText < Minitest::Test
  include RubyAnswers
  include ReadingVerbsPictures

  TEXT_AREA = [8, 8, 60, 8].freeze

  # On a tiled screen the line is written in setup, and the console shows the number each frame.
  def test_words_with_a_number_the_game_changes_are_shown_on_a_tiled_screen
    game = proc do
      screen :tiled
      score = 0
      draw_text "S #{score}", 8, 8, :white
      game_loop { score += 1 }
    end
    answer = proc do
      screen :tiled
      score = 0
      draw_text "S #{score}", 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(TEXT_AREA, answer, game)
  end

  # On a painted screen the line draws each frame it is written in the game loop.
  def test_words_with_a_number_the_game_changes_are_drawn_each_pass_on_a_painted_screen
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S #{score}", 8, 8, :white, digits: 3
      end
    end
    shows_alike(TEXT_AREA, game, game)
  end

  # Today's front end cannot join words before a number's `to_s` (its String#+ asks the number for letters), so the answer
  # is the same words written with `#{}`.
  def test_words_joined_with_a_number_to_s_are_drawn_as_the_same_words_with_the_number_in_them
    answer = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S #{score}!", 8, 8, :white, digits: 2
      end
    end
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S " + score.to_s + "!", 8, 8, :white, digits: 2
      end
    end
    shows_alike(TEXT_AREA, answer, game)
  end

  def test_words_kept_in_a_local_and_joined_are_drawn
    answer = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "HP #{score}!", 8, 8, :white
      end
    end
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        label = "HP #{score}"
        draw_text label + "!", 8, 8, :white
      end
    end
    shows_alike(TEXT_AREA, answer, game)
  end

  # Words that are one of two on a test: the old front end refuses them, and so does the compiler, never showing the one
  # the walk met last.
  def test_words_picked_by_a_test_are_refused
    refused("label = \"B \#{score}\" if score > 4", /words with a number the game changes|String/, on: :compiled) do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        label = "A #{score}"
        label = "B #{score}" if score > 4
        draw_text label, 8, 8, :white
      end
    end
  end

  # --- what is refused ---

  def test_a_string_method_on_words_with_a_number_is_refused
    refused("size of words with a number", /words with a number the game changes/, on: :compiled) do
      score = 0
      shown = 0
      game_loop { score += 1; shown = "S #{score}".size }
    end
    refused("upcase of words with a number", /words with a number the game changes/, on: :compiled) do
      score = 0
      game_loop { score += 1; draw_text "s #{score}".upcase, 8, 8, :white }
    end
  end

  # Words kept in a place that outlives the pass, in a list or handed to a method of the game's own are refused.
  def test_words_kept_past_the_pass_or_in_an_array_are_refused
    refused("@label = words", /A place that holds a String and that the game changes/, on: :compiled) do
      score = 0
      @label = "S"
      game_loop { score += 1; @label = "S #{score}" }
    end
  end

  # A written-out Array holding words with a number gives them back as Ruby does.
  def test_words_in_a_written_out_array_are_drawn
    answer = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S #{score}", 8, 8, :white
      end
    end
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text ["S #{score}"].first, 8, 8, :white
      end
    end
    shows_alike(TEXT_AREA, answer, game)
  end

  def test_words_with_a_fraction_are_refused
    refused("fraction in words", /words with a number the game changes|String with/, on: :compiled) do
      x = 0.5
      game_loop { x += 0.25; draw_text "S #{x}", 8, 8, :white }
    end
  end
end
