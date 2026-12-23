# frozen_string_literal: true

require "test_helper"
require "song_shapes_on_wakes"

# Shapes on the Color's sound driver timer take the time their settings name.
class TestSongShapesOnWakesOnTheColor < Minitest::Test
  include SongShapesOnWakes

  private def console = :gbc
end
