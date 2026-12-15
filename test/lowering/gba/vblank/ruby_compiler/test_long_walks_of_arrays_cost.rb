# frozen_string_literal: true

require "test_helper"

# A long walk of items that hold Arrays is written out only where the walk reads its items. One
# that reads none needs nothing a table cannot hold, so it stays a loop the game runs, and its
# code is the same size however many items there are.
class TestLongWalksOfArraysCost < Minitest::Test
  FEW = Array.new(100) { |at| [at, at % 7].freeze }.freeze
  MANY = Array.new(400) { |at| [at, at % 7].freeze }.freeze

  # A loop's bound can take an instruction more or less to load; a written-out round is several.
  BOUND_INSTRUCTIONS = 8

  def test_a_walk_that_reads_the_place_alone_stays_a_loop
    few = emitted_size do
      n = 0
      game_loop { FEW.each_with_index { |_pair, at| n = (n + at) & 0xFFFF } }
    end
    many = emitted_size do
      n = 0
      game_loop { MANY.each_with_index { |_pair, at| n = (n + at) & 0xFFFF } }
    end

    assert_in_delta few, many, BOUND_INSTRUCTIONS * 4
  end

  def test_a_walk_by_each_that_names_nothing_it_reads_stays_a_loop
    few = emitted_size do
      n = 0
      game_loop { FEW.each { |_pair| n = (n + 1) & 0xFFFF } }
    end
    many = emitted_size do
      n = 0
      game_loop { MANY.each { |_pair| n = (n + 1) & 0xFFFF } }
    end

    assert_in_delta few, many, BOUND_INSTRUCTIONS * 4
  end

  private def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
