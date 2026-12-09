# frozen_string_literal: true

require "test_helper"
require "pack_games"

# A game registered as `differs:` in test/pack_games.rb names the part it differs in, and the difference the
# parity test finds must be in that part (PackGames::Difference#explains?): a game marked for its sound log
# whose picture now differs is a new fault, and is not covered by the mark.
class TestPackParityDifferenceParts < Minitest::Test
  PackParity = VBlank::Testing::PackParity
  Difference = PackGames::Difference

  private def played(picture: [1, 2], mixed_sound: [[0, 0]], sound_log: [:beep])
    PackParity::Played.new(pictures: [picture], sound_log: sound_log, mixed_sound: mixed_sound)
  end

  def test_a_difference_in_the_picture_is_found_in_the_picture
    found = PackParity.found_difference(played, played(picture: [1, 3]))

    assert_equal :picture, found.part
  end

  def test_a_difference_in_the_mixed_sound_is_found_in_it
    assert_equal :mixed_sound, PackParity.found_difference(played, played(mixed_sound: [[0, 5]])).part
  end

  def test_a_difference_in_the_sound_log_is_found_in_it
    assert_equal :sound_log, PackParity.found_difference(played, played(sound_log: [:boop])).part
  end

  def test_two_builds_that_play_alike_have_no_difference
    assert_nil PackParity.found_difference(played, played)
  end

  def test_a_game_registered_for_one_part_does_not_cover_a_difference_in_another
    registered = Difference.new(part: :sound_log, what: "the log is short")
    found = PackParity.found_difference(played, played(picture: [1, 3]))

    refute registered.explains?(found.part), "a game marked for its sound log is not excused for its picture"
    assert Difference.new(part: :picture, what: "a pixel").explains?(found.part)
  end

  def test_a_part_that_is_not_one_is_refused
    assert_raises(ArgumentError) { Difference.new(part: :colour, what: "x") }
  end
end
