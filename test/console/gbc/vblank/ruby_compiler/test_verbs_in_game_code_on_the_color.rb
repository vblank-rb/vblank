# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_verbs_in_game_code"

# A cell written at once (`now:`) from a flag the game reads as it plays, on the compiler as on today's front end:
# the Color writes a cell while it draws, as the Advance does
# (test/console/gba/vblank/ruby_compiler/test_verbs_in_game_code_on_the_advance.rb).
class TestVerbsInGameCodeOnTheColor < Minitest::Test
  include VerbsInGameCodeGames

  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(keys: NOW_KEYS, &now_flag_game)
  end
end
