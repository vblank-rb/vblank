# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that puts words on the screen as it is made.
class OnceTextWords
  def initialize(game)
    game.draw_text "AB", 0, 0, :white
  end
end

# Words on a tiled screen are sprites that the console draws again each pass, from a flag the game
# keeps. A part the game makes on the first pass of a scene (`once`, `||=`) draws them under a test
# that holds on that pass only, so they show for one pass, and each console shows that pass
# differently. The build refuses it, naming the line, and the text written in the scene's body or
# above the loop still shows for as long as the scene runs.
class TestTextMadeOnceInAScene < Minitest::Test
  include RubyAnswers

  PHRASE = /first pass only/

  def test_a_part_made_with_or_equals_that_draws_text_is_refused
    refused("@words ||= OnceTextWords.new(self) in a scene", PHRASE) do
      screen :tiled
      state = 0
      m = 0
      scene(:title) do
        @words ||= OnceTextWords.new(self)
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_a_part_kept_in_a_local_with_or_equals_that_draws_text_is_refused
    refused("words = (@words ||= OnceTextWords.new(self))", PHRASE) do
      screen :tiled
      state = 0
      m = 0
      scene(:title) do
        words = (@words ||= OnceTextWords.new(self))
        m += 1 if words
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_a_part_made_by_once_that_draws_text_is_refused
    refused("once { OnceTextWords.new(self) } in a scene", PHRASE) do
      screen :tiled
      state = 0
      m = 0
      scene(:title) do
        once { OnceTextWords.new(self) }
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_a_once_that_draws_text_itself_is_refused
    refused("once { draw_text ... } in a scene", PHRASE) do
      screen :tiled
      state = 0
      m = 0
      scene(:title) do
        once { draw_text "AB", 0, 0, :white }
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_the_refusal_names_the_line_and_the_fix
    error = assert_raises(StandardError) do
      built_program(:compiled) do
        screen :tiled
        state = 0
        m = 0
        scene(:title) do
          @words ||= OnceTextWords.new(self)
          m += 1
          state = 1 if m > 2
        end
        scene(:play) { m += 100 }
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
        end
      end
    end

    assert_match(/test_text_made_once_in_a_scene\.rb:\d+/, error.message)
    assert_match(/To fix this/, error.message)
  end

  # What is allowed: the words written in the scene's body, which shows for as long as the scene
  # runs.
  def test_text_written_in_the_scene_body_keeps_its_answers_and_shows_on_each_console
    agrees("draw_text in a scene body", reads: %i[m], passes: 4, on: COMPILER) do
      screen :tiled
      state = 0
      m = 0
      scene(:title) do
        draw_text "AB", 0, 0, :white
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end

    assert_operator text_pixels_after(4) { draw_text "AB", 0, 0, :white }, :>, 0
  end

  # A sprite the game names with the glyphs' prefix is a sprite, not text.
  def test_a_sprite_named_like_a_glyph_in_a_once_is_not_refused
    built_program(:compiled) do
      screen :tiled
      image(:__hud_art, "#" => :red) { "####\n" * 4 }
      state = 0
      m = 0
      scene(:title) do
        once { sprite :__hud_art, at: [10, 10] }
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  # What is allowed: a part made above the loop, which draws its words where they stay.
  def test_a_part_made_above_the_loop_shows_its_words_on_each_console
    assert_operator text_pixels_after(4) { OnceTextWords.new(self) }, :>, 0
  end

  # The white pixels of the top left corner after +passes+ passes of a tiled game that runs the
  # scene :title, whose words are made by the block.
  private def text_pixels_after(passes, &words)
    game = VBlank.game("WORDS", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      state = 0
      m = 0
      instance_eval(&words)
      scene(:title) do
        m += 1
        state = 1 if m > 100
      end
      scene(:play) { m += 100 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
    program = game.checked_program(err: StringIO.new, for_computer: false, console: game_console)
    screen = game_player.run(program, frames: passes + framework_drawing_lag).screen
    (0...8).sum { |y| (0...16).count { |x| screen.pixel(x, y) != 0 } }
  end
end
