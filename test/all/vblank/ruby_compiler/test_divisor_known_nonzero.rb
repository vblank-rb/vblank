# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A divisor the build can see is never 0 (`(n & 7) + 3`) needs no test for the ZeroDivisionError,
# and one that can be 0 still stops as Ruby does. Whether the test is left out shows in what the
# game costs: a bend whose block divides this way takes no frame while its scene is away
# (test_snes_picture.rb).
class TestDivisorKnownNonzero < Minitest::Test
  include RubyAnswers

  def test_a_masked_divisor_plus_a_number_divides_as_ruby_does
    agrees("a / ((n & 7) + 3)", reads: %i[q], passes: 20) do
      n = 0
      q = 0
      game_loop do
        n += 5
        q += (n * 37) / ((n & 7) + 3)
      end
    end
  end

  def test_a_masked_divisor_that_can_be_zero_still_stops
    stops("a / (n & 3), n reaches 4", /ZeroDivisionError/, passes: 8) do
      n = 1
      q = 0
      game_loop do
        n += 1
        q = 100 / (n & 3)
      end
    end
  end
end
