# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_verbs_in_game_code"

# Verbs written in per-frame code of a game on the compiler that only some consoles can do, played as on today's
# front end: the iris and the picture in blocks, which only the Advance shows, and a cell written at once
# (`now:`), which the Color writes too (test/console/gbc/vblank/ruby_compiler/test_verbs_in_game_code_on_the_color.rb).
class TestVerbsInGameCodeOnTheAdvance < Minitest::Test
  include VerbsInGameCodeGames

  def test_iris_closes_and_opens
    plays_alike(&iris_game)
  end

  def test_pixelate_breaks_up_the_picture_and_back
    plays_alike(&pixelate_game)
  end

  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(keys: NOW_KEYS, &now_flag_game)
  end
end
