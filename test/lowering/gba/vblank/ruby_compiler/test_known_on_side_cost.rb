# frozen_string_literal: true

require "test_helper"

# What a local first set to a number written in the code under a test the game makes costs on the Advance, in the
# bytes of ARM the GBA lowering emits (Walk#keep_known_on_side): on its side it is the number, so a sum with it is
# worked out while building, and the one cost past the line by hand is the store that code after the test reads.
# A straight run of instructions, so its size is its cost (.claude/testing/costs.md).
class TestKnownOnSideCost < Minitest::Test
  # A whole number put in a variable: the number and the variable's address, each from the pool beside the code, and
  # the store. A local made a variable as it is set reads it back at each use too, which this does not.
  STORE_OF_A_NUMBER = 16

  def test_a_local_set_on_a_side_costs_its_store_past_the_number_by_hand
    assert_operator kept_on_side - by_hand, :<=, STORE_OF_A_NUMBER, "left = 10; m += left + 3 emits more than its store past m += 13"
  end

  private

  def kept_on_side
    emitted_size do
      m = 0
      game_loop do
        m += 1
        if m.odd?
          left = 10
          m += left + 3
          m += left * 2
        end
      end
    end
  end

  def by_hand
    emitted_size do
      m = 0
      game_loop do
        m += 1
        if m.odd?
          m += 13
          m += 20
        end
      end
    end
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
