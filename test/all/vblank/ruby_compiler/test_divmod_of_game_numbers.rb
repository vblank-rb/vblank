# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `divmod` of whole numbers the game works out: the quotient rounded down and the remainder that
# takes the divisor's sign, as Ruby's own, for a number and a divisor either of which the game works
# out.
class TestDivmodOfGameNumbers < Minitest::Test
  include RubyAnswers

  def test_divmod_by_a_known_and_a_worked_out_divisor
    agrees("a.divmod(b)", reads: %i[q r s t u], passes: 6) do
      a = -7
      b = 0
      q = r = s = t = u = 0
      game_loop do
        a += 3
        b = (b % 3) + 1
        q, r = a.divmod(b)
        s, t = 17.divmod(b + 1)
        u = (-a).divmod(-b).first
      end
    end
  end

  def test_divmod_by_zero_stops_as_ruby_does
    stops("a.divmod(b), b reaches 0", /ZeroDivisionError/, passes: 5) do
      a = 10
      b = 3
      q = 0
      game_loop do
        b -= 1
        q = a.divmod(b).first
      end
    end
  end
end
