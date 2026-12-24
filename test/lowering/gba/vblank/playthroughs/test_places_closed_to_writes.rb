# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "comparison_games"
require "cli_playing"
require "closed_to_writes"

# A place a playthrough, a comparison or `vblank run` writes to, closed by its permissions, is
# refused before anything is played, in the words a place that is not there gets.
class TestPlacesClosedToWrites < Minitest::Test
  # Windows is asked for the right to write through Fiddle, which only the main Ractor can call.
  runs_on_the_main_ractor!

  include ComparisonGames
  include CLIPlaying
  include ClosedToWrites

  private def with_closed_folder
    Dir.mktmpdir("closed-place") do |somewhere|
      locked = File.join(somewhere, "locked")
      Dir.mkdir(locked)
      closed_to_writes(locked) { yield locked }
    end
  end

  private def refusal_of
    assert_raises(ArgumentError) { yield }.message
  end

  def test_a_closed_folder_for_pictures_is_refused
    with_closed_folder do |locked|
      said = refusal_of { walk_right.play(nil, pictures_in: locked) }

      assert_match(/pictures_in.*locked.*cannot be written to/, said)
    end
  end

  # The folder itself, and one that would be made inside it.
  def test_a_closed_folder_for_reports_is_refused
    with_closed_folder do |locked|
      [locked, File.join(locked, "reports")].each do |place|
        said = refusal_of { walk_right.compare(nil, nil, reports_in: place) }

        assert_match(/reports_in.*locked cannot be written to/, said, place)
      end
    end
  end

  def test_a_picture_in_a_closed_folder_is_refused
    with_closed_folder do |locked|
      [File.join(locked, "picture.png"), File.join(locked, "pictures", "picture.png")].each do |place|
        said = refusal_of { walk_right.write_side_by_side_picture(nil, nil, place, at: 30) }

        assert_match(/locked cannot be written to/, said, place)
      end
    end
  end

  def test_a_closed_file_for_a_picture_is_refused
    Dir.mktmpdir("closed-place") do |somewhere|
      kept = File.join(somewhere, "kept.png")
      File.write(kept, "not to be changed")
      closed_to_writes(kept) do
        said = refusal_of { walk_right.write_side_by_side_picture(nil, nil, kept, at: 30) }

        assert_match(/That file cannot be written to/, said)
      end
    end
  end

  def test_the_command_refuses_a_tape_in_a_closed_folder
    with_game_and_scripts do |dir|
      locked = File.join(dir, "locked")
      Dir.mkdir(locked)
      closed_to_writes(locked) do
        out, status = cli("run", "walker.rb", "--script", "walk.rb", "--write-tape", "locked/walk.tape", dir: dir)

        refute status.success?, out
        assert_match(%r{--write-tape locked/walk\.tape cannot be written}, out)
        refute_match(/\.rb:\d+:in/, out, "no backtrace")
        refute_match(/^Played/, out, "refused before a frame is played")
      end
    end
  end
end
