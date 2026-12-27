# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_big_maps"

# A background with a map bigger than the console's grid, on the Super Nintendo: levels several
# screens long scrolled from end to end, and everything else such a background does there. Every run
# that plays games as the Super Nintendo plays these, so the cartridge, and the game as C,
# JavaScript and Ruby, are each held to the interpreter pass by pass. What every console that makes
# big maps does is in test/all/vblank/builder/test_big_maps.rb; what the cartridge spends is in
# test/lowering/snes/vblank/ir/backends/snes/test_snes_big_map_cost.rb.
class TestBigMapsOnTheSuperNintendo < Minitest::Test
  include Differential
  include BigMapsGames

  # A view walked from one corner of a map to past the other, +step_x+ and +step_y+ pixels a pass.
  private def assert_walked_end_to_end(cols, rows, step_x, step_y, name:)
    frames = [[cols, step_x], [rows, step_y]].reject { |_, step| step.zero? }.map { |cells, step| (cells * 8) / step }.max
    assert_backends_agree(walk(step_x, step_y, map: scrambled(cols, rows)), frames: frames, name: name)
  end

  def test_a_level_300_tiles_wide_scrolls_from_end_to_end
    assert_walked_end_to_end(300, 20, 7, 0, name: "BIG300W")
  end

  def test_a_level_300_tiles_tall_scrolls_from_end_to_end
    assert_walked_end_to_end(30, 300, 0, 7, name: "BIG300H")
  end

  def test_a_level_large_both_ways_scrolls_corner_to_corner
    assert_walked_end_to_end(300, 200, 7, 5, name: "BIG300B")
  end

  # --- cells the game changes, seen again where the view comes back ---

  def test_a_cell_changed_far_from_the_view_is_there_when_the_view_arrives
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(150, 100)
      pass = 0
      x = 0
      y = 0
      game_loop do
        pass += 1
        if pass == 2
          ground.set_tile 100, 60, "w"
          ground.set_tile 101, 61, "r"
          ground.set_tile 3, 2, "b" # on screen
          ground.set_tile 149, 99, "g"
          ground.set_tile 150, 99, "g" # past the map: nothing
          ground.set_tile(-1, 0, "g")
        end
        if pass == 6
          x = 760
          y = 440
        end
        if pass == 10
          x = 0
          y = 0
        end
        if pass == 14
          x = 960
          y = 640
        end
        ground.scroll_to x, y
      end
    end
    [4, 9, 13, 17].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSET") }
  end

  def test_cells_changed_every_pass_along_a_walking_view
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(150, 100)
      x = 0
      column = 0
      game_loop do
        x += 9
        column += 2
        ground.set_tile column, 5, "w"
        ground.set_tile column + 30, 9, "r"
        ground.scroll_to x, 0
      end
    end
    [20, 40].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSETW") }
  end

  # A map the game changes, handed over to another and back: the map come back to is as declared,
  # and a cell set in the same pass as the change goes, as the interpreter has it.
  def test_a_changed_map_handed_over_and_back_is_as_declared
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      rooms = background :ground, tiles: :ground,
                                  map: { wide: test.scrambled(100, 40, seed: 3), tall: test.scrambled(40, 90, seed: 4) }
      pass = 0
      x = 0
      game_loop do
        pass += 1
        x += 2
        rooms.set_tile 10, 3, "w" if pass == 3
        rooms.set_tile 11, 4, "r" if pass == 3
        rooms.show_map :tall if pass == 8
        rooms.set_tile 5, 70, "w" if pass == 10
        if pass == 14
          rooms.set_tile 6, 3, "w"
          rooms.show_map :wide
        end
        rooms.set_tile 90, 3, "w" if pass == 16
        rooms.scroll_to x, x
      end
    end
    [5, 9, 12, 15, 20].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGRM") }
  end

  # Left by a scene and come back to, a changed map is as declared.
  def test_a_changed_map_of_a_scene_come_back_to_is_as_declared
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      big = test.scrambled(100, 90)
      scene(:field) do
        ground = background :ground, tiles: :ground, map: big
        ground.set_tile 3, 3, "w" if pass == 3
        ground.set_tile 70, 3, "w" if pass == 3
      end
      scene(:menu) { nil }
      game_loop do
        pass += 1
        mode = 1 if pass == 6
        mode = 0 if pass == 9
        call({ 0 => :field, 1 => :menu }, number: mode)
      end
    end
    [5, 8, 11, 13].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGRC") }
  end

  # `held:` shows each pass's changes together on the next frame.
  def test_held_changes_of_a_big_map_show_together
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(100, 90), held: true
      pass = 0
      x = 0
      game_loop do
        pass += 1
        x += 3
        if pass == 6
          10.times { |i| ground.set_tile i + 4, 4, "w" }
          ground.set_tile 80, 4, "r"
        end
        ground.scroll_to x, 0
      end
    end
    [5, 7, 8, 20].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGH") }
  end

  # --- beside other layers ---

  def test_two_big_backgrounds_scroll_each_their_own_way
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      back = background :back, tiles: :ground, map: test.scrambled(90, 90, seed: 2)
      front = background :front, tiles: :ground, map: test.scrambled(130, 80, seed: 9, holes: true)
      x = 0
      game_loop do
        x += 3
        back.scroll_to x, x
        front.scroll_to 400 - (x * 2), x * 3
      end
    end
    [6, 25, 60].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIG2") }
  end

  def test_a_big_map_held_to_a_box
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(100, 90)
      x = 0
      game_loop do
        x += 3
        ground.show_only_inside 20, 20, 150, 90
        ground.scroll_to x, x
      end
    end
    [5, 25].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGBOX") }
  end

  def test_a_big_map_shown_above_a_row
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      floor = background :floor, tiles: :ground, map: ["r" * 32] * 32
      ground = background :ground, tiles: :ground, map: test.scrambled(100, 90), above_row: 48
      x = 0
      game_loop do
        x += 3
        floor.scroll_to 0, 0
        ground.scroll_to x, x
      end
    end
    [5, 25].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGAR") }
  end

  # A status bar never scrolls, so one whose maps are of different sizes is put up whole, and its
  # cells are set on the map showing.
  def test_a_status_bar_of_maps_of_different_sizes
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: ["g" * 32] * 32
      bar = status_bar :score, tiles: :ground, map: { short: ["r" * 16] * 2, long: ["b" * 30] * 2 }, top: 144
      pass = 0
      game_loop do
        pass += 1
        bar.set_tile 20, 0, "w" if pass == 3 # off the short map
        bar.set_tile 2, 0, "w" if pass == 3
        bar.show_map :long if pass == 6
        bar.set_tile 20, 0, "w" if pass == 8
        bar.show_map :short if pass == 11
        ground.scroll_to pass, 0
      end
    end
    [5, 7, 10, 13].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSB") }
  end

  # --- cells of many colors ---

  # Tiles of more colors than one of the console's color lists holds, scattered about a big map.
  def test_cells_of_many_colors_scroll_in_with_their_own
    colors = Array.new(24) { |at| VBlank::Graphics::Color.rgb(at, 31 - at, (at * 5) % 32) }
    prog = program do
      screen :tiled
      keys = ("a".."x").to_a
      keys.each_with_index do |key, at|
        image(:"t#{key}", "#" => colors[at]) { (["#" * 8] * 8).join("\n") }
      end
      tiles :many, keys.to_h { |key| [key, :"t#{key}"] }
      random = Random.new(11)
      ground = background :ground, tiles: :many,
                                   map: Array.new(90) { Array.new(90) { keys[random.rand(keys.size)] }.join }
      x = 0
      game_loop do
        x += 6
        ground.scroll_to x, x
      end
    end
    [3, 30].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGPAL") }
  end

  # A Super FX cartridge shows a tiled screen with the chip idle, and its big maps scroll alike.
  def test_a_super_fx_cartridge_scrolls_a_big_map
    map = scrambled(120, 80)
    test = self
    game = VBlank.game("BIGCHIP", consoles: %i[snes], variants: { snes: :superfx }) do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: map
      x = 0
      game_loop do
        x += 7
        ground.scroll_to x, x / 2
      end
    end
    assert_backends_agree(game.program(console: :snes, variant: :superfx), frames: 40, name: "BIGFX")
  end
end
