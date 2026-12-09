# frozen_string_literal: true

require "test_helper"
require "pack_games"

# A game registered as `differs:` in test/pack_games.rb names the part it differs in, and every part the two builds
# differ in must be that part (PackGames::Difference#unexplained_parts): a game marked for its sound log whose
# picture now differs is a new fault, and so is a game marked for its picture whose sound log differs too.
class TestPackParityDifferenceParts < Minitest::Test
  PackParity = VBlank::Testing::PackParity
  Difference = PackGames::Difference

  private def played(picture: [1, 2], mixed_sound: [[0, 0]], sound_log: [:beep])
    PackParity::Played.new(pictures: [picture], sound_log: sound_log, mixed_sound: mixed_sound)
  end

  private def parts_of(found) = found.map(&:part)

  def test_a_difference_in_the_picture_is_found_in_the_picture
    assert_equal [:picture], parts_of(PackParity.found_differences(played, played(picture: [1, 3])))
  end

  def test_a_difference_in_the_mixed_sound_is_found_in_it
    assert_equal [:mixed_sound], parts_of(PackParity.found_differences(played, played(mixed_sound: [[0, 5]])))
  end

  def test_a_difference_in_the_sound_log_is_found_in_it
    assert_equal [:sound_log], parts_of(PackParity.found_differences(played, played(sound_log: [:boop])))
  end

  def test_two_builds_that_play_alike_have_no_difference
    assert_empty PackParity.found_differences(played, played)
  end

  def test_every_part_that_differs_is_found
    found = PackParity.found_differences(played, played(picture: [1, 3], sound_log: [:boop]))

    assert_equal %i[picture sound_log], parts_of(found)
  end

  def test_a_game_registered_for_one_part_does_not_cover_a_difference_in_another
    registered = Difference.new(part: :sound_log, what: "the log is short")
    found = PackParity.found_differences(played, played(picture: [1, 3]))

    assert_equal [:picture], registered.unexplained_parts(found), "a game marked for its sound log is not excused for its picture"
    assert_empty Difference.new(part: :picture, what: "a pixel").unexplained_parts(found)
  end

  def test_a_game_registered_for_its_picture_is_not_excused_for_its_sound_log_too
    registered = Difference.new(part: :picture, what: "a pixel")
    found = PackParity.found_differences(played, played(picture: [1, 3], sound_log: [:boop]))

    assert_equal [:sound_log], registered.unexplained_parts(found)
  end

  def test_a_part_that_is_not_one_is_refused
    assert_raises(ArgumentError) { Difference.new(part: :colour, what: "x") }
  end
end
