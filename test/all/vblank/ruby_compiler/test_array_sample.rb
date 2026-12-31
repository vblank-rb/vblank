# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `items.sample` in game code: one item of an Array at a place the game's random numbers pick
# (RubyCompiler::ArrayCalls#sample_of_array). That it answers as Ruby's does is in
# test_plain_ruby_answers.rb. Here the whole game is held to the same one written with `rand`, and
# the build is asked what it warns of.
class TestArraySample < Minitest::Test
  include RubyAnswers

  # The colors the screen is cleared to at the end of each of some passes.
  private def cleared_to(passes, &game)
    (1..passes).map { |ran| played_game(ran, &game).screen.pixel(0, 0) }
  end

  def test_a_sampled_color_is_the_one_rand_picks
    sampled = cleared_to(8) do
      screen :bitmap
      colors = %i[red green blue]
      game_loop { clear_screen colors.sample }
    end
    picked = cleared_to(8) do
      screen :bitmap
      colors = %i[red green blue]
      game_loop { clear_screen colors[rand(0...colors.size)] }
    end

    assert_equal picked, sampled
    assert_operator sampled.uniq.size, :>, 1
  end

  # An Array with items always has one to give.
  def test_the_build_does_not_warn_that_an_item_can_be_nil
    err = StringIO.new
    VBlank.build("SAMPLED", console: :gba, out: StringIO.new, err: err) do
      screen :bitmap
      colors = %i[red green blue]
      game_loop { clear_screen colors.sample }
    end

    refute_match(/nil/, err.string)
  end

  # `sample` of an Array whose size changes draws the number `rand` draws below that size.
  def test_an_array_whose_size_changes_draws_what_rand_draws
    grown = played_game(1) do
      items = Array.new(capacity: 9)
      drawn = Array.new(5, 0)
      after = 0
      game_loop do
        7.times { |at| items << (at * at) }
        seed 12
        5.times { |at| drawn[at] = items.sample }
        after = rand(1000)
      end
    end
    fixed = played_game(1) do
      items = [0, 1, 4, 9, 16, 25, 36]
      drawn = Array.new(5, 0)
      after = 0
      game_loop do
        seed 12
        5.times { |at| drawn[at] = items[rand(0...7)] }
        after = rand(1000)
      end
    end

    assert_equal fixed.list(:drawn), grown.list(:drawn)
    assert_equal fixed[:after], grown[:after]
  end

  def test_a_line_that_is_sample_alone_still_draws
    alone = played_game(1) do
      items = [1, 2, 3]
      after = 0
      game_loop do
        items.sample
        after = rand(1000)
      end
    end
    drawn = played_game(1) do
      after = 0
      game_loop do
        after = rand(0...3)
        after = rand(1000)
      end
    end

    assert_equal drawn[:after], alone[:after]
  end
end
