# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A sprite handle (DSL::Sprite, DSL::HardwareSprite) is written as game code, so the compiler walks
# its methods where a game calls them. Each test is a small game that does one thing with a sprite
# and plays it on the interpreter, asserting what the screen shows.
class TestLibrarySpriteHandle < Minitest::Test
  include CompiledGame

  RED = 0x001F

  private def red_at?(played, x, y) = played.screen.pixel(x, y).to_i == RED

  # A sprite is made by a verb that records trees of its own (`draw_initial`), called from library
  # code that is not walked: that code runs as Ruby, and so does what it calls.
  def test_a_sprite_made_above_the_loop_is_drawn
    program = compiled_game("MADE") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      sprite :block, at: [40, 40]
      game_loop { wait_vblank }
    end

    assert red_at?(game_player.run(program, frames: 3), 42, 42)
  end

  # A sprite of a bitmap screen is made the same way, and its first drawing is trees the handle
  # records (`save_and_draw_nodes`), not code the compiler walks.
  def test_a_sprite_of_a_bitmap_screen_made_above_the_loop_is_drawn
    program = compiled_game("BITMAPMADE") do
      screen :bitmap
      image :dot, width: 8, height: 8, data: Array.new(64, :red)
      hero = sprite :dot, at: [20, 20]
      game_loop do
        hero.move :right
        wait_vblank
      end
    end

    assert red_at?(game_player.run(program, frames: 4), 26, 24)
  end

  # `scale` writes through a reader (`self.scale_value = size`) that has no writer of its own.
  def test_a_sprite_scaled_above_the_loop_covers_more_of_the_screen
    program = compiled_game("SCALED") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      block = sprite :block, at: [40, 40]
      block.scale 2.0
      game_loop { wait_vblank }
    end
    played = game_player.run(program, frames: 3)

    assert red_at?(played, 42, 42)
    assert red_at?(played, 37, 37), "the scaled sprite reaches above and left of the eight pixels it was drawn in"
  end

  def test_a_sprite_scaled_in_the_loop_covers_more_of_the_screen
    program = compiled_game("SCALEDLOOP") do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      block = sprite :block, at: [40, 40]
      game_loop do
        block.scale 2.0
        wait_vblank
      end
    end

    assert red_at?(game_player.run(program, frames: 4), 37, 37)
  end

  # `blocked_by` keeps the background's walls in a field of the sprite (`@solid_cells`), an object
  # of the library and not a number of the game.
  def test_a_sprite_blocked_by_a_background_stops_at_its_wall
    program = compiled_game("BLOCKED") do
      screen :tiled
      image(:wall, "#" => :blue) { "########\n" * 8 }
      image(:floor, "#" => :white) { "########\n" * 8 }
      image(:hero, "#" => :red) { "########\n" * 8 }
      tiles :dungeon, "#" => :wall, "." => :floor, solid: ["#"]
      room = background(:room, tiles: :dungeon, map: [".....", "..#..", "....."])
      hero = sprite :hero, at: [8, 8]
      hero.blocked_by room
      reached = var :reached, 0
      game_loop do
        wait_vblank
        hero.move :right, by: 1
        reached = hero.x
      end
    end

    assert_equal 8, game_player.run(program, frames: 30)[:reached]
  end

  # A sprite first told `draw_with` from the loop makes its recolouring there, and keeps what the
  # build answers (`@colors_boot`, nil where the sprite is already drawn with a list) in a field,
  # in a game that also starts a scene over.
  class Hurtable < VBlank::Scene
    def initialize
      @hero = sprite :hero, at: [8, 8]
    end

    def update = @hero.draw_with(:hurt)
  end

  def test_a_sprite_told_draw_with_in_the_loop_of_a_game_that_starts_over_builds
    program = compiled_game("RECOLORED") do
      screen :tiled
      colors :ink, %i[transparent red]
      colors :hurt, %i[transparent white]
      image(:hero, colors: :ink, "#" => :red) { "########\n" * 8 }
      play = scene(Hurtable)
      game_loop do
        play.update
        start_over play if pressed(:b)
      end
    end

    assert_includes program.walk.map(&:kind), :object
  end
end
