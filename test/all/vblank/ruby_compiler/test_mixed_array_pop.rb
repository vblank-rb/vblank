# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `pop` and `shift` of an Array whose items are a String beside a number, a Symbol or a fraction
# give the item as it was: the words, the numbers inside words made of numbers, the Symbol, the
# kind of the number.
class TestMixedArrayPop < Minitest::Test
  include RubyAnswers

  def test_pop_gives_the_string_beside_numbers
    agrees("items.pop of \"A\", 7", reads: %i[n words nums], passes: 6, on: COMPILER) do
      n = words = nums = 0
      items = Array.new(capacity: 4)
      game_loop do
        n += 1
        items << "A"
        items << n
        got = items.pop
        nums += got if got == n
        got = items.pop
        words += 1 if got == "A"
      end
    end
  end

  def test_shift_gives_the_string_beside_numbers
    agrees("items.shift of \"A\", 7", reads: %i[n words nums], passes: 6, on: COMPILER) do
      n = words = nums = 0
      items = Array.new(capacity: 4)
      game_loop do
        n += 1
        items << n
        items << "A"
        got = items.shift
        nums += got if got == n
        got = items.shift
        words += 1 if got == "A"
      end
    end
  end

  def test_pop_gives_the_numbers_inside_words
    agrees("items.pop of \"HP #\{hp}\"", reads: %i[hp texts drawn], passes: 8, on: COMPILER) do
      screen :bitmap
      hp = 0
      texts = drawn = 0
      items = Array.new(capacity: 4)
      game_loop do
        hp = (hp + 1) % 6
        items << 5
        items << "HP #{hp}"
        got = items.pop
        texts += 1 if got == "HP 4"
        if got == "HP 5"
          draw_text got, 10, 10, :white
          drawn += 1
        end
        items.pop
      end
    end
  end

  def test_pop_gives_the_symbol_beside_numbers
    agrees("items.pop of :idle, 7", reads: %i[n idles nums], passes: 6, on: COMPILER) do
      n = idles = nums = 0
      items = Array.new(capacity: 4)
      game_loop do
        n += 1
        items << :idle
        items << n
        got = items.pop
        nums += got if got == n
        got = items.pop
        idles += 1 if got == :idle
      end
    end
  end

  def test_pop_gives_the_fraction_beside_numbers
    agrees("items.pop of 0.5, 3", reads: %i[n halves wholes], passes: 6, on: COMPILER) do
      n = halves = wholes = 0
      items = Array.new(capacity: 4)
      game_loop do
        n += 1
        items << 0.5
        items << 3
        got = items.pop
        wholes += 1 if (got / 2) == 1
        got = items.pop
        halves += 1 if (got / 2) == 0.25
      end
    end
  end
end
