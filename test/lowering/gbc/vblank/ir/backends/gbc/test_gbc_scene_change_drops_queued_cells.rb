# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A scene sets 100 cells from a loop and then hands over to a scene with another background. The
# cells it queued for the blank belong to the map it is leaving, so the blank must not write them
# onto the new one (Runtime::Picture, rt_picture_put_up). The picture of every pass is the
# interpreter's, with the game on the far list of cells and with it on the shadow of the map.
class TestGBCSceneChangeDropsQueuedCells < Minitest::Test
  include CompiledProgram
  GBC = VBlank::IR::Backends::GBC

  def test_a_scene_taken_over_with_cells_queued_shows_its_own_map_on_the_far_list
    GBC::CheckedRun.new.run(game(shadow: false), frames: 12)
    pass
  end

  def test_a_scene_taken_over_with_cells_queued_shows_its_own_map_on_the_shadow
    GBC::CheckedRun.new.run(game(shadow: true), frames: 12)
    pass
  end

  # One background with two maps: showing the other map puts its grid up, and the cells queued for
  # the first map in the same pass are not written onto it (Reference#put_up_background).
  [10, 100, 300].each do |cells|
    define_method(:"test_a_map_shown_after_#{cells}_cells_in_the_same_pass_shows_its_own_cells") do
      GBC::CheckedRun.new.run(two_maps_game(cells), frames: 14)
      pass
    end
  end

  # A scene that has no background of its own takes over after a scene changed cells of its map:
  # the interpreter shows what it shows (Reference#put_up_background), with the dispatch called
  # twice a pass.
  [5, 300].each do |cells|
    define_method(:"test_a_scene_with_no_background_after_#{cells}_cells_shows_the_interpreters_picture") do
      GBC::CheckedRun.new.run(no_background_game(cells), frames: 14)
      pass
    end
  end

  # Cells set only from their own scene, with a scene picked once a pass, are written at the blank
  # before another can take over: the cartridge carries nothing to take them out of the lists.
  # Two scenes name their background the same here, so it is one name and the game has no other.
  def test_scenes_naming_one_background_that_cannot_leave_cells_build_no_drop
    built = GBC.new.build(own_scene_cells_game(bar: false)).built.code

    refute built.key?("rt_picture_cells_drop"), "the background's cells are taken out"
  end

  # The same for a status bar in each scene, whose grid is the window's.
  def test_status_bars_that_cannot_leave_cells_build_no_drop
    built = GBC.new.build(own_scene_cells_game(bar: true)).built.code

    refute built.key?("rt_bar_cells_drop"), "the status bar's cells are taken out"
  end

  private def own_scene_cells_game(bar:)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      which = 0
      scene(:one) do
        field = background :field, tiles: :set, map: Array.new(18) { "#" * 20 }
        panel = status_bar :panel, tiles: :set, map: ["." * 20], top: 136 if bar
        if pressed(:a)
          field.set_tile 2, 2, "."
          panel.set_tile 2, 0, "#" if bar
        end
      end
      scene(:two) do
        background :field, tiles: :set, map: Array.new(18) { "." * 20 }
        status_bar :panel, tiles: :set, map: ["#" * 20], top: 136 if bar
      end
      game_loop do
        which = 1 if pressed(:b)
        case which
        when 0 then call :one
        when 1 then call :two
        end
      end
    end
  end

  private def no_background_game(cells)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      which = 0
      passes = 0
      at = 0
      scene(:one) do
        field = background :field, tiles: :set, map: Array.new(18) { "#" * 20 }
        if passes == 3
          at = 0
          repeat(cells) do
            field.set_tile at % 20, at / 20, "g"
            at += 1
          end
          which = 1
        end
      end
      scene(:two) { passes += 0 }
      game_loop do
        passes += 1
        call({ 0 => :one, 1 => :two }, number: :which)
        call({ 0 => :one, 1 => :two }, number: :which)
      end
    end
  end

  private def two_maps_game(cells)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      field = background :field, tiles: { main: :set },
                                 map: { main: { a: Array.new(18) { "#" * 20 }, b: Array.new(18) { "." * 20 } } }
      passes = 0
      at = 0
      game_loop do
        passes += 1
        if passes == 3
          at = 0
          repeat(cells) do
            field.set_tile at % 20, at / 20, "g"
            at += 1
          end
          field.show_map :b
        end
      end
    end
  end

  private def game(shadow:)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      image(:green_art, "#" => :green, "." => :white) { "##..##..\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art, "g" => :green_art
      across = shadow ? 32 : 64
      scene(:never) { background :wide, tiles: :set, map: Array.new(across) { "#" * across } }
      which = 0
      passes = 0
      scene(:one) do
        field = background :field, tiles: :set, map: Array.new(18) { "#" * 20 }
        # `var`: declared inside a scene's body, and set once at power-on.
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
  end
end
