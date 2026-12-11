# frozen_string_literal: true

require "test_helper"

# The game's light handed back by a method of the game, on every way out of it: one way out under a
# test the game makes, the other the method's last line.
module LightKeeper
  def light_once
    return spotlight if @light_ready

    @light_ready = true
    light = spotlight
    light.radius = 5
    light
  end
end

class TestHandleAnswers < Minitest::Test
  private def readings(frames)
    program = VBlank.game("HANDLES", consoles: %i[gba], plain_ruby: :compiled) do
      uses LightKeeper
      screen :tiled
      turn = 0
      radius_now = 0
      dark_now = 0
      game_loop do
        turn += 1
        light = light_once
        light.dark = 50 if turn == 3
        radius_now = light.radius
        dark_now = light.dark
      end
    end.program(console: :gba)
    seen = []
    run = game_player
    run.each_vblank { seen << [run[:radius_now], run[:dark_now]] }
    run.run(program, frames: frames)
    seen
  end

  def test_a_method_gives_the_light_on_every_way_out_of_it
    seen = readings(7)

    assert_equal [5, 5, 5], seen[1, 3].map(&:first), "the radius is set on the first turn and kept"
    assert_equal [50, 50, 50], seen[3, 3].map(&:last), "the light is the same one on every turn: dark from turn 3"
    assert_equal [0, 0], seen[1, 2].map(&:last), "and not before"
  end
end
