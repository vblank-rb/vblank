# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# One local above the loop that several scene bodies each set to a handle of their own (a
# background, a sprite): Ruby rebinds the local, and each body uses the one it set.
class TestHandleLocalSetInSeveralScenes < Minitest::Test
  include CompiledProgram

  def test_a_background_local_set_in_each_scene_is_the_one_that_scene_made
    program = compiled_program do
      screen :tiled
      image(:white_tile, "#" => :white) { "#{'#' * 8}\n" * 8 }
      image(:red_tile, "#" => :red) { "#{'#' * 8}\n" * 8 }
      tiles :first_tiles, "#" => :white_tile
      tiles :second_tiles, "#" => :red_tile
      board = nil
      scene :first do
        board = background :first_board, tiles: :first_tiles, map: ["#"]
      end
      scene :second do
        board = background :second_board, tiles: :second_tiles, map: ["#"]
      end
      which = 1
      game_loop do
        call({ 0 => :first, 1 => :second }, number: which)
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 3).screen

    assert_equal VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red)), screen.pixel(2, 2)
  end

  def test_a_sprite_local_set_in_each_scene_is_the_one_that_scene_made
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      scene :first do
        hero = sprite :left_hero, image: :dot, at: [8, 16]
      end
      scene :second do
        hero = sprite :right_hero, image: :dot, at: [64, 16]
      end
      which = 1
      game_loop do
        call({ 0 => :first, 1 => :second }, number: which)
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 3).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal [0, 0, white], [screen.pixel(10, 18), screen.pixel(2, 2), screen.pixel(66, 18)]
  end

  # Ruby gives the body the handle the body that ran last set, then the body sets the local to a
  # sprite it makes below the read: the body is walked twice, the first time to make the sprite.
  def test_a_scene_reading_a_local_before_the_line_that_sets_it_to_a_sprite_it_makes
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      seen = 0
      scene :first do
        hero = sprite :left_hero, image: :dot, at: [8, 16]
      end
      scene :second do
        hero.x += 30
        seen = hero.x
        hero = sprite :right_hero, image: :dot, at: [64, 16]
      end
      which = 0
      game_loop do
        call({ 0 => :first, 1 => :second }, number: which)
        which = 1
      end
    end

    assert_equal 38, game_player.run(program, frames: 2).var(:seen)
  end

  # A local set once (by one scene) and read by the loop or another scene builds as it always did.
  def test_a_handle_local_set_by_one_scene_is_read_by_another_scene
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      which = 0
      seen = 0
      scene :first do
        hero = sprite :only_hero, image: :dot, at: [8, 16]
        which = 1
      end
      scene :second do
        seen = hero.x
      end
      game_loop { call({ 0 => :first, 1 => :second }, number: which) }
    end
    assert_equal 8, game_player.run(program, frames: 8).var(:seen)
  end

  # The game loop reads a local that several scenes set to sprites they make: it is walked after
  # the scene bodies, which have made them, and the scenes it picks keep their gates.
  def test_the_game_loop_reading_a_local_set_to_sprites_the_scenes_make
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      scene :first do
        hero = sprite :left_hero, image: :dot, at: [8, 16]
      end
      scene :second do
        hero = sprite :right_hero, image: :dot, at: [64, 16]
      end
      which = 1
      seen = 0
      game_loop do
        call({ 0 => :first, 1 => :second }, number: which)
        seen = hero.x
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end

    assert_equal 64, game_player.run(program, frames: 3).var(:seen)
  end
end
