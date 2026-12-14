# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

EACH_WITH_INDEX_ROLLS = [5, 1, 4, 2, 3].freeze

# `each_with_index` of an Array the game wrote, given no block, is an Enumerator in Ruby, and a game
# asks it for `next` in a `loop do`, held to Ruby's answer each pass.
class TestEachWithIndexEnumerator < Minitest::Test
  include RubyAnswers

  def test_loop_do_ends_when_the_enumerator_of_pairs_runs_out
    agrees("each_with_index.next ends the loop", reads: %i[shown], passes: 2, on: COMPILER) do
      shown = 0
      game_loop do
        shown = 0
        dice = EACH_WITH_INDEX_ROLLS.each_with_index
        loop do
          roll, at = dice.next
          break if roll == 99 && at > 0
        end
        shown = 1
      end
    end
  end

  def test_the_pairs_come_in_turn_across_passes
    agrees("each_with_index.next in turn", reads: %i[rolled placed], passes: 5, on: COMPILER) do
      dice = EACH_WITH_INDEX_ROLLS.each_with_index
      rolled = 0
      placed = 0
      game_loop do
        roll, at = dice.next
        rolled += roll
        placed += at
      end
    end
  end
end
