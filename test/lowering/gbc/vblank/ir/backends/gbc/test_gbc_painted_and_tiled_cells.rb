# frozen_string_literal: true

require "test_helper"

# A game with a painted scene and a tiled one still changes cells in the tiled one. The list of
# cells to write in the blank (Runtime::Picture::CELLS) must hold as many as a pass keeps for it,
# whichever other scene paints: a list reserved for the painted scene's few cells and filled to
# the usual limit wrote cells over the far list's own places, and a put-up that took the queued
# cells out then walked a list that was not one and never came back.
class TestGBCPaintedAndTiledCells < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  def test_cells_changed_in_a_tiled_scene_beside_a_painted_one_show_as_the_interpreter_shows_them
    GBC::CheckedRun.new.run(game, frames: 14)
    pass
  end

  # The cells stay in the first list: its room holds as many as a pass keeps.
  def test_the_first_list_has_room_for_the_cells_a_pass_keeps
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(game, title: "PAINTED")
    runtime = rom.built.runtime
    room = runtime.fetch(GBC::Runtime::Picture::FAR_CELLS) - runtime.fetch(GBC::Runtime::Picture::CELLS) - 1

    assert_operator room, :>=, GBC::Runtime::Picture::CELLS_KEPT * GBC::Runtime::Picture::CELL_BYTES
  end

  # Cells changed in a tiled scene, then a painted scene, then a tiled one again in one pass: the
  # second tiled screen comes up as the empty grid, and the cells queued for the first are not
  # written onto it (Reference#put_up_background).
  def test_cells_queued_before_a_painted_scene_and_a_tiled_one_are_not_written_onto_the_empty_grid
    GBC::CheckedRun.new.run(take_down_game, frames: 14)
    pass
  end

  private def take_down_game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:green_art, "#" => :green) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "g" => :green_art
      image(:dot, "#" => :white) { "##\n##" }
      sprite :dot, at: [100, 100]
      passes = var :passes, 0
      mode = var :mode, 0
      at = var :at, 0
      scene(:first_tiled) do
        screen :tiled
        field = background :field, tiles: :set, map: Array.new(18) { "#" * 20 }
        at = 0
        repeat(100) do
          field.set_tile at % 20, at / 20, "g"
          at += 1
        end
      end
      scene(:painted) do
        screen :bitmap
        fill_rect 10, 10, 40, 40, :blue
      end
      scene(:second_tiled) { screen :tiled }
      game_loop do
        passes += 1
        if passes == 3
          scenes = { 0 => :first_tiled, 1 => :painted, 2 => :second_tiled }
          mode = 0
          call(scenes, number: :mode)
          mode = 1
          call(scenes, number: :mode)
          mode = 2
          call(scenes, number: :mode)
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def game
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      image(:dot, "#" => :white) { "##\n##" }
      sprite :dot, at: [100, 100]
      which = var :which, 0
      passes = var :passes, 0
      at = var :at, 0
      scene(:tiled) do
        screen :tiled
        field = background :field, tiles: { main: :set },
                                   map: { main: { a: Array.new(18) { "#" * 20 }, b: Array.new(18) { "." * 20 } } }
        if passes == 3
          at = 0
          repeat(100) do
            field.set_tile at % 20, at / 20, "g"
            at += 1
          end
          field.show_map :b
        end
      end
      scene(:painted) do
        screen :bitmap
        fill_rect 10, 10, 40, 40, :blue
      end
      game_loop do
        passes += 1
        call({ 0 => :tiled, 1 => :painted }, number: :which)
      end
    end
    b.finalize_program
    b.program
  end
end
