# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array of whole numbers beside Symbols, Strings or true or false, read at a place the game works
# out, and a test that gives a Symbol or a number, held to Ruby's own answers (RubyAnswers). An
# Array of numbers beside an object is refused naming its line.
class TestArrayOfNumbersBesideSymbolsAndText < Minitest::Test
  include RubyAnswers

  ArrayBox = Struct.new(:v)
  ArrayOtherBox = Struct.new(:v)

  private def answer_parts = [*super, "ArrayBox", "ArrayOtherBox"]

  def test_numbers_and_symbols_read_at_a_place
    agrees("[1, :a, 3][k % 3]", reads: %i[t n], passes: 6, on: COMPILER) do
      xs = [1, :a, 3]
      k = 0
      t = 0
      n = 0
      game_loop do
        t += 1 if xs[k % 3] == :a
        n += xs[k % 3] if xs[k % 3] != :a
        k += 1
      end
    end
  end

  def test_numbers_symbols_and_flags_read_at_a_place
    agrees("[1, :a, false, 4][k % 4]", reads: %i[t f n], passes: 8, on: COMPILER) do
      xs = [1, :a, false, 4]
      k = 0
      t = 0
      f = 0
      n = 0
      game_loop do
        t += 1 if xs[k % 4] == :a
        f += 1 if xs[k % 4] == false
        n += xs[k % 4] if xs[k % 4] == 1 || xs[k % 4] == 4
        k += 1
      end
    end
  end

  def test_numbers_and_text_read_at_a_place
    agrees('[1, "ab", 3][k % 3]', reads: %i[t n], passes: 6, on: COMPILER) do
      xs = [1, "ab", 3]
      k = 0
      t = 0
      n = 0
      game_loop do
        t += 1 if xs[k % 3] == "ab"
        n += xs[k % 3] if xs[k % 3].is_a?(Integer)
        k += 1
      end
    end
  end

  def test_a_long_walk_over_numbers_and_symbols
    agrees("[1, :a] * 40 each", reads: %i[b], passes: 3, on: COMPILER) do
      b = 0
      xs = [1, :a] * 40
      game_loop { xs.each { |x| b += 1 if x == :a } }
    end
  end

  def test_two_kinds_in_a_text_and_number_array_walked_at_a_place
    agrees('["a", 1][n & 1]', reads: %i[b], passes: 4, on: COMPILER) do
      n = 0
      b = 0
      xs = ["a", 1]
      game_loop { n += 1; b += 1 if xs[n & 1] == 1 }
    end
  end

  def test_a_symbol_or_a_number_from_a_test_kept
    agrees("(k > 1 && :go) || 3", reads: %i[t n], passes: 4, on: COMPILER) do
      k = 0
      t = 0
      n = 0
      game_loop do
        k += 1
        x = (k > 1 && :go) || 3
        t += 1 if x == :go
        n += x if x != :go
      end
    end
  end

  def test_count_of_a_symbol_in_numbers_and_symbols
    agrees("xs.count(:a)", reads: %i[n], passes: 5, on: COMPILER) do
      xs = [1, :a, 3, :a]
      k = 0
      n = 0
      game_loop do
        xs[k % 4] = :a if k == 2
        n += xs.count(:a) * 10 + xs.count(3)
        k += 1
      end
    end
  end

  def test_a_verb_a_mixed_array_does_not_answer_names_its_real_kinds
    refused("xs.flatten on numbers and Symbols", /`flatten` on an Array that holds whole numbers and Symbols/,
            on: :compiled) do
      xs = [1, :a, 3]
      k = 0
      game_loop do
        xs[0] = k
        k += xs.flatten.size
      end
    end
  end

  def test_two_classes_of_object_are_refused_in_words_that_fit
    refused("[BoxA.new, BoxB.new][k % 2]", /An Array that holds an? .*ArrayBox and an? .*ArrayOtherBox, read at a place/,
            on: :compiled) do
      xs = [ArrayBox.new(1), ArrayOtherBox.new(2)]
      k = 0
      t = 0
      game_loop do
        t += 1 if xs[k % 2].v == 1
        k += 1
      end
    end
  end

  def test_numbers_beside_an_object_are_refused_naming_the_line
    refused("[1, Box.new(2), 3][k % 3]", /An Array that holds an Integer and an? .*ArrayBox, read at a place/,
            on: :compiled) do
      xs = [1, ArrayBox.new(2), 3]
      k = 0
      t = 0
      game_loop do
        t += 1 if xs[k % 3] == 1
        k += 1
      end
    end
  end
end
