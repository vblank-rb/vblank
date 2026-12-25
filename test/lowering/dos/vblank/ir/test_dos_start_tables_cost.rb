# frozen_string_literal: true

require "test_helper"

# A table of the numbers a list starts with (IR::StartTables) never grows a DOS program. A game
# whose other lines copy no table takes the runtime's copy routine for it, which is most of what the
# table costs there.
class TestDOSStartTablesCost < Minitest::Test
  include VBlank::IR::Build

  # Few numbers, more than the pushes must number for a table to pay, and many.
  COUNTS = [9, 16, 20, 22, 24, 28, 32, 64].freeze

  def test_a_table_of_one_byte_numbers_never_grows_the_program = assert_never_grows { |i| (i * 7) % 120 }

  def test_a_table_of_four_byte_numbers_never_grows_the_program = assert_never_grows { |i| (i * 40_009) % 100_000 }

  private def assert_never_grows(&number)
    COUNTS.each do |count|
      numbers = Array.new(count, &number)

      assert_operator bytes_of(numbers, fold: true), :<=, bytes_of(numbers, fold: false), "#{count} numbers"
    end
  end

  private def bytes_of(numbers, fold:)
    at = var_ref(:at)
    game = program(screen(:bitmap), list_new(:row, numbers.size), *numbers.map { |number| list_push(:row, number) },
                   set(:at, int(0)), loop_(list_set(:row, at, list_get(:row, at)), wait_vblank), console: :dos)
    VBlank::IR::StartTables.new(game).fold! if fold
    VBlank::IR::Backends::DOS.new.build(game).bytes.bytesize
  end
end
