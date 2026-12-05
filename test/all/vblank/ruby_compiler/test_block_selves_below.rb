# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose number a block bumps.
class BlockBelowCell
  attr_reader :n

  def initialize = @n = 1
  def bump = @n += 1
end

# A part a local of its own method reaches, and setup's do too where setup holds the same part.
class BlockBelowHolder
  def initialize(part) = @part = part

  def declare(game)
    part = @part
    game.func(:bump_below) { part.bump }
  end
end

# A part a block below changes, and a line above that reads it.
class TestBlockSelvesBelow < Minitest::Test
  include RubyAnswers

  # Built where a local of setup holds the part too, whatever is above: it is not refused as a part only that block reaches
  # (RubyCompiler::Places#refuse_changed_unreached!).
  def test_a_part_a_local_holds_is_read_above_the_block_that_changes_it
    agrees("cell.n above bump_below", reads: %i[m], passes: 3, on: COMPILER) do
      cell = BlockBelowCell.new
      m = 0
      repeat(1) { m = cell.n }
      BlockBelowHolder.new(cell).declare(self)
      game_loop do
        call :bump_below
        m = cell.n
      end
    end
  end
end
