# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name that holds a number, nil, true or false at different times, written as plain Ruby locals
# and held to Ruby's answer each pass. Each case is one shape the old rewrite's suite
# (test_plain_ruby.rb) tested by the name of a `var`.
class TestNumberNilAndFlagPlaces < Minitest::Test
  include RubyAnswers

  def test_nil_given_to_a_number_clears_it
    agrees("nil clears a number", reads: %i[still], passes: 4, on: COMPILER) do
      target = 5
      passes = 0
      still = 0
      game_loop do
        passes += 1
        target = nil if passes == 2
        still = passes if target
      end
    end
  end

  def test_false_given_to_a_number_is_falsy
    agrees("false is falsy", reads: %i[seen], passes: 3, on: COMPILER) do
      n = 1
      seen = 0
      game_loop do
        n = false
        seen += 1 if n
      end
    end
  end

  def test_false_is_not_nil
    agrees("nil? of false", reads: %i[was_nil], passes: 3, on: COMPILER) do
      flag = nil
      was_nil = 0
      game_loop do
        flag = false
        was_nil = 1 if flag.nil?
      end
    end
  end

  def test_nil_is_falsy_and_zero_is_truthy_where_a_number_arrives_later
    agrees("nil then 0", reads: %i[truthy unless_ran is_nil], passes: 4, on: COMPILER) do
      target = nil
      passes = 0
      truthy = 0
      unless_ran = 0
      is_nil = 0
      game_loop do
        passes += 1
        truthy = 1 if target
        unless_ran = 1 unless target
        is_nil = 1 if target.nil?
        target = 0 if passes == 2
      end
    end
  end

  def test_or_picks_the_number_or_the_other_side
    agrees("or picks", reads: %i[a b], passes: 4, on: COMPILER) do
      n = nil
      k = 0
      a = 0
      b = 0
      game_loop do
        k += 1
        n = 7 if k == 2
        a = n || 3
        b = (n && 1) || 2
      end
    end
  end

  def test_a_name_compared_with_nil
    agrees("== nil", reads: %i[a b], passes: 4, on: COMPILER) do
      n = nil
      k = 0
      a = 0
      b = 0
      game_loop do
        k += 1
        n = 7 if k == 2
        a = 1 if n == nil # rubocop:disable Style/NilComparison -- the case
        b = 1 if n != nil
      end
    end
  end

  def test_a_swap_of_a_name_that_may_hold_nil
    agrees("swap with nil", reads: %i[a b], passes: 4, on: COMPILER) do
      x = nil
      y = 5
      k = 0
      a = 0
      b = 0
      game_loop do
        k += 1
        x, y = y, x
        a = 1 if x
        b = 1 if y
      end
    end
  end

  def test_true_false_and_nil_in_turn
    agrees("flag then nil", reads: %i[seen], passes: 4, on: COMPILER) do
      flag = nil
      seen = 0
      passes = 0
      game_loop do
        seen += 1 if flag
        passes += 1
        flag = true if passes == 1
        flag = nil if passes == 2
      end
    end
  end
end
