# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `fdiv`, `gcd`, `lcm` and `nonzero?` of whole numbers the game works out, held to Ruby's answers.
class TestFdivGcdNonzero < Minitest::Test
  include RubyAnswers

  def test_fdiv_of_worked_out_numbers_and_known_ones
    agrees("a.fdiv(b)", reads: %i[q r s t], passes: 6) do
      a = -7
      b = 0
      q = r = s = t = 0.0
      game_loop do
        a += 3
        b = (b % 2) + 1
        q = a.fdiv(2)
        r = a.fdiv(b)
        s = 17.fdiv(b * 2)
        t = a.fdiv(0.5)
      end
    end
  end

  def test_fdiv_by_zero_does_not_build_a_wrong_answer
    stops("a.fdiv(b), b reaches 0", /./, passes: 5) do
      a = 10
      b = 3
      q = 0.0
      game_loop do
        b -= 1
        q = a.fdiv(b)
      end
    end
  end

  def test_gcd_of_worked_out_numbers_and_known_ones
    agrees("a.gcd(b)", reads: %i[g h i j k], passes: 8) do
      a = 48
      b = 0
      g = h = i = j = k = 0
      game_loop do
        a += 7
        b = (b + 6) % 25
        g = a.gcd(b)
        h = a.gcd(18)
        i = 12.gcd(b)
        j = (-a).gcd(b - 9)
        k = b.gcd(0)
      end
    end
  end

  def test_gcd_of_the_largest_numbers
    agrees("a.gcd(b) of 2 ** 30 sized numbers", reads: %i[g h], passes: 3) do
      a = 1_836_311_903
      b = 1_134_903_170
      g = h = 0
      game_loop do
        a += 0
        g = a.gcd(b)
        h = (a - 1).gcd(b + 1)
      end
    end
  end

  def test_nonzero_gives_the_number_or_nil
    agrees("n.nonzero?", reads: %i[a b c d e], passes: 6) do
      n = 2
      a = b = c = d = e = 0
      game_loop do
        n -= 1
        n = 2 if n < -1
        a = n.nonzero? || 7
        b = n.nonzero?.nil? ? 1 : 2
        c = n.nonzero? ? 5 : 6
        d = (n.nonzero? || -1) + 1
        e = (n * 0.5).nonzero? ? 1 : 2
      end
    end
  end

  def test_lcm_of_worked_out_numbers
    agrees("a.lcm(b)", reads: %i[g h i j], passes: 8) do
      a = 4
      b = 0
      g = h = i = j = 0
      game_loop do
        a += 3
        b = (b + 5) % 14
        g = a.lcm(b)
        h = a.lcm(6)
        i = (-a).lcm(b - 4)
        j = 0.lcm(a)
      end
    end
  end
end
