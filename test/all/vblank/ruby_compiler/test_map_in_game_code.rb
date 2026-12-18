# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `map` on an Array or a Range that setup made, and `Array.new` given a block that gives text, in game code on the plain Ruby
# compiler (RubyCompiler::Loops#map_walk, ArrayMaking#make_array_with_block).
class TestMapInGameCode < Minitest::Test
  include RubyAnswers

  CASES = {
    "a range of numbers" => proc { m = 0; game_loop { m += (1..4).map { |i| i * 2 }.sum } },
    "an Array of numbers" => proc { m = 0; game_loop { m += [3, 5, 9].map { |x| x + 1 }.max } },
    "a block that reads a number the game changes" => proc { a = m = 0; game_loop { a += 1; q = [1, 2, 3].map { |x| x * a }; m = q[0] + q[2] } },
    "rows of text" => proc { m = 0; game_loop { rows = (0...3).map { |r| (0...4).map { |c| (r + c).even? ? "#" : "$" }.join }; m += rows[1].size * 10 + rows.size } },
    "the widest of two texts" => proc { m = 0; game_loop { m += %w[ab abcd].map { |row| row.size }.max } },
    "Symbols" => proc { a = m = 0; game_loop { a += 1; names = [:a, :b].map { |s| s }; m += names[a % 2] == :b ? 1 : 10 } },
    "a Symbol handed on" => proc { m = 0; game_loop { m += [1, 2].map(&:succ).sum } },
    "items that are Arrays of what the game wrote" => proc { m = 0; game_loop { m += [1, 2].map { |x| [x, 1] }.map { |pair| pair[0] + pair[1] }.sum } },
    "a map of a long range" => proc { m = 0; game_loop { m += (1..70).map { |i| i + m }.sum } },
    "a map of a map" => proc { m = 0; game_loop { m += [1, 2].map { |x| [x, x * 2].map { |y| y + 1 }.sum }.sum } },
    "Array.new given a block that gives text" => proc { m = 0; game_loop { rows = Array.new(3) { |at| "#" * (at + 1) }; m += rows[2].size + rows.size } },
    "Array.new of text with no name for the round" => proc { m = 0; game_loop { rows = Array.new(2) { "ab" }; m += rows[0].size + rows[1].size } }
  }.freeze

  CASES.each do |name, game|
    define_method(:"test_#{name.tr(' ?', '__')}") { agrees(name, reads: %i[m], passes: 4, on: COMPILER, &game) }
  end

  REFUSED = {
    # `next` out of the block of a map is built (test_next_out_of_a_map_block.rb); one that tests
    # a number the game works out still stops, as any such block does.
    "a next that tests what the game works out" => [/`map` given a block that uses something the game works out/, proc { m = 0; game_loop { m += [1, 2].map { |x| next 3 if x == m; x }.sum } }],
    "a break from the block" => [/`break` out of the block of `map`/, proc { m = 0; game_loop { m += [1, 2].map { |x| break [3] if x == 2; x }.sum } }],
    "items that are Arrays holding a number the game changes" => [/`map` of an Array/, proc { m = 0; game_loop { m += [1, 2].map { |x| [x, m] }.size } }]
  }.freeze

  REFUSED.each do |name, (words, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, words, on: :compiled, &game) }
  end
end
