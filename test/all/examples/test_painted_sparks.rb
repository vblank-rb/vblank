# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("test/painted_sparks").to_s)

# A shower of sparks painted into the screen every frame (test/painted_sparks.rb), played on
# whichever console the run plays. Each build is held to the interpreter pass by pass, so one that
# paints, clears or reuses a slot wrongly shows here.
class TestPaintedSparks < Minitest::Test
  def test_a_painted_shower_plays_on_after_every_slot_has_been_used
    program = PaintedSparks::GAME.program(console: game_console)
    screen = game_player.run(program, frames: PaintedSparks::SLOTS * 2).screen
    yellow = VBlank::Graphics::Color.resolve(:yellow)
    drawn = (0...screen.height).any? do |y|
      (0...screen.width).any? { |x| screen.pixel(x, y) == yellow }
    end

    assert drawn, "sparks are falling"
  end
end
