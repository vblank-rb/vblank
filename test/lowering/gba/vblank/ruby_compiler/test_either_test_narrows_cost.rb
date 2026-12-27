# frozen_string_literal: true

require "test_helper"

# What a test joined by `||` shows of a place that may be nil, on the Advance, in the bytes of ARM
# the GBA lowering emits (NilCalls#known_of_either). Where both sides show that the place is not
# nil, the lines under the test take a number, as they do under `x && (...)`: no check for nil, and
# no flag kept beside what is read with it. A small board game whose guard is written this way was
# a little bigger with them.
class TestEitherTestNarrowsCost < Minitest::Test
  # Each comparison of `||` asks for nil itself, where `piece && (...)` asks once before both: one
  # more test of the flag, four instructions. Under the test the two spellings are the same code.
  ASKED_AGAIN = 16

  def test_a_guard_of_either_of_two_numbers_costs_one_test_more_than_asking_for_nil_first
    assert_operator either_of_two, :<=, asked_for_first + ASKED_AGAIN,
                    "`piece == 1 || piece == 2` leaves piece able to be nil under it"
  end

  private

  def either_of_two
    emitted_size do |cells, way_of, at, total|
      piece = cells[at]
      total += way_of[piece] if piece == 1 || piece == 2
      cells[0] = total
    end
  end

  def asked_for_first
    emitted_size do |cells, way_of, at, total|
      piece = cells[at]
      total += way_of[piece] if piece && (piece == 1 || piece == 2)
      cells[0] = total
    end
  end

  def emitted_size(&pass)
    built = VBlank.game("COST", consoles: %i[gba]) do
      cells = [1, 2, 3, 4, 5]
      way_of = [0, 1, 2, 3, 4, 5].freeze
      at = 0
      total = 0
      game_loop do
        at += 1 if held(:a)
        instance_exec(cells, way_of, at, total, &pass)
      end
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
