# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A whole number and a fraction worked out together, which Ruby answers as a fraction
# (RubyCompiler::Fractions). The fractions here are ones a console's fraction holds exactly.
class TestFractions < Minitest::Test
  include RubyAnswers

  def test_a_whole_number_the_game_works_out_and_a_known_fraction
    agrees("n and 0.75", reads: %i[m n], passes: 6, on: COMPILER) do
      n = -4
      m = 0.0
      game_loop do
        n += 3
        m = (n * 0.75) + (0.25 * n) + (n + 1.5) - (2.5 - n) - (n - 0.5) + (1.5 + n)
        m += (n / 0.25) + (n % 0.75) + (-7.5 % n) if n != 0
        m += (0.5 / n) if n == 2 || n == 8
        m += n.to_f + (n * 0.0)
      end
    end
  end

  def test_a_whole_number_the_game_works_out_and_a_fraction_it_works_out
    agrees("n and f", reads: %i[m n], passes: 6, on: COMPILER) do
      n = -4
      f = -0.5
      m = 0.0
      game_loop do
        n += 3
        f += 0.25
        m = (n * f) + (f * n) + (n + f) + (f + n) + (n - f) + (f - n)
        m += (f % n) + (n % f) if f != 0
      end
    end
  end

  def test_a_known_whole_number_and_a_fraction_the_game_works_out
    agrees("7 and f", reads: %i[m], passes: 6, on: COMPILER) do
      f = 0.25
      m = 0.0
      game_loop do
        f *= 2
        m = (7 - f) + (7 / f) + (7 % f) + (7 + f) + (7 * f) + (f - 7) + (f / 4) + (f % 3) + (f + 7)
        m += f.modulo(3) + (-f % 3) + (f % -3) + (-7 % f) + f.modulo(0.75) + (100_000 / (f * 16))
      end
    end
  end

  # `to_i` drops the fraction, toward zero, as `truncate` does. `floor` rounds down.
  def test_a_fraction_made_whole
    agrees("f.to_i", reads: %i[m n], passes: 6, on: COMPILER) do
      f = -1.75
      m = 0
      n = 0
      game_loop do
        f += 0.5
        m = (f.to_i * 100) + f.floor
        n = (f.truncate * 10_000) + (f.ceil * 100) + f.round
      end
    end
  end

  # An answer that fits is right however big the whole number is.
  def test_a_big_whole_number_whose_answer_fits
    agrees("n * 0.25, n / 4.0", reads: %i[m], passes: 4, on: COMPILER) do
      n = 100_000
      m = 0.0
      game_loop do
        n += 4
        m = (n * 0.25) - (n / 8.0)
      end
    end
  end

  # The biggest and the smallest whole numbers whose answer fits: one more, and the game stops.
  def test_the_ends
    {
      "n + 0.5" => [32_767, -32_768], "n - 0.5" => [32_768, -32_767], "0.5 - n" => [32_768, -32_767], "n * 0.5" => [65_535, -65_536],
      "n * -2.0" => [16_384, -16_383], "n / 0.5" => [16_383, -16_384], "n / -2.0" => [65_536, -65_535], "n.to_f" => [32_767, -32_768]
    }.each do |name, ends|
      ends.each do |last|
        agrees("#{name} at #{last}", reads: %i[m], passes: 2, on: COMPILER, &game_at(name, last - (last <=> 0)))
        stops("#{name} past #{last}", /is a fraction that the console cannot keep/, passes: 2, on: COMPILER, &game_at(name, last))
      end
    end
  end

  # A game that answers +name+ for the whole number one step past +start+ on its first pass.
  private def game_at(name, start)
    case name
    when "n + 0.5" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n + 0.5 } }
    when "n - 0.5" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n - 0.5 } }
    when "0.5 - n" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = 0.5 - n } }
    when "n * 0.5" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n * 0.5 } }
    when "n * -2.0" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n * -2.0 } }
    when "n / 0.5" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n / 0.5 } }
    when "n / -2.0" then proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n / -2.0 } }
    else proc { n = start; step = start <=> 0; m = 0.0; game_loop { n += step if n == start; m = n.to_f } }
    end
  end

  # Ruby answers Infinity or NaN, which no console holds.
  def test_dividing_by_a_number_that_comes_to_0
    stops("0.5 / n", /divides a fraction by 0/, passes: 3, on: COMPILER) { n = -2; m = 0.0; game_loop { n += 1; m = 0.5 / n } }
    stops("n % f", /divides a fraction by 0/, passes: 3, on: COMPILER) { n = 5; f = -1.0; m = 0.0; game_loop { f += 0.5; n += 1; m = n % f } }
  end

  REFUSED = {
    "a fraction past the most" => [/A fraction of 40000.5/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n + 40_000.5 } }],
    "a whole number past the most" => [/A fraction of 40000.0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f % 40_000 } }],
    "dividing by 0.0" => [/Dividing by 0.0/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n / 0.0 } }],
    "a remainder of 0.0" => [/Dividing by 0.0/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n % 0.0 } }],
    "a remainder of a fraction by 0" => [/Dividing by 0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f % 0 } }],
    "Infinity" => [/A fraction of Infinity/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n * Float::INFINITY } }],
    "a power" => [/`\*\*` of a whole number the game works out and a fraction/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n**0.5 } }]
  }.freeze

  REFUSED.each do |name, (phrase, game)|
    define_method(:"test_#{name.tr(' .', '__').downcase}_is_refused") { refused(name, phrase, on: :compiled, &game) }
  end

  # A loop's number is known to fit, so no check is recorded for it.
  def test_a_number_known_to_fit_is_not_checked
    program = built_program(:compiled) do
      m = 0.0
      n = 0; game_loop { n += 1; m = ((n & 15) * 0.25) + ((n & 15) + 0.5) }
    end

    assert_empty(program.walk.select { |each_node| each_node.kind == :stop })
  end
end
