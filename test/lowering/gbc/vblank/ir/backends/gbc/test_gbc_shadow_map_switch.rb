# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "many_tiles"

# Which Color games keep a shadow copy of their background map in work memory
# (GBC::Lowering::Picture#shadow_map?). The shadow suits a game that fills cells from a loop. It is
# decided when the game is built, and a game that writes the grid some other way (a map bigger than
# the grid, a screen that brings its own tiles in, a painted screen) is left on the far list of
# cells, because a shadow that missed one of those writes would put an old tile back on the screen.
class TestGBCShadowMapSwitch < Minitest::Test
  include CompiledProgram
  GBC = VBlank::IR::Backends::GBC

  def test_a_game_that_sets_cells_from_a_loop_keeps_a_shadow
    assert shadow_map?(filling_game)
  end

  def test_a_game_that_sets_a_few_cells_outside_any_loop_keeps_none
    refute shadow_map?(lone_cell_game)
  end

  def test_a_game_with_no_background_keeps_none
    refute shadow_map?(no_background_game)
  end

  def test_a_game_with_a_map_bigger_than_the_grid_keeps_none
    refute shadow_map?(filling_game(map: Array.new(64) { "#" * 64 }))
  end

  def test_a_game_whose_screens_bring_their_own_tiles_in_keeps_none
    program = rooms_game
    lowering = GBC::Lowering.new(program, memory: GBC::Memory.new, tile_rooms: true)

    assert_predicate lowering.art.rooms, :any?, "the game was meant to have rooms"
    refute_predicate lowering, :shadow_map?
  end

  def test_a_game_with_a_painted_scene_keeps_none
    program = painted_scene_game
    lowering = GBC::Lowering.new(program, memory: GBC::Memory.new)

    assert_predicate lowering.art, :painting?, "the game was meant to have a painted screen"
    refute_predicate lowering, :shadow_map?
  end

  private def shadow_map?(program) = GBC::Lowering.new(program, memory: GBC::Memory.new).shadow_map?

  private def color_program(&block)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc), &block)
  end

  private def filling_game(map: Array.new(32) { "#" * 32 })
    color_program do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: map
      game_loop do
        # `var`: declared inside a block's body, and set once at power-on.
        column = var :column, 0
        repeat(20) do
          field.set_tile column, 0, "."
          column += 1
        end
      end
    end
  end

  private def lone_cell_game
    color_program do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      game_loop do
        field.set_tile 0, 0, "."
      end
    end
  end

  private def no_background_game
    color_program do
      screen :tiled
      n = 0
      game_loop do
        repeat(20) { n += 1 }
      end
    end
  end

  # Two scenes whose backgrounds have more tiles between them than the Color holds at once (as in
  # test_gbc_tile_rooms.rb), the first setting cells from a loop.
  private def rooms_game
    color_program do
      screen :tiled
      shrine = ManyTiles.declare(self, :shrine, 300, :red)
      clearing = ManyTiles.declare(self, :clearing, 300, :blue, from: 300)
      state = 0
      tick = 0
      room = 0
      %i[one two].each do |name|
        scene(name) do
          ground = background :ground, tiles: { shrine: :shrine, clearing: :clearing },
                                       map: { shrine: { hall: shrine }, clearing: { glade: clearing } }
          ground.show_map room
          if name == :one
            # `var`: declared inside a scene's body, and set once at power-on.
            column = var :column, 0
            repeat(20) do
              ground.set_tile column, 0, 1
              column += 1
            end
          end
        end
      end
      game_loop do
        tick += 1
        state = 1 if tick == 7
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
  end

  # A tiled scene that sets cells from a loop, and a scene beside it with a painted screen.
  private def painted_scene_game
    color_program do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      state = 0
      tick = 0
      scene(:tiled_one) do
        field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
        # `var`: declared inside a scene's body, and set once at power-on.
        column = var :column, 0
        repeat(20) do
          field.set_tile column, 0, "."
          column += 1
        end
      end
      scene(:bitmap_one) do
        screen :bitmap
        clear_screen :black
      end
      game_loop do
        tick += 1
        state = 1 if tick == 3
        call({ 0 => :tiled_one, 1 => :bitmap_one }, number: :state)
      end
    end
  end
end
