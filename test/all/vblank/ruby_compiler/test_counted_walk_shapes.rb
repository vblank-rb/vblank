# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A point a block takes apart as Ruby takes a value with no `to_ary`: whole.
ProcPointLike = Struct.new(:x, :y)

# Shapes of a counted walk (RubyCompiler::Loops) beyond a block given to `each`: a String's `each_char`, `each.with_index`,
# a `step` walked by `each`, and a block whose names take an Array apart.
class TestCountedWalkShapes < Minitest::Test
  include RubyAnswers

  # Blocks that bob, each [x, y, speed], as examples/jukebox.rb keeps them.
  SHAPES_BARS = [[10, 40, 2], [30, 50, 3], [50, 60, 1]].freeze

  def test_walks_as_the_examples_write_them
    agrees("jukebox's bars", reads: %i[bar_y bar_v], passes: 30, on: COMPILER) do
      bar_y = SHAPES_BARS.map { |bar| bar[1] }
      bar_v = SHAPES_BARS.map { |bar| bar[2] }
      game_loop do
        SHAPES_BARS.each_with_index do |(_x, _y0, spd), i|
          bar_y[i] += bar_v[i]
          if bar_y[i] >= 70
            bar_y[i] = 70
            bar_v[i] = -spd
          end
          if bar_y[i] <= 30
            bar_y[i] = 30
            bar_v[i] = spd
          end
        end
      end
    end
    agrees("hero's sign", reads: %i[note], passes: 3, on: COMPILER) do
      note = []
      m = 0
      func :sign do
        note.shift while note.size > 4
        "AB ".each_char { |char| note.push char.ord + m }
      end
      game_loop do
        m += 1
        call :sign
      end
    end
  end

  def test_each_char_of_a_known_string
    agrees("each_char", reads: %i[m n], passes: 2, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        "AB C".each_char { |char| m += char.ord }
        "".each_char { |_char| n += 1 }
        n += "xyz".each_char { |char| break 5 if char == "y" }
      end
    end
    agrees("each_char under a played test", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        "ab".each_char { |char| m += char.ord } if m.odd?
      end
    end
  end

  def test_each_char_of_a_long_string_is_refused
    refused("70 letters", /`each_char` on a String of more than 64 letters/, on: :compiled) do
      m = 0
      game_loop { ("a" * 70).each_char { |char| m += char.ord } }
    end
  end

  def test_each_with_index_from_a_number
    agrees("each.with_index(1)", reads: %i[m n k], passes: 2, on: COMPILER) do
      xs = [5, 6, 7]
      m = 0
      n = 0
      k = 0
      game_loop do
        xs.each.with_index(1) { |x, at| m += x * at }
        xs.each.with_index { |x, at| n += x * (at + 10) }
        k += xs.each.with_index(-2) { |_x, at| k += at }.size
      end
    end
    agrees("over a Range", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop { (3..5).each.with_index(1) { |x, at| m += x * at } }
    end
    agrees("an Array the game changes", reads: %i[m xs], passes: 3, on: COMPILER) do
      xs = [1, 2]
      m = 0
      game_loop do
        xs << m % 5 if xs.size < 6
        xs.each.with_index(1) { |x, at| m += x * at }
      end
    end
    agrees("more rounds than are written out", reads: %i[m], passes: 2, on: COMPILER) do
      xs = Array.new(70) { |at| at % 3 }
      m = 0
      game_loop { xs.each.with_index(1) { |x, at| m += x * at } }
    end
    agrees("an index no name reads", reads: %i[m], passes: 2, on: COMPILER) do
      xs = Array.new(70) { |at| at % 3 }
      m = 0
      game_loop { xs.each.with_index(1) { |x| m += x } }
    end
  end

  def test_with_index_given_a_number_the_game_works_out_is_refused
    refused("with_index(m)", /`with_index` given a number the game works out/, on: :compiled) do
      xs = [5, 6]
      m = 0
      game_loop do
        m += 1
        xs.each.with_index(m) { |x, at| m += x * at }
      end
    end
  end

  def test_with_index_of_an_array_made_on_the_pass
    agrees("[m, 1].each.with_index(2)", reads: %i[m], passes: 3, on: COMPILER) do
      m = 1
      game_loop do
        xs = [m, 1]
        xs << 3 if m > 5
        xs.each.with_index(2) { |x, at| m += x * at }
      end
    end
  end

  REFUSED_WALKS = {
    "with_index given a String" => [/`with_index` given a String/, proc { m = 0; game_loop { [1].each.with_index("1") { |x, at| m += x + at } } }],
    "with_index of a Hash" => [/`each\.with_index` on a Hash/, proc { m = 0; h = { a: 1 }; game_loop { h.each.with_index { |pair, at| m += pair.last + at } } }],
    "step that may be nil" => [/`step` given a value that may be nil/, proc { m = 0; game_loop { m += 1; by = m > 2 ? 2 : nil; (0..9).step(by).each { |at| m += at } } }],
    "step of a fraction" => [/`step` on a Float, walked by `each`/, proc { m = 0; game_loop { 1.0.step(3.0, 0.5).each { |at| m += at.to_i } } }],
    "a Struct taken apart" => [/A ProcPointLike taken apart into a block's names/, proc { m = 0; at = ProcPointLike.new(1, 2); game_loop { [at].each { |(x, y)| m += x + y.to_i } } }]
  }.freeze

  REFUSED_WALKS.each do |name, (phrase, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, phrase, on: :compiled, &game) }
  end

  def test_a_step_walked_by_each
    agrees("(0...10).step(3).each", reads: %i[m n], passes: 2, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        (0...10).step(3).each { |at| m += at }
        2.step(11, 4).each { |at| n += at }
      end
    end
  end

  def test_the_answer_of_a_step_walked_by_each_is_refused
    refused("kept", /The answer of `each` on `step`/, on: :compiled) do
      m = 0
      game_loop do
        walked = (0...10).step(3).each { |at| m += at }
        m += walked.size
      end
    end
  end

  def test_a_block_takes_an_array_apart
    agrees("|(x, _y, speed), which|", reads: %i[m], passes: 2, on: COMPILER) do
      rows = [[1, 2, 3], [4, 5, 6]].freeze
      m = 0
      game_loop do
        rows.each_with_index { |(x, _y, speed), which| m += (x * speed) + which }
      end
    end
    agrees("names past the end are nil", reads: %i[m], passes: 2, on: COMPILER) do
      rows = [[1], [4, 5]].freeze
      m = 0
      game_loop do
        rows.each { |(x, y)| m += x + (y.nil? ? 100 : y) }
      end
    end
    agrees("an Array inside", reads: %i[m], passes: 2, on: COMPILER) do
      rows = [[[1, 2], 3], [[4, 5], 6]].freeze
      m = 0
      game_loop do
        rows.each { |((a, b), c)| m += (a * 100) + (b * 10) + c }
      end
    end
    agrees("a number taken apart", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        [7, 8].each { |(a, b)| m += a + (b.nil? ? 1 : 2) }
      end
    end
    agrees("the item the game works out", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        [[m, 1]].each { |(a, b)| m = a + b }
      end
    end
  end

  def test_a_block_that_takes_an_array_apart_with_a_star_is_refused
    refused("|(a, *b)|", /A block that takes `\|\(a, \*b\)\|`/, on: :compiled) do
      m = 0
      game_loop { [[1, 2, 3]].each { |(a, *b)| m += a + b.size } }
    end
  end
end
