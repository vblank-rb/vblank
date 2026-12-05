# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a part changes by a local only a later block has.
class UnreachedReadCell
  attr_reader :n

  def initialize = @n = 1
  def bump = @n += 1
end

# Holds a part where no local of setup reaches it, and declares a routine below whose own method has a local that does.
class UnreachedReadShelf
  class << self
    attr_accessor :cells
  end

  def self.declare_bump(game)
    cell = cells.first
    game.func(:bump_cell) { cell.bump }
  end
end

# A read of a part that no local of setup holds when the line is walked, which a block declared on a later line changes.
class TestPlacesChangedUnreached < Minitest::Test
  include RubyAnswers

  # The shelf is state of a class, which only the main Ractor may set.
  runs_on_the_main_ractor!

  def test_a_part_only_a_block_below_reaches_is_refused_where_a_line_above_reads_it
    refused("m = UnreachedReadShelf.cells.first.n", /A field of a part that only a block below this line reaches/, on: :compiled) do
      m = 0
      UnreachedReadShelf.cells = [UnreachedReadCell.new]
      repeat(1) { m = UnreachedReadShelf.cells.first.n }
      UnreachedReadShelf.declare_bump(self)
      game_loop { call :bump_cell }
    end
  end

  # One nothing changes is read as setup left it.
  def test_a_part_no_local_holds_that_nothing_changes
    agrees("m += UnreachedReadShelf.cells.first.n", reads: %i[m], passes: 2, on: COMPILER) do
      UnreachedReadShelf.cells = [UnreachedReadCell.new]
      m = 0
      game_loop { m += UnreachedReadShelf.cells.first.n }
    end
  end
end
