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

  # Words placed against the screen (`:center`, `:right`,
  # `within:`) are drawn as words with a room for each number, as a line with `digits:` is: the page
  # of plain Ruby shows `draw_text "HP #{hp}", :center, 10, :white`.
  def test_words_with_a_number_are_placed_by_the_screen
    game = proc do
      screen :bitmap
      hp = 3
      game_loop do
        hp += 1
        draw_text "HP #{hp}", :center, 10, :white
        draw_text "HP #{hp}", :right, 30, :white
        draw_text "HP #{hp}", :center, 50, :white, within: 10..99
      end
    end
    shows_alike([0, 10, 240, 60], game, game)
  end

  def test_words_kept_in_a_local_and_joined_are_drawn
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        label = "S #{score}"
        draw_text label + "!", 8, 8, :white
      end
    end
    shows_alike([8, 8, 40, 8], spelled_answer, game)
  end

  # Words that are one of two on a test are a place that holds one of two templates, each drawn
  # as it is where the place holds it (test_string_templates.rb).
  def test_words_picked_by_a_test_are_drawn_as_the_one_held
    agrees("label = \"B \#{score}\" if score > 4", reads: %i[score], passes: 8, on: COMPILER) do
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

  def test_a_string_method_with_no_meaning_on_the_console_is_refused
    refused("encode of text the game works out", /text the game works out/, on: :compiled) do
      score = 0
      game_loop { score += 1; draw_text "s #{score}".encode("UTF-16"), 8, 8, :white }
    end
  end

  # Words kept in a place that outlives the pass keep their numbers beside the String's number.
  def test_words_kept_past_the_pass_are_drawn
    agrees("@label = words", reads: %i[score], passes: 6, on: COMPILER) do
      screen :bitmap
      score = 0
      @label = "S"
      game_loop do
        score += 1
        draw_text @label, 8, 8, :white
        @label = "S #{score}"
      end
    end
  end

  # A written-out Array holding words with a number gives them back as Ruby does.
  def test_words_in_a_written_out_array_are_drawn
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text ["S #{score}!"].first, 8, 8, :white
      end
    end
    shows_alike([8, 8, 40, 8], spelled_answer, game)
  end

  def test_words_with_a_fraction_are_refused
    refused("fraction in words", /words with a number the game changes|String with/, on: :compiled) do
      x = 0.5
      game_loop { x += 0.25; draw_text "S #{x}", 8, 8, :white }
    end
  end

  # A place that holds true or false and then a number, put in a String, is named in the game's own
  # words and never by the compiler's class.
  def test_words_with_a_value_of_more_than_one_kind_are_refused_without_a_class_name
    refused("true then a number in words", /A String with a value of more than one kind the game works out in it/, on: :compiled) do
      m = 0
      x = true
      game_loop do
        m += 1
        x = m if m > 1
        draw_text "S #{x}", 8, 8, :white
      end
    end
    refused("no class name in the words", /\A(?:(?!VBlank::).)*\z/m, on: :compiled) do
      m = 0
      x = true
      game_loop do
        m += 1
        x = m if m > 1
        draw_text "S #{x}", 8, 8, :white
      end
    end
  end

  # --- Ruby's spacing: the words after a number move as it grows ---

  def spelled_answer
    proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S 1!", 8, 8, :white if score == 1
        draw_text "S 2!", 8, 8, :white if score == 2
        draw_text "S 3!", 8, 8, :white if score == 3
        draw_text "S 4!", 8, 8, :white if score == 4
        draw_text "S 5!", 8, 8, :white if score == 5
        draw_text "S 6!", 8, 8, :white if score == 6
        draw_text "S 7!", 8, 8, :white if score == 7
        draw_text "S 8!", 8, 8, :white if score == 8
        draw_text "S 9!", 8, 8, :white if score == 9
        draw_text "S 10!", 8, 8, :white if score == 10
        draw_text "S 11!", 8, 8, :white if score == 11
        draw_text "S 12!", 8, 8, :white if score == 12
      end
    end
  end

  def test_words_after_a_number_move_as_it_grows_as_ruby_spaces_them
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S #{score}!", 8, 8, :white
      end
    end
    shows_alike([8, 8, 40, 8], spelled_answer, game)
  end

  def test_a_number_to_s_joined_to_words_is_spaced_as_ruby_spaces_it
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S " + score.to_s + "!", 8, 8, :white
      end
    end
    shows_alike([8, 8, 40, 8], spelled_answer, game)
  end

  # `digits:` is a room for each number of the words written in the call. Text kept in a local has made its characters.
  def test_digits_given_with_text_already_made_is_refused
    refused("digits: with a local", /`digits:` given with text that is already made/, on: :compiled) do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        label = "S #{score}"
        draw_text label, 8, 8, :white, digits: 3
      end
    end
  end

  # What the spacing was before: a game that asks for the room gets it, the numbers right-aligned.
  def test_digits_keeps_each_number_in_a_room_as_the_old_front_end_draws_it
    game = proc do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "S #{score}!", 8, 8, :white, digits: 3
      end
    end
    shows_alike([8, 8, 40, 8], game, game)
  end

  def test_a_tiled_screen_keeps_the_room_of_each_number_since_each_digit_is_a_sprite
    game = proc do
      screen :tiled
      score = 0
      draw_text "S #{score}!", 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike([8, 8, 60, 8], game, game)
  end
end
