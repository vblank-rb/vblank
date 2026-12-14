# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `<=>` where a side is a place that holds a number or a Symbol: nil where it holds the Symbol.
class TestSpaceshipOfPlacesWithOtherKinds < Minitest::Test
  include RubyAnswers

  def test_spaceship_symbol_item
    agrees("<=> symbol item", reads: %i[s t], passes: 6, on: COMPILER) do
      s = 0
      t = 0
      k = 0
      xs = [3, :a, 1]
      game_loop do
        r = (k <=> xs[k % 3])
        s += 1 if r.nil?
        t += r if r
        k += 1
      end
    end
  end

  def test_spaceship_of_a_kept_number_or_symbol
    agrees("2 <=> v", reads: %i[s t], passes: 6, on: COMPILER) do
      s = 0
      t = 0
      k = 0
      game_loop do
        v = k.even? ? :a : 4
        r = (2 <=> v)
        s += 1 if r.nil?
        t += r if r
        k += 1
      end
    end
  end
  # A place that started as a number is given the nil of `<=>` and read after the pass.
  def test_spaceship_nil_written_to_a_place_that_started_as_a_number
    agrees("r given nil by <=>", reads: %i[r], passes: 2, on: COMPILER) do
      xs = [3, :a, 1]
      k = 0
      r = 5
      game_loop do
        r = (k <=> xs[k % 3])
        k += 1
      end
    end
  end
end
