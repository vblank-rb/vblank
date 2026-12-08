# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# A SCREEN OF TILES WHOSE TILES ARE MORE THAN 64K, on the 32-bit flat build (variants: { dos: :flat }). A tile's
# pixels are then past the 64K a place of 16 bits reaches, so a cell holds where its tile is in units of
# Runtime::Scenery::TILE_UNIT bytes from where the tiles start, and the routines that draw, change, paint and turn them
# read it through 32 bits. Each game is held to the interpreter on every pass (DOS::CheckedRun).
class TestDOSFlatScenery < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  CHECKER = ("#.#.#.#.\n.#.#.#.#\n" * 4).freeze

  # 1100 tiles of 64 pixels are 70K by themselves, and the see-through ones of the second background come after them.
  TILES = 1100

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: :flat }, &game).program(console: :dos)
  private def checked(frames:, &game) = DOS::CheckedRun.new.run(program_of(&game), frames: frames)

  # Public, as the games call back through it.
  def many_tiles(game, count)
    ManyTiles.declare(game, :many, count, :red)
  end

  # Tiles far into the set drawn as the view scrolls over all of them, a cell changed to a tile past 64K, and the
  # see-through tiles of another background (their masks too are past it) over those.
  def test_a_view_over_tiles_past_64k_scrolls_and_changes_a_cell
    test = self
    program = program_of do
      screen :tiled, backdrop: :black
      map = test.many_tiles(self, TILES)
      image(:checker, "#" => :yellow, "." => :transparent) { CHECKER }
      tiles :over, "C" => :checker
      field = background :field, tiles: :many, map: map
      background :top, tiles: :over, map: Array.new(8) { "C" * 12 }
      step = var :step, 0
      game_loop do
        step += 1
        field.scroll_to step * 13, step * 29
        field.set_tile 3, 2, TILES - 1 if step == 3
      end
    end
    DOS::CheckedRun.new.run(program, frames: 12)

    assert_operator DOS.new.build(program).bytes.bytesize, :>, 70_000, "the tiles are more than one segment"
  end

  # A background that turns reads its cells through the turn's own routine.
  def test_a_turning_background_over_tiles_past_64k
    test = self
    checked(frames: 6) do
      screen :rotozoom, backdrop: :black
      map = test.many_tiles(self, TILES)
      image(:checker, "#" => :yellow, "." => :transparent) { CHECKER }
      tiles :over, "C" => :checker
      background :field, tiles: :many, map: map
      top = background :top, tiles: :over, map: Array.new(16) { |r| (r.even? ? "C" : "C") * 16 }
      angle = var :angle, 0
      game_loop do
        angle += 9
        top.rotate! angle
      end
    end
  end

  # Tiles painted from a list, laid after 70K of other tiles: the run writes each pixel and its mask through 32 bits.
  def test_tiles_painted_from_a_list_past_64k
    test = self
    checked(frames: 8) do
      screen :tiled, backdrop: :blue
      map = test.many_tiles(self, TILES)
      background :big, tiles: :many, map: map
      colors :ink, %i[transparent white red green]
      canvas = list :canvas, capacity: 96, width: :byte
      repeat(60) { |i| canvas.push i * 37 }
      box = tiles :box, from: canvas, count: 3, colors: :ink
      field = background :field, tiles: :box, map: Array.new(4) { [1, 2, 3, 1, 2] }
      step = var :step, 0
      game_loop do
        step += 1
        canvas[step] = step * 13
        box.changed
        field.scroll_to 0 - step, step
      end
    end
  end
end
