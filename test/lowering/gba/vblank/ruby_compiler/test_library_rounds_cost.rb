# frozen_string_literal: true

require "test_helper"

# The rounds of a block the compiler walks for a verb of the library's. A library method that is
# walked as game code is walked at each place a game writes it, so a list it makes from what the
# game declared, a tile or a wall at a time, is made by the compiler at each place. Those lists are
# made by plain Ruby instead, and the walk makes no more rounds for more tiles or a larger map.
class TestLibraryRoundsCost < Minitest::Test
  # `set_tile` with a tile worked out in play picks from the list of every tile of the tileset.
  def test_a_tile_picked_in_play_walks_no_round_for_each_tile
    few = rounds_walked(picking_game(tiles: 2))
    many = rounds_walked(picking_game(tiles: 40))

    assert_equal few, many, "20 times the tiles walked #{many} rounds against #{few}"
  end

  # A background with walls keeps them as a table of a byte a cell, asked for by each `set_tile`.
  def test_the_table_of_walls_walks_no_round_for_each_cell
    small = rounds_walked(walled_game(cells: 32))
    large = rounds_walked(walled_game(cells: 64))

    assert_equal small, large, "a map of four times the cells walked #{large} rounds against #{small}"
  end

  # A background that walks between areas asks each area which tile a key names, at each `set_tile`.
  def test_a_key_every_area_names_alike_walks_no_round_for_each_area
    two = rounds_walked(areas_game(areas: 2))
    six = rounds_walked(areas_game(areas: 6))

    assert_equal two, six, "three times the areas walked #{six} rounds against #{two}"
  end

  private

  # The method each round of a block goes through, which the count below is of.
  ROUND = :walk_known_block

  # The rounds of a block the walk makes while +game+ is built.
  def rounds_walked(game)
    assert VBlank::RubyCompiler::Walk.private_method_defined?(ROUND), "no #{ROUND} to count"

    rounds = 0
    trace = TracePoint.new(:call) { |point| rounds += 1 if point.method_id == ROUND }
    trace.enable(target_thread: Thread.current) { game.program(console: :gba) }
    rounds
  end

  def picking_game(tiles:)
    VBlank.game("PICKS", consoles: %i[gba]) do
      screen :tiled
      colors :ink, [:transparent, :red]
      image(:dot, colors: :ink, width: 8, height: 8, places: Array.new(64, 1))
      set = self.tiles :set, (0...tiles).to_h { |at| [at.to_s, :dot] }
      board = background :board, tiles: set, map: [["0"] * 32] * 32
      at = 0
      game_loop do
        at = (at + 1) & 1
        board.set_tile at, 0, at
        board.set_tile at, 1, at
      end
    end
  end

  def walled_game(cells:)
    VBlank.game("WALLS", consoles: %i[gba]) do
      screen :tiled
      colors :ink, [:transparent, :red]
      image(:dot, colors: :ink, width: 8, height: 8, places: Array.new(64, 1))
      set = tiles :set, "#" => :dot, "." => :dot, solid: ["#"]
      board = background :board, tiles: set, map: [["#"] + (["."] * (cells - 1))] * cells
      at = 0
      game_loop do
        at = (at + 1) & 1
        board.set_tile at, 0, "."
        board.set_tile at, 1, "#"
      end
    end
  end

  # Areas whose tilesets all name "#" the same tile.
  def areas_game(areas:)
    VBlank.game("AREAS", consoles: %i[gba]) do
      screen :tiled
      colors :ink, [:transparent, :red]
      image(:dot, colors: :ink, width: 8, height: 8, places: Array.new(64, 1))
      names = (0...areas).map { |at| :"area#{at}" }
      sets = names.to_h { |name| [name, tiles(:"#{name}_set", "#" => :dot)] }
      world = background :world, tiles: sets, map: names.to_h { |name| [name, { "#{name}_room": [["#"] * 32] * 32 }] }
      at = 0
      game_loop do
        at = (at + 1) & 1
        world.set_tile at, 0, "#"
        world.set_tile at, 1, "#"
      end
    end
  end
end
