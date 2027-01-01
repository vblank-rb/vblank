# frozen_string_literal: true

require "test_helper"

# A scene's `update` that ends the same way on every pass: with Ruby's own error, as a method
# called on nil does.
class TestSceneClassStops < Minitest::Test
  # A lamp that opens a layer of its own, and so cannot be made in another one.
  class Lamp
    def initialize(scene) = scene.layer(:lights) { @sprite = scene.sprite :lamp, at: [10, 10] }
    def update = @sprite.x += 1
  end

  class LampInALayer < VBlank::Scene
    def initialize
      screen :tiled
      layer(:things) { @lamp = Lamp.new(self) }
    end

    def update = @lamp.update
  end

  class NoLamp < VBlank::Scene
    def initialize = @lamp = nil

    def update
      clear_screen :blue
      @lamp.update
    end
  end

  def test_a_method_called_on_nil_stops_the_game_with_rubys_words
    program = VBlank.game("DARK", consoles: [game_console]) do
      level = scene NoLamp
      game_loop { level.update }
    end.program(console: game_console)

    stopped = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 2) }
    assert_includes stopped.message, "undefined method 'update' for nil"
  end

  # What was wrong is told, and not what the scene lacks because of it.
  def test_a_mistake_as_a_scene_is_made_is_told_though_its_update_then_stops
    game = VBlank.game("NESTED", consoles: [game_console]) do
      screen :tiled
      image(:lamp, "#" => :white) { "########\n" * 8 }
      layers :things, :lights
      level = scene LampInALayer
      game_loop { level.update }
    end

    refused = assert_raises(ArgumentError) { game.program(console: game_console) }
    assert_includes refused.message, "cannot hold another `layer` block"
  end
end
