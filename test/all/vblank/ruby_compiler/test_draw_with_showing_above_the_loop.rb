# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A background drawn with a list its game picks by a number, `draw_with ..., showing:`, written
# above the game loop: the library's test on that number is walked there, not taken as true.
class TestDrawWithShowingAboveTheLoop < Minitest::Test
  include CompiledProgram

  def test_background_picks_its_list_by_a_variable_written_above_the_loop
    program = compiled_program do
      screen :tiled
      colors :mine, [:transparent, :red]
      colors :other, [:transparent, :blue]
      image :a, width: 8, height: 8, colors: :mine, places: Array.new(64, 1)
      tiles :set, "#" => :a
      world = background :world, tiles: :set, map: ["#"]
      step = var :step, 1 # var: a plain number that nothing writes is a constant, and the list would be picked while building
      world.draw_with({ mine: %i[mine other] }, showing: step)
      game_loop { wait_vblank }
    end
    blue = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:blue))

    assert_equal blue, game_player.run(program, frames: 3).screen.pixel(2, 2)
  end
end
