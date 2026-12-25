# frozen_string_literal: true

require "test_helper"

# What the numbers a long Array starts with cost on the Advance: a table of them and one loop
# (IR::StartTables), not a statement for each.
class TestStartTablesCost < Minitest::Test
  # A program with a 1,000-number Array, its table of 1,000 bytes among it. A statement for each
  # number made it 61,000 bytes.
  ONE_ARRAY_BYTES_AT_MOST = 3_000

  # What a second Array that starts alike adds: its own loop and its own reads, and no table.
  SECOND_ARRAY_BYTES_AT_MOST = 600

  def test_a_long_array_setup_makes_takes_a_table_and_a_loop
    assert_operator bytes_of(arrays: 1), :<=, ONE_ARRAY_BYTES_AT_MOST
  end

  def test_two_arrays_that_start_alike_share_one_table
    assert_operator bytes_of(arrays: 2) - bytes_of(arrays: 1), :<=, SECOND_ARRAY_BYTES_AT_MOST
  end

  private def bytes_of(arrays:)
    game = VBlank.game("STARTNUMBERS", consoles: %i[gba]) do
      screen :bitmap
      first = Array.new(1000) { |i| (i * 7919) % 251 }
      second = Array.new(1000) { |i| (i * 7919) % 251 } if arrays > 1
      at = 0
      total = 0
      game_loop do
        total += first[at]
        first[at] = total % 251
        total += second[at] if second
        second[at] = total % 251 if second
        at = (at + 1) % 1000
      end
    end
    VBlank::IR::Backends::GBA.new.lower(game.program(console: :gba)).bytesize
  end
end
