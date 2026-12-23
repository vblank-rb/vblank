# frozen_string_literal: true

require "test_helper"
require "song_shapes_on_wakes"

# Shapes on the PlayStation's sound driver timer take the time their settings name.
class TestSongShapesOnWakesOnThePlayStation < Minitest::Test
  include SongShapesOnWakes

  private def console = :ps1
end
