# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `bit_length`, `integer?`, `ceildiv`, `digits` and `Integer.sqrt` of numbers the game works
# out, held to Ruby's answers.
class TestIntegerMethods < Minitest::Test
  include RubyAnswers

  def test_bit_length_of_worked_out_numbers
    agrees("n.bit_length", reads: %i[a b c], passes: 8) do
      n = -5
      a = b = c = 0
      game_loop do
        n = n * 3 + 1
        n = -n - 7 if n > 200
        a = n.bit_length
        b = (n * 40_000).bit_length
        c = 255.bit_length + n.abs.bit_length
      end
    end
  end

  def test_integer_question_of_a_number_and_a_fraction
    agrees("n.integer?", reads: %i[a b], passes: 3) do
      n = 1
      f = 0.5
      a = b = 0
      game_loop do
        n += 1
        f += 0.25
        a = n.integer? ? 1 : 2
        b = f.integer? ? 1 : 2
      end
    end
  end

  def test_ceildiv_of_worked_out_numbers
    agrees("a.ceildiv(b)", reads: %i[q r s], passes: 8) do
      a = -9
      b = 0
      q = r = s = 0
      game_loop do
        a += 4
        b = (b % 5) + 1
        q = a.ceildiv(b)
        r = a.ceildiv(-b)
        s = 17.ceildiv(b)
      end
    end
  end

  def test_ceildiv_by_zero_stops
    stops("a.ceildiv(b), b reaches 0", /./, passes: 5) do
      a = 10
      b = 3
      q = 0
      game_loop do
        b -= 1
        q = a.ceildiv(b)
      end
    end
  end

  def test_integer_sqrt_of_worked_out_numbers
    agrees("Integer.sqrt(n)", reads: %i[a b c], passes: 9) do
      n = 0
      a = b = c = 0
      game_loop do
        n = n * 7 + 3
        n = 2_147_483_647 - n if n > 1_000_000_000
        a = Integer.sqrt(n)
        b = Integer.sqrt(n + 1)
        c = Integer.sqrt(2_147_483_647 - 0 * n)
      end
    end
  end

  def test_integer_sqrt_of_a_negative_stops
    stops("Integer.sqrt(n), n below 0", /./, passes: 4) do
      n = 2
      a = 0
      game_loop do
        n -= 1
        a = Integer.sqrt(n)
      end
    end
  end

  def test_digits_of_worked_out_numbers
    agrees("n.digits", reads: %i[a b c d], passes: 8) do
      n = 0
      a = b = c = d = 0
      game_loop do
        n = n * 9 + 5
        n = 2_147_483_647 - n if n > 1_000_000_000
        digits = n.digits
        a = digits.size
        b = digits[0]
        c = digits.sum
        d = digits.last
      end
    end
  end

  # `size` is held to a 64-bit Ruby's answers on every machine, so these two ask no Ruby: the one
  # running the suite answers 4 on Windows.
  def test_size_of_a_number_is_eight
    player = played_game(5) do
      hp = 3
      a = b = c = d = 0
      game_loop do
        hp = hp * 7 - 2
        hp = 5 if hp > 1000
        a = hp.size
        b = 255.size + (-hp).size
        [1, 255].each { |n| c = n.size }
        d = (1 << 70).size
      end
    end

    assert_equal [8, 16, 8, 9], %i[a b c d].map { |read| player[read] }
  end

  def test_size_of_a_place_that_holds_text_and_then_a_number
    player = played_game(5) do
      m = a = b = 0
      x = "AB"
      game_loop do
        m += 1
        x = m.odd? ? "AB" : 7
        a += x.size
        b = x.size
      end
    end

    assert_equal [2 + 8 + 2 + 8 + 2, 2], [player[:a], player[:b]]
  end

  def test_digits_of_a_negative_number_stops
    stops("n.digits, n below 0", /./, passes: 4) do
      n = 2
      a = 0
      game_loop do
        n -= 1
        a = n.digits.size
      end
    end
  end
end
