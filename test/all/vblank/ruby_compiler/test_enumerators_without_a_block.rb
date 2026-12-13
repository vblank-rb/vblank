# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `each_char` and `each_byte` of a String with no block make an Enumerator in Ruby, and a call
# chained on it (`sum`, `map`, `count`) takes the place of `chars` or `bytes` there. Held to Ruby's
# answer every pass, written with a block and with `&a_proc`.
class TestEnumeratorsWithoutABlock < Minitest::Test
  include RubyAnswers

  def test_each_char_sum_with_a_block
    agrees("each_char.sum { }", reads: %i[width], passes: 4, on: COMPILER) do
      width = 0
      n = 0
      words = "A BC D"
      game_loop do
        n += 1
        width = words.each_char.sum { |char| char == " " ? n : 8 }
      end
    end
  end

  def test_each_char_sum_with_a_proc
    agrees("each_char.sum(&proc)", reads: %i[width], passes: 4, on: COMPILER) do
      width = 0
      n = 0
      char_width = ->(char) { char == " " ? n : 8 }
      words = "A BC D"
      game_loop do
        n += 1
        width = words.each_char.sum(&char_width)
      end
    end
  end

  def test_each_char_chained_on_others
    agrees("each_char.count and map", reads: %i[spaces total], passes: 3, on: COMPILER) do
      spaces = 0
      total = 0
      n = 0
      words = "A BC D"
      game_loop do
        n += 1
        spaces = words.each_char.count { |char| char == " " }
        total = words.each_char.map { |char| char == " " ? 1 : n }.sum
      end
    end
  end

  def test_each_byte_sum_with_a_block_and_a_proc
    agrees("each_byte.sum", reads: %i[one two], passes: 3, on: COMPILER) do
      one = two = 0
      n = 0
      double = ->(byte) { byte * 2 + n }
      game_loop do
        n += 1
        one = "AB".each_byte.sum { |byte| byte + n }
        two = "AB".each_byte.sum(&double)
      end
    end
  end

  def test_chars_and_a_letter_of_a_known_string
    agrees("chars and []", reads: %i[count code first_is_a], passes: 3, on: COMPILER) do
      count = code = first_is_a = 0
      n = 0
      words = "A BC D"
      game_loop do
        n += 1
        count = words.chars.count { |char| char != " " }
        code = words.chars.sum { |char| char.ord + n }
        first_is_a = words[0] == "A" ? 1 : 0
      end
    end
  end
end
