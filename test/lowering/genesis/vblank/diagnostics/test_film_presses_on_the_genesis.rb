# frozen_string_literal: true

require "test_helper"
require "film_start_tests"

# A press moves a film's cartridge side and interpreter side of a Genesis game on the same frame.
class TestFilmPressesOnTheGenesis < Minitest::Test
  include FilmPressTests

  private def console = :genesis

  # A Genesis cartridge's painted picture does not line up with the interpreter's in a film, and its
  # sprites do.
  private def pressing_game = sprite_pressing_game
end
