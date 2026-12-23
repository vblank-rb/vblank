# frozen_string_literal: true

require "test_helper"
require "song_shapes_across_a_clock_change"

class TestGBASongShapesClockChange < Minitest::Test
  include SongShapesAcrossAClockChange

  private def console = :gba
end
