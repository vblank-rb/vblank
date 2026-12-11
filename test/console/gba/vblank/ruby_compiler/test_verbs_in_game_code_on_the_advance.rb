# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_verbs_in_game_code"

# Verbs written in per-frame code of a game on the compiler that only some consoles can do, played as on today's
# front end: the iris and the picture in blocks, which only the Advance shows, and a cell written at once
# (`now:`), which the Color writes too (test/console/gbc/vblank/ruby_compiler/test_verbs_in_game_code_on_the_color.rb).
class TestVerbsInGameCodeOnTheAdvance < Minitest::Test
  include VerbsInGameCodeGames

  # The iris and the picture in blocks are library verbs, written as game code, which the old front
  # end cannot play any more, so the compiler's answer is asked of the picture: what it shows
  # before, while the effect holds, and after it is undone.
  def test_iris_closes_and_opens
    seen = pixels_seen(230, 10, &iris_game)
    first = seen.first
    shut = seen.index(0)

    refute_nil shut, "the circle closes until the corner is black"
    assert_equal first, seen[shut - 1], "the corner shows the backdrop until the circle reaches it"
    assert_equal [0], seen[shut..seen.rindex(0)].uniq, "it stays black while the iris is shut"
    assert_equal first, seen.last, "the iris opens again and shows the backdrop"
  end

  def test_pixelate_breaks_up_the_picture_and_back
    seen = passes_seen(:compiled, PASSES, {}, &pixelate_game).map(&:first)

    assert_equal seen.first, seen.last, "the picture is back as it was"
    assert_operator seen[8..18].uniq.size, :>, 1, "blocks form while the effect runs"
    refute_includes seen[8..18], seen.first, "the blocks are not the picture"
  end

  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(keys: NOW_KEYS, &now_flag_game)
  end

  private def pixels_seen(x, y, &game)
    seen = []
    player = game_player
    player.each_vblank { seen << player.screen.pixel(x, y) }
    player.run(built_program(:compiled, &game), frames: PASSES)
    seen
  end
end
