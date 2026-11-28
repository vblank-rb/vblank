# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Errors in per-frame code on the plain Ruby compiler: a `raise`, and an error Ruby itself raises
# as a line runs, stop the game on the pass the line runs, with Ruby's words and the line, on
# every lowering (IR::Nodes::Stop). The passes before it play as Ruby plays them.
class TestErrors < Minitest::Test
  include RubyAnswers

  def test_a_raise_under_a_test_stops_the_game_when_the_test_holds
    stops("raise when n reaches 3", /test_errors\.rb:\d+: too far \(RuntimeError\)/, passes: 4, on: COMPILER) do
      n = 0
      game_loop do
        n += 1
        raise "too far" if n > 2
      end
    end
  end

  def test_a_raise_that_never_runs_plays_on
    agrees("raise under a test never met", reads: %i[n], passes: 3, on: COMPILER) do
      n = 0
      game_loop do
        n += 1
        raise ArgumentError, "negative" if n.negative?
      end
    end
  end

  def test_a_raise_of_a_class_names_it
    stops("raise ArgumentError, words", /negative \(ArgumentError\)/, passes: 3, on: COMPILER) do
      n = 1
      game_loop do
        n -= 1
        raise ArgumentError, "negative" if n.negative?
      end
    end
  end

  def test_a_method_on_nil_stops_with_rubys_no_method_error
    stops("nil.step", /undefined method 'step' for nil \(NoMethodError\)/, passes: 2, on: COMPILER) do
      thing = nil
      n = 0
      game_loop do
        n += 1
        thing.step if n > 1
      end
    end
  end
end
