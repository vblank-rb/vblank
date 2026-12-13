# frozen_string_literal: true

require "test_helper"

# A scene sets 100 cells from a loop and then hands over to a scene with another background. The
# cells it queued for the blank belong to the map it is leaving, so the blank must not write them
# onto the new one (Runtime::Picture, rt_picture_put_up). The picture of every pass is the
# interpreter's, with the game on the far list of cells and with it on the shadow of the map.
class TestGBCSceneChangeDropsQueuedCells < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  def test_a_scene_taken_over_with_cells_queued_shows_its_own_map_on_the_far_list
    GBC::CheckedRun.new.run(game(shadow: false), frames: 12)
    pass
  end

  def test_a_scene_taken_over_with_cells_queued_shows_its_own_map_on_the_shadow
    GBC::CheckedRun.new.run(game(shadow: true), frames: 12)
    pass
  end

  private def game(shadow:)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      across = shadow ? 32 : 64
      scene(:never) { background :wide, tiles: :set, map: Array.new(across) { "#" * across } }
      which = var :which, 0
      passes = var :passes, 0
      scene(:one) do
        field = background :field, tiles: :set, map: Array.new(18) { "#" * 20 }
        at = var :at, 0
        if passes == 3
          at = 0
          repeat(100) do
            field.set_tile at % 20, at / 20, "g"
            at += 1
          end
          which = 1
        end
      end
      scene(:two) { background :other, tiles: :set, map: Array.new(18) { "." * 20 } }
      game_loop do
        passes += 1
        call({ 0 => :one, 1 => :two }, number: :which)
        call({ 0 => :one, 1 => :two }, number: :which)
      end
    end
    b.finalize_program
    b.program
  end
end
