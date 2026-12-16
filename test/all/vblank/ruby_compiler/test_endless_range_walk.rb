# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A walk of a Range with no end (`(n..).each`) goes on until the block leaves it with `break`, as
# in Ruby, where nothing else ends it. The numbers a game counts in stay within the console's whole
# numbers.
class TestEndlessRangeWalk < Minitest::Test
  include RubyAnswers

  def test_a_walk_of_a_range_from_a_number_the_game_keeps_stops_at_break
    agrees("(n..).each break", reads: %i[shown], passes: 4, on: COMPILER) do
      shown = 0
      n = 0
      game_loop do
        n += 1
        (n..).each do |i|
          shown += i
          break if i > n + 3
        end
      end
    end
  end

  def test_a_walk_of_a_range_from_a_written_number_stops_at_break
    agrees("(1..).each break", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0
      game_loop do
        (1..).each do |i|
          shown += i
          break if i > 4
        end
      end
    end
  end

  def test_each_with_index_over_a_range_with_no_end_stops_at_break
    agrees("(n..).each_with_index break", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0
      n = 5
      game_loop do
        n += 1
        (n..).each_with_index do |i, at|
          shown += i + at
          break if at > 3
        end
      end
    end
  end

  # Ruby would go on for ever. A walk that records nothing is worked out while the game is built,
  # so one with no `break` would hang the build: it is refused, naming its line.
  def test_a_walk_with_no_break_that_the_build_would_go_round_for_ever_is_refused
    refused("(1..).each with no break", /A walk of a Range with no end that the build stopped counting after 25000 rounds/, on: :compiled) do
      m = 0
      game_loop do
        m += 1
        (1..).each { |i| i + 1 }
      end
    end
  end

  # The build counts a walk with no end for a few seconds: a `break` at the last round it counts
  # builds, one round later is refused saying how many rounds it counted.
  def test_a_break_at_the_last_round_the_build_counts_builds_and_one_round_later_is_refused
    last = VBlank::RubyCompiler::Loops::MOST_ROUNDS_OF_ENDLESS_WALK
    agrees("break at the last round counted", reads: %i[shown], passes: 2, on: COMPILER) do
      shown = 0
      game_loop { shown = (1..).each { |i| break i if i >= last } }
    end
    refused("break one round past", /stopped counting after #{last} rounds/, on: :compiled) do
      shown = 0
      game_loop { shown = (1..).each { |i| break i if i >= last + 1 } }
    end
  end

  # Ruby cannot walk from a fraction and stops the game in its words. Where the walk is reached
  # every pass the build says the game stops every time; where a test reaches it later, the game
  # plays until then and stops.
  def test_a_walk_from_a_fraction_stops_the_game_as_ruby_does
    refused("(f..).each every pass", /can't iterate from Float \(TypeError\)/, on: :compiled) do
      t = 0
      f = 0.5
      game_loop do
        f += 0.25
        (f..).each do |i|
          t += 1
          break if i > 3
        end
      end
    end
    stops("(f..).each from the third pass", /can't iterate from Float \(TypeError\)/, passes: 4, on: COMPILER) do
      t = 0
      m = 0
      f = 0.5
      game_loop do
        m += 1
        f += 0.25
        (f..).each { |i| break if t += 1 } if m > 2
      end
    end
  end

  # A `break` with a value out of a walk the game runs is refused, as for any walk: the walk can
  # also end by its test, where Ruby gives nil.
  def test_a_break_with_a_value_out_of_a_walk_the_game_runs_is_refused
    refused("(n..).each break value, played", /cannot run on the console/, on: :compiled) do
      shown = 0
      n = 0
      game_loop do
        n += 1
        shown = (1..).each { |i| break i if i > n + 3 && shown > 2 }
      end
    end
  end
end
