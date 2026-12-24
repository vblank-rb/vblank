# frozen_string_literal: true

require "test_helper"

# A flipbook sprite declared inside a scene steps through its pictures, as one declared above the
# game loop does.
class TestSceneSpriteAnimation < Minitest::Test
  include SharedConstants

  private def blinker(mode, run, in_scene:)
    VBlank.game("SCENEBLINK", consoles: [game_console]) do
      screen mode
      if mode == :tiled
        image(:field, "#" => :white) { SOLID_TILE }
        tiles :ground, "#" => :field
        background :bg, tiles: :ground, map: Array.new(20, "#" * 30)
      else
        clear_screen :white
      end
      image(:on,  "#" => :red)  { SOLID_TILE }
      image(:off, "#" => :blue) { SOLID_TILE }
      f = 0
      state = 0
      if in_scene
        scene :play do
          sprite :blink, at: [40, 40], frames: %i[on off], rate: 4
          f += 1
          halt if f >= run
        end
        game_loop do
          call({ 0 => :play }, number: state)
          state += 1 if pressed(:start) # a write, so that state is a number the game keeps
        end
      else
        sprite :blink, at: [40, 40], frames: %i[on off], rate: 4
        game_loop do
          wait_vblank
          f += 1
          halt if f >= run
        end
      end
    end
  end

  private def spot(game) = game_player.run(game.program).screen.pixel(44, 44)

  def test_a_hardware_sprite_declared_inside_a_scene_cycles
    assert_equal Color.resolve(:red),  spot(blinker(:tiled, 3 + framework_drawing_lag, in_scene: true))
    assert_equal Color.resolve(:blue), spot(blinker(:tiled, 5 + framework_drawing_lag, in_scene: true)), "it has flipped"
  end

  def test_a_hardware_sprite_declared_above_the_loop_cycles
    assert_equal Color.resolve(:red),  spot(blinker(:tiled, 3 + framework_drawing_lag, in_scene: false))
    assert_equal Color.resolve(:blue), spot(blinker(:tiled, 5 + framework_drawing_lag, in_scene: false)), "it has flipped"
  end

  def test_a_software_sprite_declared_inside_a_scene_cycles
    assert_equal Color.resolve(:red),  spot(blinker(:bitmap, 4, in_scene: true))
    assert_equal Color.resolve(:blue), spot(blinker(:bitmap, 6, in_scene: true)), "it has flipped"
  end
end
