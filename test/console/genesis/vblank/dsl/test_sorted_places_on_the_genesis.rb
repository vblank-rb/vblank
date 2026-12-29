# frozen_string_literal: true

require "test_helper"
require "sorted_place_games"

# The sorted places the Game Boy Color has no room for, on every run that plays games as the
# Genesis.
class TestSortedPlacesOnTheGenesis < Minitest::Test
  include SortedPlaceGames::RoomTests
end
