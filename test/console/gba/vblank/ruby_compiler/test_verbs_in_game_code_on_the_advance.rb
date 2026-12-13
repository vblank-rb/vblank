# frozen_string_literal: true

require "test_helper"
require "zlib"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_verbs_in_game_code"

# Verbs written in per-frame code of a game on the compiler that only some consoles can do, played
# as the old front end showed them: the iris and the picture in blocks, which only the Advance
# shows, and a cell written at once (`now:`), which the Color writes too
# (test/console/gbc/vblank/ruby_compiler/test_verbs_in_game_code_on_the_color.rb).
class TestVerbsInGameCodeOnTheAdvance < Minitest::Test
  include VerbsInGameCodeGames

  # What the old front end showed on each of the 40 passes of each game, a checksum of the picture,
  # taken before the library verbs (the iris, the blocks) were written as game code, which it cannot
  # play any more.
  OLD_FRONT_END_PICTURES = {
    iris: [
      10994302, 10994302, 10994302, 10994302, 10994302,
      10994302, 2776098051, 20361870, 4160899598, 3531381051,
      2848347240, 2510239565, 1860035296, 995986329, 2384017472,
      2384017472, 2384017472, 2384017472, 2384017472, 2384017472,
      2384017472, 2384017472, 2384017472, 995986329, 1860035296,
      2510239565, 2848347240, 3531381051, 4160899598, 20361870,
      2776098051, 10994302, 10994302, 10994302, 10994302,
      10994302, 10994302, 10994302, 10994302, 10994302
    ],
    pixelate: [
      2719395646, 2719395646, 2719395646, 2719395646, 2719395646,
      1607421507, 3263124293, 2736390870, 1997672107, 231784925,
      183713613, 418380345, 2883201789, 2883201789, 2883201789,
      2883201789, 2883201789, 2883201789, 2883201789, 2883201789,
      2883201789, 2883201789, 183713613, 231784925, 1997672107,
      2736390870, 3263124293, 1607421507, 2719395646, 2719395646,
      2719395646, 2719395646, 2719395646, 2719395646, 2719395646,
      2719395646, 2719395646, 2719395646, 2719395646, 2719395646
    ]
  }.freeze

  def test_iris_closes_and_opens
    assert_equal OLD_FRONT_END_PICTURES.fetch(:iris), pictures_seen(&iris_game)
  end

  def test_pixelate_breaks_up_the_picture_and_back
    assert_equal OLD_FRONT_END_PICTURES.fetch(:pixelate), pictures_seen(&pixelate_game)
  end

  def test_a_played_flag_handed_to_now_writes_the_cell
    plays_alike(spots: NOW_FLAG_SPOTS, keys: NOW_KEYS, recorded: VerbsInGameRecorded::NOW_FLAG_ADVANCE,
                &now_flag_game)
  end

  private def pictures_seen(&game)
    seen = []
    player = game_player
    player.each_vblank { seen << Zlib.crc32(player.screen.shown.join(",")) }
    player.run(built_program(:compiled, &game), frames: PASSES)
    seen
  end
end
