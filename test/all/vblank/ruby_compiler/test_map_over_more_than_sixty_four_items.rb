# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `map` over a setup Array of a hundred items, in code that runs each pass.
class TestMapOverMoreThanSixtyFourItems < Minitest::Test
  include RubyAnswers

  def test_a_map_of_known_answers
    agrees("map of 100 known items", reads: %i[x y], passes: 5) do
      items = (1..100).to_a
      x = y = 0
      game_loop do
        doubled = items.map { |item| item * 2 }
        x = doubled[(x + 7) % 100]
        y += doubled.size
      end
    end
  end

  def test_a_map_whose_answers_follow_a_number_the_game_changes
    agrees("map of 100 items plus a played number", reads: %i[x y], passes: 5) do
      items = (1..100).to_a
      n = x = y = 0
      game_loop do
        n += 1
        shifted = items.map { |item| item + n }
        x = shifted[n * 9 % 100]
        y += shifted.last
      end
    end
  end
end
