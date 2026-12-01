# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What each part below adds to.
class BlockSelfTotal
  attr_accessor :n

  def initialize = @n = 0
end

# A part whose initialize declares a routine of its name, changing its own fields.
class BlockSelfRoutine
  attr_reader :k

  def initialize(game, name, total, by)
    @k = 0
    @last = nil
    @xs = [1, 2]
    @total = total
    @by = by
    game.func(name) do
      @k += 1
      @last = (@last || 10) + 1
      @xs[0] += 1
      @total.n += (@k * @by) + @last + @xs.sum
    end
  end
end

# A part whose method declares the game's loop, or whose initialize does.
class BlockSelfLoop
  def initialize(game, total, shown, at_once: false)
    @game = game
    @n = 0
    @total = total
    @shown = shown
    @inner = BlockSelfTotal.new
    run if at_once
  end

  def run
    @game.game_loop do
      @n += 1
      @inner.n += @n
      @total.n += @inner.n
      @game.call :bonus
      @shown.store!(@total.n)
    end
  end
end

# A part that no local of setup holds, reached as the `self` of a game block that its own method declares.
# A part that a local of its own method reaches and setup's do not.
class BlockSelfBelow
  def initialize(part) = @part = part

  def declare(game)
    part = @part
    game.func(:bump_below) { part.bump }
  end
end

class BlockSelfCell
  attr_reader :n

  def initialize = @n = 1
  def bump = @n += 1
end

class TestBlockSelves < Minitest::Test
  include RubyAnswers

  def test_a_part_no_local_holds
    agrees("Hud.new(self)", reads: %i[m], passes: 4, on: COMPILER) do
      total = BlockSelfTotal.new
      BlockSelfRoutine.new(self, :count, total, 1)
      m = 0
      game_loop do
        call :count
        m += total.n
      end
    end
  end

  # Two of one class are two, in the order they are made.
  def test_two_parts_no_local_holds
    agrees("two of a class", reads: %i[m], passes: 4, on: COMPILER) do
      total = BlockSelfTotal.new
      BlockSelfRoutine.new(self, :one, total, 1)
      BlockSelfRoutine.new(self, :hundred, total, 100)
      m = 0
      game_loop do
        call :one
        2.times { call :hundred }
        m += total.n
      end
    end
  end

  # The part is one object whichever way it is reached.
  def test_a_part_reached_another_way_too
    agrees("self, a local and an Array", reads: %i[m n], passes: 4, on: COMPILER) do
      total = BlockSelfTotal.new
      part = BlockSelfRoutine.new(self, :count, total, 1)
      holder = [part].freeze
      same = part
      m = 0
      n = 0
      func(:other) { total.n += 1000 }
      game_loop do
        call :count
        call :other
        m += holder[0].k + same.k + total.n
        n += 1 if holder[0].equal?(part) && part.k == same.k
      end
    end
  end

  # ...and so is what it holds, changed through it before a block of the game's own changes it by its local.
  def test_a_loop_declared_in_initialize
    assert_equal 1120, played { |total, shown| BlockSelfLoop.new(self, total, shown, at_once: true) }
  end

  def test_a_loop_declared_by_a_method
    assert_equal 1120, played { |total, shown| BlockSelfLoop.new(self, total, shown).run }
    assert_equal 1120, played { |total, shown| loops = BlockSelfLoop.new(self, total, shown); loops.run }
  end

  # The last part is past where the search for a path gives up, and a method that declares a `func` below has a local that
  # holds it. Ruby reads 2 on the first pass: the line was read as setup left it.
  def test_a_part_only_a_block_below_reaches_is_refused_where_a_line_above_reads_it
    cells = VBlank::RubyCompiler::Places::MOST_OBJECTS_SEARCHED + 1
    refused("m = cells.last.n", /A field of a part that only a block below this line reaches/, on: :compiled) do
      store = Array.new(cells) { BlockSelfCell.new }
      m = 0
      game_loop do
        call :bump_below
        m = store.last.n
      end
      BlockSelfBelow.new(store.last).declare(self)
    end
  end

  # One nothing changes is read as setup left it.
  def test_a_part_past_the_search_for_a_path_that_nothing_changes
    cells = VBlank::RubyCompiler::Places::MOST_OBJECTS_SEARCHED + 1
    agrees("m += cells.last.n", reads: %i[m], passes: 2, on: COMPILER) do
      store = Array.new(cells) { BlockSelfCell.new }
      m = 0
      game_loop { m += store.last.n }
    end
  end

  # The total after four passes: the loop adds 1, 3, 6 and 10, and the routine 275 on each.
  private def played(&loop)
    game = VBlank.game("SELVES", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      total = BlockSelfTotal.new
      shown = var(:shown, 0)
      instance_exec(total, shown, &loop)
      func(:bonus) { total.n += 275 }
    end
    game_player.run(game.program, frames: 4)[:shown]
  end
end
