# frozen_string_literal: true

require "test_helper"
require "film_start_tests"

# A press moves a film's cartridge side and interpreter side of a Genesis game on the same frame.
class TestFilmPressesOnTheGenesis < Minitest::Test
  include FilmPressTests

  private def console = :genesis
end
