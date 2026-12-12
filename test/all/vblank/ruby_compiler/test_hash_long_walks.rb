# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Hash of more than 64 keys, walked, copied, mapped and summed: setup's numbers are read from a
# table by a loop the game runs, and numbers the game changes are one variable each, written out as
# many times as there are keys.
class TestHashLongWalks < Minitest::Test
  include RubyAnswers

  def test_each_value_of_a_long_hash_setup_made
    agrees("70 keys, each_value", reads: %i[m o], passes: 3) do
      h = (0..69).to_h { |at| [at, at * 2] }
      m = o = 0
      game_loop do
        o += 1
        h.each_value { |value| m += value }
      end
    end
  end

  def test_each_pair_of_a_long_hash_setup_made_leaving_part_way
    agrees("70 keys, each with break", reads: %i[m], passes: 3) do
      h = (0..69).to_h { |at| [at, at + 1] }
      m = n = 0
      game_loop do
        n += 5
        h.each do |key, value|
          break if key > n

          m += value
        end
      end
    end
  end

  def test_a_walk_of_a_short_hash_left_part_way
    agrees("{ 2 => 3, 4 => 5 }.each with break if m > 3", reads: %i[m], passes: 4) do
      h = { 2 => 3, 4 => 5 }
      m = 0
      game_loop do
        h.each do |_key, value|
          break if m > 3

          m += value
        end
      end
    end
  end

  def test_each_of_a_long_hash_the_game_changes
    agrees("70 keys changed, each_value", reads: %i[m], passes: 3) do
      h = (0..69).to_h { |at| [at, at] }
      m = n = 0
      game_loop do
        n += 1
        h[3] += n
        h[68] += n
        m = 0
        h.each_value { |value| m += value }
      end
    end
  end

  def test_a_copy_and_a_map_of_a_long_hash
    agrees("70 keys, dup and map", reads: %i[m o], passes: 3) do
      h = (0..69).to_h { |at| [at, at] }
      m = o = n = 0
      game_loop do
        n += 1
        h[5] += n
        copy = h.dup
        h[5] = 0
        m = copy[5]
        o = h.map { |_key, value| value + 1 }.sum
      end
    end
  end
end
