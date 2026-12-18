# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `String#byteslice` and `getbyte` of a String setup holds, read at places written out: a Hash's
# bytes sliced in the game's own code, as a ROM's bytes are in a routine that reads a whole file.
class TestStringByteslice < Minitest::Test
  include RubyAnswers

  def test_a_slice_of_bytes_reads_as_ruby_gives_it
    agrees("rom.byteslice(2, 3).bytes, rom.byteslice(5..).size, rom.getbyte(1)", reads: %i[a b c d], passes: 2, on: COMPILER) do
      rom = [10, 11, 12, 13, 14, 15, 16, 17].pack("C*")
      a = b = c = d = 0
      game_loop do
        picked = rom.byteslice(2, 3).bytes
        a = picked[0] + picked[2]
        b = rom.byteslice(5..).size
        c = rom.getbyte(1)
        d = rom.byteslice(9, 2).nil? ? 1 : 0
      end
    end
  end

  def test_a_prefix_cut_from_a_symbols_name_reads_as_ruby_gives_it
    agrees("label.to_s.delete_prefix('effect_').to_i", reads: %i[a b], passes: 2, on: COMPILER) do
      label = :effect_12
      a = b = 0
      game_loop do
        a = label.to_s.delete_prefix("effect_").to_i
        b = label.to_s.delete_suffix("_12").size
      end
    end
  end
end
