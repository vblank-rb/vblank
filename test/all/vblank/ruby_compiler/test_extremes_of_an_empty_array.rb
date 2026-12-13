# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `min`, `max` and `minmax` of an Array that never holds anything give nil. Used as a number, that
# stops the game with Ruby's words, as it does where the Array could grow.
class TestExtremesOfAnEmptyArray < Minitest::Test
  include RubyAnswers

  def test_min_of_an_array_never_grown_is_nil_and_stops_where_used_as_a_number
    refuses_to_build("min of nothing") do
      n = 0
      xs = []
      game_loop do
        n += 1
        a = xs.min
        n += a
      end
    end
  end

  def test_minmax_of_an_array_never_grown_stops_where_a_half_is_used
    refuses_to_build("minmax of nothing") do
      n = 0
      xs = []
      game_loop do
        n += 1
        _low, high = xs.minmax
        n += high
      end
    end
  end

  # The game stops on its first pass, which a build says before the game plays.
  private def refuses_to_build(name, &game)
    error = assert_raises(VBlank::BuildError, "#{name}: it must not build") do
      played_game(3, :compiled, &game)
    end

    assert_match(/nil can't be coerced into Integer/, error.message, name)
  end

  def test_min_of_an_array_never_grown_that_is_tested_for_nil_plays_on
    agrees("min of nothing, tested", reads: %i[n], passes: 3, on: COMPILER) do
      n = 0
      xs = []
      game_loop do
        n += 1
        a = xs.min
        n += 10 if a.nil?
      end
    end
  end
end
