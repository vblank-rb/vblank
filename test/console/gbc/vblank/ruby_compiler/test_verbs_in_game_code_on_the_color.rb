# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_verbs_in_game_code"

# A cell written at once (`now:`) from a flag the game reads as it plays, on the compiler as the old
# front end showed it: the Color writes a cell while it draws, as the Advance does
# (test/console/gba/vblank/ruby_compiler/test_verbs_in_game_code_on_the_advance.rb).
class TestVerbsInGameCodeOnTheColor < Minitest::Test
  include VerbsInGameCodeGames

  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(spots: NOW_FLAG_SPOTS, keys: NOW_KEYS, recorded: VerbsInGameRecorded::NOW_FLAG_COLOR,
                &now_flag_game)
  end
end
