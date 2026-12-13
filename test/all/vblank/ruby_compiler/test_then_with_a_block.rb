# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `value.then { |it| ... }` gives what its block gives, the block handed the value.
class TestThenWithABlock < Minitest::Test
  include RubyAnswers

  def test_then_of_a_number_the_build_knows
    agrees("then of a known number", reads: %i[w], passes: 2) do
      w = 0
      game_loop do
        w = [3, 5, 8][1].then { |n| n.odd? ? n + 1 : n }
      end
    end
  end

  def test_then_of_a_number_the_game_works_out
    agrees("then of a worked out number", reads: %i[w], passes: 4) do
      w = 0
      n = 0
      game_loop do
        n += 1
        w = n.then { |it| (it * 3) + 1 }
      end
    end
  end

  def test_yield_self_and_then_after_then
    agrees("yield_self", reads: %i[w], passes: 3) do
      w = 0
      n = 0
      game_loop do
        n += 1
        w = n.yield_self { |it| it + 1 }.then { |it| it * 2 }
      end
    end
  end

  def test_then_through_safe_navigation_of_a_value_the_game_has
    agrees("&.then", reads: %i[w], passes: 3) do
      w = 0
      n = 0
      game_loop do
        n += 1
        w = n&.then { |it| it + 10 }
      end
    end
  end

  def test_then_with_a_test_inside_the_block_on_a_worked_out_number
    agrees("then ternary", reads: %i[a], passes: 4) do
      a = 0
      n = 0
      game_loop do
        n += 1
        a = n.then { |w| w.odd? ? w + 1 : w }
      end
    end
  end

  def test_then_with_a_test_inside_the_block_kept_in_a_local
    agrees("then into a local", reads: %i[a], passes: 4) do
      a = 0
      n = 0
      game_loop do
        n += 1
        t = n.then { |w| w.odd? ? w + 1 : w }
        a = t
      end
    end
  end
end
