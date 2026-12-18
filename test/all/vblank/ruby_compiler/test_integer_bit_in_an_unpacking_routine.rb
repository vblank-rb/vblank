# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "made_up_original"
require "tmpdir"

# `number[bit]`, the bit of a whole number (0 or 1): in an unpacking routine, and of a number the
# game works out as it plays.
class TestIntegerBitInAnUnpackingRoutine < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_bit_of_a_number_the_routine_works_out_reads_as_ruby_gives_it
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            mixes = 4
            mixes.times do |mix|
              [0, 1].each_with_index do |change, bit|
                given[:out][(mix * 2) + change] = mix[bit] + (copy.byte(SPEEDS_AT) & 0)
              end
            end
          end
        end
        out = table :out, pack[:out]
        a = b = c = d = e = f = 0
        game_loop do
          a = out[1]
          b = out[2]
          c = out[3]
          d = out[4]
          e = out[5]
          f = out[7]
        end
      end

      bits = (0...4).flat_map { |mix| [mix[0], mix[1]] }
      assert_equal [bits[1], bits[2], bits[3], bits[4], bits[5], bits[7]],
                   %i[a b c d e f].map { |name| player[name] }
    end
  end

  def test_a_bit_of_a_number_the_game_works_out_agrees_with_ruby
    agrees("n[0], n[2], n[at], n[-1]", reads: %i[a b c d], passes: 9, on: COMPILER) do
      n = 0
      at = 0
      a = b = c = d = 0
      game_loop do
        n += 3
        at = (at + 1) % 4
        a = n[0]
        b = n[2]
        c = n[at]
        d = n[-1]
      end
    end
  end
end
