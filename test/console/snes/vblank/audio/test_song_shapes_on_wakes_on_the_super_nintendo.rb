# frozen_string_literal: true

require "test_helper"
require "song_shapes_on_wakes"

# Shapes on the Super Nintendo's sound driver timer take the time their settings name.
class TestSongShapesOnWakesOnTheSuperNintendo < Minitest::Test
  include SongShapesOnWakes

  private def console = :snes

  # The sound unit's timer counts 8000 a second, so a rate divides that, and a `song` block's 60
  # ticks a second need a wake each.
  private def rates = [80, 125, 250, 400]
end
