# frozen_string_literal: true

require "test_helper"
require "snes_frames"

# A map put up on the Super Nintendo while the screen is on (a scene taking over, `show_map`) is
# copied over several blanks. It goes where the layer is not looking (SNES::MapPlaces), so the old
# picture stays whole until the new one, its sprites and its scroll, arrives in one blank.
class TestSNESMapChangeFrames < Minitest::Test
  include SNESFrames

  # A swap every PASSES_A_MAP passes, over PASSES passes.
  PASSES_A_MAP = 6
  PASSES = 26

  # Two scenes of 64×64 maps scrolled into their lower screens, with a sprite of its own in each.
  def test_two_scenes_of_64x64_maps_swap_whole
    first = SNESFrames.scattered(64, 64, seed: 3)
    second = SNESFrames.scattered(64, 64, seed: 5)
    game = VBlank.game("SWAP SCENES", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      image(:hero_art, "#" => :yellow) { (["#" * 8] * 8).join("\n") }
      hero = sprite :hero_art, at: [20, 40]
      mode = 0
      pass = 0
      scene(:one) do
        background(:a, tiles: :ground, map: first).scroll_to 150, 140
        hero.move_to 30, 40
      end
      scene(:two) do
        background(:b, tiles: :ground, map: second).scroll_to 290, 300
        hero.move_to 90, 80
      end
      game_loop do
        pass += 1
        mode = (pass / PASSES_A_MAP) % 2
        call({ 0 => :one, 1 => :two }, number: mode)
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: 8)
  end

  def test_show_map_of_64x64_maps_beside_a_big_map_is_whole
    assert_every_frame_whole(game_showing_maps_beside_big_map(64), passes: PASSES, late_frames: 30)
  end

  def test_show_map_of_64x32_maps_beside_a_big_map_is_whole
    assert_every_frame_whole(game_showing_maps_beside_big_map(32), passes: PASSES, late_frames: 28)
  end

  # A big map's scene giving way to one of a 64×64 map with a cell set each pass.
  def test_a_big_map_scene_gives_way_to_a_64x64_map_whole
    big = SNESFrames.scattered(120, 90, seed: 3)
    small = SNESFrames.scattered(64, 64, seed: 5)
    game = VBlank.game("BIG THEN SMALL", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      mode = 0
      pass = 0
      scene(:one) do
        level = background :level, tiles: :ground, map: big
        level.scroll_to pass * 11, pass
      end
      scene(:two) do
        room = background :room, tiles: :ground, map: small
        room.scroll_to 0, 0
        room.set_tile pass % 30, 3, "b"
      end
      game_loop do
        pass += 1
        mode = (pass / PASSES_A_MAP) % 2
        call({ 0 => :one, 1 => :two }, number: mode)
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: 28)
  end

  # Two 64×64 maps and then a big one on the same layer: the big map's view arrives where the
  # layer is not looking too, and jumps about in it with cells set on it.
  def test_64x64_maps_and_a_big_map_by_turns_on_one_layer_are_whole
    first = SNESFrames.scattered(64, 64, seed: 3)
    second = SNESFrames.scattered(64, 64, seed: 5)
    big = SNESFrames.scattered(120, 90, seed: 7)
    game = VBlank.game("THREE ROOMS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      mode = 0
      pass = 0
      scene(:one) { background(:a, tiles: :ground, map: first).scroll_to 150, 140 }
      scene(:two) { background(:b, tiles: :ground, map: second).scroll_to 290, 300 }
      scene(:three) do
        level = background :level, tiles: :ground, map: big
        level.scroll_to((pass % 2) * 400, pass * 3)
        level.set_tile(((pass % 2) * 50) + 5, (pass * 3 / 8) + 5, "w")
      end
      game_loop do
        pass += 1
        mode = (pass / 4) % 3
        call({ 0 => :one, 1 => :two, 2 => :three }, number: mode)
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: 24)
  end

  # A cell set before a map changes belongs to the old map and is gone with it; one set after goes
  # to the new one; and the second of two changes in one pass is the one shown.
  def test_cells_set_around_a_change_go_to_the_right_map
    maps = [3, 5, 7].map { |seed| SNESFrames.scattered(64, 64, seed: seed) }
    game = VBlank.game("CELLS ROUND", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      ground = background :ground, tiles: :ground, map: { first: maps[0], second: maps[1], third: maps[2] }, held: true
      ground.scroll_to 150, 140
      pass = 0
      which = 0
      game_loop do
        pass += 1
        ground.set_tile pass % 30, 2, "w"
        if pass % PASSES_A_MAP == 0
          which = (which + 1) % 3
          ground.show_map((which + 1) % 3)
          ground.show_map(which)
        end
        ground.set_tile pass % 30, 4, "b"
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: 8)
  end

  # A layer whose map is in either of two places takes each cell to the one it is in: a cell at a
  # written place, one at a written row and a column the game works out, and one the game works
  # out both of, set before and after a map changes, on a background and on a status bar.
  def test_every_way_of_setting_a_cell_follows_the_map_between_its_places
    maps = [3, 5].map { |seed| SNESFrames.scattered(32, 32, seed: seed) }
    strips = [["r" * 32] * 2, ["g" * 32] * 2]
    game = VBlank.game("CELL PATHS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      background :back, tiles: :ground, map: ["b" * 32] * 32
      ground = background :ground, tiles: :ground, map: { first: maps[0], second: maps[1] }, held: true
      score = status_bar :score, tiles: :ground, map: { first: strips[0], second: strips[1] }, top: 200
      pass = 0
      which = 0
      game_loop do
        pass += 1
        ground.set_tile 1, 3, "w"
        ground.set_tile pass % 30, 5, "w"
        ground.set_tile pass % 29, (pass % 7) + 8, "w"
        if pass % PASSES_A_MAP == 0
          which = (which + 1) % 2
          ground.show_map(which)
          score.show_map(which)
        end
        ground.set_tile 2, 4, "w"
        ground.set_tile pass % 30, 6, "w"
        ground.set_tile pass % 28, (pass % 6) + 16, "w"
      end
    end

    # What this asks is that no frame shows a cell astray, not how soon a pass reaches the screen.
    assert_every_frame_whole(game, passes: PASSES, late_frames: PASSES)
  end

  # A status bar's new map is put up as the pass ends, so the cells set on the bar in that pass go
  # with the old map, wherever in the pass they are set (Reference#exec_show_map keeps none).
  def test_cells_set_on_a_status_bar_in_the_pass_its_map_changes_go_with_the_old_map
    strips = [["r" * 32] * 2, ["g" * 32] * 2]
    game = VBlank.game("BAR CELLS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      background :back, tiles: :ground, map: ["b" * 32] * 32
      score = status_bar :score, tiles: :ground, map: { first: strips[0], second: strips[1] }, top: 200
      pass = 0
      which = 0
      game_loop do
        pass += 1
        score.set_tile 2, 1, "w"
        if pass % PASSES_A_MAP == 0
          which = (which + 1) % 2
          score.show_map(which)
        end
        score.set_tile pass % 30, 0, "w"
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: PASSES)
  end

  # The maps of two scenes beside status bars, which the third layer holds.
  def test_scenes_with_status_bars_of_their_own_swap_whole
    first = SNESFrames.scattered(64, 64, seed: 3)
    second = SNESFrames.scattered(64, 64, seed: 5)
    behind = SNESFrames.scattered(64, 64, seed: 7)
    game = VBlank.game("SWAP BARS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      mode = 0
      pass = 0
      scene(:one) do
        background :back, tiles: :ground, map: behind
        background(:a, tiles: :ground, map: first).scroll_to 150, 140
        status_bar :score, tiles: :ground, map: ["rgrgrgrg"], top: 200
      end
      scene(:two) do
        background :deep, tiles: :ground, map: first
        background(:b, tiles: :ground, map: second).scroll_to 290, 300
        status_bar :lives, tiles: :ground, map: ["grrggrrg"], top: 200
      end
      game_loop do
        pass += 1
        mode = (pass / PASSES_A_MAP) % 2
        call({ 0 => :one, 1 => :two }, number: mode)
      end
    end

    assert_every_frame_whole(game, passes: PASSES, late_frames: 20)
  end

  private

  # A background of two 64-wide maps of +rows+ rows, shown by turns, beside a big map scrolled.
  def game_showing_maps_beside_big_map(rows)
    first = SNESFrames.scattered(64, rows, seed: 3)
    second = SNESFrames.scattered(64, rows, seed: 5)
    level = SNESFrames.scattered(120, 90, seed: 9, holes: true)
    VBlank.game("SHOW MAPS", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      ground = background :ground, tiles: :ground, map: { first: first, second: second }
      far = background :level, tiles: :ground, map: level
      pass = 0
      game_loop do
        pass += 1
        ground.show_map((pass / PASSES_A_MAP) % 2)
        far.scroll_to pass * 3, pass
      end
    end
  end
end
