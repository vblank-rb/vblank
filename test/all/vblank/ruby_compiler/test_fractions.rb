# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An object that keeps a fraction and changes.
class FractionPart
  attr_accessor :x

  def initialize(x) = @x = x
end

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
        stops("#{name} past #{last}", /makes a fraction that the console cannot keep/, passes: 2, on: COMPILER, &game_at(name, last))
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

  # Compared, a known number past what a fraction holds needs none of it.
  def test_compared_with_a_number_past_a_fraction
    agrees("f and 40000", reads: %i[m n k], passes: 4, on: COMPILER) do
      f = -1.5
      m = 0
      n = 0
      k = 0.0
      game_loop do
        f += 1.0
        m += 1 if f < 40_000 && 40_000.5 >= f && f > -40_000 && f != 40_000.5 && f <= Float::INFINITY && f >= -32_769
        m += 10 if f == 40_000 || f > 65_536 || 65_536 < f || f === 50_000.0 || f < Float::NAN # rubocop:disable Style/CaseEquality -- the test tried
        m += 100 if f.between?(-40_000, 0.5) && f.between?(-40_000, 40_000) && !f.between?(40_000, 50_000)
        m += 1000 if f.between?(0, 40_000) && (f + 1.0).between?(-40_000, 1.0)
        m += 10_000 if f.between?(0.5, -40_000) || f.between?(40_000, 1.5)
        m += 100_000 if (f <=> Float::NAN).nil? && (Float::NAN <=> f).nil? && (50_000 <=> m) == 1
        n = ((f <=> 40_000) * 100) + ((40_000 <=> f) * 10) + ((f + 1.0) <=> -40_000)
        k = f.clamp(-40_000, 40_000) + f.clamp(0, 99_999) + f.clamp(-99_999.5, 1.0) + f.clamp(1..) + f.clamp(..1) + (f / 40_000 * 0)
        k += 0.001953125 * 40_000
      end
    end
    stops("f * 40000", /makes a fraction that the console cannot keep/, passes: 3, on: COMPILER) { f = 0.0; m = 0.0; game_loop { f += 0.5; m = f * 40_000 } }
  end

  REFUSED = {
    "past added" => [/A fraction of 40000.0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = 40_000 + f } }],
    "past taken away" => [/A fraction of 40000.0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f - 40_000 } }],
    "past on the left" => [/A fraction of 40000.5/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = 40_000.5 / f } }],
    "past under" => [/A fraction of 40000.5/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f / 40_000.5 } }],
    "past times" => [/A fraction of 40000.5/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f * 40_000.5 } }],
    "past beside to_f" => [/A fraction of 40000.0/, proc { n = 0; m = 0.0; game_loop { n += 1; m = 40_000 + n.to_f } }],
    "a clamp past the most" => [/A fraction of 40000.0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f.clamp(40_000, 50_000) } }],
    "a clamp past the least" => [/A fraction of -40000.0/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f.clamp(-50_000, -40_000) } }],
    "a power past" => [/`\*\*`|whole number/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f**40_000 } }],
    "between no number" => [/A fraction of NaN/, proc { f = 0.5; m = 0; game_loop { f += 1.0; m += 1 if f.between?(Float::NAN, 2.0) } }],
    "a clamp to no number" => [/A fraction of NaN/, proc { f = 0.5; m = 0.0; game_loop { f += 1.0; m = f.clamp(Float::NAN, 2.0) } }],
    "past in a place" => [/A fraction of 40000.5/, proc { m = 1.5; game_loop { m = 40_000.5 } }],
    "past at the start" => [/A fraction of 40000.5/, proc { m = 0; o = 40_000.5; game_loop { o -= 1.0; m += 1 } }],
    "past in a local" => [/A fraction of 40000.5/, proc { n = 0; m = 0.0; game_loop { n += 1; x = 1.5; x = 40_000.5 if n > 1; m = x } }],
    "past on a side" => [/A fraction of 40000.5/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n > 1 ? 40_000.5 : 1.5 } }],
    "past in an Array" => [/A fraction of 40000.5/, proc { xs = [1.5]; m = 0.0; game_loop { xs[0] = 40_000.5; m = xs[0] } }],
    "past in an Array at the start" => [/A fraction of 40000.5/, proc { xs = [1.5, 40_000.5]; m = 0.0; game_loop { xs[0] = 2.5; m = xs[0] } }],
    "past filling an Array" => [/A fraction of 40000.5/, proc { n = 0; m = 0.0; game_loop { n += 1; xs = Array.new(2, 40_000.5); xs[0] = 1.5; m = xs[n & 1] } }],
    "past in an object" => [/A fraction of 40000.5/, proc { n = 0; m = 0.0; @p = FractionPart.new(1.5); game_loop { n += 1; @p = FractionPart.new(40_000.5) if n > 1; @p.x += 1.0; m = @p.x } }],
    "a divisor too small" => [/Dividing by 1.0e-06/, proc { n = 0; m = 0.0; game_loop { n += 1; m = n / 0.000001 } }],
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
    skip_when_shortcut_is_off(:place_checks, "it holds that no check is made")
    skip_when_shortcut_is_off(:copies_left_out, "a copy of a number hides that it is known to fit")
    program = built_program(:compiled) do
      m = 0.0
      n = 0; game_loop { n += 1; m = ((n & 15) * 0.25) + ((n & 15) + 0.5) }
    end

    assert_empty(program.walk.select { |each_node| each_node.kind == :stop })
  end
end
