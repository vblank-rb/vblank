# frozen_string_literal: true

require "scene_write_games"

# A background of one scene written while another is up, where a scene shows two layers, on every
# console that does. The Color shows one. Each console's folder has a test file that includes
# these:
#
#   test/console/gba/vblank/dsl/test_background_writes_across_layered_scenes.rb
#   test/console/snes/vblank/dsl/test_background_writes_across_layered_scenes_on_the_super_nintendo.rb
#   test/console/genesis/vblank/dsl/test_background_writes_across_layered_scenes_on_the_genesis.rb
#   test/console/ps1/vblank/dsl/test_background_writes_across_layered_scenes_on_the_playstation.rb
#   test/console/dos/vblank/dsl/test_background_writes_across_layered_scenes_on_dos.rb
module LayeredSceneWriteTests
  include SceneWriteGames

  # A scene with two layers and one with one: each write of the first, to either layer, waits.
  def test_cells_of_either_layer_of_a_scene_down_wait_for_it
    test = self
    maps = [stripes(%w[g r]), stripes(["g", " "]), stripes(%w[b g])]
    prog = program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      back = nil
      front = nil
      scene(:one) do
        back = background :back, tiles: :ground, map: maps[0]
        front = background :front, tiles: :ground, map: maps[1]
      end
      scene(:two) { background :sky, tiles: :ground, map: maps[2] }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        if pass == 5
          front.set_tile 2, 2, "w"
          back.set_tile 3, 3, "w"
          front.scroll_to 4, 4
          back.scroll_to 2, 2
        end
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
    assert_agrees(prog, "XSLY")
  end

  def test_a_map_handed_over_does_not_show_through_the_scene_up
    assert_agrees(map_handed_under_a_layer_with_holes(32, 30), "XSHL")
    assert_agrees(map_handed_under_a_layer_with_holes(BIG_COLUMNS, BIG_ROWS), "XSHLB")
  end

  private

  # Scene one has two layers and scene two one with holes, so the back layer of scene one is not
  # one scene two uses. A map handed to it must not show through the holes.
  def map_handed_under_a_layer_with_holes(columns, rows)
    test = self
    maps = two_maps(columns, rows)
    front = stripes(["g", " "], columns: columns, rows: rows)
    sky = stripes(["b", " "], columns: columns, rows: rows)
    program do
      screen :tiled
      test.tileset(self)
      mode = 0
      pass = 0
      back = nil
      scene(:one) do
        back = background :back, tiles: :ground, map: maps
        background :front, tiles: :ground, map: front
      end
      scene(:two) { background :sky, tiles: :ground, map: sky }
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        mode = 0 if pass == 8
        mode = 1 if pass == 12
        back.show_map :b if pass == 5
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end
end
