# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A letter of a word the game wrote, picked by a number it works out, and each_char with an index:
# as Ruby does.
class TestLettersOfAWord < Minitest::Test
  include RubyAnswers

  def test_each_with_index_of_chars
    agrees("chars each_with_index", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      game_loop { "ABC".chars.each_with_index { |char, at| total += char.ord * at } }
    end
  end

  def test_each_char_with_index
    agrees("each_char with_index", reads: %i[total], passes: 2, on: COMPILER) do
      total = 0
      game_loop { "ABC".each_char.with_index { |char, at| total += char.ord * at } }
    end
  end

  def test_a_letter_at_a_worked_out_place_used_as_a_number
    agrees("letter ord", reads: %i[code], passes: 4, on: COMPILER) do
      code = 0
      n = 0
      game_loop do
        n += 1
        code = "ABCDEF"[n % 6].ord
      end
    end
  end

  def test_a_letter_at_a_worked_out_place_compared_with_a_letter
    agrees("letter test", reads: %i[hits misses], passes: 5, on: COMPILER) do
      hits = misses = 0
      n = 0
      game_loop do
        n += 1
        hits += 1 if "ABAB"[n % 4] == "A"
        misses += 1 if "ABAB"[n % 4] != "A"
      end
    end
  end

  def test_a_letter_at_a_worked_out_place_used_as_text_is_refused
    refused("letter as text", /used as text/, on: :compiled) do
      text = ""
      n = 0
      game_loop do
        n += 1
        text = "ABCDEF"[n % 6].downcase
      end
    end
  end
end
