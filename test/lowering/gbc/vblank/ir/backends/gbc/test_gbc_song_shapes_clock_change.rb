# frozen_string_literal: true

require "test_helper"
require "song_shapes_across_a_clock_change"

class TestGBCSongShapesClockChange < Minitest::Test
  include SongShapesAcrossAClockChange

  private def console = :gbc
end
