# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A walk of more items than are written out is a loop the game runs, reading each item from a
# table, and a table holds no Array. A walk whose items hold Arrays is written out instead, however
# long. Held to Ruby's own answers (RubyAnswers).
class TestLongWalksOfArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "TestLongWalksOfArrays"]

  PAIRS = Array.new(70) { |at| [at, at % 7].freeze }.freeze
  SOME = Array.new(70) { |at| [at, 2].freeze unless (at % 9).zero? }.freeze
  CELLS = Array.new(70) { |at| [[at % 10, at / 10].freeze, at % 5] }.to_h.freeze

  def test_each_takes_each_pair_apart
    agrees("PAIRS.each { |a, b| }", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        PAIRS.each { |a, b| n += (a * b) & 15 }
      end
    end
  end

  def test_each_with_index
    agrees("PAIRS.each_with_index { |(a, b), at| }", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        PAIRS.each_with_index { |(a, b), at| n += (a - b + at) & 15 }
      end
    end
  end

  def test_nil_among_the_arrays
    agrees("SOME.each_with_index, nil among them", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        SOME.each_with_index do |pair, at|
          next unless pair

          start, step = pair
          n += (start + step + at) & 15
        end
      end
    end
  end

  def test_reverse_each
    agrees("PAIRS.reverse_each", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        PAIRS.reverse_each { |a, b| n = (n + a + b) & 0xFFF }
      end
    end
  end

  def test_a_hash_whose_keys_are_pairs
    agrees("CELLS.each { |(x, y), kind| }", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        CELLS.each { |(x, y), kind| n += (x + y + kind) & 15 }
      end
    end
  end

  # A round written out would hand the block the Array as setup made it, so a walk of items the
  # game changes is refused.
  def test_a_hash_whose_array_values_the_game_changes_is_refused
    refused("a changed Array value", /An Array that holds an Array/) do
      cells = Array.new(70) { |at| [at, [at, 1]] }.to_h
      n = 0
      game_loop do
        cells[3][1] += 1
        cells.each { |_key, (_at, b)| n = (n + b) & 0xFFFF }
      end
    end
  end

  def test_an_array_whose_nested_arrays_the_game_changes_is_refused
    refused("a changed nested Array", /An Array that holds an Array|An Array that the game changes/) do
      rows = Array.new(70) { |at| [at, [at, 1]] }
      n = 0
      game_loop do
        rows[3][1][1] += 1
        rows.each { |_at, (_again, b)| n = (n + b) & 0xFFFF }
      end
    end
  end

  # A jump the game decides makes the walk a loop the game runs whatever it walks, which is not
  # built for items that hold Arrays.
  def test_a_break_the_game_decides_is_refused
    refused("a break under a played test", /An Array that holds an Array/) do
      n = 0
      k = 0
      game_loop do
        k += 20
        PAIRS.each do |a, b|
          break if a > k

          n += b
        end
      end
    end
  end
end
