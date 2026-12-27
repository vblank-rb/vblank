# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_big_maps"

# A background with a map bigger than the console's plane, on the Sega Genesis: levels several
# screens long scrolled from end to end, and everything else such a background does there. Every run
# that plays games as the Genesis plays these, so the cartridge, and the game as C, JavaScript and
# Ruby, are each held to the interpreter pass by pass. What every console that makes big maps does
# is in test/all/vblank/builder/test_big_maps.rb; what the cartridge spends is in
# test/lowering/genesis/vblank/ir/backends/genesis/test_genesis_big_map_cost.rb.
class TestBigMapsOnTheGenesis < Minitest::Test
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

  # Sizes that are no multiple of the plane's, each just past it one way or both.
  def test_maps_just_past_the_plane_scroll_to_their_far_edges
    assert_walked_end_to_end(65, 20, 5, 0, name: "BIG65W")
    assert_walked_end_to_end(20, 65, 0, 5, name: "BIG65H")
    assert_walked_end_to_end(97, 45, 5, 3, name: "BIG97B")
  end

  # From more than a screen off one corner to more than a screen past the corner across from it, on
  # both diagonals: every edge and corner of the map comes into the view and leaves it.
  def test_a_view_that_crosses_every_edge_and_corner
    map = scrambled(70, 66)
    assert_backends_agree(walk(17, 13, start: [-380, -300], map: map), frames: 70, name: "BIGEDGE1")
    assert_backends_agree(walk(-17, 13, start: [620, -300], map: map), frames: 70, name: "BIGEDGE2")
    assert_backends_agree(walk(17, -13, start: [-380, 580], map: map), frames: 70, name: "BIGEDGE3")
  end

  # Where the view turns about every pass, the column and the row coming in are on either side.
  def test_a_view_that_turns_about_every_pass
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(150, 100)
      x = 100
      y = 80
      pass = 0
      game_loop do
        pass += 1
        step = 11
        step = -13 if pass.odd?
        x += step
        y += step
        x += 9
        ground.scroll_to x, y
      end
    end
    [8, 15, 30, 31].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGTURN") }
  end

  # Several cells a pass, both ways at once: more than one column and row come in each time.
  def test_a_view_that_moves_several_cells_a_pass
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(200, 150)
      x = -40
      y = -20
      game_loop do
        x += 27
        y += 19
        ground.scroll_to x, y
      end
    end
    [5, 20, 45].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSEV") }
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

  # A tile picked as the game runs, and more tiles than two bits a cell can tell apart.
  def test_picked_tiles_of_many_kinds_stay_where_they_are_put
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      ground = background :ground, tiles: :ground, map: test.scrambled(150, 100)
      pass = 0
      x = 0
      game_loop do
        pass += 1
        x += 8
        4.times do |i|
          which = (pass + i) % 4
          ground.set_tile (pass * 3) + i, 4 + i, which
          ground.set_tile pass + i, 12, "w" if i == 2
        end
        ground.scroll_to x, 0
      end
    end
    [10, 30].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGPICK") }
  end

  # A map the game changes, handed over to another and back: the map come back to is as declared,
  # and a cell set in the same pass as the change goes, as the interpreter has it.
  def test_a_changed_map_handed_over_and_back_is_as_declared
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      rooms = background :ground, tiles: :ground,
                                  map: { wide: test.scrambled(100, 40, seed: 3), tall: test.scrambled(40, 90, seed: 4),
                                         tiny: test.scrambled(5, 3, seed: 5) }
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
        rooms.show_map :tiny if pass == 22
        rooms.set_tile 4, 2, "w" if pass == 23
        rooms.set_tile 6, 2, "w" if pass == 23 # past the tiny map: nothing
        rooms.show_map :wide if pass == 26
        rooms.scroll_to x, x
      end
    end
    [5, 9, 12, 15, 20, 24, 28].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGRM") }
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

  # A scene's small map goes up over a big one on the same plane, and nothing of the big one shows.
  def test_a_small_map_of_a_scene_after_a_big_one
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      big = test.scrambled(100, 90)
      small = test.scrambled(20, 12, seed: 3)
      scene(:field) do
        ground = background :ground, tiles: :ground, map: big
        ground.scroll_to pass, pass
      end
      scene(:house) do
        room = background :room, tiles: :ground, map: small
        room.scroll_to 0, 0
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 6
        mode = 0 if pass == 10
        call({ 0 => :field, 1 => :house }, number: mode)
      end
    end
    [5, 8, 13].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSM") }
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

  # With a recording playing, the processor writes the whole view of a jump, since a copy by the
  # video chip stops the sound processor that plays it.
  def test_a_jump_while_a_recording_plays
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      hum = sample :hum, pcm: Array.new(800) { |i| (i % 40) - 20 }
      ground = background :ground, tiles: :ground, map: test.scrambled(300, 200)
      hum.play loop: true
      x = 0
      y = 0
      pass = 0
      game_loop do
        pass += 1
        x += 3
        y += 2
        if pass == 5
          x = 1700
          y = 900
        end
        ground.set_tile 214 + pass, 115, "w"
        ground.scroll_to x, y
      end
    end
    [4, 5, 6, 20].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGHUM") }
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

  # The other layer's map 64 cells tall makes the planes 64 tall, and the big map goes round in
  # them.
  def test_a_big_map_beside_a_tall_small_one
    test = self
    prog = program do
      screen :tiled
      test.tileset(self)
      back = background :back, tiles: :ground, map: test.scrambled(64, 64, seed: 2)
      front = background :front, tiles: :ground, map: test.scrambled(130, 90, seed: 9, holes: true)
      x = 0
      game_loop do
        x += 5
        back.scroll_to x, x
        front.scroll_to x * 2, x * 3
      end
    end
    [6, 25, 60].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGTALL") }
  end

  # The big map beside a screen-sized one, and a sprite that stands still over both.
  def test_a_big_map_beside_a_screen_sized_one_and_a_sprite
    test = self
    prog = compiled_program do
      screen :tiled
      test.tileset(self)
      sky = background :sky, tiles: :ground, map: ["b" * 32] * 32
      ground = background :ground, tiles: :ground, map: test.scrambled(130, 90, seed: 9, holes: true)
      sprite :w, at: [100, 60]
      x = 0
      game_loop do
        x += 5
        sky.scroll_to 0, 0
        ground.scroll_to x, x
      end
    end
    [6, 25, 60].each { |frames| assert_backends_agree(prog, frames: frames, name: "BIGSKY") }
  end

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
end
