# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A known number past what the number beside it can hold (RubyCompiler::PastNumbers): never equal, and known to be
# bigger or smaller. test_fractions.rb holds those beside a fraction, out of an Array.
class TestPastNumbers < Minitest::Test
  include RubyAnswers

  # Each would be 1, 2 or 3 if it wrapped.
  def test_a_whole_number_compared
    agrees("n and 2**32 + 1", reads: %i[m n k], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      k = 0
      game_loop do
        n += 1
        m += 1 if n == 4_294_967_297 || 4_294_967_298 == n || n > 4_294_967_297 || n <= -4_294_967_297 || 4_294_967_297 < n
        m += 10 if n != 4_294_967_297 && n < 4_294_967_297 && n >= -4_294_967_297 && n < 2_147_483_648
        m += 100 if n.between?(-4_294_967_297, 4_294_967_297) && n.between?(1, 4_294_967_297) && n.between?(-4_294_967_297, 9)
        m += 1000 if n.between?(4_294_967_297, 4_294_967_299) || n.between?(-4_294_967_299, -4_294_967_297)
        k = ((n <=> 4_294_967_297) * 100) + ((4_294_967_297 <=> n) * 10) + (n <=> -4_294_967_297)
        k += n.clamp(-4_294_967_297, 4_294_967_297) + n.clamp(2..4_294_967_297) + n.clamp(..2)
        k += [n, 4_294_967_297].min + [n + 1, -4_294_967_297].max
        k += 1000 if [n, 4_294_967_297].max == 4_294_967_297 && [n + 1, -4_294_967_297].min < 0 && !n.allbits?(0xffff_ffff)
      end
    end
  end

  def test_a_case
    agrees("when 2**32 + 1", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        case n
        when 4_294_967_297 then m += 1
        when 4_294_967_298, 3 then m += 10
        when 4_294_967_290..4_294_967_310 then m += 100
        when -4_294_967_297..4_294_967_297 then m += 1000
        end
        case 4_294_967_297
        when n then m += 10_000
        end
      end
    end
  end

  def test_an_array_s_items
    agrees("xs.include?(2**32 + 1)", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      xs = [1, 2]
      ys = [1, nil]
      game_loop do
        n += 1
        xs[0] = n
        ys[0] = n
        zs = [n, 2]
        zs << 4
        m += 1 if xs.include?(4_294_967_297) || xs.member?(4_294_967_298.0) || xs.include?(Float::INFINITY) || xs.include?(Float::NAN)
        m += 10 if ys.include?(4_294_967_297) || zs.include?(4_294_967_298) || [n, 3].include?(4_294_967_297)
        m += 100 if xs[0] == 4_294_967_297 || xs[n & 1] == 4_294_967_297 || ys[n & 1] == 4_294_967_297 || xs.first == 4_294_967_298
        m += 1000 if xs.include?(n) && xs.include?(2.0) && ys.include?(nil)
      end
    end
  end

  def test_an_array_of_fractions
    agrees("xs.include?(65537.0)", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      xs = [1.5, 2.0]
      game_loop do
        n += 1
        xs[0] = n * 0.5
        m += 1 if xs.include?(65_537.0) || xs.include?(65_537) || xs.include?(65_538.0) || xs.include?(Float::INFINITY) || xs.include?(-Float::NAN)
        m += 10 if xs[n & 1] == 65_537.0 || xs.first == 65_537
        m += 100 if xs.include?(0.5) || xs.include?(1)
      end
    end
  end

  REFUSED = {
    "the bits of a negative number" => [/A test of whether a number is 4294967295 .* compare with -1\./m, proc { n = 0; m = 0; game_loop { n -= 1; m += 1 if n == 4_294_967_295 } }],
    "its bits in an Array" => [/A test of whether a number is 4294967295/, proc { n = 0; m = 0; xs = [1]; game_loop { n -= 1; xs[0] = n; m += 1 if xs.include?(4_294_967_295) } }],
    "a remainder" => [/A whole number of 4294967297/, proc { n = 0; m = 0; game_loop { n += 1; m = n % 4_294_967_297 } }],
    "a test of bits" => [/A whole number of 4294967297/, proc { n = 0; m = 0; game_loop { n += 1; m += 1 if n.allbits?(4_294_967_297) } }],
    "a clamp up" => [/A whole number of 4294967297/, proc { n = 0; m = 0; game_loop { n += 1; m = n.clamp(4_294_967_297..) } }],
    "a clamp down" => [/A whole number of -4294967297/, proc { n = 0; m = 0; game_loop { n += 1; m = n.clamp(..-4_294_967_297) } }]
  }.freeze

  REFUSED.each do |name, (phrase, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, phrase, on: :compiled, &game) }
  end
end
