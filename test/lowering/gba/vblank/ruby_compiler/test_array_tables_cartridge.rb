# frozen_string_literal: true

require "test_helper"
require "stringio"

# The Arrays the game never changes, read from the Advance's cartridge: every width of entry, every kind of
# item, places at both ends and past them, and a walk, against the interpreter's answer.
class TestArrayTablesCartridge < Minitest::Test
  def test_a_cartridge_reads_what_the_interpreter_does
    rom = VBlank.build("TABLES", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      bytes = [0, 255, 128, 7, 9]
      signed = [-128, 127, -1]
      halves = [65_535, 0, 300]
      signed_halves = [-32_768, 255, 32_767, 4]
      words = [70_000, -70_000, 5, 6]
      slopes = [0.5, -1.25, 2000.0]
      flags = [true, nil, false]
      kinds = [:fire, :ice, nil, :rock]
      gaps = [4, nil, 6]
      long = Array.new(100) { |n| ((n * 37) % 201) - 100 }
      a = -7
      n = 0
      total = 0
      slope = 0.0
      game_loop do
        n += 1
        a += 1
        total = (total * 3) + (bytes[a] || 1) + ((signed[a] || 2) * 5) + (halves[a] || 3) + (signed_halves[a] || 4)
        total += words[a & 3] - words[-1 - (a & 3)] + bytes[a % 5]
        total = (total * 3) + (flags[a] ? 1 : 2) + (flags[a].nil? ? 4 : 8) + (kinds[a] == :ice ? 16 : 32) + (kinds[a].nil? ? 64 : 128) + (gaps[a] || 256)
        slope += slopes[a % 3]
        total += 1 if slope > 1000.0
        total += 1 if bytes.include?(a) || long.include?(a * 30)
        long.each_with_index { |x, at| total += x * at if x > a }
        total &= 0xFFFFFF
        halt if n == 16
      end
    end
    played = Reference.new.run(rom.source_program, frames: 40)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 40, vars: rom.var_addresses)

    refute_equal 0, played[:total]
    assert_equal [played[:n], played[:total]], [cartridge.var(:n), cartridge.var(:total)]
  end
end
