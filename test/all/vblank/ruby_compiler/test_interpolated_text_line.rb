# frozen_string_literal: true

require "test_helper"
require "stringio"

# `draw_text "SCORE #{score}", x, y, :white` with no `digits:` builds the String as Ruby does, on
# every pass, and a String made again on every pass is no mistake: the build says nothing of it.
class TestInterpolatedTextLine < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("WORDS", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end

  private def drawn_row(&game)
    screen = game_player.run(VBlank::Cartridge::EvaluatedGame.new(VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)).program,
                             frames: 4).screen
    (8...16).map { |y| (8...100).map { |x| screen.pixel(x, y) } }
  end

  def test_a_score_line_is_not_warned_of
    said = build_warnings do
      score = 0
      game_loop do
        score += 1 if pressed(:a)
        draw_text "SCORE #{score}", 8, 8, :white
      end
    end

    refute_match(/made again|made inside/, said)
  end

  def test_a_score_line_kept_in_a_local_first_is_not_warned_of
    said = build_warnings do
      score = 0
      game_loop do
        score += 1 if pressed(:a)
        words = "SCORE #{score}"
        draw_text words, 8, 8, :white
      end
    end

    refute_match(/made again|made inside/, said)
  end

  def test_the_line_draws_the_words_ruby_would_make
    as_ruby = drawn_row do
      game_loop { draw_text "SCORE 12", 8, 8, :white }
    end
    as_game = drawn_row do
      score = 10
      game_loop do
        score = 12 if score == 10
        draw_text "SCORE #{score}", 8, 8, :white
      end
    end

    assert_equal as_ruby, as_game
  end
end
