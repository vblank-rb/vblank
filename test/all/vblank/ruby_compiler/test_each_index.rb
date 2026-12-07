# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `each_index`: the places 0 to size - 1 of an Array, walked as `size.times` is. The game answers as
# Ruby does (RubyAnswers).
class TestEachIndex < Minitest::Test
  include RubyAnswers

  EACH_INDEX_TILES = [7, 9, 11].freeze

  def test_each_index_of_an_array_made_in_setup
    agrees("each_index of setup's Array", reads: %i[m], passes: 3, on: COMPILER) do
      xs = [4, 5, 6, 7]
      m = 0
      game_loop do
        xs.each_index { |at| m += at * 10 + xs[at] }
      end
    end
  end

  def test_each_index_of_a_frozen_constant
    agrees("each_index of a constant Array", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        EACH_INDEX_TILES.each_index { |at| m += EACH_INDEX_TILES[at] + at }
      end
    end
  end

  def test_each_index_of_an_array_the_game_changes
    agrees("each_index of a changing Array", reads: %i[m], passes: 5, on: COMPILER) do
      xs = Array.new(4, 0)
      m = 0
      game_loop do
        xs.each_index { |at| xs[at] += at + 1 }
        xs.each_index { |at| m += xs[at] }
      end
    end
  end

  def test_each_index_with_break_and_next
    agrees("each_index break/next", reads: %i[m], passes: 3, on: COMPILER) do
      xs = [1, 2, 3, 4, 5]
      m = 0
      game_loop do
        xs.each_index do |at|
          next if at == 1

          break if at == 4

          m += at
        end
      end
    end
  end
end
