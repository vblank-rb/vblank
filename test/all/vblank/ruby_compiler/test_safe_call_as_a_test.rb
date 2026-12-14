# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe a game aims at, or at nothing.
SafeTestFoe = Struct.new(:x) do
  def far? = x > 12
  def bump(by) = self.x += by
end

# `receiver&.name` as the test of an `if` or `unless`, alone or joined with others by `&&`, or
# compared with a number: nothing is asked of a receiver that is nil. Held to Ruby's own answers
# (RubyAnswers).
class TestSafeCallAsATest < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SafeTestFoe"]

  def test_a_safe_call_alone_in_an_if
    agrees("if @t&.far?", reads: %i[m], passes: 9, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @t = SafeTestFoe.new(k) if k == 3
        @t = nil if k == 8
        m += 1 if @t&.far?
        m += 100 unless @t&.far?
      end
    end
  end

  def test_a_safe_call_compared_with_a_number
    agrees("if @t&.x == 5", reads: %i[m], passes: 9, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @t = SafeTestFoe.new(k) if k == 3
        @t = nil if k == 7
        if @t&.x == 5
          m += 1
        else
          m += 10
        end
      end
    end
  end

  def test_a_safe_call_joined_with_other_tests
    agrees("k > 2 && @t&.x == 5 && k < 6", reads: %i[m], passes: 9, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @t = SafeTestFoe.new(k) if k == 3
        @t = nil if k == 8
        m += 1 if k > 2 && @t&.x == 5 && k < 6
        m += 10 if k > 2 && @t&.far?
      end
    end
  end

  def test_a_safe_call_whose_arguments_do_something_runs_them_only_when_the_receiver_is_there
    agrees("@t&.bump(n += 1)", reads: %i[m n], passes: 6, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      n = 0
      game_loop do
        k += 1
        @t = SafeTestFoe.new(k) if k == 3
        m += 1 if @t&.bump(n += 1)
      end
    end
  end
end
