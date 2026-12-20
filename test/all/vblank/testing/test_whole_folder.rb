# frozen_string_literal: true

require "test_helper"
require "vblank/testing/whole_folder"

# The folder test/whole/ is where a game's end-to-end tests are (Testing::WholeFolder).
class TestWholeFolder < Minitest::Test
  Whole = VBlank::Testing::WholeFolder

  def test_a_file_in_the_folder_is_a_whole_game_test_however_the_path_is_written
    assert Whole.whole?("test/whole/test_end_to_end.rb")
    assert Whole.whole?("./test/whole/deep/test_end_to_end.rb")
    assert Whole.whole?("/work/game/test/whole/test_end_to_end.rb")
    assert Whole.whole?("games/pinball/test/whole/test_end_to_end.rb")
  end

  def test_other_files_are_not
    refute Whole.whole?("test/test_whole.rb")
    refute Whole.whole?("test/wholesome/test_x.rb")
    refute Whole.whole?("test/fields/whole/test_x.rb")
  end

  def test_a_game_can_name_another_folder
    assert Whole.whole?("spec/end_to_end/test_x.rb", folder: "spec/end_to_end")
    refute Whole.whole?("test/whole/test_x.rb", folder: "spec/end_to_end")
  end

  def test_a_list_of_files_is_split_into_the_suite_and_the_whole_game_tests
    files = %w[test/test_a.rb test/whole/test_b.rb test/fields/test_c.rb]

    assert_equal %w[test/test_a.rb test/fields/test_c.rb], Whole.suite(files)
    assert_equal %w[test/whole/test_b.rb], Whole.whole(files)
  end
end
