# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `loop do` over an enumerator, whose value is a number from `break` or, where `next` runs past the
# end, the Array the enumerator walked. A place holds one kind in a game, so that is refused naming
# the loop's line. Where the loop's value is not used, the same loop builds and plays as Ruby does.
class TestLoopDoOverAnEnumerator < Minitest::Test
  include RubyAnswers

  ROLLS = [5, 1, 4, 2, 3].freeze

  def test_a_value_that_is_a_number_or_the_array_is_refused
    refused("loop do break at + 1", /The value of this `loop do`, which is a number on some passes and an Array on others/,
            on: :compiled) do
      shown = 0
      game_loop do
        dice = ROLLS.each_with_index
        taken = loop do
          roll, at = dice.next
          break at + 1 if roll == 2
        end
        shown = taken
      end
    end
  end

  def test_a_loop_that_leaves_by_break_with_its_value_unused_plays_as_ruby
    agrees("loop do break, value unused", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0
      game_loop do
        dice = ROLLS.each_with_index
        loop do
          roll, at = dice.next
          if roll == 2
            shown = at + 1
            break
          end
        end
      end
    end
  end

  def test_the_enumerator_running_out_leaves_the_loop
    agrees("loop do runs out", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0
      game_loop do
        dice = ROLLS.each_with_index
        loop do
          roll, at = dice.next
          shown += roll + at
        end
      end
    end
  end
  def test_an_enumerator_with_no_end_is_refused_not_built_forever
    refused("ROLLS.cycle next", /`next` on an Enumerator with no end/, on: :compiled) do
      s = 0
      c = ROLLS.cycle
      game_loop { s = s * 3 + c.next }
    end
  end
  def test_a_break_every_round_reaches_before_the_enumerator_runs_out_gives_its_value
    agrees("loop do break at + 1, no way past the end", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0
      game_loop do
        dice = ROLLS.each_with_index
        taken = loop do
          roll, at = dice.next
          break at + roll
        end
        shown += taken
      end
    end
  end

  def test_more_nexts_than_the_enumerator_has_items_before_the_break_is_refused
    refused("loop do three nexts of two", /The value of this `loop do`, which is a number on some passes and an Array on others/,
            on: :compiled) do
      shown = 0
      game_loop do
        dice = [4, 7].each_with_index
        taken = loop do
          dice.next
          dice.next
          dice.next
          break 9
        end
        shown = taken
      end
    end
  end
end
