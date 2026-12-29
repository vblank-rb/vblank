# frozen_string_literal: true

require "test_helper"
require "shape_games"

# The light on a place's shapes (`sunlight`), on every run that plays games as the PlayStation.
class TestSunlightOnThePlayStation < Minitest::Test
  include ShapeGames::SunlightTests
end
