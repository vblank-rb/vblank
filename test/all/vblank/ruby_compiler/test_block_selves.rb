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
      @shown = @total.n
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

# A part no local holds, whose routine reads an Array it never changes, then gives an empty Array of its own its
# first item: the build learns what that Array holds, and builds the game again knowing it.
class BlockSelfLearner
  def initialize(game, total, name)
    @items = []
    @weights = [1, 2]
    @total = total
    game.func(name) do
      @total.n += @weights.sum
      @items << 3 if @items.empty?
      @total.n += @items.sum
    end
  end
end

# A drop drawn as a sprite, and a part no local holds whose routine adds one to an Array of its own drawn as sprites.
BlockSelfDrop = Struct.new(:x, :y) { drawn_as :drop }

class BlockSelfDropper
  def initialize(game)
    @drops = Array.new(capacity: 2)
    game.func(:drop) do
      @drops << BlockSelfDrop.new(40, 40) if @drops.empty?
      @drops.each { |drop| drop.y += 1 }
    end
  end
end

# The same part as a class inside a module, whose name holds `::`.
module BlockSelfModule
  class Dropper < BlockSelfDropper; end
end

# A part no local holds whose routine reads its Array before it changes it.
class BlockSelfReadsFirst
  def initialize(game, total, name)
    @items = nil
    game.func(name) do
      @items ||= [1, 2]
      total.n += @items.sum
      @items[0] += 1
    end
  end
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

  # An Array of setup's own is met first, and the Array of a part no local holds only once that part's routine is walked:
  # the Array is found as changed, though the places of the first were looked up before the part was known.
  def test_an_array_of_a_part_met_after_another_array_is_found_changed
    agrees("other[0] += 1, then the part's routine", reads: %i[m], passes: 4, on: COMPILER) do
      total = BlockSelfTotal.new
      other = [1, 2]
      BlockSelfReadsFirst.new(self, total, :count)
      m = 0
      game_loop do
        other[0] += 1
        m += other[0]
        call :count
        m += total.n
      end
    end
  end

  # The build that learns what the parts' Arrays hold runs again, and finds each part again by its class, the second
  # before that build has met it.
  def test_two_parts_no_local_holds_whose_arrays_the_build_learns
    program = built_program(:compiled) do
      total = BlockSelfTotal.new
      BlockSelfLearner.new(self, total, :learn)
      screen :tiled
      image(:dot, "#" => :white) { Minitest::Test::SOLID_TILE }
      first = sprite(:dot, at: [8, 8])
      second = sprite(:dot, at: [12, 8])
      depths = [2, 1]
      draw_in_order(first, second) { |dot| depths.sum + dot.x }
      BlockSelfLearner.new(self, total, :learn_too)
      m = 0
      game_loop do
        call :learn
        call :learn_too
        m = total.n
      end
    end
    # Each pass, each part adds its weights, 3, and its one item, 3.
    assert_equal 12 * 4, game_player.run(program, frames: 4)[:m]
  end

  # The Array a part no local holds draws: the build that learns its Struct runs again, and finds the part by its class.
  def test_a_part_no_local_holds_whose_array_is_drawn_as_sprites
    program = built_program(:compiled) do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      BlockSelfDropper.new(self)
      game_loop { call :drop }
    end
    screen = game_player.run(program, frames: 6).screen
    assert_equal VBlank::Graphics::Color.resolve(:white), screen.pixel(44, 48)
  end

  # A part of a class inside a module draws its Array as one of a class of its own name does.
  def test_a_part_of_a_class_inside_a_module_whose_array_is_drawn_as_sprites
    program = built_program(:compiled) do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      BlockSelfModule::Dropper.new(self)
      game_loop { call :drop }
    end
    screen = game_player.run(program, frames: 6).screen
    assert_equal VBlank::Graphics::Color.resolve(:white), screen.pixel(44, 48)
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

  # The last of many parts, which a block below changes and a local of setup reaches too, is found by that local however
  # many parts come before it.
  def test_a_part_among_many_that_a_block_below_changes
    agrees("store.last.n after bump_below", reads: %i[m], passes: 3, on: COMPILER) do
      store = Array.new(25_000) { BlockSelfCell.new }
      m = 0
      BlockSelfBelow.new(store.last).declare(self)
      game_loop do
        call :bump_below
        m = store.last.n
      end
    end
  end

  # One nothing changes is read as setup left it.
  def test_a_part_among_many_that_nothing_changes
    cells = 25_000
    agrees("m += cells.last.n", reads: %i[m], passes: 2, on: COMPILER) do
      store = Array.new(cells) { BlockSelfCell.new }
      m = 0
      game_loop { m += store.last.n }
    end
  end

  # The total after four passes: the loop adds 1, 3, 6 and 10, and the routine 275 on each.
  private def played(&loop)
    game = VBlank.game("SELVES", consoles: [game_console]) do
      screen :bitmap
      total = BlockSelfTotal.new
      shown = var(:shown, 0) # var: a part's field writes it, which would change only a copy of a plain number
      instance_exec(total, shown, &loop)
      func(:bonus) { total.n += 275 }
    end
    game_player.run(game.program, frames: 4)[:shown]
  end
end
